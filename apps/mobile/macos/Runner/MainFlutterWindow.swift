import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  private var desktop: FlutterMethodChannel?
  private static var noNap: NSObjectProtocol?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    self.contentViewController = flutterViewController

    // A comfortable first size, centred; never so small the layout breaks.
    self.minSize = NSSize(width: 480, height: 620)
    self.setContentSize(NSSize(width: 1100, height: 800))
    self.center()
    self.setFrameAutosaveName("OffDocMain")
    self.title = "OffDoc"

    RegisterGeneratedPlugins(registry: flutterViewController)
    // The PDF, image and text engines: the same Swift as on iPhone (ios/Runner/OffDocNative.swift).
    OffDocNative.shared.register(flutterViewController.registrar(forPlugin: "OffDocNative"))

    // Window chores Flutter can't do itself.
    let ch = FlutterMethodChannel(name: "offdoc/desktop", binaryMessenger: flutterViewController.engine.binaryMessenger)
    ch.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "closeWindow":
        self?.performClose(nil)
        result(nil)
      case "reveal":
        // Shows a file OffDoc made in Finder (inside OffDoc's own container).
        if let path = (call.arguments as? [String: Any])?["path"] as? String {
          NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        }
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    desktop = ch

    #if DEBUG
    // Debug builds only (flutter run, integration tests): stay visible and awake. macOS stops
    // drawing windows that are covered, on another Space or napping, which stalls an integration test run while
    // you work in other apps. Release builds behave like any other window.
    MainFlutterWindow.noNap = ProcessInfo.processInfo.beginActivity(options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical], reason: "Debug build")
    self.level = .floating
    self.collectionBehavior.formUnion([.canJoinAllSpaces, .fullScreenAuxiliary])
    // flutter test may launch the app hidden; show the window without taking focus.
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
      NSApp.unhide(nil)
      self?.orderFrontRegardless()
    }
    #endif

    // Files dragged onto the window open like files opened from Finder.
    registerForDraggedTypes([.fileURL])

    super.awakeFromNib()
  }

  private func fileURLs(_ info: NSDraggingInfo) -> [URL] {
    let opts: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
    return (info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: opts) as? [URL]) ?? []
  }

  func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
    fileURLs(sender).isEmpty ? [] : .copy
  }

  func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
    fileURLs(sender).isEmpty ? [] : .copy
  }

  func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    let urls = fileURLs(sender).filter { !$0.hasDirectoryPath }
    guard !urls.isEmpty else { return false }
    for url in urls { OffDocNative.shared.receive(url: url) }
    return true
  }
}
