import 'dart:isolate';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;
import 'package:xml/xml.dart';

/// A Word document read into simple blocks: paragraphs with styled runs, images and page breaks.
/// The same blocks feed the native PDF renderer (`Native.richToPdf`).
class DocxDocument {
  DocxDocument(this.blocks);
  final List<Map<String, Object?>> blocks;

  String get plainText {
    final out = StringBuffer();
    for (final b in blocks) {
      if (b['type'] == 'p') {
        final bullet = b['bullet'] as String?;
        final runs = (b['runs'] as List).cast<Map<String, Object?>>();
        out.writeln('${bullet != null ? '$bullet ' : ''}${runs.map((r) => r['t']).join()}');
      } else if (b['type'] == 'pagebreak') {
        out.writeln();
      }
    }
    return out.toString().trimRight();
  }
}

class DocxError implements Exception {
  DocxError(this.message);
  final String message;
  @override
  String toString() => message;
}

const _w = 'http://schemas.openxmlformats.org/wordprocessingml/2006/main';
const _r = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships';

/// Reads a .docx file. Images are written into [mediaDir] so the renderer can draw them.
Future<DocxDocument> _readDocx(String path, Directory mediaDir) async {
  final ext = p.extension(path).toLowerCase();
  if (ext == '.doc') {
    throw DocxError('Old .doc files (Word 97-2003) can\'t be read offline. Save it as .docx in Word or Pages first.');
  }
  final Archive zip;
  try {
    zip = ZipDecoder().decodeBytes(await File(path).readAsBytes());
  } catch (_) {
    throw DocxError('This file isn\'t a Word document OffDoc can read.');
  }
  String? read(String name) {
    final f = zip.findFile(name);
    return f == null ? null : utf8.decode(f.content, allowMalformed: true);
  }

  final docXml = read('word/document.xml');
  if (docXml == null) throw DocxError('This file isn\'t a Word document OffDoc can read.');
  final rels = <String, String>{};
  final relXml = read('word/_rels/document.xml.rels');
  if (relXml != null) {
    for (final r in XmlDocument.parse(relXml).findAllElements('Relationship')) {
      rels[r.getAttribute('Id') ?? ''] = r.getAttribute('Target') ?? '';
    }
  }
  final numbering = _Numbering(read('word/numbering.xml'));
  final headingStyles = _headingStyles(read('word/styles.xml'));

  final blocks = <Map<String, Object?>>[];
  final body = XmlDocument.parse(docXml).findAllElements('body', namespaceUri: _w).firstOrNull;
  if (body == null) return DocxDocument(blocks);
  var imageN = 0;

  Future<String?> image(String rid) async {
    final target = rels[rid];
    if (target == null) return null;
    final name = target.startsWith('/') ? target.substring(1) : 'word/${target.replaceFirst('../', '')}';
    final f = zip.findFile(name);
    if (f == null) return null;
    final e = p.extension(name).toLowerCase();
    if (!const {'.png', '.jpg', '.jpeg', '.gif', '.bmp', '.tif', '.tiff', '.webp'}.contains(e)) return null;
    final out = File(p.join(mediaDir.path, 'img${imageN++}$e'));
    await out.writeAsBytes(f.content);
    return out.path;
  }

  Future<void> paragraph(XmlElement para, {String? prefixText}) async {
    final ppr = para.getElement('pPr', namespaceUri: _w);
    final style = ppr?.getElement('pStyle', namespaceUri: _w)?.getAttribute('val', namespaceUri: _w) ?? '';
    var heading = headingStyles[style] ?? 0;
    final jc = ppr?.getElement('jc', namespaceUri: _w)?.getAttribute('val', namespaceUri: _w);
    final align = switch (jc) { 'center' => 'center', 'right' || 'end' => 'right', 'both' => 'justify', _ => 'left' };
    String? bullet;
    var indent = 0;
    final numPr = ppr?.getElement('numPr', namespaceUri: _w);
    if (numPr != null) {
      final numId = numPr.getElement('numId', namespaceUri: _w)?.getAttribute('val', namespaceUri: _w) ?? '';
      indent = int.tryParse(numPr.getElement('ilvl', namespaceUri: _w)?.getAttribute('val', namespaceUri: _w) ?? '0') ?? 0;
      if (numId != '0') bullet = numbering.next(numId, indent);
    }
    final runs = <Map<String, Object?>>[];
    if (prefixText != null) runs.add({'t': prefixText});
    final images = <String>[];
    var pageBreakAfter = false;

    Future<void> run(XmlElement r) async {
      final rpr = r.getElement('rPr', namespaceUri: _w);
      bool on(String tag) {
        final e = rpr?.getElement(tag, namespaceUri: _w);
        if (e == null) return false;
        final v = e.getAttribute('val', namespaceUri: _w);
        return v == null || (v != '0' && v != 'false' && v != 'none');
      }

      final sz = int.tryParse(rpr?.getElement('sz', namespaceUri: _w)?.getAttribute('val', namespaceUri: _w) ?? '');
      final color = rpr?.getElement('color', namespaceUri: _w)?.getAttribute('val', namespaceUri: _w);
      final text = StringBuffer();
      for (final c in r.childElements) {
        switch (c.localName) {
          case 't':
            text.write(c.innerText);
          case 'tab':
            text.write('\t');
          case 'br' || 'cr':
            if (c.getAttribute('type', namespaceUri: _w) == 'page') {
              pageBreakAfter = true;
            } else {
              text.write('\n');
            }
          case 'drawing' || 'pict':
            for (final blip in c.descendantElements.where((e) => e.localName == 'blip' || e.localName == 'imagedata')) {
              final id = blip.getAttribute('embed', namespaceUri: _r) ?? blip.getAttribute('id', namespaceUri: _r);
              if (id != null) {
                final path = await image(id);
                if (path != null) images.add(path);
              }
            }
        }
      }
      if (text.isEmpty) return;
      final m = <String, Object?>{'t': text.toString()};
      if (on('b')) m['b'] = true;
      if (on('i')) m['i'] = true;
      if (on('u')) m['u'] = true;
      if (on('strike')) m['x'] = true;
      if (sz != null && heading == 0) m['s'] = sz / 2;
      if (color != null && color != 'auto' && color.length == 6) {
        final c = int.tryParse(color, radix: 16);
        if (c != null) m['c'] = c;
      }
      runs.add(m);
    }

    for (final c in para.childElements) {
      if (c.localName == 'r') {
        await run(c);
      } else if (c.localName == 'hyperlink' || c.localName == 'ins' || c.localName == 'smartTag' || c.localName == 'fldSimple') {
        for (final r in c.findElements('r', namespaceUri: _w)) {
          await run(r);
        }
      }
    }
    if (heading == 0 && style.toLowerCase() == 'title') heading = 1;
    if (runs.isNotEmpty || images.isEmpty) {
      blocks.add({'type': 'p', 'heading': heading, 'align': align, 'bullet': bullet, 'indent': indent, 'runs': runs});
    }
    for (final i in images) {
      blocks.add({'type': 'img', 'path': i});
    }
    if (pageBreakAfter) blocks.add({'type': 'pagebreak'});
  }

  for (final el in body.childElements) {
    if (el.localName == 'p') {
      await paragraph(el);
    } else if (el.localName == 'tbl') {
      for (final row in el.findElements('tr', namespaceUri: _w)) {
        final cells = <String>[];
        for (final cell in row.findElements('tc', namespaceUri: _w)) {
          cells.add(cell
              .findAllElements('p', namespaceUri: _w)
              .map((pp) => pp.findAllElements('t', namespaceUri: _w).map((t) => t.innerText).join())
              .where((s) => s.isNotEmpty)
              .join(' '));
        }
        blocks.add({
          'type': 'p',
          'runs': [
            {'t': cells.join('   |   ')}
          ],
        });
      }
      blocks.add({'type': 'rule'});
    } else if (el.localName == 'sdt') {
      for (final pp in el.findAllElements('p', namespaceUri: _w)) {
        await paragraph(pp);
      }
    }
  }
  return DocxDocument(blocks);
}

Map<String, int> _headingStyles(String? stylesXml) {
  final out = <String, int>{'Title': 1, 'Heading1': 1, 'Heading2': 2, 'Heading3': 3, 'Subtitle': 3};
  if (stylesXml == null) return out;
  for (final s in XmlDocument.parse(stylesXml).findAllElements('style', namespaceUri: _w)) {
    final id = s.getAttribute('styleId', namespaceUri: _w) ?? '';
    final name = (s.getElement('name', namespaceUri: _w)?.getAttribute('val', namespaceUri: _w) ?? '').toLowerCase();
    final m = RegExp(r'heading\s*(\d)').firstMatch(name);
    if (m != null) out[id] = int.parse(m.group(1)!).clamp(1, 3);
    if (name == 'title') out[id] = 1;
  }
  return out;
}

class _Numbering {
  _Numbering(String? xml) {
    if (xml == null) return;
    final doc = XmlDocument.parse(xml);
    final abstract = <String, Map<int, String>>{};
    for (final a in doc.findAllElements('abstractNum', namespaceUri: _w)) {
      final id = a.getAttribute('abstractNumId', namespaceUri: _w) ?? '';
      final lv = <int, String>{};
      for (final l in a.findElements('lvl', namespaceUri: _w)) {
        final i = int.tryParse(l.getAttribute('ilvl', namespaceUri: _w) ?? '') ?? 0;
        lv[i] = l.getElement('numFmt', namespaceUri: _w)?.getAttribute('val', namespaceUri: _w) ?? 'bullet';
      }
      abstract[id] = lv;
    }
    for (final n in doc.findAllElements('num', namespaceUri: _w)) {
      final id = n.getAttribute('numId', namespaceUri: _w) ?? '';
      final a = n.getElement('abstractNumId', namespaceUri: _w)?.getAttribute('val', namespaceUri: _w) ?? '';
      _formats[id] = abstract[a] ?? const {};
    }
  }
  final _formats = <String, Map<int, String>>{};
  final _counters = <String, List<int>>{};

  String next(String numId, int level) {
    final fmt = _formats[numId]?[level] ?? 'bullet';
    final c = _counters.putIfAbsent(numId, () => List.filled(9, 0));
    final l = level.clamp(0, 8);
    c[l]++;
    for (var i = l + 1; i < 9; i++) {
      c[i] = 0;
    }
    final n = c[l];
    return switch (fmt) {
      'decimal' => '$n.',
      'lowerLetter' => '${String.fromCharCode(96 + ((n - 1) % 26) + 1)}.',
      'upperLetter' => '${String.fromCharCode(64 + ((n - 1) % 26) + 1)}.',
      'lowerRoman' => '${_roman(n).toLowerCase()}.',
      'upperRoman' => '${_roman(n)}.',
      'none' => '',
      _ => level == 0 ? '•' : (level == 1 ? '◦' : '▪'),
    };
  }

  static String _roman(int n) {
    const v = [1000, 900, 500, 400, 100, 90, 50, 40, 10, 9, 5, 4, 1];
    const s = ['M', 'CM', 'D', 'CD', 'C', 'XC', 'L', 'XL', 'X', 'IX', 'V', 'IV', 'I'];
    final b = StringBuffer();
    for (var i = 0; i < v.length; i++) {
      while (n >= v[i]) {
        b.write(s[i]);
        n -= v[i];
      }
    }
    return b.toString();
  }
}

/// Plain or lightly marked-up text ("# Heading", "## Sub", "- item", "1. item", "**bold**")
/// to render blocks.
List<Map<String, Object?>> textToBlocks(String text, {String? title}) {
  final blocks = <Map<String, Object?>>[];
  if (title != null && title.trim().isNotEmpty) {
    blocks.add({'type': 'p', 'heading': 1, 'runs': [{'t': title.trim()}]});
  }
  for (final raw in const LineSplitter().convert(text)) {
    if (raw.trim() == '\f' || raw.contains('\u000C')) {
      blocks.add({'type': 'pagebreak'});
      continue;
    }
    var line = raw;
    var heading = 0;
    String? bullet;
    final h = RegExp(r'^(#{1,3})\s+').firstMatch(line);
    if (h != null) {
      heading = h.group(1)!.length;
      line = line.substring(h.end);
    } else if (RegExp(r'^\s*[-*•]\s+').hasMatch(line)) {
      bullet = '•';
      line = line.replaceFirst(RegExp(r'^\s*[-*•]\s+'), '');
    } else if (RegExp(r'^\s*\[( |x|X)\]\s+').hasMatch(line)) {
      bullet = RegExp(r'^\s*\[(x|X)\]').hasMatch(line) ? '☑' : '☐';
      line = line.replaceFirst(RegExp(r'^\s*\[( |x|X)\]\s+'), '');
    } else {
      final n = RegExp(r'^\s*(\d+)[.)]\s+').firstMatch(line);
      if (n != null) {
        bullet = '${n.group(1)}.';
        line = line.substring(n.end);
      }
    }
    final runs = <Map<String, Object?>>[];
    var bold = false;
    for (final part in line.split('**')) {
      if (part.isNotEmpty) runs.add({'t': part, if (bold) 'b': true});
      bold = !bold;
    }
    blocks.add({'type': 'p', 'heading': heading, 'bullet': bullet, 'runs': runs});
  }
  return blocks;
}

String _esc(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F]'), '');

/// Writes a clean .docx from text (same light markup as [textToBlocks]).
Future<void> _writeDocx(String path, String text, {String? title}) async {
  final body = StringBuffer();
  void para(String t, {String? style, bool bold = false}) {
    body.write('<w:p>');
    if (style != null) body.write('<w:pPr><w:pStyle w:val="$style"/></w:pPr>');
    var b = false;
    for (final part in t.split('**')) {
      if (part.isNotEmpty) {
        body.write('<w:r>');
        if (b || bold) body.write('<w:rPr><w:b/></w:rPr>');
        final lines = part.split('\t');
        for (var i = 0; i < lines.length; i++) {
          if (i > 0) body.write('<w:tab/>');
          body.write('<w:t xml:space="preserve">${_esc(lines[i])}</w:t>');
        }
        body.write('</w:r>');
      }
      b = !b;
    }
    body.write('</w:p>');
  }

  if (title != null && title.trim().isNotEmpty) para(title.trim(), style: 'Title');
  for (final raw in const LineSplitter().convert(text)) {
    if (raw.contains('\u000C')) {
      body.write('<w:p><w:r><w:br w:type="page"/></w:r></w:p>');
      final rest = raw.replaceAll('\u000C', '').trim();
      if (rest.isNotEmpty) para(rest);
      continue;
    }
    final h = RegExp(r'^(#{1,3})\s+').firstMatch(raw);
    if (h != null) {
      para(raw.substring(h.end), style: 'Heading${h.group(1)!.length}');
    } else if (RegExp(r'^\s*[-*•]\s+').hasMatch(raw)) {
      para('•\t${raw.replaceFirst(RegExp(r'^\s*[-*•]\s+'), '')}', style: 'ListParagraph');
    } else {
      para(raw);
    }
  }

  const contentTypes = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
      '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
      '<Default Extension="xml" ContentType="application/xml"/>'
      '<Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>'
      '<Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/>'
      '</Types>';
  const rootRels = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>'
      '</Relationships>';
  const docRels = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>'
      '</Relationships>';
  String style(String id, String name, int sz, {bool bold = false, int after = 120, int before = 0}) =>
      '<w:style w:type="paragraph" w:styleId="$id"><w:name w:val="$name"/><w:basedOn w:val="Normal"/><w:qFormat/>'
      '<w:pPr><w:spacing w:before="$before" w:after="$after"/>${id == 'ListParagraph' ? '<w:ind w:left="360" w:hanging="360"/>' : ''}</w:pPr>'
      '<w:rPr>${bold ? '<w:b/>' : ''}<w:sz w:val="$sz"/></w:rPr></w:style>';
  final styles = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<w:styles xmlns:w="$_w">'
      '<w:docDefaults><w:rPrDefault><w:rPr><w:rFonts w:ascii="Calibri" w:hAnsi="Calibri" w:cs="Mangal"/><w:sz w:val="22"/></w:rPr></w:rPrDefault>'
      '<w:pPrDefault><w:pPr><w:spacing w:after="120" w:line="276" w:lineRule="auto"/></w:pPr></w:pPrDefault></w:docDefaults>'
      '<w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/><w:qFormat/></w:style>'
      '${style('Title', 'Title', 52, bold: true, after: 240)}'
      '${style('Heading1', 'heading 1', 36, bold: true, before: 240)}'
      '${style('Heading2', 'heading 2', 30, bold: true, before: 200)}'
      '${style('Heading3', 'heading 3', 26, bold: true, before: 160)}'
      '${style('ListParagraph', 'List Paragraph', 22, after: 60)}'
      '</w:styles>';
  final document = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<w:document xmlns:w="$_w" xmlns:r="$_r"><w:body>$body'
      '<w:sectPr><w:pgSz w:w="11906" w:h="16838"/><w:pgMar w:top="1440" w:right="1440" w:bottom="1440" w:left="1440" w:header="708" w:footer="708" w:gutter="0"/></w:sectPr>'
      '</w:body></w:document>';

  final archive = Archive();
  void add(String name, String content) {
    final bytes = utf8.encode(content);
    archive.addFile(ArchiveFile(name, bytes.length, bytes));
  }

  add('[Content_Types].xml', contentTypes);
  add('_rels/.rels', rootRels);
  add('word/_rels/document.xml.rels', docRels);
  add('word/document.xml', document);
  add('word/styles.xml', styles);
  await File(path).writeAsBytes(ZipEncoder().encode(archive));
}

/// Reads a .docx on a background isolate, so the UI never waits on unzip and XML parsing.
Future<DocxDocument> readDocx(String path, Directory mediaDir) => Isolate.run(() => _readDocx(path, mediaDir));

/// Writes a .docx on a background isolate.
Future<void> writeDocx(String path, String text, {String? title}) => Isolate.run(() => _writeDocx(path, text, title: title));
