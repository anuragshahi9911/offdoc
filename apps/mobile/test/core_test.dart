import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:offdoc/core/docx.dart';
import 'package:offdoc/core/files.dart';
import 'package:offdoc/tools/pdf_tools.dart';

void main() {
  test('page ranges', () {
    expect(parseRanges('1-3, 5, 8-', 10), [(0, 2), (4, 4), (7, 9)]);
    expect(parseRanges('-2', 5), [(0, 1)]);
    expect(parseRanges('4-2', 5), isNull);
    expect(parseRanges('11', 10), isNull);
    expect(parseRanges('abc', 10), isNull);
    expect(parseRanges('', 10), isNull);
  });

  test('file kinds and sizes', () {
    expect(kindOf('a/B.PDF'), FileKind.pdf);
    expect(kindOf('x.heic'), FileKind.image);
    expect(kindOf('x.docx'), FileKind.word);
    expect(kindOf('x.txt'), FileKind.text);
    expect(kindOf('x.zip'), FileKind.other);
    expect(niceSize(500), '500 B');
    expect(niceSize(1536), '1.5 KB');
    expect(niceSize(5 * 1024 * 1024), '5.0 MB');
  });

  test('text markup to blocks', () {
    final b = textToBlocks('# Title\n- one\n[x] done\n2. two\nplain **bold** text', title: 'Note');
    expect(b.first['heading'], 1);
    expect(b[1]['heading'], 1);
    expect(b[2]['bullet'], '•');
    expect(b[3]['bullet'], '☑');
    expect(b[4]['bullet'], '2.');
    final runs = (b[5]['runs'] as List).cast<Map>();
    expect(runs.map((r) => r['t']).join(), 'plain bold text');
    expect(runs[1]['b'], true);
  });

  test('docx round trip keeps headings, lists, bold and Hindi', () async {
    final dir = await Directory.systemTemp.createTemp('offdoc');
    final path = '${dir.path}/t.docx';
    await writeDocx(path, '# Heading\nHello **world** & <friends>\n- item\nनमस्ते दुनिया', title: 'My doc');
    final doc = await readDocx(path, dir);
    final text = doc.plainText;
    expect(text, contains('My doc'));
    expect(text, contains('Hello world & <friends>'));
    expect(text, contains('नमस्ते दुनिया'));
    expect(doc.blocks.first['heading'], 1);
    expect(doc.blocks[1]['heading'], 1);
    final bold = (doc.blocks[2]['runs'] as List).cast<Map>().firstWhere((r) => r['t'] == 'world');
    expect(bold['b'], true);
    await dir.delete(recursive: true);
  });

  test('old .doc is refused with a clear message', () async {
    final dir = await Directory.systemTemp.createTemp('offdoc');
    final f = File('${dir.path}/old.doc')..writeAsStringSync('x');
    expect(() => readDocx(f.path, dir), throwsA(isA<DocxError>()));
  });
}
