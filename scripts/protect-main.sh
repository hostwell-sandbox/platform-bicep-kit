#!/usr/bin/env bash
# protect-main.sh - classic branch protection on "main" in all four repos.
# Effect: nobody (admins included) can push straight to main. Every change is a pull request
# that someone OTHER than the last pusher must approve, and the CI checks must pass.
#
# Needs: GitHub Team (private repos) or public repos. Run AFTER the first push of each repo
# and AFTER the first CI run (so the check names exist).
# Usage: bash scripts/protect-main.sh
set -euo pipefail
cd "$(dirname "$0")/.."
# shellcheck disable=SC1091
source bootstrap/config.env

declare -A CHECKS=(
  [platform-bicep-kit]='"lint-and-build"'
  ["cust-${CODE}-hello"]='"test","bicep-plan"'
  ["cust-${CODE}-notes"]='"test","bicep-plan"'
  ["cust-${CODE}-kuma"]='"validate","bicep-plan"'
)

while read -r app; do CHECKS["cust-${CODE}-$app"]='"test","bicep-plan"'; done < <(grep -E '^[a-z0-9]+$' bootstrap/starters.txt || true)

for repo in "${!CHECKS[@]}"; do
  gh api -X PUT "repos/$GITHUB_ORG/$repo/branches/main/protection" --input - >/dev/null <<EOF
{
  "required_status_checks": { "strict": true, "contexts": [${CHECKS[$repo]}] },
  "enforce_admins": true,
  "required_pull_request_reviews": {
    "required_approving_review_count": 1,
    "dismiss_stale_reviews": true,
    "require_last_push_approval": true,
    "require_code_owner_reviews": true
  },
  "restrictions": null,
  "allow_force_pushes": false,
  "allow_deletions": false,
  "required_conversation_resolution": true
}
EOF
  echo "protected: $GITHUB_ORG/$repo main  (checks: ${CHECKS[$repo]})"
done
