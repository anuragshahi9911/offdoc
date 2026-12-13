import 'dart:io';

/// Which kind of device OffDoc is running on, and what that device can do.
abstract final class Host {
  static bool get isDesktop => Platform.isMacOS || Platform.isWindows || Platform.isLinux;

  /// iPhone and Mac share one native engine (ios/Runner/OffDocNative.swift): PDFKit, Vision, ImageIO.
  static bool get isApple => Platform.isIOS || Platform.isMacOS;

  /// What to call this device in messages ("Everything happens on this phone").
  static String get device => isDesktop ? 'computer' : 'phone';

  /// Image formats the native engine can write, besides JPG and PNG.
  static bool get writesHeic => isApple;
  static bool get writesWebp => Platform.isAndroid;

  /// Hindi / Devanagari text recognition (Vision on Apple, ML Kit on Android).
  static bool get readsDevanagari => isApple || Platform.isAndroid;

  /// Tools hidden on this platform, with the reason. A hidden tool is never shown broken:
  /// it is left out of the list, search, "Used most" and the tools offered for a file.
  static Map<String, String> get hiddenTools {
    if (Platform.isWindows) return windowsHidden;
    if (isDesktop) return desktopHidden;
    return const {};
  }

  static bool available(String toolId) => !hiddenTools.containsKey(toolId);

  /// macOS (and any desktop): only scanning, which needs a phone camera.
  static const desktopHidden = {
    'scan': 'Scanning paper needs a phone camera. Scan on the phone app, or use "Images to PDF".',
  };

  /// Windows: scanning, plus the tools whose native engines aren't ported to Windows yet
  /// (windows/runner/offdoc_native.cpp). Everything else runs on Windows engines.
  static const windowsHidden = {
    ...desktopHidden,
    'fillform': 'Form filling needs a PDF forms engine that isn\'t on Windows yet.',
    'flatten': 'Flattening forms isn\'t on Windows yet.',
    'redact': 'Redaction isn\'t on Windows yet.',
    'ocrpdf': 'Searchable PDF isn\'t on Windows yet.',
    'removebg': 'Removing backgrounds needs Apple Vision or ML Kit.',
    'qrread': 'Reading QR codes isn\'t on Windows yet.',
  };
}
