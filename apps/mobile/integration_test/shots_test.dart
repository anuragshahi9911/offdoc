// Saves screenshots of the main screens to <tmp>/shots for a visual check.
// flutter test integration_test/shots_test.dart -d <simulator>
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:offdoc/core/files.dart';
import 'package:offdoc/main.dart';
import 'package:offdoc/tools/registry.dart';
import 'package:offdoc/ui/notes.dart';
import 'package:path/path.dart' as p;
import 'package:pdf/widgets.dart' as pw;

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('screenshots', (tester) async {
    await Store.init();
    final out = Directory(const String.fromEnvironment('SHOTS', defaultValue: '/private/tmp/offdoc-shots'))..createSync(recursive: true);
    Future<void> shot(String name) async {
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      final view = tester.binding.renderViews.first;
      final layer = view.debugLayer! as OffsetLayer;
      final img = await layer.toImage(Offset.zero & (view.size * view.flutterView.devicePixelRatio), pixelRatio: 1);
      final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
      await File(p.join(out.path, '$name.png')).writeAsBytes(bytes!.buffer.asUint8List());
    }

    final dir = await Store.scratch();
    final doc = pw.Document();
    for (var i = 0; i < 30; i++) {
      doc.addPage(pw.Page(build: (_) => pw.Column(children: [for (var j = 0; j < 40; j++) pw.Text('Quarterly report line $j of page $i with some words')])));
    }
    final pdf = p.join(dir.path, 'Lease agreement.pdf');
    await File(pdf).writeAsBytes(await doc.save());
    await NotesStore.instance.load();
    if (NotesStore.instance.notes.isEmpty) {
      await NotesStore.instance.create(title: 'Passport renewal', body: '[ ] Two photos 35×45\n[x] Old passport\n[ ] Address proof');
      await NotesStore.instance.create(title: 'Flat paperwork', body: 'Lease signed on 3 Dec. Deposit receipt is in Files.');
    }

    await tester.pumpWidget(const OffDocApp());
    await shot('1-home');
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -1500));
    await shot('1b-families');
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -1500));
    await shot('1c-families');
    await tester.drag(find.byType(Scrollable).first, const Offset(0, 6000));
    await tester.pumpAndSettle();
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    openTool(nav.context, toolById('compress'), [pdf]);
    await shot('2-tool');
    await tester.tap(find.byType(FilledButton).last);
    for (var i = 0; i < 100 && find.text('Share').evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    await shot('3-result');
    nav.popUntil((r) => r.isFirst);
    await tester.pumpAndSettle();
    openTool(nav.context, toolById('merge'));
    await shot('4-empty');
    nav.popUntil((r) => r.isFirst);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Notes'));
    await shot('5-notes');
    await tester.tap(find.text('Files'));
    await shot('6-files');
    debugPrint('SHOTS ${out.path}');
  });
}
