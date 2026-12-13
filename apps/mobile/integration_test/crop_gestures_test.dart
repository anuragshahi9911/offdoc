// Crop PDF: two fingers zoom without moving the frame; one finger on an edge moves that edge.
// Runs on a device: flutter test integration_test/crop_gestures_test.dart -d <device>
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:offdoc/tools/pdf_more.dart';
import 'package:offdoc/tools/registry.dart';

String _onePage() {
  final objs = [
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R /Resources << /Font << /F1 5 0 R >> >> >>',
    '<< /Length 41 >>\nstream\nBT /F1 24 Tf 72 700 Td (Crop me) Tj ET\nendstream',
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

Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 12; i++) {
    await t.runAsync(() => Future.delayed(const Duration(milliseconds: 150)));
    await t.pump();
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('crop: pinch zooms, one finger moves an edge', (t) async {
    final dir = await Directory.systemTemp.createTemp('crop');
    final f = File('${dir.path}/in.pdf')..writeAsStringSync(_onePage());
    await t.pumpWidget(MaterialApp(home: CropPage(tool: toolById('crop'), initial: [f.path])));
    await settle(t);
    final frame = find.byType(CropFrame);
    expect(frame, findsOneWidget);
    final box = t.getRect(frame);
    double zoom() => t.widget<InteractiveViewer>(find.byType(InteractiveViewer)).transformationController!.value.getMaxScaleOnAxis();
    Rect value() => t.widget<CropFrame>(frame).value;

    // Two fingers spread apart in the middle of the page.
    final c = box.center;
    final a = await t.startGesture(c - const Offset(20, 0), pointer: 1);
    final b = await t.startGesture(c + const Offset(20, 0), pointer: 2);
    for (var i = 1; i <= 10; i++) {
      await a.moveTo(c - Offset(20.0 + i * 12, 0));
      await b.moveTo(c + Offset(20.0 + i * 12, 0));
      await t.pump(const Duration(milliseconds: 16));
    }
    await a.up();
    await b.up();
    await settle(t);
    final z = zoom(), afterPinch = value();
    // Back to the whole page, then one finger on the left edge.
    t.widget<InteractiveViewer>(find.byType(InteractiveViewer)).transformationController!.value = Matrix4.identity();
    await settle(t);
    final box2 = t.getRect(frame);
    await t.dragFrom(Offset(box2.left + 2, box2.center.dy), const Offset(60, 0));
    await settle(t);
    final afterDrag = value();
    // ignore: avoid_print
    print('CROP zoom=${z.toStringAsFixed(2)} framePinch=$afterPinch frameDrag=$afterDrag');
    expect(z, greaterThan(1.3), reason: 'two fingers zoom in');
    expect(afterPinch, const Rect.fromLTRB(0, 0, 1, 1), reason: 'a pinch leaves the frame alone');
    expect(afterDrag.left, greaterThan(.05), reason: 'one finger moves the left edge');
    expect(afterDrag.right, 1.0, reason: 'only the left edge moves');
  });
}
