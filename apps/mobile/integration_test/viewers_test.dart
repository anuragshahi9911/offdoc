// Word, Excel and PowerPoint open in OffDoc's own viewers, with Tools one tap away.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:offdoc/core/docx.dart';
import 'package:offdoc/core/files.dart';
import 'package:offdoc/core/imaging.dart';
import 'package:offdoc/core/office.dart';
import 'package:offdoc/main.dart';
import 'package:offdoc/ui/doc_viewers.dart';
import 'package:offdoc/ui/home.dart';
import 'package:offdoc/ui/viewer.dart';
import 'package:path/path.dart' as p;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('office files open in the viewers', (tester) async {
    await Store.init();
    final dir = await Store.scratch();
    final docx = p.join(dir.path, 'Lease.docx');
    await writeDocx(docx, '# Lease agreement\nRent is **due** on the 1st.\n- Deposit: two months\n- Notice: 30 days', title: 'Flat 4B');
    final xlsx = p.join(dir.path, 'Budget.xlsx');
    await writeXlsx(xlsx, [
      Sheet('December', [
        ['Item', 'Amount'],
        for (var i = 0; i < 400; i++) ['Line $i', '${i * 3}'],
      ]),
      Sheet('Receipts', [
        ['Paid', 'yes'],
      ]),
    ]);
    final img = await render(400, 300, (c) => c.drawRect(const Rect.fromLTWH(0, 0, 400, 300), Paint()..color = const Color(0xFF2266AA)));
    final jpg = (await saveImage(img, p.join(dir.path, 'Slide.jpg'))).out;
    final pptx = p.join(dir.path, 'Deck.pptx');
    await writePptx(pptx, [(file: jpg, width: 400, height: 300), (file: jpg, width: 400, height: 300)]);
    final txt = p.join(dir.path, 'Old.doc');
    await File(txt).writeAsString('not really a doc');

    await tester.pumpWidget(const OffDocApp());
    await tester.pumpAndSettle();
    final ctx = tester.element(find.byType(HomeShell));
    final nav = Navigator.of(ctx);

    Future<void> settle(Finder until) async {
      for (var i = 0; i < 50 && until.evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(until, findsWidgets);
    }

    openViewer(ctx, docx);
    await settle(find.textContaining('Lease agreement', findRichText: true));
    expect(find.textContaining('due', findRichText: true), findsWidgets);
    await _shot(tester, 'viewer-word');
    expect(find.widgetWithText(TextButton, 'Tools'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Tools'));
    await settle(find.text('Word to PDF'));
    nav.popUntil((r) => r.isFirst);
    await tester.pumpAndSettle();

    openViewer(ctx, xlsx);
    await settle(find.text('Line 0'));
    expect(find.text('401 rows'), findsOneWidget);
    await _shot(tester, 'viewer-sheet');
    await tester.tap(find.widgetWithText(ChoiceChip, 'Receipts'));
    await settle(find.text('Paid'));
    nav.popUntil((r) => r.isFirst);
    await tester.pumpAndSettle();

    openViewer(ctx, pptx);
    await settle(find.text('Slide 2'));
    nav.popUntil((r) => r.isFirst);
    await tester.pumpAndSettle();

    // An old binary .doc can't be read: say so and offer another app, don't crash.
    openViewer(ctx, txt);
    await settle(find.text('Open in another app'));
    expect(find.byType(BlocksViewerPage), findsOneWidget);
  });
}

const _shots = String.fromEnvironment('SHOTS');

Future<void> _shot(WidgetTester tester, String name) async {
  if (_shots.isEmpty) return;
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  final view = tester.binding.renderViews.first;
  final img = await (view.debugLayer! as OffsetLayer).toImage(Offset.zero & (view.size * view.flutterView.devicePixelRatio));
  final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
  await File('$_shots/$name.png').writeAsBytes(bytes!.buffer.asUint8List());
}
