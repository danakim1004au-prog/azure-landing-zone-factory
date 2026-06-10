# Azure Landing Zone Factory

**MSP-style client onboarding: one Bicep deployment stamps out a governed,
monitored hub-spoke landing zone — and adding a new client is one object in a
parameter file.**

![Azure](https://img.shields.io/badge/Azure-Firewall%20%C2%B7%20Bastion%20%C2%B7%20Policy%20%C2%B7%20Monitor-0078D4?logo=microsoftazure&logoColor=white)
![Bicep](https://img.shields.io/badge/IaC-Bicep-519ABA)
![PowerShell](https://img.shields.io/badge/Automation-PowerShell%20%2B%20Bash-5391FE?logo=powershell&logoColor=white)
![KQL](https://img.shields.io/badge/Observability-KQL%20%C2%B7%20Log%20Analytics-68217A)
![Lighthouse](https://img.shields.io/badge/MSP-Azure%20Lighthouse-FFB900)

> **Status:** deployed to a live Azure subscription, validated
> (`scripts/Test-LandingZone.ps1`), evidence captured in `evidence/`, then
> torn down the same day to stop the meter. This repo is the factory that
> recreates the whole estate in ~15 minutes.

---

## The problem this models

A managed service provider signs a new client every few weeks. Each client
needs the same things on day one: an isolated network, no public exposure,
forced egress inspection, monitoring with alerts that page the service desk,
governance guardrails, and cost visibility — and the MSP needs to operate all
clients from a single pane of glass.

Doing that by hand in the portal takes days and drifts immediately. This
project does it as code:

- **Onboard a client** → add one object to `clients` in
  [`bicep/main.bicepparam`](bicep/main.bicepparam) (or run
  [`Onboard-Client.ps1`](scripts/Onboard-Client.ps1), which validates address
  overlap first) and redeploy. ~3 minutes.
- **Offboard a client** → delete one resource group.

## What gets deployed

| Layer | Resources |
| --- | --- |
| **Connectivity (hub)** | Hub VNet, Azure Firewall Standard + policy (spoke-to-spoke, DNS, outbound-web rules), Azure Bastion |
| **Per-client spoke** | VNet (workload + data subnets), baseline NSG (deny internet inbound), UDR forcing `0.0.0.0/0` through the firewall, two-way peering, optional Ubuntu demo VM with Azure Monitor Agent |
| **Management** | Log Analytics workspace, data collection rule (perf + syslog), action group, alerts: VM heartbeat lost (Sev1), sustained high CPU (Sev2), NSG changed (activity log) |
| **Governance** | Custom policy definitions (audit NIC public IPs, audit public blob access) + built-ins (allowed locations, required `client` tag) bundled into one initiative, assigned at subscription scope |
| **Cost** | Monthly budget with 50% / 80% actual and 100% forecast email alerts |
| **MSP access** | [Azure Lighthouse delegation template](bicep/lighthouse.bicep) (standalone — see below) |

Architecture diagram, design decisions, and the cost model:
[docs/architecture.md](docs/architecture.md).

## Evidence

Captured from the live deployment in `australiaeast` before teardown. Full
list of 20 evidence items: [docs/screenshot-checklist.md](docs/screenshot-checklist.md).

| | |
| --- | --- |
| **Azure Firewall provisioned** — `afw-lzf` Essentials showing `Provisioning state: Succeeded`, `Firewall policy: afwp-lzf`, `Private IP: 10.0.0.4` | ![Firewall overview](evidence/04-firewall-overview.png) |
| **Spoke route table** — `rt-lzf-contoso` associated with both `snet-workload` and `snet-data`, forcing egress through the firewall private IP above | ![Spoke route table](evidence/05-spoke-route-table.png) |
| **Bastion access, no public IP** — SSH session into `vm-lzf-contoso` (Ubuntu 24.04 LTS) via `bas-lzf` | ![Bastion session](evidence/07-bastion-session.png) |

## Repository layout

```
bicep/
  main.bicep              Subscription-scope orchestrator (RGs, modules, loops)
  main.bicepparam         Example: two onboarded clients
  lighthouse.bicep        Standalone Azure Lighthouse delegation (MSP access)
  modules/
    hub.bicep             Hub VNet + Firewall + Bastion + diagnostics
    spoke.bicep           Client spoke: VNet, NSG, UDR, peering
    hub-peering.bicep     Hub-side half of each peering
    monitor.bicep         Workspace, DCR, action group, 3 alert rules
    workload-vm.bicep     Optional demo VM wired into monitoring
    policy.bicep          Custom policies + initiative + assignment
    budget.bicep          Subscription budget with escalating notifications
scripts/
  deploy.sh               What-if preview → confirm → deploy
  teardown.sh             Removes everything, in dependency order
  Onboard-Client.ps1      New-client workflow with CIDR overlap validation
  Test-LandingZone.ps1    Post-deploy health check (peerings, UDR, alerts,
                          heartbeat, policy) — PASS/FAIL table, CI-friendly
kql/
  vm-health.kql           Heartbeat, CPU, disk, memory, failed SSH logins
  firewall-investigation.kql  Denied traffic, per-IP trace, threat intel
  change-audit.kql        "What changed before the outage?" + Resource Graph
docs/
  architecture.md         Topology, design decisions, address plan, cost
  deployment-guide.md     Step-by-step deploy/validate/teardown
  runbook-network-troubleshooting.md  L1/L2 connectivity runbook
  screenshot-checklist.md Evidence capture list
evidence/                 Portal screenshots from the live deployment
```

## Quick start

```bash
az login && az account set --subscription "<sandbox-subscription>"
./scripts/deploy.sh you@example.com australiaeast lzf
```

Full walkthrough: [docs/deployment-guide.md](docs/deployment-guide.md).
**Cost warning:** the hub firewall is ~AUD 70/day — deploy, capture, and run
`./scripts/teardown.sh` the same day.

## Operating it (the support-engineer story)

This repo is built around the tickets an MSP support engineer actually works:

| Ticket | Where this repo answers it |
| --- | --- |
| "Server is down" | Heartbeat alert fires → [`kql/vm-health.kql`](kql/vm-health.kql) query 1 |
| "Can't reach X" | [Network troubleshooting runbook](docs/runbook-network-troubleshooting.md): NSG → UDR → peering → firewall, layer by layer |
| "Who changed what?" | [`kql/change-audit.kql`](kql/change-audit.kql) + the NSG-change alert |
| "Is the new client set up right?" | [`Test-LandingZone.ps1`](scripts/Test-LandingZone.ps1) PASS/FAIL table |
| "Are we compliant?" | Policy → Compliance blade on the MSP baseline initiative |
| "Why is the bill up?" | Budget alerts + per-client `client` tag for cost attribution |

## Azure Lighthouse (multi-tenant MSP access)

[`bicep/lighthouse.bicep`](bicep/lighthouse.bicep) is the template a customer
deploys to delegate their subscription to the MSP's tenant — Contributor,
Reader, and Support Request Contributor scoped to an MSP operators group,
with no credentials shared. It is standalone because demonstrating it
end-to-end requires a second Entra tenant; the template compiles in CI and
the authorization model is documented inline.

## CI

Every push runs ([.github/workflows/ci.yml](.github/workflows/ci.yml)):
Bicep compile + lint (warnings fail the build), PSScriptAnalyzer over the
PowerShell, ShellCheck over the bash.

## Skills demonstrated

Hub-spoke network design · Azure Firewall policy & log analysis · NSG/UDR
troubleshooting · Azure Bastion · Bicep (subscription scope, modules, loops,
conditions, what-if) · Azure Policy (custom definitions, initiatives,
compliance) · Azure Monitor (DCR/AMA, scheduled query alerts, activity log
alerts, action groups) · KQL · PowerShell (Az module) · Azure Lighthouse ·
cost management · ITIL-style runbooks and change auditing.

## License

MIT — see [LICENSE](LICENSE).
