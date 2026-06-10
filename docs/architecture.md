# Architecture

## Topology

```mermaid
flowchart TB
    subgraph SUB["Azure Subscription"]
        subgraph GOV["Subscription scope"]
            POL["Azure Policy initiative<br/>MSP client baseline"]
            BUD["Budget + cost alerts"]
        end

        subgraph MGMT["rg-lzf-management"]
            LAW["Log Analytics workspace"]
            DCR["Data collection rule"]
            AG["Action group → service desk"]
            AL1["Alert: heartbeat lost"]
            AL2["Alert: high CPU"]
            AL3["Alert: NSG changed"]
        end

        subgraph CONN["rg-lzf-connectivity (HUB)"]
            HUB["vnet-lzf-hub 10.0.0.0/22"]
            AFW["Azure Firewall<br/>+ firewall policy"]
            BAS["Azure Bastion"]
        end

        subgraph C1["rg-lzf-contoso (SPOKE)"]
            V1["vnet-lzf-contoso 10.1.0.0/24"]
            N1["NSG + UDR → firewall"]
            VM1["Ubuntu VM + AMA agent"]
        end

        subgraph C2["rg-lzf-fabrikam (SPOKE)"]
            V2["vnet-lzf-fabrikam 10.2.0.0/24"]
            N2["NSG + UDR → firewall"]
        end
    end

    HUB <-->|"VNet peering"| V1
    HUB <-->|"VNet peering"| V2
    V1 -.->|"0.0.0.0/0"| AFW
    V2 -.->|"0.0.0.0/0"| AFW
    BAS -->|"RDP/SSH, no public IPs"| VM1
    AFW -->|"diagnostics"| LAW
    N1 -->|"diagnostics"| LAW
    VM1 -->|"perf + syslog via DCR"| LAW
    LAW --> AL1 & AL2
    AL1 & AL2 & AL3 --> AG
    POL -.->|"audits"| C1 & C2

    MSP["MSP tenant<br/>(Azure Lighthouse)"] -.->|"delegated access<br/>lighthouse.bicep"| SUB
```

## Design decisions

| Decision | Why |
| --- | --- |
| **Hub-spoke, not flat VNet** | Per-client network isolation with shared (paid-once) security services. The standard MSP / enterprise landing zone pattern and the one AZ-104 tests. |
| **One spoke = one client = one RG** | Clean blast radius, clean RBAC boundary, clean cost attribution via the `client` tag. Offboarding a client is `az group delete`. |
| **Forced tunnelling via UDR** | Spokes get no direct internet path; all egress is inspected and logged by the hub firewall. Spoke-to-spoke traffic also hairpins through the firewall because peerings are non-transitive. |
| **No public IPs on workloads** | Bastion provides RDP/SSH. The custom Azure Policy *audits* NIC public IPs so drift is visible in the compliance blade. |
| **Single central Log Analytics workspace** | The MSP single-pane-of-glass model: one workspace, per-client filtering by computer/RG. Simpler RBAC than per-client workspaces at this scale. |
| **Policy effects are audit-first** | Deny effects on tags/NICs can break legitimate emergency changes. The baseline denies only location violations and untagged RGs; everything else audits, which mirrors how real MSPs roll out governance. |
| **Subscription-scope Bicep with RG modules** | One `az deployment sub create` builds everything, ordering handled by module dependencies. `what-if` gives a change preview, which is the change-management story interviewers ask about. |
| **Lighthouse kept standalone** | Delegated access needs two tenants to demo. Shipping it as a documented standalone template shows the concept without blocking single-tenant deployment. |

## Address plan

| Network | CIDR | Notes |
| --- | --- | --- |
| Hub | 10.0.0.0/22 | Firewall /26, Bastion /26, shared /24 |
| contoso spoke | 10.1.0.0/24 | workload /25 + data /25 |
| fabrikam spoke | 10.2.0.0/24 | workload /25 + data /25 |
| next client | 10.*n*.0.0/24 | `Onboard-Client.ps1` validates no overlap |

## Cost model (australiaeast, approximate)

| Resource | Rate | Per day |
| --- | --- | --- |
| Azure Firewall Standard | ~AUD 2.90/hr | ~AUD 70 |
| Bastion Basic | ~AUD 0.29/hr | ~AUD 7 |
| 1× B2ats_v2 VM + disk | ~AUD 0.10/hr | ~AUD 2.50 |
| Log Analytics | ~AUD 4/GB ingested | <AUD 1 at this scale |

The firewall dominates. For a capture-and-teardown session, deploy in the
morning, screenshot, run `scripts/teardown.sh` the same day — total cost is a
few dollars. `deployFirewall=false` exists for firewall-free re-runs.
