#!/bin/sh
set -eu
printf '%s\n' "$REQUIRED_CONTEXTS" | grep -q '[^[:space:]]' || { echo 'At least one required CI context is required.' >&2; exit 1; }
case "$TIMEOUT_SECONDS" in ''|*[!0-9]*) echo 'Invalid timeout.' >&2; exit 1;; esac
api="${SERVER_URL%/}/api/v1/repos/$REPOSITORY"
request() { curl --fail-with-body --silent --show-error -H "Authorization: Bearer $TOKEN" "$@"; }
verify_pr() {
  pr="$(request "$api/pulls/$PR_NUMBER")"
  printf '%s' "$pr" | jq -e --arg author "$RELEASE_AUTHOR" --arg repo "$REPOSITORY" --arg head "$EXPECTED_HEAD" --arg base "$EXPECTED_BASE" '
    .state == "open" and (.draft // false | not) and .title == "Release (main)" and .user.login == $author and
    .head.ref == "release/main" and .head.repo.full_name == $repo and .head.sha == $head and
    .base.ref == "main" and .base.sha == $base
  ' >/dev/null || { echo 'Release PR or main changed.' >&2; exit 1; }
}
git add -A
[ "$(git write-tree)" = "$EXPECTED_TREE" ] || { echo 'Release tree differs from Sampo output on trusted main.' >&2; exit 1; }
verify_pr
self_context="${GITHUB_WORKFLOW:?} / ${GITHUB_JOB:?} (${GITHUB_EVENT_NAME:?})"
elapsed=0
while :; do
  verify_pr
  status="$(request "$api/commits/$EXPECTED_HEAD/status")"
  if printf '%s' "$status" | jq -e --arg self "$self_context" '[.statuses[]? | select(.context != $self)] | length > 0 and all(.[]; .status == "success" or .status == "skipped")' >/dev/null; then
    all_ok=true
    while IFS= read -r context; do
      [ -z "$context" ] && continue
      if ! printf '%s' "$status" | jq -e --arg context "$context" 'any(.statuses[]?; .context == $context and .status == "success")' >/dev/null; then
        all_ok=false
      fi
    done <<EOF_CONTEXTS
$REQUIRED_CONTEXTS
EOF_CONTEXTS
    [ "$all_ok" = false ] || break
  fi
  [ "$elapsed" -lt "$TIMEOUT_SECONDS" ] || { echo 'Timed out waiting for CI.' >&2; exit 1; }
  sleep 10
  elapsed=$((elapsed + 10))
done
verify_pr
payload="$(jq -cn --arg sha "$EXPECTED_HEAD" '{event:"APPROVED",commit_id:$sha}')"
response="$(mktemp)"
trap 'rm -f "$response"' EXIT HUP INT TERM
if ! request -X POST -H 'Content-Type: application/json' --data "$payload" "$api/pulls/$PR_NUMBER/reviews" > "$response"; then
  cat "$response" >&2
  exit 1
fi
verify_pr
payload="$(jq -cn --arg sha "$EXPECTED_HEAD" '{Do:"fast-forward-only",head_commit_id:$sha}')"
if ! request -X POST -H 'Content-Type: application/json' --data "$payload" "$api/pulls/$PR_NUMBER/merge" > "$response"; then
  cat "$response" >&2
  exit 1
fi
printf 'Merged verified release PR #%s at %s.\n' "$PR_NUMBER" "$EXPECTED_HEAD"
