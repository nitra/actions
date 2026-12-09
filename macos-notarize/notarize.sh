#!/usr/bin/env bash
set -euo pipefail
: "${NOTARY_DMG:?}" "${NOTARY_PROFILE:?}" "${NOTARY_STATE:?}" "${GITHUB_OUTPUT:?}"
export DEVELOPER_DIR=${DEVELOPER_DIR:-"$HOME/Applications/Xcode.app/Contents/Developer"}
[[ ${NOTARY_DELAY:-60} =~ ^[0-9]+$ ]] || { echo 'Invalid retry delay' >&2; exit 1; }
[[ -f $NOTARY_DMG ]] || { echo 'DMG not found' >&2; exit 1; }
checksum=$(shasum -a 256 "$NOTARY_DMG" | awk '{print $1}')
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
transient_error() { grep -Eiq 'deadlineExceeded|timed? out|timeout|connection (reset|refused|closed)|network|HTTP[^0-9]*(429|500|502|503|504)' "$1"; }
submission_id=''
if [[ -f $NOTARY_STATE ]]; then
  submission_id=$(python3 -c 'import json,sys,uuid; d=json.load(open(sys.argv[1])); assert d["sha256"]==sys.argv[2], "DMG differs from saved submission"; print(uuid.UUID(d["id"]))' "$NOTARY_STATE" "$checksum")
else
  for attempt in 1 2 3; do
    if xcrun notarytool submit "$NOTARY_DMG" --keychain-profile "$NOTARY_PROFILE" --output-format json > "$tmp/submit" 2> "$tmp/error"; then
      submission_id=$(python3 -c 'import json,sys,uuid; print(uuid.UUID(json.load(open(sys.argv[1]))["id"]))' "$tmp/submit")
      umask 077
      python3 -c 'import json,sys; json.dump({"id":sys.argv[2],"sha256":sys.argv[3]},open(sys.argv[1],"w"))' "$NOTARY_STATE.tmp" "$submission_id" "$checksum"
      mv "$NOTARY_STATE.tmp" "$NOTARY_STATE"
      break
    fi
    cat "$tmp/error" >&2
    if [[ $attempt -eq 3 ]] || ! transient_error "$tmp/error"; then exit 1; fi
    echo "Upload attempt $attempt failed; Apple may have received it; retrying." >&2
    sleep "${NOTARY_DELAY:-60}"
  done
fi
printf 'submission-id=%s\n' "$submission_id" >> "$GITHUB_OUTPUT"
for attempt in 1 2 3; do
  if xcrun notarytool wait "$submission_id" --keychain-profile "$NOTARY_PROFILE" --output-format json > "$tmp/wait" 2> "$tmp/error"; then break; fi
  cat "$tmp/error" >&2
  if [[ $attempt -eq 3 ]] || ! transient_error "$tmp/error"; then exit 1; fi
  sleep "${NOTARY_DELAY:-60}"
done
status=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("status", ""))' "$tmp/wait")
if [[ $status != Accepted ]]; then
  xcrun notarytool log "$submission_id" --keychain-profile "$NOTARY_PROFILE" >&2 || true
  echo "Apple notarization status: $status" >&2
  exit 1
fi
xcrun stapler staple "$NOTARY_DMG"
xcrun stapler validate "$NOTARY_DMG"
