import 'dart:io';
import 'dart:isolate';

import 'package:lucide_icons_flutter/lucide_icons_500.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../core/docx.dart';
import '../core/files.dart';
import '../core/native.dart';
import '../core/platform.dart';
import '../ui/common.dart';
import '../ui/tool_page.dart';

final _n = Native.instance;

/// "1-3, 5, 8-" -> zero-based inclusive ranges, checked against [pages].
List<(int, int)>? parseRanges(String s, int pages) {
  final out = <(int, int)>[];
  for (final part in s.split(RegExp(r'[,;\s]+')).where((x) => x.isNotEmpty)) {
    final m = RegExp(r'^(\d*)\s*[-–]\s*(\d*)$').firstMatch(part);
    int a, b;
    if (m != null) {
      a = m.group(1)!.isEmpty ? 1 : int.parse(m.group(1)!);
      b = m.group(2)!.isEmpty ? pages : int.parse(m.group(2)!);
    } else {
      final v = int.tryParse(part);
      if (v == null) return null;
      a = b = v;
    }
    if (a < 1 || b < a || b > pages) return null;
    out.add((a - 1, b - 1));
  }
  return out.isEmpty ? null : out;
}

class MergeJob extends ToolJob {
  @override
  String get action => 'Merge PDFs';
  @override
  bool get reorderable => true;

  @override
  Future<JobResult> run(JobContext ctx, List<String> files) async {
    ctx.progress('Merging ${files.length} files…');
    final dir = await Store.scratch();
    final out = await _n.merge(files, p.join(dir.path, '${baseName(files.first)} merged.pdf'), passwords: ctx.passwords);
    return JobResult(files: [await Store.keep(out)]);
  }
}

enum SplitMode { each, everyN, ranges, extract }

class SplitJob extends ToolJob {
  SplitMode mode = SplitMode.ranges;
  final every = TextEditingController(text: '2');
  final ranges = TextEditingController();
  int pages = 0;

  @override
  String get action => mode == SplitMode.extract ? 'Extract pages' : 'Split PDF';

  @override
  String? check(List<String> files) {
    if (mode == SplitMode.everyN && (int.tryParse(every.text) ?? 0) < 1) return 'Enter how many pages per file.';
    if ((mode == SplitMode.ranges || mode == SplitMode.extract) && ranges.text.trim().isEmpty) return 'Type the pages, like 1-3, 5, 8-10.';
    return null;
  }

  @override
  Widget options(BuildContext context, List<String> files) => Column(children: [
        OptionCard(
          title: 'How to split',
          child: Choice<SplitMode>(
            value: mode,
            options: const {
              SplitMode.ranges: 'By page ranges',
              SplitMode.extract: 'Pick pages → one file',
              SplitMode.each: 'Every page',
              SplitMode.everyN: 'Every N pages',
            },
            onChanged: (v) => update(() => mode = v),
          ),
        ),
        const SizedBox(height: 12),
        if (mode == SplitMode.ranges || mode == SplitMode.extract)
          OptionCard(
            title: mode == SplitMode.ranges ? 'Ranges (one file each)' : 'Pages to keep',
            subtitle: 'For example: 1-3, 5, 8-10',
            child: TextField(controller: ranges, keyboardType: TextInputType.text, onChanged: (_) => update(() {}), decoration: const InputDecoration(hintText: '1-3, 5, 8-10')),
          ),
        if (mode == SplitMode.everyN)
          OptionCard(
            title: 'Pages per file',
            child: TextField(controller: every, keyboardType: TextInputType.number, onChanged: (_) => update(() {})),
          ),
      ]);

  @override
  Future<JobResult> run(JobContext ctx, List<String> files) async {
    final f = files.first;
    final pw = ctx.password(f);
    final pages = (await _n.info(f, password: pw)).pages;
    final dir = await Store.scratch();
    final base = baseName(f);
    List<(int, int)> r;
    switch (mode) {
      case SplitMode.each:
        r = [for (var i = 0; i < pages; i++) (i, i)];
      case SplitMode.everyN:
        final n = int.parse(every.text);
        r = [for (var i = 0; i < pages; i += n) (i, (i + n - 1).clamp(0, pages - 1))];
      case SplitMode.ranges || SplitMode.extract:
        final parsed = parseRanges(ranges.text, pages);
        if (parsed == null) throw JobFailure('ranges', 'Those pages don\'t fit this PDF (it has $pages pages).');
        r = parsed;
    }
    ctx.progress('Making ${mode == SplitMode.extract ? 1 : r.length} file(s)…');
    List<String> outs;
    if (mode == SplitMode.extract) {
      final keep = [for (final x in r) for (var i = x.$1; i <= x.$2; i++) (i, 0)];
      outs = [await _n.organize(f, keep, p.join(dir.path, '$base (pages ${ranges.text.replaceAll(' ', '')}).pdf'), password: pw)];
    } else {
      outs = await _n.split(f, r, dir.path, base, password: pw);
    }
    return JobResult(files: [for (final o in outs) await Store.keep(o)]);
  }
}

class CompressPdfJob extends ToolJob {
  String level = 'medium';
  @override
  String get action => 'Compress';

  @override
  Widget options(BuildContext context, List<String> files) => OptionCard(
        title: 'How much',
        subtitle: switch (level) {
          'light' => 'Best quality. Pictures are saved as JPEG, nothing is resized.',
          'medium' => 'Recommended. Pictures are made screen-sized. Text stays sharp and selectable.',
          _ => Host.isApple
              ? 'Smallest file. Pages become pictures, so text can\'t be selected any more.'
              : 'Smallest file. Pictures are shrunk hard. Text stays selectable.',
        },
        child: Choice<String>(
          value: level,
          options: const {'light': 'Light', 'medium': 'Recommended', 'strong': 'Strong'},
          onChanged: (v) => update(() => level = v),
        ),
      );

  @override
  Future<JobResult> run(JobContext ctx, List<String> files) async {
    final dir = await Store.scratch();
    final outs = <String>[];
    final before = <String, int>{};
    for (var i = 0; i < files.length; i++) {
      final f = files[i];
      ctx.progress('Compressing ${p.basename(f)}…', files.length > 1 ? i / files.length : null);
      final pw = ctx.password(f);
      final r = await _n.compress(f, level, p.join(dir.path, '${baseName(f)} compressed.pdf'), password: pw);
      // Never hand back a bigger file: when nothing could be saved, keep the original bytes.
      if (pw == null && File(r.out).lengthSync() >= r.before) await File(f).copy(r.out);
      final kept = await Store.keep(r.out);
      outs.add(kept);
      before[kept] = r.before;
    }
    return JobResult(files: outs, before: before);
  }
}

class UnlockJob extends ToolJob {
  @override
  String get action => 'Remove password';

  @override
  Future<JobResult> run(JobContext ctx, List<String> files) async {
    final outs = <String>[];
    final dir = await Store.scratch();
    for (final f in files) {
      final pw = ctx.password(f);
      if (pw == null) {
        final info = await _n.info(f);
        if (!info.encrypted) throw JobFailure('notLocked', '"${p.basename(f)}" has no password to remove.');
      }
      ctx.progress('Unlocking ${p.basename(f)}…');
      outs.add(await Store.keep(await _n.unlock(f, pw ?? '', p.join(dir.path, '${baseName(f)} unlocked.pdf'))));
    }
    return JobResult(files: outs, message: 'The new copy opens without a password. The original is unchanged.');
  }
}

class ProtectJob extends ToolJob {
  final pw = TextEditingController();
  final again = TextEditingController();
  bool hide = true;
  @override
  String get action => 'Add password';

  @override
  String? check(List<String> files) {
    if (pw.text.isEmpty) return 'Choose a password.';
    if (pw.text != again.text) return 'The two passwords don\'t match.';
    return null;
  }

  @override
  Widget options(BuildContext context, List<String> files) => OptionCard(
        title: 'Password',
        subtitle: 'Anyone opening the PDF will need it. OffDoc doesn\'t keep it, so don\'t lose it. Uses AES-256.',
        child: Column(children: [
          TextField(
            controller: pw,
            obscureText: hide,
            onChanged: (_) => update(() {}),
            decoration: InputDecoration(
              labelText: 'Password',
              suffixIcon: IconButton(icon: Icon(hide ? LucideIcons500.eye : LucideIcons500.eyeOff), onPressed: () => update(() => hide = !hide)),
            ),
          ),
          const SizedBox(height: 10),
          TextField(controller: again, obscureText: hide, onChanged: (_) => update(() {}), decoration: const InputDecoration(labelText: 'Type it again')),
        ]),
      );

  @override
  Future<JobResult> run(JobContext ctx, List<String> files) async {
    final dir = await Store.scratch();
    final outs = <String>[];
    for (final f in files) {
      ctx.progress('Locking ${p.basename(f)}…');
      outs.add(await Store.keep(await _n.protect(f, pw.text, p.join(dir.path, '${baseName(f)} locked.pdf'), current: ctx.password(f))));
    }
    return JobResult(files: outs);
  }
}

class PdfToImagesJob extends ToolJob {
  String format = 'jpg';
  double dpi = 150;
  @override
  String get action => 'Make images';

  @override
  Widget options(BuildContext context, List<String> files) => Column(children: [
        OptionCard(
          title: 'Format',
          child: Choice<String>(value: format, options: const {'jpg': 'JPG (smaller)', 'png': 'PNG (sharpest)'}, onChanged: (v) => update(() => format = v)),
        ),
        const SizedBox(height: 12),
        OptionCard(
          title: 'Quality',
          child: Choice<double>(value: dpi, options: {110.0: 'Screen', 150.0: 'Good', 220.0: 'High', 300.0: 'Print'}, onChanged: (v) => update(() => dpi = v)),
        ),
      ]);

  @override
  Future<JobResult> run(JobContext ctx, List<String> files) async {
    final f = files.first;
    ctx.progress('Drawing pages…');
    final dir = await Store.scratch();
    final outs = await _n.toImages(f, dir.path, baseName(f), dpi: dpi, format: format, password: ctx.password(f));
    return JobResult(files: [for (final o in outs) await Store.keep(o)]);
  }
}

class PdfToTextJob extends ToolJob {
  @override
  String get action => 'Get text';
  @override
  Future<JobResult> run(JobContext ctx, List<String> files) async {
    ctx.progress('Reading text…');
    final text = await _n.text(files.first, password: ctx.password(files.first));
    return JobResult(text: text.replaceAll('\u000C', ''), textTitle: 'Text from PDF');
  }
}

class PdfToWordJob extends ToolJob {
  @override
  String get action => 'Make Word file';
  @override
  Widget options(BuildContext context, List<String> files) => const OptionCard(
        title: 'What you get',
        child: Text('The text of each page, with paragraphs and page breaks, in an editable .docx. Layout and pictures aren\'t kept. For scans, use "Image to text" first.'),
      );
  @override
  Future<JobResult> run(JobContext ctx, List<String> files) async {
    final f = files.first;
    ctx.progress('Reading text…');
    final text = await _n.text(f, password: ctx.password(f));
    if (text.replaceAll(RegExp(r'\s'), '').isEmpty) {
      throw JobFailure('noText', 'This PDF has no text in it (it may be a scan). Try Scan → "Get text" or "Image to text".');
    }
    final dir = await Store.scratch();
    final out = p.join(dir.path, '${baseName(f)}.docx');
    // Join lines that were only wrapped by the page width into real paragraphs.
    final cleaned = text
        .replaceAll('\r', '')
        .replaceAllMapped(RegExp(r'([^\n.!?:;])\n(?=[a-z0-9(])'), (m) => '${m.group(1)} ')
        .trim();
    await writeDocx(out, cleaned);
    return JobResult(files: [await Store.keep(out)]);
  }
}

class WatermarkJob extends ToolJob {
  final text = TextEditingController(text: 'CONFIDENTIAL');
  double size = 54, opacity = .18;
  String style = 'diagonal';
  int color = 0xFF808080;
  @override
  String get action => 'Add watermark';
  @override
  String? check(List<String> files) => text.text.trim().isEmpty ? 'Type the watermark text.' : null;

  @override
  Widget options(BuildContext context, List<String> files) => Column(children: [
        OptionCard(title: 'Text', child: TextField(controller: text, onChanged: (_) => update(() {}), textCapitalization: TextCapitalization.characters)),
        const SizedBox(height: 12),
        OptionCard(
          title: 'Look',
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Choice<String>(value: style, options: const {'diagonal': 'Diagonal', 'center': 'Across', 'top': 'Top', 'bottom': 'Bottom'}, onChanged: (v) => update(() => style = v)),
            const SizedBox(height: 10),
            Choice<int>(value: color, options: const {0xFF808080: 'Grey', 0xFFD92D20: 'Red', 0xFF1D4ED8: 'Blue', 0xFF000000: 'Black'}, onChanged: (v) => update(() => color = v)),
            const SizedBox(height: 8),
            Text('Size ${size.round()}'),
            Slider(value: size, min: 12, max: 96, onChanged: (v) => update(() => size = v)),
            Text('Strength ${(opacity * 100).round()}%'),
            Slider(value: opacity, min: .05, max: 1, onChanged: (v) => update(() => opacity = v)),
          ]),
        ),
      ]);

  @override
  Future<JobResult> run(JobContext ctx, List<String> files) async {
    final f = files.first;
    ctx.progress('Stamping pages…');
    final dir = await Store.scratch();
    final (y, angle) = switch (style) { 'top' => (.07, 0.0), 'bottom' => (.94, 0.0), 'center' => (.5, 0.0), _ => (.5, -38.0) };
    final o = PdfOverlay(kind: 'text', text: text.text.trim(), x: .5, y: y, size: style == 'top' || style == 'bottom' ? size / 3 : size, color: color, opacity: opacity, angle: angle);
    final out = await _n.stamp(f, [o], p.join(dir.path, '${baseName(f)} watermarked.pdf'), password: ctx.password(f));
    return JobResult(files: [await Store.keep(out)]);
  }
}

class PageNumbersJob extends ToolJob {
  String format = 'n';
  String where = 'bottomCenter';
  bool skipFirst = false;
  @override
  String get action => 'Add page numbers';

  @override
  Widget options(BuildContext context, List<String> files) => Column(children: [
        OptionCard(
          title: 'Style',
          child: Choice<String>(value: format, options: const {'n': '1', 'page': 'Page 1', 'of': 'Page 1 of 9', 'slash': '1 / 9'}, onChanged: (v) => update(() => format = v)),
        ),
        const SizedBox(height: 12),
        OptionCard(
          title: 'Position',
          child: Choice<String>(
            value: where,
            options: const {'bottomCenter': 'Bottom middle', 'bottomRight': 'Bottom right', 'topRight': 'Top right', 'topCenter': 'Top middle'},
            onChanged: (v) => update(() => where = v),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: SwitchListTile(
            value: skipFirst,
            onChanged: (v) => update(() => skipFirst = v),
            title: const Text('Skip the first page'),
            subtitle: const Text('Useful for a cover page'),
          ),
        ),
      ]);

  @override
  Future<JobResult> run(JobContext ctx, List<String> files) async {
    final f = files.first;
    final pw = ctx.password(f);
    final pages = (await _n.info(f, password: pw)).pages;
    final text = switch (format) { 'page' => 'Page {n}', 'of' => 'Page {n} of {total}', 'slash' => '{n} / {total}', _ => '{n}' };
    final (x, y) = switch (where) { 'bottomRight' => (.9, .955), 'topRight' => (.9, .045), 'topCenter' => (.5, .045), _ => (.5, .955) };
    ctx.progress('Numbering $pages pages…');
    final dir = await Store.scratch();
    final o = PdfOverlay(
      kind: 'pageNumber',
      text: text,
      x: x,
      y: y,
      size: 10,
      color: 0xFF333333,
      pages: skipFirst ? [for (var i = 1; i < pages; i++) i] : null,
    );
    final out = await _n.stamp(f, [o], p.join(dir.path, '${baseName(f)} numbered.pdf'), password: pw);
    return JobResult(files: [await Store.keep(out)]);
  }
}

/// Builds a PDF from JPEG files, in a background isolate.
Future<void> jpegsToPdf(List<String> jpegs, String out, {String page = 'fit', bool margin = false}) {
  return Isolate.run(() async {
    final doc = pw.Document(compress: false, producer: 'OffDoc', creator: 'OffDoc');
    for (final path in jpegs) {
      final img = pw.MemoryImage(await File(path).readAsBytes());
      final w = (img.width ?? 1000).toDouble(), h = (img.height ?? 1400).toDouble();
      final m = margin ? 24.0 : 0.0;
      PdfPageFormat fmt;
      if (page == 'a4') {
        fmt = w > h ? PdfPageFormat.a4.landscape : PdfPageFormat.a4;
      } else if (page == 'letter') {
        fmt = w > h ? PdfPageFormat.letter.landscape : PdfPageFormat.letter;
      } else {
        const pw0 = 595.0;
        fmt = PdfPageFormat(pw0 + 2 * m, pw0 * h / w + 2 * m);
      }
      doc.addPage(pw.Page(
        pageFormat: fmt,
        margin: pw.EdgeInsets.all(m),
        build: (_) => pw.Center(child: pw.Image(img, fit: pw.BoxFit.contain)),
      ));
    }
    await File(out).writeAsBytes(await doc.save());
  });
}

class ImagesToPdfJob extends ToolJob {
  String page = 'fit';
  bool margin = false;
  String quality = 'good';
  @override
  String get action => 'Make PDF';
  @override
  bool get reorderable => true;

  @override
  Widget options(BuildContext context, List<String> files) => Column(children: [
        OptionCard(
          title: 'Page size',
          child: Choice<String>(value: page, options: const {'fit': 'Fit each image', 'a4': 'A4', 'letter': 'Letter'}, onChanged: (v) => update(() => page = v)),
        ),
        const SizedBox(height: 12),
        OptionCard(
          title: 'Quality',
          child: Choice<String>(value: quality, options: const {'small': 'Smaller file', 'good': 'Good', 'best': 'Best'}, onChanged: (v) => update(() => quality = v)),
        ),
        const SizedBox(height: 12),
        Card(child: SwitchListTile(value: margin, onChanged: (v) => update(() => margin = v), title: const Text('White border around images'))),
      ]);

  @override
  Future<JobResult> run(JobContext ctx, List<String> files) async {
    final dir = await Store.scratch();
    final (q, side) = switch (quality) { 'small' => (.6, 1600), 'best' => (.92, 4000), _ => (.8, 2400) };
    final jpegs = <String>[];
    for (var i = 0; i < files.length; i++) {
      ctx.progress('Preparing image ${i + 1} of ${files.length}…', i / (files.length + 1));
      final r = await _n.image(files[i], p.join(dir.path, 'p$i.jpg'), format: 'jpg', quality: q, maxSide: side);
      jpegs.add(r.out);
    }
    ctx.progress('Making the PDF…', files.length / (files.length + 1));
    final out = p.join(dir.path, '${files.length == 1 ? baseName(files.first) : 'Images'}.pdf');
    await jpegsToPdf(jpegs, out, page: page, margin: margin);
    return JobResult(files: [await Store.keep(out)]);
  }
}
