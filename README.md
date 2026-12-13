# OffDoc

**55 PDF, Word and image tools that never upload your files.**
OffDoc runs entirely on the device, on iPhone, iPad, Android, Mac and Windows. There's no account, no ads, no analytics
and no server, and it works in airplane mode.

[App Store](https://apps.apple.com/app/id6845851013) ·
[Google Play](https://play.google.com/store/apps/details?id=com.slothtech.offdoc) ·
[Mac and Windows downloads](https://www.slothtechsolutions.com/offdoc/)

## Why it exists

A family member's medical report arrived as a password-protected PDF. Removing the password meant either uploading
it to an "unlock PDF" website or pasting it into an AI chatbot: a stranger's server, for a job a phone can do in
milliseconds. OffDoc does that job, and fifty-four others, on the device.

## Private by construction, not by promise

"We don't upload your files" is a policy. OffDoc makes it something the operating system enforces:

| Platform | How the app is kept off the network |
|---|---|
| Android | Release builds remove the `INTERNET` permission ([`src/release/AndroidManifest.xml`](apps/mobile/android/app/src/release/AndroidManifest.xml)), and the build fails if any dependency brings it back ([`scripts/build-app.sh`](scripts/build-app.sh)). |
| Mac | App Sandbox with no `network.client` entitlement, so the system refuses any connection. |
| Windows | No network code; the installer adds firewall rules that block the app. |
| iPhone and iPad | No networking code and no third-party SDKs that phone home. |

There are no analytics, crash-reporting or advertising SDKs on any platform.

## What it does

| Family | Tools |
|---|---|
| PDF | Merge, compress (3 levels), remove password, add password (AES-256), split / extract pages, organize (reorder, rotate, delete), sign, PDF → images, images → PDF, PDF → Word, PDF → text, watermark, page numbers, in-app viewer |
| Word | Word (.docx) → PDF (headings, lists, tables, images, Indian scripts), Word → text, text → Word, text → PDF |
| Images | Compress (by quality or to an exact KB target), resize, convert (JPG, PNG, HEIC on iPhone, WEBP on Android), crop & rotate, remove location and camera details |
| Scan & text | Camera scan to PDF (edge detection), image → text (English, Hindi on Android and on iPhones that support it) |
| Notes | Notes with headings, lists and checklists, pin, colour, search, export to PDF / Word / text |

Files come in from any app through the share sheet or "Open in". Results stay in OffDoc's Files tab and, on iPhone,
in the Files app.

## How it's built

One Flutter codebase for the interface, with the heavy work done by each platform's own engines. Everything in this
diagram runs on the user's device; there is no server.

```mermaid
flowchart TB
  subgraph inbound["Files come in"]
    share["Share sheet / Open in"]
    pick["Files, Photos, camera scan"]
  end

  subgraph app["OffDoc on the device"]
    ui["Flutter UI (Dart)<br/>screens, tool flows, viewers, notes"]
    store[("App storage<br/>Files tab, notes")]
    subgraph engines["Native engines, one per platform"]
      apple["iPhone, iPad, Mac<br/>Swift: PDFKit, ImageIO,<br/>Vision, TextKit"]
      android["Android<br/>Kotlin: PdfBox, ImageDecoder,<br/>ML Kit, StaticLayout"]
      windows["Windows<br/>C++: qpdf, WIC,<br/>Windows.Media.Ocr"]
    end
    pdfium["PDFium (pdfrx)<br/>viewing and thumbnails"]
  end

  out["Share, Save to Files, Open in another app"]
  net(["Network"])

  share --> ui
  pick --> ui
  ui -- "file paths over a method channel,<br/>never file bytes" --> engines
  engines -- "new file path" --> ui
  ui <--> pdfium
  ui <--> store
  ui --> out
  app -. "blocked by the OS:<br/>no INTERNET permission, sandbox, firewall rules" .-> net
```

| Piece | iPhone and Mac | Android | Windows |
|---|---|---|---|
| PDF merge, split, organize, passwords | PDFKit | PdfBox-Android (Apache 2.0) | qpdf (Apache 2.0) |
| PDF compress | PDFKit JPEG + screen-size image options (text kept); "Strong" rasterizes | Re-encodes every image inside the PDF (text kept) | qpdf + WIC, re-encodes images (text kept) |
| Watermark, page numbers, signature | PDF redraw with overlays (vector kept) | PdfBox content stream overlays | qpdf content stream overlays |
| Word / notes / text → PDF | TextKit layout (all scripts) | StaticLayout (all scripts) | `pdf` package in an isolate (Indian scripts unshaped) |
| Images | ImageIO (downsample on decode, orientation, metadata control) | ImageDecoder / BitmapFactory + ExifInterface | WIC |
| Text recognition | Vision | ML Kit (Latin + Devanagari models bundled) | Windows.Media.Ocr |
| Scanner (phones only) | VisionKit (cunning_document_scanner) | ML Kit document scanner | hidden (no camera) |
| PDF viewing and thumbnails | pdfrx (PDFium) | pdfrx (PDFium) | pdfrx (PDFium; also PDF text and page images) |

Decisions worth knowing about:

- **Native engines, not one cross-platform PDF library.** Each OS already ships a fast, well-tested PDF and imaging
  stack with hardware-accelerated decoding and text recognition. Using it keeps the app small and fast, and keeps
  the output faithful: compression re-encodes images but leaves text as text.
- **Paths, not bytes, across the bridge.** Files cross the Flutter to native boundary as paths. Heavy work runs on
  background threads, images are decoded at the size they're needed, and Android streams PDFs through temporary
  files, so 300-page documents don't run phones out of memory.
- **Redaction that actually removes content.** Most tools draw a black box that can be lifted off, leaving the text
  underneath selectable. OffDoc rasterizes each page that has a redaction, with the boxes burned in, so nothing
  survives under them.
- **One Mac engine, not two.** The Mac app compiles the iPhone's Swift engine directly, and a small compatibility
  file maps UIKit names to AppKit.

Code size: about 10,000 lines of Dart, 1,400 of Swift, 1,600 of Kotlin and 1,400 of C++.

### Desktop

| | Mac | Windows |
|---|---|---|
| Hidden tools | Scan (54 of 55 shown) | Scan, Fill form, Flatten, Redact, Searchable PDF, Remove background, Read QR code (48 shown) |
| Network | App Sandbox without any network entitlement | no network code; the installer adds firewall block rules |
| Open files | Finder (double-click, Open With), Dock, drag onto the window; ⌘O, ⌘W | Explorer (double-click, Open with), drag onto the window; Ctrl+O, Ctrl+W |
| Details | [apps/mobile/macos/README.md](apps/mobile/macos/README.md) | [apps/mobile/windows/README.md](apps/mobile/windows/README.md) |

## Testing

```bash
cd apps/mobile
flutter test                                          # Dart logic and widget tests: page ranges, Word round trips, redaction box editing
flutter test integration_test/engines_test.dart -d <device>   # every native engine, on a real device or emulator
```

Integration tests drive each platform's engines on real files (merge, split, compress, passwords, OCR, Word
conversion, redaction), along with a performance suite and the screens used for store screenshots.

## Release pipeline

Every platform is built, signed and shipped from GitHub Actions, with no laptop involved:

```mermaid
flowchart LR
  dev["Owner runs it by hand"] --> release["Actions: Release<br/>build number"]

  subgraph build["Parallel jobs"]
    a["Android<br/>signed .aab and .apk"]
    i["iOS<br/>archive"]
    ms["Mac App Store<br/>build"]
    md["Mac direct<br/>Developer ID, notarized,<br/>stapled .dmg"]
    w["Windows<br/>installer and MSIX"]
  end

  release --> a & i & ms & md & w

  a -- "keyless: Workload<br/>Identity Federation" --> playint["Google Play<br/>internal track"]
  i -- "App Store Connect API key" --> tf["TestFlight"]
  ms --> tf
  a -- ".apk" --> pub["Publish job"]
  md -- ".dmg" --> pub
  w -- ".exe" --> pub
  pub -- "keyless: GitHub OIDC" --> site["slothtechsolutions.com<br/>S3 + CloudFront, latest.json<br/>with size and SHA-256"]

  playint -- "Actions: Promote<br/>same build, no rebuild" --> playprod["Google Play<br/>production"]
  tf -- "submitted by a person<br/>after testing" --> appstore["App Store and<br/>Mac App Store"]
```

- **No long-lived cloud keys.** CI signs in to Google Play through Workload Identity Federation and to AWS through
  GitHub OIDC. Both trust only this repository's `main` branch.
- **Signing material stays out of the repo.** Apple signing is cloud-managed through an App Store Connect API key;
  the Android upload key and the Developer ID certificate are GitHub Actions secrets.
- **Store submission is a deliberate human step**, after testers have the build.

Owner notes for local builds and store setup: [docs/releasing.md](docs/releasing.md).

## Repository layout

```
apps/mobile/                 Flutter app for all five platforms
  lib/core/                  native bridge, file store, Word reader and writer
  lib/tools/                 every tool
  lib/ui/                    screens, theme, notes, viewers
  ios/Runner/OffDocNative.swift        PDF, image, OCR and text engines for iPhone, iPad and Mac
  ios/ShareExtension/        share-sheet extension
  android/app/src/main/kotlin/…        the Android engines
  windows/runner/offdoc_native.cpp     the Windows engine
  macos/                     the Mac app (reuses the iPhone engine)
  test/, integration_test/   unit, widget and on-device tests
.github/workflows/           release, promote and Windows pipelines
scripts/                     build, Play upload and promote, website publishing
brand/                       logo and store artwork
```

## Run it

```bash
mise install                  # pinned Flutter and tool versions
cd apps/mobile && flutter run
```

## Known limits

- Old binary `.doc` files aren't read; save them as `.docx`.
- Word to PDF simplifies complex layouts (columns, text boxes). PDF to Word gives the text, not the layout.
- Windows hides a few tools that need engines Windows doesn't ship (listed in the Desktop table).

## Licence

You may read this code; you may not reuse it or use it to train AI models. See [LICENSE](LICENSE).
This repository is read-only: it doesn't accept issues or pull requests. Report security concerns to
support@slothtechsolutions.com. Made by [Slothtech Solutions](https://www.slothtechsolutions.com).
