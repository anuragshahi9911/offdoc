// A password-protected PDF's preview must not spin forever: it shows that the file is locked.
// Runs on a device: flutter test integration_test/locked_preview_test.dart -d <device>
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:offdoc/core/native.dart';
import 'package:offdoc/ui/pdf_thumb.dart';

String _onePage() {
  final objs = [
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R /Resources << /Font << /F1 5 0 R >> >> >>',
    '<< /Length 44 >>\nstream\nBT /F1 24 Tf 72 700 Td (Locked file) Tj ET\nendstream',
    '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
  ];
  final b = StringBuffer('%PDF-1.4\n');
  final offs = <int>[];
  for (var i = 0; i < objs.length; i++) {
    offs.add(b.length);
    b.write('${i + 1} 0 obj\n${objs[i]}\nendobj\n');
  }
  final x = b.length;
  b.write('xref\n0 ${objs.length + 1}\n0000000000 65535 f \n');
  for (final o in offs) {
    b.write('${o.toString().padLeft(10, '0')} 00000 n \n');
  }
  b.write('trailer\n<< /Size ${objs.length + 1} /Root 1 0 R >>\nstartxref\n$x\n%%EOF\n');
  return b.toString();
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('a locked PDF preview stops loading and says it is locked', (t) async {
    final dir = await Directory.systemTemp.createTemp('locked');
    final src = File('${dir.path}/in.pdf')..writeAsStringSync(_onePage());
    final locked = (await t.runAsync(() => Native.instance.protect(src.path, 'pw123', '${dir.path}/locked.pdf')))!;
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: PdfFirstPage(locked, px: 600, fallback: const CircularProgressIndicator(), locked: const Text('LOCKED')),
      ),
    ));
    for (var i = 0; i < 20; i++) {
      await t.runAsync(() => Future.delayed(const Duration(milliseconds: 250)));
      await t.pump();
    }
    // ignore: avoid_print
    print('LOCKED_PREVIEW spinner=${find.byType(CircularProgressIndicator).evaluate().length} locked=${find.text('LOCKED').evaluate().length}');
    expect(find.byType(CircularProgressIndicator), findsNothing, reason: 'it must not load forever');
    expect(find.text('LOCKED'), findsOneWidget);
  });
}
