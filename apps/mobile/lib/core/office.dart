import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:xml/xml.dart';

import 'docx.dart';

class Sheet {
  Sheet(this.name, this.rows);
  final String name;
  final List<List<String>> rows;
}

Archive _zip(String path, String what) {
  try {
    return ZipDecoder().decodeBytes(File(path).readAsBytesSync());
  } catch (_) {
    throw DocxError('This file isn\'t a $what file OffDoc can read.');
  }
}

String? _read(Archive z, String name) {
  final f = z.findFile(name);
  return f == null ? null : utf8.decode(f.content, allowMalformed: true);
}

Map<String, String> _rels(Archive z, String relsPath) {
  final xml = _read(z, relsPath);
  if (xml == null) return const {};
  return {
    for (final r in XmlDocument.parse(xml).findAllElements('Relationship')) r.getAttribute('Id') ?? '': r.getAttribute('Target') ?? '',
  };
}

String _join(String baseDir, String target) =>
    target.startsWith('/') ? target.substring(1) : p.posix.normalize(p.posix.join(baseDir, target));

int _col(String ref) {
  var n = 0;
  for (final c in ref.codeUnits) {
    if (c < 65 || c > 90) break;
    n = n * 26 + (c - 64);
  }
  return n - 1;
}

/// Reads every sheet of an .xlsx (values as shown text; numbers as stored) or a .csv.
List<Sheet> readSpreadsheet(String path, {int maxRows = 5000}) {
  final ext = p.extension(path).toLowerCase();
  if (ext == '.csv') return [Sheet(p.basenameWithoutExtension(path), parseCsv(File(path).readAsStringSync()))];
  if (ext == '.xls' || ext == '.ods') throw DocxError('Old .xls files can\'t be read offline. Save it as .xlsx first.');
  final z = _zip(path, 'Excel');
  final shared = <String>[];
  final ss = _read(z, 'xl/sharedStrings.xml');
  if (ss != null) {
    for (final si in XmlDocument.parse(ss).descendantElements.where((e) => e.localName == 'si')) {
      shared.add(si.descendantElements.where((e) => e.localName == 't').map((t) => t.innerText).join());
    }
  }
  final wb = _read(z, 'xl/workbook.xml');
  if (wb == null) throw DocxError('This file isn\'t an Excel file OffDoc can read.');
  final rels = _rels(z, 'xl/_rels/workbook.xml.rels');
  final sheets = <Sheet>[];
  for (final s in XmlDocument.parse(wb).descendantElements.where((e) => e.localName == 'sheet')) {
    final rid = s.attributes.firstWhere((a) => a.localName == 'id', orElse: () => XmlAttribute(XmlName('x'), '')).value;
    final target = rels[rid];
    if (target == null) continue;
    final xml = _read(z, _join('xl', target));
    if (xml == null) continue;
    final rows = <List<String>>[];
    for (final row in XmlDocument.parse(xml).descendantElements.where((e) => e.localName == 'row')) {
      if (rows.length >= maxRows) break;
      final r = (int.tryParse(row.getAttribute('r') ?? '') ?? rows.length + 1) - 1;
      while (rows.length < r) {
        rows.add([]);
      }
      final cells = <String>[];
      for (final c in row.childElements.where((e) => e.localName == 'c')) {
        final ref = c.getAttribute('r');
        final col = ref == null ? cells.length : _col(ref);
        final t = c.getAttribute('t');
        String v;
        if (t == 'inlineStr') {
          v = c.descendantElements.where((e) => e.localName == 't').map((e) => e.innerText).join();
        } else {
          final raw = c.childElements.where((e) => e.localName == 'v').firstOrNull?.innerText ?? '';
          v = t == 's' ? (shared.elementAtOrNull(int.tryParse(raw) ?? -1) ?? '') : (t == 'b' ? (raw == '1' ? 'TRUE' : 'FALSE') : raw);
          final d = double.tryParse(v);
          if (t == null && d != null && v.contains('.') && v.length > 12) v = d.toStringAsFixed(4).replaceFirst(RegExp(r'\.?0+$'), '');
        }
        while (cells.length < col) {
          cells.add('');
        }
        cells.add(v);
      }
      rows.add(cells);
    }
    while (rows.isNotEmpty && rows.last.every((c) => c.isEmpty)) {
      rows.removeLast();
    }
    sheets.add(Sheet(s.getAttribute('name') ?? 'Sheet ${sheets.length + 1}', rows));
  }
  return sheets;
}

List<List<String>> parseCsv(String text) {
  final rows = <List<String>>[];
  var row = <String>[];
  final cell = StringBuffer();
  var quoted = false;
  for (var i = 0; i < text.length; i++) {
    final c = text[i];
    if (quoted) {
      if (c == '"') {
        if (i + 1 < text.length && text[i + 1] == '"') {
          cell.write('"');
          i++;
        } else {
          quoted = false;
        }
      } else {
        cell.write(c);
      }
    } else if (c == '"') {
      quoted = true;
    } else if (c == ',' || c == ';' && !text.contains(',')) {
      row.add(cell.toString());
      cell.clear();
    } else if (c == '\n' || c == '\r') {
      if (c == '\r' && i + 1 < text.length && text[i + 1] == '\n') i++;
      row.add(cell.toString());
      cell.clear();
      rows.add(row);
      row = <String>[];
    } else {
      cell.write(c);
    }
  }
  if (cell.isNotEmpty || row.isNotEmpty) {
    row.add(cell.toString());
    rows.add(row);
  }
  return rows;
}

/// The built-in PDF font covers Latin-1 only.
String _latin(String s) => s.replaceAll(RegExp(r'[^\x09\x0A\x0D\x20-\x7E\xA0-\xFF]'), '?');

/// Spreadsheets to a PDF of tables: wide sheets go landscape, long ones run over pages.
Future<void> sheetsToPdf(List<Sheet> sheets, String out) => Isolate.run(() async {
      final doc = pw.Document(producer: 'OffDoc', creator: 'OffDoc');
      for (final s in sheets) {
        if (s.rows.isEmpty) continue;
        final cols = s.rows.fold<int>(0, (m, r) => r.length > m ? r.length : m);
        final data = [for (final r in s.rows) [for (var i = 0; i < cols; i++) _latin(i < r.length ? r[i] : '')]];
        final fontSize = cols > 14 ? 6.0 : (cols > 9 ? 7.0 : 8.5);
        doc.addPage(pw.MultiPage(
          pageFormat: (cols > 6 ? PdfPageFormat.a4.landscape : PdfPageFormat.a4).copyWith(marginLeft: 28, marginRight: 28, marginTop: 32, marginBottom: 32),
          header: (_) => pw.Padding(padding: const pw.EdgeInsets.only(bottom: 8), child: pw.Text(_latin(s.name), style: pw.TextStyle(fontSize: 11, fontWeight: pw.FontWeight.bold))),
          build: (_) => [
            pw.TableHelper.fromTextArray(
              data: data,
              headerCount: 1,
              cellStyle: pw.TextStyle(fontSize: fontSize),
              headerStyle: pw.TextStyle(fontSize: fontSize, fontWeight: pw.FontWeight.bold),
              headerDecoration: const pw.BoxDecoration(color: PdfColor.fromInt(0xFFEFEFEF)),
              cellPadding: const pw.EdgeInsets.symmetric(horizontal: 3, vertical: 2),
              border: pw.TableBorder.all(color: const PdfColor.fromInt(0xFFBBBBBB), width: .4),
              cellAlignment: pw.Alignment.centerLeft,
            ),
          ],
        ));
      }
      await File(out).writeAsBytes(await doc.save());
    });

/// A PowerPoint file to render blocks: one page per slide, title as a heading, text as bullets, pictures.
Future<List<Map<String, Object?>>> _readPptx(String path, Directory mediaDir) async {
  final ext = p.extension(path).toLowerCase();
  if (ext == '.ppt' || ext == '.odp') throw DocxError('Old .ppt files can\'t be read offline. Save it as .pptx first.');
  final z = _zip(path, 'PowerPoint');
  final pres = _read(z, 'ppt/presentation.xml');
  if (pres == null) throw DocxError('This file isn\'t a PowerPoint file OffDoc can read.');
  final rels = _rels(z, 'ppt/_rels/presentation.xml.rels');
  final blocks = <Map<String, Object?>>[];
  var n = 0, img = 0;
  for (final sid in XmlDocument.parse(pres).descendantElements.where((e) => e.localName == 'sldId')) {
    final rid = sid.attributes.firstWhere((a) => a.localName == 'id' && a.name.prefix == 'r', orElse: () => XmlAttribute(XmlName('x'), '')).value;
    final target = rels[rid];
    if (target == null) continue;
    final slidePath = _join('ppt', target);
    final xml = _read(z, slidePath);
    if (xml == null) continue;
    if (n > 0) blocks.add({'type': 'pagebreak'});
    n++;
    final srels = _rels(z, '${p.posix.dirname(slidePath)}/_rels/${p.posix.basename(slidePath)}.rels');
    final doc = XmlDocument.parse(xml);
    var first = true;
    for (final sp in doc.descendantElements.where((e) => e.localName == 'sp' || e.localName == 'pic')) {
      if (sp.localName == 'pic') {
        final blip = sp.descendantElements.where((e) => e.localName == 'blip').firstOrNull;
        final id = blip?.attributes.firstWhere((a) => a.localName == 'embed', orElse: () => XmlAttribute(XmlName('x'), '')).value;
        final t = id == null ? null : srels[id];
        if (t == null) continue;
        final f = z.findFile(_join(p.posix.dirname(slidePath), t));
        final e = p.extension(f?.name ?? '').toLowerCase();
        if (f == null || !const {'.png', '.jpg', '.jpeg', '.gif', '.bmp'}.contains(e)) continue;
        final out = File(p.join(mediaDir.path, 'slide${n}_${img++}$e'));
        await out.writeAsBytes(f.content);
        blocks.add({'type': 'img', 'path': out.path, 'w': 420});
        continue;
      }
      final isTitle = sp.descendantElements.any((e) => e.localName == 'ph' && (e.getAttribute('type') == 'title' || e.getAttribute('type') == 'ctrTitle'));
      for (final para in sp.descendantElements.where((e) => e.localName == 'p')) {
        final text = para.descendantElements.where((e) => e.localName == 't').map((t) => t.innerText).join();
        if (text.trim().isEmpty) continue;
        final lvl = int.tryParse(para.descendantElements.where((e) => e.localName == 'pPr').firstOrNull?.getAttribute('lvl') ?? '') ?? 0;
        if (isTitle || first) {
          blocks.add({'type': 'p', 'heading': isTitle ? 1 : 2, 'runs': [{'t': text}]});
        } else {
          blocks.add({'type': 'p', 'bullet': lvl == 0 ? '•' : '◦', 'indent': lvl, 'runs': [{'t': text}]});
        }
        first = false;
      }
    }
  }
  if (n == 0) throw DocxError('No slides found in this file.');
  return blocks;
}

String _esc(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F]'), '');

String _colName(int i) {
  var s = '';
  var n = i + 1;
  while (n > 0) {
    final m = (n - 1) % 26;
    s = String.fromCharCode(65 + m) + s;
    n = (n - 1) ~/ 26;
  }
  return s;
}

void _add(Archive a, String name, String content) {
  final b = utf8.encode(content);
  a.addFile(ArchiveFile(name, b.length, b));
}

/// A minimal, valid .xlsx: one sheet per entry, numbers stored as numbers.
Future<void> _writeXlsx(String path, List<Sheet> sheets) async {
  final a = Archive();
  final ct = StringBuffer('<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
      '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/>'
      '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>');
  final wbSheets = StringBuffer(), wbRels = StringBuffer();
  for (var i = 0; i < sheets.length; i++) {
    ct.write('<Override PartName="/xl/worksheets/sheet${i + 1}.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>');
    final safe = sheets[i].name.replaceAll(RegExp(r'[\\/?*\[\]:]'), ' ').trim();
    wbSheets.write('<sheet name="${_esc(safe.isEmpty ? 'Sheet ${i + 1}' : (safe.length > 31 ? safe.substring(0, 31) : safe))}" sheetId="${i + 1}" r:id="rId${i + 1}"/>');
    wbRels.write('<Relationship Id="rId${i + 1}" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet${i + 1}.xml"/>');
    final rows = StringBuffer();
    for (var r = 0; r < sheets[i].rows.length; r++) {
      rows.write('<row r="${r + 1}">');
      final row = sheets[i].rows[r];
      for (var c = 0; c < row.length; c++) {
        final v = row[c].trim();
        if (v.isEmpty) continue;
        final ref = '${_colName(c)}${r + 1}';
        final num = RegExp(r'^-?\d+(\.\d+)?$').hasMatch(v.replaceAll(',', '')) && v.length < 16 ? v.replaceAll(',', '') : null;
        rows.write(num != null ? '<c r="$ref"><v>$num</v></c>' : '<c r="$ref" t="inlineStr"><is><t xml:space="preserve">${_esc(v)}</t></is></c>');
      }
      rows.write('</row>');
    }
    _add(a, 'xl/worksheets/sheet${i + 1}.xml',
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData>$rows</sheetData></worksheet>');
  }
  ct.write('</Types>');
  _add(a, '[Content_Types].xml', ct.toString());
  _add(a, '_rels/.rels',
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>');
  _add(a, 'xl/workbook.xml',
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets>$wbSheets</sheets></workbook>');
  _add(a, 'xl/_rels/workbook.xml.rels',
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">$wbRels</Relationships>');
  await File(path).writeAsBytes(ZipEncoder().encode(a));
}

/// Text of a PDF page to table rows: columns are split where there are two or more spaces or a tab.
List<List<String>> textToRows(String text) => [
      for (final line in const LineSplitter().convert(text))
        if (line.trim().isNotEmpty) line.trim().split(RegExp(r'\t|\s{2,}')),
    ];

const _theme = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><a:theme xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" name="OffDoc"><a:themeElements>'
    '<a:clrScheme name="OffDoc"><a:dk1><a:srgbClr val="000000"/></a:dk1><a:lt1><a:srgbClr val="FFFFFF"/></a:lt1><a:dk2><a:srgbClr val="1F1F1F"/></a:dk2><a:lt2><a:srgbClr val="EEEEEE"/></a:lt2>'
    '<a:accent1><a:srgbClr val="FF5B1F"/></a:accent1><a:accent2><a:srgbClr val="2F6FED"/></a:accent2><a:accent3><a:srgbClr val="12A150"/></a:accent3><a:accent4><a:srgbClr val="8E4EC6"/></a:accent4>'
    '<a:accent5><a:srgbClr val="E59A00"/></a:accent5><a:accent6><a:srgbClr val="E5484D"/></a:accent6><a:hlink><a:srgbClr val="0563C1"/></a:hlink><a:folHlink><a:srgbClr val="954F72"/></a:folHlink></a:clrScheme>'
    '<a:fontScheme name="OffDoc"><a:majorFont><a:latin typeface="Calibri"/><a:ea typeface=""/><a:cs typeface=""/></a:majorFont><a:minorFont><a:latin typeface="Calibri"/><a:ea typeface=""/><a:cs typeface=""/></a:minorFont></a:fontScheme>'
    '<a:fmtScheme name="OffDoc"><a:fillStyleLst><a:solidFill><a:schemeClr val="phClr"/></a:solidFill><a:solidFill><a:schemeClr val="phClr"/></a:solidFill><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:fillStyleLst>'
    '<a:lnStyleLst><a:ln w="6350"><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:ln><a:ln w="12700"><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:ln><a:ln w="19050"><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:ln></a:lnStyleLst>'
    '<a:effectStyleLst><a:effectStyle><a:effectLst/></a:effectStyle><a:effectStyle><a:effectLst/></a:effectStyle><a:effectStyle><a:effectLst/></a:effectStyle></a:effectStyleLst>'
    '<a:bgFillStyleLst><a:solidFill><a:schemeClr val="phClr"/></a:solidFill><a:solidFill><a:schemeClr val="phClr"/></a:solidFill><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:bgFillStyleLst></a:fmtScheme>'
    '</a:themeElements></a:theme>';

const _nsP = 'xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main"';
const _emptyTree = '<p:cSld><p:spTree><p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr/></p:spTree></p:cSld>';

/// A .pptx with one picture per slide (PDF pages as slides). Slide size follows the first picture.
Future<void> _writePptx(String path, List<({String file, int width, int height})> pictures) async {
  if (pictures.isEmpty) throw DocxError('Nothing to put on slides.');
  const emu = 9525; // EMUs per pixel at 96 dpi
  final first = pictures.first;
  final cx = 12192000; // 13.33 in wide, like a widescreen slide
  final cy = (cx * first.height / first.width).round();
  final a = Archive();
  final ct = StringBuffer('<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
      '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/>'
      '<Default Extension="jpg" ContentType="image/jpeg"/><Default Extension="png" ContentType="image/png"/>'
      '<Override PartName="/ppt/presentation.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.presentation.main+xml"/>'
      '<Override PartName="/ppt/slideMasters/slideMaster1.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.slideMaster+xml"/>'
      '<Override PartName="/ppt/slideLayouts/slideLayout1.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.slideLayout+xml"/>'
      '<Override PartName="/ppt/theme/theme1.xml" ContentType="application/vnd.openxmlformats-officedocument.theme+xml"/>');
  final ids = StringBuffer(), presRels = StringBuffer();
  presRels.write('<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideMaster" Target="slideMasters/slideMaster1.xml"/>'
      '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/theme" Target="theme/theme1.xml"/>');
  for (var i = 0; i < pictures.length; i++) {
    final pic = pictures[i];
    final ext = p.extension(pic.file).toLowerCase() == '.png' ? 'png' : 'jpg';
    a.addFile(ArchiveFile('ppt/media/image${i + 1}.$ext', File(pic.file).lengthSync(), File(pic.file).readAsBytesSync()));
    ct.write('<Override PartName="/ppt/slides/slide${i + 1}.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.slide+xml"/>');
    ids.write('<p:sldId id="${256 + i}" r:id="rId${i + 3}"/>');
    presRels.write('<Relationship Id="rId${i + 3}" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide" Target="slides/slide${i + 1}.xml"/>');
    // Fit the picture inside the slide, centred.
    final s = [cx / (pic.width * emu), cy / (pic.height * emu)].reduce((x, y) => x < y ? x : y);
    final w = (pic.width * emu * s).round(), h = (pic.height * emu * s).round();
    _add(a, 'ppt/slides/slide${i + 1}.xml',
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><p:sld $_nsP><p:cSld><p:spTree><p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr/>'
        '<p:pic><p:nvPicPr><p:cNvPr id="2" name="Page ${i + 1}"/><p:cNvPicPr><a:picLocks noChangeAspect="1"/></p:cNvPicPr><p:nvPr/></p:nvPicPr>'
        '<p:blipFill><a:blip r:embed="rId2"/><a:stretch><a:fillRect/></a:stretch></p:blipFill>'
        '<p:spPr><a:xfrm><a:off x="${(cx - w) ~/ 2}" y="${(cy - h) ~/ 2}"/><a:ext cx="$w" cy="$h"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></p:spPr></p:pic>'
        '</p:spTree></p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sld>');
    _add(a, 'ppt/slides/_rels/slide${i + 1}.xml.rels',
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideLayout" Target="../slideLayouts/slideLayout1.xml"/>'
        '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" Target="../media/image${i + 1}.$ext"/></Relationships>');
  }
  ct.write('</Types>');
  _add(a, '[Content_Types].xml', ct.toString());
  _add(a, '_rels/.rels',
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="ppt/presentation.xml"/></Relationships>');
  _add(a, 'ppt/presentation.xml',
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><p:presentation $_nsP><p:sldMasterIdLst><p:sldMasterId id="2147483648" r:id="rId1"/></p:sldMasterIdLst>'
      '<p:sldIdLst>$ids</p:sldIdLst><p:sldSz cx="$cx" cy="$cy"/><p:notesSz cx="6858000" cy="9144000"/></p:presentation>');
  _add(a, 'ppt/_rels/presentation.xml.rels',
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">$presRels</Relationships>');
  _add(a, 'ppt/slideMasters/slideMaster1.xml',
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><p:sldMaster $_nsP>$_emptyTree'
      '<p:clrMap bg1="lt1" tx1="dk1" bg2="lt2" tx2="dk2" accent1="accent1" accent2="accent2" accent3="accent3" accent4="accent4" accent5="accent5" accent6="accent6" hlink="hlink" folHlink="folHlink"/>'
      '<p:sldLayoutIdLst><p:sldLayoutId id="2147483649" r:id="rId1"/></p:sldLayoutIdLst></p:sldMaster>');
  _add(a, 'ppt/slideMasters/_rels/slideMaster1.xml.rels',
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideLayout" Target="../slideLayouts/slideLayout1.xml"/>'
      '<Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/theme" Target="../theme/theme1.xml"/></Relationships>');
  _add(a, 'ppt/slideLayouts/slideLayout1.xml',
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><p:sldLayout $_nsP type="blank" preserve="1">$_emptyTree<p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sldLayout>');
  _add(a, 'ppt/slideLayouts/_rels/slideLayout1.xml.rels',
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideMaster" Target="../slideMasters/slideMaster1.xml"/></Relationships>');
  _add(a, 'ppt/theme/theme1.xml', _theme);
  await File(path).writeAsBytes(ZipEncoder().encode(a));
}

/// Reads a .pptx on a background isolate.
Future<List<Map<String, Object?>>> readPptx(String path, Directory mediaDir) => Isolate.run(() => _readPptx(path, mediaDir));

/// Reads a spreadsheet on a background isolate.
Future<List<Sheet>> readSpreadsheetAsync(String path) => Isolate.run(() => readSpreadsheet(path));

/// Writes a .xlsx on a background isolate.
Future<void> writeXlsx(String path, List<Sheet> sheets) => Isolate.run(() => _writeXlsx(path, sheets));

/// Writes a .pptx on a background isolate.
Future<void> writePptx(String path, List<({String file, int width, int height})> pictures) => Isolate.run(() => _writePptx(path, pictures));
