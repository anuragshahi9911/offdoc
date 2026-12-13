import 'dart:io';

import 'package:image_cropper/image_cropper.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../core/docx.dart';
import '../core/files.dart';
import '../core/native.dart';
import '../core/platform.dart';
import '../ui/common.dart';
import '../ui/crop_page.dart';
import '../ui/theme.dart';
import '../ui/tool_page.dart';

final _n = Native.instance;

// ---------- Word ----------

class WordToPdfJob extends ToolJob {
  @override
  String get action => 'Make PDF';
  @override
  Widget options(BuildContext context, List<String> files) => const OptionCard(
        title: 'What you get',
        child: Text('Headings, bold and italic text, lists, tables and pictures, typeset on A4. Hindi and other Indian scripts are supported. Complex layouts (columns, text boxes) are simplified.'),
      );
  @override
  Future<JobResult> run(JobContext ctx, List<String> files) async {
    final outs = <String>[];
    for (var i = 0; i < files.length; i++) {
      final f = files[i];
      ctx.progress('Converting ${p.basename(f)}…', files.length > 1 ? i / files.length : null);
      final dir = await Store.scratch();
      final doc = await readDocx(f, dir);
      final out = await _n.richToPdf(doc.blocks, p.join(dir.path, '${baseName(f)}.pdf'));
      outs.add(await Store.keep(out));
    }
    return JobResult(files: outs);
  }
}

class WordToTextJob extends ToolJob {
  @override
  String get action => 'Get text';
  @override
  Future<JobResult> run(JobContext ctx, List<String> files) async {
    final dir = await Store.scratch();
    final doc = await readDocx(files.first, dir);
    return JobResult(text: doc.plainText, textTitle: 'Text from Word');
  }
}

class TextToDocJob extends ToolJob {
  TextToDocJob(this.target);
  final String target; // pdf | docx
  @override
  String get action => target == 'pdf' ? 'Make PDF' : 'Make Word file';
  @override
  Widget options(BuildContext context, List<String> files) => const OptionCard(
        title: 'Formatting',
        child: Text('Lines starting with "# " become headings, "- " bullet points and "1. " numbered items. **Stars** make text bold.'),
      );
  @override
  Future<JobResult> run(JobContext ctx, List<String> files) async {
    final outs = <String>[];
    for (final f in files) {
      final text = await File(f).readAsString().catchError((_) async => String.fromCharCodes(await File(f).readAsBytes()));
      final dir = await Store.scratch();
      final out = p.join(dir.path, '${baseName(f)}.$target');
      if (target == 'pdf') {
        await _n.richToPdf(textToBlocks(text), out);
      } else {
        await writeDocx(out, text);
      }
      outs.add(await Store.keep(out));
    }
    return JobResult(files: outs);
  }
}

// ---------- Images ----------

String _extFor(String path) {
  final e = p.extension(path).toLowerCase().replaceFirst('.', '');
  if (e == 'png') return 'png';
  if (e == 'webp' && Host.writesWebp) return 'webp';
  if ((e == 'heic' || e == 'heif') && Host.writesHeic) return 'heic';
  return 'jpg';
}

/// The smallest quality (and, if needed, size) that fits under [targetBytes].
Future<ImageResult> fitUnder(String src, String out, int targetBytes, String format) async {
  final info = await _n.imageInfo(src);
  var side = info.width > info.height ? info.width : info.height;
  final fmt = format == 'png' ? 'jpg' : format; // PNG can't be squeezed by quality
  for (var round = 0; round < 8; round++) {
    var lo = .15, hi = .92;
    ImageResult? best;
    for (var i = 0; i < 6; i++) {
      final q = (lo + hi) / 2;
      final r = await _n.image(src, out, format: fmt, quality: q, maxSide: side);
      if (r.bytes <= targetBytes) {
        best = r;
        lo = q;
      } else {
        hi = q;
      }
    }
    if (best != null) {
      return _n.image(src, out, format: fmt, quality: lo, maxSide: side);
    }
    side = (side * .8).round();
    if (side < 240) break;
  }
  return _n.image(src, out, format: fmt, quality: .15, maxSide: 240);
}

class ImageCompressJob extends ToolJob {
  String mode = 'quality';
  double quality = .75;
  int maxSide = 0;
  final targetKb = TextEditingController(text: '200');
  bool toJpg = true;
  @override
  String get action => 'Compress';
  @override
  String? check(List<String> files) => mode == 'target' && (int.tryParse(targetKb.text) ?? 0) < 5 ? 'Enter a size in KB (5 or more).' : null;

  @override
  Widget options(BuildContext context, List<String> files) => Column(children: [
        OptionCard(
          title: 'Compress by',
          child: Choice<String>(value: mode, options: const {'quality': 'Quality', 'target': 'Target size (KB)'}, onChanged: (v) => update(() => mode = v)),
        ),
        const SizedBox(height: 12),
        if (mode == 'quality')
          OptionCard(
            title: 'Quality ${(quality * 100).round()}%',
            subtitle: 'Around 70–80% looks the same as the original on a phone.',
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Slider(value: quality, min: .3, max: .95, onChanged: (v) => update(() => quality = v)),
              const Text('Largest side'),
              const SizedBox(height: 8),
              Choice<int>(value: maxSide, options: const {0: 'Keep', 3000: '3000 px', 2048: '2048 px', 1600: '1600 px', 1080: '1080 px'}, onChanged: (v) => update(() => maxSide = v)),
            ]),
          )
        else
          OptionCard(
            title: 'Each image under',
            subtitle: 'For forms that say "less than 200 KB" and the like.',
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              TextField(controller: targetKb, keyboardType: TextInputType.number, onChanged: (_) => update(() {}), decoration: const InputDecoration(suffixText: 'KB')),
              const SizedBox(height: 10),
              Wrap(spacing: 8, children: [
                for (final k in [20, 50, 100, 200, 500, 1000])
                  ActionChip(label: Text(k >= 1000 ? '${k ~/ 1000} MB' : '$k KB'), onPressed: () => update(() => targetKb.text = '$k')),
              ]),
            ]),
          ),
        const SizedBox(height: 12),
        Card(
          child: SwitchListTile(
            value: toJpg,
            onChanged: (v) => update(() => toJpg = v),
            title: const Text('Save PNG and HEIC as JPG'),
            subtitle: const Text('Much smaller, and opens everywhere'),
          ),
        ),
      ]);

  @override
  Future<JobResult> run(JobContext ctx, List<String> files) async {
    final dir = await Store.scratch();
    final outs = <String>[];
    final before = <String, int>{};
    for (var i = 0; i < files.length; i++) {
      final f = files[i];
      ctx.progress('Compressing ${i + 1} of ${files.length}…', i / files.length);
      final fmt = toJpg ? 'jpg' : _extFor(f);
      final out = p.join(dir.path, '${baseName(f)} small.$fmt');
      final r = mode == 'target'
          ? await fitUnder(f, out, int.parse(targetKb.text) * 1024, fmt)
          : await _n.image(f, out, format: fmt, quality: quality, maxSide: maxSide == 0 ? null : maxSide);
      final kept = await Store.keep(r.out, name: p.basename(r.out).replaceAll(RegExp(r'\.(png)$'), '.jpg'));
      outs.add(kept);
      before[kept] = File(f).lengthSync();
    }
    return JobResult(files: outs, before: before);
  }
}

class ResizeJob extends ToolJob {
  String mode = 'percent';
  double percent = 50;
  int side = 1600;
  final custom = TextEditingController();
  @override
  String get action => 'Resize';
  @override
  Widget options(BuildContext context, List<String> files) => Column(children: [
        OptionCard(
          title: 'Resize by',
          child: Choice<String>(value: mode, options: const {'percent': 'Percentage', 'side': 'Longest side'}, onChanged: (v) => update(() => mode = v)),
        ),
        const SizedBox(height: 12),
        if (mode == 'percent')
          OptionCard(
            title: '${percent.round()}% of the original',
            child: Slider(value: percent, min: 10, max: 95, divisions: 17, onChanged: (v) => update(() => percent = v)),
          )
        else
          OptionCard(
            title: 'Longest side in pixels',
            subtitle: 'The other side follows, so nothing is stretched.',
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Choice<int>(value: side, options: const {4096: '4096', 2048: '2048', 1600: '1600', 1280: '1280', 1080: '1080', 800: '800', 640: '640'}, onChanged: (v) => update(() {
                    side = v;
                    custom.clear();
                  })),
              const SizedBox(height: 10),
              TextField(
                controller: custom,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(hintText: 'Or type a size', suffixText: 'px'),
                onChanged: (v) => update(() => side = int.tryParse(v) ?? side),
              ),
            ]),
          ),
      ]);

  @override
  Future<JobResult> run(JobContext ctx, List<String> files) async {
    final dir = await Store.scratch();
    final outs = <String>[];
    for (var i = 0; i < files.length; i++) {
      final f = files[i];
      ctx.progress('Resizing ${i + 1} of ${files.length}…', i / files.length);
      final info = await _n.imageInfo(f);
      final longest = info.width > info.height ? info.width : info.height;
      final target = mode == 'percent' ? (longest * percent / 100).round() : side;
      final fmt = _extFor(f);
      final r = await _n.image(f, p.join(dir.path, '${baseName(f)} ${target}px.$fmt'), format: fmt, quality: .9, maxSide: target, keepMetadata: true);
      outs.add(await Store.keep(r.out));
    }
    return JobResult(files: outs);
  }
}

class ConvertJob extends ToolJob {
  String to = 'jpg';
  @override
  String get action => 'Convert';
  @override
  Widget options(BuildContext context, List<String> files) => OptionCard(
        title: 'Convert to',
        subtitle: switch (to) {
          'jpg' => 'Opens everywhere. Best for photos.',
          'png' => 'Lossless. Best for screenshots and graphics.',
          'heic' => 'Half the size of JPG at the same quality. Apple devices.',
          _ => 'Small files for the web.',
        },
        child: Choice<String>(
          value: to,
          options: {'jpg': 'JPG', 'png': 'PNG', if (Host.writesHeic) 'heic': 'HEIC', if (Host.writesWebp) 'webp': 'WEBP'},
          onChanged: (v) => update(() => to = v),
        ),
      );

  @override
  Future<JobResult> run(JobContext ctx, List<String> files) async {
    final dir = await Store.scratch();
    final outs = <String>[];
    for (var i = 0; i < files.length; i++) {
      final f = files[i];
      ctx.progress('Converting ${i + 1} of ${files.length}…', i / files.length);
      final r = await _n.image(f, p.join(dir.path, '${baseName(f)}.$to'), format: to, quality: .9, keepMetadata: true);
      outs.add(await Store.keep(r.out));
    }
    return JobResult(files: outs);
  }
}

class StripMetadataJob extends ToolJob {
  @override
  String get action => 'Remove location & details';
  @override
  Widget options(BuildContext context, List<String> files) => const OptionCard(
        title: 'Before you share',
        child: Text('Photos carry where they were taken, the date and the phone model. This makes clean copies without any of it. The picture looks the same.'),
      );
  @override
  Future<JobResult> run(JobContext ctx, List<String> files) async {
    final dir = await Store.scratch();
    final outs = <String>[];
    var located = 0;
    for (var i = 0; i < files.length; i++) {
      final f = files[i];
      ctx.progress('Cleaning ${i + 1} of ${files.length}…', i / files.length);
      if ((await _n.imageInfo(f)).hasLocation) located++;
      final fmt = _extFor(f);
      final r = await _n.image(f, p.join(dir.path, '${baseName(f)} clean.$fmt'), format: fmt, quality: .95);
      outs.add(await Store.keep(r.out));
    }
    return JobResult(
      files: outs,
      message: located == 0 ? (files.length == 1 ? 'This photo had no location. Other details were removed.' : 'None of these photos had a location. Other details were removed.') : 'Location removed from $located photo${located == 1 ? '' : 's'}.',
    );
  }
}

class CropJob extends ToolJob {
  @override
  String get action => 'Crop & rotate';
  @override
  Future<JobResult> run(JobContext ctx, List<String> files) async {
    final f = files.first;
    // The cropper can't read HEIC everywhere: hand it a JPG copy.
    final dir = await Store.scratch();
    final src = (await _n.image(f, p.join(dir.path, 'src.jpg'), format: 'jpg', quality: .95, keepMetadata: true)).out;
    // Desktop has no system cropper: OffDoc's own crop screen does the same job.
    final cropped = Host.isDesktop
        ? await cropOnDesktop(src)
        : (await ImageCropper().cropImage(
            sourcePath: src,
            compressQuality: 92,
            uiSettings: [
              AndroidUiSettings(toolbarTitle: 'Crop', toolbarColor: Brand.ink, toolbarWidgetColor: Colors.white, activeControlsWidgetColor: Brand.accent, lockAspectRatio: false),
              IOSUiSettings(title: 'Crop', aspectRatioLockEnabled: false, resetAspectRatioEnabled: true),
            ],
          ))
            ?.path;
    if (cropped == null) throw JobFailure('cancelled', 'Cropping was cancelled.');
    final out = p.join(dir.path, '${baseName(f)} cropped.jpg');
    await File(cropped).copy(out);
    return JobResult(files: [await Store.keep(out)]);
  }
}

class OcrJob extends ToolJob {
  String script = 'latin';
  @override
  String get action => 'Get text';
  @override
  bool get reorderable => true;
  @override
  Widget options(BuildContext context, List<String> files) => OptionCard(
        title: 'Writing',
        subtitle: 'Reads printed text on this ${Host.device}. Nothing is uploaded.',
        child: Choice<String>(
          value: script,
          options: const {'latin': 'English and other Latin-alphabet languages', 'devanagari': 'Hindi / Devanagari'},
          onChanged: (v) => update(() => script = v),
        ),
      );
  @override
  Future<JobResult> run(JobContext ctx, List<String> files) async {
    return JobResult(text: await recognise(files, script, ctx), textTitle: 'Text from image');
  }
}

Future<String> recognise(List<String> images, String script, [JobContext? ctx]) async {
  final dir = await Store.scratch();
  final parts = <String>[];
  for (var i = 0; i < images.length; i++) {
    ctx?.progress('Reading ${i + 1} of ${images.length}…', i / images.length);
    // Upright JPG, at a size the reader likes.
    final src = (await _n.image(images[i], p.join(dir.path, 'o$i.jpg'), format: 'jpg', quality: .9, maxSide: 3000)).out;
    parts.add(await _n.ocr([src], script: script));
  }
  return parts.join('\n\n');
}
