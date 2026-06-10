# Screenshot / evidence checklist

Capture these before teardown and save into `evidence/` with the listed
filenames. Together they prove every claim the README makes.

## Networking

- [ ] `01-resource-groups.png` — Portal → Resource groups, filtered on `rg-lzf-`.
      Shows management / connectivity / per-client RG separation.
- [ ] `02-hub-vnet-peerings.png` — vnet-lzf-hub → Peerings blade. Both spokes
      **Connected**.
- [ ] `03-network-topology.png` — Network Watcher → Topology for the hub RG.
      The hub-spoke diagram in one picture (the money shot).
- [x] `04-firewall-overview.png` — Azure Firewall overview: provisioning
      succeeded, policy attached, private IP visible.

  ![Firewall overview](../evidence/04-firewall-overview.png)

  `afw-lzf` Essentials: `Provisioning state: Succeeded`, `Firewall policy:
  afwp-lzf`, `Private IP: 10.0.0.4` — this IP is the next hop used by the
  spoke route tables (see below).

- [x] `05-spoke-route-table.png` — rt-lzf-contoso → Subnets: both
      `snet-workload` and `snet-data` are associated with the route table
      (which forces `0.0.0.0/0 → VirtualAppliance 10.0.0.4`, the firewall
      private IP from item 04).

  ![Spoke route table associations](../evidence/05-spoke-route-table.png)

- [ ] `06-nsg-rules.png` — nsg-lzf-contoso → Inbound security rules, the
      deny-internet rule at the bottom.
- [x] `07-bastion-session.png` — Bastion SSH session connected to the contoso
      VM (proves no-public-IP access path works).

  ![Bastion session](../evidence/07-bastion-session.png)

  Connected via Bastion (`bas-lzf`) as `lzfadmin` to `vmlzfcontoso` —
  Ubuntu 24.04.4 LTS, no public IP on the VM's NIC.

## Monitoring

- [ ] `08-law-heartbeat.png` — Log Analytics → run the heartbeat query from
      `kql/vm-health.kql` with results.
- [ ] `09-alert-rules.png` — Monitor → Alert rules, the three deployed rules
      Enabled.
- [ ] `10-fired-alert.png` — (optional but high value) Stop the VM, wait
      ~10 min, screenshot the fired "VM heartbeat lost" alert + the email.
- [ ] `11-firewall-logs.png` — A query from `kql/firewall-investigation.kql`
      with real AZFWNetworkRule rows.

## Governance & cost

- [ ] `12-policy-compliance.png` — Policy → Compliance, the
      "MSP client landing zone baseline" initiative with per-policy state.
- [ ] `13-policy-initiative.png` — The initiative definition showing the two
      custom + two built-in members.
- [ ] `14-budget.png` — Cost Management → Budgets, budget-lzf-monthly with
      its three notification thresholds.
- [ ] `15-tags.png` — Any spoke RG → Tags blade showing `client`, `project`,
      `managedBy`.

## IaC process

- [ ] `16-whatif.png` — Terminal: the `what-if` output before deployment.
- [ ] `17-deployment-success.png` — Subscription → Deployments, succeeded run.
- [ ] `18-test-output.png` — Cloud Shell: `Test-LandingZone.ps1` all-PASS table.
- [ ] `19-onboard-client.png` — (optional) `Onboard-Client.ps1` run adding a
      third client, plus the new RG appearing in the portal.

## Teardown proof

- [ ] `20-empty-subscription.png` — `az group list -o table` returning empty
      after teardown — demonstrates cost hygiene, a real MSP habit.
