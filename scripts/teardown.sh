#!/usr/bin/env bash
# =============================================================================
# teardown.sh — remove EVERYTHING the landing zone factory created
#
# Usage:
#   ./scripts/teardown.sh [prefix]
#
# Deletes, in order:
#   1. All rg-<prefix>-* resource groups (async, then waits)
#   2. The policy assignment, initiative, and custom policy definitions
#   3. The subscription budget
#
# Order matters: the policy assignment must go before the definitions it
# references can be deleted.
# =============================================================================
set -euo pipefail

PREFIX="${1:-lzf}"

echo "==> Target subscription:"
az account show --query "{name:name, id:id}" -o table

echo "==> Resource groups matching rg-${PREFIX}-*:"
GROUPS=()
while IFS= read -r line; do
  [[ -n "$line" ]] && GROUPS+=("$line")
done < <(az group list --query "[?starts_with(name, 'rg-${PREFIX}-')].name" -o tsv)

if [[ ${#GROUPS[@]} -eq 0 ]]; then
  echo "    (none found)"
else
  printf '    %s\n' "${GROUPS[@]}"
fi

read -r -p "Delete ALL of the above plus policies and budget? [y/N] " CONFIRM
[[ "$CONFIRM" == "y" || "$CONFIRM" == "Y" ]] || { echo "Aborted."; exit 1; }

# 1. Resource groups (fire all deletes, then wait)
for RG in "${GROUPS[@]}"; do
  echo "==> Deleting $RG (async)..."
  az group delete --name "$RG" --yes --no-wait
done

# 2. Governance objects (assignment first, then initiative, then definitions)
echo "==> Deleting policy assignment..."
az policy assignment delete --name "assign-${PREFIX}-baseline" 2>/dev/null || echo "    (not found)"

echo "==> Deleting policy initiative..."
az policy set-definition delete --name "initiative-${PREFIX}-msp-baseline" 2>/dev/null || echo "    (not found)"

for DEF in audit-nic-public-ip audit-storage-public-blob; do
  echo "==> Deleting policy definition $DEF..."
  az policy definition delete --name "$DEF" 2>/dev/null || echo "    (not found)"
done

# 3. Budget
echo "==> Deleting budget..."
az consumption budget delete --budget-name "budget-${PREFIX}-monthly" 2>/dev/null || echo "    (not found)"

# 4. Wait for RG deletions to finish so nothing keeps billing
for RG in "${GROUPS[@]}"; do
  echo "==> Waiting for $RG to finish deleting..."
  az group wait --name "$RG" --deleted --timeout 1800 2>/dev/null || true
done

echo "==> Teardown complete. Verify with: az group list -o table"
