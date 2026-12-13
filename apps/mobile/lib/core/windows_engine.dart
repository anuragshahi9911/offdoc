import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:pdf/pdf.dart' show PdfColor, PdfColors, PdfPageFormat;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart';

import 'native.dart';

/// The jobs Windows does in Dart rather than in windows/runner/offdoc_native.cpp:
/// reading text and rendering pages (PDFium, which pdfrx already ships) and laying out
/// Word, slides, notes and text as PDF (the `pdf` package, in a background isolate).
/// Everything else on Windows is native (qpdf, WIC, Windows.Media.Ocr).
abstract final class WindowsEngine {
  static bool _ready = false;

  static Future<PdfDocument> _open(String path, String? password) async {
    if (!_ready) {
      await pdfrxFlutterInitialize();
      _ready = true;
    }
    try {
      // pdfrx asks again after a wrong password until the provider returns null: offer it once.
      var offered = false;
      return await PdfDocument.openFile(path, passwordProvider: password == null || password.isEmpty ? null : () {
        if (offered) return null;
        offered = true;
        return password;
      });
    } on PdfPasswordException {
      throw (password == null || password.isEmpty)
          ? JobFailure('password', 'This PDF needs its password.')
          : JobFailure('wrongPassword', 'That password didn\'t open the PDF.');
    } on PdfException {
      throw JobFailure('unreadable', 'This file isn\'t a PDF OffDoc can read.');
    }
  }

  /// All the text, pages separated like the Apple and Android engines do.
  static Future<String> text(String path, {String? password}) async {
    final doc = await _open(path, password);
    try {
      final parts = <String>[];
      for (final page in doc.pages) {
        parts.add((await page.loadText())?.fullText ?? '');
      }
      return parts.join('\n\n\u000C');
    } finally {
      await doc.dispose();
    }
  }

  /// Renders pages with PDFium and encodes them with WIC (native encodeRgba), one page at a time.
  static Future<List<String>> toImages(String path, String outDir, String base,
      {double dpi = 150, String format = 'jpg', double quality = .85, List<int>? pages, String? password}) async {
    final doc = await _open(path, password);
    final outs = <String>[];
    try {
      final raw = p.join(outDir, '.render.raw');
      for (final i in pages ?? List.generate(doc.pages.length, (i) => i)) {
        if (i < 0 || i >= doc.pages.length) continue;
        final page = doc.pages[i];
        final scale = dpi / 72;
        final img = await page.render(
          fullWidth: page.width * scale,
          fullHeight: page.height * scale,
          backgroundColor: 0xFFFFFFFF,
        );
        if (img == null) continue;
        try {
          await File(raw).writeAsBytes(img.pixels, flush: false);
          final ext = format == 'png' ? 'png' : 'jpg';
          final r = await Native.instance.encodeRgba(raw, img.width, img.height, p.join(outDir, '$base page ${i + 1}.$ext'),
              format: ext, quality: quality, bgra: true);
          outs.add(r.out);
        } finally {
          img.dispose();
        }
      }
      if (await File(raw).exists()) await File(raw).delete();
      return outs;
    } finally {
      await doc.dispose();
    }
  }

  /// Word, slides, notes and text to PDF. Laid out in a background isolate with the Windows
  /// system fonts (Segoe UI, falling back to Nirmala UI for Indian scripts).
  static Future<String> richToPdf(List<Map<String, Object?>> blocks, String out) async {
    await compute(_layout, (blocks, out, _fontFiles()));
    return out;
  }

  static List<String> _fontFiles() {
    final dir = p.join(Platform.environment['WINDIR'] ?? r'C:\Windows', 'Fonts');
    String pick(List<String> names) =>
        names.map((n) => p.join(dir, n)).firstWhere((f) => File(f).existsSync(), orElse: () => '');
    return [
      pick(['segoeui.ttf', 'arial.ttf']),
      pick(['segoeuib.ttf', 'arialbd.ttf']),
      pick(['segoeuii.ttf', 'ariali.ttf']),
      pick(['segoeuiz.ttf', 'arialbi.ttf']),
      pick(['Nirmala.ttc', 'nirmala.ttf', 'mangal.ttf']),
    ];
  }
}

/// Runs in an isolate: blocks -> PDF, A4 with 54 pt margins like the other engines.
Future<void> _layout((List<Map<String, Object?>>, String, List<String>) a) async {
  final (blocks, out, fonts) = a;
  pw.Font? load(String f) {
    if (f.isEmpty || f.endsWith('.ttc')) return null; // collections aren't readable by the pdf package
    try {
      return pw.Font.ttf(File(f).readAsBytesSync().buffer.asByteData());
    } catch (_) {
      return null;
    }
  }

  final regular = load(fonts[0]), bold = load(fonts[1]), italic = load(fonts[2]), boldItalic = load(fonts[3]);
  final fallback = [?load(fonts[4])];
  final theme = regular == null
      ? pw.ThemeData()
      : pw.ThemeData.withFont(base: regular, bold: bold ?? regular, italic: italic ?? regular, boldItalic: boldItalic ?? bold ?? regular, fontFallback: fallback);

  const margin = 54.0;
  final content = PdfPageFormat.a4.width - 2 * margin;
  final doc = pw.Document(theme: theme, producer: 'OffDoc', creator: 'OffDoc');
  final sections = <List<pw.Widget>>[[]];
  for (final b in blocks) {
    final type = b['type'] as String? ?? 'p';
    final cur = sections.last;
    if (type == 'pagebreak') {
      sections.add([]);
      continue;
    }
    if (type == 'img') {
      final path = b['path'] as String?;
      if (path == null || !File(path).existsSync()) continue;
      final w = math.min(content, (b['w'] as num?)?.toDouble() ?? content);
      cur.add(pw.Padding(
        padding: const pw.EdgeInsets.only(bottom: 8),
        child: pw.Center(child: pw.Image(pw.MemoryImage(File(path).readAsBytesSync()), width: w, fit: pw.BoxFit.contain)),
      ));
      continue;
    }
    if (type == 'rule') {
      cur.add(pw.Padding(padding: const pw.EdgeInsets.symmetric(vertical: 6), child: pw.Divider(color: PdfColors.grey400, thickness: .6)));
      continue;
    }
    final heading = ((b['heading'] as num?) ?? 0).toInt().clamp(0, 3);
    final base = const [11.0, 20.0, 16.0, 13.5][heading];
    final align = switch (b['align']) {
      'center' => pw.TextAlign.center,
      'right' => pw.TextAlign.right,
      'justify' => pw.TextAlign.justify,
      _ => pw.TextAlign.left,
    };
    final spans = <pw.InlineSpan>[];
    for (final r in (b['runs'] as List? ?? const []).cast<Map>()) {
      final c = r['c'] as int?;
      spans.add(pw.TextSpan(
        text: r['t'] as String? ?? '',
        style: pw.TextStyle(
          fontSize: (r['s'] as num?)?.toDouble() ?? base,
          fontWeight: (r['b'] == true || heading > 0) ? pw.FontWeight.bold : pw.FontWeight.normal,
          fontStyle: r['i'] == true ? pw.FontStyle.italic : pw.FontStyle.normal,
          color: c == null ? PdfColors.black : PdfColor.fromInt(0xFF000000 | c),
          decoration: pw.TextDecoration.combine([
            if (r['u'] == true) pw.TextDecoration.underline,
            if (r['x'] == true) pw.TextDecoration.lineThrough,
          ]),
        ),
      ));
    }
    final indent = ((b['indent'] as num?) ?? 0).toDouble() * 18;
    final bullet = b['bullet'] as String?;
    final text = pw.RichText(text: pw.TextSpan(children: spans, style: pw.TextStyle(fontSize: base, lineSpacing: base * .15)), textAlign: align);
    cur.add(pw.Padding(
      padding: pw.EdgeInsets.only(left: indent, top: heading > 0 ? 10 : 0, bottom: heading > 0 ? 8 : 6),
      child: bullet == null
          ? text
          : pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
              pw.SizedBox(width: 16, child: pw.Text(bullet, style: pw.TextStyle(fontSize: base))),
              pw.Expanded(child: text),
            ]),
    ));
  }
  for (final s in sections) {
    doc.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(margin),
      maxPages: 5000,
      build: (_) => s.isEmpty ? [pw.SizedBox()] : s,
    ));
  }
  await File(out).writeAsBytes(await doc.save());
}
