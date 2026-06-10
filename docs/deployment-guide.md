# Deployment guide

## Prerequisites

- Azure CLI ≥ 2.60 with Bicep (`az bicep version`)
- A subscription where you hold **Owner** (or Contributor + Resource Policy
  Contributor — policy definitions are subscription-scope)
- `az login` completed, correct subscription selected:
  `az account set --subscription "<name or id>"`

## 1. Validate locally (no Azure cost)

```bash
az bicep build --file bicep/main.bicep --stdout > /dev/null && echo OK
```

## 2. Preview with what-if

`deploy.sh` runs this automatically, but it can be run standalone:

```bash
az deployment sub what-if \
  --location australiaeast \
  --template-file bicep/main.bicep \
  --parameters bicep/main.bicepparam \
  --parameters alertEmail=you@example.com vmAdminPassword='<throwaway>'
```

Review the predicted `+ Create` list — this is the change-record evidence an
MSP attaches to the change ticket.

## 3. Deploy

```bash
./scripts/deploy.sh you@example.com australiaeast lzf
```

Timing: Log Analytics + policy ≈ 2 min, firewall ≈ 10 min, Bastion ≈ 8 min
(parallel). Expect **~12–15 minutes** end to end.

> **Note on the budget**: `budgetStartDate` in `main.bicepparam` must be the
> first day of the current month. Update it if deploying after June 2026.

> **Note on tag policy**: the baseline denies *new* resource groups without a
> `client` tag. The factory's own RGs are tagged, but if you create scratch
> RGs in the same subscription afterwards, tag them or expect a deny.

## 4. Validate

In **Azure Cloud Shell (PowerShell)**:

```powershell
git clone <your-repo-url>; cd azure-landing-zone-factory
./scripts/Test-LandingZone.ps1 -Prefix lzf
```

All checks should PASS. Heartbeat appears ~5–10 minutes after the VM boots;
policy compliance results can lag ~30 minutes.

## 5. Onboard a third client (the "factory" demo)

```powershell
./scripts/Onboard-Client.ps1 -ClientName tailwind -AddressSpace 10.3.0.0/24 `
    -AlertEmail you@example.com
```

This discovers existing spokes, validates the CIDR doesn't overlap, and
re-runs the deployment idempotently — existing resources are untouched,
only the new spoke is created.

## 6. Capture evidence

Work through [screenshot-checklist.md](screenshot-checklist.md), saving
images into `evidence/`.

## 7. Tear down (same day — the firewall bills hourly)

```bash
./scripts/teardown.sh lzf
```

Then verify nothing is left:

```bash
az group list -o table
az policy assignment list --query "[?contains(name, 'lzf')]" -o table
```

## Troubleshooting deployment failures

| Symptom | Likely cause | Fix |
| --- | --- | --- |
| `AuthorizationFailed` on policy module | Missing Resource Policy Contributor | Use Owner, or assign the role at subscription scope |
| `SkuNotAvailable` for the VM | B2ats_v2 not in region/zone | Pass `vmAdminPassword` + override `vmSize` (e.g. `Standard_B2s`) |
| Budget error `BudgetStartDateInvalid` | `budgetStartDate` not 1st of current month | Update the param |
| Peering stuck `Initiated` | Only one half created (earlier failed run) | Re-run the deployment — it is idempotent |
| `RequestDisallowedByPolicy` creating RGs | A previous baseline assignment still active with different prefix | Delete the stale assignment, re-run |
