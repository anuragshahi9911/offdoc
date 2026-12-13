import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:image_cropper/image_cropper.dart';
import 'package:lucide_icons_flutter/lucide_icons_500.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/files.dart';
import '../core/imaging.dart';
import '../core/native.dart';
import '../core/platform.dart';
import '../ui/common.dart';
import '../ui/crop_page.dart';
import '../ui/rect_picker.dart';
import '../ui/theme.dart';
import '../ui/tool_page.dart';

final _n = Native.instance;

String _ext(String f, {bool alpha = false}) => alpha || hasAlpha(f) ? 'png' : 'jpg';

// ---------- Form photo maker ----------

class PhotoPreset {
  const PhotoPreset(this.name, this.w, this.h, this.unit, this.dpi, this.minKb, this.maxKb, {this.note = ''});
  final String name, unit, note; // unit: px | mm | in
  final double w, h;
  final int dpi, minKb, maxKb;
  int get pxW => unit == 'px' ? w.round() : (unit == 'mm' ? w / 25.4 * dpi : w * dpi).round();
  int get pxH => unit == 'px' ? h.round() : (unit == 'mm' ? h / 25.4 * dpi : h * dpi).round();
}

const photoPresets = [
  PhotoPreset('Passport / visa 35×45 mm', 35, 45, 'mm', 300, 0, 200),
  PhotoPreset('US visa 2×2 in', 600, 600, 'px', 300, 0, 240),
  PhotoPreset('Exam photo 3.5×4.5 cm, 20–50 KB', 35, 45, 'mm', 100, 20, 50),
  PhotoPreset('Exam signature 4×2 cm, 10–20 KB', 40, 20, 'mm', 100, 10, 20),
  PhotoPreset('Square 600×600 px', 600, 600, 'px', 300, 0, 0),
  PhotoPreset('Custom', 0, 0, 'px', 300, 0, 0),
];

class FormPhotoJob extends ToolJob {
  PhotoPreset preset = photoPresets.first;
  final w = TextEditingController(text: '35'), h = TextEditingController(text: '45'), dpi = TextEditingController(text: '300');
  final minKb = TextEditingController(), maxKb = TextEditingController(text: '200');
  String unit = 'mm';
  bool cropFirst = true;

  void _apply(PhotoPreset p) {
    preset = p;
    if (p.name == 'Custom') return;
    unit = p.unit;
    w.text = _num(p.w);
    h.text = _num(p.h);
    dpi.text = '${p.dpi}';
    minKb.text = p.minKb == 0 ? '' : '${p.minKb}';
    maxKb.text = p.maxKb == 0 ? '' : '${p.maxKb}';
  }

  static String _num(double v) => v == v.roundToDouble() ? '${v.round()}' : '$v';

  (int, int) get pixels {
    final d = int.tryParse(dpi.text) ?? 300;
    final pw = PhotoPreset('', double.tryParse(w.text) ?? 0, double.tryParse(h.text) ?? 0, unit, d, 0, 0);
    return (pw.pxW, pw.pxH);
  }

  @override
  String get action => 'Make photo';
  @override
  String? check(List<String> files) {
    final (pw, ph) = pixels;
    if (pw < 16 || ph < 16) return 'Enter the size.';
    if (pw > 8000 || ph > 8000) return 'That size is too large.';
    final mn = int.tryParse(minKb.text) ?? 0, mx = int.tryParse(maxKb.text) ?? 0;
    if (mx > 0 && mn > mx) return 'The smallest size is above the largest.';
    return null;
  }

  @override
  Widget options(BuildContext context, List<String> files) {
    final (pw, ph) = pixels;
    return Column(children: [
      OptionCard(
        title: 'Size',
        subtitle: 'Check your form\'s rules: they change from form to form.',
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final p in photoPresets)
              ChoiceChip(
                label: Text(p.name),
                selected: preset == p,
                selectedColor: Brand.accent.withValues(alpha: .14),
                onSelected: (_) => update(() => _apply(p)),
              ),
          ]),
          const SizedBox(height: 14),
          Row(children: [
            Expanded(child: TextField(controller: w, keyboardType: const TextInputType.numberWithOptions(decimal: true), onChanged: (_) => update(() {}), decoration: const InputDecoration(labelText: 'Width'))),
            const Padding(padding: EdgeInsets.symmetric(horizontal: 8), child: Text('×')),
            Expanded(child: TextField(controller: h, keyboardType: const TextInputType.numberWithOptions(decimal: true), onChanged: (_) => update(() {}), decoration: const InputDecoration(labelText: 'Height'))),
          ]),
          const SizedBox(height: 10),
          Choice<String>(value: unit, options: const {'px': 'pixels', 'mm': 'mm', 'in': 'inches'}, onChanged: (v) => update(() => unit = v)),
          const SizedBox(height: 10),
          TextField(controller: dpi, keyboardType: TextInputType.number, onChanged: (_) => update(() {}), decoration: const InputDecoration(labelText: 'DPI', helperText: 'Usually 200 or 300')),
          const SizedBox(height: 8),
          Text('Result: $pw × $ph pixels', style: const TextStyle(fontWeight: FontWeight.w700)),
        ]),
      ),
      const SizedBox(height: 12),
      OptionCard(
        title: 'File size (KB)',
        child: Row(children: [
          Expanded(child: TextField(controller: minKb, keyboardType: TextInputType.number, onChanged: (_) => update(() {}), decoration: const InputDecoration(labelText: 'At least', hintText: 'Any'))),
          const SizedBox(width: 12),
          Expanded(child: TextField(controller: maxKb, keyboardType: TextInputType.number, onChanged: (_) => update(() {}), decoration: const InputDecoration(labelText: 'At most', hintText: 'Any'))),
        ]),
      ),
      const SizedBox(height: 12),
      Card(child: SwitchListTile(value: cropFirst, onChanged: (v) => update(() => cropFirst = v), title: const Text('Choose the crop myself'), subtitle: const Text('Otherwise the centre is used'))),
    ]);
  }

  @override
  Future<JobResult> run(JobContext ctx, List<String> files) async {
    final f = files.first;
    final (pw, ph) = pixels;
    final d = int.tryParse(dpi.text) ?? 300;
    final dir = await Store.scratch();
    var src = (await _n.image(f, p.join(dir.path, 'src.jpg'), quality: .97, maxSide: math.max(pw, ph) * 4)).out;
    if (cropFirst) {
      final c = Host.isDesktop
          ? await cropOnDesktop(src, aspect: pw / ph, quality: 97)
          : (await ImageCropper().cropImage(
              sourcePath: src,
              aspectRatio: CropAspectRatio(ratioX: pw.toDouble(), ratioY: ph.toDouble()),
              compressQuality: 97,
              uiSettings: [
                AndroidUiSettings(toolbarTitle: 'Crop', toolbarColor: Brand.ink, toolbarWidgetColor: Colors.white, activeControlsWidgetColor: Brand.accent, lockAspectRatio: true),
                IOSUiSettings(title: 'Crop', aspectRatioLockEnabled: true, resetAspectRatioEnabled: false, aspectRatioPickerButtonHidden: true),
              ],
            ))
              ?.path;
      if (c == null) throw JobFailure('cancelled', 'Cropping was cancelled.');
      src = c;
    }
    final mn = (int.tryParse(minKb.text) ?? 0) * 1024, mx = (int.tryParse(maxKb.text) ?? 0) * 1024;
    final out = p.join(dir.path, '${baseName(f)} ${pw}x$ph.jpg');
    ctx.progress('Fitting the size…');
    var lo = .1, hi = .97, best = -1.0;
    ImageResult r = await _n.image(src, out, quality: hi, width: pw, height: ph, dpi: d);
    if (mx > 0 && r.bytes > mx) {
      for (var i = 0; i < 8; i++) {
        final q = (lo + hi) / 2;
        r = await _n.image(src, out, quality: q, width: pw, height: ph, dpi: d);
        if (r.bytes <= mx) {
          best = q;
          lo = q;
        } else {
          hi = q;
        }
      }
      if (best < 0) throw JobFailure('tooSmall', 'Can\'t get $pw×$ph under ${mx ~/ 1024} KB. Try a larger KB limit.');
      r = await _n.image(src, out, quality: best, width: pw, height: ph, dpi: d);
    }
    String? note;
    if (mn > 0 && r.bytes < mn) note = 'The photo is ${niceSize(r.bytes)}, under the ${mn ~/ 1024} KB minimum, even at full quality. Most forms still accept it; if not, use a larger size.';
    final kept = await Store.keep(r.out);
    return JobResult(files: [kept], message: note ?? '$pw × $ph px, $d DPI, ${niceSize(r.bytes)}.');
  }
}

// ---------- Signature, background, text, frame ----------

class SignatureJob extends ToolJob {
  double threshold = .6;
  int ink = 0xFF1B2A6B;
  bool useForSigning = true;
  @override
  String get action => 'Clean signature';
  @override
  Widget options(BuildContext context, List<String> files) => Column(children: [
        OptionCard(
          title: 'Ink colour',
          child: Choice<int>(value: ink, options: const {0xFF1B2A6B: 'Blue', 0xFF111111: 'Black', 0xFF000000: 'Pure black'}, onChanged: (v) => update(() => ink = v)),
        ),
        const SizedBox(height: 12),
        OptionCard(
          title: 'Strength',
          subtitle: 'Raise it if thin strokes vanish; lower it if paper marks show.',
          child: Slider(value: threshold, min: .35, max: .85, onChanged: (v) => update(() => threshold = v)),
        ),
        const SizedBox(height: 12),
        Card(child: SwitchListTile(value: useForSigning, onChanged: (v) => update(() => useForSigning = v), title: const Text('Use it in "Sign PDF"'))),
      ]);
  @override
  Future<JobResult> run(JobContext ctx, List<String> files) async {
    final f = files.first;
    ctx.progress('Cleaning…');
    final img = await loadUpright(f, maxSide: 1800, alpha: false);
    final clean = await cleanSignature(img, threshold: threshold, ink: Color(ink));
    final dir = await Store.scratch();
    final r = await saveImage(clean, p.join(dir.path, '${baseName(f)} signature.png'), format: 'png');
    if (useForSigning) await File(r.out).copy(p.join((await getApplicationSupportDirectory()).path, 'signature.png'));
    return JobResult(files: [await Store.keep(r.out)], message: useForSigning ? 'Saved as your signature for "Sign PDF" too.' : null);
  }
}

class RemoveBackgroundJob extends ToolJob {
  bool crop = true;
  String background = 'none';
  @override
  String get action => 'Remove background';
  @override
  Widget options(BuildContext context, List<String> files) => Column(children: [
        OptionCard(
          title: 'New background',
          child: Choice<String>(value: background, options: const {'none': 'See-through', 'white': 'White', 'blue': 'Blue', 'grey': 'Grey'}, onChanged: (v) => update(() => background = v)),
        ),
        const SizedBox(height: 12),
        Card(child: SwitchListTile(value: crop, onChanged: (v) => update(() => crop = v), title: const Text('Trim to the subject'))),
      ]);
  @override
  Future<JobResult> run(JobContext ctx, List<String> files) async {
    final outs = <String>[];
    for (final (i, f) in files.indexed) {
      ctx.progress('Cutting out ${i + 1} of ${files.length}…', i / files.length);
      final dir = await Store.scratch();
      var r = await _n.removeBackground(f, p.join(dir.path, '${baseName(f)} cutout.png'), crop: crop);
      if (background != 'none') {
        final img = await loadUpright(r.out, alpha: true);
        final color = switch (background) { 'blue' => const Color(0xFF3B82F6), 'grey' => const Color(0xFFD9D9D9), _ => const Color(0xFFFFFFFF) };
        final flat = await render(img.width, img.height, (c) {
          c.drawColor(color, BlendMode.src);
          c.drawImage(img, Offset.zero, Paint());
        });
        r = await saveImage(flat, p.join(dir.path, '${baseName(f)} new background.jpg'), quality: .92);
      }
      outs.add(await Store.keep(r.out));
    }
    return JobResult(files: outs);
  }
}

class TextOnImageJob extends ToolJob {
  final text = TextEditingController(text: '© ');
  String position = 'br';
  double size = .05, opacity = .85;
  int color = 0xFFFFFFFF;
  @override
  String get action => 'Add text';
  @override
  String? check(List<String> files) => text.text.trim().isEmpty ? 'Type the text.' : null;
  @override
  Widget options(BuildContext context, List<String> files) => Column(children: [
        OptionCard(title: 'Text', child: TextField(controller: text, onChanged: (_) => update(() {}))),
        const SizedBox(height: 12),
        OptionCard(
          title: 'Where',
          child: Choice<String>(
            value: position,
            options: const {'tl': 'Top left', 't': 'Top', 'tr': 'Top right', 'c': 'Centre', 'bl': 'Bottom left', 'b': 'Bottom', 'br': 'Bottom right', 'tile': 'All over'},
            onChanged: (v) => update(() => position = v),
          ),
        ),
        const SizedBox(height: 12),
        OptionCard(
          title: 'Look',
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Choice<int>(value: color, options: const {0xFFFFFFFF: 'White', 0xFF111111: 'Black', 0xFFFF5B1F: 'Orange', 0xFFD92D20: 'Red'}, onChanged: (v) => update(() => color = v)),
            const SizedBox(height: 8),
            Text('Size ${(size * 100).round()}%'),
            Slider(value: size, min: .02, max: .15, onChanged: (v) => update(() => size = v)),
            Text('Strength ${(opacity * 100).round()}%'),
            Slider(value: opacity, min: .1, max: 1, onChanged: (v) => update(() => opacity = v)),
          ]),
        ),
      ]);
  @override
  Future<JobResult> run(JobContext ctx, List<String> files) async {
    final outs = <String>[];
    for (final (i, f) in files.indexed) {
      ctx.progress('Writing on ${i + 1} of ${files.length}…', i / files.length);
      final img = await textOn(await loadUpright(f), text.text.trim(), position: position, size: size, color: Color(color), opacity: opacity);
      final dir = await Store.scratch();
      outs.add(await Store.keep((await saveImage(img, p.join(dir.path, '${baseName(f)} text.${_ext(f)}'), format: _ext(f), quality: .92)).out));
    }
    return JobResult(files: outs);
  }
}

class FrameJob extends ToolJob {
  double border = .03, radius = 0;
  int color = 0xFFFFFFFF;
  @override
  String get action => 'Add frame';
  @override
  Widget options(BuildContext context, List<String> files) => Column(children: [
        OptionCard(
          title: 'Border',
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Slider(value: border, max: .2, onChanged: (v) => update(() => border = v)),
            Choice<int>(value: color, options: const {0xFFFFFFFF: 'White', 0xFF111111: 'Black', 0xFFF6F5F1: 'Cream', 0x00000000: 'None'}, onChanged: (v) => update(() => color = v)),
          ]),
        ),
        const SizedBox(height: 12),
        OptionCard(title: 'Rounded corners', child: Slider(value: radius, max: .25, onChanged: (v) => update(() => radius = v))),
      ]);
  @override
  Future<JobResult> run(JobContext ctx, List<String> files) async {
    final outs = <String>[];
    for (final (i, f) in files.indexed) {
      ctx.progress('Framing ${i + 1} of ${files.length}…', i / files.length);
      final img = await frame(await loadUpright(f), border: border, radius: radius, color: Color(color));
      final alpha = radius > 0 && (color >> 24) == 0 || hasAlpha(f);
      final dir = await Store.scratch();
      outs.add(await Store.keep((await saveImage(img, p.join(dir.path, '${baseName(f)} framed.${alpha ? 'png' : 'jpg'}'), format: alpha ? 'png' : 'jpg', quality: .92)).out));
    }
    return JobResult(files: outs);
  }
}

// ---------- Combining ----------

class JoinJob extends ToolJob {
  bool vertical = true;
  double gap = 0;
  @override
  String get action => 'Join images';
  @override
  bool get reorderable => true;
  @override
  Widget options(BuildContext context, List<String> files) => Column(children: [
        OptionCard(
          title: 'Direction',
          child: Choice<bool>(value: vertical, options: const {true: 'Top to bottom', false: 'Side by side'}, onChanged: (v) => update(() => vertical = v)),
        ),
        const SizedBox(height: 12),
        OptionCard(title: 'Space between', child: Slider(value: gap, max: .05, onChanged: (v) => update(() => gap = v))),
      ]);
  @override
  Future<JobResult> run(JobContext ctx, List<String> files) async {
    final imgs = <ui.Image>[];
    for (final (i, f) in files.indexed) {
      ctx.progress('Loading ${i + 1} of ${files.length}…', i / files.length);
      imgs.add(await loadUpright(f, maxSide: 2400));
    }
    ctx.progress('Joining…');
    final out = await join(imgs, vertical: vertical, gap: gap);
    final dir = await Store.scratch();
    return JobResult(files: [await Store.keep((await saveImage(out, p.join(dir.path, 'Joined.jpg'), quality: .9)).out)]);
  }
}

class CollageJob extends ToolJob {
  int columns = 0;
  bool crop = true;
  double gap = .015;
  @override
  String get action => 'Make collage';
  @override
  bool get reorderable => true;
  @override
  Widget options(BuildContext context, List<String> files) => Column(children: [
        OptionCard(title: 'Columns', child: Choice<int>(value: columns, options: const {0: 'Auto', 1: '1', 2: '2', 3: '3', 4: '4'}, onChanged: (v) => update(() => columns = v))),
        const SizedBox(height: 12),
        OptionCard(
          title: 'Pictures',
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Choice<bool>(value: crop, options: const {true: 'Fill squares', false: 'Show whole'}, onChanged: (v) => update(() => crop = v)),
            const SizedBox(height: 8),
            const Text('Space between'),
            Slider(value: gap, max: .05, onChanged: (v) => update(() => gap = v)),
          ]),
        ),
      ]);
  @override
  Future<JobResult> run(JobContext ctx, List<String> files) async {
    final imgs = <ui.Image>[];
    for (final (i, f) in files.indexed) {
      ctx.progress('Loading ${i + 1} of ${files.length}…', i / files.length);
      imgs.add(await loadUpright(f, maxSide: 1600));
    }
    final out = await collage(imgs, columns: columns == 0 ? null : columns, crop: crop, gap: gap);
    final dir = await Store.scratch();
    return JobResult(files: [await Store.keep((await saveImage(out, p.join(dir.path, 'Collage.jpg'), quality: .9)).out)]);
  }
}

class SplitImageJob extends ToolJob {
  int rows = 1, cols = 3;
  @override
  String get action => 'Split';
  @override
  Widget options(BuildContext context, List<String> files) => Column(children: [
        OptionCard(
          title: 'Grid',
          subtitle: '1 × 3 makes a panorama for Instagram; 3 × 3 a full grid.',
          child: Column(children: [
            Row(children: [const SizedBox(width: 70, child: Text('Rows')), Expanded(child: Choice<int>(value: rows, options: const {1: '1', 2: '2', 3: '3', 4: '4'}, onChanged: (v) => update(() => rows = v)))]),
            const SizedBox(height: 10),
            Row(children: [const SizedBox(width: 70, child: Text('Columns')), Expanded(child: Choice<int>(value: cols, options: const {1: '1', 2: '2', 3: '3', 4: '4'}, onChanged: (v) => update(() => cols = v)))]),
          ]),
        ),
      ]);
  @override
  String? check(List<String> files) => rows * cols < 2 ? 'Choose at least 2 pieces.' : null;
  @override
  Future<JobResult> run(JobContext ctx, List<String> files) async {
    final f = files.first;
    final pieces = await splitGrid(await loadUpright(f, maxSide: 4000), rows, cols);
    final dir = await Store.scratch();
    final outs = <String>[];
    for (final (i, img) in pieces.indexed) {
      ctx.progress('Saving piece ${i + 1} of ${pieces.length}…', i / pieces.length);
      outs.add(await Store.keep((await saveImage(img, p.join(dir.path, '${baseName(f)} ${i + 1}.${_ext(f)}'), format: _ext(f), quality: .93)).out));
    }
    return JobResult(files: outs);
  }
}

class GifJob extends ToolJob {
  double seconds = .6;
  int size = 600;
  @override
  String get action => 'Make GIF';
  @override
  bool get reorderable => true;
  @override
  Widget options(BuildContext context, List<String> files) => Column(children: [
        OptionCard(title: 'Each picture shows for ${seconds.toStringAsFixed(1)} s', child: Slider(value: seconds, min: .1, max: 3, onChanged: (v) => update(() => seconds = v))),
        const SizedBox(height: 12),
        OptionCard(title: 'Size', child: Choice<int>(value: size, options: const {320: 'Small', 600: 'Medium', 900: 'Large'}, onChanged: (v) => update(() => size = v))),
      ]);
  @override
  Future<JobResult> run(JobContext ctx, List<String> files) async {
    final imgs = <ui.Image>[];
    for (final (i, f) in files.indexed) {
      ctx.progress('Loading ${i + 1} of ${files.length}…', i / files.length);
      imgs.add(await loadUpright(f, maxSide: size * 2));
    }
    ctx.progress('Making the GIF…');
    final dir = await Store.scratch();
    final out = p.join(dir.path, 'Animation.gif');
    await makeGif(imgs, out, delayMs: (seconds * 1000).round(), maxSide: size);
    return JobResult(files: [await Store.keep(out)]);
  }
}

// ---------- Reading ----------

class ScanQrJob extends ToolJob {
  @override
  String get action => 'Read code';
  @override
  Future<JobResult> run(JobContext ctx, List<String> files) async {
    final codes = await _n.barcodes(files.first);
    if (codes.isEmpty) throw JobFailure('none', 'No QR code or barcode found. Try a sharper, closer photo.');
    return JobResult(text: codes.map((c) => c.value).join('\n\n'), textTitle: codes.length == 1 ? '${codes.first.type} code' : '${codes.length} codes');
  }
}

class PhotoDetailsJob extends ToolJob {
  @override
  String get action => 'Show details';
  @override
  Future<JobResult> run(JobContext ctx, List<String> files) async {
    final m = readableMeta(await _n.imageMeta(files.first));
    return JobResult(custom: (_) => _DetailsPage(path: files.first, meta: m));
  }
}

/// Photo details in plain words: no raw EXIF codes or fractions like "72/1" or "4200/1000".
Map<String, String> readableMeta(Map<String, String> raw) {
  String? num(String v) {
    final t = v.replaceAll(RegExp(r'[^0-9./-]'), '');
    final parts = t.split('/');
    final double? x = parts.length == 2 ? (double.tryParse(parts[0]) ?? 0) / (double.tryParse(parts[1]) ?? 0) : double.tryParse(t);
    if (x == null || x.isNaN || x.isInfinite) return null;
    final s = x.toStringAsFixed(x == x.roundToDouble() ? 0 : (x.abs() < 10 ? 1 : 0));
    return s;
  }

  final out = <String, String>{};
  for (final e in raw.entries) {
    final v = e.value.trim();
    if (v.isEmpty) continue;
    switch (e.key) {
      case 'Orientation':
        final o = switch (v) { '3' => 'Upside down', '6' => 'Turned 90° right', '8' => 'Turned 90° left', '2' || '4' || '5' || '7' => 'Mirrored', _ => null };
        if (o != null) out['Turned'] = o; // upright photos (0 or 1) need no line
      case 'DPI':
        final n = num(v);
        if (n != null) out['DPI'] = n;
      case 'Aperture':
        final n = num(v.replaceFirst('f/', ''));
        if (n != null) out['Aperture'] = 'f/$n';
      case 'Focal length':
        final n = num(v.replaceAll('mm', ''));
        if (n != null) out['Focal length'] = '$n mm';
      case 'Altitude':
        final n = num(v.replaceAll('m', ''));
        if (n != null) out['Altitude'] = '$n m';
      case 'Exposure':
        final t = v.replaceAll(RegExp(r'\s*s$'), '');
        final parts = t.split('/');
        final x = parts.length == 2 ? (double.tryParse(parts[0]) ?? 0) / (double.tryParse(parts[1]) ?? 1) : double.tryParse(t);
        if (x != null && x > 0) out['Exposure'] = x < 1 ? '1/${(1 / x).round()} s' : '${num('$x')} s';
      default:
        out[e.key] = v;
    }
  }
  return out;
}

class _DetailsPage extends StatelessWidget {
  const _DetailsPage({required this.path, required this.meta});
  final String path;
  final Map<String, String> meta;
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(p.basename(path))),
        body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: [
          ClipRRect(borderRadius: BorderRadius.circular(16), child: Image.file(File(path), height: 220, fit: BoxFit.cover, cacheWidth: 900, errorBuilder: (_, _, _) => const SizedBox())),
          const SizedBox(height: 12),
          if (meta.containsKey('Location'))
            Card(
              color: const Color(0xFFFFF4D6),
              child: ListTile(
                leading: const Icon(LucideIcons500.mapPin, color: Color(0xFFB54708)),
                title: const Text('This photo shows where it was taken'),
                subtitle: Text('${meta['Location']}. Use "Remove location" before sharing.'),
              ),
            ),
          Card(
            child: Column(children: [
              ListTile(dense: true, title: const Text('File size'), trailing: Text(niceSize(File(path).lengthSync()))),
              if (!meta.keys.any((k) => const {'Taken', 'Camera make', 'Camera model', 'Location'}.contains(k)))
                const ListTile(dense: true, title: Text('No camera, date or location details are saved in this picture.')),
              for (final e in meta.entries)
                ListTile(
                  dense: true,
                  title: Text(e.key),
                  trailing: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 220), child: Text(e.value, textAlign: TextAlign.end)),
                  onLongPress: () {
                    Clipboard.setData(ClipboardData(text: e.value));
                    toast(context, 'Copied.');
                  },
                ),
            ]),
          ),
        ]),
      );
}

class PaletteJob extends ToolJob {
  @override
  String get action => 'Find colours';
  @override
  Future<JobResult> run(JobContext ctx, List<String> files) async {
    final colors = await palette(await loadUpright(files.first, maxSide: 800));
    return JobResult(custom: (_) => _PalettePage(path: files.first, colors: colors));
  }
}

String hex(Color c) => '#${((c.r * 255).round() << 16 | (c.g * 255).round() << 8 | (c.b * 255).round()).toRadixString(16).padLeft(6, '0').toUpperCase()}';

class _PalettePage extends StatelessWidget {
  const _PalettePage({required this.path, required this.colors});
  final String path;
  final List<Color> colors;
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Colours')),
        body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: [
          ClipRRect(borderRadius: BorderRadius.circular(16), child: Image.file(File(path), height: 200, fit: BoxFit.cover, cacheWidth: 900)),
          const SizedBox(height: 12),
          Text('Tap a colour to copy its code.', style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 8),
          for (final c in colors)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Card(
                child: ListTile(
                  leading: Container(width: 44, height: 44, decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(10), border: Border.all(color: Brand.line))),
                  title: Text(hex(c), style: const TextStyle(fontWeight: FontWeight.w700, fontFamily: 'monospace')),
                  subtitle: Text('RGB ${(c.r * 255).round()}, ${(c.g * 255).round()}, ${(c.b * 255).round()}'),
                  trailing: const Icon(LucideIcons500.copy),
                  onTap: () {
                    Clipboard.setData(ClipboardData(text: hex(c)));
                    toast(context, 'Copied ${hex(c)}');
                  },
                ),
              ),
            ),
        ]),
      );
}

// ---------- Screens with a live preview ----------

/// Brightness, contrast, colour, black & white, flip and rotate, with a live preview.
class AdjustPage extends StatefulWidget {
  const AdjustPage({super.key, required this.tool, this.initial = const []});
  final ToolDef tool;
  final List<String> initial;
  @override
  State<AdjustPage> createState() => _AdjustPageState();
}

class _AdjustPageState extends State<AdjustPage> {
  String? path;
  ui.Image? preview;
  double brightness = 0, contrast = 1, saturation = 1, warmth = 0;
  bool sepia = false, flipH = false, flipV = false, busy = false;
  int turns = 0;

  @override
  void initState() {
    super.initState();
    final f = widget.initial.where((x) => kindOf(x) == FileKind.image).firstOrNull;
    if (f != null) _load(f);
  }

  Future<void> _load(String f) async {
    final img = await loadUpright(f, maxSide: 1200);
    setState(() {
      path = f;
      preview = img;
    });
  }

  List<double> get matrix => adjustMatrix(brightness: brightness, contrast: contrast, saturation: saturation, warmth: warmth, sepia: sepia);

  Future<void> _save() async {
    setState(() => busy = true);
    final sw = Stopwatch()..start();
    try {
      final full = await adjust(await loadUpright(path!), matrix, flipH: flipH, flipV: flipV, turns: turns);
      final dir = await Store.scratch();
      final r = await saveImage(full, p.join(dir.path, '${baseName(path!)} edited.${_ext(path!)}'), format: _ext(path!), quality: .93);
      final kept = await Store.keep(r.out);
      if (mounted) await Navigator.of(context).push(MaterialPageRoute(builder: (_) => ResultPage(tool: widget.tool, result: JobResult(files: [kept]), elapsed: sw.elapsed)));
    } catch (e) {
      if (mounted) toast(context, 'Couldn\'t save: $e', error: true);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget _slider(String label, double v, double min, double max, ValueChanged<double> set) => Row(children: [
        SizedBox(width: 92, child: Text(label)),
        Expanded(child: Slider(value: v, min: min, max: max, onChanged: (x) => setState(() => set(x)))),
      ]);

  @override
  Widget build(BuildContext context) {
    if (path == null) {
      return Scaffold(
        appBar: AppBar(title: Text(widget.tool.title)),
        body: Center(
          child: FilledButton.icon(
            onPressed: () async {
              final f = await pickFor(context, Accept.image, photos: true);
              if (f.isNotEmpty) await _load(f.first);
            },
            icon: const Icon(LucideIcons500.images),
            label: const Text('Choose a photo'),
          ),
        ),
      );
    }
    final img = preview!;
    return Scaffold(
      appBar: AppBar(title: Text(widget.tool.title), actions: [
        TextButton(
          onPressed: () => setState(() {
            brightness = 0;
            contrast = saturation = 1;
            warmth = 0;
            sepia = flipH = flipV = false;
            turns = 0;
          }),
          child: const Text('Reset'),
        ),
      ]),
      body: Column(children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Center(
              child: RotatedBox(
                quarterTurns: turns,
                child: Transform.flip(
                  flipX: flipH,
                  flipY: flipV,
                  child: ColorFiltered(colorFilter: ColorFilter.matrix(matrix), child: RawImage(image: img, fit: BoxFit.contain)),
                ),
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(children: [
            _slider('Brightness', brightness, -.5, .5, (v) => brightness = v),
            _slider('Contrast', contrast, .5, 1.6, (v) => contrast = v),
            _slider('Colour', saturation, 0, 2, (v) => saturation = v),
            _slider('Warmth', warmth, -1, 1, (v) => warmth = v),
            Wrap(spacing: 8, children: [
              ActionChip(avatar: const Icon(LucideIcons500.rotateCw, size: 18), label: const Text('Rotate'), onPressed: () => setState(() => turns = (turns + 1) % 4)),
              FilterChip(avatar: const Icon(LucideIcons500.flipHorizontal2, size: 18), label: const Text('Flip left-right'), selected: flipH, onSelected: (v) => setState(() => flipH = v)),
              FilterChip(label: const Text('Flip up-down'), selected: flipV, onSelected: (v) => setState(() => flipV = v)),
              FilterChip(label: const Text('B&W'), selected: saturation == 0, onSelected: (v) => setState(() => saturation = v ? 0 : 1)),
              FilterChip(label: const Text('Sepia'), selected: sepia, onSelected: (v) => setState(() => sepia = v)),
            ]),
          ]),
        ),
      ]),
      bottomNavigationBar: SafeArea(
        minimum: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        child: FilledButton(onPressed: busy ? null : _save, child: busy ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white)) : const Text('Save')),
      ),
    );
  }
}

/// Blur, pixelate or black out faces, number plates and details.
class HidePartsPage extends StatefulWidget {
  const HidePartsPage({super.key, required this.tool, this.initial = const []});
  final ToolDef tool;
  final List<String> initial;
  @override
  State<HidePartsPage> createState() => _HidePartsPageState();
}

class _HidePartsPageState extends State<HidePartsPage> {
  String? path;
  ui.Image? preview;
  List<Rect> rects = [];
  String mode = 'blur';
  bool busy = false;

  @override
  void initState() {
    super.initState();
    final f = widget.initial.where((x) => kindOf(x) == FileKind.image).firstOrNull;
    if (f != null) _load(f);
  }

  Future<void> _load(String f) async {
    final img = await loadUpright(f, maxSide: 1400);
    setState(() {
      path = f;
      preview = img;
      rects = [];
    });
  }

  Future<void> _save() async {
    if (rects.isEmpty) return toast(context, 'Drag over the parts to hide.');
    setState(() => busy = true);
    final sw = Stopwatch()..start();
    try {
      final out = await hideRegions(await loadUpright(path!), rects, mode);
      final dir = await Store.scratch();
      final r = await saveImage(out, p.join(dir.path, '${baseName(path!)} hidden.jpg'), quality: .92);
      final kept = await Store.keep(r.out);
      if (mounted) await Navigator.of(context).push(MaterialPageRoute(builder: (_) => ResultPage(tool: widget.tool, result: JobResult(files: [kept]), elapsed: sw.elapsed)));
    } catch (e) {
      if (mounted) toast(context, 'Couldn\'t save: $e', error: true);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (path == null) {
      return Scaffold(
        appBar: AppBar(title: Text(widget.tool.title)),
        body: Center(
          child: FilledButton.icon(
            onPressed: () async {
              final f = await pickFor(context, Accept.image, photos: true);
              if (f.isNotEmpty) await _load(f.first);
            },
            icon: const Icon(LucideIcons500.images),
            label: const Text('Choose a photo'),
          ),
        ),
      );
    }
    final img = preview!;
    return Scaffold(
      appBar: AppBar(title: Text(widget.tool.title), actions: [
        IconButton(tooltip: 'Undo', icon: const Icon(LucideIcons500.undo2), onPressed: rects.isEmpty ? null : () => setState(() => rects = [...rects]..removeLast())),
      ]),
      // Nothing here scrolls: the photo fits the space left, so a finger on it always draws.
      body: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Choice<String>(value: mode, options: const {'blur': 'Blur', 'pixelate': 'Pixelate', 'black': 'Black box'}, onChanged: (v) => setState(() => mode = v)),
        const SizedBox(height: 8),
        Text('Drag over faces, number plates or details. Tap a box to move, resize or delete it.', style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 10),
        Expanded(child: Center(child: RectPicker(
          aspect: img.width / img.height,
          rects: rects,
          color: mode == 'black' ? Colors.black : Colors.white,
          fillOpacity: mode == 'black' ? .85 : .35,
          onChanged: (r) => setState(() => rects = r),
          child: RawImage(image: img, fit: BoxFit.fill),
        ))),
      ])),
      bottomNavigationBar: SafeArea(
        minimum: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        child: FilledButton(onPressed: busy ? null : _save, child: busy ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white)) : const Text('Save')),
      ),
    );
  }
}

/// Make a QR code from text, a link, Wi-Fi details or a phone number.
class QrMakerPage extends StatefulWidget {
  const QrMakerPage({super.key, required this.tool});
  final ToolDef tool;
  @override
  State<QrMakerPage> createState() => _QrMakerPageState();
}

class _QrMakerPageState extends State<QrMakerPage> {
  String kind = 'text';
  final a = TextEditingController(), b = TextEditingController();
  ui.Image? qr;
  bool busy = false;

  String get data => switch (kind) {
        'wifi' => 'WIFI:T:WPA;S:${a.text.replaceAll(';', r'\;')};P:${b.text.replaceAll(';', r'\;')};;',
        'phone' => 'tel:${a.text.replaceAll(' ', '')}',
        'upi' => 'upi://pay?pa=${Uri.encodeComponent(a.text.trim())}${b.text.trim().isEmpty ? '' : '&pn=${Uri.encodeComponent(b.text.trim())}'}',
        _ => a.text,
      };

  Future<void> _refresh() async {
    if (a.text.trim().isEmpty) return setState(() => qr = null);
    try {
      final img = await qrImage(data, module: 6);
      if (mounted) setState(() => qr = img);
    } catch (_) {
      if (mounted) setState(() => qr = null);
    }
  }

  Future<void> _save() async {
    setState(() => busy = true);
    try {
      final img = await qrImage(data, module: 24);
      final dir = await Store.scratch();
      final r = await saveImage(img, p.join(dir.path, 'QR code.png'), format: 'png');
      final kept = await Store.keep(r.out);
      if (mounted) await Navigator.of(context).push(MaterialPageRoute(builder: (_) => ResultPage(tool: widget.tool, result: JobResult(files: [kept]), elapsed: Duration.zero)));
    } catch (e) {
      if (mounted) toast(context, 'That\'s too long for a QR code.', error: true);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(widget.tool.title)),
        body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: [
          Choice<String>(
            value: kind,
            options: const {'text': 'Text or link', 'wifi': 'Wi-Fi', 'phone': 'Phone', 'upi': 'UPI'},
            onChanged: (v) {
              setState(() => kind = v);
              _refresh();
            },
          ),
          const SizedBox(height: 12),
          TextField(
            controller: a,
            minLines: kind == 'text' ? 2 : 1,
            maxLines: kind == 'text' ? 5 : 1,
            onChanged: (_) => _refresh(),
            decoration: InputDecoration(labelText: switch (kind) { 'wifi' => 'Network name', 'phone' => 'Phone number', 'upi' => 'UPI ID (name@bank)', _ => 'Text or link' }),
          ),
          if (kind == 'wifi' || kind == 'upi') ...[
            const SizedBox(height: 10),
            TextField(controller: b, onChanged: (_) => _refresh(), decoration: InputDecoration(labelText: kind == 'wifi' ? 'Password' : 'Name (optional)')),
          ],
          const SizedBox(height: 20),
          Center(
            child: Container(
              width: 240,
              height: 240,
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16), border: Border.all(color: Brand.line)),
              child: qr == null
                  ? const Center(child: Text('Your QR code appears here'))
                  : Padding(padding: const EdgeInsets.all(8), child: RawImage(image: qr, filterQuality: FilterQuality.none)),
            ),
          ),
        ]),
        bottomNavigationBar: SafeArea(
          minimum: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: FilledButton(onPressed: busy || qr == null ? null : _save, child: const Text('Save QR code')),
        ),
      );
}
