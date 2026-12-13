// Runs every tool end to end through its real screen, the way a person would: open it with sample
// files, fill in what the screen needs, tap the main button, and wait for the result.
// Saves a screenshot of each tool's screen and of its result, and prints one line per tool:
//   VET <id> PASS|FAIL <ms> <outputs> <note>
// flutter test integration_test/vet_test.dart -d <device>
// Screenshots: <app documents>/vet (on Android: adb exec-out run-as com.slothtech.offdoc ...).
import 'dart:io';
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
import 'package:offdoc/core/settings.dart';
import 'package:offdoc/main.dart';
import 'package:offdoc/tools/registry.dart';
import 'package:offdoc/ui/rect_picker.dart';
import 'package:offdoc/ui/tool_page.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart' as pdfl;
import 'package:pdf/widgets.dart' as pw;

const _only = String.fromEnvironment('ONLY'); // comma-separated tool ids, to rerun a few

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('vet every tool', (tester) async {
    await Store.init();
    // --dart-define=THEME=dark runs everything in the dark theme.
    AppSettings.instance.themeMode.value = const String.fromEnvironment('THEME') == 'dark' ? ThemeMode.dark : ThemeMode.light;
    final shots = Directory(p.join((await getApplicationDocumentsDirectory()).path, 'vet'));
    if (shots.existsSync()) shots.deleteSync(recursive: true);
    shots.createSync(recursive: true);

    Future<void> settle([int frames = 15]) async {
      for (var i = 0; i < frames; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    Future<void> shot(String name) async {
      await settle(6);
      final view = tester.binding.renderViews.first;
      final layer = view.debugLayer! as OffsetLayer;
      final img = await layer.toImage(Offset.zero & (view.size * view.flutterView.devicePixelRatio), pixelRatio: 1);
      final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
      await File(p.join(shots.path, '$name.png')).writeAsBytes(bytes!.buffer.asUint8List());
    }

    // ---------- Sample files: realistic enough to exercise each engine ----------
    final dir = await Store.scratch();
    final photo = await render(1600, 1200, (c) {
      c.drawRect(const Rect.fromLTWH(0, 0, 1600, 1200), Paint()..shader = ui.Gradient.linear(Offset.zero, const Offset(1600, 1200), [const Color(0xFF2E6FB0), const Color(0xFFF2B33D)]));
      c.drawCircle(const Offset(800, 560), 300, Paint()..color = const Color(0xFFE85D3A));
      c.drawRect(const Rect.fromLTWH(200, 900, 1200, 160), Paint()..color = const Color(0xFF1F3B2D));
    });
    final jpg = (await saveImage(photo, p.join(dir.path, 'Holiday photo.jpg'))).out;
    final jpg2 = (await saveImage(photo, p.join(dir.path, 'Holiday photo 2.jpg'), quality: .8)).out;
    final png = (await saveImage(photo, p.join(dir.path, 'Poster.png'), format: 'png')).out;

    Future<ui.Image> textImage(List<String> lines, {double size = 44, Color ink = const Color(0xFF111111)}) => render(1400, 140 + lines.length * (size * 1.6).round(), (c) {
          c.drawRect(Rect.fromLTWH(0, 0, 1400, 2000), Paint()..color = const Color(0xFFFFFFFF));
          for (final (i, l) in lines.indexed) {
            final b = ui.ParagraphBuilder(ui.ParagraphStyle(fontSize: size))
              ..pushStyle(ui.TextStyle(color: ink, fontSize: size))
              ..addText(l);
            final para = b.build()..layout(const ui.ParagraphConstraints(width: 1300));
            c.drawParagraph(para, Offset(60, 70 + i * size * 1.6));
          }
        });
    final textJpg = (await saveImage(await textImage(['Invoice number 4821', 'Total due: 12,450 rupees', 'Pay before 31 December']), p.join(dir.path, 'Receipt.jpg'))).out;
    final sigJpg = (await saveImage(
      await render(1200, 500, (c) {
        c.drawRect(const Rect.fromLTWH(0, 0, 1200, 500), Paint()..color = const Color(0xFFEDE6D8));
        final path = Path()
          ..moveTo(150, 330)
          ..cubicTo(260, 120, 360, 420, 470, 250)
          ..cubicTo(560, 120, 640, 380, 760, 260)
          ..cubicTo(860, 170, 950, 330, 1060, 240);
        c.drawPath(path, Paint()
          ..color = const Color(0xFF1B2A6B)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 10
          ..strokeCap = StrokeCap.round);
      }),
      p.join(dir.path, 'Signature on paper.jpg'),
    ))
        .out;
    final qrPng = (await saveImage(await qrImage('https://www.slothtechsolutions.com/offdoc/'), p.join(dir.path, 'QR code.png'), format: 'png')).out;

    final photoBytes = await File(jpg).readAsBytes();
    pw.Document report() {
      final d = pw.Document(title: 'Quarterly report', author: 'Sample Author');
      for (var i = 0; i < 4; i++) {
        d.addPage(pw.Page(
          build: (_) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            pw.Text('Quarterly report, page ${i + 1}', style: pw.TextStyle(fontSize: 22, fontWeight: pw.FontWeight.bold)),
            pw.SizedBox(height: 10),
            pw.Text('Customer: Ravi Kumar. Phone 98765 43210. Account 1234-5678.'),
            for (var j = 0; j < 12; j++) pw.Text('Line $j: revenue grew in every region this quarter, led by online orders.'),
            if (i == 0) pw.Image(pw.MemoryImage(photoBytes), width: 300),
          ]),
        ));
      }
      return d;
    }

    final pdf = p.join(dir.path, 'Quarterly report.pdf');
    await File(pdf).writeAsBytes(await report().save());
    final pdf2 = p.join(dir.path, 'Lease agreement.pdf');
    final lease = pw.Document()..addPage(pw.Page(build: (_) => pw.Column(children: [pw.Text('Lease agreement', style: const pw.TextStyle(fontSize: 22)), pw.Text('Rent is due on the 1st. Deposit: two months.')])));
    await File(pdf2).writeAsBytes(await lease.save());
    final locked = await Native.instance.protect(pdf2, 'secret12', p.join(dir.path, 'Bank statement.pdf'));
    final form = p.join(dir.path, 'Application form.pdf');
    final formDoc = pw.Document()
      ..addPage(pw.Page(
        build: (_) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.Text('Application form', style: const pw.TextStyle(fontSize: 22)),
          pw.SizedBox(height: 20),
          pw.Text('Full name'),
          pw.TextField(name: 'full_name', width: 300, height: 24, defaultValue: ''),
          pw.SizedBox(height: 12),
          pw.Text('City'),
          pw.TextField(name: 'city', width: 300, height: 24, defaultValue: ''),
        ]),
      ));
    await File(form).writeAsBytes(await formDoc.save());
    final scanned = p.join(dir.path, 'Scanned letter.pdf');
    final letterImg = await File(textJpg).readAsBytes();
    final scanDoc = pw.Document()..addPage(pw.Page(pageFormat: pdfl.PdfPageFormat.a4, build: (_) => pw.Image(pw.MemoryImage(letterImg))));
    await File(scanned).writeAsBytes(await scanDoc.save());

    final docx = p.join(dir.path, 'Cover letter.docx');
    await writeDocx(docx, '# Cover letter\nDear hiring manager,\n\nI am applying for the **analyst** role.\n- Five years of experience\n- Fluent in Hindi and English\n\nनमस्ते, धन्यवाद।');
    final xlsx = p.join(dir.path, 'Household budget.xlsx');
    await writeXlsx(xlsx, [
      Sheet('December', [
        ['Item', 'Budget', 'Spent'],
        ['Rent', '28000', '28000'],
        ['Groceries', '9000', '7420'],
        ['Electricity', '2400', '2115'],
      ]),
      Sheet('Receipts', [
        ['Shop', 'Amount'],
        ['Grocer', '1200'],
      ]),
    ]);
    final pptx = p.join(dir.path, 'Trip slides.pptx');
    await writePptx(pptx, [(file: jpg, width: 1600, height: 1200), (file: jpg2, width: 1600, height: 1200)]);
    final txt = p.join(dir.path, 'Notes.txt');
    await File(txt).writeAsString('Shopping list\n\nMilk, eggs, bread\nCall the plumber on Monday\nनमस्ते');
    final sigStore = File(p.join((await getApplicationSupportDirectory()).path, 'signature.png'));
    await File(sigJpg).copy(sigStore.path.replaceAll('.png', '.jpg'));
    await saveImage(
      await render(900, 300, (c) {
        final path = Path()
          ..moveTo(40, 220)
          ..cubicTo(200, 20, 300, 280, 450, 120)
          ..cubicTo(600, 20, 700, 260, 860, 140);
        c.drawPath(path, Paint()
          ..color = const Color(0xFF1B2A6B)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 8);
      }),
      sigStore.path,
      format: 'png',
    );

    final inputs = <String, List<String>>{
      'merge': [pdf, pdf2],
      'compare': [pdf, pdf2],
      'unlock': [locked],
      'fillform': [form],
      'flatten': [form],
      'ocrpdf': [scanned],
      'img2pdf': [jpg, jpg2],
      'join': [jpg, jpg2],
      'collage': [jpg, jpg2, png],
      'gif': [jpg, jpg2, png],
      'signature': [sigJpg],
      'ocr': [textJpg],
      'qrread': [qrPng],
      'convert': [png],
    };
    List<String> filesFor(ToolDef t) =>
        inputs[t.id] ??
        switch (t.accept) {
          Accept.pdf => [pdf],
          Accept.image => [jpg],
          Accept.word => [docx],
          Accept.sheet => [xlsx],
          Accept.slides => [pptx],
          Accept.text => [txt],
          _ => <String>[],
        };

    // ---------- Run ----------
    await tester.pumpWidget(const OffDocApp());
    await settle(20);
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    final only = _only.isEmpty ? null : _only.split(',').toSet();
    final summary = <String>[];

    Future<void> typeInto(Finder f, String text) async {
      await tester.tap(f);
      await settle(3);
      await tester.enterText(f, text);
      await settle(3);
    }

    // Answers a password prompt if one is showing.
    Future<bool> answerPassword() async {
      final dialog = find.byType(AlertDialog);
      if (dialog.evaluate().isEmpty) return false;
      final field = find.descendant(of: dialog, matching: find.byType(TextField));
      if (field.evaluate().isEmpty) return false;
      await tester.enterText(field.first, 'secret12');
      await tester.tap(find.descendant(of: dialog, matching: find.byType(FilledButton)).last);
      await settle(10);
      return true;
    }

    // Per-tool steps before the main button, on the tool's own screen.
    Future<void> prepare(ToolDef t) async {
      switch (t.id) {
        case 'redact':
          await typeInto(find.byType(TextField).first, 'Ravi Kumar, 98765 43210');
        case 'fillform':
          await settle(20);
          final fields = find.byType(TextField);
          if (fields.evaluate().isNotEmpty) await typeInto(fields.first, 'Asha Verma');
        case 'metadata':
          await settle(20);
          final fields = find.byType(TextField);
          if (fields.evaluate().isNotEmpty) await typeInto(fields.first, 'Q4 report (edited)');
        case 'qrmake':
          final fields = find.byType(TextField);
          if (fields.evaluate().isNotEmpty) await typeInto(fields.first, 'https://www.slothtechsolutions.com/offdoc/');
        case 'protect':
          final fields = find.byType(TextField);
          for (final e in fields.evaluate().toList().asMap().entries) {
            if (e.key < 2) await typeInto(fields.at(e.key), 'secret12');
          }
        case 'textimg':
          final fields = find.byType(TextField);
          if (fields.evaluate().isNotEmpty) await typeInto(fields.first, 'Goa, December 2026');
        case 'watermark':
          final fields = find.byType(TextField);
          if (fields.evaluate().isNotEmpty) await typeInto(fields.first, 'CONFIDENTIAL');
        case 'split':
          final fields = find.byType(TextField);
          if (fields.evaluate().isNotEmpty) await typeInto(fields.first, '1-2, 4');
        case 'delete':
          final fields = find.byType(TextField);
          if (fields.evaluate().isNotEmpty) await typeInto(fields.first, '2');
        case 'formphoto':
          // The crop step opens Android's cropper, which a test can't drive; the centre crop runs everything else.
          final sw = find.byType(Switch);
          if (sw.evaluate().isNotEmpty) {
            await tester.ensureVisible(sw.last);
            await settle(3);
            if (tester.widget<Switch>(sw.last).value) await tester.tap(sw.last);
            await settle(5);
            if (tester.widget<Switch>(sw.last).value) throw 'could not turn off the crop step';
          }
        case 'hide':
          await settle(20);
          final page = find.byType(RectPicker);
          if (page.evaluate().isNotEmpty) {
            final c = tester.getCenter(page.first);
            await tester.dragFrom(c - const Offset(80, 50), const Offset(160, 100));
            await settle(5);
          }
      }
      // Put the keyboard away so the main button is reachable.
      FocusManager.instance.primaryFocus?.unfocus();
      await settle(5);
    }

    for (final t in tools) {
      if (only != null && !only.contains(t.id)) continue;
      // These open Android's own screens (camera, image cropper) or need free drawing: checked by hand.
      const byHand = {'scan': 'camera', 'cropimg': 'native cropper', 'editpdf': 'free drawing on the page'};
      if (byHand.containsKey(t.id)) {
        summary.add('VET ${t.id} SKIP 0 - ${byHand[t.id]}; checked by hand');
        continue;
      }
      final files = filesFor(t);
      final sw = Stopwatch()..start();
      String status = 'FAIL', note = '';
      var outs = 0;
      try {
        openTool(nav.context, t, files);
        await settle(25);
        await answerPassword();
        await settle(10);
        await prepare(t);
        await shot('${t.id}-1-screen');
        final buttons = find.byType(FilledButton);
        if (buttons.evaluate().isEmpty) throw 'no main button';
        await tester.ensureVisible(buttons.last);
        await tester.tap(buttons.last, warnIfMissed: false);
        // Wait for the result screen (or a tool's own result screen), a password prompt, or an error message.
        String? error;
        // A tool's own result screen covers the tool page (which then counts as offstage).
        final onToolPage = find.byType(FileToolPage).evaluate().isNotEmpty;
        bool ownScreen() => onToolPage && find.byType(FileToolPage).evaluate().isEmpty && find.byType(ResultPage).evaluate().isEmpty;
        for (var i = 0; i < 600; i++) {
          await tester.pump(const Duration(milliseconds: 100));
          if (find.byType(ResultPage).evaluate().isNotEmpty || ownScreen()) break;
          if (await answerPassword()) continue;
          final snack = find.descendant(of: find.byType(SnackBar), matching: find.byType(Text));
          if (snack.evaluate().isNotEmpty) {
            error = (tester.widget<Text>(snack.first).data ?? '').replaceAll('\n', ' ');
            break;
          }
        }
        await settle(10);
        final ex = tester.takeException();
        if (ex != null) throw 'exception: $ex';
        if (find.byType(ResultPage).evaluate().isEmpty && ownScreen()) {
          status = 'PASS';
          final titles = find.descendant(of: find.byType(AppBar), matching: find.byType(Text)).evaluate().map((e) => (e.widget as Text).data).whereType<String>();
          final heads = find.byType(Text).evaluate().map((e) => (e.widget as Text).data).whereType<String>().take(3);
          note = 'own result screen: ${[...titles, ...heads].take(3).join(' / ')}';
          await shot('${t.id}-2-result');
          throw _Done();
        }
        if (find.byType(ResultPage).evaluate().isEmpty) throw error ?? 'no result within 60 s';
        final r = tester.widget<ResultPage>(find.byType(ResultPage)).result;
        outs = r.files.length;
        for (final f in r.files) {
          final size = File(f).existsSync() ? File(f).lengthSync() : 0;
          if (size == 0) throw 'empty output ${p.basename(f)}';
        }
        if (r.files.isEmpty && (r.text ?? '').trim().isEmpty && r.custom == null && (r.message ?? '').isEmpty) throw 'result has nothing in it';
        note = [
          for (final f in r.files.take(3)) '${p.basename(f)} ${(File(f).lengthSync() / 1024).toStringAsFixed(0)}KB',
          if ((r.text ?? '').isNotEmpty) 'text: ${r.text!.replaceAll('\n', ' ').substring(0, r.text!.length.clamp(0, 60))}',
          if ((r.message ?? '').isNotEmpty) 'msg: ${r.message!.replaceAll('\n', ' ')}',
        ].join(' | ');
        status = 'PASS';
        await shot('${t.id}-2-result');
      } on _Done {
        // passed on the tool's own result screen
      } catch (e) {
        note = '$e'.replaceAll('\n', ' ');
        await shot('${t.id}-2-failed');
        tester.takeException();
      }
      summary.add('VET ${t.id} $status ${sw.elapsedMilliseconds} $outs $note');
      // ignore: avoid_print
      print(summary.last);
      nav.popUntil((r) => r.isFirst);
      ScaffoldMessenger.maybeOf(nav.context)?.clearSnackBars();
      await settle(8);
    }
    // ignore: avoid_print
    print('VET-SUMMARY\n${summary.join('\n')}');
  }, timeout: const Timeout(Duration(minutes: 40)));
}

class _Done implements Exception {}
