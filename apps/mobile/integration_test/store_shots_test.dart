// Store screenshots: real screens with realistic files, saved to the SHOTS folder.
// flutter test integration_test/store_shots_test.dart -d <simulator> --dart-define=SHOTS=<folder>
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:offdoc/core/docx.dart';
import 'package:offdoc/core/files.dart';
import 'package:offdoc/core/imaging.dart';
import 'package:offdoc/core/native.dart';
import 'package:offdoc/core/office.dart';
import 'package:offdoc/main.dart';
import 'package:offdoc/tools/registry.dart';
import 'package:offdoc/ui/home.dart';
import 'package:offdoc/ui/notes.dart';
import 'package:offdoc/ui/viewer.dart';
import 'package:path/path.dart' as p;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

const _shots = String.fromEnvironment('SHOTS', defaultValue: '/private/tmp/offdoc-store-shots');

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('store screenshots', (tester) async {
    await Store.init();
    final out = Directory(_shots)..createSync(recursive: true);

    Future<void> pumpFor(int ms) async {
      for (var i = 0; i < ms ~/ 100; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<bool> waitFor(Finder f, {int seconds = 30}) async {
      for (var i = 0; i < seconds * 10 && f.evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      return f.evaluate().isNotEmpty;
    }

    Future<void> shot(String name) async {
      await pumpFor(1500);
      final view = tester.binding.renderViews.first;
      final layer = view.debugLayer! as OffsetLayer;
      final img = await layer.toImage(Offset.zero & (view.size * view.flutterView.devicePixelRatio), pixelRatio: 1);
      final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
      await File(p.join(out.path, '$name.png')).writeAsBytes(bytes!.buffer.asUint8List());
      debugPrint('SHOT $name');
    }

    // Realistic files.
    final dir = await Store.scratch();

    // A photo-heavy PDF, the kind that is too big to email.
    final rnd = math.Random(7);
    final photos = <Uint8List>[];
    for (var k = 0; k < 4; k++) {
      final img = await render(3000, 2250, (c) {
        final r = const Rect.fromLTWH(0, 0, 3000, 2250);
        c.drawRect(r, Paint()..shader = ui.Gradient.linear(Offset.zero, const Offset(3000, 2250), [Color(0xFF8FA9C4 - k * 0x0A0A00), const Color(0xFFE8D9C0), const Color(0xFF6E7F5A)], [0, .55, 1]));
        for (var i = 0; i < 900; i++) {
          c.drawCircle(Offset(rnd.nextDouble() * 3000, rnd.nextDouble() * 2250), 10 + rnd.nextDouble() * 160,
              Paint()..color = Color.fromARGB(40 + rnd.nextInt(120), rnd.nextInt(255), rnd.nextInt(255), rnd.nextInt(255)));
        }
        final pts = Float32List(400000);
        for (var i = 0; i < pts.length; i++) {
          pts[i] = rnd.nextDouble() * (i.isEven ? 3000 : 2250);
        }
        c.drawRawPoints(ui.PointMode.points, pts, Paint()
          ..color = const Color(0x55FFFFFF)
          ..strokeWidth = 3);
      });
      final r = await saveImage(img, p.join(dir.path, 'photo$k.jpg'), quality: .97);
      photos.add(await File(r.out).readAsBytes());
    }
    final report = pw.Document();
    for (var k = 0; k < 8; k++) {
      report.addPage(pw.Page(
          pageFormat: PdfPageFormat.a4,
          build: (_) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
                pw.Text('Flat 4B move-in inspection, room ${k + 1}', style: const pw.TextStyle(fontSize: 18)),
                pw.SizedBox(height: 12),
                pw.Image(pw.MemoryImage(photos[k % 4]), width: 480),
                pw.SizedBox(height: 12),
                pw.Text('Walls, floor and fittings photographed on 3 December. No damage noted.'),
              ])));
    }
    final inspection = p.join(dir.path, 'Move-in inspection.pdf');
    await File(inspection).writeAsBytes(await report.save());

    final statement = p.join(dir.path, 'Bank statement.pdf');
    final st = pw.Document();
    for (var k = 0; k < 3; k++) {
      st.addPage(pw.Page(build: (_) => pw.Column(children: [for (var j = 0; j < 30; j++) pw.Text('03 Dec  UPI payment  Ref 4471${k}0$j   1,250.00')])));
    }
    await File(statement).writeAsBytes(await st.save());
    final locked = await Native.instance.protect(statement, 'pass123', p.join(dir.path, 'November statement.pdf'));

    final docx = p.join(dir.path, 'Lease agreement.docx');
    await writeDocx(
        docx,
        '# Lease agreement\n'
        'This agreement is made on **3 December 2026** between the owner of Flat 4B, Rosewood Apartments, and the tenant named below.\n'
        '## Rent and deposit\n'
        'Rent is **due on the 1st** of each month, paid by bank transfer.\n'
        '- Monthly rent: 28,000\n'
        '- Security deposit: two months\' rent\n'
        '- Maintenance: included\n'
        '## Notice\n'
        'Either side may end this lease with **30 days** written notice. The deposit is returned within 15 days of handover.\n'
        '## Repairs\n'
        'The owner handles structural repairs and appliances supplied with the flat. The tenant keeps the flat clean and reports damage promptly.\n'
        '## Keys\n'
        'Two sets of keys and one parking card are handed over on the start date.',
        title: 'Flat 4B');
    final xlsx = p.join(dir.path, 'Household budget.xlsx');
    await writeXlsx(xlsx, [
      Sheet('December', [
        ['Item', 'Budget', 'Spent', 'Left'],
        ['Rent', '28,000', '28,000', '0'],
        ['Groceries', '9,000', '7,420', '1,580'],
        ['Electricity', '2,400', '2,115', '285'],
        ['Internet', '999', '999', '0'],
        ['Phone', '599', '599', '0'],
        ['Fuel', '4,000', '3,260', '740'],
        ['School fees', '6,500', '6,500', '0'],
        ['Medicines', '1,500', '840', '660'],
        ['Eating out', '3,000', '3,450', '-450'],
        ['Gym', '1,200', '1,200', '0'],
        ['Gifts', '2,000', '1,150', '850'],
        ['Insurance', '3,100', '3,100', '0'],
        ['Savings', '15,000', '15,000', '0'],
        ['Cleaning help', '3,500', '3,500', '0'],
        ['Water', '450', '450', '0'],
        ['Books', '800', '610', '190'],
        ['Repairs', '1,500', '0', '1,500'],
        ['Travel', '5,000', '4,200', '800'],
        ['Total', '88,548', '78,394', '10,154'],
      ]),
      Sheet('November', [
        ['Item', 'Budget', 'Spent', 'Left'],
        ['Rent', '28,000', '28,000', '0'],
      ]),
      Sheet('Receipts', [
        ['Paid', 'yes'],
      ]),
    ]);

    await NotesStore.instance.load();
    if (NotesStore.instance.notes.isEmpty) {
      await NotesStore.instance.create(title: 'Tax papers for March', body: '[x] Form 16 from employer\n[ ] Rent receipts, Apr to Mar\n[ ] Health insurance premium\n[ ] Donation receipts');
      await NotesStore.instance.create(title: 'Flat paperwork', body: 'Lease signed on 3 Dec. Deposit receipt is in Files. Inspection photos sent to the owner.');
      await NotesStore.instance.create(title: 'Passport renewal', body: '[ ] Two photos 35×45\n[x] Old passport\n[ ] Address proof');
    }

    await tester.pumpWidget(const OffDocApp());
    await tester.pumpAndSettle();
    final ctx = tester.element(find.byType(HomeShell));
    final nav = Navigator.of(ctx);
    Future<void> home() async {
      nav.popUntil((r) => r.isFirst);
      await tester.pumpAndSettle();
    }

    await shot('01-home');
    final scroll = find.byType(Scrollable).first;
    for (var i = 1; i <= 5; i++) {
      await tester.drag(scroll, const Offset(0, -900));
      await shot('02-families-$i');
    }
    await tester.drag(scroll, const Offset(0, 9000));
    await tester.pumpAndSettle();

    // A locked PDF arrives: Remove password comes first.
    showInbox(ctx, [locked]);
    await waitFor(find.text('This PDF needs a password to open.'));
    await shot('03-inbox-locked');
    nav.pop();
    await tester.pumpAndSettle();

    // Remove password, end to end.
    openTool(ctx, toolById('unlock'), [locked]);
    if (await waitFor(find.byType(AlertDialog), seconds: 10)) {
      await shot('04-unlock-ask');
      await tester.enterText(find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)), 'pass123');
      await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.byType(FilledButton)));
      await pumpFor(800);
    }
    await shot('05-unlock-tool');
    await tester.tap(find.byType(FilledButton).last);
    await waitFor(find.text('Share'));
    await shot('06-unlock-result');
    await home();

    // Compress the photo-heavy PDF.
    openTool(ctx, toolById('compress'), [inspection]);
    await pumpFor(1500);
    await shot('07-compress-tool');
    await tester.tap(find.byType(FilledButton).last);
    await waitFor(find.text('Share'), seconds: 90);
    await shot('08-compress-result');
    await home();

    // Office files in OffDoc's own viewers.
    openViewer(ctx, docx);
    await waitFor(find.textContaining('Lease agreement', findRichText: true));
    await shot('09-viewer-word');
    await home();
    openViewer(ctx, xlsx);
    await waitFor(find.text('Groceries'));
    await shot('10-viewer-sheet');
    await home();
    openViewer(ctx, inspection);
    await pumpFor(3000);
    await shot('11-viewer-pdf');
    await home();

    await tester.tap(find.text('Notes'));
    await shot('12-notes');
    await tester.tap(find.text('Files'));
    await shot('13-files');
    await tester.tap(find.text('Tools'));
    await shot('14-home-after');
    debugPrint('SHOTS ${out.path}');
  });
}
