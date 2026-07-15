#!/usr/bin/env bash
# 07:00 --> the final output, one push notification.
set -uo pipefail
source "${HOME}/pipeline-state/.env"
S="${HOME}/pipeline-state/run/last-night.json"
[[ -f "$S" ]] || { curl -s -H "Title: Night did not run" -d "Check night-preflight." "${NTFY_TOPIC}"; exit 0; }

att=$(jq -r .attempted "$S"); pr=$(jq -r .pr "$S")
fail=$(jq -r .failed "$S"); part=$(jq -r '.partial // 0' "$S"); spend=$(jq -r '.spend // 0' "$S")

cpp="n/a"; [[ "$pr" -gt 0 ]] && cpp=$(printf '$%.2f' "$(echo "$spend / $pr" | bc -l)")

prs=$(curl -fsS -H "Authorization: Bearer ${GITHUB_TOKEN}" \
  "https://api.github.com/repos/${GITHUB_REPO}/pulls?state=open&sort=created&direction=desc&per_page=10" \
  | jq -r '.[] | select(.created_at > (now - 43200 | todate)) | "#\(.number) \(.title)"' | head -10)

curl -s -H "Title: Night: ${pr} PR / ${att} tried / \$${spend}" -H "Tags: robot" \
  -d "$(printf 'green %s · failed %s · partial %s\nspend $%s of $%s · cost/PR %s\n\n%s' \
        "$pr" "$fail" "$part" "$spend" "${NIGHT_BUDGET_USD}" "$cpp" "${prs:-no PRs}")" \
  "${NTFY_TOPIC}"