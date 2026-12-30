#!/usr/bin/env bash
# bootstrap.sh - one-off platform bootstrap. Run by a human OWNER in Azure Cloud Shell (Bash).
#
# What it does:
#   1. Reads bootstrap/config.env
#   2. Looks up the GitHub org + 4 repo IDs and works out each repo's OIDC subject format
#   3. Deploys bootstrap/main.bicep at subscription scope (RGs, ACR, identities, roles, budget)
#   4. Creates GitHub environments (with "main only" / "v* tags only" deployment rules)
#   5. Writes the IDs the workflows need into GitHub repo + environment VARIABLES (not secrets:
#      client/tenant/subscription IDs are identifiers, not passwords - OIDC has no password)
#
# Prerequisites: az (logged in as Owner), gh (run: gh auth login), the 4 repos already exist.
# Usage: cd platform-bicep-kit && bash scripts/bootstrap.sh
set -euo pipefail

cd "$(dirname "$0")/.."
[ -f bootstrap/config.env ] || { echo "Copy bootstrap/config.env.example to bootstrap/config.env and fill it in."; exit 1; }
# shellcheck disable=SC1091
source bootstrap/config.env

KIT=platform-bicep-kit
HELLO="cust-${CODE}-hello"; NOTES="cust-${CODE}-notes"; KUMA="cust-${CODE}-kuma"
REPOS=("$KIT" "$HELLO" "$NOTES" "$KUMA")
# Extra Web Starter apps: one name per line in bootstrap/starters.txt
mapfile -t STARTERS < <(grep -E '^[a-z0-9]+$' bootstrap/starters.txt || true)
for s in "${STARTERS[@]}"; do REPOS+=("cust-${CODE}-$s"); done
STARTERS_JSON=$(printf '%s\n' "${STARTERS[@]}" | jq -Rnc '[inputs | select(length > 0)]')

step() { printf '\n\033[1m[%s] %s\033[0m\n' "$(date +%H:%M:%S)" "$*"; }

step "Checking sign-ins"
az account show --query "{subscription:name, user:user.name}" -o table
gh auth status >/dev/null 2>&1 || { echo "Run: gh auth login   (choose GitHub.com, HTTPS, login with browser/device code)"; exit 1; }
ME_ID=$(az ad signed-in-user show --query id -o tsv)
ME_UPN=$(az ad signed-in-user show --query userPrincipalName -o tsv)
SUB_ID=$(az account show --query id -o tsv)
TENANT_ID=$(az account show --query tenantId -o tsv)
echo "  You: $ME_UPN ($ME_ID)"

step "Looking up GitHub IDs and OIDC subject format"
ORG_ID=$(gh api "orgs/$GITHUB_ORG" --jq .id)
echo "  org $GITHUB_ORG id=$ORG_ID"
REPOS_JSON="{"
for r in "${REPOS[@]}"; do
  info=$(gh api "repos/$GITHUB_ORG/$r" --jq '[.id, .created_at, .visibility] | @tsv') || { echo "  Repo $GITHUB_ORG/$r not found - create it first (guide Section J)."; exit 1; }
  rid=$(cut -f1 <<<"$info"); created=$(cut -f2 <<<"$info"); vis=$(cut -f3 <<<"$info")
  case "$IMMUTABLE_SUBJECTS" in
    true|false) imm=$IMMUTABLE_SUBJECTS ;;
    *) if [[ "$created" > "2026-07-15T23:59:59Z" ]]; then imm=true; else imm=false; fi ;;
  esac
  echo "  $r id=$rid created=$created visibility=$vis immutableSubject=$imm"
  echo "    GitHub's own view of the subject template:"
  gh api "repos/$GITHUB_ORG/$r/actions/oidc/customization/sub" 2>/dev/null | sed 's/^/      /' || echo "      (not readable - fine)"
  REPOS_JSON+="\"$r\":{\"id\":\"$rid\",\"immutable\":$imm},"
done
REPOS_JSON="${REPOS_JSON%,}}"

step "Deploying bootstrap/main.bicep (subscription scope) - 3 to 6 minutes"
az deployment sub create \
  --name "bootstrap-$CODE" \
  --location "$LOCATION" \
  --template-file bootstrap/main.bicep \
  --parameters code="$CODE" location="$LOCATION" githubOrg="$GITHUB_ORG" githubOrgId="$ORG_ID" \
               repos="$REPOS_JSON" alertEmail="$ALERT_EMAIL" budgetAmount="$BUDGET" starters="$STARTERS_JSON" \
  --query properties.outputs -o json > bootstrap/outputs.json
ACR=$(jq -r .acrLoginServer.value bootstrap/outputs.json)
echo "  ACR login server: $ACR"

idfield() { jq -r --arg r "$1" --arg t "$2" --arg f "$3" '.identities.value[] | select(.repo==$r and .target==$t) | .[$f]' bootstrap/outputs.json; }

make_env() { # repo env pattern type(branch|tag)
  local repo=$1 env=$2 pattern=$3 type=$4
  if ! gh api -X PUT "repos/$GITHUB_ORG/$repo/environments/$env" --input - >/dev/null 2>/tmp/envErr <<EOF
{"deployment_branch_policy":{"protected_branches":false,"custom_branch_policies":true}}
EOF
  then
    echo "  !! Could not create environment '$env' on $repo: $(cat /tmp/envErr)"
    echo "     Private repos on GitHub Free cannot use environments. Use GitHub Team, or make the test repos public (guide Section J)."
    exit 1
  fi
  gh api -X POST "repos/$GITHUB_ORG/$repo/environments/$env/deployment-branch-policies" \
     -f name="$pattern" -f type="$type" >/dev/null 2>&1 || true   # already exists = fine
  echo "  environment $repo/$env  (only $type '$pattern' may deploy)"
}

setvar()    { gh variable set "$2" --repo "$GITHUB_ORG/$1" --body "$3" >/dev/null && echo "  var  $1: $2"; }
setenvvar() { gh variable set "$3" --repo "$GITHUB_ORG/$1" --env "$2" --body "$4" >/dev/null && echo "  var  $1 [$2]: $3"; }

step "Configuring GitHub environments and variables"
for r in "${REPOS[@]}"; do
  setvar "$r" AZURE_TENANT_ID "$TENANT_ID"
  setvar "$r" AZURE_SUBSCRIPTION_ID "$SUB_ID"
  setvar "$r" ACR_LOGIN_SERVER "$ACR"
  setvar "$r" CODE "$CODE"
  setvar "$r" ALERT_EMAIL "$ALERT_EMAIL"
done

# Kit: publish on v* tags only
make_env "$KIT" publish 'v*' tag
setenvvar "$KIT" publish AZURE_CLIENT_ID "$(idfield "$KIT" publish clientId)"

# App repos
for r in "${REPOS[@]:1}"; do
  app=${r##*-}
  setvar "$r" AZURE_RG "rg-cust-${CODE}-${app}-prod"
  setvar "$r" AZURE_CLIENT_ID_PLAN "$(idfield "$r" plan clientId)"
  make_env "$r" infra main branch
  setenvvar "$r" infra AZURE_CLIENT_ID "$(idfield "$r" infra clientId)"
done

setvar "$HELLO" WEBAPP_NAME "app-cust-${CODE}-hello-prod"
make_env "$HELLO" production main branch
setenvvar "$HELLO" production AZURE_CLIENT_ID "$(idfield "$HELLO" production clientId)"
setvar "$HELLO" PRODUCTION_PRINCIPAL_ID "$(idfield "$HELLO" production principalId)"

for s in "${STARTERS[@]}"; do
  r="cust-${CODE}-$s"
  setvar "$r" WEBAPP_NAME "app-cust-${CODE}-${s}-prod"
  make_env "$r" production main branch
  setenvvar "$r" production AZURE_CLIENT_ID "$(idfield "$r" production clientId)"
  setvar "$r" PRODUCTION_PRINCIPAL_ID "$(idfield "$r" production principalId)"
done

step "Turning on GitHub protection in every repo"
for r in "${REPOS[@]}"; do
  gh api -X PUT "repos/$GITHUB_ORG/$r/vulnerability-alerts" --silent
  gh api -X PATCH "repos/$GITHUB_ORG/$r" --silent --input - <<EOF
{"allow_merge_commit":false,"allow_rebase_merge":false,"delete_branch_on_merge":true,"security_and_analysis":{"secret_scanning":{"status":"enabled"},"secret_scanning_push_protection":{"status":"enabled"}}}
EOF
  echo "  $r: $(gh api "repos/$GITHUB_ORG/$r" --jq '.security_and_analysis | "secret scanning \(.secret_scanning.status), push protection \(.secret_scanning_push_protection.status)"')"
done

setvar "$NOTES" WEBAPP_NAME "app-cust-${CODE}-notes-prod"
make_env "$NOTES" staging main branch
make_env "$NOTES" production main branch
setenvvar "$NOTES" staging AZURE_CLIENT_ID "$(idfield "$NOTES" staging clientId)"
setenvvar "$NOTES" production AZURE_CLIENT_ID "$(idfield "$NOTES" production clientId)"
setvar "$NOTES" STAGING_PRINCIPAL_ID "$(idfield "$NOTES" staging principalId)"
setvar "$NOTES" PRODUCTION_PRINCIPAL_ID "$(idfield "$NOTES" production principalId)"
setvar "$NOTES" SQL_ADMIN_LOGIN "$ME_UPN"
setvar "$NOTES" SQL_ADMIN_OBJECT_ID "$ME_ID"

setvar "$KUMA" VM_NAME "vm-cust-${CODE}-kuma-prod"
setvar "$KUMA" DNS_LABEL "kuma-${CODE}-$(echo -n "$SUB_ID" | sha1sum | cut -c1-6)"
make_env "$KUMA" vm-ops main branch
setenvvar "$KUMA" vm-ops AZURE_CLIENT_ID "$(idfield "$KUMA" vm-ops clientId)"
setvar "$KUMA" VMOPS_PRINCIPAL_ID "$(idfield "$KUMA" vm-ops principalId)"

step "Done. Identities created:"
jq -r '.identities.value[] | "  \(.name)\n      subject: \(.subject)"' bootstrap/outputs.json

cat <<EOF

NEXT (guide Section M):
  1. In EACH of the 3 app repos, replace __ACR_LOGIN_SERVER__ in bicepconfig.json with:
       $ACR
     (in each app repo: bash scripts/set-registry.sh $ACR)
  2. Still to do by hand in Cloud Shell for the Kuma VM:  ssh-keygen + set SSH_PUBLIC_KEY variable
       ssh-keygen -t ed25519 -f ~/.ssh/kuma -N "" && gh variable set SSH_PUBLIC_KEY --repo $GITHUB_ORG/$KUMA < ~/.ssh/kuma.pub
  3. Tag the kit to publish modules:  git tag v0.1.0 && git push origin v0.1.0
  4. Protect main in every repo:  bash scripts/protect-main.sh
EOF
