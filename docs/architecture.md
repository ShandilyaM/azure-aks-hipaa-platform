# Architecture

This document explains the *why* behind every load-bearing decision in the platform. The audience is a senior engineer reviewing the design before adoption.

## Goals

1. **Defence in depth.** No single mitigation should be sufficient to prevent breach. Every layer assumes the previous one will fail.
2. **Identity-first.** No long-lived secrets in pods. No shared service-principal credentials checked into git.
3. **Auditable by default.** Diagnostic settings, Defender, and Azure Policy assignments are wired to every resource at create-time, not bolted on.
4. **Day-2 operability.** Patching, key rotation, and disaster recovery have runbooks; they are not theoretical.
5. **Cost-conscious dev profile.** A developer can stand the whole stack up for under $50/day. Production sizing is a config flip, not a redesign.

## Network design

### VNet topology

A single platform VNet (`10.50.0.0/16`) is carved into purpose-specific subnets:

| Subnet | CIDR | Purpose |
|---|---|---|
| `snet-agw` | 10.50.1.0/24 | Application Gateway. Dedicated; AGW v2 will not deploy if it isn't. |
| `snet-aks-api` | 10.50.3.0/24 | Reserved for AKS API server VNet integration. |
| `snet-pe` | 10.50.4.0/24 | Private endpoints (Key Vault, optional ACR/Storage). |
| `snet-jumpbox` | 10.50.5.0/24 | Bastion / jumpbox hosts. |
| `snet-aks-nodes` | 10.50.8.0/22 | Node IPs (one per node). |
| `snet-aks-pods` | 10.50.16.0/22 | Pod IPs — Azure CNI overlay disabled, real routable IPs. |

We separate **node** and **pod** subnets because Azure CNI pod-subnet IP-per-pod requires it, and overlay-mode CNI (172.x.x.x) avoids burning real address space when we don't need pod-to-VNet bidirectional routing. Switch to non-overlay if your application protocols (e.g. SMB, legacy RPC) need pod IPs to be routable from outside the cluster.

### NSGs

Every subnet has an NSG with a deny-by-default baseline. The AGW NSG carries the mandatory `GatewayManager:65200-65535` rule that v2 fails closed without — if you skip this, the AGW will provision but go unhealthy after ~10 minutes and the failure is non-obvious.

### Why a private cluster?

Setting `private_cluster_enabled = true` removes the AKS API server from the public Internet. Your only paths in are:

- A peered VNet (hub-and-spoke).
- A jumpbox in the spoke.
- `az aks command invoke` (which spawns a managed pod inside the cluster and shells in).

Cost is convenience: kubectl from a laptop no longer Just Works. The trade is well worth it for regulated data, where API server exposure is a known frequent-vector for credential abuse.

## Identity

### Why Workload Identity, not pod-managed identity?

Pod-managed identity (the original AAD-Pod-Identity project) has been **deprecated**. It worked by running a privileged DaemonSet that intercepted IMDS calls and rewrote them on behalf of pods. The blast radius was the entire node — compromise the DaemonSet, take over the node.

Azure AD Workload Identity replaces that with the standard Kubernetes ServiceAccount projected token model:

1. AKS exposes an OIDC issuer (enabled here via `oidc_issuer_enabled = true`).
2. A User-Assigned Managed Identity is given a *federated identity credential* trusting the issuer + subject `system:serviceaccount:patient-lookup:patient-lookup`.
3. The pod reads its projected SA token from `/var/run/secrets/azure/tokens/azure-identity-token` and exchanges it at AAD for an access token bound to the UAMI.

There are no secrets at rest, no DaemonSet, no IMDS interception. Pods can only assume identities they're explicitly federated to.

### Why customer-managed keys for AKS disks?

Azure platform-managed keys are FIPS 140-2 Level 1; CMKs in a Premium Key Vault are HSM-backed and FIPS 140-2 Level 3. For HIPAA, the encryption requirement (164.312(a)(2)(iv)) is technology-agnostic, but auditors increasingly want HSM. The Disk Encryption Set in the `key_vault` module wires this in.

Trade-offs:

- Rotating the CMK requires rolling node pools (re-encryption is not in-place for managed disks).
- If you delete the key, nodes become unreadable. Purge protection on the Key Vault is therefore **mandatory**, not optional.

## Secrets

### Why CSI Secrets Store, not env vars?

Env vars leak through:

- `kubectl describe pod` output (visible to anyone with `pod` read).
- Process tables (`/proc/<pid>/environ`).
- Crash dumps.
- Child-process inheritance.

Volume-mounted secrets via the CSI driver are scoped to the pod's mount namespace and read-only by default. Combined with `readOnlyRootFilesystem: true` on the container, the secret materials live exactly one place: the tmpfs mount.

Rotation is automatic on the configurable polling interval (5m here). The driver re-reads from Key Vault and updates the file on disk; applications either re-read the file on demand or use a reload signal.

### Why mirror to a K8s Secret with `secretObjects`?

Some libraries (notably the .NET configuration providers) only know how to read from `envFrom`/`secretRef`. The `secretObjects` block creates a synced K8s Secret as an escape hatch. We still prefer the file mount.

## Ingress

### Why AGW Ingress Controller, not nginx + AGW?

A common pattern is "AGW for WAF + nginx in-cluster for routing". It works, but:

- Two hops add latency.
- Two ingress configs become a single source of contention.
- You're managing TLS in two places.

AGIC consumes K8s Ingress objects natively and pushes pod IPs (or backend FQDNs) directly into the AGW backend pool. WAF policy lives entirely on the AGW. There's exactly one TLS termination point.

The trade-off is that the AGW is a noisy dependency — re-configurations propagate at AGW provisioning speed (~2-5 minutes), not nginx speed (~seconds). For a true high-velocity ingress, in-cluster + AGW-as-WAF-only is the call.

### WAF mode

OWASP 3.2 in **Prevention** mode (not Detection). Detection mode is a comfort-blanket that lets attackers in while you watch them. The cost of Prevention is occasional false positives; mitigate by tuning custom rules and disabling specific rule IDs per path, not by globally falling back to Detection.

## Observability

### Diagnostic settings everywhere

Every Azure resource that can emit diagnostic logs is wired to Log Analytics:

- AKS: `kube-apiserver`, `kube-audit`, `kube-audit-admin`, `kube-controller-manager`, `kube-scheduler`, `cluster-autoscaler`, `guard`.
- Key Vault: `AuditEvent`, `AzurePolicyEvaluationDetails`.
- App Gateway: `ApplicationGatewayAccessLog`, `PerformanceLog`, `FirewallLog`.

The reason to enable everything at create-time, not lazily, is that the non-obvious failures during incident response usually trace to a category that nobody enabled because nobody knew they'd need it. Storage is cheap; missing a forensics window is not.

### Retention vs. archive

`log_retention_days` defaults to 90 (the default for the PerGB2018 SKU). HIPAA expects auditable events to be retained for ~6 years. The right answer past 90 days is the **Archive Tier** ($0.10/GB/month) plus periodic restores for investigation, not paying hot-tier rates for cold data. That is set up in the runbook for production but not enforced here so dev costs stay sane.

## Compliance guardrails

### Initiatives chosen

- **HITRUST/HIPAA** — direct mapping; this is the canonical Azure initiative for HIPAA assessment.
- **NIST SP 800-53 R5** — overlapping but broader; many enterprise audit frameworks pull from 800-53 controls. Useful even if you are primarily HIPAA-driven.

Both are deployed in **Audit** mode. Switching to **Enforce** is a one-line change and is intentionally left to the operator after they've validated remediations. Enforcing on a pre-existing environment without remediation is the fastest way to lock the team out.

### Custom data-classification policy

The `require_data_classification_namespace` policy enforces that every K8s namespace declares its data sensitivity. We use the `Microsoft.Kubernetes.Data` policy mode, which routes through the Azure Policy add-on (Gatekeeper under the hood). The constraint template is shipped inline as base64.

This is the foundational guardrail for tenant-data-zoning: once every namespace is classified, you can write higher-order policies like "namespaces tagged `phi-eligible` must use the Azure CNI dataplane, must have CMK disk encryption, must have a NetworkPolicy named `default-deny`" without ambiguity about scope.

## Trade-offs we explicitly didn't take

- **Azure Front Door instead of App Gateway.** Front Door gives you global routing + WAF with the same OWASP rule sets, plus DDoS at the edge. The reason we didn't is that Front Door is a global service with no concept of regional VNet integration; you'd still want an AGW or Private Link Service in the spoke for backend reach. Layering Front Door **in front of** AGW is the right answer for production at scale; we keep this stack regional for clarity.
- **Azure Firewall outbound.** The route table on the AKS node subnet has a hook for sending `0.0.0.0/0` through a hub firewall. We don't deploy the firewall here because it's $1.25/hour and a hub-spoke is out of scope; in production this is non-negotiable for HIPAA egress logging.
- **Service mesh.** Linkerd or Istio would give us mTLS pod-to-pod and richer policy. We left it out to keep the diff focused on Azure-native primitives. AKS Service Mesh (Istio-based add-on) is a one-flag add when needed.
- **GitOps.** Argo CD or Flux belongs in front of `kubectl apply`. Out of scope here, but every K8s manifest in this repo is structured to be drop-in-able to a GitOps source repo.

## Failure modes and what they look like

| Failure | Symptom | First-touch action |
|---|---|---|
| Key Vault private endpoint DNS unresolved | CSI driver mount times out after 90s | Verify `privatelink.vaultcore.azure.net` zone is linked to the VNet |
| Workload identity token refused | Pod logs `AADSTS70021: federated credential not found` | Compare federated cred subject to `system:serviceaccount:<ns>:<sa>` exactly |
| AGW backend unhealthy after first deploy | 502s through AGIC | Check AGW probe is hitting the path the app actually serves (`/healthz`) |
| Defender for Containers shows nothing | Empty assessment after ~24h | Verify `microsoft_defender { log_analytics_workspace_id }` is set |
| Disk Encryption Set role missing | AKS node provisioning fails with "key vault key forbidden" | Confirm `Key Vault Crypto Service Encryption User` on the DES UAMI |

The runbooks in `docs/runbooks/` cover the day-2 procedures.
