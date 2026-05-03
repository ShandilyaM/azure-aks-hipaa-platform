# Runbook: Key rotation

Rotating the cryptographic materials backing the platform. Three distinct rotations:

1. AKS disk-encryption CMK (HSM-backed key in Key Vault).
2. Application Gateway TLS certificate.
3. Workload secrets (DB connection string, API signing keys, etc.).

## Pre-flight

- [ ] You have `Key Vault Administrator` on the platform Key Vault.
- [ ] You have `Azure Kubernetes Service Cluster User Role` on the AKS cluster.
- [ ] You're inside the maintenance window (default: Saturday 02:00-06:00 UTC).
- [ ] Pager is on; rotation is a change-management event.

---

## 1. AKS disk-encryption CMK

The CMK is rotated automatically by Key Vault's `rotation_policy` (annual, with 30-day pre-expiry). Manual rotation is identical:

```bash
KV_NAME=$(terraform -chdir=terraform output -raw key_vault_name)
az keyvault key rotate --vault-name "$KV_NAME" --name aks-disk-encryption
```

**A new key version is produced. Existing volumes continue to use the old version.** To roll new versions onto every node disk:

```bash
RG=$(terraform -chdir=terraform output -raw resource_group_name)
AKS=$(terraform -chdir=terraform output -raw aks_cluster_name)

# Force re-create node pools one at a time
az aks nodepool upgrade --resource-group "$RG" --cluster-name "$AKS" \
  --name system --node-image-only --no-wait
az aks nodepool upgrade --resource-group "$RG" --cluster-name "$AKS" \
  --name user --node-image-only
```

**Rollback:** if a node fails to come up encrypted with the new key version, demote the version:

```bash
az keyvault key set-attributes --vault-name "$KV_NAME" \
  --name aks-disk-encryption --version <bad-version> --enabled false
```

The DES will fall back to the previous version on next read.

---

## 2. Application Gateway TLS certificate

The reference uses a Key Vault-managed cert with a 12-month validity. Renewal is automatic at the policy boundary, but new versions don't propagate to AGW unless the `key_vault_secret_id` reference omits a version (it does in our config).

Force a refresh:

```bash
KV_NAME=$(terraform -chdir=terraform output -raw key_vault_name)
az keyvault certificate restore --vault-name "$KV_NAME" \
  --file ./your-renewed-cert.pfx \
  --password "$PFX_PASSWORD"

# AGW polls every ~4 hours; force immediate poll:
RG=$(az resource list --tag project=azure-aks-hipaa-platform \
  --query "[?type=='Microsoft.Network/applicationGateways'].resourceGroup | [0]" -o tsv)
AGW=$(az resource list --tag project=azure-aks-hipaa-platform \
  --query "[?type=='Microsoft.Network/applicationGateways'].name | [0]" -o tsv)
az network application-gateway start --resource-group "$RG" --name "$AGW"
```

Verify the cert bound to the listener:

```bash
az network application-gateway ssl-cert show \
  --resource-group "$RG" --gateway-name "$AGW" --name agw-listener-cert
```

The `keyVaultSecretId` should point to the latest version.

**Rollback:** revert the Key Vault Certificate to a previous version:

```bash
az keyvault certificate set-attributes --vault-name "$KV_NAME" \
  --name agw-listener-cert --version <new-bad-version> --enabled false
```

AGW will refresh to the previous enabled version on its next poll.

---

## 3. Workload secrets (DB connection, API signing keys)

Bumping a Key Vault secret is one command:

```bash
KV_NAME=$(terraform -chdir=terraform output -raw key_vault_name)
az keyvault secret set --vault-name "$KV_NAME" \
  --name patient-lookup-db-connection \
  --value "Server=tcp:newserver.database.windows.net,1433;Database=patientdb;Encrypt=true;"
```

The CSI driver polls every 5 minutes (`secret_rotation_interval = "5m"`). On detection, it updates the file under `/mnt/secrets`.

**Important:** updating the file does not restart the pod. Applications must either:

- **Re-read the file on every request** (cheap; recommended for connection strings used per-request).
- **Watch the file** (`fsnotify` or equivalent) and re-initialize state.
- **Be restarted** by an external process (Reloader DaemonSet, or a CronJob that bumps the deployment annotation).

Verification after rotation:

```bash
kubectl -n patient-lookup exec deploy/patient-lookup -- cat /mnt/secrets/db-connection
```

**Rollback:** Key Vault retains all versions of a secret. Restore by setting the active version:

```bash
az keyvault secret set-attributes --vault-name "$KV_NAME" \
  --name patient-lookup-db-connection --version <good-version> --enabled true
az keyvault secret set-attributes --vault-name "$KV_NAME" \
  --name patient-lookup-db-connection --version <bad-version> --enabled false
```

---

## Post-rotation

- [ ] Smoke-test `/healthz` through the AGW.
- [ ] Confirm `kubectl get pods -n patient-lookup` shows zero restarts.
- [ ] Check Key Vault `AuditEvent` log shows the rotation operation.
- [ ] Update the change ticket with timestamps + verification outputs.
