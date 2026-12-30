#!/bin/sh
set -eu
root="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT HUP INT TERM
commit="$(sed -n 's/^commit=//p' "$root/sampo/select.sh")"
for action in sampo sampo-release-automerge; do
  grep -Fq "sampo-github-action@$commit" "$root/$action/action.yml"
done
cat > "$tmp/uname" <<'EOF'
#!/bin/sh
case "$1" in -s) echo "$MOCK_OS" ;; -m) echo "$MOCK_ARCH" ;; esac
EOF
chmod +x "$tmp/uname"
select_binary() {
  : > "$tmp/output"
  MOCK_OS="$1" MOCK_ARCH="$2" SERVER_URL=https://forgejo.example/ GITHUB_OUTPUT="$tmp/output" PATH="$tmp:$PATH" sh "$root/sampo/select.sh"
}
for item in Darwin:arm64:aarch64-apple-darwin Darwin:x86_64:x86_64-apple-darwin Linux:aarch64:aarch64-unknown-linux-gnu Linux:x86_64:x86_64-unknown-linux-gnu; do
  rest="${item#*:}"
  select_binary "${item%%:*}" "${rest%%:*}"
  grep -Fxq "url=https://github.com/vitaliytv/sampo/releases/download/fork-$commit/sampo-github-action-${rest#*:}" "$tmp/output"
  grep -Eq '^sha256=[0-9a-f]{64}$' "$tmp/output"
  grep -Fxq 'api-url=https://forgejo.example/api/v1' "$tmp/output"
done
if select_binary FreeBSD arm64 2>/dev/null; then echo 'Unknown platform unexpectedly passed' >&2; exit 1; fi
