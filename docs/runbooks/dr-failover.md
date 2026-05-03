# Runbook: Disaster recovery failover

Failing the platform over from the primary region to the paired region.

## Strategy

This reference uses **paired-region warm DR**: a small Terraform footprint pre-deployed in `var.secondary_region` with the same modules but reduced node counts; data is replicated via Azure-native replication primitives (geo-redundant Log Analytics, GRS storage where used, geo-replicated Key Vault via cross-region replica).

If the secondary region stack is **not** pre-deployed, this is **cold DR** and the RTO is dominated by Terraform apply time (~30 minutes).

## RTO/RPO targets

| Scenario | RTO target | RPO target | Notes |
|---|---|---|---|
| Single AZ outage | 0 (zonal redundancy) | 0 | AKS, AGW, public IP all zone-redundant |
| Single region outage (warm DR) | 60 minutes | 5 minutes | DNS swing + scaling up secondary |
| Single region outage (cold DR) | 4 hours | 5 minutes | Terraform apply + data restore |
| Tenant-wide AAD outage | n/a | n/a | Azure tenant — out of scope |

RPO depends on the workload's backing datastore — replication lag for geo-redundant Azure SQL is typically < 30s but is application-dependent.

## Pre-flight (warm DR)

- [ ] Secondary stack reachable: `terraform -chdir=terraform-dr plan` returns no changes.
- [ ] DNS automation has the secondary AGW public IP recorded.
- [ ] Recent Key Vault backups: `az keyvault backup list --vault-name "$KV"`.
- [ ] You have `Owner` or `Contributor` on the secondary subscription/RGs.

## Failover procedure

### 1. Declare the incident

Open SEV-1 bridge. IC declares failover; this is not a unilateral on-call decision.

### 2. Stop writes to primary

```bash
# Reduce primary AGW autoscale to 0 capacity to drop new traffic at the edge
PRI_RG=$(terraform -chdir=terraform output -raw resource_group_name)
PRI_AGW=$(terraform -chdir=terraform output -raw aks_cluster_name | sed 's/aks-/agw-/')

az network application-gateway update \
  --name "$PRI_AGW" --resource-group "$PRI_RG" \
  --set "autoscaleConfiguration.minCapacity=0" \
  --set "autoscaleConfiguration.maxCapacity=0"
```

### 3. Promote secondary region

```bash
cd terraform-dr
terraform apply -var="enable_warm_dr=false" \
  -var="node_count_user_min=4" \
  -var="node_count_user_max=20" \
  -auto-approve
```

This scales the user node pool from the cost-conservative warm baseline to production capacity.

### 4. Switch DNS

```bash
SEC_PIP=$(terraform -chdir=terraform-dr output -raw app_gateway_public_ip)

az network dns record-set a update \
  --resource-group rg-dns \
  --zone-name shndlya.example.com \
  --name api \
  --set "ttl=60" \
  --set "aRecords[0].ipv4Address=$SEC_PIP"
```

Set the TTL low (60s) so a re-failover doesn't get stuck behind cached records.

### 5. Validate

```bash
# Health check via the new public IP
curl -k --resolve api.shndlya.example.com:443:"$SEC_PIP" \
  "https://api.shndlya.example.com/healthz"

# Pod readiness in secondary
KUBECONFIG=~/.kube/config-dr kubectl get pods -A -l app.kubernetes.io/part-of=hipaa-platform
```

### 6. Communicate

Status page update + customer comms. Note the failover timestamp for the postmortem.

---

## Failback procedure

Failback is the same procedure inverted. Critical extra step: **reconcile data drift**. If primary was offline for several hours and secondary accepted writes, those writes must be replicated back to primary before it serves traffic.

For Azure SQL: pause secondary, fail over the geo-replication group back, resume.

For workloads using Cosmos DB: the multi-region write capability handles this automatically; otherwise reconcile via change-feed.

For workloads using Storage: Last-writer-wins; you may need a custom reconciliation job.

---

## What this runbook does *not* cover

- **Data layer DR.** Specific to your workload's data store. Document separately.
- **Customer-tenant DR coordination.** If you operate a multi-tenant platform, customer DR drills are a separate program.
- **Compliance reporting after a DR event.** If PHI was unavailable for a measurable window, that may itself trigger a HIPAA reporting obligation. Loop in compliance.

## DR drill schedule

DR plans that aren't tested don't work. Schedule:

- **Quarterly** — table-top exercise (no real failover; walk the runbook in a meeting).
- **Twice a year** — non-prod failover drill (full failover in dev/stage).
- **Annually** — production DR drill, with customer communication, treated as a SEV-2 in the on-call rotation.

Track every drill in the incident postmortem repo with a tag `type=drill`.
