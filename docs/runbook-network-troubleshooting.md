# Runbook — client connectivity troubleshooting

**Scenario**: a client reports "our VM can't reach the internet / another
system". This is the bread-and-butter L1/L2 ticket in a hub-spoke estate.
Work top-down; each step isolates one layer.

## 0. Triage (2 minutes)

1. **What changed?** Run query 1 in [`kql/change-audit.kql`](../kql/change-audit.kql)
   — 80% of connectivity incidents follow a change.
2. Check the NSG-change activity alert history: Monitor → Alerts.
3. Confirm scope: one VM, one client (spoke), or all clients (hub)?
   - All clients → suspect the **firewall or hub peering**. Go to step 4.
   - One client → suspect **spoke NSG/UDR/peering**. Go to step 1.

## 1. NSG layer

```bash
# Effective rules actually applied to the NIC (aggregates subnet + NIC NSGs)
az network nic list-effective-nsg --name nic-vm-lzf-contoso -g rg-lzf-contoso
```

- Look for a Deny rule above the expected Allow.
- Portal alternative: Network Watcher → **NSG diagnostics** with the exact
  5-tuple from the ticket.

## 2. Route layer (UDR)

```bash
# What the NIC's effective route table really says
az network nic show-effective-route-table --name nic-vm-lzf-contoso -g rg-lzf-contoso -o table
```

Expected: `0.0.0.0/0 → VirtualAppliance 10.0.0.x` (firewall private IP).

- Default route missing → route table got detached from the subnet.
- Next hop `Internet` → someone bypassed the firewall; raise a change record.

## 3. Peering layer

```bash
az network vnet peering list -g rg-lzf-contoso --vnet-name vnet-lzf-contoso -o table
az network vnet peering list -g rg-lzf-connectivity --vnet-name vnet-lzf-hub -o table
```

Both halves must be `Connected`. A peering stuck in `Initiated` means the
other half was deleted — re-run the Bicep deployment to repair (idempotent).

## 4. Firewall layer

1. Firewall overview: provisioning state `Succeeded`?
2. Run queries 1–3 in [`kql/firewall-investigation.kql`](../kql/firewall-investigation.kql)
   filtered to the source VM IP:
   - **Deny rows** → traffic reaches the firewall but a rule blocks it.
     Fix the firewall policy rule collection (change-controlled), not the NSG.
   - **No rows at all** → traffic never reaches the firewall → go back to
     step 2 (UDR) — this distinction is the key diagnostic in hub-spoke.

## 5. Inside the guest

Connect via **Bastion** (never attach a public IP to debug — it violates the
policy baseline and shows up in the compliance blade):

```bash
ip a                          # interface up, expected private IP?
resolvectl query example.com  # DNS (port 53 must be allowed at the firewall)
curl -v https://example.com   # full egress path test
```

## 6. Verification & closure

1. Re-run the failing path test from the ticket.
2. Run `scripts/Test-LandingZone.ps1` — all PASS.
3. Record in the ticket: root cause layer (NSG / UDR / peering / firewall /
   guest), what changed, who changed it (from `change-audit.kql`), fix
   applied, and whether the fix went through Bicep (it should — portal
   hotfixes create drift that `what-if` will flag on the next deployment).

## Escalation

| Condition | Escalate to |
| --- | --- |
| Firewall in `Failed` provisioning state | L3 / Microsoft support (Sev B) |
| Suspected Azure platform issue | Check Service Health first, then raise via support |
| Threat-intel hits in query 5 | Security team, same day |
