# HIPAA control matrix

This matrix maps the **HIPAA Security Rule technical safeguards (45 CFR 164.312)** and the immediately adjacent administrative + physical safeguards to specific configuration in this repository.

> **This matrix demonstrates the technical scaffolding only.** A compliant program also requires: an executed Business Associate Agreement (BAA) with Microsoft, organizational policies and workforce training, a documented risk analysis, sanction policies, breach-notification procedures, and an independent assessment. None of those are code, and none are in this repo.

## How to read this matrix

- **Citation** — the regulatory paragraph.
- **Implementation** — file path(s) in this repo.
- **Status** — `met`, `partial`, or `gap` for the technical control as configured.
- **Notes** — what's covered, what isn't, and what would need additional work.

---

## 164.312 — Technical safeguards

### 164.312(a)(1) — Access control (standard)

| Item | Detail |
|---|---|
| Citation | 45 CFR 164.312(a)(1) |
| Implementation | `terraform/modules/aks/main.tf` (`azure_active_directory_role_based_access_control { azure_rbac_enabled = true }`, `local_account_disabled = true`) |
| Status | met |
| Notes | AKS local accounts are disabled. All cluster access is mediated through Azure AD with Azure RBAC role bindings. Cluster admin is granted to AAD groups via `admin_group_object_ids`, never to individual users. |

### 164.312(a)(2)(i) — Unique user identification (required)

| Item | Detail |
|---|---|
| Citation | 45 CFR 164.312(a)(2)(i) |
| Implementation | AAD authentication on AKS API server; AAD on Application Gateway (via custom rule integration if required) |
| Status | met |
| Notes | Every cluster operator authenticates with their AAD identity (UPN). No shared service accounts. Workloads use distinct ServiceAccounts per app, federated to distinct UAMIs. |

### 164.312(a)(2)(ii) — Emergency access procedure (required)

| Item | Detail |
|---|---|
| Citation | 45 CFR 164.312(a)(2)(ii) |
| Implementation | `docs/runbooks/incident-response.md`; `run_command_enabled = false` (break-glass enable in `terraform/modules/aks/main.tf`) |
| Status | partial |
| Notes | Break-glass procedure is documented in the incident-response runbook. AKS Run Command is disabled by default; enabling it temporarily during an incident is a Terraform patch + apply. A break-glass AAD account separate from day-to-day admin accounts is **not** provisioned by this code — that's an organizational policy concern. |

### 164.312(a)(2)(iii) — Automatic logoff (addressable)

| Item | Detail |
|---|---|
| Citation | 45 CFR 164.312(a)(2)(iii) |
| Implementation | AAD token lifetimes (org-wide policy); AGW listener idle timeout |
| Status | partial |
| Notes | AKS kubectl sessions inherit AAD access-token lifetime (default 60-90 minutes). AGW listener has a 30-second backend timeout. Custom token lifetimes are an AAD Conditional Access policy, not a per-resource setting. |

### 164.312(a)(2)(iv) — Encryption and decryption (addressable)

| Item | Detail |
|---|---|
| Citation | 45 CFR 164.312(a)(2)(iv) |
| Implementation | `terraform/modules/aks/main.tf` (`disk_encryption_set_id`); `terraform/modules/key_vault/main.tf` (HSM-backed RSA-4096 CMK with annual rotation policy) |
| Status | met |
| Notes | AKS OS and data disks are encrypted at rest with a CMK in a Premium Key Vault (HSM-backed, FIPS 140-2 Level 3). Host-level encryption is also enabled (`host_encryption_enabled = true`) on every node pool. Rotation is automatic (annual, with 30-day pre-expiry rotation). |

### 164.312(b) — Audit controls (required)

| Item | Detail |
|---|---|
| Citation | 45 CFR 164.312(b) |
| Implementation | `terraform/modules/aks/main.tf` (`azurerm_monitor_diagnostic_setting.aks` — `kube-audit`, `kube-audit-admin`, `kube-apiserver`); `terraform/modules/key_vault/main.tf` (`AuditEvent` category); `terraform/modules/app_gateway/main.tf` (firewall + access logs); `terraform/modules/monitoring/main.tf` (Log Analytics workspace) |
| Status | met (technical) / partial (retention) |
| Notes | Every control-plane action is logged. Log retention is `var.log_retention_days` (default 90). HIPAA expects audit logs to be retained for **6 years**. To meet that, configure Log Analytics archive tier or export to immutable Azure Storage with a legal-hold policy — both documented but not implemented here because storage cost would be misleading in a reference repo. |

### 164.312(c)(1) — Integrity (standard)

| Item | Detail |
|---|---|
| Citation | 45 CFR 164.312(c)(1) |
| Implementation | `k8s/sample-workload/deployment.yaml` (`readOnlyRootFilesystem: true`, `allowPrivilegeEscalation: false`, all capabilities dropped); Falco runtime detection in `k8s/addons/falco-values.yaml` |
| Status | met |
| Notes | Pod root filesystems are immutable. Falco rules detect tampering and unexpected file reads. Image-signing/admission (e.g. Notation + Ratify) is **not** wired up in this repo; production should add it. |

### 164.312(c)(2) — Mechanism to authenticate ePHI (addressable)

| Item | Detail |
|---|---|
| Citation | 45 CFR 164.312(c)(2) |
| Implementation | AGW WAF with OWASP 3.2 (`terraform/modules/app_gateway/main.tf`); TLS 1.2 minimum on AGW (`AppGwSslPolicy20220101`) |
| Status | partial |
| Notes | Application-layer integrity (HMAC, JWT-signed payloads, etc.) is the workload's responsibility — the platform provides the channel guarantees only. |

### 164.312(d) — Person or entity authentication (standard)

| Item | Detail |
|---|---|
| Citation | 45 CFR 164.312(d) |
| Implementation | AAD on AKS API server; Workload Identity for service-to-service (`azurerm_kubernetes_cluster.workload_identity_enabled = true`, `oidc_issuer_enabled = true`); ServiceAccount + federated credential pattern in `k8s/sample-workload/serviceaccount.yaml` |
| Status | met |
| Notes | No long-lived credentials anywhere in the workload identity chain. All tokens are short-lived (60-min default). |

### 164.312(e)(1) — Transmission security (standard)

| Item | Detail |
|---|---|
| Citation | 45 CFR 164.312(e)(1) |
| Implementation | `terraform/modules/app_gateway/main.tf` (HTTPS listener, HTTP-to-HTTPS redirect, TLS 1.2 floor); `terraform/modules/key_vault/main.tf` (`min_tls_version = "1.2"` implied by SKU); diagnostic setting `ApplicationGatewayAccessLog` |
| Status | met |
| Notes | All ingress is HTTPS. AGW redirects HTTP→HTTPS. Internal AKS pod-to-pod is **not** mTLS by default — service mesh is an explicit non-goal of this reference. |

### 164.312(e)(2)(i) — Integrity controls in transit (addressable)

| Item | Detail |
|---|---|
| Citation | 45 CFR 164.312(e)(2)(i) |
| Implementation | TLS 1.2+ everywhere; HSTS recommended at AGW listener (set via custom HTTP response header rule) |
| Status | partial |
| Notes | The TLS handshake provides integrity. HSTS, certificate pinning, and policy headers are application-tier; the platform doesn't dictate them. |

### 164.312(e)(2)(ii) — Encryption (addressable)

| Item | Detail |
|---|---|
| Citation | 45 CFR 164.312(e)(2)(ii) |
| Implementation | Same as 164.312(e)(1); end-to-end TLS — AGW re-encrypts to backend pool when configured with HTTPS backends. The reference uses HTTP backends inside the cluster for simplicity. |
| Status | partial |
| Notes | Backend re-encryption is **not** enabled in this reference because the demo image serves HTTP only. To enable: change `backend_http_settings.protocol` to `"Https"` and provide a `trusted_root_certificate`. Production: add a service mesh for pod-to-pod mTLS. |

---

## 164.308 — Administrative safeguards (selected)

### 164.308(a)(1)(ii)(D) — Information system activity review (required)

| Item | Detail |
|---|---|
| Citation | 45 CFR 164.308(a)(1)(ii)(D) |
| Implementation | `terraform/modules/monitoring/main.tf` (scheduled query alerts: `failed_auth_spike`, `pod_restart_storm`, `waf_block_burst`); action group with email receiver |
| Status | partial |
| Notes | Reactive alerts wired up. **Periodic review** of audit logs is an organizational process, not a Terraform resource — assign an owner, calendar a weekly review, document findings. |

### 164.308(a)(3)(ii)(B) — Workforce clearance (addressable)

| Item | Detail |
|---|---|
| Citation | 45 CFR 164.308(a)(3)(ii)(B) |
| Implementation | n/a (HR process) |
| Status | gap |
| Notes | Out of scope for IaC. AAD Conditional Access policies that require risk evaluation, MFA, and managed devices for cluster admin access *are* technical controls supporting this — they should be configured tenant-wide, outside this repo. |

### 164.308(a)(5)(ii)(B) — Protection from malicious software (addressable)

| Item | Detail |
|---|---|
| Citation | 45 CFR 164.308(a)(5)(ii)(B) |
| Implementation | `enable_defender = true` (`terraform/modules/aks/main.tf`); `k8s/addons/kured.yaml` (unattended OS patching); `k8s/addons/falco-values.yaml` (runtime threat detection) |
| Status | met |
| Notes | Defender for Containers continuously scans node images and runtime. Kured drains+reboots nodes within a configured maintenance window when the OS package manager flags a kernel/security update. Falco watches the syscall stream for known-bad patterns including PHI-relevant rules. |

### 164.308(a)(6)(ii) — Response and reporting (required)

| Item | Detail |
|---|---|
| Citation | 45 CFR 164.308(a)(6)(ii) |
| Implementation | `docs/runbooks/incident-response.md` |
| Status | partial |
| Notes | Documented. The 60-day breach-notification clock under HHS rules is an organizational process. |

### 164.308(a)(7) — Contingency plan (standard)

| Item | Detail |
|---|---|
| Citation | 45 CFR 164.308(a)(7)(i)-(iv) |
| Implementation | `docs/runbooks/dr-failover.md`; `var.secondary_region` carved out for paired-region replication; AKS deployed across availability zones (`zones = ["1", "2", "3"]`) |
| Status | partial |
| Notes | Within-region availability is configured (zonal node pools, AGW v2 zone-redundant, public IP zone-redundant). Cross-region DR is documented but not auto-deployed because a hot stand-by stack doubles cost; warm/cold options are in the runbook. |

---

## 164.314 — Organizational requirements

### 164.314(a)(1) — BAA with Microsoft

| Item | Detail |
|---|---|
| Citation | 45 CFR 164.314(a)(1) |
| Implementation | n/a (contractual) |
| Status | gap |
| Notes | Microsoft offers a BAA that covers the in-scope Azure services. Confirm BAA execution and the in-scope service list; AKS, Key Vault, Log Analytics, App Gateway, and Defender are all currently in scope but **always re-verify**. |

---

## 164.316 — Documentation

### 164.316(b)(1) — Documentation retention

| Item | Detail |
|---|---|
| Citation | 45 CFR 164.316(b)(1) |
| Implementation | This repo + commit history; runbooks in `docs/runbooks/` |
| Status | partial |
| Notes | All technical-control documentation is versioned in git. Org-level policy/procedure documentation is not. |

---

## What this matrix does *not* cover

- **FIPS 140-2 validation of cryptography end-to-end.** Premium Key Vault is FIPS 140-2 Level 3, but workload code doing its own crypto must independently use a FIPS-validated module.
- **Audit log retention sizing.** 6-year retention via archive tier requires sizing the archive cost — out of scope for the dev profile.
- **Organizational policy library** (sanction, workforce clearance, breach notification, etc.).
- **Independent third-party assessment** (e.g. HITRUST CSF certification, SOC 2 Type II).
- **Real PHI handling** — no real PHI is used; this is scaffolding for a workload that does.
- **Patient rights workflows** (164.524 access, 164.526 amendment, etc.) — those are application code.

---

## Self-review honesty

If a hiring manager asks "what would you fix first?" — here's the honest list:

1. **Image admission** — wire Notation + Ratify to enforce signed-image-only pulls. Maybe 4 hours of work.
2. **Service-mesh mTLS** for pod-to-pod — Istio or Linkerd. ~1 day.
3. **Audit log archive tier** with 6-year immutable storage. ~2 hours of Terraform plus a cost conversation.
4. **Break-glass AAD identity** with separate credential lifecycle, monitored independently. Org-policy + ~30 min Terraform.
5. **Egress through Azure Firewall** with logging. Adds a hub VNet — ~1 day for the Terraform + peering.

None of these are skipped because they are hard; they are skipped because they would balloon the reference repo or require organizational decisions.
