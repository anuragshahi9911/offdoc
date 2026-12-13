import CoreImage
import CoreText
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import Vision
#if os(iOS)
import Flutter
import LinkPresentation
import UIKit
import VisionKit
#else
// macOS builds this same file; AppKitCompat.swift (macOS target only) supplies the few
// UIKit names used here (UIImage, UIGraphicsImageRenderer, UIGraphicsPDFRenderer…).
import Cocoa
import FlutterMacOS
#endif

/// "offdoc/native": every PDF job and the share-sheet inbox, on the iPhone (or Mac) itself.
/// Work runs off the main thread; files go in and out by path, never as bytes.
final class OffDocNative: NSObject {
  static let shared = OffDocNative()
  static let appGroup = "group.com.slothtech.offdoc"
  private var channel: FlutterMethodChannel?
  private let queue = DispatchQueue(label: "offdoc.pdf", qos: .userInitiated, attributes: .concurrent)
  private var pending: [String] = []
  private var pendingView = true
  private let lock = NSLock()

  func register(_ registrar: FlutterPluginRegistrar) {
    #if os(iOS)
    let ch = FlutterMethodChannel(name: "offdoc/native", binaryMessenger: registrar.messenger())
    #else
    let ch = FlutterMethodChannel(name: "offdoc/native", binaryMessenger: registrar.messenger)
    #endif
    channel = ch
    ch.setMethodCallHandler { [weak self] call, result in self?.handle(call, result) }
    collectSharedFiles()
  }

  // MARK: Inbox (share extension and "Open in")

  /// Files a share extension left in the App Group, moved into the app's Inbox.
  func collectSharedFiles() {
    guard let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: Self.appGroup) else { return }
    let shared = group.appendingPathComponent("Shared", isDirectory: true)
    guard let batches = try? FileManager.default.contentsOfDirectory(at: shared, includingPropertiesForKeys: nil) else { return }
    var found: [String] = []
    for batch in batches.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
      let files = (try? FileManager.default.contentsOfDirectory(at: batch, includingPropertiesForKeys: nil)) ?? []
      for f in files { if let moved = moveToInbox(f) { found.append(moved) } }
      try? FileManager.default.removeItem(at: batch)
    }
    add(found, view: false)
  }

  /// A file opened with "Open in OffDoc" / "Copy to OffDoc".
  func receive(url: URL) {
    if url.scheme == "offdoc" { collectSharedFiles(); return }
    guard url.isFileURL else { return }
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    // Opened to read: a temporary copy (cleared after a day), so Files doesn't fill with duplicates.
    if let opened = copyToOpened(url) { add([opened], view: true) }
  }

  /// [view]: opened with "Open in OffDoc" (show the file) rather than shared (offer tools).
  private func add(_ paths: [String], view: Bool) {
    guard !paths.isEmpty else { return }
    lock.lock(); pending.append(contentsOf: paths); if !view { pendingView = false }; lock.unlock()
    DispatchQueue.main.async { self.channel?.invokeMethod("inboxChanged", arguments: nil) }
  }

  private func moveToInbox(_ src: URL, copy: Bool = false) -> String? {
    let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    let dir = docs.appendingPathComponent("Inbox", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    var dest = dir.appendingPathComponent(src.lastPathComponent)
    let base = dest.deletingPathExtension().lastPathComponent, ext = dest.pathExtension
    var n = 2
    while FileManager.default.fileExists(atPath: dest.path) {
      dest = dir.appendingPathComponent(ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)"); n += 1
    }
    do {
      if copy { try FileManager.default.copyItem(at: src, to: dest) } else { try FileManager.default.moveItem(at: src, to: dest) }
      // The same file shared again: keep the one already in the Inbox, not a second copy.
      let others = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey])) ?? []
      if let twin = others.first(where: { $0.lastPathComponent != dest.lastPathComponent && Self.sameFile($0, dest) }) {
        try? FileManager.default.removeItem(at: dest)
        return twin.path
      }
      return dest.path
    } catch { return nil }
  }

  // MARK: Opened files and linked folders

  /// Files opened only to read: Caches/opened, cleared after a day.
  private static var openedDir: URL {
    let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
    let d = caches.appendingPathComponent("opened", isDirectory: true)
    try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    return d
  }

  private func copyToOpened(_ src: URL) -> String? {
    let fm = FileManager.default
    let cutoff = Date().addingTimeInterval(-86_400)
    for old in (try? fm.contentsOfDirectory(at: Self.openedDir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] {
      if let d = try? old.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, d < cutoff { try? fm.removeItem(at: old) }
    }
    let dir = Self.openedDir.appendingPathComponent("v\(Int(Date().timeIntervalSince1970 * 1000))", isDirectory: true)
    try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
    let dest = dir.appendingPathComponent(src.lastPathComponent)
    return (try? fm.copyItem(at: src, to: dest)) != nil ? dest.path : nil
  }

  /// Same bytes? Size first, then a streamed compare.
  static func sameFile(_ a: URL, _ b: URL) -> Bool {
    let sa = (try? a.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? -1
    let sb = (try? b.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? -2
    guard sa == sb, let x = try? FileHandle(forReadingFrom: a), let y = try? FileHandle(forReadingFrom: b) else { return false }
    defer { try? x.close(); try? y.close() }
    while true {
      let dx = (try? x.read(upToCount: 1 << 16)) ?? nil, dy = (try? y.read(upToCount: 1 << 16)) ?? nil
      if dx != dy { return false }
      if dx == nil || dx!.isEmpty { return true }
    }
  }

  private var pickResult: FlutterResult?
  /// Folders being read: security-scoped access stays open while OffDoc runs.
  private var scoped: [String: URL] = [:]
  private let scopedLock = NSLock()
  private static let docTypes: Set<String> = ["pdf", "docx", "xlsx", "pptx", "csv", "txt", "md",
    "jpg", "jpeg", "png", "heic", "heif", "webp", "gif", "tif", "tiff", "bmp"]

  #if os(iOS)
  private func pickFolder(_ result: @escaping FlutterResult) {
    guard pickResult == nil else { result(FlutterError(code: "busy", message: "A folder picker is already open.", details: nil)); return }
    let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }
      ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
    guard var top = scene?.windows.first(where: { $0.isKeyWindow })?.rootViewController ?? scene?.windows.first?.rootViewController else {
      result(FlutterError(code: "failed", message: "Can't show the folder picker.", details: nil)); return
    }
    while let p = top.presentedViewController { top = p }
    let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder])
    picker.delegate = self
    picker.allowsMultipleSelection = false
    pickResult = result
    top.present(picker, animated: true)
  }
  #else
  /// The Mac's folder picker. The bookmark is security-scoped, so the sandboxed app keeps access
  /// to the folder after it restarts (entitlement com.apple.security.files.bookmarks.app-scope).
  private func pickFolder(_ result: @escaping FlutterResult) {
    guard pickResult == nil else { result(FlutterError(code: "busy", message: "A folder picker is already open.", details: nil)); return }
    pickResult = result
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.allowsMultipleSelection = false
    panel.prompt = "Link folder"
    panel.message = "Choose a folder. OffDoc lists the documents in it and opens them where they are."
    let done: (NSApplication.ModalResponse) -> Void = { [weak self] response in
      guard let self else { return }
      let r = self.pickResult; self.pickResult = nil
      guard response == .OK, let url = panel.url else { r?(nil); return }
      guard let data = try? url.bookmarkData(options: Self.bookmarkOptions, includingResourceValuesForKeys: nil, relativeTo: nil) else {
        r?(FlutterError(code: "failed", message: "OffDoc couldn't keep access to this folder.", details: nil)); return
      }
      r?(["ref": data.base64EncodedString(), "name": url.lastPathComponent])
    }
    if let window = NSApp.keyWindow ?? NSApp.mainWindow { panel.beginSheetModal(for: window, completionHandler: done) } else { done(panel.runModal()) }
  }
  #endif

  #if os(iOS)
  static let bookmarkOptions: URL.BookmarkCreationOptions = []
  static let resolveOptions: URL.BookmarkResolutionOptions = []
  #else
  static let bookmarkOptions: URL.BookmarkCreationOptions = [.withSecurityScope]
  static let resolveOptions: URL.BookmarkResolutionOptions = [.withSecurityScope]
  #endif

  /// Resolves a folder bookmark and starts (or keeps) access to it. Returns the URL and a fresh
  /// bookmark when the stored one went stale.
  private func folderURL(_ ref: String) throws -> (URL, String?) {
    scopedLock.lock(); defer { scopedLock.unlock() }
    if let u = scoped[ref] { return (u, nil) }
    guard let data = Data(base64Encoded: ref) else { throw JobError(code: "lost", message: "This folder link is broken. Link it again.") }
    var stale = false
    guard let url = try? URL(resolvingBookmarkData: data, options: Self.resolveOptions, relativeTo: nil, bookmarkDataIsStale: &stale) else {
      throw JobError(code: "lost", message: "OffDoc can't find this folder any more. Link it again.")
    }
    guard url.startAccessingSecurityScopedResource() else {
      throw JobError(code: "lost", message: "OffDoc lost access to this folder. Link it again.")
    }
    scoped[ref] = url
    var fresh: String?
    if stale, let d = try? url.bookmarkData(options: Self.bookmarkOptions, includingResourceValuesForKeys: nil, relativeTo: nil) {
      fresh = d.base64EncodedString()
      scoped[fresh!] = url
    }
    return (url, fresh)
  }

  private func listFolder(_ a: [String: Any]) throws -> [String: Any] {
    let ref = a["ref"] as? String ?? ""
    let (root, fresh): (URL, String?)
    do { (root, fresh) = try folderURL(ref) } catch let e as JobError where e.code == "lost" { return ["files": [], "lost": true] }
    var files: [[String: Any]] = []
    let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
    var coordError: NSError?
    // Coordinated, so iCloud Drive folders list what's in the cloud too.
    NSFileCoordinator().coordinate(readingItemAt: root, options: [.immediatelyAvailableMetadataOnly], error: &coordError) { dir in
      guard let walker = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return }
      let base = dir.standardizedFileURL.path
      for case let u as URL in walker {
        if files.count >= 3000 { break }
        if walker.level > 5 { walker.skipDescendants(); continue }
        guard Self.docTypes.contains(u.pathExtension.lowercased()),
              let v = try? u.resourceValues(forKeys: Set(keys)), v.isRegularFile == true else { continue }
        let rel = u.deletingLastPathComponent().standardizedFileURL.path
        let folder = rel.count > base.count ? String(rel.dropFirst(base.count + 1)) : ""
        files.append(["id": u.path, "path": u.path, "name": u.lastPathComponent, "folder": folder,
                      "size": v.fileSize ?? 0, "modified": Int((v.contentModificationDate?.timeIntervalSince1970 ?? 0) * 1000)])
      }
    }
    files.sort { ($0["modified"] as? Int ?? 0) > ($1["modified"] as? Int ?? 0) }
    var out: [String: Any] = ["files": files, "lost": false]
    if let fresh { out["ref"] = fresh }
    return out
  }

  /// A linked file is read where it lives; coordination downloads it first if it's only in iCloud.
  private func openLinked(_ a: [String: Any]) throws -> String {
    let ref = a["ref"] as? String ?? ""
    _ = try folderURL(ref)
    let url = URL(fileURLWithPath: a["path"] as? String ?? a["id"] as? String ?? "")
    var err: NSError?
    var ok = false
    NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &err) { u in ok = FileManager.default.isReadableFile(atPath: u.path) }
    guard ok else { throw JobError(code: "unreadable", message: err?.localizedDescription ?? "OffDoc can't read this file.") }
    return url.path
  }

  private func unlinkFolder(_ a: [String: Any]) {
    let ref = a["ref"] as? String ?? ""
    scopedLock.lock(); defer { scopedLock.unlock() }
    if let u = scoped.removeValue(forKey: ref) { u.stopAccessingSecurityScopedResource() }
  }

  // MARK: Scanning paper (VisionKit on iPhone; page finding and straightening with Vision and
  // Core Image also work on the Mac)

  private var scanResult: FlutterResult?
  private var scanDir: URL?

  #if os(iOS)
  private func topController() -> UIViewController? {
    let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }
      ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
    var top = scene?.windows.first(where: { $0.isKeyWindow })?.rootViewController ?? scene?.windows.first?.rootViewController
    while let p = top?.presentedViewController { top = p }
    return top
  }

  /// The share sheet, with each file's name and a picture of its first page in the header, and
  /// an optional line of text that goes only to apps that send messages.
  private func share(_ a: [String: Any], _ result: @escaping FlutterResult) {
    let paths = (a["paths"] as? [String]) ?? []
    guard !paths.isEmpty, let top = topController() else { result(nil); return }
    let files = paths.map { ShareFile(URL(fileURLWithPath: $0)) }
    // the first page is drawn off the main thread, so a big PDF can't freeze the app
    queue.async {
      files.first?.prepare()
      DispatchQueue.main.async { self.present(files, a, top, result) }
    }
  }

  private func present(_ files: [ShareFile], _ a: [String: Any], _ top: UIViewController, _ result: @escaping FlutterResult) {
    var items: [Any] = files
    if let text = a["text"] as? String, !text.isEmpty { items.append(ShareNote(text)) }
    let sheet = UIActivityViewController(activityItems: items, applicationActivities: nil)
    if let pop = sheet.popoverPresentationController { // iPad
      pop.sourceView = top.view
      pop.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 0, height: 0)
      pop.permittedArrowDirections = []
    }
    var answered = false
    sheet.completionWithItemsHandler = { _, _, _, _ in
      if !answered { answered = true; result(nil) }
    }
    top.present(sheet, animated: true)
  }

  /// Apple's document camera: finds the page edges live and straightens each page.
  private func scanDocument(_ a: [String: Any], _ result: @escaping FlutterResult) {
    guard VNDocumentCameraViewController.isSupported else {
      result(FlutterError(code: "unavailable", message: "This device has no camera for scanning. Use photos instead.", details: nil)); return
    }
    guard scanResult == nil, let top = topController() else {
      result(FlutterError(code: "busy", message: "The scanner is already open.", details: nil)); return
    }
    scanDir = URL(fileURLWithPath: a["dir"] as? String ?? NSTemporaryDirectory())
    scanResult = result
    let vc = VNDocumentCameraViewController()
    vc.delegate = self
    top.present(vc, animated: true)
  }
  #else
  /// No document camera on the Mac: the Scan tool is hidden there (lib/core/platform.dart).
  private func scanDocument(_ a: [String: Any], _ result: @escaping FlutterResult) {
    result(FlutterError(code: "unavailable", message: "This Mac has no document camera. Use Images to PDF instead.", details: nil))
  }
  #endif

  /// Corners of the page in a photo, as fractions with the origin at top left:
  /// [tlX, tlY, trX, trY, brX, brY, blX, blY]. A frame just inside the photo when none is found.
  private func detectPage(_ a: [String: Any]) throws -> [Double] {
    let url = URL(fileURLWithPath: a["path"] as? String ?? "")
    guard let ci = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]) else {
      throw JobError(code: "unreadable", message: "This photo can't be read.")
    }
    let small = ci.transformed(by: CGAffineTransform(scaleX: min(1, 1200 / max(ci.extent.width, ci.extent.height)), y: min(1, 1200 / max(ci.extent.width, ci.extent.height))))
    let req = VNDetectRectanglesRequest()
    req.maximumObservations = 1
    req.minimumAspectRatio = 0.3
    req.minimumSize = 0.2
    req.quadratureTolerance = 30
    req.minimumConfidence = 0.5
    try VNImageRequestHandler(ciImage: small, options: [:]).perform([req])
    guard let r = req.results?.first else { return [0.06, 0.06, 0.94, 0.06, 0.94, 0.94, 0.06, 0.94] }
    // Vision's origin is bottom left; Flutter's is top left.
    return [r.topLeft, r.topRight, r.bottomRight, r.bottomLeft].flatMap { [Double($0.x), Double(1 - $0.y)] }
  }

  /// Straightens the page inside the corners and cleans it ("clean": white paper, dark ink;
  /// "gray"; "color"). Writes a JPEG.
  private func warpPage(_ a: [String: Any]) throws -> [String: Any] {
    let url = URL(fileURLWithPath: a["path"] as? String ?? "")
    guard let ci = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]) else {
      throw JobError(code: "unreadable", message: "This photo can't be read.")
    }
    let c = (a["corners"] as? [NSNumber] ?? []).map { CGFloat(truncating: $0) }
    guard c.count == 8 else { throw JobError(code: "failed", message: "The page corners are missing.") }
    let w = ci.extent.width, h = ci.extent.height
    func pt(_ i: Int) -> CIVector { CIVector(x: ci.extent.minX + c[i] * w, y: ci.extent.minY + (1 - c[i + 1]) * h) }
    var img = ci.applyingFilter("CIPerspectiveCorrection", parameters: [
      "inputTopLeft": pt(0), "inputTopRight": pt(2), "inputBottomRight": pt(4), "inputBottomLeft": pt(6),
    ])
    switch a["mode"] as? String ?? "clean" {
    case "color":
      img = img.applyingFilter("CIColorControls", parameters: [kCIInputContrastKey: 1.08, kCIInputSaturationKey: 1.05])
    case "gray":
      img = img.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0, kCIInputContrastKey: 1.15])
    default:
      img = img.applyingFilter("CIDocumentEnhancer", parameters: ["inputAmount": 1.2])
        .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0, kCIInputContrastKey: 1.25, kCIInputBrightnessKey: 0.04])
    }
    let maxSide = CGFloat((a["maxSide"] as? NSNumber)?.doubleValue ?? 3000)
    let scale = min(1, maxSide / max(img.extent.width, img.extent.height))
    if scale < 1 { img = img.transformed(by: CGAffineTransform(scaleX: scale, y: scale)) }
    img = img.transformed(by: CGAffineTransform(translationX: -img.extent.minX, y: -img.extent.minY))
    let out = URL(fileURLWithPath: a["out"] as? String ?? "")
    let ctx = CIContext(options: [.cacheIntermediates: false])
    try ctx.writeJPEGRepresentation(of: img, to: out, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.9])
    return ["out": out.path, "width": Int(img.extent.width), "height": Int(img.extent.height)]
  }

  // MARK: Calls

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    let a = call.arguments as? [String: Any] ?? [:]
    if call.method == "pickFolder" { pickFolder(result); return }
    if call.method == "scanDocument" { scanDocument(a, result); return }
    #if os(iOS)
    if call.method == "share" { share(a, result); return }
    #endif
    if call.method == "takeInbox" {
      collectSharedFiles()
      lock.lock()
      let out: [String: Any] = ["files": pending, "view": pendingView && pending.count == 1]
      pending.removeAll(); pendingView = true
      lock.unlock()
      result(out); return
    }
    queue.async {
      let reply: Any?
      do {
        switch call.method {
        case "detectPage": reply = try self.detectPage(a)
        case "warpPage": reply = try self.warpPage(a)
        case "listFolder": reply = try self.listFolder(a)
        case "openLinked": reply = try self.openLinked(a)
        case "unlinkFolder": self.unlinkFolder(a); reply = nil
        case "info": reply = try self.info(a)
        case "merge": reply = try self.merge(a)
        case "organize": reply = try self.organize(a)
        case "split": reply = try self.split(a)
        case "unlock": reply = try self.unlock(a)
        case "protect": reply = try self.protect(a)
        case "compress": reply = try self.compress(a)
        case "text": reply = try self.text(a)
        case "toImages": reply = try self.toImages(a)
        case "stamp": reply = try self.stamp(a)
        case "richToPdf": reply = try self.richToPdf(a)
        case "imageInfo": reply = try self.imageInfo(a)
        case "image": reply = try self.image(a)
        case "ocr": reply = try self.ocr(a)
        case "crop": reply = try self.crop(a)
        case "ocrPdf": reply = try self.ocrPdf(a)
        case "formFields": reply = try self.formFields(a)
        case "fillForm": reply = try self.fillForm(a)
        case "flatten": reply = try self.flatten(a)
        case "redact": reply = try self.redact(a)
        case "extractImages": reply = try self.extractImages(a)
        case "repair": reply = try self.repair(a)
        case "metadata": reply = try self.metadata(a)
        case "setMetadata": reply = try self.setMetadata(a)
        case "encodeRgba": reply = try self.encodeRgba(a)
        case "imageMeta": reply = try self.imageMeta(a)
        case "removeBackground": reply = try self.removeBackground(a)
        case "barcodes": reply = try self.barcodes(a)
        default: DispatchQueue.main.async { result(FlutterMethodNotImplemented) }; return
        }
        DispatchQueue.main.async { result(reply) }
      } catch let e as JobError {
        DispatchQueue.main.async { result(FlutterError(code: e.code, message: e.message, details: nil)) }
      } catch {
        DispatchQueue.main.async { result(FlutterError(code: "failed", message: error.localizedDescription, details: nil)) }
      }
    }
  }

  struct JobError: Error { let code: String; let message: String }

  #if os(iOS)
  static let device = "iPhone", system = "iOS"
  #else
  static let device = "Mac", system = "macOS"
  #endif

  private func open(_ path: String, _ password: String?) throws -> PDFDocument {
    guard let doc = PDFDocument(url: URL(fileURLWithPath: path)) else {
      throw JobError(code: "unreadable", message: "This file isn't a PDF OffDoc can read.")
    }
    if doc.isLocked {
      guard let pw = password, !pw.isEmpty else { throw JobError(code: "password", message: "This PDF needs its password.") }
      if !doc.unlock(withPassword: pw) { throw JobError(code: "wrongPassword", message: "That password didn't open the PDF.") }
    }
    return doc
  }

  private func write(_ doc: PDFDocument, _ out: String, _ options: [PDFDocumentWriteOption: Any]? = nil) throws -> String {
    let url = URL(fileURLWithPath: out)
    try? FileManager.default.removeItem(at: url)
    let ok = options == nil ? doc.write(to: url) : doc.write(to: url, withOptions: options)
    if !ok { throw JobError(code: "writeFailed", message: "Couldn't save the new PDF.") }
    return out
  }

  /// A fresh document holding copies of the given pages: drops encryption and old structure.
  private func copyPages(_ doc: PDFDocument, _ indexes: [Int], rotations: [Int]? = nil) -> PDFDocument {
    let out = PDFDocument()
    for (n, i) in indexes.enumerated() where i >= 0 && i < doc.pageCount {
      guard let page = doc.page(at: i)?.copy() as? PDFPage else { continue }
      if let r = rotations?[n] { page.rotation = ((page.rotation + r) % 360 + 360) % 360 }
      out.insert(page, at: out.pageCount)
    }
    return out
  }

  private func info(_ a: [String: Any]) throws -> [String: Any] {
    guard let doc = PDFDocument(url: URL(fileURLWithPath: a["path"] as! String)) else {
      throw JobError(code: "unreadable", message: "This file isn't a PDF OffDoc can read.")
    }
    var locked = doc.isLocked
    if locked, let pw = a["password"] as? String, !pw.isEmpty { locked = !doc.unlock(withPassword: pw) }
    return ["pages": doc.pageCount, "encrypted": doc.isEncrypted, "locked": locked]
  }

  private func merge(_ a: [String: Any]) throws -> String {
    let paths = a["paths"] as! [String]
    let passwords = a["passwords"] as? [String: String] ?? [:]
    let out = PDFDocument()
    for p in paths {
      let doc = try open(p, passwords[p])
      for i in 0..<doc.pageCount { if let page = doc.page(at: i)?.copy() as? PDFPage { out.insert(page, at: out.pageCount) } }
    }
    return try write(out, a["out"] as! String)
  }

  /// Keep, reorder, rotate and drop pages: [{"i": index, "r": degrees}]
  private func organize(_ a: [String: Any]) throws -> String {
    let doc = try open(a["path"] as! String, a["password"] as? String)
    let pages = a["pages"] as! [[String: Any]]
    let out = copyPages(doc, pages.map { $0["i"] as! Int }, rotations: pages.map { ($0["r"] as? Int) ?? 0 })
    if out.pageCount == 0 { throw JobError(code: "empty", message: "Keep at least one page.") }
    return try write(out, a["out"] as! String)
  }

  /// ranges: [[first, last]] zero-based, inclusive. One file per range.
  private func split(_ a: [String: Any]) throws -> [String] {
    let doc = try open(a["path"] as! String, a["password"] as? String)
    let ranges = a["ranges"] as! [[Int]]
    let dir = a["outDir"] as! String, base = a["base"] as! String
    var outs: [String] = []
    for (n, r) in ranges.enumerated() {
      let lo = max(0, r[0]), hi = min(doc.pageCount - 1, r[1])
      if lo > hi { continue }
      let part = copyPages(doc, Array(lo...hi))
      let name = ranges.count == 1 ? "\(base).pdf" : "\(base) part \(n + 1).pdf"
      outs.append(try write(part, (dir as NSString).appendingPathComponent(name)))
    }
    return outs
  }

  private func unlock(_ a: [String: Any]) throws -> String {
    let doc = try open(a["path"] as! String, a["password"] as? String)
    return try write(copyPages(doc, Array(0..<doc.pageCount)), a["out"] as! String)
  }

  private func protect(_ a: [String: Any]) throws -> String {
    let doc = try open(a["path"] as! String, a["current"] as? String)
    let pw = a["password"] as! String
    let fresh = copyPages(doc, Array(0..<doc.pageCount))
    return try write(fresh, a["out"] as! String, [.userPasswordOption: pw, .ownerPasswordOption: pw])
  }

  /// light / medium keep text selectable; strong turns each page into a picture.
  private func compress(_ a: [String: Any]) throws -> [String: Any] {
    let path = a["path"] as! String, out = a["out"] as! String
    let level = a["level"] as? String ?? "medium"
    let doc = try open(path, a["password"] as? String)
    if level == "strong" {
      let dpi = (a["dpi"] as? Double) ?? 110, quality = (a["quality"] as? Double) ?? 0.5
      try rasterize(doc, out: out, dpi: dpi, quality: quality)
    } else {
      var opts: [PDFDocumentWriteOption: Any] = [.saveImagesAsJPEGOption: true]
      if level == "medium" { opts[.optimizeImagesForScreenOption] = true }
      _ = try write(doc, out, opts)
    }
    let before = (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? Int) ?? 0
    let after = (try? FileManager.default.attributesOfItem(atPath: out)[.size] as? Int) ?? 0
    return ["out": out, "before": before, "after": after]
  }

  private func pageSize(_ page: PDFPage) -> CGSize {
    let b = page.bounds(for: .cropBox)
    return page.rotation % 180 == 0 ? b.size : CGSize(width: b.height, height: b.width)
  }

  /// Draws a page upright into a UIKit (top-left origin) context of the page's size.
  private func drawPage(_ page: PDFPage, in ctx: CGContext, size: CGSize) {
    ctx.saveGState()
    ctx.translateBy(x: 0, y: size.height)
    ctx.scaleBy(x: 1, y: -1)
    ctx.concatenate(page.transform(for: .cropBox))
    page.draw(with: .cropBox, to: ctx)
    ctx.restoreGState()
  }

  private func renderImage(_ page: PDFPage, scale: CGFloat) -> UIImage {
    let size = pageSize(page)
    let fmt = UIGraphicsImageRendererFormat()
    fmt.scale = scale; fmt.opaque = true
    return UIGraphicsImageRenderer(size: size, format: fmt).image { r in
      UIColor.white.setFill(); r.fill(CGRect(origin: .zero, size: size))
      drawPage(page, in: r.cgContext, size: size)
    }
  }

  private func rasterize(_ doc: PDFDocument, out: String, dpi: Double, quality: Double) throws {
    let url = URL(fileURLWithPath: out)
    try? FileManager.default.removeItem(at: url)
    let first = doc.page(at: 0).map(pageSize) ?? CGSize(width: 612, height: 792)
    let renderer = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: first))
    try renderer.writePDF(to: url) { ctx in
      for i in 0..<doc.pageCount {
        guard let page = doc.page(at: i) else { continue }
        autoreleasepool {
          let size = pageSize(page)
          let img = renderImage(page, scale: CGFloat(dpi / 72.0))
          guard let jpg = img.jpegData(compressionQuality: quality), let small = UIImage(data: jpg) else { return }
          ctx.beginPage(withBounds: CGRect(origin: .zero, size: size), pageInfo: [:])
          small.draw(in: CGRect(origin: .zero, size: size))
        }
      }
    }
  }

  private func text(_ a: [String: Any]) throws -> String {
    let doc = try open(a["path"] as! String, a["password"] as? String)
    var parts: [String] = []
    for i in 0..<doc.pageCount { parts.append(doc.page(at: i)?.string ?? "") }
    return parts.joined(separator: "\n\n\u{000C}")
  }

  /// Each page to a JPG or PNG file.
  private func toImages(_ a: [String: Any]) throws -> [String] {
    let doc = try open(a["path"] as! String, a["password"] as? String)
    let dir = a["outDir"] as! String, base = a["base"] as! String
    let dpi = (a["dpi"] as? Double) ?? 150, png = (a["format"] as? String) == "png"
    let quality = (a["quality"] as? Double) ?? 0.85
    let only = a["pages"] as? [Int]
    var outs: [String] = []
    for i in (only ?? Array(0..<doc.pageCount)) {
      guard let page = doc.page(at: i) else { continue }
      try autoreleasepool {
        let img = renderImage(page, scale: CGFloat(dpi / 72.0))
        let name = "\(base) page \(i + 1).\(png ? "png" : "jpg")"
        let path = (dir as NSString).appendingPathComponent(name)
        guard let data = png ? img.pngData() : img.jpegData(compressionQuality: quality) else {
          throw JobError(code: "writeFailed", message: "Couldn't make the image.")
        }
        try data.write(to: URL(fileURLWithPath: path))
        outs.append(path)
      }
    }
    return outs
  }

  /// Watermark text, page numbers and signature images over pages, keeping the pages vector.
  /// overlay: kind text|image|pageNumber, pages ([Int] or nil = all), x, y, w (fractions of the page
  /// from the top left), text, imagePath, size (points), color (ARGB), opacity, angle (degrees).
  private func stamp(_ a: [String: Any]) throws -> String {
    let doc = try open(a["path"] as! String, a["password"] as? String)
    let overlays = a["overlays"] as! [[String: Any]]
    let out = a["out"] as! String
    let url = URL(fileURLWithPath: out)
    try? FileManager.default.removeItem(at: url)
    let first = doc.page(at: 0).map(pageSize) ?? CGSize(width: 612, height: 792)
    let images: [String: UIImage] = overlays.reduce(into: [:]) { m, o in
      if let p = o["imagePath"] as? String, m[p] == nil { m[p] = UIImage(contentsOfFile: p) }
    }
    try UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: first)).writePDF(to: url) { ctx in
      for i in 0..<doc.pageCount {
        guard let page = doc.page(at: i) else { continue }
        let size = pageSize(page)
        ctx.beginPage(withBounds: CGRect(origin: .zero, size: size), pageInfo: [:])
        drawPage(page, in: ctx.cgContext, size: size)
        for o in overlays {
          if let pages = o["pages"] as? [Int], !pages.contains(i) { continue }
          drawOverlay(o, page: i, total: doc.pageCount, size: size, ctx: ctx.cgContext, images: images)
        }
      }
    }
    return out
  }

  private func drawOverlay(_ o: [String: Any], page: Int, total: Int, size: CGSize, ctx: CGContext, images: [String: UIImage]) {
    let kind = o["kind"] as? String ?? "text"
    let x = CGFloat(o["x"] as? Double ?? 0.5) * size.width
    let y = CGFloat(o["y"] as? Double ?? 0.5) * size.height
    let w = CGFloat(o["w"] as? Double ?? 0.3) * size.width
    let opacity = CGFloat(o["opacity"] as? Double ?? 1)
    let angle = CGFloat(o["angle"] as? Double ?? 0) * .pi / 180
    ctx.saveGState()
    ctx.setAlpha(opacity)
    ctx.translateBy(x: x, y: y)
    ctx.rotate(by: angle)
    if kind == "rect" {
      let h = CGFloat(o["h"] as? Double ?? 0.03) * size.height
      let argb = (o["color"] as? Int) ?? 0xFFFFEB3B
      ctx.setFillColor(red: CGFloat((argb >> 16) & 0xFF) / 255, green: CGFloat((argb >> 8) & 0xFF) / 255, blue: CGFloat(argb & 0xFF) / 255, alpha: 1)
      ctx.fill(CGRect(x: -w / 2, y: -h / 2, width: w, height: h))
    } else if kind == "image", let p = o["imagePath"] as? String, let img = images[p] {
      let given = o["h"] as? Double ?? 0
      let h = given > 0 ? CGFloat(given) * size.height : w * img.size.height / max(img.size.width, 1)
      img.draw(in: CGRect(x: -w / 2, y: -h / 2, width: w, height: h))
    } else {
      var text = o["text"] as? String ?? ""
      if kind == "pageNumber" {
        text = text.isEmpty ? "\(page + 1)" : text.replacingOccurrences(of: "{n}", with: "\(page + 1)").replacingOccurrences(of: "{total}", with: "\(total)")
      }
      let argb = (o["color"] as? Int) ?? 0xFF000000
      let color = UIColor(red: CGFloat((argb >> 16) & 0xFF) / 255, green: CGFloat((argb >> 8) & 0xFF) / 255,
                          blue: CGFloat(argb & 0xFF) / 255, alpha: 1)
      let bold = (o["bold"] as? Bool) ?? (kind == "text")
      let font = UIFont.systemFont(ofSize: CGFloat(o["size"] as? Double ?? 12), weight: bold ? .bold : .regular)
      let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
      let s = (text as NSString).size(withAttributes: attrs)
      (text as NSString).draw(at: CGPoint(x: -s.width / 2, y: -s.height / 2), withAttributes: attrs)
    }
    ctx.restoreGState()
  }
}

// MARK: Rich text to PDF (Word documents, notes, text files)

extension OffDocNative {
  /// blocks: [{type: p|img|pagebreak|rule, heading 0-3, align, bullet, indent, runs: [{t, b, i, u, s, c}], path, w}]
  /// Text is laid out by TextKit, so every script the phone knows (Hindi, Tamil, …) is shaped correctly.
  func richToPdf(_ a: [String: Any]) throws -> String {
    let blocks = a["blocks"] as? [[String: Any]] ?? []
    let out = a["out"] as! String
    let pageSize = CGSize(width: 595.2, height: 841.8)
    let margin: CGFloat = 54
    let content = CGRect(x: margin, y: margin, width: pageSize.width - 2 * margin, height: pageSize.height - 2 * margin)

    var sections: [NSMutableAttributedString] = [NSMutableAttributedString()]
    for b in blocks {
      let type = b["type"] as? String ?? "p"
      if type == "pagebreak" { sections.append(NSMutableAttributedString()); continue }
      let cur = sections[sections.count - 1]
      if type == "img", let p = b["path"] as? String, let img = UIImage(contentsOfFile: p) {
        let att = NSTextAttachment()
        #if os(iOS)
        att.image = img
        #else
        att.image = img.nsImage
        #endif
        var w = min(content.width, CGFloat(b["w"] as? Double ?? Double(img.size.width)))
        var h = w * img.size.height / max(img.size.width, 1)
        if h > content.height * 0.95 { h = content.height * 0.95; w = h * img.size.width / max(img.size.height, 1) }
        att.bounds = CGRect(x: 0, y: 0, width: w, height: h)
        let s = NSMutableAttributedString(attachment: att)
        let ps = NSMutableParagraphStyle(); ps.alignment = .center; ps.paragraphSpacing = 8
        s.addAttribute(.paragraphStyle, value: ps, range: NSRange(location: 0, length: s.length))
        s.append(NSAttributedString(string: "\n"))
        cur.append(s); continue
      }
      if type == "rule" {
        let ps = NSMutableParagraphStyle(); ps.alignment = .center
        cur.append(NSAttributedString(string: String(repeating: "─", count: 30) + "\n",
          attributes: [.foregroundColor: UIColor.lightGray, .font: UIFont.systemFont(ofSize: 9), .paragraphStyle: ps]))
        continue
      }
      let heading = b["heading"] as? Int ?? 0
      let base: CGFloat = [11, 20, 16, 13.5][min(max(heading, 0), 3)]
      let ps = NSMutableParagraphStyle()
      switch b["align"] as? String {
      case "center": ps.alignment = .center
      case "right": ps.alignment = .right
      case "justify": ps.alignment = .justified
      default: ps.alignment = .natural
      }
      ps.paragraphSpacing = heading > 0 ? 8 : 6
      ps.paragraphSpacingBefore = heading > 0 ? 10 : 0
      ps.lineHeightMultiple = 1.15
      let indent = CGFloat(b["indent"] as? Int ?? 0) * 18
      let bullet = b["bullet"] as? String
      ps.firstLineHeadIndent = indent
      ps.headIndent = indent + (bullet != nil ? 16 : 0)
      let para = NSMutableAttributedString()
      if let bullet { para.append(NSAttributedString(string: bullet + "\t", attributes: [.font: UIFont.systemFont(ofSize: base)])) }
      if bullet != nil { ps.tabStops = [NSTextTab(textAlignment: .left, location: indent + 16)]; ps.defaultTabInterval = 16 }
      for r in b["runs"] as? [[String: Any]] ?? [] {
        let size = CGFloat(r["s"] as? Double ?? Double(base))
        let bold = (r["b"] as? Bool) == true || heading > 0, italic = (r["i"] as? Bool) == true
        var font = UIFont.systemFont(ofSize: size)
        #if os(iOS)
        var traits: UIFontDescriptor.SymbolicTraits = []
        if bold { traits.insert(.traitBold) }
        if italic { traits.insert(.traitItalic) }
        if let d = font.fontDescriptor.withSymbolicTraits(traits) { font = UIFont(descriptor: d, size: size) }
        #else
        var traits: NSFontDescriptor.SymbolicTraits = []
        if bold { traits.insert(.bold) }
        if italic { traits.insert(.italic) }
        if let f = NSFont(descriptor: font.fontDescriptor.withSymbolicTraits(traits), size: size) { font = f }
        #endif
        var attrs: [NSAttributedString.Key: Any] = [.font: font]
        if let c = r["c"] as? Int {
          attrs[.foregroundColor] = UIColor(red: CGFloat((c >> 16) & 0xFF) / 255, green: CGFloat((c >> 8) & 0xFF) / 255, blue: CGFloat(c & 0xFF) / 255, alpha: 1)
        } else { attrs[.foregroundColor] = UIColor.black }
        if (r["u"] as? Bool) == true { attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        if (r["x"] as? Bool) == true { attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        para.append(NSAttributedString(string: r["t"] as? String ?? "", attributes: attrs))
      }
      para.append(NSAttributedString(string: "\n", attributes: [.font: UIFont.systemFont(ofSize: base)]))
      para.addAttribute(.paragraphStyle, value: ps, range: NSRange(location: 0, length: para.length))
      cur.append(para)
    }

    let url = URL(fileURLWithPath: out)
    try? FileManager.default.removeItem(at: url)
    let renderer = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: pageSize))
    try renderer.writePDF(to: url) { ctx in
      for section in sections {
        let storage = NSTextStorage(attributedString: section.length == 0 ? NSAttributedString(string: " ") : section)
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        var guardCount = 0
        while true {
          let container = NSTextContainer(size: content.size)
          container.lineFragmentPadding = 0
          layout.addTextContainer(container)
          let range = layout.glyphRange(for: container)
          ctx.beginPage()
          layout.drawBackground(forGlyphRange: range, at: content.origin)
          layout.drawGlyphs(forGlyphRange: range, at: content.origin)
          guardCount += 1
          if NSMaxRange(range) >= layout.numberOfGlyphs || range.length == 0 || guardCount > 5000 { break }
        }
      }
    }
    return out
  }
}

// MARK: Images (ImageIO: downsamples while decoding, applies orientation, drops metadata)


extension OffDocNative {
  func imageInfo(_ a: [String: Any]) throws -> [String: Any] {
    let path = a["path"] as! String
    guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
          let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else {
      throw JobError(code: "unreadable", message: "This image can't be opened.")
    }
    var w = props[kCGImagePropertyPixelWidth] as? Int ?? 0
    var h = props[kCGImagePropertyPixelHeight] as? Int ?? 0
    let orient = props[kCGImagePropertyOrientation] as? Int ?? 1
    if orient >= 5 { swap(&w, &h) }
    let gps = props[kCGImagePropertyGPSDictionary] != nil
    let bytes = (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? Int) ?? 0
    return ["width": w, "height": h, "bytes": bytes, "hasLocation": gps]
  }

  /// format jpg|png|heic, quality 0-1, maxSide (pixels, optional), keepMetadata.
  func image(_ a: [String: Any]) throws -> [String: Any] {
    let path = a["path"] as! String, out = a["out"] as! String
    let format = a["format"] as? String ?? "jpg"
    let quality = a["quality"] as? Double ?? 0.85
    let keep = a["keepMetadata"] as? Bool ?? false
    guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else {
      throw JobError(code: "unreadable", message: "This image can't be opened.")
    }
    let props = (CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]) ?? [:]
    let w = props[kCGImagePropertyPixelWidth] as? Int ?? 0, h = props[kCGImagePropertyPixelHeight] as? Int ?? 0
    var side = max(w, h)
    if let m = a["maxSide"] as? Int, m > 0 { side = min(side, m) }
    let opts: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: max(side, 1),
      kCGImageSourceShouldCacheImmediately: true,
    ]
    guard var cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else {
      throw JobError(code: "unreadable", message: "This image can't be opened.")
    }
    if let r = a["rotate"] as? Int, r % 360 != 0, let turned = rotate(cg, degrees: r) { cg = turned }
    if let ew = a["width"] as? Int, let eh = a["height"] as? Int, ew > 0, eh > 0, let filled = aspectFill(cg, ew, eh) { cg = filled }
    let type: UTType = format == "png" ? .png : (format == "heic" ? .heic : .jpeg)
    if format != "png", cg.alphaInfo != .none, cg.alphaInfo != .noneSkipLast, cg.alphaInfo != .noneSkipFirst {
      cg = flatten(cg) ?? cg // JPEG/HEIC have no transparency: put it on white
    }
    let url = URL(fileURLWithPath: out)
    try? FileManager.default.removeItem(at: url)
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else {
      throw JobError(code: "unsupported", message: "This \(Self.device) can't save \(format.uppercased()) images.")
    }
    var meta: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: quality]
    if let dpi = a["dpi"] as? Int, dpi > 0 {
      meta[kCGImagePropertyDPIWidth] = dpi; meta[kCGImagePropertyDPIHeight] = dpi
      meta[kCGImagePropertyJFIFDictionary] = [kCGImagePropertyJFIFXDensity: dpi, kCGImagePropertyJFIFYDensity: dpi, kCGImagePropertyJFIFDensityUnit: 1]
    }
    if keep {
      for (k, v) in props where k != kCGImagePropertyOrientation && k != kCGImagePropertyPixelWidth && k != kCGImagePropertyPixelHeight {
        meta[k] = v
      }
      meta[kCGImagePropertyOrientation] = 1
    }
    CGImageDestinationAddImage(dest, cg, meta as CFDictionary)
    if !CGImageDestinationFinalize(dest) { throw JobError(code: "writeFailed", message: "Couldn't save the image.") }
    let bytes = (try? FileManager.default.attributesOfItem(atPath: out)[.size] as? Int) ?? 0
    return ["out": out, "width": cg.width, "height": cg.height, "bytes": bytes]
  }

  /// Scales to cover exactly w x h and trims the overflow evenly (centre crop).
  private func aspectFill(_ cg: CGImage, _ w: Int, _ h: Int) -> CGImage? {
    guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    ctx.interpolationQuality = .high
    let s = max(CGFloat(w) / CGFloat(cg.width), CGFloat(h) / CGFloat(cg.height))
    let dw = CGFloat(cg.width) * s, dh = CGFloat(cg.height) * s
    ctx.draw(cg, in: CGRect(x: (CGFloat(w) - dw) / 2, y: (CGFloat(h) - dh) / 2, width: dw, height: dh))
    return ctx.makeImage()
  }

  private func flatten(_ cg: CGImage) -> CGImage? {
    guard let ctx = CGContext(data: nil, width: cg.width, height: cg.height, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
    ctx.setFillColor(UIColor.white.cgColor)
    ctx.fill(CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
    ctx.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
    return ctx.makeImage()
  }

  private func rotate(_ cg: CGImage, degrees: Int) -> CGImage? {
    let d = ((degrees % 360) + 360) % 360
    let swapSides = d == 90 || d == 270
    let w = swapSides ? cg.height : cg.width, h = swapSides ? cg.width : cg.height
    guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    ctx.translateBy(x: CGFloat(w) / 2, y: CGFloat(h) / 2)
    ctx.rotate(by: -CGFloat(d) * .pi / 180)
    ctx.draw(cg, in: CGRect(x: -CGFloat(cg.width) / 2, y: -CGFloat(cg.height) / 2, width: CGFloat(cg.width), height: CGFloat(cg.height)))
    return ctx.makeImage()
  }
}

// MARK: Text recognition (Apple Vision, on device)

extension OffDocNative {
  func ocr(_ a: [String: Any]) throws -> String {
    let paths = a["paths"] as? [String] ?? []
    let script = a["script"] as? String ?? "latin"
    var pages: [String] = []
    for path in paths {
      guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
            let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [
              kCGImageSourceCreateThumbnailFromImageAlways: true,
              kCGImageSourceCreateThumbnailWithTransform: true,
              kCGImageSourceThumbnailMaxPixelSize: 4000,
            ] as CFDictionary) else { continue }
      let req = VNRecognizeTextRequest()
      req.recognitionLevel = .accurate
      req.usesLanguageCorrection = true
      let supported = (try? req.supportedRecognitionLanguages()) ?? []
      if script == "devanagari" {
        guard let hi = supported.first(where: { $0.hasPrefix("hi") }) else {
          throw JobError(code: "unsupported", message: "This \(Self.device) can't read Hindi text yet. Update \(Self.system), or use English.")
        }
        req.recognitionLanguages = [hi, "en-US"]
      } else {
        req.automaticallyDetectsLanguage = true
      }
      try VNImageRequestHandler(cgImage: cg, options: [:]).perform([req])
      let lines = (req.results ?? []).compactMap { $0.topCandidates(1).first?.string }
      pages.append(lines.joined(separator: "\n"))
    }
    return pages.joined(separator: "\n\n")
  }
}

// MARK: More PDF tools: crop, searchable OCR, forms, flatten, redact, images, repair, metadata

extension OffDocNative {
  /// Visual margins (fractions of the upright page) to margins on the page's own, unrotated box.
  private func unrotated(_ m: [String: Double], rotation: Int) -> (l: Double, t: Double, r: Double, b: Double) {
    let l = m["l"] ?? 0, t = m["t"] ?? 0, r = m["r"] ?? 0, b = m["b"] ?? 0
    switch ((rotation % 360) + 360) % 360 {
    case 90: return (t, r, b, l)
    case 180: return (r, b, l, t)
    case 270: return (b, l, t, r)
    default: return (l, t, r, b)
    }
  }

  func crop(_ a: [String: Any]) throws -> String {
    let doc = try open(a["path"] as! String, a["password"] as? String)
    let m = a["margins"] as? [String: Double] ?? [:]
    let only = a["pages"] as? [Int]
    let out = copyPages(doc, Array(0..<doc.pageCount))
    for i in 0..<out.pageCount {
      if let only, !only.contains(i) { continue }
      guard let page = out.page(at: i) else { continue }
      let box = page.bounds(for: .cropBox)
      let (l, t, r, b) = unrotated(m, rotation: page.rotation)
      let rect = CGRect(x: box.minX + box.width * l, y: box.minY + box.height * b,
                        width: box.width * max(0.05, 1 - l - r), height: box.height * max(0.05, 1 - t - b))
      page.setBounds(rect, for: .cropBox)
      page.setBounds(rect, for: .mediaBox)
    }
    return try write(out, a["out"] as! String)
  }

  /// Makes scanned pages searchable: reads each page with Vision and lays invisible text exactly over it.
  func ocrPdf(_ a: [String: Any]) throws -> [String: Any] {
    let doc = try open(a["path"] as! String, a["password"] as? String)
    let script = a["script"] as? String ?? "latin"
    let force = a["force"] as? Bool ?? false
    let out = a["out"] as! String
    let url = URL(fileURLWithPath: out)
    try? FileManager.default.removeItem(at: url)
    var read = 0
    let first = doc.page(at: 0).map(pageSize) ?? CGSize(width: 612, height: 792)
    var failure: Error?
    try UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: first)).writePDF(to: url) { ctx in
      for i in 0..<doc.pageCount {
        guard let page = doc.page(at: i) else { continue }
        let size = pageSize(page)
        ctx.beginPage(withBounds: CGRect(origin: .zero, size: size), pageInfo: [:])
        drawPage(page, in: ctx.cgContext, size: size)
        let existing = (page.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !force && existing.count > 20 { continue }
        autoreleasepool {
          let img = renderImage(page, scale: 200.0 / 72.0)
          guard let cg = img.cgImage else { return }
          let req = VNRecognizeTextRequest()
          req.recognitionLevel = .accurate
          req.usesLanguageCorrection = true
          if script == "devanagari", let hi = ((try? req.supportedRecognitionLanguages()) ?? []).first(where: { $0.hasPrefix("hi") }) {
            req.recognitionLanguages = [hi, "en-US"]
          } else {
            req.automaticallyDetectsLanguage = true
          }
          do { try VNImageRequestHandler(cgImage: cg, options: [:]).perform([req]) } catch { failure = error; return }
          let c = ctx.cgContext
          for obs in req.results ?? [] {
            guard let cand = obs.topCandidates(1).first else { continue }
            let bb = obs.boundingBox // normalized, origin bottom-left
            let rect = CGRect(x: bb.minX * size.width, y: (1 - bb.maxY) * size.height, width: bb.width * size.width, height: bb.height * size.height)
            let fontSize = max(4, rect.height * 0.85)
            let font = CTFontCreateWithName("Helvetica" as CFString, fontSize, nil)
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: cand.string, attributes: [.font: font]))
            let width = CTLineGetTypographicBounds(line, nil, nil, nil)
            guard width > 0 else { continue }
            c.saveGState()
            c.setTextDrawingMode(.invisible)
            c.translateBy(x: rect.minX, y: rect.maxY - rect.height * 0.2)
            c.scaleBy(x: rect.width / CGFloat(width), y: -1)
            c.textPosition = .zero
            CTLineDraw(line, c)
            c.restoreGState()
          }
          read += 1
        }
      }
    }
    if let failure { throw failure }
    return ["out": out, "pagesRead": read]
  }

  private func widgets(_ doc: PDFDocument) -> [(Int, Int, PDFAnnotation)] {
    var out: [(Int, Int, PDFAnnotation)] = []
    for p in 0..<doc.pageCount {
      guard let page = doc.page(at: p) else { continue }
      for (i, ann) in page.annotations.enumerated() where ann.type == "Widget" {
        out.append((p, i, ann))
      }
    }
    return out
  }

  func formFields(_ a: [String: Any]) throws -> [[String: Any]] {
    let doc = try open(a["path"] as! String, a["password"] as? String)
    return widgets(doc).compactMap { (p, i, ann) -> [String: Any]? in
      let type: String
      switch ann.widgetFieldType {
      case .text: type = "text"
      case .button: type = ann.widgetControlType == .checkBoxControl ? "check" : (ann.widgetControlType == .radioButtonControl ? "radio" : "")
      case .choice: type = "choice"
      default: type = ""
      }
      if type.isEmpty { return nil }
      var m: [String: Any] = ["id": "\(p):\(i)", "page": p, "type": type,
                              "name": ann.fieldName ?? "Field", "value": ann.widgetStringValue ?? ""]
      if type == "check" || type == "radio" {
        m["value"] = ann.buttonWidgetState == .onState ? "true" : "false"
        m["option"] = ann.buttonWidgetStateString
      }
      if type == "choice" { m["options"] = ann.choices ?? [] }
      return m
    }
  }

  func fillForm(_ a: [String: Any]) throws -> String {
    let doc = try open(a["path"] as! String, a["password"] as? String)
    let values = a["values"] as? [String: String] ?? [:]
    for (p, i, ann) in widgets(doc) {
      guard let v = values["\(p):\(i)"] else { continue }
      if ann.widgetFieldType == .button {
        ann.buttonWidgetState = v == "true" ? .onState : .offState
      } else {
        ann.widgetStringValue = v
      }
    }
    let flatten = a["flatten"] as? Bool ?? false
    return try write(doc, a["out"] as! String, flatten ? [.burnInAnnotationsOption: true] : nil)
  }

  func flatten(_ a: [String: Any]) throws -> String {
    let doc = try open(a["path"] as! String, a["password"] as? String)
    return try write(doc, a["out"] as! String, [.burnInAnnotationsOption: true])
  }

  /// Black boxes that really remove what's under them: pages with redactions become pictures.
  /// boxes: [{page, x, y, w, h}] (fractions of the upright page, from the top left); terms: words to find.
  func redact(_ a: [String: Any]) throws -> [String: Any] {
    let doc = try open(a["path"] as! String, a["password"] as? String)
    var boxes: [Int: [CGRect]] = [:]
    for b in a["boxes"] as? [[String: Any]] ?? [] {
      let p = b["page"] as? Int ?? 0
      boxes[p, default: []].append(CGRect(x: b["x"] as? Double ?? 0, y: b["y"] as? Double ?? 0, width: b["w"] as? Double ?? 0, height: b["h"] as? Double ?? 0))
    }
    var found = 0
    for term in a["terms"] as? [String] ?? [] where !term.trimmingCharacters(in: .whitespaces).isEmpty {
      for sel in doc.findString(term, withOptions: [.caseInsensitive]) {
        for page in sel.pages {
          let idx = doc.index(for: page)
          let r = sel.bounds(for: page)
          let size = pageSize(page)
          // Page space (bottom-left, unrotated) to upright top-left fractions.
          let t = page.transform(for: .cropBox)
          let v = r.applying(t)
          let frac = CGRect(x: v.minX / size.width, y: 1 - v.maxY / size.height, width: v.width / size.width, height: v.height / size.height)
          boxes[idx, default: []].append(frac.insetBy(dx: -0.002, dy: -0.002))
          found += 1
        }
      }
    }
    if boxes.isEmpty { throw JobError(code: "nothing", message: "Nothing to black out: the words weren't found and no boxes were drawn.") }
    let out = a["out"] as! String
    let url = URL(fileURLWithPath: out)
    try? FileManager.default.removeItem(at: url)
    let first = doc.page(at: 0).map(pageSize) ?? CGSize(width: 612, height: 792)
    try UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: first)).writePDF(to: url) { ctx in
      for i in 0..<doc.pageCount {
        guard let page = doc.page(at: i) else { continue }
        let size = pageSize(page)
        ctx.beginPage(withBounds: CGRect(origin: .zero, size: size), pageInfo: [:])
        guard let rects = boxes[i] else { drawPage(page, in: ctx.cgContext, size: size); continue }
        autoreleasepool {
          let img = renderImage(page, scale: 200.0 / 72.0)
          let flat = UIGraphicsImageRenderer(size: img.size, format: { let f = UIGraphicsImageRendererFormat(); f.scale = img.scale; f.opaque = true; return f }()).image { r in
            img.draw(at: .zero)
            UIColor.black.setFill()
            for f in rects { r.fill(CGRect(x: f.minX * size.width, y: f.minY * size.height, width: f.width * size.width, height: f.height * size.height)) }
          }
          if let jpg = flat.jpegData(compressionQuality: 0.85), let small = UIImage(data: jpg) {
            small.draw(in: CGRect(origin: .zero, size: size))
          }
        }
      }
    }
    return ["out": out, "found": found, "pages": boxes.count]
  }

  func extractImages(_ a: [String: Any]) throws -> [String] {
    let path = a["path"] as! String
    guard let cg = CGPDFDocument(URL(fileURLWithPath: path) as CFURL) else { throw JobError(code: "unreadable", message: "This file isn't a PDF OffDoc can read.") }
    if cg.isEncrypted, !cg.isUnlocked {
      let pw = a["password"] as? String ?? ""
      if !cg.unlockWithPassword(pw) && !cg.unlockWithPassword("") { throw JobError(code: "password", message: "This PDF needs its password.") }
    }
    let dir = a["outDir"] as! String, base = a["base"] as! String
    var outs: [String] = []
    var seen = Set<Int>()
    func visit(_ resources: CGPDFDictionaryRef, page: Int) {
      var xobjects: CGPDFDictionaryRef?
      guard CGPDFDictionaryGetDictionary(resources, "XObject", &xobjects), let xo = xobjects else { return }
      CGPDFDictionaryApplyBlock(xo, { _, object, _ in
        var stream: CGPDFStreamRef?
        guard CGPDFObjectGetValue(object, .stream, &stream), let stream else { return true }
        if !seen.insert(unsafeBitCast(stream, to: Int.self)).inserted { return true }
        guard let dict = CGPDFStreamGetDictionary(stream) else { return true }
        var subtype: UnsafePointer<Int8>?
        CGPDFDictionaryGetName(dict, "Subtype", &subtype)
        let kind = subtype.map { String(cString: $0) } ?? ""
        if kind == "Form" {
          var inner: CGPDFDictionaryRef?
          if CGPDFDictionaryGetDictionary(dict, "Resources", &inner), let inner { visit(inner, page: page) }
          return true
        }
        guard kind == "Image" else { return true }
        var w = 0, h = 0, bpc = 8
        CGPDFDictionaryGetInteger(dict, "Width", &w); CGPDFDictionaryGetInteger(dict, "Height", &h); CGPDFDictionaryGetInteger(dict, "BitsPerComponent", &bpc)
        if w < 32 || h < 32 { return true }
        var fmt = CGPDFDataFormat.raw
        guard let data = CGPDFStreamCopyData(stream, &fmt) as Data? else { return true }
        let n = outs.count + 1
        var file: String?
        if fmt == .jpegEncoded {
          file = (dir as NSString).appendingPathComponent("\(base) image \(n).jpg"); try? data.write(to: URL(fileURLWithPath: file!))
        } else if fmt == .JPEG2000 {
          file = (dir as NSString).appendingPathComponent("\(base) image \(n).jp2"); try? data.write(to: URL(fileURLWithPath: file!))
        } else if bpc == 8 {
          var csName: UnsafePointer<Int8>?
          CGPDFDictionaryGetName(dict, "ColorSpace", &csName)
          let cs = csName.map { String(cString: $0) } ?? "DeviceRGB"
          let comps = cs == "DeviceGray" ? 1 : (cs == "DeviceCMYK" ? 4 : 3)
          guard comps != 4, data.count >= w * h * comps, let provider = CGDataProvider(data: data as CFData),
                let img = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 8 * comps, bytesPerRow: w * comps,
                                  space: comps == 1 ? CGColorSpaceCreateDeviceGray() : CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: provider, decode: nil,
                                  shouldInterpolate: false, intent: .defaultIntent),
                let png = UIImage(cgImage: img).pngData() else { return true }
          file = (dir as NSString).appendingPathComponent("\(base) image \(n).png"); try? png.write(to: URL(fileURLWithPath: file!))
        }
        if let file { outs.append(file) }
        return true
      }, nil)
    }
    for i in 1...max(cg.numberOfPages, 1) {
      guard let page = cg.page(at: i), let pd = page.dictionary else { continue }
      var res: CGPDFDictionaryRef?
      if CGPDFDictionaryGetDictionary(pd, "Resources", &res), let res { visit(res, page: i) }
    }
    return outs
  }

  func repair(_ a: [String: Any]) throws -> String {
    guard let doc = PDFDocument(url: URL(fileURLWithPath: a["path"] as! String)) else {
      throw JobError(code: "unreadable", message: "This PDF is too damaged to open.")
    }
    if doc.isLocked, let pw = a["password"] as? String { _ = doc.unlock(withPassword: pw) }
    if doc.isLocked { throw JobError(code: "password", message: "This PDF needs its password.") }
    return try write(copyPages(doc, Array(0..<doc.pageCount)), a["out"] as! String)
  }

  func metadata(_ a: [String: Any]) throws -> [String: Any] {
    let doc = try open(a["path"] as! String, a["password"] as? String)
    let attrs = doc.documentAttributes ?? [:]
    func s(_ k: PDFDocumentAttribute) -> String {
      if let v = attrs[k] as? String { return v }
      if let v = attrs[k] as? [String] { return v.joined(separator: ", ") }
      if let d = attrs[k] as? Date { return ISO8601DateFormatter().string(from: d) }
      return ""
    }
    return ["title": s(.titleAttribute), "author": s(.authorAttribute), "subject": s(.subjectAttribute),
            "keywords": s(.keywordsAttribute), "creator": s(.creatorAttribute), "producer": s(.producerAttribute),
            "created": s(.creationDateAttribute), "modified": s(.modificationDateAttribute),
            "pages": doc.pageCount, "version": "\(doc.majorVersion).\(doc.minorVersion)", "encrypted": doc.isEncrypted]
  }

  func setMetadata(_ a: [String: Any]) throws -> String {
    let doc = try open(a["path"] as! String, a["password"] as? String)
    let fresh = copyPages(doc, Array(0..<doc.pageCount))
    let v = a["values"] as? [String: String] ?? [:]
    var attrs: [AnyHashable: Any] = [:]
    if let t = v["title"], !t.isEmpty { attrs[PDFDocumentAttribute.titleAttribute] = t }
    if let t = v["author"], !t.isEmpty { attrs[PDFDocumentAttribute.authorAttribute] = t }
    if let t = v["subject"], !t.isEmpty { attrs[PDFDocumentAttribute.subjectAttribute] = t }
    if let t = v["keywords"], !t.isEmpty { attrs[PDFDocumentAttribute.keywordsAttribute] = t.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } }
    attrs[PDFDocumentAttribute.creatorAttribute] = v["creator"] ?? ""
    attrs[PDFDocumentAttribute.producerAttribute] = v["producer"] ?? ""
    fresh.documentAttributes = attrs
    return try write(fresh, a["out"] as! String)
  }

  // MARK: Image helpers

  /// Encodes raw RGBA pixels (written by Flutter to a file) as JPG/PNG/HEIC.
  func encodeRgba(_ a: [String: Any]) throws -> [String: Any] {
    let raw = try Data(contentsOf: URL(fileURLWithPath: a["raw"] as! String))
    let w = a["width"] as! Int, h = a["height"] as! Int
    guard raw.count >= w * h * 4, let provider = CGDataProvider(data: raw as CFData),
          let cg = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                           space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                           provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else {
      throw JobError(code: "failed", message: "Couldn't make the image.")
    }
    return try save(cg, a)
  }

  /// Writes a CGImage with format, quality and DPI from the call's arguments.
  func save(_ image: CGImage, _ a: [String: Any]) throws -> [String: Any] {
    var cg = image
    let out = a["out"] as! String
    let format = a["format"] as? String ?? "jpg"
    let type: UTType = format == "png" ? .png : (format == "heic" ? .heic : .jpeg)
    if format != "png", cg.alphaInfo != .none, cg.alphaInfo != .noneSkipLast, cg.alphaInfo != .noneSkipFirst { cg = flattenAlpha(cg) ?? cg }
    let url = URL(fileURLWithPath: out)
    try? FileManager.default.removeItem(at: url)
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else {
      throw JobError(code: "unsupported", message: "This \(Self.device) can't save \(format.uppercased()) images.")
    }
    var props: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: a["quality"] as? Double ?? 0.9]
    if let dpi = a["dpi"] as? Int, dpi > 0 {
      props[kCGImagePropertyDPIWidth] = dpi; props[kCGImagePropertyDPIHeight] = dpi
      props[kCGImagePropertyJFIFDictionary] = [kCGImagePropertyJFIFXDensity: dpi, kCGImagePropertyJFIFYDensity: dpi, kCGImagePropertyJFIFDensityUnit: 1]
    }
    CGImageDestinationAddImage(dest, cg, props as CFDictionary)
    if !CGImageDestinationFinalize(dest) { throw JobError(code: "writeFailed", message: "Couldn't save the image.") }
    let bytes = ((try? FileManager.default.attributesOfItem(atPath: out)[.size]) as? Int) ?? 0
    return ["out": out, "width": cg.width, "height": cg.height, "bytes": bytes]
  }

  private func flattenAlpha(_ cg: CGImage) -> CGImage? {
    guard let ctx = CGContext(data: nil, width: cg.width, height: cg.height, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
    ctx.setFillColor(UIColor.white.cgColor)
    ctx.fill(CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
    ctx.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
    return ctx.makeImage()
  }

  func imageMeta(_ a: [String: Any]) throws -> [String: Any] {
    let path = a["path"] as! String
    guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
          let p = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else {
      throw JobError(code: "unreadable", message: "This image can't be opened.")
    }
    let exif = p[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
    let tiff = p[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
    let gps = p[kCGImagePropertyGPSDictionary] as? [CFString: Any] ?? [:]
    var m: [String: Any] = [:]
    func put(_ k: String, _ v: Any?) { if let v { m[k] = "\(v)" } }
    put("Width", p[kCGImagePropertyPixelWidth]); put("Height", p[kCGImagePropertyPixelHeight])
    put("DPI", p[kCGImagePropertyDPIWidth]); put("Colour", p[kCGImagePropertyColorModel]); put("Profile", p[kCGImagePropertyProfileName])
    put("Orientation", p[kCGImagePropertyOrientation])
    put("Taken", exif[kCGImagePropertyExifDateTimeOriginal]); put("Camera make", tiff[kCGImagePropertyTIFFMake]); put("Camera model", tiff[kCGImagePropertyTIFFModel])
    put("Lens", exif[kCGImagePropertyExifLensModel]); put("Aperture", exif[kCGImagePropertyExifFNumber].map { "f/\($0)" })
    put("Exposure", exif[kCGImagePropertyExifExposureTime].map { "\($0) s" }); put("ISO", (exif[kCGImagePropertyExifISOSpeedRatings] as? [Any])?.first)
    put("Focal length", exif[kCGImagePropertyExifFocalLength].map { "\($0) mm" }); put("Software", tiff[kCGImagePropertyTIFFSoftware])
    if let lat = gps[kCGImagePropertyGPSLatitude] as? Double, let lon = gps[kCGImagePropertyGPSLongitude] as? Double {
      let la = (gps[kCGImagePropertyGPSLatitudeRef] as? String) == "S" ? -lat : lat
      let lo = (gps[kCGImagePropertyGPSLongitudeRef] as? String) == "W" ? -lon : lon
      m["Location"] = String(format: "%.5f, %.5f", la, lo)
    }
    put("Altitude", gps[kCGImagePropertyGPSAltitude].map { "\($0) m" })
    return m
  }

  /// Cuts out the main subject (people, pets, objects). iOS 17 and later, on device.
  func removeBackground(_ a: [String: Any]) throws -> [String: Any] {
    guard #available(iOS 17.0, macOS 14.0, *) else {
      throw JobError(code: "unsupported", message: "Removing backgrounds needs \(Self.system) \(Self.device == "Mac" ? "14" : "17") or later.")
    }
    let path = a["path"] as! String
    guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
          let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: a["maxSide"] as? Int ?? 3000] as CFDictionary) else {
      throw JobError(code: "unreadable", message: "This image can't be opened.")
    }
    let handler = VNImageRequestHandler(cgImage: cg, options: [:])
    let req = VNGenerateForegroundInstanceMaskRequest()
    do { try handler.perform([req]) } catch {
      throw JobError(code: "unsupported", message: "Removing backgrounds isn't available on this device.")
    }
    guard let result = req.results?.first, !result.allInstances.isEmpty else {
      throw JobError(code: "nothing", message: "No clear subject found in this photo.")
    }
    let crop = a["crop"] as? Bool ?? false
    let buffer = try result.generateMaskedImage(ofInstances: result.allInstances, from: handler, croppedToInstancesExtent: crop)
    let ci = CIImage(cvPixelBuffer: buffer)
    guard let outCg = CIContext().createCGImage(ci, from: ci.extent) else { throw JobError(code: "failed", message: "Couldn't cut out the subject.") }
    var args = a; args["format"] = "png"
    return try save(outCg, args)
  }

  func barcodes(_ a: [String: Any]) throws -> [[String: Any]] {
    let path = a["path"] as! String
    guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
          let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 3000] as CFDictionary) else {
      throw JobError(code: "unreadable", message: "This image can't be opened.")
    }
    let req = VNDetectBarcodesRequest()
    var found: [[String: Any]] = []
    if (try? VNImageRequestHandler(cgImage: cg, options: [:]).perform([req])) != nil {
      found = (req.results ?? []).compactMap { r in
        guard let v = r.payloadStringValue else { return nil }
        return ["value": v, "type": r.symbology.rawValue.replacingOccurrences(of: "VNBarcodeSymbology", with: "")]
      }
    }
    if found.isEmpty {
      // Core Image's QR reader: works where Vision can't run (simulator) and catches some codes Vision misses.
      let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])
      for f in detector?.features(in: CIImage(cgImage: cg)) ?? [] {
        if let q = f as? CIQRCodeFeature, let v = q.messageString { found.append(["value": v, "type": "QR"]) }
      }
    }
    return found
  }
}

#if os(iOS)
extension OffDocNative: UIDocumentPickerDelegate {
  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    let r = pickResult; pickResult = nil
    guard let url = urls.first else { r?(nil); return }
    let ok = url.startAccessingSecurityScopedResource()
    defer { if ok { url.stopAccessingSecurityScopedResource() } }
    guard let data = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) else {
      r?(FlutterError(code: "failed", message: "OffDoc couldn't keep access to this folder.", details: nil)); return
    }
    r?(["ref": data.base64EncodedString(), "name": url.lastPathComponent])
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    let r = pickResult; pickResult = nil
    r?(nil)
  }
}

extension OffDocNative: VNDocumentCameraViewControllerDelegate {
  func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
    let r = scanResult, dir = scanDir ?? URL(fileURLWithPath: NSTemporaryDirectory())
    scanResult = nil
    controller.dismiss(animated: true)
    // Write the pages off the main thread: big JPEGs.
    queue.async {
      try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
      var paths: [String] = []
      for i in 0..<scan.pageCount {
        let url = dir.appendingPathComponent("scan\(i).jpg")
        if let data = scan.imageOfPage(at: i).jpegData(compressionQuality: 0.9), (try? data.write(to: url)) != nil { paths.append(url.path) }
      }
      DispatchQueue.main.async { r?(paths) }
    }
  }

  func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {
    let r = scanResult; scanResult = nil
    controller.dismiss(animated: true)
    r?([String]())
  }

  func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) {
    let r = scanResult; scanResult = nil
    controller.dismiss(animated: true)
    r?(FlutterError(code: "failed", message: error.localizedDescription, details: nil))
  }
}
#endif

#if os(iOS)
/// A shared file whose header in the share sheet shows its name and first page.
final class ShareFile: NSObject, UIActivityItemSource {
  let url: URL
  init(_ url: URL) { self.url = url }

  func activityViewControllerPlaceholderItem(_ c: UIActivityViewController) -> Any { url }
  func activityViewController(_ c: UIActivityViewController, itemForActivityType t: UIActivity.ActivityType?) -> Any? { url }
  func activityViewController(_ c: UIActivityViewController, subjectForActivityType t: UIActivity.ActivityType?) -> String {
    url.deletingPathExtension().lastPathComponent
  }

  func activityViewControllerLinkMetadata(_ c: UIActivityViewController) -> LPLinkMetadata? {
    let m = LPLinkMetadata()
    m.title = url.lastPathComponent
    let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) } ?? ""
    // iOS shows the last part of originalURL as the line under the title.
    m.originalURL = URL(fileURLWithPath: [url.pathExtension.uppercased(), size].filter { !$0.isEmpty }.joined(separator: " · "))
    if let thumb = thumb {
      m.iconProvider = NSItemProvider(object: thumb)
      m.imageProvider = NSItemProvider(object: thumb)
    }
    return m
  }

  private var thumb: UIImage?
  func prepare() { thumb = thumbnail() }

  private func thumbnail() -> UIImage? {
    if url.pathExtension.lowercased() == "pdf" {
      guard let page = PDFDocument(url: url)?.page(at: 0) else { return nil }
      return page.thumbnail(of: CGSize(width: 240, height: 240), for: .mediaBox)
    }
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
          let img = CGImageSourceCreateThumbnailAtIndex(src, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 240, kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary)
    else { return nil }
    return UIImage(cgImage: img)
  }
}

/// The line about OffDoc: only for apps that send messages or email, so it never becomes a stray
/// text file in Save to Files, Drive, AirDrop and the like.
final class ShareNote: NSObject, UIActivityItemSource {
  let text: String
  init(_ text: String) { self.text = text }
  private static let messaging: Set<String> = [
    UIActivity.ActivityType.message.rawValue, UIActivity.ActivityType.mail.rawValue,
    "net.whatsapp.WhatsApp.ShareExtension", "net.whatsapp.WhatsAppSMB.ShareExtension",
    "ph.telegra.Telegraph.Share", "org.whispersystems.signal.shareextension",
    "com.google.Gmail.ShareExtension", "com.microsoft.Office.Outlook.compose-shareextension",
    "com.facebook.Messenger.ShareExtension",
  ]
  func activityViewControllerPlaceholderItem(_ c: UIActivityViewController) -> Any { "" }
  func activityViewController(_ c: UIActivityViewController, itemForActivityType t: UIActivity.ActivityType?) -> Any? {
    guard let t else { return nil }
    return Self.messaging.contains(t.rawValue) ? text : nil
  }
}
#endif
