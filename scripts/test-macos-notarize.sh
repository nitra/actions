#!/bin/sh
set -eu
root="$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)"
test_dir="$(mktemp -d)"
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM
mkdir "$test_dir/bin"
cat > "$test_dir/bin/xcrun" <<'MOCK'
#!/bin/sh
printf '%s\n' "$*" >> "$CALLS"
case "$1 $2" in
  'notarytool submit') if [ ! -f "$TEST_ROOT/retried" ]; then touch "$TEST_ROOT/retried"; echo 'deadlineExceeded' >&2; exit 1; fi; printf '{"id":"12345678-1234-1234-1234-123456789abc"}\n' ;;
  'notarytool wait') if [ ! -f "$TEST_ROOT/wait-retried" ]; then touch "$TEST_ROOT/wait-retried"; echo timeout >&2; exit 1; fi; printf '{"status":"%s"}\n' "${TEST_STATUS:-Accepted}" ;;
esac
MOCK
chmod +x "$test_dir/bin/xcrun"
printf 'dmg' > "$test_dir/test.dmg"
export TEST_ROOT="$test_dir" PATH="$test_dir/bin:$PATH" CALLS="$test_dir/calls" NOTARY_DMG="$test_dir/test.dmg" NOTARY_PROFILE=test NOTARY_STATE="$test_dir/state" NOTARY_DELAY=0 DEVELOPER_DIR=/fake GITHUB_OUTPUT="$test_dir/output"
bash "$root/macos-notarize/notarize.sh"
bash "$root/macos-notarize/notarize.sh"
test "$(grep -c '^notarytool submit ' "$CALLS")" = 2
test "$(grep -c '^notarytool wait ' "$CALLS")" = 3
printf 'different' > "$NOTARY_DMG"
if bash "$root/macos-notarize/notarize.sh"; then echo 'Changed DMG was accepted' >&2; exit 1; fi

printf 'dmg' > "$NOTARY_DMG"
export TEST_STATUS=Invalid
if bash "$root/macos-notarize/notarize.sh"; then echo 'Invalid submission was accepted' >&2; exit 1; fi
test "$(grep -c '^stapler staple ' "$CALLS")" = 2
