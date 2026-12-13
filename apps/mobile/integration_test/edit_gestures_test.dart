// Edit PDF: white-out boxes can be drawn, moved, resized and removed; text can be turned; two fingers zoom;
// the saved PDF has the box where it ended up. Runs on a device:
// flutter test integration_test/edit_gestures_test.dart -d <device>
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:offdoc/core/files.dart';
import 'package:offdoc/tools/edit_pdf.dart';
import 'package:offdoc/tools/registry.dart';
import 'package:offdoc/ui/pdf_thumb.dart';
import 'package:offdoc/ui/tool_page.dart';
import 'package:pdfrx/pdfrx.dart';

/// One page, painted black all over, so white-outs show plainly.
String _blackPage() {
  const content = '0 0 0 rg 0 0 612 792 re f';
  final objs = [
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R >>',
    '<< /Length ${content.length} >>\nstream\n$content\nendstream',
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

Future<void> settle(WidgetTester t, [int n = 10]) async {
  for (var i = 0; i < n; i++) {
    await t.runAsync(() => Future.delayed(const Duration(milliseconds: 120)));
    await t.pump();
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('edit: white-out box draw, move, resize, delete; text turn; pinch; saved output', (t) async {
    await t.runAsync(Store.init);
    final dir = await Directory.systemTemp.createTemp('edit');
    final f = File('${dir.path}/in.pdf')..writeAsStringSync(_blackPage());
    await t.pumpWidget(MaterialApp(home: EditPdfPage(tool: toolById('editpdf'), initial: [f.path])));
    await settle(t, 16);
    final pageRect = t.getRect(find.byType(PdfPageView));
    Offset at(double fx, double fy) => Offset(pageRect.left + pageRect.width * fx, pageRect.top + pageRect.height * fy);
    final log = <String>[];

    // White-out: draw a box from (.2,.2) to (.4,.3).
    await t.tap(find.text('White-out'));
    await settle(t, 2);
    await t.timedDragFrom(at(.2, .2), at(.4, .3) - at(.2, .2), const Duration(milliseconds: 400));
    await settle(t, 3);
    log.add('afterDraw=${find.text('Save (1 change)').evaluate().length}');
    // Move it right by .2 of the page.
    await t.timedDragFrom(at(.3, .25), at(.5, .25) - at(.3, .25), const Duration(milliseconds: 400));
    await settle(t, 3);
    // Resize: bottom-right corner, now at (.6,.3), out to (.7,.4).
    await t.timedDragFrom(at(.6, .3), at(.7, .4) - at(.6, .3), const Duration(milliseconds: 400));
    await settle(t, 3);

    // A second box, then remove it with ×.
    await t.timedDragFrom(at(.2, .7), at(.35, .8) - at(.2, .7), const Duration(milliseconds: 400));
    await settle(t, 3);
    log.add('twoBoxes=${find.text('Save (2 changes)').evaluate().length}');
    final remove = find.bySemanticsLabel('Remove');
    // The × sits just outside the box's top-left corner.
    await t.tapAt(at(.2, .7) - const Offset(14, 14));
    await settle(t, 3);
    log.add('afterRemove=${find.text('Save (1 change)').evaluate().length} removeShown=${remove.evaluate().length}');

    // Two fingers zoom without adding or moving anything.
    final viewer = t.widget<InteractiveViewer>(find.byType(InteractiveViewer));
    final c = pageRect.center;
    final g1 = await t.startGesture(c - const Offset(20, 0), pointer: 7);
    final g2 = await t.startGesture(c + const Offset(20, 0), pointer: 8);
    for (var i = 1; i <= 8; i++) {
      await g1.moveTo(c - Offset(20.0 + i * 12, 0));
      await g2.moveTo(c + Offset(20.0 + i * 12, 0));
      await t.pump(const Duration(milliseconds: 16));
    }
    await g1.up();
    await g2.up();
    await settle(t, 3);
    final zoomed = viewer.transformationController!.value.getMaxScaleOnAxis();
    log.add('zoom=${zoomed.toStringAsFixed(2)} stillOne=${find.text('Save (1 change)').evaluate().length}');
    viewer.transformationController!.value = Matrix4.identity();
    await settle(t, 3);

    // Text: tap to place, then turn it a quarter with the knob.
    await t.tap(find.text('Text'));
    await settle(t, 2);
    await t.tapAt(at(.5, .7));
    await settle(t, 3);
    await t.enterText(find.byType(TextField).last, 'Hello');
    await t.tap(find.text('Add'));
    await settle(t, 4);
    final words = t.getRect(find.text('Hello'));
    final knob = Offset(words.center.dx, words.top - 2 - 40);
    await t.timedDragFrom(knob, Offset(words.center.dx + 70, words.center.dy) - knob, const Duration(milliseconds: 500));
    await settle(t, 3);
    final turn = t.widgetList<Transform>(find.ancestor(of: find.text('Hello'), matching: find.byType(Transform))).map((w) => math.atan2(w.transform.storage[1], w.transform.storage[0])).firstWhere((a) => a.abs() > .01, orElse: () => 0);
    log.add('textTurn=${(turn * 180 / math.pi).round()}deg');

    // Save, then read the saved page.
    await t.tap(find.textContaining('Save ('));
    await settle(t, 20);
    final out = t.widget<ResultPage>(find.byType(ResultPage)).result.files.first;
    final img = (await t.runAsync(() => PdfFirstPages.get(out, 700)))!;
    final data = (await t.runAsync(() => img.toByteData(format: ui.ImageByteFormat.rawRgba)))!;
    int lum(double fx, double fy) {
      final x = (img.width * fx).round(), y = (img.height * fy).round(), i = (y * img.width + x) * 4;
      return (data.getUint8(i) + data.getUint8(i + 1) + data.getUint8(i + 2)) ~/ 3;
    }

    log.add('saved: inBox=${lum(.6, .33)} oldSpot=${lum(.25, .25)} removedSpot=${lum(.27, .75)} outside=${lum(.9, .9)}');
    // ignore: avoid_print
    print('EDIT ${log.join(' | ')}');
    expect(log[0], 'afterDraw=1');
    expect(log[1], 'twoBoxes=1');
    expect(log[2], startsWith('afterRemove=1'));
    expect(zoomed, greaterThan(1.3));
    expect(log[3], endsWith('stillOne=1'));
    expect((turn * 180 / math.pi).round().abs(), inInclusiveRange(80, 100));
    expect(lum(.6, .33), greaterThan(200), reason: 'the moved and resized box is white');
    expect(lum(.25, .25), lessThan(60), reason: 'where the box started is still black');
    expect(lum(.27, .75), lessThan(60), reason: 'the removed box left nothing');
  });
}
