# azure-aks-hipaa-platform

> A production-grade reference architecture for running HIPAA-aligned workloads on Azure Kubernetes Service (AKS), with defence-in-depth controls wired in from day one.

[![Terraform](https://img.shields.io/badge/Terraform-%3E%3D1.5-7B42BC?logo=terraform&logoColor=white)](https://www.terraform.io/)
[![AzureRM](https://img.shields.io/badge/AzureRM-~%3E%204.0-0078D4?logo=microsoftazure&logoColor=white)](https://registry.terraform.io/providers/hashicorp/azurerm/latest)
[![Kubernetes](https://img.shields.io/badge/Kubernetes-1.30-326CE5?logo=kubernetes&logoColor=white)](https://kubernetes.io/)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)
[![tfsec](https://img.shields.io/badge/security-tfsec-blue)](https://github.com/aquasecurity/tfsec)
[![checkov](https://img.shields.io/badge/security-checkov-purple)](https://www.checkov.io/)

---

## Disclaimer

> **This is a reference architecture demonstrating HIPAA-aligned controls. Real HIPAA workloads require Business Associate Agreements (BAAs) with Microsoft, formal risk analyses, third-party audits, organizational policies, workforce training, breach-notification procedures, and validation beyond this code. The author makes no claim of HIPAA compliance for code consumed as-is.**
>
> No real Protected Health Information (PHI) is used. The "patient lookup" workload is a stub illustrating the *security and compliance scaffolding* you would build *around* a real PHI-handling service.

---

## Table of contents

- [Overview](#overview)
- [Architecture](#architecture)
- [HIPAA controls demonstrated](#hipaa-controls-demonstrated)
- [Repository layout](#repository-layout)
- [Quickstart](#quickstart)
- [Sample workload](#sample-workload)
- [Operational runbooks](#operational-runbooks)
- [Cost note](#cost-note)
- [Cleanup](#cleanup)
- [Design decisions](#design-decisions)
- [Contributing](#contributing)
- [License](#license)

---

## Overview

This repository provisions an opinionated Azure landing zone for regulated healthcare workloads. It is intentionally biased toward *defence in depth*: every component assumes the next one will fail.

Highlights:

- **Private-by-default networking** — hub/spoke ready VNet, private endpoints for Key Vault and (optionally) the AKS API server.
- **Identity-first secrets** — Azure AD Workload Identity + Key Vault CSI driver, no long-lived secrets in pod environment variables.
- **Hardened ingress** — Application Gateway WAF v2 with OWASP 3.2, Prevention mode, TLS termination from Key Vault-managed certificates.
- **Compliance guardrails** — Azure Policy assignments (HIPAA HITRUST initiative + a custom data-classification policy), Microsoft Defender for Cloud enabled.
- **Observability baked in** — Log Analytics, Application Insights, alert rules for failed logins, pod restart storms, and WAF block spikes.
- **Runtime threat detection** — Falco DaemonSet, Calico network policies (default-deny), Kured for unattended OS patching.
- **Two IaC flavours** — Terraform is primary; a Bicep network module is included to demonstrate fluency with Microsoft-native IaC.

---

## Architecture

```mermaid
flowchart LR
    subgraph Internet
        U[Clients / Partners]
    end

    subgraph Azure
        subgraph PerimeterRG[Resource Group: perimeter]
            AGW[Application Gateway v2<br/>WAF_v2 / OWASP 3.2<br/>Prevention mode]
            PIP[Public IP]
        end

        subgraph PlatformRG[Resource Group: platform]
            subgraph VNet[VNet 10.50.0.0/16]
                AGWSub[snet-agw<br/>10.50.1.0/24]
                NodeSub[snet-aks-nodes<br/>10.50.10.0/22]
                PodSub[snet-aks-pods<br/>10.50.20.0/22]
                PESub[snet-pe<br/>10.50.30.0/24]
            end

            subgraph AKS[AKS 1.30 - private]
                SYS[System node pool<br/>CriticalAddonsOnly]
                APP[User node pool<br/>workload]
                AGIC[App Gateway<br/>Ingress Controller]
                CSI[Key Vault<br/>CSI driver]
                FALCO[Falco<br/>DaemonSet]
                WL[patient-lookup<br/>workload]
            end

            KV[(Key Vault<br/>RBAC + private endpoint<br/>CMK for AKS disk encryption)]
            LAW[(Log Analytics<br/>Workspace)]
            AI[(Application Insights)]
        end

        subgraph SecRG[Resource Group: security]
            DEF[Defender for Cloud]
            POL[Azure Policy<br/>HIPAA HITRUST + NIST 800-53 + custom]
        end
    end

    U -->|HTTPS 443| PIP --> AGW --> AGIC --> WL
    WL -->|workload identity| KV
    CSI -.->|sync secrets| KV
    AKS -->|diagnostics| LAW
    AGW -->|diagnostics| LAW
    KV -->|diagnostics| LAW
    WL -->|app telemetry| AI
    DEF -.->|continuous assessment| AKS
    POL -.->|enforcement| PlatformRG
```

A textual walk-through of the request path:

1. A client hits the Application Gateway public IP over TLS.
2. AGW terminates TLS using a certificate stored in Key Vault, evaluates the OWASP 3.2 ruleset in Prevention mode, and forwards to the AKS pod backend pool maintained by AGIC.
3. The workload pod authenticates to Key Vault via Azure AD Workload Identity (federated OIDC token, no client secret).
4. The CSI Secrets Store driver mounts the latest secret values as a tmpfs volume; rotation is automatic on the configured polling interval.
5. All control-plane events, audit logs, and WAF firewall logs ship to Log Analytics; Defender for Cloud continuously scans for misconfigurations.

---

## HIPAA controls demonstrated

The full mapping lives in [`docs/hipaa-control-matrix.md`](docs/hipaa-control-matrix.md). A summary of the technical safeguards under **45 CFR 164.312**:

| Safeguard | Code location | What it does |
|---|---|---|
| 164.312(a)(1) Access control — unique user identification | `terraform/modules/aks/main.tf` (`azure_active_directory_role_based_access_control`) | AKS cluster requires Azure AD authentication; local accounts disabled. |
| 164.312(a)(2)(iii) Automatic logoff | AGW listener config + AKS API server | TLS session timeouts on AGW; kubectl exec sessions inherit AAD token lifetime. |
| 164.312(a)(2)(iv) Encryption and decryption (at rest) | `terraform/modules/aks/main.tf` (`disk_encryption_set_id`) | AKS OS/data disks encrypted with a customer-managed key (CMK) stored in Key Vault. |
| 164.312(b) Audit controls | `terraform/modules/aks/diagnostics.tf`, `terraform/modules/monitoring/main.tf` | Diagnostic settings stream `kube-audit`, `kube-audit-admin`, `kube-apiserver`, and AGW firewall logs to Log Analytics; retention configurable per `var.log_retention_days`. |
| 164.312(c)(1) Integrity controls | `k8s/sample-workload/deployment.yaml` (`readOnlyRootFilesystem: true`) | Pod root filesystem is immutable; image pulls require signed digests in production. |
| 164.312(d) Person or entity authentication | `terraform/modules/aks/main.tf` (Workload Identity), `k8s/sample-workload/serviceaccount.yaml` | Pods authenticate to Azure resources using federated OIDC tokens, not shared secrets. |
| 164.312(e)(1) Transmission security | `terraform/modules/app_gateway/main.tf` | HTTPS listener with TLS 1.2 minimum, certificate sourced from Key Vault. |
| 164.312(e)(2)(ii) Encryption (in transit) | `k8s/sample-workload/ingress.yaml`, AGW listener | End-to-end TLS; AGW re-encrypts to the backend pool. |
| 164.308(a)(1)(ii)(D) Information system activity review | `terraform/modules/monitoring/alerts.tf` | Scheduled query alerts for failed-auth spikes, WAF blocks, and pod restart storms. |
| 164.308(a)(5)(ii)(B) Protection from malicious software | `k8s/addons/falco-values.yaml`, Defender for Containers | Runtime threat detection + Microsoft Defender. |
| 164.308(a)(6) Security incident procedures | `docs/runbooks/incident-response.md` | Documented response procedure with severity matrix and notification SLAs. |
| 164.308(a)(7) Contingency plan | `docs/runbooks/dr-failover.md` | Region failover procedure for the platform. |

---

## Repository layout

```
azure-aks-hipaa-platform/
├── README.md
├── LICENSE
├── Makefile
├── .gitignore
├── .github/
│   └── workflows/
│       ├── terraform-plan.yml      # tflint + tfsec + checkov + plan PR comment
│       ├── policy-check.yml        # Azure Policy what-if
│       └── kubeconform.yml         # K8s manifest schema validation
├── terraform/
│   ├── versions.tf
│   ├── providers.tf
│   ├── variables.tf
│   ├── main.tf
│   ├── outputs.tf
│   ├── terraform.tfvars.example
│   ├── backend.tf.example
│   └── modules/
│       ├── network/                # VNet, subnets, NSGs, route tables
│       ├── aks/                    # AKS cluster + node pools + diagnostics
│       ├── key_vault/              # KV with RBAC, soft delete, private endpoint
│       ├── app_gateway/            # AGW v2 + WAF_v2 + OWASP 3.2
│       ├── monitoring/             # Log Analytics + AppInsights + alerts
│       └── policy/                 # HIPAA HITRUST + NIST + custom policies
├── k8s/
│   ├── addons/
│   │   ├── csi-secrets-store/
│   │   │   ├── secret-provider-class.yaml
│   │   │   └── workload-identity-pod.yaml
│   │   ├── kured.yaml
│   │   ├── falco-values.yaml
│   │   └── network-policies/
│   │       ├── default-deny.yaml
│   │       └── allow-app-traffic.yaml
│   └── sample-workload/
│       ├── namespace.yaml
│       ├── serviceaccount.yaml
│       ├── deployment.yaml
│       ├── service.yaml
│       ├── ingress.yaml
│       └── hpa.yaml
├── docs/
│   ├── architecture.md
│   ├── hipaa-control-matrix.md
│   └── runbooks/
│       ├── key-rotation.md
│       ├── incident-response.md
│       └── dr-failover.md
└── bicep/
    ├── README.md
    ├── main.bicep
    ├── network.bicep
    └── parameters/
        ├── dev.bicepparam
        └── prod.bicepparam
```

---

## Quickstart

> Prerequisites: Azure CLI ≥ 2.60, Terraform ≥ 1.5, kubectl ≥ 1.30, Helm ≥ 3.14, an Azure subscription with `Owner` or sufficiently scoped permissions, and a registered DNS zone if you plan to terminate TLS on a real hostname.

### 1. Authenticate

```bash
az login
az account set --subscription "<your-subscription-id>"
az account show -o table
```

### 2. Configure variables

```bash
cd terraform
cp terraform.tfvars.example terraform.tfvars
# Edit terraform.tfvars — at minimum set: prefix, environment, region, allowed_ip_ranges
```

For team use, configure the remote state backend:

```bash
cp backend.tf.example backend.tf
# Edit backend.tf with your storage account / container details
```

### 3. Plan and apply

```bash
make init
make plan
make apply
```

A clean apply takes ~25–30 minutes. AKS provisioning dominates wall-clock time.

### 4. Get cluster credentials

```bash
make kubeconfig
kubectl get nodes -o wide
kubectl get pods -A
```

If the cluster is private, you must run `kubectl` from a VM in the VNet, a peered network, or via the AKS Run Command (`az aks command invoke`).

### 5. Apply Kubernetes manifests

```bash
make apply-k8s
```

This installs:

- The CSI Secrets Store driver (Helm) and a `SecretProviderClass` pulling from Key Vault.
- Kured for automatic node reboots on OS-level patches.
- Falco via the official Helm chart for runtime threat detection.
- Default-deny + scoped allow Calico network policies in the workload namespace.
- The sample `patient-lookup` workload.

### 6. Verify the sample workload

```bash
kubectl -n patient-lookup get pods,svc,ingress
PIP=$(terraform -chdir=terraform output -raw app_gateway_public_ip)
curl -k "https://${PIP}/healthz"
```

You should see `{"status":"ok"}` proxied through the AGW WAF.

---

## Sample workload

The `patient-lookup` namespace simulates a regulated microservice without using any real PHI. It exists to exercise the platform's controls end-to-end:

- Runs as **non-root**, `runAsUser: 10001`, `readOnlyRootFilesystem: true`.
- Drops **all** Linux capabilities; `seccompProfile: RuntimeDefault`.
- Sources its database connection string from Key Vault via the CSI driver — never as an env var.
- Authenticates to Key Vault using **Azure AD Workload Identity** (federated OIDC token).
- Has CPU/memory requests + limits, liveness + readiness probes, and an HPA (2→10 replicas).
- Sits behind the Application Gateway via AGIC; ingress class `azure/application-gateway`.
- The namespace itself carries `data-classification=phi-eligible` and the `pod-security.kubernetes.io/enforce=restricted` label, so a custom Azure Policy can target it.

The pod image is `mcr.microsoft.com/azuredocs/aks-helloworld:v1` as a stand-in. Swap it for your real container in `k8s/sample-workload/deployment.yaml`.

---

## Operational runbooks

Short, opinionated runbooks live in `docs/runbooks/`:

- [`key-rotation.md`](docs/runbooks/key-rotation.md) — rotating the AKS disk-encryption CMK, the AGW TLS cert, and workload secrets without taking downtime.
- [`incident-response.md`](docs/runbooks/incident-response.md) — severity matrix, on-call escalation, evidence collection, post-incident review.
- [`dr-failover.md`](docs/runbooks/dr-failover.md) — paired-region failover for the platform and re-pointing DNS.

---

## Cost note

Approximate burn for the **dev** profile in `westus3` (3× Standard_D4s_v5 user nodes, 2× Standard_D2s_v5 system nodes, AGW WAF_v2 with 1 capacity unit, Log Analytics with 30-day retention, ~5 GB/day ingest):

| Component | ~$/day | Notes |
|---|---|---|
| AKS uptime SLA | $2.40 | $0.10/hr per cluster |
| User node pool (3× D4s_v5) | $13.80 | spot pools shave 60–80% |
| System node pool (2× D2s_v5) | $4.60 | |
| Application Gateway WAF_v2 | $7.50 | $0.443/hr fixed + capacity units |
| Public IP (Standard) | $0.12 | |
| Log Analytics ingest | $11.50 | $2.30/GB after free tier |
| Key Vault + private endpoint | $0.40 | |
| Defender for Containers | $7.00 | $7/vCPU/month, ~2 cents/vCPU-day |
| **Total** | **~$47/day** | **~$1,400/month** |

Set `node_count_user = 1` and `enable_defender = false` to drop dev cost to ~$25/day. Production sizing should start at ~$120/day before reserved-instance discounts.

---

## Cleanup

```bash
# Tear down all Kubernetes objects first so finalizers don't block the AGW deletion
make destroy-k8s

# Then destroy the Azure infrastructure
make destroy

# If you used a remote backend, optionally delete the state container
az storage container delete --account-name <sa> --name tfstate
```

Key Vault has **purge protection** enabled by design — soft-deleted vaults will linger for 90 days. To reclaim the name immediately:

```bash
az keyvault purge --name <kv-name> --location <region>
```

> Purge requires `Microsoft.KeyVault/locations/deletedVaults/purge/action`. In production, leave purge protection on and let the soft-delete window expire.

---

## Design decisions

The long-form architecture write-up is in [`docs/architecture.md`](docs/architecture.md). Greatest hits:

- **Why a private cluster?** API server isn't reachable from the public Internet; admins use a jumpbox or `az aks command invoke`. This eliminates an entire class of misconfigurations.
- **Why Workload Identity, not pod-managed identity?** Workload Identity uses short-lived federated tokens; pod-managed identity (now deprecated) relied on IMDS interception and a privileged DaemonSet.
- **Why CSI Secrets Store, not env vars?** Env vars leak via crash dumps, `kubectl describe pod`, and child-process inheritance. Volume mounts are scoped to the container's filesystem.
- **Why AGW Ingress Controller, not in-cluster ingress + a separate WAF?** AGIC pushes pod IPs directly to AGW backend pools, eliminating a hop and keeping the WAF policy a single source of truth.
- **Why Calico, not Azure Network Policy?** Calico supports egress rules, named ports, and DNS policies — Azure NetPol is a strict subset.

---

## Contributing

This is a portfolio reference repository. Issues and PRs are welcome but the architectural direction is opinionated. If you spot a real-world gotcha, please open an issue.

---

## License

[MIT](LICENSE) © 2026 Shandilya M
