# OffDoc for Mac

The Mac app is the Flutter app with the iPhone's engine. `ios/Runner/OffDocNative.swift` is compiled
into both targets (PDFKit, Vision, ImageIO, Core Image, TextKit); `macos/Runner/AppKitCompat.swift`
supplies the few UIKit names it uses, built on Core Graphics, so there is one engine to maintain.

| Piece | File |
|---|---|
| Engine (shared with iOS) | `../ios/Runner/OffDocNative.swift` (`#if os(iOS)` / `#else` where UIKit and AppKit differ) |
| UIKit names on AppKit | `Runner/AppKitCompat.swift` (`UIImage`, `UIGraphicsImageRenderer`, `UIGraphicsPDFRenderer`) |
| Finder open, Dock drop | `Runner/AppDelegate.swift` (`application(_:open:)`) |
| Window, drag and drop, size | `Runner/MainFlutterWindow.swift` (min 480x620, starts at 1100x800, `offdoc/desktop` channel) |
| Menu bar (Open ⌘O, Close ⌘W) | `lib/ui/desktop.dart` (`PlatformMenuBar`) |
| Document types | `Runner/Info.plist` (same types and ranks as iOS) |
| Sandbox | `Runner/Release.entitlements`, `Runner/DebugProfile.entitlements` |
| Icon | `Runner/Assets.xcassets/AppIcon.appiconset` (from `brand/logo-1024.png`: `swift scripts/desktop-icons.swift`) |

Bundle id `com.slothtech.offdoc` (the iOS one, so one App Store record can sell both), macOS 13.4 or
later (PDFKit's JPEG and screen-size write options need 13.4), category Productivity.

## Privacy: the sandbox makes the network impossible

Release builds run in the App Sandbox with only:

- `com.apple.security.files.user-selected.read-write`: files and folders the person picks, opens from
  Finder or drops on the window;
- `com.apple.security.files.bookmarks.app-scope`: linked folders stay linked after a restart.

There is no `com.apple.security.network.client` (or server) entitlement, so macOS refuses every
network connection OffDoc could try. `scripts/build-app.sh macos` fails if one ever appears.
Debug and profile builds add `network.server` and `allow-jit` only because `flutter run` and
`flutter test` talk to the Dart VM on this Mac. Debug builds also keep their window floating and
awake (`MainFlutterWindow.swift`), so integration tests don't stall when the window is covered.

## What's different from the phone

- **Scan** is hidden (no document camera). Everything else in the tool list works, using the same
  engines as on iPhone, including OCR in Hindi and background removal (macOS 14 or later).
- **Crop & rotate** and **Form photo → choose the crop myself** use OffDoc's own crop screen
  (`lib/ui/crop_page.dart`); the phone's system cropper doesn't exist on desktop.
- Files opened from Finder (double-click, Open With, Dock, drag onto the window) open in the viewer;
  several at once are offered to the tools, like sharing on the phone.
- Wide windows put the Tools / Notes / Files tabs on the left and keep pages to a readable width;
  documents and pictures use the whole window.
- What OffDoc makes is kept in its sandbox (`~/Library/Containers/com.slothtech.offdoc/Data/Documents/OffDoc`).
  The Files tab has Save to…, Share and Show in Finder.

## Build and test

```bash
cd apps/mobile
flutter analyze && flutter test
flutter test integration_test/engines_test.dart -d macos     # and more_engines, screens, viewers, locked_inbox
../../scripts/build-app.sh macos <build number>              # release: obfuscated, symbols kept apart
```

The release build is ad-hoc signed and written, with a `.dmg`, to
a local builds folder outside the repo. Symbols for stack traces go to
`<builds folder>/symbols/<version>-<build>/macos`.

An ad-hoc signed app runs on the Mac that built it. On another Mac, Gatekeeper blocks it until it
is signed for one of the two channels below.

## Shipping: the owner decides

### Option A: Mac App Store

Uses the same App Store Connect API key and cloud-managed signing as iOS. Mac uploads also need an
installer signature (Mac Installer Distribution); Xcode's cloud signing is expected to provide it
during export, but this hasn't been tried on this team yet. If export asks for a certificate, that
is a certificate decision for the owner.


1. App Store Connect → the OffDoc app record → add the **macOS** platform (same bundle id
   `com.slothtech.offdoc`, so it can be a universal purchase with iOS).
2. developer.apple.com → Identifiers → `com.slothtech.offdoc`: make sure **App Sandbox** is fine as is
   (no extra capabilities are needed; App Groups are not used on Mac).
3. Archive and upload with the same App Store Connect API key the iOS build uses (cloud-managed
   signing, no local certificates):
   ```bash
   cd apps/mobile
   flutter build macos --release --obfuscate --split-debug-info=<symbols folder> --build-name=1.0.0 --build-number=<n> --config-only
   xcodebuild -workspace macos/Runner.xcworkspace -scheme Runner -configuration Release \
     -destination 'generic/platform=macOS' -archivePath build/macos/OffDoc.xcarchive archive
   xcodebuild -exportArchive -archivePath build/macos/OffDoc.xcarchive -exportPath build/macos/export \
     -exportOptionsPlist <plist with method app-store-connect, teamID $APPLE_TEAM_ID, destination upload> \
     -allowProvisioningUpdates -authenticationKeyPath "$ASC_KEY_PATH" \
     -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER"
   ```
   The Mac App Store requires the sandbox (already on) and the privacy answers ("Data not collected").
4. Screenshots: 1280x800 or larger (the app looks right at 1440x900).

### Option B: Download from the website (notarized Developer ID)

1. Create a **Developer ID Application** certificate (Account Holder only; this is a new
   certificate on the SLOTHTECH team, so it's the owner's call).
2. Sign with it, hardened runtime and the release entitlements, then notarize and staple:
   ```bash
   codesign --force --options runtime --timestamp --sign "$MAC_SIGN_IDENTITY" \
     --entitlements macos/Runner/Release.entitlements OffDoc.app   # frameworks first, then the app
   ditto -c -k --keepParent OffDoc.app OffDoc.zip
   xcrun notarytool submit OffDoc.zip --key "$ASC_KEY_PATH" \
     --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER" --wait
   xcrun stapler staple OffDoc.app
   ```
3. Make the `.dmg` from the stapled app (the `macos` target of `scripts/build-app.sh` shows the
   `hdiutil` line), sign and staple the `.dmg` too, and host it.

Both options can coexist (same bundle id); updates for the website copy would be manual.
