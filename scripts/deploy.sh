#!/usr/bin/env bash
# =============================================================================
# deploy.sh — deploy the full landing zone factory to the current subscription
#
# Usage:
#   ./scripts/deploy.sh <alert-email> [location] [prefix]
#
# Example:
#   ./scripts/deploy.sh ops@example.com australiaeast lzf
#
# The VM admin password is prompted interactively so it never lands in shell
# history. Requires: az CLI logged in (az login) with Owner/Contributor +
# Resource Policy Contributor on the target subscription.
# =============================================================================
set -euo pipefail

ALERT_EMAIL="${1:?Usage: ./scripts/deploy.sh <alert-email> [location] [prefix]}"
LOCATION="${2:-australiaeast}"
PREFIX="${3:-lzf}"

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

echo "==> Target subscription:"
az account show --query "{name:name, id:id}" -o table

read -r -s -p "Enter a throwaway admin password for demo VMs (12+ chars, complex): " VM_PASSWORD
echo

echo "==> Running what-if preview..."
az deployment sub what-if \
  --location "$LOCATION" \
  --name "lzf-$(date +%Y%m%d-%H%M%S)-whatif" \
  --template-file "$REPO_ROOT/bicep/main.bicep" \
  --parameters "$REPO_ROOT/bicep/main.bicepparam" \
  --parameters alertEmail="$ALERT_EMAIL" prefix="$PREFIX" location="$LOCATION" \
               vmAdminPassword="$VM_PASSWORD"

read -r -p "Proceed with deployment? [y/N] " CONFIRM
[[ "$CONFIRM" == "y" || "$CONFIRM" == "Y" ]] || { echo "Aborted."; exit 1; }

echo "==> Deploying (hub firewall takes ~10 min, bastion ~8 min)..."
az deployment sub create \
  --location "$LOCATION" \
  --name "lzf-$(date +%Y%m%d-%H%M%S)" \
  --template-file "$REPO_ROOT/bicep/main.bicep" \
  --parameters "$REPO_ROOT/bicep/main.bicepparam" \
  --parameters alertEmail="$ALERT_EMAIL" prefix="$PREFIX" location="$LOCATION" \
               vmAdminPassword="$VM_PASSWORD" \
  --output table

echo "==> Done. Next steps:"
echo "    1. Run scripts/Test-LandingZone.ps1 in Cloud Shell to validate."
echo "    2. Capture portal evidence using docs/screenshot-checklist.md."
echo "    3. Tear down with scripts/teardown.sh when finished."
