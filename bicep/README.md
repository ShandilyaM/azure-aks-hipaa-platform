# Bicep equivalent (network module only)

> Terraform is the **primary** IaC for this platform. Bicep is included to demonstrate fluency with Microsoft-native IaC and to provide a drop-in alternative for teams whose tooling is azure-only.

Only the **network** module has been re-implemented in Bicep. Reproducing the entire stack in two languages is a maintenance nightmare and offers no real value — the goal is to show competence, not duplication.

## Why parity is hard

The Terraform module uses a `for_each` over a map of subnet specs to keep subnet definitions DRY. Bicep's analog is `for` over an array, but with quirks:

- Subnet `delegations` and `serviceEndpoints` must be inlined per subnet — Bicep doesn't yet support partial-object spreading the way HCL does.
- NSG rule arrays are not as ergonomic as HCL `dynamic` blocks; we use module composition to keep the NSG declarations readable.

## Files

- `main.bicep` — root template, references the network module.
- `network.bicep` — VNet + subnets + NSGs.
- `parameters/dev.bicepparam` — development parameter set.
- `parameters/prod.bicepparam` — production parameter set (tighter NSGs, larger CIDRs).

## Deploy

```bash
RG=rg-shndlya-dev-platform
LOC=westus3

az group create -n "$RG" -l "$LOC"

az deployment group create \
  --resource-group "$RG" \
  --template-file main.bicep \
  --parameters parameters/dev.bicepparam
```

For production, swap to `parameters/prod.bicepparam`. Bicep will detect drift on subsequent runs; for a long-term Bicep adoption pair this with a deployment stack:

```bash
az stack group create \
  --name azure-aks-hipaa-platform-network \
  --resource-group "$RG" \
  --template-file main.bicep \
  --parameters parameters/dev.bicepparam \
  --action-on-unmanage detachAll \
  --deny-settings-mode none
```

## What was deliberately *not* ported

- AKS, Key Vault, App Gateway, Monitoring, Policy. See `terraform/` for those.
- The provider/state management is significantly different (ARM deployment scopes vs Terraform state) — porting would require re-thinking the layout.
