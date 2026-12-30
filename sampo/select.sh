#!/bin/sh
# Print the pinned Sampo binary for this runner. Digests come from SHA256SUMS of the fork release:
# upstream sampo-github-action 0.25.1 plus changesets read in file name order, built also for ARM64.
# `sampo-release-automerge` uses this file too, so release PRs are rebuilt by the same Sampo.
set -eu
commit=fa9edfa79189c5a7c7b02f5f149dcf4955b45cd2
case "$(uname -s)-$(uname -m)" in
  Darwin-arm64)
    target=aarch64-apple-darwin
    sha256=d51dc4abb8b385949d408185277679911886161e5708d88c287ab812ffefbc67 ;;
  Darwin-x86_64)
    target=x86_64-apple-darwin
    sha256=dd2c88a5379844c574c753d6fbd3729d6e7183b49cd23c65c5294699ac4d651c ;;
  Linux-aarch64 | Linux-arm64)
    target=aarch64-unknown-linux-gnu
    sha256=ef1b3fc21fd89c0d74066e3a2b54ec46b766e4fc94509924ffea6368cc587000 ;;
  Linux-x86_64)
    target=x86_64-unknown-linux-gnu
    sha256=79b1cd5b4b6bb968e1f70b6ee7c01f735eab456659b807d1ce8f1a813d4be721 ;;
  *) echo "No pinned Sampo binary for $(uname -s) $(uname -m)" >&2; exit 1 ;;
esac
{
  printf 'url=https://github.com/vitaliytv/sampo/releases/download/fork-%s/sampo-github-action-%s\n' "$commit" "$target"
  printf 'sha256=%s\n' "$sha256"
  printf 'api-url=%s/api/v1\n' "${SERVER_URL%/}"
} >> "$GITHUB_OUTPUT"
