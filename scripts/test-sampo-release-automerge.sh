#!/bin/sh
set -eu
root="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT HUP INT TERM
mkdir "$tmp/repo" "$tmp/bin"
git -C "$tmp/repo" init -q -b main
git -C "$tmp/repo" config user.name test
git -C "$tmp/repo" config user.email test@example.invalid
printf 'base\n' > "$tmp/repo/file"
git -C "$tmp/repo" add file
git -C "$tmp/repo" commit -qm base
base="$(git -C "$tmp/repo" rev-parse HEAD)"
git -C "$tmp/repo" checkout -qb release/main
printf 'released\n' > "$tmp/repo/file"
git -C "$tmp/repo" add file
git -C "$tmp/repo" commit -qm release
head="$(git -C "$tmp/repo" rev-parse HEAD)"
git init --bare -q "$tmp/origin.git"
git -C "$tmp/repo" remote add origin "$tmp/origin.git"
git -C "$tmp/repo" push -q origin main release/main
git -C "$tmp/repo" checkout -q main
jq -n --arg head "$head" --arg base "$base" '{state:"open",draft:false,title:"Release (main)",user:{login:"bot"},head:{sha:$head,ref:"release/main",repo:{full_name:"owner/repo"}},base:{sha:$base,ref:"main"}}' > "$tmp/pr.json"
cat > "$tmp/bin/curl" <<'MOCK'
#!/bin/sh
method=GET
payload=''
url=''
while [ "$#" -gt 0 ]; do
  case "$1" in
    -X) method="$2"; shift 2;;
    -H|--data) if [ "$1" = --data ]; then payload="$2"; fi; shift 2;;
    http*) url="$1"; shift;;
    *) shift;;
  esac
done
case "$method:$url" in
  GET:*/pulls/7) cat "$MOCK_PR";;
  GET:*/commits/*/status) cat "$MOCK_STATUS";;
  POST:*/reviews) printf '%s\n' "$payload" > "$MOCK_REVIEW"; if [ "${MOCK_REVIEW_FAIL:-0}" = 1 ]; then printf '{"message":"approval rejected"}'; exit 22; fi; printf '{}';;
  POST:*/merge) printf '%s\n' "$payload" > "$MOCK_MERGE"; if [ "${MOCK_MERGE_FAIL:-0}" = 1 ]; then printf '{"message":"required checks failed"}'; exit 22; fi; printf '{}';;
  *) echo "Unexpected request $method:$url" >&2; exit 1;;
esac
MOCK
chmod +x "$tmp/bin/curl"
export PATH="$tmp/bin:$PATH" TOKEN=dummy SERVER_URL=https://example.invalid REPOSITORY=owner/repo PR_NUMBER=7 RELEASE_AUTHOR=bot
export MOCK_PR="$tmp/pr.json" MOCK_STATUS="$tmp/status.json" MOCK_REVIEW="$tmp/review.json" MOCK_MERGE="$tmp/merge.json"
export GITHUB_EVENT_NAME=pull_request_target GITHUB_WORKFLOW='Sampo release auto-merge' GITHUB_JOB=merge GITHUB_OUTPUT="$tmp/output"
cp "$MOCK_PR" "$tmp/pr-good.json"
jq '.user.login = "attacker"' "$tmp/pr-good.json" > "$MOCK_PR"
if (cd "$tmp/repo" && sh "$root/sampo-release-automerge/metadata.sh"); then echo 'Untrusted author unexpectedly passed' >&2; exit 1; fi
jq '.title = "WIP: Release (main)"' "$tmp/pr-good.json" > "$MOCK_PR"
if (cd "$tmp/repo" && sh "$root/sampo-release-automerge/metadata.sh"); then echo 'Draft unexpectedly passed' >&2; exit 1; fi
cp "$tmp/pr-good.json" "$MOCK_PR"
(cd "$tmp/repo" && sh "$root/sampo-release-automerge/metadata.sh")
tree="$(git -C "$tmp/repo" rev-parse "$head^{tree}")"
export EXPECTED_HEAD="$head" EXPECTED_BASE="$base" EXPECTED_TREE="$tree" REQUIRED_CONTEXTS='CI / test (pull_request)' TIMEOUT_SECONDS=0
printf '{"state":"success","statuses":[{"context":"CI / test (pull_request)","status":"success"}]}\n' > "$MOCK_STATUS"
printf 'tampered\n' > "$tmp/repo/file"
if (cd "$tmp/repo" && sh "$root/sampo-release-automerge/merge.sh"); then echo 'Tampered tree unexpectedly passed' >&2; exit 1; fi
[ ! -e "$MOCK_REVIEW" ]
printf 'released\n' > "$tmp/repo/file"
printf '{"state":"pending","statuses":[]}\n' > "$MOCK_STATUS"
if (cd "$tmp/repo" && sh "$root/sampo-release-automerge/merge.sh"); then echo 'Pending CI unexpectedly passed' >&2; exit 1; fi
[ ! -e "$MOCK_REVIEW" ]
printf '{"state":"pending","statuses":[{"context":"CI / test (pull_request)","status":"success"},{"context":"Other / test (pull_request)","status":"pending"},{"context":"Sampo release auto-merge / merge (pull_request_target)","status":"pending"}]}\n' > "$MOCK_STATUS"
if (cd "$tmp/repo" && sh "$root/sampo-release-automerge/merge.sh"); then echo 'Unrelated pending CI unexpectedly passed' >&2; exit 1; fi
[ ! -e "$MOCK_REVIEW" ]
printf '{"state":"success","statuses":[{"context":"CI / test (pull_request)","status":"skipped"}]}\n' > "$MOCK_STATUS"
if (cd "$tmp/repo" && sh "$root/sampo-release-automerge/merge.sh"); then echo 'Skipped required CI unexpectedly passed' >&2; exit 1; fi
[ ! -e "$MOCK_REVIEW" ]
printf '{"state":"success","statuses":[]}\n' > "$MOCK_STATUS"
if (cd "$tmp/repo" && sh "$root/sampo-release-automerge/merge.sh"); then echo 'Missing required context unexpectedly passed' >&2; exit 1; fi
[ ! -e "$MOCK_REVIEW" ]
jq '.head.sha = "0000000000000000000000000000000000000000"' "$tmp/pr-good.json" > "$MOCK_PR"
if (cd "$tmp/repo" && sh "$root/sampo-release-automerge/merge.sh"); then echo 'Changed head unexpectedly passed' >&2; exit 1; fi
[ ! -e "$MOCK_REVIEW" ]
cp "$tmp/pr-good.json" "$MOCK_PR"
printf '{"state":"pending","statuses":[{"context":"CI / test (pull_request)","status":"success"},{"context":"Sampo release auto-merge / merge (pull_request_target)","status":"pending"}]}\n' > "$MOCK_STATUS"
export MOCK_REVIEW_FAIL=1
if (cd "$tmp/repo" && sh "$root/sampo-release-automerge/merge.sh"); then echo 'Rejected approval unexpectedly passed' >&2; exit 1; fi
[ ! -e "$MOCK_MERGE" ]
unset MOCK_REVIEW_FAIL
export MOCK_MERGE_FAIL=1
if (cd "$tmp/repo" && sh "$root/sampo-release-automerge/merge.sh"); then echo 'Rejected merge unexpectedly passed' >&2; exit 1; fi
jq -e --arg head "$head" '.Do == "fast-forward-only" and .head_commit_id == $head and (has("force_merge") | not) and (has("merge_when_checks_succeed") | not)' "$MOCK_MERGE" >/dev/null
rm "$MOCK_MERGE"
unset MOCK_MERGE_FAIL
printf '{"state":"pending","statuses":[{"context":"CI / test (pull_request)","status":"success"},{"context":"Optional / test (pull_request)","status":"skipped"},{"context":"Sampo release auto-merge / merge (pull_request_target)","status":"pending"}]}\n' > "$MOCK_STATUS"
(cd "$tmp/repo" && sh "$root/sampo-release-automerge/merge.sh")
jq -e --arg head "$head" '.event == "APPROVED" and .commit_id == $head' "$MOCK_REVIEW" >/dev/null
jq -e --arg head "$head" '.Do == "fast-forward-only" and .head_commit_id == $head and (has("force_merge") | not) and (has("merge_when_checks_succeed") | not)' "$MOCK_MERGE" >/dev/null
