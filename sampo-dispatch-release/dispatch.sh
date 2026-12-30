#!/bin/sh
# Forgejo may not start a workflow for a tag pushed with an Actions token, so dispatch explicitly.
# Only a tag on this exact commit counts: an older release must never be published again.
set -eu
: "${PACKAGES:?packages are required}" "${WORKFLOWS:?workflows are required}"
git fetch --quiet --tags origin
head="$(git rev-parse HEAD)"
printf '%s\n' "$PACKAGES" | while read -r item; do
  [ -n "$item" ] || continue
  package="${item%%:*}"
  manifest="${item#*:}"
  [ "$package" != "$item" ] && [ -f "$manifest" ] || { echo "Expected package:path/to/Cargo.toml, got: $item" >&2; exit 1; }
  version="$(sed -n '/^\[package\]/,/^\[[^p]/s/^version = "\([^"]*\)".*/\1/p' "$manifest" | head -n 1)"
  [ -n "$version" ] || { echo "No package version in $manifest" >&2; exit 1; }
  tag="${package}-v${version}"
  commit="$(git rev-parse --verify --quiet "refs/tags/${tag}^{commit}" || true)"
  if [ "$commit" != "$head" ]; then
    echo "${tag}: no release at this commit"
    continue
  fi
  payload="$(jq -cn --arg ref "$REF" --arg tag "$tag" '{ref: $ref, inputs: {tag: $tag}}')"
  printf '%s\n' "$WORKFLOWS" | while read -r workflow; do
    [ -n "$workflow" ] || continue
    curl --fail-with-body --silent --show-error -X POST \
      -H "Authorization: Bearer ${TOKEN}" -H 'Content-Type: application/json' \
      --data "$payload" \
      "${SERVER_URL%/}/api/v1/repos/${REPOSITORY}/actions/workflows/${workflow}/dispatches"
    echo "${tag}: dispatched ${workflow}"
  done
done
