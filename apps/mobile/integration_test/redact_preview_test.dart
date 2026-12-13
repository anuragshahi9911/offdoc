// The redacted PDF's preview (the same render the result screen uses) must show a white page, not black:
// pages turned into pictures must keep a white background. Runs on a device: flutter test integration_test/redact_preview_test.dart -d <device>
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:offdoc/core/native.dart';
import 'package:offdoc/ui/pdf_thumb.dart';

/// A one-page PDF with a line of text, written by hand (no PDF library needed).
String _tinyPdf() {
  final objs = <String>[
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R /Resources << /Font << /F1 5 0 R >> >> >>',
    '',
    '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
  ];
  final lines = [for (var i = 0; i < 40; i++) '(Lorem ipsum dolor sit amet, consectetur adipiscing elit $i) Tj 0 -16 Td'].join(' ');
  final stream = 'BT /F1 18 Tf 72 740 Td (Patient: Test Person 98765 43210) Tj ET BT /F1 11 Tf 72 700 Td $lines ET';
  objs[3] = '<< /Length ${stream.length} >>\nstream\n$stream\nendstream';
  final b = StringBuffer('%PDF-1.4\n');
  final offsets = <int>[];
  for (var i = 0; i < objs.length; i++) {
    offsets.add(b.length);
    b.write('${i + 1} 0 obj\n${objs[i]}\nendobj\n');
  }
  final xref = b.length;
  b.write('xref\n0 ${objs.length + 1}\n0000000000 65535 f \n');
  for (final o in offsets) {
    b.write('${o.toString().padLeft(10, '0')} 00000 n \n');
  }
  b.write('trailer\n<< /Size ${objs.length + 1} /Root 1 0 R >>\nstartxref\n$xref\n%%EOF\n');
  return b.toString();
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('a redacted page previews white, with the box black', (t) async {
    final dir = await Directory.systemTemp.createTemp('redact');
    // A real PDF can be passed in (base64) to reproduce a report: --dart-define=PDF64=...
    const given = String.fromEnvironment('PDF64');
    final src = File('${dir.path}/in.pdf');
    if (given.isEmpty) {
      src.writeAsStringSync(_tinyPdf());
    } else {
      src.writeAsBytesSync(base64Decode(given));
    }
    final r = await t.runAsync(() => Native.instance.redact(src.path, '${dir.path}/out.pdf', boxes: [
          {'page': 0, 'x': .1, 'y': .05, 'w': .5, 'h': .05},
          {'page': 0, 'x': .3, 'y': .52, 'w': .05, 'h': .015},
        ]));
    final img = await t.runAsync(() => PdfFirstPages.get(r!.out, 900));
    expect(img, isNotNull);
    final data = (await t.runAsync(() => img!.toByteData(format: ui.ImageByteFormat.rawRgba)))!;
    int lum(double fx, double fy) {
      final x = (img!.width * fx).round(), y = (img.height * fy).round(), i = (y * img.width + x) * 4;
      return (data.getUint8(i) + data.getUint8(i + 1) + data.getUint8(i + 2)) ~/ 3;
    }
    // ignore: avoid_print
    print('REDACT size=${File(r!.out).lengthSync()} blank=${lum(.95, .5)} corner=${lum(.95, .97)} box=${lum(.3, .075)}');
    expect(lum(.95, .5), greaterThan(200), reason: 'blank page area is white');
    expect(lum(.95, .97), greaterThan(200), reason: 'corner is white');
    expect(lum(.3, .075), lessThan(60), reason: 'the redaction box is black');
  });
}
