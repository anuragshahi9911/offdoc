#!/usr/bin/env bash
# Build OffDoc for the stores.
#
#   scripts/build-app.sh android <build number>   -> signed .aab for Google Play
#   scripts/build-app.sh ios <build number>       -> .ipa, uploaded to TestFlight
#   scripts/build-app.sh macos <build number>     -> OffDoc.app + .dmg, Developer ID signed, notarized, stapled
#   scripts/build-app.sh macos-store <build number> -> Mac App Store build, uploaded to TestFlight (cloud signing)
#   scripts/build-app.sh windows <build number>   -> on Windows only: OffDoc.exe folder, zip (CI makes MSIX + installer)
#
# Desktop builds land in ~/workstation/personal/offdoc-builds/desktop/. The Mac build is signed and
# notarized here (see apps/mobile/macos/README.md); a release is never left unsigned.
# Windows packaging and signing: apps/mobile/windows/README.md and .github/workflows/windows.yml.
#
# Every upload needs a build number higher than the last one.
# Android signs with the upload key outside the repo (OFFDOC_KEYSTORE_PROPERTIES; never in git).
# iOS signs and uploads with the App Store Connect API key (cloud-managed signing:
# no certificates are created or touched on the shared team).
set -euo pipefail
PLATFORM="${1:-}"; BUILD="${2:-}"
[[ "$PLATFORM" =~ ^(android|ios|macos|macos-store|windows)$ ]] && [[ "$BUILD" =~ ^[1-9][0-9]*$ ]] || { echo "usage: $0 android|ios|macos|macos-store|windows <build number>" >&2; exit 1; }
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"; eval "$(mise env -s bash)"
VERSION="${APP_VERSION_NAME:-2.0.2}"
# Account settings come from the environment (CI: GitHub secrets) or, for local builds, from a file
# outside the repo: OFFDOC_ENV, default ~/.config/offdoc/release.env.
ENV_FILE="${OFFDOC_ENV:-$HOME/.config/offdoc/release.env}"
if [[ -f "$ENV_FILE" ]]; then set -a; . "$ENV_FILE"; set +a; fi
need() { [[ -n "${!1:-}" ]] || { echo "Set $1 (environment or $ENV_FILE)" >&2; exit 1; }; }
if [[ "$PLATFORM" =~ ^(ios|macos|macos-store)$ ]]; then need ASC_KEY_PATH; need ASC_KEY_ID; need ASC_ISSUER; need APPLE_TEAM_ID; fi
TEAM="${APPLE_TEAM_ID:-}"

cd apps/mobile
echo "OffDoc $VERSION ($BUILD) for $PLATFORM"
# Smaller, faster-loading release code: Dart symbols move out of the app into the builds folder
# (keep them to read crash stack traces: flutter symbolize -i <trace> -d <symbols file>).
SYMBOLS="$HOME/workstation/personal/offdoc-builds/symbols/$VERSION-$BUILD/$PLATFORM"
mkdir -p "$SYMBOLS"
RELEASE=(--obfuscate --split-debug-info="$SYMBOLS" --dart-define=OFFDOC_VERSION="$VERSION")
if [[ "$PLATFORM" == android ]]; then
  # Signed with the upload key (OFFDOC_KEYSTORE_PROPERTIES, or ~/workstation/personal/offdoc-keys/key.properties).
  # The .aab goes to Google Play; the 64-bit ARM .apk is the website download.
  OUT="${BUILDS_OUT:-$HOME/workstation/personal/offdoc-builds}"; mkdir -p "$OUT"
  flutter build appbundle --release "${RELEASE[@]}" --build-name="$VERSION" --build-number="$BUILD"
  cp build/app/outputs/bundle/release/app-release.aab "$OUT/OffDoc-$VERSION-$BUILD.aab"
  flutter build apk --release --target-platform android-arm64 --obfuscate --split-debug-info="$SYMBOLS-apk" --dart-define=OFFDOC_VERSION="$VERSION" \
    --build-name="$VERSION" --build-number="$BUILD"
  cp build/app/outputs/flutter-apk/app-release.apk "$OUT/OffDoc-$VERSION-$BUILD.apk"
  # Refuse to ship an APK signed with a debug key or with network access.
  APKSIGNER="$(ls "${ANDROID_HOME:-$HOME/Library/Android/sdk}"/build-tools/*/apksigner 2>/dev/null | tail -1)"
  [[ -n "$APKSIGNER" ]] && "$APKSIGNER" verify --print-certs "$OUT/OffDoc-$VERSION-$BUILD.apk" | grep -v "Android Debug" | grep -q "Signer #1 certificate DN" \
    || { [[ -z "$APKSIGNER" ]] && echo "apksigner not found: signature not checked" >&2; }
  if unzip -p "$OUT/OffDoc-$VERSION-$BUILD.apk" AndroidManifest.xml | python3 -c 'import sys; b=sys.stdin.buffer.read(); t="android.permission.INTERNET"; sys.exit(0 if t.encode() in b or t.encode("utf-16-le") in b else 1)'; then
    echo "Release APK requests INTERNET" >&2; exit 1; fi
  ls -lh "$OUT/OffDoc-$VERSION-$BUILD.aab" "$OUT/OffDoc-$VERSION-$BUILD.apk"
  exit 0
fi

DESKTOP_OUT="${DESKTOP_OUT:-$HOME/workstation/personal/offdoc-builds/desktop}"
if [[ "$PLATFORM" == macos-store ]]; then
  # Mac App Store: archived unsigned, given its entitlements, then signed by Apple's cloud signing
  # with the App Store Connect key and uploaded to TestFlight (same route as iOS).
  flutter build macos --release "${RELEASE[@]}" --build-name="$VERSION" --build-number="$BUILD"
  ARCHIVE="$PWD/build/macos/OffDoc-AppStore.xcarchive"; rm -rf "$ARCHIVE"; mkdir -p build/macos
  xcodebuild -workspace macos/Runner.xcworkspace -scheme Runner -configuration Release -destination 'generic/platform=macOS' \
    -archivePath "$ARCHIVE" -scmProvider system -packageAuthorizationProvider netrc \
    CODE_SIGNING_ALLOWED=NO archive > build/macos/archive.log 2>&1 \
    || { grep -E "error:" build/macos/archive.log | head -20; echo "archive failed" >&2; exit 1; }
  APP="$ARCHIVE/Products/Applications/OffDoc.app"
  find "$APP/Contents/Frameworks" -maxdepth 1 \( -name "*.framework" -o -name "*.dylib" \) -exec codesign --force -s - {} \; 2>/dev/null
  codesign --force -s - --entitlements macos/Runner/Release.entitlements "$APP"
  PLIST="$(mktemp -t offdoc-mac).plist"
  cat > "$PLIST" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>method</key><string>app-store-connect</string>
<key>destination</key><string>upload</string>
<key>signingStyle</key><string>automatic</string>
<key>teamID</key><string>$TEAM</string>
<key>uploadSymbols</key><true/>
</dict></plist>
PL
  xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportOptionsPlist "$PLIST" -exportPath build/macos/export -allowProvisioningUpdates \
    -authenticationKeyPath "$ASC_KEY_PATH" -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER" > build/macos/export.log 2>&1 || true
  grep -q "EXPORT SUCCEEDED" build/macos/export.log || { grep -E "error|Error" build/macos/export.log | head -20; echo "Mac App Store upload failed" >&2; exit 1; }
  echo "Uploaded OffDoc $VERSION ($BUILD) for the Mac App Store; it appears in TestFlight after Apple processes it."
  exit 0
fi
if [[ "$PLATFORM" == macos ]]; then
  # Website build: Developer ID signed (hardened runtime, secure timestamp), notarized by Apple and
  # stapled, app and DMG both, then checked with Gatekeeper. Any failed step stops the build:
  # nothing unsigned or unnotarized is ever produced as a release.
  # The identity lives in its own keychain (offdoc-signing.keychain-db), unlocked with a password
  # kept outside git. Notarization uses the
  # App Store Connect API key by path. Set it up once: apps/mobile/macos/README.md.
  IDENTITY="${MAC_SIGN_IDENTITY:-Developer ID Application: SLOTHTECH SOLUTIONS PRIVATE LIMITED ($TEAM)}"
  KEYS="$HOME/workstation/personal/offdoc-keys/developer-id"
  KC="offdoc-signing.keychain-db"
  [[ -f "$KEYS/keychain-password" ]] || { echo "Missing $KEYS/keychain-password (see macos/README.md)" >&2; exit 1; }
  security unlock-keychain -p "$(cat "$KEYS/keychain-password")" "$KC"
  security find-identity -v -p codesigning "$KC" | grep -q "$IDENTITY" || { echo "Signing identity not found: $IDENTITY" >&2; exit 1; }
  NOTARY=(--key "$ASC_KEY_PATH" --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER")
  notarize() { # submit, wait, and fail unless Apple says Accepted
    local out; out="$(xcrun notarytool submit "$1" "${NOTARY[@]}" --wait 2>&1)"; echo "$out" | grep -E "id:|status:" | tail -2
    echo "$out" | grep -q "status: Accepted" || { echo "Notarization failed for $1" >&2
      local id; id="$(echo "$out" | awk '/ id:/{print $2; exit}')"; [[ -n "$id" ]] && xcrun notarytool log "$id" "${NOTARY[@]}" >&2; exit 1; }
  }

  flutter build macos --release "${RELEASE[@]}" --build-name="$VERSION" --build-number="$BUILD"
  APP="$PWD/build/macos/Build/Products/Release/OffDoc.app"
  SIGN=(codesign --force --timestamp --options runtime --keychain "$KC" --sign "$IDENTITY")
  # Inside out: every framework and loose library first, then the app with its entitlements.
  find "$APP/Contents/Frameworks" -maxdepth 1 \( -name "*.framework" -o -name "*.dylib" \) -print0 | while IFS= read -r -d '' f; do "${SIGN[@]}" "$f" >/dev/null; done
  "${SIGN[@]}" --entitlements macos/Runner/Release.entitlements "$APP"
  codesign --verify --deep --strict --verbose=1 "$APP"
  if codesign -d --entitlements :- "$APP" 2>/dev/null | grep -q "network.client"; then echo "Release has a network entitlement" >&2; exit 1; fi

  echo "==> Notarizing the app"
  ZIP="$(mktemp -d)/OffDoc.zip"; ditto -c -k --keepParent "$APP" "$ZIP"; notarize "$ZIP"
  xcrun stapler staple "$APP" >/dev/null && xcrun stapler validate "$APP" >/dev/null

  mkdir -p "$DESKTOP_OUT"
  rm -rf "$DESKTOP_OUT/OffDoc.app"; ditto "$APP" "$DESKTOP_OUT/OffDoc.app"
  STAGE="$(mktemp -d)"; ditto "$APP" "$STAGE/OffDoc.app"; ln -s /Applications "$STAGE/Applications"
  DMG="$DESKTOP_OUT/OffDoc-$VERSION-$BUILD-macOS.dmg"; rm -f "$DMG"
  hdiutil create -volname "OffDoc" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG" >/dev/null
  rm -rf "$STAGE"
  codesign --force --timestamp --keychain "$KC" --sign "$IDENTITY" "$DMG"
  echo "==> Notarizing the disk image"
  notarize "$DMG"
  xcrun stapler staple "$DMG" >/dev/null && xcrun stapler validate "$DMG" >/dev/null

  # What a person's Mac will decide. Both must say "Notarized Developer ID".
  spctl -a -vv -t execute "$APP" 2>&1 | tee /dev/stderr | grep -q "source=Notarized Developer ID" || { echo "Gatekeeper rejects the app" >&2; exit 1; }
  spctl -a -vv -t open --context context:primary-signature "$DMG" 2>&1 | tee /dev/stderr | grep -q "source=Notarized Developer ID" || { echo "Gatekeeper rejects the disk image" >&2; exit 1; }
  du -sh "$DESKTOP_OUT/OffDoc.app" "$DMG"; shasum -a 256 "$DMG"
  exit 0
fi
if [[ "$PLATFORM" == windows ]]; then
  if [[ "$(uname -s)" != MINGW* && "$(uname -s)" != MSYS* ]]; then
    echo "Windows builds need Windows. Run the 'Windows' workflow by hand:" >&2
    echo "  gh workflow run windows.yml --repo anuragshahi9911/offdoc --ref main" >&2
    echo "then download the artifacts:  gh run download --repo anuragshahi9911/offdoc -n offdoc-windows -D $DESKTOP_OUT/windows" >&2
    exit 1
  fi
  : "${OFFDOC_VCPKG_INSTALLED:?set OFFDOC_VCPKG_INSTALLED (vcpkg install qpdf:x64-windows-static-md; see apps/mobile/windows/README.md)}"
  flutter build windows --release "${RELEASE[@]}" --build-name="$VERSION" --build-number="$BUILD"
  mkdir -p "$DESKTOP_OUT/windows"
  (cd build/windows/x64/runner/Release && zip -qr "$DESKTOP_OUT/windows/OffDoc-$VERSION-$BUILD-windows-x64.zip" .)
  ls -lh "$DESKTOP_OUT/windows"
  exit 0
fi

# Package downloads must not ask the keychain for GitHub logins (that hangs on a hidden prompt).
SPM=(-scmProvider system -packageAuthorizationProvider netrc -clonedSourcePackagesDirPath "$PWD/build/ios/SourcePackages")
flutter build ios --release --config-only "${RELEASE[@]}" --build-name="$VERSION" --build-number="$BUILD"
grep -q "DART_OBFUSCATION=true" ios/Flutter/Generated.xcconfig || { echo "Release flags missing from Generated.xcconfig" >&2; exit 1; }
(cd ios && xcodebuild -workspace Runner.xcworkspace -scheme Runner "${SPM[@]}" -resolvePackageDependencies >/dev/null)
ARCHIVE="$PWD/build/ios/OffDoc.xcarchive"
rm -rf "$ARCHIVE"; mkdir -p build/ios
AUTH=(-allowProvisioningUpdates -authenticationKeyPath "$ASC_KEY_PATH" -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER")
# The API key can't make development profiles, so the archive is built unsigned and the
# export step signs it for the App Store (cloud-managed certificate, nothing created locally).
xcodebuild -workspace ios/Runner.xcworkspace -scheme Runner -configuration Release \
  -destination 'generic/platform=iOS' -archivePath "$ARCHIVE" "${SPM[@]}" \
  CODE_SIGNING_ALLOWED=NO archive > build/ios/archive.log 2>&1 \
  || { grep -E "error:" build/ios/archive.log | head -40; echo "archive failed (full log: apps/mobile/build/ios/archive.log)" >&2; exit 1; }
# Ad-hoc sign with the entitlements, so the export keeps them (the cloud signing re-signs for the store).
# OffDoc has no app extensions: the share sheet opens the app itself through its document types.
APP="$ARCHIVE/Products/Applications/Runner.app"
for f in "$APP"/Frameworks/*; do codesign --force -s - "$f" 2>/dev/null; done
for ext in "$APP"/PlugIns/*.appex; do [ -e "$ext" ] && codesign --force -s - "$ext"; done
codesign --force -s - --entitlements ios/Runner/Runner.entitlements "$APP"
PLIST="$(mktemp -t offdoc-export).plist"
cat > "$PLIST" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>app-store-connect</string>
  <key>destination</key><string>${DESTINATION:-upload}</string>
  <key>teamID</key><string>$TEAM</string>
  <key>signingStyle</key><string>automatic</string>
  <key>uploadSymbols</key><true/>
  <key>manageAppVersionAndBuildNumber</key><false/>
</dict></plist>
PL
rm -rf "$PWD/build/ios/ipa"
xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportOptionsPlist "$PLIST" -exportPath "$PWD/build/ios/ipa" "${AUTH[@]}" > build/ios/export.log 2>&1 || true
grep -E "error|EXPORT|Upload succeeded|Uploaded" build/ios/export.log || true
grep -q "EXPORT SUCCEEDED" build/ios/export.log || { cat >&2 <<'HELP'
Export failed. If the errors mention "group.com.slothtech.offdoc", the App Group isn't on the developer
portal yet: developer.apple.com → Identifiers → App Groups → + → group.com.slothtech.offdoc, then edit
com.slothtech.offdoc and com.slothtech.offdoc.share → App Groups → Configure → tick it. Run again.
If it mentions no app record, create the app in App Store Connect (bundle id com.slothtech.offdoc).
HELP
exit 1; }
echo "Done. With DESTINATION=upload (default) the build is now processing in App Store Connect → TestFlight."
