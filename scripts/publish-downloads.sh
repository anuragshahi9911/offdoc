#!/usr/bin/env bash
# Copy of slothtech-site/scripts/publish-downloads.sh, so CI can publish without that repo. Keep them in step.
# Publish app installers to the site's bucket, served by the same CloudFront:
#   scripts/publish-downloads.sh <app> <file>...
#   e.g. scripts/publish-downloads.sh offdoc OffDoc-1.0.0-6.apk OffDoc-1.0.0-6.dmg OffDoc-Setup-1.0.0-6.exe
# Files land at https://www.slothtechsolutions.com/downloads/<app>/<file name>, as downloads
# (Content-Disposition: attachment), cached for a year: file names carry the version, so never reuse one.
# downloads/<app>/latest.json lists each file with its size and SHA-256 (short cache).
# Each file is also copied to a fixed "latest" name per platform (OffDoc-Android.apk, OffDoc-macOS.dmg,
# OffDoc-Windows-Setup.exe), cached 5 minutes, so the site links never change between releases.
# scripts/deploy.sh never deletes downloads/.
# Credentials: FC_PROFILE (default personal; pey-deploy is refused), or in CI the role
# in the AWS_RELEASE_ROLE_ARN secret through GitHub OIDC (set FC_PROFILE=env to use the environment's credentials).
set -euo pipefail
PROFILE="${FC_PROFILE:-personal}"
[[ "$PROFILE" == "pey-deploy" ]] && { echo "refusing pey-deploy" >&2; exit 1; }
APP="${1:-}"; shift || true
[[ "$APP" =~ ^[a-z0-9-]+$ && $# -gt 0 ]] || { echo "usage: $0 <app> <file>..." >&2; exit 1; }

P=(--profile "$PROFILE"); [[ "$PROFILE" == env ]] && P=()
out() {
  aws cloudformation describe-stacks "${P[@]}" --region ap-south-1 --stack-name Slothtech-Site \
    --query "Stacks[0].Outputs[?OutputKey=='$1'].OutputValue | [0]" --output text
}
BUCKET="$(out BucketName)"; DIST="$(out DistributionId)"
[[ -n "$BUCKET" && "$BUCKET" != None ]] || { echo "site stack not found" >&2; exit 1; }
S3=(aws s3 "${P[@]}" --region ap-south-1)

type_of() {
  case "${1##*.}" in
    apk) echo application/vnd.android.package-archive ;;
    dmg) echo application/x-apple-diskimage ;;
    exe) echo application/vnd.microsoft.portable-executable ;;
    msix) echo application/msix ;;
    zip) echo application/zip ;;
    *) echo application/octet-stream ;;
  esac
}

latest_name() { # the fixed per-platform name for a file
  local n="$1" app="$2"; local title; title="$(echo "${app:0:1}" | tr a-z A-Z)${app:1}"; [[ "$app" == offdoc ]] && title=OffDoc
  case "$n" in *.apk) echo "$title-Android.apk" ;; *.dmg) echo "$title-macOS.dmg" ;; *.exe) echo "$title-Windows-Setup.exe" ;; *.msix) echo "$title-Windows.msix" ;; *) echo "" ;; esac
}
INVALIDATE=("/downloads/$APP/latest.json")
JSON="$(mktemp)"; echo '{"files":[' > "$JSON"; first=1
for f in "$@"; do
  [[ -f "$f" ]] || { echo "missing: $f" >&2; exit 1; }
  name="$(basename "$f")"
  [[ "$name" =~ ^[A-Za-z0-9._-]+$ ]] || { echo "file names must be URL-safe (no spaces): $name" >&2; exit 1; }
  sha="$(shasum -a 256 "$f" | cut -d' ' -f1)"; size="$(wc -c < "$f" | tr -d " ")"
  echo "==> $name ($size bytes)"
  "${S3[@]}" cp "$f" "s3://$BUCKET/downloads/$APP/$name" --content-type "$(type_of "$name")" \
    --content-disposition "attachment; filename=\"$name\"" --cache-control "public, max-age=31536000, immutable" --only-show-errors
  alias="$(latest_name "$name" "$APP")"
  if [[ -n "$alias" ]]; then
    "${S3[@]}" cp "s3://$BUCKET/downloads/$APP/$name" "s3://$BUCKET/downloads/$APP/$alias" --metadata-directive REPLACE \
      --content-type "$(type_of "$name")" --content-disposition "attachment; filename=\"$name\"" \
      --cache-control "public, max-age=300, s-maxage=300" --only-show-errors
    INVALIDATE+=("/downloads/$APP/$alias")
  fi
  [[ $first -eq 1 ]] || echo ',' >> "$JSON"; first=0
  printf '{"name":"%s","url":"/downloads/%s/%s","latest":"%s","bytes":%s,"sha256":"%s"}' "$name" "$APP" "$name" "${alias:+/downloads/$APP/$alias}" "$size" "$sha" >> "$JSON"
done
echo ']}' >> "$JSON"
# Keep the previous entry for any platform this run didn't publish (e.g. a release without Windows).
PREV="$(mktemp)"
if "${S3[@]}" cp "s3://$BUCKET/downloads/$APP/latest.json" "$PREV" --only-show-errors 2>/dev/null; then
  python3 - "$JSON" "$PREV" <<'PY'
import json, sys
new, prev = json.load(open(sys.argv[1])), json.load(open(sys.argv[2]))
kind = lambda f: (f.get("latest") or f["name"]).rsplit(".", 1)[-1]
have = {kind(f) for f in new["files"]}
new["files"] += [f for f in prev.get("files", []) if kind(f) not in have]
json.dump(new, open(sys.argv[1], "w"))
PY
fi
rm -f "$PREV"
"${S3[@]}" cp "$JSON" "s3://$BUCKET/downloads/$APP/latest.json" --content-type application/json \
  --cache-control "public, max-age=300, s-maxage=300" --only-show-errors
rm -f "$JSON"
aws cloudfront create-invalidation "${P[@]}" --distribution-id "$DIST" --paths "${INVALIDATE[@]}" --query 'Invalidation.Id' --output text
echo "Published: https://www.slothtechsolutions.com/downloads/$APP/"
