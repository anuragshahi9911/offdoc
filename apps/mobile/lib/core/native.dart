import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import 'windows_engine.dart';

/// A job the phone couldn't do, with a message fit to show as is.
class JobFailure implements Exception {
  JobFailure(this.code, this.message);
  final String code;
  final String message;
  bool get needsPassword => code == 'password' || code == 'wrongPassword';
  @override
  String toString() => message;
}

/// The native side ("offdoc/native"): PDFKit on iOS and macOS, PdfBox on Android, qpdf + WIC +
/// Windows.Media.Ocr on Windows (a few Windows jobs run in Dart, see windows_engine.dart).
/// Files cross as paths, never as bytes, and the work runs off the UI thread.
class Native {
  Native._() {
    _ch.setMethodCallHandler((call) async {
      if (call.method == 'inboxChanged') _inbox.add(null);
    });
  }
  static final Native instance = Native._();
  static const _ch = MethodChannel('offdoc/native');
  final _inbox = StreamController<void>.broadcast();

  /// Fires when files arrive from the share sheet or "Open in".
  Stream<void> get inboxChanged => _inbox.stream;

  /// Files that arrived since the last call. [view] is true when one file was opened with
  /// "Open with OffDoc" / "Open in OffDoc" (show it), false when files were shared (offer tools).
  Future<({List<String> files, bool view})> takeInbox() async {
    final m = await _ch.invokeMapMethod<String, Object?>('takeInbox') ?? const {};
    final files = ((m['files'] as List?) ?? const []).cast<String>();
    return (files: files, view: m['view'] == true && files.length == 1);
  }

  /// iPhone: Apple's document camera (finds and straightens pages live). Returns page photos
  /// written into [dir]; empty if cancelled. Android scans with the phone's camera app instead.
  Future<List<String>> scanDocument(String dir) async => ((await _call<List<Object?>?>('scanDocument', {'dir': dir})) ?? const []).cast<String>();

  /// The page's corners in a photo, as fractions from the top left: tl, tr, br, bl (x, y each).
  Future<List<double>> detectPage(String path) async =>
      ((await _call<List<Object?>>('detectPage', {'path': path}))).map((e) => (e! as num).toDouble()).toList();

  /// Straightens the page inside [corners] and cleans it: mode 'clean' (white paper, dark ink), 'gray' or 'color'.
  Future<String> warpPage(String path, List<double> corners, String out, {String mode = 'clean', int maxSide = 3000}) async =>
      ((await _call<Map<Object?, Object?>>('warpPage', {'path': path, 'corners': corners, 'out': out, 'mode': mode, 'maxSide': maxSide}))['out']! as String);

  /// Linked folders (see folders.dart). The channel is shared with folders.dart.
  static MethodChannel get channel => _ch;

  Future<T> _call<T>(String method, Map<String, Object?> args) async {
    try {
      return await _ch.invokeMethod<T>(method, args) as T;
    } on PlatformException catch (e) {
      throw JobFailure(e.code, e.message ?? 'Something went wrong.');
    }
  }

  Future<PdfInfo> info(String path, {String? password}) async {
    final m = await _call<Map>('info', {'path': path, 'password': password});
    return PdfInfo(m['pages'] as int, m['encrypted'] as bool, m['locked'] as bool);
  }

  Future<String> merge(List<String> paths, String out, {Map<String, String> passwords = const {}}) =>
      _call('merge', {'paths': paths, 'out': out, 'passwords': passwords});

  /// pages: index and extra rotation (0/90/180/270), in the new order.
  Future<String> organize(String path, List<(int, int)> pages, String out, {String? password}) =>
      _call('organize', {
        'path': path,
        'out': out,
        'password': password,
        'pages': [for (final p in pages) {'i': p.$1, 'r': p.$2}],
      });

  Future<List<String>> split(String path, List<(int, int)> ranges, String outDir, String base, {String? password}) async =>
      ((await _call<List>('split', {
        'path': path,
        'outDir': outDir,
        'base': base,
        'password': password,
        'ranges': [for (final r in ranges) [r.$1, r.$2]],
      }))).cast<String>();

  Future<String> unlock(String path, String password, String out) =>
      _call('unlock', {'path': path, 'password': password, 'out': out});

  Future<String> protect(String path, String password, String out, {String? current}) =>
      _call('protect', {'path': path, 'password': password, 'out': out, 'current': current});

  Future<CompressResult> compress(String path, String level, String out, {String? password}) async {
    final m = await _call<Map>('compress', {'path': path, 'level': level, 'out': out, 'password': password});
    return CompressResult(m['out'] as String, (m['before'] as num).toInt(), (m['after'] as num).toInt());
  }

  Future<String> text(String path, {String? password}) => Platform.isWindows
      ? WindowsEngine.text(path, password: password)
      : _call('text', {'path': path, 'password': password});

  Future<List<String>> toImages(String path, String outDir, String base,
          {double dpi = 150, String format = 'jpg', double quality = .85, List<int>? pages, String? password}) async =>
      Platform.isWindows
          ? WindowsEngine.toImages(path, outDir, base, dpi: dpi, format: format, quality: quality, pages: pages, password: password)
          : ((await _call<List>('toImages', {
        'path': path,
        'outDir': outDir,
        'base': base,
        'dpi': dpi,
        'format': format,
        'quality': quality,
        'pages': pages,
        'password': password,
      }))).cast<String>();

  Future<String> stamp(String path, List<PdfOverlay> overlays, String out, {String? password}) =>
      _call('stamp', {
        'path': path,
        'out': out,
        'password': password,
        'overlays': [for (final o in overlays) o.toMap()],
      });

  Future<ImageInfoResult> imageInfo(String path) async {
    final m = await _call<Map>('imageInfo', {'path': path});
    return ImageInfoResult(m['width'] as int, m['height'] as int, (m['bytes'] as num).toInt(), m['hasLocation'] as bool? ?? false);
  }

  /// Re-encodes an image: format jpg|png|heic|webp, quality 0-1, longest side at most [maxSide].
  /// Metadata (location, camera) is dropped unless [keepMetadata].
  Future<ImageResult> image(String path, String out,
      {String format = 'jpg', double quality = .85, int? maxSide, bool keepMetadata = false, int rotate = 0, int? width, int? height, int? dpi}) async {
    final m = await _call<Map>('image', {
      'path': path,
      'out': out,
      'format': format,
      'quality': quality,
      'maxSide': maxSide,
      'keepMetadata': keepMetadata,
      'rotate': rotate,
      'width': width,
      'height': height,
      'dpi': dpi,
    });
    return ImageResult(m['out'] as String, m['width'] as int, m['height'] as int, (m['bytes'] as num).toInt());
  }

  Future<String> crop(String path, Map<String, double> margins, String out, {List<int>? pages, String? password}) =>
      _call('crop', {'path': path, 'margins': margins, 'out': out, 'pages': pages, 'password': password});

  /// Makes a scanned PDF searchable. Returns how many pages were read.
  Future<int> ocrPdf(String path, String out, {String script = 'latin', bool force = false, String? password}) async {
    final m = await _call<Map>('ocrPdf', {'path': path, 'out': out, 'script': script, 'force': force, 'password': password});
    return (m['pagesRead'] as num).toInt();
  }

  Future<List<PdfFormField>> formFields(String path, {String? password}) async {
    final l = await _call<List>('formFields', {'path': path, 'password': password});
    return [for (final m in l.cast<Map>()) PdfFormField.fromMap(m)];
  }

  Future<String> fillForm(String path, Map<String, String> values, String out, {bool flatten = false, String? password}) =>
      _call('fillForm', {'path': path, 'values': values, 'out': out, 'flatten': flatten, 'password': password});

  Future<String> flatten(String path, String out, {String? password}) => _call('flatten', {'path': path, 'out': out, 'password': password});

  /// boxes: page + x, y, w, h as fractions of the upright page from the top left.
  Future<({String out, int found, int pages})> redact(String path, String out,
      {List<Map<String, num>> boxes = const [], List<String> terms = const [], String? password}) async {
    final m = await _call<Map>('redact', {'path': path, 'out': out, 'boxes': boxes, 'terms': terms, 'password': password});
    return (out: m['out'] as String, found: (m['found'] as num).toInt(), pages: (m['pages'] as num).toInt());
  }

  Future<List<String>> extractImages(String path, String outDir, String base, {String? password}) async =>
      ((await _call<List>('extractImages', {'path': path, 'outDir': outDir, 'base': base, 'password': password}))).cast<String>();

  Future<String> repair(String path, String out, {String? password}) => _call('repair', {'path': path, 'out': out, 'password': password});

  Future<Map<String, Object?>> metadata(String path, {String? password}) async =>
      (await _call<Map>('metadata', {'path': path, 'password': password})).cast<String, Object?>();

  Future<String> setMetadata(String path, Map<String, String> values, String out, {String? password}) =>
      _call('setMetadata', {'path': path, 'values': values, 'out': out, 'password': password});

  /// Raw premultiplied RGBA in a file -> encoded image. [bgra]: the pixels are BGRA (PDFium's order, Windows only).
  Future<ImageResult> encodeRgba(String raw, int width, int height, String out, {String format = 'jpg', double quality = .9, int? dpi, bool bgra = false}) async {
    final m = await _call<Map>('encodeRgba', {'raw': raw, 'width': width, 'height': height, 'out': out, 'format': format, 'quality': quality, 'dpi': dpi, 'bgra': ?(bgra ? true : null)});
    return ImageResult(m['out'] as String, m['width'] as int, m['height'] as int, (m['bytes'] as num).toInt());
  }

  Future<Map<String, String>> imageMeta(String path) async =>
      (await _call<Map>('imageMeta', {'path': path})).map((k, v) => MapEntry('$k', '$v'));

  Future<ImageResult> removeBackground(String path, String out, {bool crop = false, int maxSide = 3000}) async {
    final m = await _call<Map>('removeBackground', {'path': path, 'out': out, 'crop': crop, 'maxSide': maxSide});
    return ImageResult(m['out'] as String, m['width'] as int, m['height'] as int, (m['bytes'] as num).toInt());
  }

  Future<List<({String value, String type})>> barcodes(String path) async {
    final l = await _call<List>('barcodes', {'path': path});
    return [for (final m in l.cast<Map>()) (value: m['value'] as String, type: '${m['type']}')];
  }

  /// Reads printed text in images. script: latin | devanagari.
  Future<String> ocr(List<String> paths, {String script = 'latin'}) => _call('ocr', {'paths': paths, 'script': script});

  Future<String> richToPdf(List<Map<String, Object?>> blocks, String out) => Platform.isWindows
      ? WindowsEngine.richToPdf(blocks, out)
      : _call('richToPdf', {'blocks': blocks, 'out': out});
}

class PdfInfo {
  const PdfInfo(this.pages, this.encrypted, this.locked);
  final int pages;
  final bool encrypted;
  final bool locked;
}

class CompressResult {
  const CompressResult(this.out, this.before, this.after);
  final String out;
  final int before;
  final int after;
}

/// Something drawn over PDF pages. x, y and w are fractions of the page, from the top left.
class PdfOverlay {
  const PdfOverlay({
    required this.kind,
    this.pages,
    this.x = .5,
    this.y = .5,
    this.w = .3,
    this.text = '',
    this.imagePath,
    this.size = 12,
    this.color = 0xFF000000,
    this.opacity = 1,
    this.angle = 0,
    this.h = 0,
    this.bold,
  });
  final String kind; // text | image | pageNumber | rect
  final double h; // height as a fraction of the page (rect; image when > 0)
  final bool? bold;
  final List<int>? pages;
  final double x, y, w, size, opacity, angle;
  final String text;
  final String? imagePath;
  final int color;

  Map<String, Object?> toMap() => {
        'kind': kind,
        'pages': pages,
        'x': x,
        'y': y,
        'w': w,
        'text': text,
        'imagePath': imagePath,
        'size': size,
        'color': color,
        'opacity': opacity,
        'angle': angle,
        'h': h,
        'bold': ?bold,
      };
}

class ImageInfoResult {
  const ImageInfoResult(this.width, this.height, this.bytes, this.hasLocation);
  final int width, height, bytes;
  final bool hasLocation;
}

class ImageResult {
  const ImageResult(this.out, this.width, this.height, this.bytes);
  final String out;
  final int width, height, bytes;
}

class PdfFormField {
  PdfFormField(this.id, this.name, this.type, this.page, this.value, this.options);
  final String id, name, type; // text | check | radio | choice
  final int page;
  String value;
  final List<String> options;
  static PdfFormField fromMap(Map m) => PdfFormField('${m['id']}', '${m['name']}', '${m['type']}', (m['page'] as num?)?.toInt() ?? 0,
      '${m['value'] ?? ''}', [for (final o in (m['options'] as List?) ?? const []) '$o']);
}
