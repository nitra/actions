#!/bin/sh
set -eu
root="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT HUP INT TERM
mkdir -p "$tmp/bin" "$tmp/repo/crates/app"
cat > "$tmp/bin/curl" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$CURL_LOG"
exit "${CURL_STATUS:-0}"
EOF
chmod +x "$tmp/bin/curl"
cd "$tmp/repo"
git init -q
git config user.name test
git config user.email test@example.invalid
printf '[package]\nname = "app"\nversion = "1.2.3"\n\n[dependencies.x]\nversion = "9.9.9"\n' > crates/app/Cargo.toml
printf '[package]\nversion = "0.1.0"\nname = "lib"\n' > Cargo.toml
git add .
git commit -qm initial
git init -q --bare "$tmp/remote.git"
git remote add origin "$tmp/remote.git"
run() {
  : > "$tmp/log"
  PACKAGES="$1" WORKFLOWS="$2" TOKEN=dummy REF=main SERVER_URL=https://forgejo.example REPOSITORY=owner/repo \
    CURL_LOG="$tmp/log" CURL_STATUS="${3:-0}" PATH="$tmp/bin:$PATH" sh "$root/sampo-dispatch-release/dispatch.sh"
}
# Without a tag nothing is dispatched.
run app:crates/app/Cargo.toml publish.yml
test ! -s "$tmp/log"
# Every workflow is dispatched for the tag at HEAD only.
git tag app-v1.2.3
run 'app:crates/app/Cargo.toml
lib:Cargo.toml' 'macos.yml
web.yml'
test "$(wc -l < "$tmp/log")" -eq 2
grep -F 'repos/owner/repo/actions/workflows/macos.yml/dispatches' "$tmp/log" | grep -Fq '{"ref":"main","inputs":{"tag":"app-v1.2.3"}}'
grep -Fq 'workflows/web.yml/dispatches' "$tmp/log"
# API and configuration errors fail the job.
if run app:crates/app/Cargo.toml publish.yml 22; then echo 'API error unexpectedly passed' >&2; exit 1; fi
if run app:missing/Cargo.toml publish.yml 2>/dev/null; then echo 'Missing manifest unexpectedly passed' >&2; exit 1; fi
if run app publish.yml 2>/dev/null; then echo 'Malformed package unexpectedly passed' >&2; exit 1; fi
# A tag of an older commit is never published again.
git commit -q --allow-empty -m next
run app:crates/app/Cargo.toml publish.yml
test ! -s "$tmp/log"
