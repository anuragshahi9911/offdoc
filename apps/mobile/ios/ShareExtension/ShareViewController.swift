import UIKit
import UniformTypeIdentifiers

/// "OffDoc" in the share sheet: copies whatever was shared (files, photos, text, links)
/// into the App Group, then opens OffDoc, which moves it into its Inbox.
final class ShareViewController: UIViewController {
  private let appGroup = "group.com.slothtech.offdoc"
  private let label = UILabel()

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .systemBackground
    label.text = "Sending to OffDoc…"
    label.font = .preferredFont(forTextStyle: .headline)
    label.textAlignment = .center
    label.numberOfLines = 0
    label.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(label)
    NSLayoutConstraint.activate([
      label.centerXAnchor.constraint(equalTo: view.centerXAnchor),
      label.centerYAnchor.constraint(equalTo: view.centerYAnchor),
      label.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 24),
    ])
  }

  override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    Task { await self.receive() }
  }

  private func receive() async {
    guard let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup) else {
      finish("OffDoc couldn't receive this. Open OffDoc once, then try again."); return
    }
    let batch = group.appendingPathComponent("Shared", isDirectory: true)
      .appendingPathComponent("\(Int(Date().timeIntervalSince1970 * 1000))-\(UUID().uuidString.prefix(6))", isDirectory: true)
    try? FileManager.default.createDirectory(at: batch, withIntermediateDirectories: true)
    var saved = 0
    let items = (extensionContext?.inputItems as? [NSExtensionItem]) ?? []
    for item in items {
      for provider in item.attachments ?? [] {
        if await save(provider, into: batch) { saved += 1 }
      }
    }
    if saved == 0 {
      try? FileManager.default.removeItem(at: batch)
      finish("Nothing here OffDoc can use."); return
    }
    // Wait for iOS to say whether OffDoc opened before closing: closing first can cancel the open.
    if await openApp() {
      extensionContext?.completeRequest(returningItems: nil)
    } else {
      finish(saved == 1 ? "Saved to OffDoc.\nOpen OffDoc to use it." : "\(saved) files saved to OffDoc.\nOpen OffDoc to use them.", hold: 2.6)
    }
  }

  private func save(_ p: NSItemProvider, into dir: URL) async -> Bool {
    let types = p.registeredTypeIdentifiers
    // Files and photos: keep the original bytes and name.
    if let type = types.first(where: { t in
      guard let ut = UTType(t) else { return false }
      return ut.conforms(to: .data) && !ut.conforms(to: .url) && ut != .plainText
    }) {
      if let url = await fileCopy(p, type: type, into: dir) { return url }
    }
    if types.contains(where: { UTType($0)?.conforms(to: .url) == true }) {
      if let url = try? await p.loadItem(forTypeIdentifier: UTType.url.identifier) as? URL {
        if url.isFileURL { return copy(url, into: dir, name: url.lastPathComponent) }
        return write(url.absoluteString, into: dir, name: "Link.txt")
      }
    }
    if types.contains(where: { UTType($0)?.conforms(to: .text) == true }) {
      if let text = try? await p.loadItem(forTypeIdentifier: UTType.plainText.identifier) as? String {
        return write(text, into: dir, name: "Shared text.txt")
      }
    }
    return false
  }

  private func fileCopy(_ p: NSItemProvider, type: String, into dir: URL) async -> Bool? {
    await withCheckedContinuation { cont in
      _ = p.loadFileRepresentation(forTypeIdentifier: type) { url, _ in
        guard let url else { cont.resume(returning: nil); return }
        var name = p.suggestedName ?? url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension.isEmpty ? (UTType(type)?.preferredFilenameExtension ?? "") : url.pathExtension
        if !ext.isEmpty && !name.lowercased().hasSuffix(".\(ext.lowercased())") { name += ".\(ext)" }
        cont.resume(returning: self.copy(url, into: dir, name: name))
      }
    }
  }

  private func unique(_ dir: URL, _ name: String) -> URL {
    let clean = name.replacingOccurrences(of: "/", with: "-")
    var dest = dir.appendingPathComponent(clean)
    let base = (clean as NSString).deletingPathExtension, ext = (clean as NSString).pathExtension
    var n = 2
    while FileManager.default.fileExists(atPath: dest.path) {
      dest = dir.appendingPathComponent(ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)"); n += 1
    }
    return dest
  }

  private func copy(_ src: URL, into dir: URL, name: String) -> Bool {
    let scoped = src.startAccessingSecurityScopedResource()
    defer { if scoped { src.stopAccessingSecurityScopedResource() } }
    return (try? FileManager.default.copyItem(at: src, to: unique(dir, name))) != nil
  }

  private func write(_ text: String, into dir: URL, name: String) -> Bool {
    (try? text.write(to: unique(dir, name), atomically: true, encoding: .utf8)) != nil
  }

  /// Extensions can't call UIApplication.open directly; the app object is reached through the
  /// responder chain and its open(_:options:completionHandler:) is called by selector.
  /// Returns whether iOS actually opened OffDoc (false if the system refused, or never answered).
  private func openApp() async -> Bool {
    guard let url = URL(string: "offdoc://inbox") else { return false }
    let sel = NSSelectorFromString("openURL:options:completionHandler:")
    var r: UIResponder? = self
    while let cur = r {
      if cur.responds(to: sel), let imp = cur.method(for: sel) {
        typealias Open = @convention(c) (AnyObject, Selector, URL, NSDictionary, AnyObject?) -> Void
        return await withCheckedContinuation { cont in
          let lock = NSLock()
          var done = false
          let finishOnce: (Bool) -> Void = { ok in
            lock.lock(); defer { lock.unlock() }
            if !done { done = true; cont.resume(returning: ok) }
          }
          let completion: @convention(block) (Bool) -> Void = { ok in finishOnce(ok) }
          unsafeBitCast(imp, to: Open.self)(cur, sel, url, NSDictionary(), completion as AnyObject)
          // Some iOS versions never call back from an extension: don't hang the share sheet.
          DispatchQueue.main.asyncAfter(deadline: .now() + 2) { finishOnce(false) }
        }
      }
      r = cur.next
    }
    return false
  }

  private func finish(_ message: String, hold: Double = 1.6) {
    label.text = message
    DispatchQueue.main.asyncAfter(deadline: .now() + hold) {
      self.extensionContext?.completeRequest(returningItems: nil)
    }
  }
}
