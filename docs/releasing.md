# Releasing OffDoc

Owner notes for builds and store setup. The public overview is in the [README](../README.md).

## Local builds

```bash
scripts/build-app.sh android <build number>   # signed .aab for Google Play
scripts/build-app.sh ios <build number>       # archive, sign and upload to TestFlight
scripts/build-app.sh macos <build number>     # OffDoc.app (ad-hoc signed) and .dmg, not uploaded
scripts/build-app.sh windows <build number>   # on Windows; otherwise run the Windows workflow
```

- Bundle id / application id: `com.slothtech.offdoc` (share extension `com.slothtech.offdoc.share`, App Group `group.com.slothtech.offdoc`).
- Apple team: SLOTHTECH SOLUTIONS (`APPLE_TEAM_ID`). Local builds read account settings from
  `~/.config/offdoc/release.env` (outside the repo); CI reads them from GitHub secrets. iOS signing is cloud-managed through the App Store Connect
  API key (a `.p8` kept outside the repo, passed by path in `ASC_KEY_PATH`), so no certificates are created on
  the shared team.
- Android upload key: a keystore and `key.properties` outside the repo (`OFFDOC_KEYSTORE_PROPERTIES`).
- No secrets live in this repository. CI gets them from GitHub Actions secrets, and signs in to Google Play and
  AWS keylessly (Workload Identity Federation and GitHub OIDC), trusted only for this repo's `main` branch.

## One-time Apple setup (needs the account owner; the API can't do these)

1. App Store Connect → Apps → + New App: iOS, name "OffDoc: PDF, Word & Image", bundle id `com.slothtech.offdoc`, SKU `offdoc-ios`.
2. developer.apple.com → Identifiers → App Groups → +: `group.com.slothtech.offdoc`. Then open the App IDs
   `com.slothtech.offdoc` and `com.slothtech.offdoc.share` → App Groups → Configure → tick it → Save.

After that `scripts/build-app.sh ios <n>` archives, signs and uploads to TestFlight.
