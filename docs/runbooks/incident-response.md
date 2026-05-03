# Runbook: Incident response

The on-call procedure for security and availability incidents on the platform.

## Severity matrix

| Severity | Definition | Page? | Comms |
|---|---|---|---|
| **SEV-1** | Suspected PHI exposure, active breach, full availability loss across regions | Yes — wake people up | Bridge open within 15 minutes |
| **SEV-2** | Single-region availability loss, suspected unauthorized access without confirmed PHI exposure, WAF block burst from a known threat actor | Yes | Bridge open within 30 minutes |
| **SEV-3** | Degraded performance, single-pod failures, alert noise | Email/chat | Status update within 4 hours |
| **SEV-4** | Cosmetic, dashboards, low-confidence alerts | Ticket | Next business day |

## Roles

- **Incident Commander (IC)** — runs the bridge, makes go/no-go calls, NOT writing code.
- **Operations Lead** — drives mitigation actions in production.
- **Communications Lead** — internal + external updates, status page, customer comms.
- **Scribe** — running timeline in the incident channel.

For SEV-1/SEV-2 with suspected PHI exposure, the **Privacy Officer** (HIPAA-named role) joins the bridge.

## First 15 minutes

1. **Acknowledge the page.** Post in `#incident-<id>` channel: "I have the conn — IC is `<your name>`."
2. **Gather signal:**
   ```bash
   # Recent failed-auth events
   az monitor log-analytics query --workspace "$WS_GUID" \
     --analytics-query "AKSAudit | where TimeGenerated > ago(1h) | where ResponseStatus has 'Forbidden' | summarize count() by User_Username, bin(TimeGenerated, 5m)"

   # Recent WAF blocks
   az monitor log-analytics query --workspace "$WS_GUID" \
     --analytics-query "AzureDiagnostics | where Category == 'ApplicationGatewayFirewallLog' | where action_s == 'Blocked' | summarize count() by clientIp_s, bin(TimeGenerated, 5m)"

   # Defender alerts
   az security alert list --query "[?status=='Active'].{name:alertDisplayName,sev:severity,time:reportedTimeUtc}" -o table
   ```
3. **Decide containment vs. observation.** Containment cuts off the attacker but destroys forensic state. Get the IC's call.

## Containment options

| Action | Command | When |
|---|---|---|
| Block source IP at WAF | `az network application-gateway waf-policy update ...` add custom rule with action=Block | Identified single source |
| Cordon and isolate a pod | `kubectl cordon <node> && kubectl label pod <p> incident=<id> --overwrite && kubectl annotate pod <p> incident=hold-for-forensics` | Compromised pod, want to preserve |
| Kill a pod (after evidence collection) | `kubectl delete pod <p> -n <ns>` | Active malicious activity |
| Disable a workload identity | Remove the federated credential on the UAMI in AAD | Suspected credential abuse |
| Cut public ingress | Disassociate WAF policy or set listener `frontend_port` rules to deny | Last resort — drops all traffic |
| Pull AGW public IP | `az network public-ip update --dns-name "" ...` (DNS-level) | Coordinated with comms |

## Evidence collection (before destroying a pod)

```bash
# Capture pod state
kubectl get pod <p> -n <ns> -o yaml > evidence/pod.yaml

# Capture logs
kubectl logs <p> -n <ns> --all-containers --previous=false > evidence/logs.txt
kubectl logs <p> -n <ns> --all-containers --previous=true   > evidence/logs-prev.txt

# Process list inside the container
kubectl exec <p> -n <ns> -- ps auxwwf > evidence/ps.txt 2>/dev/null || true

# Network state (if exec is available)
kubectl exec <p> -n <ns> -- netstat -antp > evidence/netstat.txt 2>/dev/null || true

# Image SHA of the running container
kubectl get pod <p> -n <ns> -o jsonpath='{.status.containerStatuses[*].imageID}' > evidence/image-sha.txt

# Audit logs from the past 24 hours scoped to this pod's SA
az monitor log-analytics query --workspace "$WS_GUID" \
  --analytics-query "AKSAudit | where TimeGenerated > ago(24h) | where ObjectRef_namespace == '<ns>' | where User_Username contains '<sa>'" \
  > evidence/audit-trail.json
```

Move `evidence/` to immutable storage **before** any destructive action. SAS-tokened blob upload to a separate storage account works:

```bash
az storage blob upload-batch \
  --destination evidence \
  --source evidence/ \
  --account-name stforensics001 \
  --auth-mode login
```

## Suspected PHI exposure decision tree

- Did the affected component handle data labelled `phi-eligible`? Check the namespace label.
- Was data exfiltrated? Look for unexpected egress in WAF + Falco logs.
- Was data merely accessible to the attacker, or actually accessed? Distinct legal status.
- Reachable in real-time on the bridge: Privacy Officer, Legal, Compliance.

If exposure is **confirmed or strongly suspected**, the HIPAA breach-notification clock begins. HHS rules require notification within 60 days; many state laws are tighter. **Do not** delay the clock by waiting for 100% certainty.

## Post-incident

- [ ] Postmortem within 5 business days.
- [ ] Root cause analysis using the 5-Whys structure.
- [ ] Action items with owners + due dates, tracked to closure.
- [ ] If SEV-1: customer communication, regulatory disclosure timing decided by Legal.
- [ ] If a control failed: update the HIPAA control matrix with the new gap.

## Common mistakes to avoid

1. **Killing the pod before capturing logs.** You won't get them back.
2. **Talking to Twitter/Bluesky about an active incident.** Customer comms only via comms lead.
3. **Sharing screenshots that contain PHI.** Even in the IR channel, redact.
4. **Skipping the bridge.** Async chat for SEV-1 hides who's doing what.
5. **Assuming Defender already alerted.** Defender's signal is delayed; corroborate from Log Analytics directly.
