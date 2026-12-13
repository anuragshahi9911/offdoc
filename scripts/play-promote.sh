#!/usr/bin/env bash
# Put a build that is already on Google Play onto another track (for example production), with release notes.
#   GOOGLE_ACCESS_TOKEN=... scripts/play-promote.sh <versionCode> [track] [release notes]
# Nothing is rebuilt or uploaded: the same bundle testers already used goes to the new track.
set -euo pipefail
VC="${1:?usage: $0 <versionCode> [track] [release notes]}"; TRACK="${2:-production}"
NOTES="${3:-New version of OffDoc. Everything runs on your phone; nothing is uploaded.}"
PKG="${PLAY_PACKAGE:-com.slothtech.offdoc}"
: "${GOOGLE_ACCESS_TOKEN:?set GOOGLE_ACCESS_TOKEN}"
API="https://androidpublisher.googleapis.com/androidpublisher/v3/applications/$PKG"
call() { # method url [curl args...]: fails loudly with Google's error message
  local m="$1" u="$2"; shift 2
  local out code
  out="$(curl -sS -w '\n%{http_code}' -X "$m" -H "Authorization: Bearer $GOOGLE_ACCESS_TOKEN" "$u" "$@")"
  code="${out##*$'\n'}"; out="${out%$'\n'*}"
  [[ "$code" =~ ^2 ]] || { echo "Google Play API $m $u -> $code: $out" >&2; exit 1; }
  printf '%s' "$out"
}
EDIT="$(call POST "$API/edits" -H 'Content-Type: application/json' -d '{}' | python3 -c 'import json,sys; print(json.load(sys.stdin)["id"])')"
echo "edit $EDIT"
BODY="$(python3 -c 'import json,sys; print(json.dumps({"track": sys.argv[1], "releases": [{"versionCodes": [sys.argv[2]], "status": "completed", "releaseNotes": [{"language": "en-US", "text": sys.argv[3]}]}]}))' "$TRACK" "$VC" "$NOTES")"
call PUT "$API/edits/$EDIT/tracks/$TRACK" -H 'Content-Type: application/json' -d "$BODY" >/dev/null
call POST "$API/edits/$EDIT:commit" >/dev/null
echo "versionCode $VC is on the $TRACK track"
