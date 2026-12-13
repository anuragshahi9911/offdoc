#!/usr/bin/env bash
# Upload an Android App Bundle to a Google Play track with the Google Play Developer API.
#   GOOGLE_ACCESS_TOKEN=... scripts/play-upload.sh <file.aab> [track] [release notes]
# track defaults to "internal". The token comes from the OffDoc Play service account
# (its address is the GCP_SERVICE_ACCOUNT secret), which GitHub Actions obtains
# keylessly through Workload Identity Federation (see .github/workflows/release.yml).
set -euo pipefail
AAB="${1:?usage: $0 <file.aab> [track] [release notes]}"; TRACK="${2:-internal}"
NOTES="${3:-New build of OffDoc. Everything runs on your phone; nothing is uploaded.}"
PKG="${PLAY_PACKAGE:-com.slothtech.offdoc}"
: "${GOOGLE_ACCESS_TOKEN:?set GOOGLE_ACCESS_TOKEN}"
API="https://androidpublisher.googleapis.com/androidpublisher/v3/applications/$PKG"
AUTH=(-H "Authorization: Bearer $GOOGLE_ACCESS_TOKEN")
call() { # method url [curl args...]: fails loudly with Google's error message
  local m="$1" u="$2"; shift 2
  local out code
  out="$(curl -sS -w '\n%{http_code}' -X "$m" "${AUTH[@]}" "$u" "$@")"
  code="${out##*$'\n'}"; out="${out%$'\n'*}"
  [[ "$code" =~ ^2 ]] || { echo "Google Play API $m $u -> $code: $out" >&2; exit 1; }
  printf '%s' "$out"
}
json() { python3 -c "import json,sys; print(json.load(sys.stdin)$1)"; }

EDIT="$(call POST "$API/edits" -H 'Content-Type: application/json' -d '{}' | json "['id']")"
echo "edit $EDIT"
VC="$(call POST "https://androidpublisher.googleapis.com/upload/androidpublisher/v3/applications/$PKG/edits/$EDIT/bundles?uploadType=media" \
  -H 'Content-Type: application/octet-stream' --data-binary "@$AAB" | json "['versionCode']")"
echo "uploaded versionCode $VC"
BODY="$(python3 -c 'import json,sys; print(json.dumps({"track": sys.argv[1], "releases": [{"versionCodes": [sys.argv[2]], "status": "completed", "releaseNotes": [{"language": "en-US", "text": sys.argv[3]}]}]}))' "$TRACK" "$VC" "$NOTES")"
call PUT "$API/edits/$EDIT/tracks/$TRACK" -H 'Content-Type: application/json' -d "$BODY" >/dev/null
call POST "$API/edits/$EDIT:commit" >/dev/null
echo "versionCode $VC is on the $TRACK track"
