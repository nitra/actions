#!/bin/sh
set -eu
[ "${GITHUB_EVENT_NAME:-}" = pull_request_target ] || { echo 'Expected pull_request_target.' >&2; exit 1; }
case "$PR_NUMBER" in ''|*[!0-9]*) echo 'Invalid PR number.' >&2; exit 1;; esac
[ -n "$TOKEN" ] && [ -n "$RELEASE_AUTHOR" ] || exit 1
api="${SERVER_URL%/}/api/v1/repos/$REPOSITORY"
pr="$(curl --fail-with-body --silent --show-error -H "Authorization: Bearer $TOKEN" "$api/pulls/$PR_NUMBER")"
printf '%s' "$pr" | jq -e --arg author "$RELEASE_AUTHOR" --arg repo "$REPOSITORY" '
  .state == "open" and (.draft // false | not) and .title == "Release (main)" and .user.login == $author and
  .head.ref == "release/main" and .head.repo.full_name == $repo and .base.ref == "main"
' >/dev/null || { echo 'PR is not the expected Sampo release.' >&2; exit 1; }
head="$(printf '%s' "$pr" | jq -er '.head.sha')"
base="$(printf '%s' "$pr" | jq -er '.base.sha')"
[ "$base" = "$(git rev-parse HEAD)" ] || { echo 'Checked out main is stale.' >&2; exit 1; }
git fetch --no-tags origin refs/heads/release/main
[ "$head" = "$(git rev-parse FETCH_HEAD)" ] || { echo 'Release head changed.' >&2; exit 1; }
[ "$(git rev-list --parents -n 1 "$head")" = "$head $base" ] || { echo 'Release must be one commit directly on current main.' >&2; exit 1; }
tree="$(git rev-parse "$head^{tree}")"
printf 'head=%s\nbase=%s\ntree=%s\n' "$head" "$base" "$tree" >> "$GITHUB_OUTPUT"
