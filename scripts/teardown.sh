#!/usr/bin/env bash
# teardown.sh - removes EVERYTHING the test created in Azure. Irreversible.
# Order matters: locks -> backup protection -> app RGs -> platform RG -> custom role -> budget.
# Usage: bash scripts/teardown.sh            (asks you to type the code to confirm)
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
# shellcheck disable=SC1091
source bootstrap/config.env

RGS=("rg-cust-${CODE}-hello-prod" "rg-cust-${CODE}-notes-prod" "rg-cust-${CODE}-kuma-prod")
while read -r app; do RGS+=("rg-cust-${CODE}-$app-prod"); done < <(grep -E '^[a-z0-9]+$' bootstrap/starters.txt || true)
PLATFORM="rg-platform-shared-${CODE}"

echo "This permanently deletes: ${RGS[*]} $PLATFORM, the custom role and the budget."
read -r -p "Type the code '$CODE' to continue: " answer
[ "$answer" = "$CODE" ] || { echo "Cancelled."; exit 1; }

echo "1/6 Removing delete locks"
for rg in "${RGS[@]}" "$PLATFORM"; do
  for id in $(az lock list -g "$rg" --query "[].id" -o tsv 2>/dev/null); do
    az lock delete --ids "$id" && echo "  removed $id"
  done
done

echo "2/6 Stopping VM backup and deleting backup data"
KRG="rg-cust-${CODE}-kuma-prod"
VAULT=$(az backup vault list -g "$KRG" --query "[0].name" -o tsv 2>/dev/null)
if [ -n "$VAULT" ]; then
  for item in $(az backup item list -g "$KRG" -v "$VAULT" --query "[].name" -o tsv); do
    cont=$(az backup item list -g "$KRG" -v "$VAULT" --query "[?name=='$item'].properties.containerName" -o tsv)
    az backup protection disable -g "$KRG" -v "$VAULT" -c "$cont" -i "$item" \
       --backup-management-type AzureIaasVM --delete-backup-data true --yes -o none && echo "  disabled $item"
  done
fi

echo "3/6 Deleting app resource groups (parallel)"
for rg in "${RGS[@]}"; do az group delete -n "$rg" --yes --no-wait 2>/dev/null && echo "  deleting $rg"; done
for rg in "${RGS[@]}"; do az group wait -n "$rg" --deleted --timeout 1800 2>/dev/null; done

echo "4/6 Deleting platform resource group (ACR + identities)"
az group delete -n "$PLATFORM" --yes 2>/dev/null && echo "  deleted $PLATFORM"

echo "5/6 Deleting custom role"
az role definition delete --name "Bicep What-If Reader (${CODE})" 2>/dev/null && echo "  deleted role"

echo "6/6 Deleting subscription budget"
az consumption budget delete --budget-name "budget-sandbox-${CODE}" 2>/dev/null && echo "  deleted budget"

echo
echo "Azure side done. Check: az group list -o table   and Cost Management for any stragglers."
echo "GitHub side (by hand): archive or delete the 4 repos, delete the org if it was a throwaway,"
echo "revoke any personal access tokens you made, and remove the guest from the Entra tenant."
