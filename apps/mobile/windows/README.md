# OffDoc for Windows

Same Flutter app and the same `offdoc/native` channel as iPhone, Android and Mac, with a Windows
engine behind it. **Status:** builds, starts and passes analyze, unit and integration tests
(engines, more engines, screens, viewers, locked inbox) on the `windows-latest` runner.

## Engine

| Job | Windows | Where |
|---|---|---|
| Merge, split, organize, rotate, delete pages, crop, repair, remove password, add password (AES-256), PDF details | qpdf (static, from vcpkg) | `runner/offdoc_native.cpp` |
| Compress PDF (re-encodes the pictures inside, text stays selectable) | qpdf + WIC | `runner/offdoc_native.cpp` |
| Watermark, page numbers, sign, edit PDF (overlays, pages stay vector) | qpdf content streams, Helvetica / Helvetica-Bold, WIC for pictures | `runner/offdoc_native.cpp` |
| Pictures from PDF (JPEGs exactly as stored) | qpdf + WIC | `runner/offdoc_native.cpp` |
| Image info, compress, resize, convert, form photo, remove location, photo details, encode | WIC | `runner/offdoc_native.cpp` |
| Image to text | Windows.Media.Ocr (C++/WinRT), on this computer | `runner/offdoc_native.cpp` |
| PDF text, PDF to images | PDFium (pdfrx, already in the app) | `lib/core/windows_engine.dart` |
| Word, slides, notes, text to PDF | `pdf` package in a background isolate, Segoe UI | `lib/core/windows_engine.dart` |
| Linked folders | the folder's path; Windows folder picker | `runner/offdoc_native.cpp` |

Every native job runs on its own thread; replies return to the platform thread through a window
message (`offdoc::kResultMessage`), so the window never waits on a job.

Hidden on Windows (left out of every list and search, never shown broken), see `lib/core/platform.dart`:
Scan (no document camera), Fill form, Flatten, Redact, Searchable PDF, Remove background, Read QR code.
That leaves 48 of the 55 tools.

Known limits on Windows: watermark and page-number text uses the PDF standard fonts, so letters
outside Western European ones (for example Hindi) print as `?`; Word to PDF lays out Indian scripts
without shaping; HEIC/WEBP can be read where Windows has the codecs but only JPG and PNG are written;
Hindi text recognition needs the Hindi language added in Windows Settings.

## Desktop behaviour

- Open from Explorer (double-click, Open with, command line), drag files onto the window: one file opens
  in the viewer, several go to the tools. A second launch hands its files to the open window.
- Ctrl+O opens files, Ctrl+W closes the open page, then the window. Minimum window 480x620.
- What OffDoc makes goes to `Documents\OffDoc`. Files are read where they are (nothing is copied in).

## Privacy

There is no network code. The installer (`packaging/offdoc.iss`) adds Windows Firewall rules that block
OffDoc.exe in both directions, so Windows enforces it. MSIX declares no network capability, but a
full-trust desktop app isn't network-restricted by MSIX itself; there the guarantee is the code.

## Build

The **Windows** workflow (`.github/workflows/windows.yml`) runs on pushes to `desktop`. On a Windows PC:

```powershell
# Visual Studio 2022 with "Desktop development with C++", Flutter 3.50.0, Git, vcpkg
vcpkg install qpdf:x64-windows-static-md --x-install-root=C:\offdoc-vcpkg
$env:OFFDOC_VCPKG_INSTALLED = "C:\offdoc-vcpkg"
cd apps\mobile
flutter pub get --enforce-lockfile
flutter analyze; flutter test
flutter test integration_test\engines_test.dart -d windows     # and more_engines, screens, viewers, locked_inbox
flutter build windows --release --obfuscate --split-debug-info=build\symbols
```

The workflow does all of that, launches the built `OffDoc.exe` to check it starts (and screenshots it),
runs the integration tests, and uploads `offdoc-windows` (zip, installer, MSIX, screenshot, test logs).
Artifacts are kept for one day, because anyone can download a public repository's artifacts, and debug symbols are
not uploaded. Download the build into your local builds folder:

```bash
gh run download --repo anuragshahi9911/offdoc -n offdoc-windows -D <builds folder>/desktop/windows
```

## Shipping: the owner decides

**Microsoft Store (recommended; free signing).** Register a Partner Center developer account,
reserve the name "OffDoc", then copy *Package/Identity/Name* and *Publisher* from Partner Center
(Product identity) into the workflow's MSIX step (it currently uses placeholders
`SlothtechSolutions.OffDoc` / `CN=Slothtech Solutions`). Upload the `.msix`: the Store signs it, so
no code-signing certificate is needed and users get no SmartScreen warning. Store listing privacy:
no data collected.

**Website download (.exe installer or zip).** Unsigned downloads show a SmartScreen warning
("Windows protected your PC" → More info → Run anyway) until the file builds reputation. Removing it
needs a paid code-signing certificate (OV/EV, or Azure Trusted Signing); nothing was bought. Once there
is one, sign `OffDoc.exe` and the installer with `signtool sign /fd sha256 /tr <timestamp url> /td sha256 ...`.

## Files

- `runner/offdoc_native.cpp|.h`: the engine and both channels. `runner/flutter_window.cpp`: drops,
  second-launch hand-over, minimum size, job replies. `runner/main.cpp`: command-line files, one window.
- `runner/CMakeLists.txt`: builds the engine as its own library (C++20, exceptions on) and links qpdf.
- `packaging/AppxManifest.xml`, `packaging/Assets/`: MSIX with file associations.
  `packaging/offdoc.iss`: Inno Setup installer with "Open with" registration and the firewall rules.
- Icons come from `brand/logo-1024.png`: `swift scripts/desktop-icons.swift` (on a Mac).
