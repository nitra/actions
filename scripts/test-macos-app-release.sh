#!/bin/sh
set -eu
root="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT HUP INT TERM
mkdir -p "$tmp/bin" "$tmp/repo" "$tmp/updater/scripts" "$tmp/home"
cat > "$tmp/bin/cargo" <<'EOF'
#!/bin/sh
printf '{"packages":[{"name":"n7n-app-updater","manifest_path":"%s/Cargo.toml"}]}\n' "$UPDATER"
EOF
cat > "$tmp/updater/scripts/config.sh" <<'EOF'
set -a
. ./release.env
set +a
export APP_ASSET=${APP_ASSET:-$APP_BIN} APP_ASSETS_DIR=${APP_ASSETS_DIR:-dist-release/assets}
EOF
cat > "$tmp/updater/scripts/release-macos-dmg.sh" <<'EOF'
#!/bin/sh
set -eu
mkdir -p "$APP_ASSETS_DIR"
echo dmg > "$APP_ASSETS_DIR/${APP_ASSET}_$1_arm64.dmg"
echo archive > "$APP_ASSETS_DIR/${APP_ASSET}_$1_arm64.app.tar.gz"
EOF
cat > "$tmp/updater/scripts/publish-update.py" <<'EOF'
#!/bin/sh
test -f "$2/${APP_ASSET}_$1_arm64.app.tar.gz"
EOF
chmod +x "$tmp/bin/cargo" "$tmp/updater/scripts/"*
cd "$tmp/repo"
git init -q
git config user.name test
git config user.email test@example.invalid
printf 'APP_NAME=App\nAPP_BIN=app\nAPP_PROJECT=app\nAPP_TAG_PREFIX=app-v\n' > release.env
printf '[package]\nname = "app"\nversion = "1.2.3"\n' > Cargo.toml
git add .
git commit -qm initial
git tag app-v1.2.3
git update-ref refs/remotes/origin/main HEAD
export HOME="$tmp/home" UPDATER="$tmp/updater" PATH="$tmp/bin:$PATH"
export GITHUB_ENV="$tmp/env" GITHUB_PATH="$tmp/path" GITHUB_OUTPUT="$tmp/output"
prepare() { : > "$GITHUB_OUTPUT"; TAG="$1" MAIN_BRANCH=main TOOLCHAIN=1.100.0 bash "$root/macos-app-release/prepare.sh"; }
build() { : > "$GITHUB_OUTPUT"; VERSION=1.2.3 bash "$root/macos-app-release/build.sh"; }
prepare app-v1.2.3
grep -Fxq 'version=1.2.3' "$GITHUB_OUTPUT"
grep -Fxq 'name=App' "$GITHUB_OUTPUT"
grep -Fxq 'RUSTUP_TOOLCHAIN=1.100.0' "$GITHUB_ENV"
if prepare app-v1.2.4 2>/dev/null; then echo 'Wrong tag unexpectedly passed' >&2; exit 1; fi
build
grep -Fxq 'dist-release/assets/app_1.2.3_arm64.dmg' "$GITHUB_OUTPUT"
test "$(wc -l < dist-release/assets/SHA256SUMS)" -eq 2
# Assets of another build are never mixed in or removed.
if build 2>/dev/null; then echo 'Existing assets unexpectedly passed' >&2; exit 1; fi
test -f dist-release/assets/app_1.2.3_arm64.dmg
# The tag must point at HEAD and be merged into main.
git commit -q --allow-empty -m next
if prepare app-v1.2.3 2>/dev/null; then echo 'Stale tag unexpectedly passed' >&2; exit 1; fi
git tag -f app-v1.2.3 >/dev/null
if prepare app-v1.2.3 2>/dev/null; then echo 'Unmerged tag unexpectedly passed' >&2; exit 1; fi
