#!/bin/sh
set -eu
root="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT HUP INT TERM
script="$(ruby -ryaml -e 'doc = YAML.load_file(ARGV.fetch(0)); puts doc.fetch("runs").fetch("steps").fetch(0).fetch("run")' "$root/sampo-changeset-check/action.yml")"
git -C "$tmp" init -q
git -C "$tmp" config user.name test
git -C "$tmp" config user.email test@example.invalid
touch "$tmp/file"
git -C "$tmp" add file
git -C "$tmp" commit -qm base
base="$(git -C "$tmp" rev-parse HEAD)"
echo change > "$tmp/file"
git -C "$tmp" add file
git -C "$tmp" commit -qm change
head="$(git -C "$tmp" rev-parse HEAD)"
make_event() {
  jq -n --arg base "$base" --arg head "$head" --arg branch "$1" --arg repo "$2" --arg author "$3" --arg label "$4" '{pull_request:{user:{login:$author},head:{sha:$head,ref:$branch,repo:{full_name:$repo}},base:{sha:$base,ref:"main"},labels:(if $label == "" then [] else [{name:$label}] end)}}' > "$tmp/event.json"
}
run_check() {
  (cd "$tmp" && GITHUB_EVENT_NAME=pull_request GITHUB_EVENT_PATH="$tmp/event.json" GITHUB_REPOSITORY=owner/repo SKIP_LABEL=no-changeset RELEASE_AUTHOR=bot RELEASE_BRANCH=release/main sh -c "$script")
}
make_event feature owner/repo alice ''
if run_check; then echo 'Missing changeset unexpectedly passed' >&2; exit 1; fi
make_event feature owner/repo alice no-changeset
run_check
make_event release/main owner/repo bot ''
run_check
make_event release/main attacker/repo bot ''
if run_check; then echo 'Fork release branch unexpectedly passed' >&2; exit 1; fi
mkdir -p "$tmp/.sampo/changesets"
printf '%s\n' '---' 'cargo/example: patch' '---' 'Fix.' > "$tmp/.sampo/changesets/change.md"
git -C "$tmp" add .sampo
git -C "$tmp" commit -qm changeset
head="$(git -C "$tmp" rev-parse HEAD)"
make_event feature owner/repo alice ''
run_check
