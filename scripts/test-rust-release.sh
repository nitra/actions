#!/bin/sh
set -eu

root="$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)"
test_dir="$(mktemp -d)"
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

read_step() {
  action_file="$1"
  step_id="$2"
  ruby -ryaml -e '
    doc = YAML.load_file(ARGV.fetch(0))
    step = doc.fetch("runs").fetch("steps").find { |s| s["id"] == ARGV.fetch(1) }
    raise "missing step #{ARGV.fetch(1)} in #{ARGV.fetch(0)}" unless step
    puts step.fetch("run")
  ' "$action_file" "$step_id"
}

# --- 1. rust-ci tests ---
rust_ci_script="$(read_step "$root/rust-ci/action.yml" rust-ci)"
mock_rust_bin="$test_dir/rust-mock-bin"
mkdir -p "$mock_rust_bin"
rust_log="$test_dir/rust.log"

cat > "$mock_rust_bin/rustup" <<'EOF'
#!/bin/sh
set -eu
printf 'rustup %s\n' "$*" >> "$RUST_LOG"
case "${1:-}:${2:-}" in
  component:list)
    printf '%s\n' "${MOCK_COMPONENTS:-}"
    ;;
  target:list)
    printf '%s\n' "${MOCK_TARGETS:-}"
    ;;
esac
EOF

cat > "$mock_rust_bin/rustc" <<'EOF'
#!/bin/sh
set -eu
printf 'rustc %s\n' "$*" >> "$RUST_LOG"
printf 'rustc 1.100.0\n'
EOF

cat > "$mock_rust_bin/cargo" <<'EOF'
#!/bin/sh
set -eu
printf 'cargo %s\n' "$*" >> "$RUST_LOG"
EOF

cat > "$mock_rust_bin/sccache" <<'EOF'
#!/bin/sh
set -eu
printf 'sccache %s\n' "$*" >> "$RUST_LOG"
EOF

chmod +x "$mock_rust_bin/rustup" "$mock_rust_bin/rustc" "$mock_rust_bin/cargo" "$mock_rust_bin/sccache"

ci_work="$test_dir/ci-work"
mkdir -p "$ci_work"
ci_env="$test_dir/ci.env"
: > "$ci_env"
: > "$rust_log"
(
  cd "$ci_work"
  HOME="$test_dir/home" \
  RUNNER_TEMP="$test_dir/runner-temp" \
  GITHUB_ENV="$ci_env" \
  GITHUB_PATH="$test_dir/github.path" \
  CARGO_HOME="$test_dir/readonly-cargo" \
  RUSTUP_HOME="$test_dir/readonly-rustup" \
  RUST_LOG="$rust_log" \
  MOCK_COMPONENTS="rustfmt-aarch64-apple-darwin
clippy-aarch64-apple-darwin" \
  MOCK_TARGETS="" \
  WORKING_DIRECTORY="." \
  TOOLCHAIN="1.100.0" \
  COMPONENTS="rustfmt clippy" \
  TARGETS="wasm32-wasip3" \
  RUN_FMT="true" \
  RUN_CLIPPY="true" \
  RUN_CHECK="true" \
  RUN_BUILD="true" \
  RUN_TEST="true" \
  PACKAGES="" \
  USE_WORKSPACE="true" \
  EXCLUDES="n7n-plugin-host" \
  ALL_FEATURES="true" \
  FEATURES="" \
  ALL_TARGETS="true" \
  CLIPPY_ALL_TARGETS="" \
  TEST_ALL_TARGETS="false" \
  LOCKED="true" \
  CLIPPY_FLAGS="-D warnings" \
  TEST_TARGETS="--test sdl" \
  TEST_ARGS="--test-threads=1" \
  CACHE_KEY="rules/plugin-sdk" \
  USE_SCCACHE="true" \
  SCCACHE_CACHE_SIZE="20G" \
  PATH="$mock_rust_bin:/usr/bin:/bin" \
  sh -c "$rust_ci_script"
)

grep -Fq 'rustup toolchain install 1.100.0 --profile minimal --component rustfmt --component clippy --target wasm32-wasip3' "$rust_log"
grep -Fq 'cargo fmt --all -- --check' "$rust_log"
grep -Fq 'cargo clippy --workspace --exclude n7n-plugin-host --all-features --all-targets --locked -- -D warnings' "$rust_log"
grep -Fq 'cargo check --workspace --exclude n7n-plugin-host --all-features --all-targets --locked' "$rust_log"
grep -Fq 'cargo build --workspace --exclude n7n-plugin-host --all-features --all-targets --locked' "$rust_log"
grep -Fq 'cargo test --workspace --exclude n7n-plugin-host --all-features --locked --test sdl -- --test-threads=1' "$rust_log"

# Verify read-only CARGO_HOME/RUSTUP_HOME are redirected when non-writable.
mkdir -p "$test_dir/ro-cargo" "$test_dir/ro-rustup"
chmod 555 "$test_dir/ro-cargo" "$test_dir/ro-rustup"
ro_env="$test_dir/ro.env"
: > "$ro_env"
: > "$rust_log"
(
  cd "$ci_work"
  HOME="$test_dir/home" \
  RUNNER_TEMP="$test_dir/ro-temp" \
  GITHUB_ENV="$ro_env" \
  GITHUB_PATH="$test_dir/github.path" \
  CARGO_HOME="$test_dir/ro-cargo" \
  RUSTUP_HOME="$test_dir/ro-rustup" \
  RUST_LOG="$rust_log" \
  MOCK_COMPONENTS="rustfmt-aarch64
clippy-aarch64" \
  MOCK_TARGETS="" \
  WORKING_DIRECTORY="." \
  TOOLCHAIN="1.100.0" \
  COMPONENTS="rustfmt clippy" \
  TARGETS="" \
  RUN_FMT="true" \
  RUN_CLIPPY="false" \
  RUN_CHECK="false" \
  RUN_BUILD="false" \
  RUN_TEST="false" \
  PACKAGES="" \
  USE_WORKSPACE="true" \
  EXCLUDES="" \
  ALL_FEATURES="false" \
  FEATURES="" \
  ALL_TARGETS="true" \
  CLIPPY_ALL_TARGETS="" \
  TEST_ALL_TARGETS="" \
  LOCKED="true" \
  CLIPPY_FLAGS="" \
  TEST_TARGETS="" \
  TEST_ARGS="" \
  CACHE_KEY="none" \
  USE_SCCACHE="false" \
  SCCACHE_CACHE_SIZE="20G" \
  PATH="$mock_rust_bin:/usr/bin:/bin" \
  sh -c "$rust_ci_script"
)
chmod 755 "$test_dir/ro-cargo" "$test_dir/ro-rustup"
grep -Fq "CARGO_HOME=$test_dir/ro-temp/.cargo-home" "$ro_env"
! grep -Fq 'rustup toolchain install' "$rust_log"

# Verify partially writable RUSTUP_HOME (writable top dir, read-only toolchain bin) redirects to runner temp.
mkdir -p "$test_dir/partial-rustup/toolchains/1.100.0-aarch64-unknown-linux-gnu/bin" "$test_dir/partial-rustup/tmp"
chmod 555 "$test_dir/partial-rustup/toolchains/1.100.0-aarch64-unknown-linux-gnu/bin"
partial_env="$test_dir/partial.env"
: > "$partial_env"
: > "$rust_log"
(
  cd "$ci_work"
  HOME="$test_dir/home" \
  RUNNER_TEMP="$test_dir/partial-temp" \
  GITHUB_ENV="$partial_env" \
  GITHUB_PATH="$test_dir/github.path" \
  CARGO_HOME="$test_dir/ro-cargo" \
  RUSTUP_HOME="$test_dir/partial-rustup" \
  RUST_LOG="$rust_log" \
  MOCK_COMPONENTS="" \
  MOCK_TARGETS="" \
  WORKING_DIRECTORY="." \
  TOOLCHAIN="1.100.0" \
  COMPONENTS="rustfmt clippy" \
  TARGETS="" \
  RUN_FMT="true" \
  RUN_CLIPPY="false" \
  RUN_CHECK="false" \
  RUN_BUILD="false" \
  RUN_TEST="false" \
  PACKAGES="" \
  USE_WORKSPACE="true" \
  EXCLUDES="" \
  ALL_FEATURES="false" \
  FEATURES="" \
  ALL_TARGETS="true" \
  CLIPPY_ALL_TARGETS="" \
  TEST_ALL_TARGETS="" \
  LOCKED="true" \
  CLIPPY_FLAGS="" \
  TEST_TARGETS="" \
  TEST_ARGS="" \
  CACHE_KEY="none" \
  USE_SCCACHE="false" \
  SCCACHE_CACHE_SIZE="20G" \
  PATH="$mock_rust_bin:/usr/bin:/bin" \
  sh -c "$rust_ci_script"
)
chmod 755 "$test_dir/partial-rustup/toolchains/1.100.0-aarch64-unknown-linux-gnu/bin"
grep -Fq "RUSTUP_HOME=$test_dir/partial-temp/rustup-ci" "$partial_env"
grep -Fq 'rustup toolchain install 1.100.0 --profile minimal --component rustfmt --component clippy' "$rust_log"

# --- 2. release-plz-pr tests ---
rplz_pr_prep="$(read_step "$root/release-plz-pr/action.yml" prep)"
rplz_pr_run="$(read_step "$root/release-plz-pr/action.yml" release-pr)"

prep_out="$test_dir/prep.out"
: > "$prep_out"
if TOKEN='' FORGEJO_AUDIENCE='' SERVER_URL='https://git.7n.ai' REPOSITORY='rules/plugin-sdk' DRY_RUN='false' INFISICAL_SECRET_PATH='' INFISICAL_OIDC_AUDIENCE='' GITHUB_OUTPUT="$prep_out" sh -c "$rplz_pr_prep" 2>/dev/null; then
  echo "Expected missing token/audience to fail when dry-run is false." >&2
  exit 1
fi
TOKEN='' FORGEJO_AUDIENCE='u:3:test' SERVER_URL='https://git.7n.ai/' REPOSITORY='rules/plugin-sdk' DRY_RUN='false' INFISICAL_SECRET_PATH='/kellnr' INFISICAL_OIDC_AUDIENCE='' GITHUB_OUTPUT="$prep_out" sh -c "$rplz_pr_prep"
grep -Fx 'need-oidc-token=true' "$prep_out"
grep -Fx 'need-infisical=true' "$prep_out"
grep -Fx 'infisical-audience=git.7n.ai/rules/plugin-sdk' "$prep_out"

pr_mock_bin="$test_dir/pr-mock-bin"
mkdir -p "$pr_mock_bin"
cat > "$pr_mock_bin/release-plz" <<'EOF'
#!/bin/sh
set -eu
if [ "${1:-}" = "--version" ]; then
  printf 'release-plz 0.5.0\n'
  exit 0
fi
printf '%s\n' "$*" >> "$RPLZ_LOG"
case "${MOCK_RPLZ_MODE:-none}" in
  none)
    exit 0
    ;;
  one)
    sed 's/0\.1\.0/0.1.1/' Cargo.toml > Cargo.toml.tmp && mv Cargo.toml.tmp Cargo.toml
    printf '0.1.1\n' > CHANGELOG.md
    printf '* `pkg-a`: 0.1.0 -> 0.1.1\n'
    ;;
  two)
    sed 's/0\.1\.0/0.1.2/' Cargo.toml > Cargo.toml.tmp && mv Cargo.toml.tmp Cargo.toml
    mkdir -p crates/pkg-b
    printf '[package]\nname = "pkg-b"\nversion = "0.2.0"\n' > crates/pkg-b/Cargo.toml
    printf '0.1.2\n' > CHANGELOG.md
    printf '* `pkg-a`: 0.1.0 -> 0.1.2\n* `pkg-b`: 0.1.9 -> 0.2.0\n'
    ;;
  unexpected)
    printf 'bad\n' > stray.txt
    printf '* `pkg-a`: 0.1.0 -> 0.1.1\n'
    ;;
esac
EOF

cat > "$pr_mock_bin/curl" <<'EOF'
#!/bin/sh
set -eu
method='GET'
data=''
url=''
while [ "$#" -gt 0 ]; do
  case "$1" in
    -X) method="$2"; shift 2 ;;
    --data) data="$2"; shift 2 ;;
    -H) shift 2 ;;
    --fail|--fail-with-body|--silent|--show-error) shift ;;
    *) url="$1"; shift ;;
  esac
done
printf '%s %s %s\n' "$method" "$url" "$data" >> "$CURL_LOG"
if [ "$method" = GET ]; then
  printf '%s' "${EXISTING_PRS:-[]}"
else
  printf '{}'
fi
EOF
# Verify all Git network commands receive the token through ephemeral Git
# config. The test remote is local, so no HTTP server or real token is needed.
cat > "$pr_mock_bin/git" <<'EOF'
#!/bin/sh
set -eu
case "${1:-}" in
  fetch|ls-remote|push)
    test "${GIT_CONFIG_COUNT:-}" = 1
    test "${GIT_CONFIG_KEY_0:-}" = 'http.https://git.7n.ai/.extraheader'
    test "${GIT_CONFIG_VALUE_0:-}" = 'Authorization: Bearer dummy'
    printf '%s\n' "$1" >> "$GIT_AUTH_LOG"
    ;;
esac
exec "$REAL_GIT" "$@"
EOF
chmod +x "$pr_mock_bin/release-plz" "$pr_mock_bin/curl" "$pr_mock_bin/git"
real_git="$(command -v git)"

init_rplz_repo() {
  repo="$test_dir/$1"
  remote="$test_dir/$1.remote.git"
  meta="$test_dir/$1.meta"
  mkdir -p "$meta"
  git init -q "$repo"
  git -C "$repo" config user.name test
  git -C "$repo" config user.email test@example.invalid
  printf '[package]\nname = "pkg-a"\nversion = "0.1.0"\n' > "$repo/Cargo.toml"
  git -C "$repo" add Cargo.toml
  git -C "$repo" commit -qm 'feat: initial'
  git -C "$repo" branch -M main
  git init -q --bare "$remote"
  git -C "$repo" remote add origin "$remote"
  git -C "$repo" push -q origin main
  : > "$meta/curl.log"
  : > "$meta/rplz.log"
  : > "$meta/out"
}

run_pr_action() {
  name="$1"
  repo="$test_dir/$name"
  meta="$test_dir/$name.meta"
  mode="$2"
  existing_prs="$3"
  dry_run="${4:-false}"
  : > "$meta/curl.log"
  : > "$meta/out"
  (
    cd "$repo"
    TOKEN=dummy \
    SERVER_URL=https://git.7n.ai \
    REPOSITORY=owner/repo \
    BASE=main \
    BRANCH='' \
    WORKING_DIRECTORY='.' \
    CONFIG='' \
    MANIFEST_PATH='' \
    REGISTRY='' \
    PACKAGE='' \
    UPDATE_DEPS=false \
    NO_CHANGELOG=false \
    COMMIT_MESSAGE='' \
    DRY_RUN="$dry_run" \
    INFISICAL_SECRET_PATH='' \
    INFISICAL_SECRET_NAME=KELLNR_TOKEN \
    REGISTRY_TOKEN_ENV=CARGO_REGISTRIES_CRATES_7N_TOKEN \
    GITHUB_OUTPUT="$meta/out" \
    MOCK_RPLZ_MODE="$mode" \
    EXISTING_PRS="$existing_prs" \
    CURL_LOG="$meta/curl.log" \
    RPLZ_LOG="$meta/rplz.log" \
    GIT_AUTH_LOG="$meta/git-auth.log" \
    REAL_GIT="$real_git" \
    PATH="$pr_mock_bin:$PATH" \
    sh -c "$rplz_pr_run"
  )
}

# No-op case
init_rplz_repo pr-noop
run_pr_action pr-noop none '[]'
grep -Fx 'has-changes=false' "$test_dir/pr-noop.meta/out"
grep -Fx 'created=false' "$test_dir/pr-noop.meta/out"

# Dry-run case
init_rplz_repo pr-dry
run_pr_action pr-dry one '[]' true
grep -Fx 'has-changes=true' "$test_dir/pr-dry.meta/out"
grep -Fx 'created=false' "$test_dir/pr-dry.meta/out"
test ! -s "$test_dir/pr-dry.meta/curl.log"
if git --git-dir="$test_dir/pr-dry.remote.git" show-ref --verify --quiet refs/heads/release-plz/main; then
  exit 1
fi

# Create + idempotence + rolling refresh with PATCH
init_rplz_repo pr-flow
run_pr_action pr-flow one '[]'
grep -Fx 'has-changes=true' "$test_dir/pr-flow.meta/out"
grep -Fx 'created=true' "$test_dir/pr-flow.meta/out"
grep -Fq 'POST https://git.7n.ai/api/v1/repos/owner/repo/pulls ' "$test_dir/pr-flow.meta/curl.log"
grep -Fxq fetch "$test_dir/pr-flow.meta/git-auth.log"
grep -Fxq ls-remote "$test_dir/pr-flow.meta/git-auth.log"
grep -Fxq push "$test_dir/pr-flow.meta/git-auth.log"
first_head="$(git --git-dir="$test_dir/pr-flow.remote.git" rev-parse refs/heads/release-plz/main)"
test "$(git -C "$test_dir/pr-flow" show -s --format=%s "$first_head")" = 'chore(release): pkg-a-v0.1.1'

# Re-running identically on clean base reuses PR with no new commit or PATCH
git -C "$test_dir/pr-flow" reset --hard -q HEAD
git -C "$test_dir/pr-flow" clean -fd -q
existing_one='[{"number":7,"head":{"ref":"release-plz/main"},"title":"chore(release): pkg-a-v0.1.1","body":"Automated release preparation by `release-plz`.\n\n### Releases\n* `pkg-a`: 0.1.0 -> 0.1.1\n\nMerging this pull request triggers release creation and publishing."}]'
run_pr_action pr-flow one "$existing_one"
test "$(git --git-dir="$test_dir/pr-flow.remote.git" rev-parse refs/heads/release-plz/main)" = "$first_head"
grep -Fx 'updated=false' "$test_dir/pr-flow.meta/out"
! grep -Eq '^(POST|PATCH) ' "$test_dir/pr-flow.meta/curl.log"

# New commit on main + 2 packages bumped -> force-with-lease + PATCH PR title/body
git -C "$test_dir/pr-flow" reset --hard -q HEAD
git -C "$test_dir/pr-flow" clean -fd -q
printf 'src\n' > "$test_dir/pr-flow/lib.rs"
git -C "$test_dir/pr-flow" add lib.rs
git -C "$test_dir/pr-flow" commit -qm 'feat: more changes'
git -C "$test_dir/pr-flow" push -q origin main
run_pr_action pr-flow two "$existing_one"
second_head="$(git --git-dir="$test_dir/pr-flow.remote.git" rev-parse refs/heads/release-plz/main)"
test "$second_head" != "$first_head"
test "$(git -C "$test_dir/pr-flow" show -s --format=%s "$second_head")" = 'chore(release): pkg-a-v0.1.2, pkg-b-v0.2.0'
grep -Fx 'updated=true' "$test_dir/pr-flow.meta/out"
grep -Fq 'PATCH https://git.7n.ai/api/v1/repos/owner/repo/pulls/7 ' "$test_dir/pr-flow.meta/curl.log"

# Safety: reject unexpected files outside release-plz manifests/changelogs
init_rplz_repo pr-unexpected
if run_pr_action pr-unexpected unexpected '[]' 2>/dev/null; then
  echo "Expected unexpected file change to fail." >&2
  exit 1
fi

# Safety: reject overwriting manual commit on release-plz/main
git -C "$test_dir/pr-flow" reset --hard -q HEAD
git -C "$test_dir/pr-flow" clean -fd -q
git -C "$test_dir/pr-flow" switch -qc manual-pr "$second_head"
printf 'manual\n' > "$test_dir/pr-flow/CHANGELOG.md"
git -C "$test_dir/pr-flow" add CHANGELOG.md
git -C "$test_dir/pr-flow" commit -qm 'fix: human edit'
git -C "$test_dir/pr-flow" push -q origin HEAD:release-plz/main
manual_head="$(git --git-dir="$test_dir/pr-flow.remote.git" rev-parse refs/heads/release-plz/main)"
git -C "$test_dir/pr-flow" switch -q main
if run_pr_action pr-flow two "$existing_one" 2>/dev/null; then
  echo "Expected manual commit on release branch to be protected." >&2
  exit 1
fi
test "$(git --git-dir="$test_dir/pr-flow.remote.git" rev-parse refs/heads/release-plz/main)" = "$manual_head"

# --- 3. release-plz-release tests ---
rplz_rel_prep="$(read_step "$root/release-plz-release/action.yml" prep)"
rplz_rel_run="$(read_step "$root/release-plz-release/action.yml" release)"

rel_prep_out="$test_dir/rel-prep.out"
: > "$rel_prep_out"
TOKEN='' FORGEJO_AUDIENCE='u:3:rel' SERVER_URL='https://git.7n.ai' REPOSITORY='metatask/cli' DRY_RUN='false' REGISTRY_AUTH='true' INFISICAL_OIDC_AUDIENCE='' GITHUB_OUTPUT="$rel_prep_out" sh -c "$rplz_rel_prep"
grep -Fx 'need-oidc-token=true' "$rel_prep_out"
grep -Fx 'need-infisical=true' "$rel_prep_out"
grep -Fx 'infisical-audience=git.7n.ai/metatask/cli' "$rel_prep_out"

rel_mock_bin="$test_dir/rel-mock-bin"
mkdir -p "$rel_mock_bin"
cat > "$rel_mock_bin/release-plz" <<'EOF'
#!/bin/sh
set -eu
if [ "${1:-}" = "--version" ]; then
  printf 'release-plz 0.5.0\n'
  exit 0
fi
printf 'TOKEN_ENV=%s ARGS=%s\n' "${CARGO_REGISTRIES_CRATES_7N_TOKEN:-unset}" "$*" >> "$REL_LOG"
printf '%s\n' "$MOCK_RELEASE_JSON"
EOF
cat > "$rel_mock_bin/curl" <<'EOF'
#!/bin/sh
set -eu
printf '%s\n' "$*" >> "$REL_CURL_LOG"
EOF
chmod +x "$rel_mock_bin/release-plz" "$rel_mock_bin/curl"

rel_out="$test_dir/rel.out"
rel_log="$test_dir/rel.log"
rel_curl_log="$test_dir/rel-curl.log"
: > "$rel_out"
: > "$rel_log"
: > "$rel_curl_log"
(
  cd "$ci_work"
  TOKEN=fg-tok \
  DISPATCH_TOKEN='' \
  SERVER_URL=https://git.7n.ai \
  REPOSITORY=rules/plugin-sdk \
  WORKING_DIRECTORY='.' \
  CONFIG='' \
  MANIFEST_PATH='' \
  REGISTRY='' \
  NO_VERIFY=false \
  ALLOW_DIRTY=false \
  DRY_RUN=false \
  DISPATCH_WORKFLOW=publish.yml \
  REGISTRY_AUTH=true \
  INFISICAL_SECRET_NAME=KELLNR_TOKEN \
  REGISTRY_TOKEN_ENV=CARGO_REGISTRIES_CRATES_7N_TOKEN \
  KELLNR_TOKEN=secret-kellnr-jwt \
  GITHUB_OUTPUT="$rel_out" \
  MOCK_RELEASE_JSON='{"releases":[{"package_name":"pkg-a","tag":"pkg-a-v0.1.1","version":"0.1.1"},{"package_name":"pkg-b","tag":"pkg-b-v0.2.0","version":"0.2.0"}]}' \
  REL_LOG="$rel_log" \
  REL_CURL_LOG="$rel_curl_log" \
  PATH="$rel_mock_bin:$PATH" \
  sh -c "$rplz_rel_run"
)
grep -Fx 'released=true' "$rel_out"
grep -Fq 'TOKEN_ENV=secret-kellnr-jwt ' "$rel_log"
grep -Fq -- '--git-token fg-tok' "$rel_log"
grep -Fq '{"ref":"pkg-a-v0.1.1"}' "$rel_curl_log"
grep -Fq '{"ref":"pkg-b-v0.2.0"}' "$rel_curl_log"

# Fixed branch dispatch passes the immutable tag as an explicit input.
: > "$rel_curl_log"
(
  cd "$ci_work"
  TOKEN=fg-tok DISPATCH_TOKEN='' SERVER_URL=https://git.7n.ai REPOSITORY=rules/plugin-sdk \
  WORKING_DIRECTORY='.' CONFIG='' MANIFEST_PATH='' REGISTRY='' NO_VERIFY=false ALLOW_DIRTY=false \
  DRY_RUN=false DISPATCH_WORKFLOW=publish.yml DISPATCH_REF=main DISPATCH_TAG_INPUT=tag \
  REGISTRY_AUTH=false INFISICAL_SECRET_NAME=KELLNR_TOKEN \
  REGISTRY_TOKEN_ENV=CARGO_REGISTRIES_CRATES_7N_TOKEN GITHUB_OUTPUT="$rel_out" \
  MOCK_RELEASE_JSON='{"releases":[{"package_name":"pkg-a","tag":"pkg-a-v0.1.1","version":"0.1.1"}]}' \
  REL_LOG="$rel_log" REL_CURL_LOG="$rel_curl_log" PATH="$rel_mock_bin:$PATH" \
  sh -c "$rplz_rel_run"
)
grep -Fq '{"ref":"main","inputs":{"tag":"pkg-a-v0.1.1"}}' "$rel_curl_log"

# Empty release JSON -> no dispatch
: > "$rel_out"
: > "$rel_curl_log"
(
  cd "$ci_work"
  TOKEN=fg-tok \
  DISPATCH_TOKEN='' \
  SERVER_URL=https://git.7n.ai \
  REPOSITORY=rules/lang-js \
  WORKING_DIRECTORY='.' \
  CONFIG='' \
  MANIFEST_PATH='' \
  REGISTRY='' \
  NO_VERIFY=false \
  ALLOW_DIRTY=false \
  DRY_RUN=false \
  DISPATCH_WORKFLOW=publish.yml \
  REGISTRY_AUTH=false \
  INFISICAL_SECRET_NAME=KELLNR_TOKEN \
  REGISTRY_TOKEN_ENV=CARGO_REGISTRIES_CRATES_7N_TOKEN \
  GITHUB_OUTPUT="$rel_out" \
  MOCK_RELEASE_JSON='{"releases":[]}' \
  REL_LOG="$rel_log" \
  REL_CURL_LOG="$rel_curl_log" \
  PATH="$rel_mock_bin:$PATH" \
  sh -c "$rplz_rel_run"
)
grep -Fx 'released=false' "$rel_out"
test ! -s "$rel_curl_log"

# --- 4. rules-oci-publish tests ---
oci_prep="$(read_step "$root/rules-oci-publish/action.yml" prep)"
oci_run="$(read_step "$root/rules-oci-publish/action.yml" publish)"

oci_prep_out="$test_dir/oci-prep.out"
: > "$oci_prep_out"
OCI_TOKEN_INPUT='' DRY_RUN='false' GITHUB_OUTPUT="$oci_prep_out" sh -c "$oci_prep"
grep -Fx 'need-oidc=true' "$oci_prep_out"
: > "$oci_prep_out"
OCI_TOKEN_INPUT='' DRY_RUN='true' GITHUB_OUTPUT="$oci_prep_out" sh -c "$oci_prep"
grep -Fx 'need-oidc=false' "$oci_prep_out"

oci_work="$test_dir/oci-work"
mkdir -p "$oci_work/dist"
oci_mock_bin="$test_dir/oci-mock-bin"
mkdir -p "$oci_mock_bin"
oci_log="$test_dir/oci.log"
cat > "$oci_mock_bin/rustup" <<'EOF'
#!/bin/sh
set -eu
case "${1:-}:${2:-}" in
  component:list) printf '' ;;
  target:list) printf 'wasm32-wasip3\n' ;;
esac
EOF
cat > "$oci_mock_bin/rustc" <<'EOF'
#!/bin/sh
printf 'rustc 1.100.0\n'
EOF
cat > "$oci_mock_bin/cargo" <<'EOF'
#!/bin/sh
set -eu
printf 'cargo %s\n' "$*" >> "$OCI_LOG"
case " $* " in
  *" install "*)
    root_dir=""
    while [ "$#" -gt 0 ]; do
      case "$1" in
        --root) root_dir="$2"; shift 2 ;;
        *) shift ;;
      esac
    done
    mkdir -p "$root_dir/bin"
    cat > "$root_dir/bin/rules-plugin-sdk" <<'SDK'
#!/bin/sh
set -eu
printf 'sdk OCI_TOKEN=%s ARGS=%s\n' "${OCI_TOKEN:-unset}" "$*" >> "$OCI_LOG"
SDK
    chmod +x "$root_dir/bin/rules-plugin-sdk"
    ;;
esac
EOF
chmod +x "$oci_mock_bin/rustup" "$oci_mock_bin/rustc" "$oci_mock_bin/cargo"

: > "$oci_log"
(
  cd "$oci_work"
  HOME="$test_dir/home" \
  RUNNER_TEMP="$test_dir/oci-temp" \
  GITHUB_ENV="$test_dir/oci.env" \
  GITHUB_PATH="$test_dir/oci.path" \
  COMPONENT="dist/lang-js.wasm" \
  REGISTRY="oci.7n.ai" \
  OCI_TOKEN_VALUE="oci-jwt-123" \
  TOOLCHAIN="1.100.0" \
  TARGETS="wasm32-wasip3" \
  SDK_INDEX="sparse+https://crates.7n.ai/api/v1/crates/" \
  SDK_VERSION="" \
  PACK_COMMAND="printf packed > dist/lang-js.wasm" \
  WORKING_DIRECTORY="." \
  DRY_RUN="false" \
  OCI_LOG="$oci_log" \
  PATH="$oci_mock_bin:/usr/bin:/bin" \
  sh -c "$oci_run"
)
grep -Fq 'cargo install --index sparse+https://crates.7n.ai/api/v1/crates/ rules-plugin-sdk --locked' "$oci_log"
grep -Fq 'sdk OCI_TOKEN=oci-jwt-123 ARGS=publish --registry oci.7n.ai --component dist/lang-js.wasm' "$oci_log"

printf 'rust-ci, release-plz-pr, release-plz-release, and rules-oci-publish checks passed.\n'
