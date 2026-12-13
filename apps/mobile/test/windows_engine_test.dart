// The Windows engine's Dart half (lib/core/windows_engine.dart) runs anywhere: check its layout here.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:offdoc/core/docx.dart';
import 'package:offdoc/core/windows_engine.dart';

void main() {
  test('rich text to PDF lays out headings, lists, page breaks and long text', () async {
    final dir = await Directory.systemTemp.createTemp('offdoc');
    addTearDown(() => dir.delete(recursive: true));
    final blocks = [
      ...textToBlocks('# Report\nHello **world**\n- one\n- two'),
      {'type': 'rule'},
      {'type': 'pagebreak'},
      ...textToBlocks(List.filled(300, 'A long line of note text that wraps.').join('\n')),
    ];
    final out = await WindowsEngine.richToPdf(blocks, '${dir.path}/r.pdf');
    final bytes = await File(out).readAsBytes();
    expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
    // More than three pages: one before the break, the long note after it.
    final pages = RegExp(r'/Type\s*/Page[^s]').allMatches(String.fromCharCodes(bytes)).length;
    expect(pages, greaterThan(3));
  });
}
