#!/bin/bash
# Check that the tag is the release of this commit, then export the Rust environment for later steps.
set -euo pipefail
set -a
# shellcheck source=/dev/null
. ./release.env
set +a
: "${APP_NAME:?release.env: APP_NAME}" "${APP_PROJECT:?release.env: APP_PROJECT}"
manifest=${APP_MANIFEST:-Cargo.toml}
version=$(sed -n '/^\[package\]/,/^\[[^p]/s/^version = "\([0-9][0-9.]*\)"$/\1/p' "$manifest" | head -n 1)
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "No release version in $manifest" >&2; exit 1; }
[[ $TAG == "${APP_TAG_PREFIX:-v}$version" ]] || { echo "Tag $TAG does not match ${APP_TAG_PREFIX:-v}$version" >&2; exit 1; }
[[ $(git rev-parse "refs/tags/$TAG^{commit}") == $(git rev-parse HEAD) ]] || { echo "Tag $TAG is not at HEAD" >&2; exit 1; }
git merge-base --is-ancestor HEAD "origin/$MAIN_BRANCH" || { echo "Tag $TAG is not in $MAIN_BRANCH" >&2; exit 1; }

target_dir="$HOME/Library/Caches/$APP_PROJECT/cargo-target"
mkdir -p "$target_dir"
{
  echo "CARGO_TARGET_DIR=$target_dir"
  echo "RUSTUP_TOOLCHAIN=$TOOLCHAIN"
  echo 'RUSTC_WRAPPER=/opt/homebrew/bin/sccache'
  echo "SCCACHE_DIR=$HOME/Library/Caches/sccache"
  echo 'SCCACHE_CACHE_SIZE=20G'
} >> "$GITHUB_ENV"
echo /opt/homebrew/opt/rustup/bin >> "$GITHUB_PATH"
printf 'version=%s\nname=%s\n' "$version" "$APP_NAME" >> "$GITHUB_OUTPUT"
