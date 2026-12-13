// The second wave of tools, on a real device: every new engine with real files.
// flutter test integration_test/more_engines_test.dart -d <device>
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:offdoc/core/compare.dart';
import 'package:offdoc/core/files.dart';
import 'package:offdoc/core/imaging.dart';
import 'package:offdoc/core/platform.dart';
import 'package:offdoc/core/native.dart';
import 'package:offdoc/core/office.dart';
import 'package:offdoc/tools/pdf_tools.dart';
import 'package:path/path.dart' as p;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

final n = Native.instance;

Future<String> textPdf(String dir, String name, List<String> pages) async {
  final doc = pw.Document();
  for (final t in pages) {
    doc.addPage(pw.Page(pageFormat: PdfPageFormat.a4, build: (_) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          for (final line in t.split('\n')) pw.Text(line, style: const pw.TextStyle(fontSize: 18)),
        ])));
  }
  final out = p.join(dir, '$name.pdf');
  await File(out).writeAsBytes(await doc.save());
  return out;
}

Future<String> formPdf(String dir) async {
  final doc = pw.Document();
  doc.addPage(pw.Page(build: (_) => pw.Column(children: [
        pw.Text('Application'),
        pw.SizedBox(height: 20),
        pw.TextField(name: 'fullname', width: 300, height: 24),
        pw.SizedBox(height: 20),
        pw.Checkbox(name: 'agree', value: false),
      ])));
  final out = p.join(dir, 'form.pdf');
  await File(out).writeAsBytes(await doc.save());
  return out;
}

Future<String> savePng(ui.Image img, String dir, String name) async => (await saveImage(img, p.join(dir, '$name.png'), format: 'png')).out;

Future<ui.Image> canvasImage(int w, int h, void Function(Canvas c) paint) => render(w, h, paint);

/// Engines for tools this platform hides (lib/core/platform.dart) aren't there to test.
Object _hidden(String tool) => Host.available(tool) ? false : 'not on this platform: ${Host.hiddenTools[tool]}';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late String a, photo;

  setUpAll(() async {
    await Store.init();
    dir = await Store.scratch();
    a = await textPdf(dir.path, 'A', ['Alpha page one\nThe secret code is 4711\nInvoice total 1200', 'Beta page two\nThe secret code is 4711']);
    final img = await canvasImage(1600, 1000, (c) {
      c.drawRect(const Rect.fromLTWH(0, 0, 1600, 1000), Paint()..color = const Color(0xFFFFFFFF));
      for (var i = 0; i < 40; i++) {
        c.drawCircle(Offset(40.0 * i, 500 + 200 * (i.isEven ? 1 : -1)), 60, Paint()..color = Color(0xFF000000 | (i * 0x061A2B) & 0xFFFFFF));
      }
      final tp = TextPainter(text: const TextSpan(text: 'SCANNED INVOICE 2026', style: TextStyle(fontSize: 110, color: Color(0xFF000000), backgroundColor: Color(0xFFFFFFFF))), textDirection: TextDirection.ltr)..layout();
      tp.paint(c, const Offset(60, 120));
    });
    photo = (await saveImage(img, p.join(dir.path, 'photo.jpg'), quality: .92)).out;
  });

  test('crop, rotate-style organize, repair, metadata', () async {
    final c = await n.crop(a, {'l': .1, 't': .1, 'r': .1, 'b': .1}, p.join(dir.path, 'c.pdf'));
    expect((await n.info(c)).pages, 2);
    expect(await n.text(c), contains('secret code'));
    final r = await n.repair(a, p.join(dir.path, 'r.pdf'));
    expect((await n.info(r)).pages, 2);
    final m = await n.setMetadata(a, {'title': 'Quarterly', 'author': 'OffDoc Test'}, p.join(dir.path, 'm.pdf'));
    final meta = await n.metadata(m);
    expect(meta['title'], 'Quarterly');
    expect(meta['author'], 'OffDoc Test');
    final wiped = await n.setMetadata(m, {}, p.join(dir.path, 'w.pdf'));
    expect((await n.metadata(wiped))['author'], anyOf('', isNull));
  });

  test('redact removes the words for real', () async {
    final r = await n.redact(a, p.join(dir.path, 'red.pdf'), terms: ['4711'], boxes: [
      {'page': 0, 'x': .1, 'y': .5, 'w': .3, 'h': .05},
    ]);
    expect(r.found, 2);
    expect(r.pages, 2);
    expect(await n.text(r.out), isNot(contains('4711')));
    await expectLater(n.redact(a, p.join(dir.path, 'none.pdf'), terms: ['zzzz-not-here']), throwsA(isA<JobFailure>()));
  }, skip: _hidden('redact'));

  test('forms: read, fill, flatten', () async {
    final f = await formPdf(dir.path);
    final fields = await n.formFields(f);
    // ignore: avoid_print
    print('fields: ${fields.map((x) => '${x.name}:${x.type}').join(', ')}');
    expect(fields.length, greaterThanOrEqualTo(2));
    final text = fields.firstWhere((x) => x.type == 'text');
    final check = fields.firstWhere((x) => x.type == 'check');
    final filled = await n.fillForm(f, {text.id: 'Asha Verma', check.id: 'true'}, p.join(dir.path, 'filled.pdf'));
    final again = await n.formFields(filled);
    expect(again.firstWhere((x) => x.type == 'text').value, 'Asha Verma');
    expect(again.firstWhere((x) => x.type == 'check').value, 'true');
    final flat = await n.fillForm(f, {text.id: 'Asha Verma'}, p.join(dir.path, 'flat.pdf'), flatten: true);
    expect(await n.text(flat), contains('Asha Verma'));
    final flat2 = await n.flatten(filled, p.join(dir.path, 'flat2.pdf'));
    expect((await n.info(flat2)).pages, 1);
  }, skip: _hidden('fillform'));

  test('scanned PDF becomes searchable', () async {
    final scanned = p.join(dir.path, 'scanned.pdf');
    await jpegsToPdf([photo], scanned, page: 'fit');
    expect((await n.text(scanned)).trim(), isEmpty);
    final out = p.join(dir.path, 'searchable.pdf');
    final read = await n.ocrPdf(scanned, out);
    expect(read, 1);
    expect((await n.text(out)).toUpperCase().replaceAll(' ', ''), contains('INVOICE'));
  }, skip: _hidden('ocrpdf'));

  test('pictures come out of a PDF', () async {
    final withPic = p.join(dir.path, 'pic.pdf');
    await jpegsToPdf([photo], withPic, page: 'a4');
    final imgs = await n.extractImages(withPic, dir.path, 'x');
    expect(imgs, isNotEmpty);
    final info = await n.imageInfo(imgs.first);
    expect(info.width, 1600);
  });

  test('office: excel and powerpoint both ways', () async {
    final rows = textToRows('Item  Qty  Price\nPen  2  10.50\nBook  1  250');
    expect(rows[1], ['Pen', '2', '10.50']);
    final x = p.join(dir.path, 't.xlsx');
    await writeXlsx(x, [Sheet('Bill', rows)]);
    final back = readSpreadsheet(x);
    expect(back.single.name, 'Bill');
    expect(back.single.rows[2], ['Book', '1', '250']);
    final pdf = p.join(dir.path, 't.pdf');
    await sheetsToPdf(back, pdf);
    expect(await n.text(pdf), contains('Book'));
    final csv = File(p.join(dir.path, 't.csv'))..writeAsStringSync('a,b\n"x, y",2\n');
    expect(readSpreadsheet(csv.path).single.rows[1], ['x, y', '2']);
    final pngs = await n.toImages(a, dir.path, 'slide', dpi: 72);
    final pics = [for (final f in pngs) (file: f, width: 595, height: 842)];
    final pptx = p.join(dir.path, 't.pptx');
    await writePptx(pptx, pics);
    final blocks = await readPptx(pptx, dir);
    expect(blocks.where((b) => b['type'] == 'img').length, 2);
  });

  test('compare finds the changed lines', () async {
    final d = await diffLines('one\ntwo\nthree', 'one\n2\nthree\nfour');
    expect(d.where((x) => x.op == DiffOp.removed).map((x) => x.text), ['two']);
    expect(d.where((x) => x.op == DiffOp.added).map((x) => x.text), ['2', 'four']);
  });

  test('image canvas tools', () async {
    final src = await loadUpright(photo);
    expect(src.width, 1600);
    final adjusted = await adjust(src, adjustMatrix(brightness: .2, saturation: 0), turns: 1, flipH: true);
    expect(adjusted.width, 1000);
    final hidden = await hideRegions(src, [const Rect.fromLTWH(.1, .1, .3, .3)], 'pixelate');
    expect(hidden.width, 1600);
    final blurred = await hideRegions(src, [const Rect.fromLTWH(.5, .5, .2, .2)], 'blur');
    expect(blurred.height, 1000);
    final texted = await textOn(src, '© OffDoc', position: 'tile');
    expect(texted.width, 1600);
    final framed = await frame(src, border: .05, radius: .1);
    expect(framed.width, 1700);
    final joined = await join([src, src], vertical: true);
    expect(joined.height, 2000);
    final grid = await collage([src, src, src, src]);
    expect(grid.width, 2400);
    final pieces = await splitGrid(src, 1, 3);
    expect(pieces.length, 3);
    final colors = await palette(src);
    expect(colors, isNotEmpty);
    final saved = await saveImage(framed, p.join(dir.path, 'framed.jpg'), dpi: 300);
    expect(saved.bytes, greaterThan(1000));
    final gif = p.join(dir.path, 'a.gif');
    await makeGif([src, adjusted], gif, maxSide: 200);
    expect(File(gif).lengthSync(), greaterThan(500));
  });

  test('signature cleaner makes transparent ink', () async {
    final paper = await canvasImage(1200, 600, (c) {
      c.drawRect(const Rect.fromLTWH(0, 0, 1200, 600), Paint()..color = const Color(0xFFF2EFE8));
      c.drawPath(Path()..moveTo(200, 400)..cubicTo(400, 100, 700, 500, 1000, 200), Paint()..color = const Color(0xFF1A1A40)..strokeWidth = 14..style = PaintingStyle.stroke);
    });
    final clean = await cleanSignature(paper);
    expect(clean.width, lessThan(1000));
    final data = (await clean.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer.asUint8List();
    expect(data[3], 0); // corner is see-through
  });

  test('QR made here is read back', () async {
    final qr = await qrImage('https://www.slothtechsolutions.com/offdoc', module: 12);
    final file = await savePng(qr, dir.path, 'qr');
    final codes = await n.barcodes(file);
    expect(codes.single.value, 'https://www.slothtechsolutions.com/offdoc');
  }, skip: _hidden('qrread'));

  test('form photo: exact pixels and DPI', () async {
    final r = await n.image(photo, p.join(dir.path, 'passport.jpg'), width: 413, height: 531, dpi: 300, quality: .9);
    expect(r.width, 413);
    expect(r.height, 531);
    final meta = await n.imageMeta(r.out);
    // ignore: avoid_print
    print('passport meta: $meta');
    expect(meta['DPI'], anyOf('300', '300/1', '300.0'));
  });

  test('background removal (where the phone supports it)', () async {
    try {
      final r = await n.removeBackground(photo, p.join(dir.path, 'cut.png'), crop: true);
      expect(r.bytes, greaterThan(0));
      // ignore: avoid_print
      print('cutout ${r.width}x${r.height}');
    } on JobFailure catch (e) {
      // Simulators and phones without the model say so; that message is what users see.
      // ignore: avoid_print
      print('background removal not available here: ${e.message}');
      expect(e.message, isNotEmpty);
    }
  }, skip: _hidden('removebg'));
}
