#!/bin/sh
# Print the pinned Sampo binary for this runner. Digests come from SHA256SUMS of the fork release.
# `sampo-release-automerge` rebuilds release PRs with the same commit: update both together.
set -eu
commit=6ab3723cb9bf72ed103ccba690c7d5ccab41f0a9
case "$(uname -s)-$(uname -m)" in
  Darwin-arm64)
    target=aarch64-apple-darwin
    sha256=1d010d8e5e9a19daf7331e38804a96291cdf0f232430fbc301dd83913fc49742 ;;
  Darwin-x86_64)
    target=x86_64-apple-darwin
    sha256=81bd8cbb13db4af9ac90746271f59313228bf999192b86d0afe0d37ba5749be1 ;;
  Linux-aarch64 | Linux-arm64)
    target=aarch64-unknown-linux-gnu
    sha256=b838ff4a03353a9f031a058cf1eb54b9cd0edec8ef0d0f6a137a3e6e341f79a7 ;;
  Linux-x86_64)
    target=x86_64-unknown-linux-gnu
    sha256=e74fd98d8056780a71ae34afd059741f23040b9b661ddb5cb18a3fdff01d46d1 ;;
  *) echo "No pinned Sampo binary for $(uname -s) $(uname -m)" >&2; exit 1 ;;
esac
{
  printf 'url=https://github.com/vitaliytv/sampo/releases/download/fork-%s/sampo-github-action-%s\n' "$commit" "$target"
  printf 'sha256=%s\n' "$sha256"
  printf 'api-url=%s/api/v1\n' "${SERVER_URL%/}"
} >> "$GITHUB_OUTPUT"
