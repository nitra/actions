# nitra/actions

Small, public composite actions for GitHub Actions and compatible Forgejo
Actions runners. Every Forgejo API action takes an explicit server URL,
repository, and short-lived token; it never reads a stored credential.

## Forgejo OIDC token

Requests a short-lived OIDC ID token from the current Forgejo Actions job.
The calling workflow must enable OIDC and the runner must provide `curl` and
`jq`:

```yaml
- id: oidc
  uses: nitra/actions/oidc-token@v1
  with:
    audience: my-service

- run: my-client --token "${{ steps.oidc.outputs.token }}"
```

```yaml
enable-openid-connect: true
```

## Rust CI and `release-plz` actions

| Action | Purpose |
| --- | --- |
| `rust-ci` | Standardized `cargo fmt`, `clippy`, `check`, `build`, and `test` with automatic read-only `CARGO_HOME`/`RUSTUP_HOME` handling and macOS `CARGO_TARGET_DIR`/`sccache` caching. |
| `release-plz-pr` | Run `release-plz update` and maintain a single rolling `release-plz/<base>` Forgejo PR via `--force-with-lease` + API `POST`/`PATCH`. |
| `release-plz-release` | Run `release-plz release --forge gitea -o json` with Forgejo OIDC and optional Infisical OIDC registry auth, then optionally dispatch a follow-up workflow per created tag. |
| `rules-oci-publish` | Build/pack a `rules` WASM or JS component, verify with `--dry-run` or publish to `oci.7n.ai` using Forgejo OIDC and `rules-plugin-sdk`. |

### `rust-ci`

```yaml
- uses: nitra/actions/rust-ci@v1
  with:
    targets: wasm32-wasip3
    all-features: true
```

### `release-plz-pr` & `release-plz-release`

Both actions download pinned `release-plz` (`0.5.0`) with SHA-256 verification
when not already installed on the runner. For private registry access, pass
`infisical-secret-path` (or `registry-auth: true` on `release-plz-release`) to
fetch the token via `Infisical/secrets-action` + OIDC (`enable-openid-connect: true`).

The release PR action authenticates its Git fetch, remote lookup, and push with
the Forgejo token. Disable persisted checkout credentials so that checkout's
URL-specific header cannot override the OIDC token:

```yaml
- uses: actions/checkout@v7
  with:
    fetch-depth: 0
    persist-credentials: false
- uses: nitra/actions/release-plz-pr@v1
  with:
    forgejo-audience: ${{ vars.RELEASE_AUDIENCE }}

- id: release
  uses: nitra/actions/release-plz-release@v1
  with:
    forgejo-audience: ${{ vars.RELEASE_AUDIENCE }}
    registry-auth: true
    dispatch-workflow: publish.yml
```

### `rules-oci-publish`

```yaml
- uses: nitra/actions/rules-oci-publish@v1
  with:
    component: dist/lang-js.wasm
    dry-run: true
```

## Release actions

These actions compose a Forgejo release pipeline. They require a runner with
`git`, `curl`, `jq`, and a SHA-256 tool (`sha256sum` or `shasum`).

| Action | Purpose |
| --- | --- |
| `conventional-release-version` | Calculate strict SemVer from conventional commits and Git tags. |
| `cargo-set-package-version` | Update a package `Cargo.toml` and matching `Cargo.lock` entry safely. |
| `forgejo-create-release-pr` | Create or refresh a versioned release branch and reuse its pull request. |
| `forgejo-tag-and-dispatch` | Create an annotated release tag and dispatch its release workflow. |
| `release-manifest` | Produce `SHA256SUMS` and `MANIFEST.txt` for explicit assets. |
| `artifact-publish-release-assets` | Publish and verify immutable public Artifact Gateway assets. |
| `homebrew-write-formula` | Write and push a standard multi-architecture Homebrew formula. |
| `rust-zigbuild-archive` | Build and archive one Rust target with optional sccache. |
| `macos-codesign` | Sign and verify one macOS binary. |
| `macos-notarize` | Submit a signed DMG to Apple, resume by submission ID and staple the ticket. |
| `git-commit-tag-push` | Optionally commit selected paths, then push a branch and annotated tag. |
| `forgejo-create-draft-release` | Find or create a draft release and return its ID. |
| `forgejo-upload-release-assets` | Upload assets or verify an already uploaded same-named asset by SHA-256. |
| `forgejo-workflow-dispatch` | Dispatch a workflow at a specified ref. |
| `forgejo-publish-release` | Publish a release by tag. |

`conventional-release-version` is read-only and returns `release=false` when
there is no releasable commit. Every refusal names the rejected input or state
on stderr, and every non-obvious decision — an initial release because no tag is
merged into `HEAD`, or `release=false` because no commit since the latest tag was
`feat`, `fix`, `perf`, or breaking — is reported in the step log. It requires
`current-version` to equal the latest release tag merged into `HEAD`, because it
bumps the released version; a checkout without tags is reported as an initial
release, so fetch the full history including tags. The other release actions
mutate Git or Forgejo; use them only in workflows protected by an appropriately
scoped OIDC integration.

`forgejo-create-release-pr` requires a full-history checkout of the current base
branch with prepared release files. Repeated preparation updates the same PR
from that base, including newly consumed change files. An existing release
branch must contain exactly one bot-authored commit with the expected subject,
and both its diff and the prepared index must be limited to `paths` (literal
file or directory names, one per line). Manual commits or unexpected paths
cause failure. Updates use an explicit `--force-with-lease`; a concurrent branch
change rejects the push. Identical preparations do not push a new commit.
For deleted change files, pass their directory rather than the removed file.

`forgejo-tag-and-dispatch` tags either a direct prepared release commit or a
two-parent PR merge commit. For a merge commit, it requires exactly one commit
with the expected release subject in the PR-only ancestry, excluding the base
branch. Release PRs may therefore integrate current `main` without force or
gain a CI-retrigger commit without making an unrelated base-branch commit
taggable.

```yaml
- id: version
  uses: nitra/actions/conventional-release-version@v1
  with:
    current-version: 1.2.3

- if: steps.version.outputs.release == 'true'
  uses: nitra/actions/git-commit-tag-push@v1
  with:
    token: ${{ steps.oidc.outputs.token }}
    branch: main
    tag: ${{ steps.version.outputs.tag }}
    paths: Cargo.toml
    commit-message: "chore(release): ${{ steps.version.outputs.tag }}"
```

`rust-zigbuild-archive` runs `cargo +<toolchain> zigbuild`. Its `toolchain`
input defaults to `1.99.0`, the standard Rust toolchain on our runners; the
runner must have the requested `target` installed for that toolchain, otherwise
the build fails with `can't find crate for core`. Override `toolchain` only
together with a runner that provides that toolchain and target:

```yaml
- uses: nitra/actions/rust-zigbuild-archive@v1
  with:
    package: my-cli
    binary: my-cli
    target: x86_64-unknown-linux-musl
    target-directory: /cache/target
    archive-path: dist/my-cli-x86_64-unknown-linux-musl.tar.gz
    toolchain: 1.99.0
```

## Smoke input and output

Checks input and output wiring:

```yaml
- id: smoke
  uses: nitra/actions/smoke-input-output@v1
  with:
    message: hello

- run: test "${{ steps.smoke.outputs.message }}" = hello
```

For production workflows, pin an action to a full commit SHA. `@v1` is a
convenience major-version tag and must only move to compatible releases.

## Versions

This is a monorepo, so one release version covers every action directory.
Publish immutable tags such as `v1.0.0`; then move the mutable `v1` tag only to
backwards-compatible `v1.x.y` releases. Consumers normally use `@v1`, like
`actions/checkout@v6`; security-sensitive workflows may pin the full commit
SHA instead.

## Sampo changeset check

On a Forgejo pull request, after checking out the full history, require an
added `.sampo/changesets/*.md` file or the `no-changeset` label. The configured
Sampo release author and branch are exempt because release PRs consume existing
changesets. This check is not a release-PR provenance or auto-merge check.

```yaml
- uses: nitra/actions/sampo-changeset-check@v1
  with:
    release-author: vitaliytv
```

Run the workflow on `opened`, `synchronize`, `reopened`, `labeled`, and
`unlabeled` so the result changes when the label changes.

## Run Sampo

`sampo` runs one reviewed Sampo build on macOS and Linux (ARM64 and x86_64) and
verifies its SHA-256. The commit and digests live in `sampo/select.sh`, so
callers do not repeat them. `sampo-release-automerge` reads the same file: pin
both actions to the same commit of this repository, or the rebuilt release may
differ. The build is upstream `sampo-github-action` 0.25.1 with changesets read
in file name order. Pass registry credentials through `env` of the step. In pull requests, use `dry-run: 'true'`.

`sampo-dispatch-release` starts publication workflows for packages whose
`<package>-vX.Y.Z` tag points exactly at the checked-out commit; older releases
are never dispatched again. With `skip-released: 'true'` a rerun also skips a tag
whose release is already published; use it only when the dispatched workflow
creates the release itself. Each workflow must accept a `tag` input. It needs a
full-history checkout and, for private repositories, `forgejo-configure-git-auth`.

```yaml
- uses: nitra/actions/sampo@<reviewed-commit>
  with:
    token: ${{ steps.oidc.outputs.token }}
- uses: nitra/actions/sampo-dispatch-release@<reviewed-commit>
  with:
    token: ${{ steps.oidc.outputs.token }}
    packages: my-app:crates/my-app/Cargo.toml
    workflows: |
      publish-macos.yml
      publish-web.yml
```

## macOS app release

`macos-app-release` builds, signs and notarizes a Dioxus app, publishes its
updater files and creates the Forgejo release with the DMG, the update archive
and `SHA256SUMS`. It uses the scripts of the `n7n-app-updater` version in the
app's `Cargo.lock` and its `release.env`. Check out the tag with full history on
a macOS ARM64 runner that has the Developer ID identity, the notarytool profile,
rustup and sccache from Homebrew, and the `artifact` CLI. It never deletes
files and stops if the assets directory already exists.

```yaml
- uses: actions/checkout@v6
  with:
    ref: ${{ inputs.tag }}
    fetch-depth: 0
    persist-credentials: false
- uses: nitra/actions/macos-app-release@<reviewed-commit>
  with:
    tag: ${{ inputs.tag }}
    token: ${{ github.token }}
    signing-identity: 'Developer ID Application: Example (TEAMID)'
    notary-profile: my-profile
```

## Sampo release PR auto-merge

`sampo-release-automerge` is intended for a trusted `pull_request_target`
workflow checked out at `main`. Configure a dedicated release PR author and a
separate reviewer token scoped to that workflow. Authenticate Git for the
private repository before invoking the action. The action fetches the PR's
Git objects without executing its code, regenerates the release on trusted
`main`, compares the full trees, waits for all required statuses, approves the
exact commit and requests a guarded fast-forward-only merge. It never uses
`force_merge` or the server-side merge queue. Branch protection must enforce
required statuses, dismiss stale approvals, and allow fast-forward-only merge.

The action regenerates the release with the Sampo build pinned in
`sampo/select.sh`. The workflow that creates the release PR must use the `sampo`
action at the same commit, or the trees may differ.

The caller must provide registry authentication needed to regenerate the
release and an explicit list of required CI contexts. A changed head or base, an
unexpected author, a differing tree, missing checks, or an API error stops the
run. Provision and test the separate author and reviewer identities before
using this action against a production repository.

### `macos-notarize`

Use a run-specific durable state path on the runner. The action binds the Apple
submission ID to the SHA-256 of the original DMG; a different DMG fails closed.
The caller must restore the original DMG and state file when rerunning a job.
An upload response can be lost after Apple accepts it, so a transient retry
without an ID may create a second submission. Keychain access and Xcode are
provided by the macOS runner.

```yaml
- uses: nitra/actions/macos-notarize@v1
  with:
    dmg-path: /path/to/signed.dmg
    keychain-profile: nitra-notary
    state-path: /durable/run-specific/submission.json
    developer-dir: /Applications/Xcode.app/Contents/Developer
```

## Sampo macOS ARM64 binary cache

`sampo-macos-cache` restores a version- and SHA-256-pinned Action binary into an
isolated `CARGO_HOME`. Use it around the native upstream Action on macOS ARM64;
it does not cache registry credentials or the Cargo registry. Its Python 3
bridge verifies the binary digest and minimal install metadata before copying a
cache hit. Invalid cache contents fail closed. On a miss or unavailable cache,
the upstream Action installs from source when the caller sets `BINSTALL_STRATEGIES`
to `compile`. A fresh binary whose digest differs from the reviewed digest is
not saved to the trusted cache. Set a reviewed Rust toolchain for the caller;
Cargo must validate the published package and its lockfile.

Only `push` or `workflow_dispatch` from `refs/heads/main` can populate the
cache. Provision it from a reviewed trusted build in the same repository and
main context. The supplied digest must come from an independently trusted
build; a digest bundled with a cache is not an authenticity check. Forgejo
cache availability and visibility are not guaranteed. Each repository needs
its own seed; reruns must tolerate a miss. The isolated Cargo home does not
inherit user-level Cargo config or credentials: provide registry settings in the
repository and authentication through environment variables when needed.

```yaml
- id: sampo_cache
  uses: nitra/actions/sampo-macos-cache@<reviewed-commit>
  with:
    mode: restore
    version: '0.25.1'
    binary-sha256: <reviewed-sha256>
- uses: bruits/sampo/crates/sampo-github-action@31967c39c4376576a6dd7ec11382227af254d02a
  env:
    CARGO_HOME: ${{ steps.sampo_cache.outputs.cargo-home }}
    BINSTALL_STRATEGIES: compile
    BINSTALL_NO_DISCOVER_GITHUB_TOKEN: 'true'
  with:
    command: auto
- uses: nitra/actions/sampo-macos-cache@<reviewed-commit>
  with:
    mode: save
    version: '0.25.1'
    binary-sha256: <reviewed-sha256>
    cargo-home: ${{ steps.sampo_cache.outputs.cargo-home }}
    cache-hit: ${{ steps.sampo_cache.outputs.cache-hit }}
```
