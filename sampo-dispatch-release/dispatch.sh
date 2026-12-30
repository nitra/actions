#!/bin/sh
# Forgejo may not start a workflow for a tag pushed with an Actions token, so dispatch explicitly.
# Only a tag on this exact commit counts: an older release must never be published again.
set -eu
: "${PACKAGES:?packages are required}" "${WORKFLOWS:?workflows are required}"
git fetch --quiet --tags origin
head="$(git rev-parse HEAD)"
api="${SERVER_URL%/}/api/v1/repos/${REPOSITORY}"
response="$(mktemp)"
trap 'rm -f "$response"' EXIT HUP INT TERM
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
  if [ "${SKIP_RELEASED:-false}" = true ]; then
    status="$(curl --silent --show-error -o "$response" -w '%{http_code}' -H "Authorization: Bearer ${TOKEN}" "${api}/releases/tags/${tag}")"
    case "$status" in
      404) ;;
      # A draft is an unfinished publication: dispatch again to complete it.
      200) if jq -e '.draft == false' "$response" >/dev/null; then echo "${tag}: already released"; continue; fi ;;
      *) cat "$response" >&2; exit 1 ;;
    esac
  fi
  payload="$(jq -cn --arg ref "$REF" --arg tag "$tag" '{ref: $ref, inputs: {tag: $tag}}')"
  printf '%s\n' "$WORKFLOWS" | while read -r workflow; do
    [ -n "$workflow" ] || continue
    curl --fail-with-body --silent --show-error -X POST \
      -H "Authorization: Bearer ${TOKEN}" -H 'Content-Type: application/json' \
      --data "$payload" \
      "${api}/actions/workflows/${workflow}/dispatches"
    echo "${tag}: dispatched ${workflow}"
  done
done
