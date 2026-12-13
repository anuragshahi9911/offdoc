// Runs every native engine on the device with real files and checks the results.
// flutter test integration_test/engines_test.dart -d <device>
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:offdoc/core/docx.dart';
import 'package:offdoc/core/files.dart';
import 'package:offdoc/core/native.dart';
import 'package:offdoc/core/platform.dart';
import 'package:offdoc/tools/doc_image_tools.dart';
import 'package:offdoc/tools/pdf_tools.dart';
import 'package:path/path.dart' as p;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart';

final n = Native.instance;

Future<String> makePdf(String dir, String name, int pages, {bool withPhoto = false, String? photo}) async {
  final doc = pw.Document();
  for (var i = 0; i < pages; i++) {
    doc.addPage(pw.Page(
      pageFormat: PdfPageFormat.a4,
      build: (_) => pw.Column(children: [
        pw.Text('$name page ${i + 1}', style: const pw.TextStyle(fontSize: 28)),
        pw.Text('The quick brown fox jumps over the lazy dog.'),
        if (withPhoto && photo != null) pw.Image(pw.MemoryImage(File(photo).readAsBytesSync()), width: 500),
      ]),
    ));
  }
  final out = p.join(dir, '$name.pdf');
  await File(out).writeAsBytes(await doc.save());
  return out;
}

/// A noisy 3000x2000 PNG (hard to compress, like a photo).
Future<String> makeImage(String dir, String name, {int w = 3000, int h = 2000}) async {
  final rec = ui.PictureRecorder();
  final c = Canvas(rec);
  final paint = Paint();
  for (var y = 0; y < h; y += 40) {
    for (var x = 0; x < w; x += 40) {
      paint.color = Color.fromARGB(255, (x * 7 + y * 3) % 256, (x * 13) % 256, (y * 11) % 256);
      c.drawRect(Rect.fromLTWH(x.toDouble(), y.toDouble(), 40, 40), paint);
    }
  }
  final tp = TextPainter(
    text: const TextSpan(text: 'HELLO OFFDOC 2026', style: TextStyle(fontSize: 160, color: Colors.black, backgroundColor: Colors.white)),
    textDirection: TextDirection.ltr,
  )..layout();
  tp.paint(c, const Offset(200, 800));
  final img = await rec.endRecording().toImage(w, h);
  final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
  final out = p.join(dir, '$name.png');
  await File(out).writeAsBytes(bytes!.buffer.asUint8List());
  return out;
}

Future<int> pageCount(String path, {String? password}) async => (await n.info(path, password: password)).pages;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late String a, b, photo, photoPdf;

  setUpAll(() async {
    await Store.init();
    await pdfrxFlutterInitialize();
    dir = await Store.scratch();
    a = await makePdf(dir.path, 'A', 3);
    b = await makePdf(dir.path, 'B', 2);
    photo = await makeImage(dir.path, 'photo');
    final jpg = await n.image(photo, p.join(dir.path, 'photo.jpg'), quality: .95);
    photoPdf = await makePdf(dir.path, 'Photos', 2, withPhoto: true, photo: jpg.out);
  });

  test('merge, organize, split', () async {
    final m = await n.merge([a, b], p.join(dir.path, 'm.pdf'));
    expect(await pageCount(m), 5);
    final o = await n.organize(m, [(4, 90), (0, 0)], p.join(dir.path, 'o.pdf'));
    expect(await pageCount(o), 2);
    final parts = await n.split(m, [(0, 1), (2, 4)], dir.path, 'part');
    expect(parts.length, 2);
    expect(await pageCount(parts[0]), 2);
    expect(await pageCount(parts[1]), 3);
    expect(parseRanges('1-2,4', 5), [(0, 1), (3, 3)]);
  });

  test('protect then unlock', () async {
    final locked = await n.protect(a, 's3cret', p.join(dir.path, 'locked.pdf'));
    final info = await n.info(locked);
    expect(info.locked, isTrue);
    await expectLater(n.text(locked), throwsA(isA<JobFailure>().having((e) => e.code, 'code', 'password')));
    await expectLater(n.text(locked, password: 'nope'), throwsA(isA<JobFailure>().having((e) => e.code, 'code', 'wrongPassword')));
    expect((await n.info(locked, password: 's3cret')).locked, isFalse);
    final open = await n.unlock(locked, 's3cret', p.join(dir.path, 'open.pdf'));
    final oi = await n.info(open);
    expect(oi.locked, isFalse);
    expect(oi.pages, 3);
    expect(await n.text(open), contains('A page 2'));
  });

  test('compress keeps text and shrinks photo PDFs', () async {
    for (final level in ['light', 'medium', 'strong']) {
      final r = await n.compress(photoPdf, level, p.join(dir.path, 'c-$level.pdf'));
      // ignore: avoid_print
      print('compress $level: ${niceSize(r.before)} -> ${niceSize(r.after)}');
      expect(await pageCount(r.out), 2);
      if (level == 'medium') expect(r.after, lessThan(r.before));
      // Only the Apple engine turns pages into pictures at "strong"; Android and Windows keep the text.
      if (level != 'strong' || !Host.isApple) expect(await n.text(r.out), contains('Photos page 1'));
    }
  });

  test('text, images, stamp', () async {
    expect(await n.text(a), contains('quick brown fox'));
    final imgs = await n.toImages(a, dir.path, 'img', dpi: 72);
    expect(imgs.length, 3);
    final info = await n.imageInfo(imgs.first);
    expect(info.width, closeTo(595, 3));
    final png = await n.toImages(a, dir.path, 'png', format: 'png', pages: [1]);
    expect(png.single, endsWith('page 2.png'));
    final s = await n.stamp(a, [
      const PdfOverlay(kind: 'text', text: 'CONFIDENTIAL', size: 48, opacity: .2, angle: -38),
      const PdfOverlay(kind: 'pageNumber', text: 'Page {n} of {total}', y: .95, size: 10),
      PdfOverlay(kind: 'image', imagePath: photo, x: .7, y: .85, w: .3, pages: const [2]),
    ], p.join(dir.path, 's.pdf'));
    expect(await pageCount(s), 3);
    final t = await n.text(s);
    expect(t.replaceAll(RegExp(r'\s'), ''), contains('CONFIDENTIAL')); // rotated text comes out in pieces
    expect(t, contains('Page 3 of 3'));
  });

  test('images: info, resize, convert, target size, strip location', () async {
    final info = await n.imageInfo(photo);
    expect(info.width, 3000);
    expect(info.height, 2000);
    final small = await n.image(photo, p.join(dir.path, 'small.jpg'), quality: .7, maxSide: 1200);
    expect(small.width, 1200);
    expect(small.height, 800);
    final turned = await n.image(photo, p.join(dir.path, 'turned.jpg'), maxSide: 300, rotate: 90);
    expect(turned.width, 200);
    expect(turned.height, 300);
    final pngOut = await n.image(small.out, p.join(dir.path, 'x.png'), format: 'png');
    expect(pngOut.bytes, greaterThan(0));
    // A third format where the platform writes one: HEIC on iPhone and Mac, WEBP on Android (none on Windows).
    final alt = Host.writesHeic ? 'heic' : (Host.writesWebp ? 'webp' : null);
    if (alt != null) {
      final altOut = await n.image(small.out, p.join(dir.path, 'x.$alt'), format: alt);
      expect(altOut.bytes, greaterThan(0));
    }
    final fit = await fitUnder(photo, p.join(dir.path, 'fit.jpg'), 100 * 1024, 'jpg');
    // ignore: avoid_print
    print('target 100 KB -> ${niceSize(fit.bytes)} at ${fit.width}x${fit.height}');
    expect(fit.bytes, lessThanOrEqualTo(100 * 1024));
  });

  test('ocr reads English', () async {
    final text = await n.ocr([photo]);
    expect(text.toUpperCase(), contains('OFFDOC'));
  });

  test('word to pdf and rich text with Hindi', () async {
    final docx = p.join(dir.path, 'w.docx');
    await writeDocx(docx, '# Report\nHello **world**\n- one\n- two\nनमस्ते दुनिया\n\u000C\nSecond page', title: 'Title');
    final doc = await readDocx(docx, dir);
    final pdf = await n.richToPdf(doc.blocks, p.join(dir.path, 'w.pdf'));
    expect(await pageCount(pdf), 2);
    final t = await n.text(pdf);
    expect(t, contains('Hello world'));
    expect(t, contains('Second page'));
    final note = await n.richToPdf(textToBlocks(List.filled(300, 'A long line of note text that wraps.').join('\n')), p.join(dir.path, 'long.pdf'));
    expect(await pageCount(note), greaterThan(3));
  });

  test('images to pdf', () async {
    final j1 = await n.image(photo, p.join(dir.path, 'j1.jpg'), maxSide: 1600);
    final j2 = await n.image(photo, p.join(dir.path, 'j2.jpg'), maxSide: 1600, rotate: 90);
    final out = p.join(dir.path, 'imgs.pdf');
    await jpegsToPdf([j1.out, j2.out], out, page: 'a4', margin: true);
    expect(await pageCount(out), 2);
  });
}
