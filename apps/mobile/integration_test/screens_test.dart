// Opens every tool's screen with real sample files and fails on any layout error or crash.
// flutter test integration_test/screens_test.dart -d <device>
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:offdoc/core/docx.dart';
import 'package:offdoc/core/files.dart';
import 'package:offdoc/core/imaging.dart';
import 'package:offdoc/core/office.dart';
import 'package:offdoc/main.dart';
import 'package:offdoc/tools/pdf_tools.dart';
import 'package:offdoc/tools/registry.dart';
import 'package:offdoc/ui/tool_page.dart';
import 'package:path/path.dart' as p;
import 'package:pdf/widgets.dart' as pw;

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('every tool screen opens cleanly', (tester) async {
    await Store.init();
    final dir = await Store.scratch();
    final doc = pw.Document()..addPage(pw.Page(build: (_) => pw.Text('Sample page')));
    final pdf = p.join(dir.path, 'Sample.pdf');
    await File(pdf).writeAsBytes(await doc.save());
    final pdf2 = p.join(dir.path, 'Sample 2.pdf');
    await File(pdf).copy(pdf2);
    final img = await render(800, 600, (c) => c.drawRect(const Rect.fromLTWH(0, 0, 800, 600), Paint()..color = const Color(0xFF4477AA)));
    final jpg = (await saveImage(img, p.join(dir.path, 'Sample.jpg'))).out;
    final jpg2 = (await saveImage(img, p.join(dir.path, 'Sample 2.jpg'))).out;
    final docx = p.join(dir.path, 'Sample.docx');
    await writeDocx(docx, '# Title\nBody');
    final xlsx = p.join(dir.path, 'Sample.xlsx');
    await writeXlsx(xlsx, [Sheet('S', [['a', '1']])]);
    final pptx = p.join(dir.path, 'Sample.pptx');
    await writePptx(pptx, [(file: jpg, width: 800, height: 600)]);
    final txt = p.join(dir.path, 'Sample.txt');
    await File(txt).writeAsString('hello');
    expect(parseRanges('1', 1), isNotNull);

    await tester.pumpWidget(const OffDocApp());
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);

    for (final tool in tools) {
      if (tool.id == 'scan') continue; // opens the camera
      final files = switch (tool.accept) {
        Accept.pdf => tool.multi ? [pdf, pdf2] : [pdf],
        Accept.image => tool.multi ? [jpg, jpg2] : [jpg],
        Accept.word => [docx],
        Accept.sheet => [xlsx],
        Accept.slides => [pptx],
        Accept.text => [txt],
        _ => <String>[],
      };
      openTool(nav.context, tool, files);
      for (var i = 0; i < 15; i++) {
        await tester.pump(const Duration(milliseconds: 120));
      }
      final err = tester.takeException();
      expect(err, isNull, reason: '${tool.id}: $err');
      expect(find.text(tool.title), findsWidgets, reason: '${tool.id} title missing');
      // ignore: avoid_print
      print('ok ${tool.id}');
      nav.popUntil((r) => r.isFirst);
      await tester.pump(const Duration(milliseconds: 300));
    }
  });
}
