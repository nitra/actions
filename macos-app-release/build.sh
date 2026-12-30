#!/bin/bash
# Build and publish with the scripts of the n7n-app-updater version pinned in Cargo.lock,
# so the published update always matches the updater inside the app.
set -euo pipefail
updater=$(cargo metadata --locked --format-version 1 |
  jq -er '[.packages[] | select(.name == "n7n-app-updater")] | if length == 1 then .[0].manifest_path else error("expected one n7n-app-updater package") end')
scripts=$(dirname "$updater")/scripts
# shellcheck source=/dev/null
. "$scripts/config.sh"
# actions/checkout removes files of earlier runs, so an existing directory is unexpected.
[[ ! -e $APP_ASSETS_DIR ]] || { echo "Release assets already exist: $APP_ASSETS_DIR" >&2; exit 1; }
"$scripts/release-macos-dmg.sh" "$VERSION"
"$scripts/publish-update.py" "$VERSION" "$APP_ASSETS_DIR"
base="${APP_ASSET}_${VERSION}_arm64"
(cd "$APP_ASSETS_DIR" && shasum -a 256 "$base.dmg" "$base.app.tar.gz" > SHA256SUMS)
{
  echo 'files<<FILES'
  printf '%s\n' "$APP_ASSETS_DIR/$base.dmg" "$APP_ASSETS_DIR/$base.app.tar.gz" "$APP_ASSETS_DIR/SHA256SUMS"
  echo FILES
} >> "$GITHUB_OUTPUT"
