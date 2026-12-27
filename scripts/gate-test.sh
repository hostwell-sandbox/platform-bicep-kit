#!/usr/bin/env bash
# gate-test.sh  -  DAY 1 GATE TEST. Run in Azure Cloud Shell (Bash) right after sign-up.
#
# Answers one question before you spend a day on anything else:
#   "Can THIS subscription actually create the things the test needs?"
#
# Free Trial subscriptions have been reported (Jan 2026) to refuse ALL App Service plans,
# even F1, with "quota 0" / 401 errors. If that happens here, the guide's Section G tells
# you what to do (upgrade to pay-as-you-go, which keeps the remaining credit).
#
# Usage:  bash gate-test.sh [region]        default region: uksouth
set -uo pipefail

LOC="${1:-uksouth}"
RG="rg-gatetest-$RANDOM"
PASS=(); FAIL=()

say()  { printf '\n\033[1m== %s\033[0m\n' "$*"; }
ok()   { PASS+=("$1"); printf '  \033[32mPASS\033[0m %s\n' "$1"; }
bad()  { FAIL+=("$1"); printf '  \033[31mFAIL\033[0m %s\n' "$1"; }

say "Subscription"
az account show --query "{name:name, id:id, offer:subscriptionPolicies.quotaId, spendingLimit:subscriptionPolicies.spendingLimit, state:state}" -o table
QUOTA_ID=$(az account show --query subscriptionPolicies.quotaId -o tsv)
echo "  quotaId = $QUOTA_ID   (FreeTrial_2014-09-01 = free trial; PayAsYouGo_2014-09-01 = PAYG)"

say "Registering resource providers (one-off, takes a few minutes)"
for p in Microsoft.Web Microsoft.Sql Microsoft.Compute Microsoft.Network Microsoft.Storage \
         Microsoft.Insights Microsoft.OperationalInsights Microsoft.AlertsManagement \
         Microsoft.ContainerRegistry Microsoft.ManagedIdentity Microsoft.RecoveryServices \
         Microsoft.Consumption Microsoft.CostManagement Microsoft.Maintenance Microsoft.GuestConfiguration; do
  az provider register --namespace "$p" --only-show-errors >/dev/null && echo "  requested $p"
done
echo "  waiting for Microsoft.Web and Microsoft.Sql ..."
for p in Microsoft.Web Microsoft.Sql Microsoft.Compute; do
  for _ in $(seq 1 40); do
    s=$(az provider show -n "$p" --query registrationState -o tsv)
    [ "$s" = "Registered" ] && break
    sleep 10
  done
  if [ "$s" = "Registered" ]; then ok "provider $p registered"; else bad "provider $p still $s (re-run later)"; fi
done

say "VM quota in $LOC (free trial: 4 vCPUs per region, no increases)"
az vm list-usage -l "$LOC" --query "[?contains(name.value,'cores') || contains(name.value,'BS')].{quota:name.localizedValue, used:currentValue, limit:limit}" -o table
R=$(az vm list-skus -l "$LOC" --size Standard_B1s --query "[0].restrictions" -o tsv 2>/dev/null)
if [ -z "$R" ]; then ok "Standard_B1s available in $LOC"; else bad "Standard_B1s restricted in $LOC: $R"; fi

say "App Service plan creation test (the important one)"
az group create -n "$RG" -l "$LOC" -o none --tags purpose=gatetest
for sku in F1 B1 S1 P0v3; do
  if out=$(az appservice plan create -g "$RG" -n "asp-gate-$sku" --sku "$sku" --is-linux -l "$LOC" -o none 2>&1); then
    ok "App Service plan $sku (Linux) can be created"
    az appservice plan delete -g "$RG" -n "asp-gate-$sku" --yes -o none 2>/dev/null
  else
    bad "App Service plan $sku (Linux): $(echo "$out" | tr '\n' ' ' | cut -c1-220)"
  fi
done

say "Azure SQL free-offer region check"
if az sql db list-editions -l "$LOC" --edition GeneralPurpose --service-objective GP_S_Gen5_2 -o none 2>/dev/null; then
  ok "Serverless GP_S_Gen5_2 offered in $LOC"
else
  bad "Serverless SQL not listed in $LOC"
fi

say "Cleaning up"
az group delete -n "$RG" --yes --no-wait && echo "  deleting $RG in the background"

say "RESULT"
echo "  passed: ${#PASS[@]}   failed: ${#FAIL[@]}"
for f in "${FAIL[@]}"; do echo "   - $f"; done
if grep -q "App Service plan B1" <<<"${FAIL[*]:-}"; then
  cat <<'EOF'

  >>> App Service is blocked on this subscription. See guide Section G, decision box:
      Option 1 (recommended): Upgrade to pay-as-you-go (portal > Subscriptions > Upgrade).
                Remaining credit stays usable until day 30. Budgets are already planned.
      Option 2: Ask Azure support for App Service quota (free trial is usually refused).
      Option 3: Run only App 3 (VM) and the SQL parts now; do Apps 1-2 on the company tenant.
EOF
fi
