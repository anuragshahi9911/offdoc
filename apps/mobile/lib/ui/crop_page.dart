import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:lucide_icons_flutter/lucide_icons_500.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../core/files.dart';
import '../core/native.dart';
import 'desktop.dart';
import 'theme.dart';

/// The crop-and-rotate screen on desktop, where the phone's system cropper (image_cropper) doesn't
/// exist. Drag the box or its corners; turn in quarter turns. [aspect] (width / height) locks the
/// box's shape. Returns a JPG of the chosen area, or null when cancelled. The pixels are cut in a
/// background isolate, so the window never stalls.
Future<String?> cropOnDesktop(String source, {double? aspect, int quality = 92}) async {
  final nav = appNavigator.currentState;
  if (nav == null) return null;
  return nav.push<String>(MaterialPageRoute(settings: const RouteSettings(name: viewerRoute), builder: (_) => _CropPage(source, aspect, quality)));
}

class _CropPage extends StatefulWidget {
  const _CropPage(this.source, this.aspect, this.quality);
  final String source;
  final double? aspect;
  final int quality;
  @override
  State<_CropPage> createState() => _CropPageState();
}

class _CropPageState extends State<_CropPage> {
  late String path = widget.source;
  Size? size; // pixels of the picture shown
  Rect box = const Rect.fromLTWH(0, 0, 1, 1); // fractions of the picture
  bool busy = false;
  int turns = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final info = await Native.instance.imageInfo(path);
    if (!mounted) return;
    setState(() {
      size = Size(info.width.toDouble(), info.height.toDouble());
      box = _initialBox();
    });
  }

  /// The largest box of the locked shape, centred; the whole picture otherwise.
  Rect _initialBox() {
    final a = widget.aspect, s = size;
    if (a == null || s == null) return const Rect.fromLTWH(0, 0, 1, 1);
    final pic = s.width / s.height;
    if (a > pic) {
      final h = pic / a;
      return Rect.fromLTWH(0, (1 - h) / 2, 1, h);
    }
    final w = a / pic;
    return Rect.fromLTWH((1 - w) / 2, 0, w, 1);
  }

  Future<void> _rotate() async {
    setState(() => busy = true);
    final dir = await Store.scratch();
    final r = await Native.instance.image(path, p.join(dir.path, 'turned.jpg'), quality: .97, rotate: 90, keepMetadata: false);
    if (!mounted) return;
    path = r.out;
    turns = (turns + 1) % 4;
    size = Size(r.width.toDouble(), r.height.toDouble());
    setState(() {
      box = _initialBox();
      busy = false;
    });
  }

  Future<void> _done() async {
    final s = size;
    if (s == null) return;
    setState(() => busy = true);
    final dir = await Store.scratch();
    final out = p.join(dir.path, '${p.basenameWithoutExtension(widget.source)} cropped.jpg');
    final rect = [
      (box.left * s.width).round(),
      (box.top * s.height).round(),
      math.max(1, (box.width * s.width).round()),
      math.max(1, (box.height * s.height).round()),
    ];
    try {
      await compute(_cropFile, (path, out, rect, widget.quality));
      if (mounted) Navigator.pop(context, out);
    } catch (e) {
      if (mounted) {
        setState(() => busy = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Couldn\'t crop this picture: $e')));
      }
    }
  }

  /// Moves the box, or one corner of it, keeping it inside the picture (and its shape, if locked).
  void _drag(int corner, Offset d, Size shown) {
    final dx = d.dx / shown.width, dy = d.dy / shown.height;
    var r = box;
    const min = .05;
    if (corner < 0) {
      r = r.shift(Offset(dx, dy));
      r = r.shift(Offset(-math.min(r.left, 0) - math.max(r.right - 1, 0), -math.min(r.top, 0) - math.max(r.bottom - 1, 0)));
    } else {
      var l = r.left, t = r.top, rt = r.right, b = r.bottom;
      if (corner == 0 || corner == 3) l = (l + dx).clamp(0, rt - min);
      if (corner == 1 || corner == 2) rt = (rt + dx).clamp(l + min, 1);
      if (corner == 0 || corner == 1) t = (t + dy).clamp(0, b - min);
      if (corner == 2 || corner == 3) b = (b + dy).clamp(t + min, 1);
      r = Rect.fromLTRB(l, t, rt, b);
      final a = widget.aspect;
      if (a != null && size != null) {
        // Keep the shape: height follows width (in pixels), from the fixed corner.
        final pic = size!.width / size!.height;
        var h = r.width * pic / a;
        if ((corner == 0 || corner == 1) ? r.bottom - h < 0 : r.top + h > 1) {
          h = (corner == 0 || corner == 1) ? r.bottom : 1 - r.top;
          final w = h * a / pic;
          r = (corner == 0 || corner == 3) ? Rect.fromLTRB(r.right - w, r.top, r.right, r.bottom) : Rect.fromLTWH(r.left, r.top, w, r.height);
        }
        r = (corner == 0 || corner == 1) ? Rect.fromLTRB(r.left, r.bottom - h, r.right, r.bottom) : Rect.fromLTWH(r.left, r.top, r.width, h);
      }
    }
    setState(() => box = r);
  }

  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context);
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: const Text('Crop', style: TextStyle(color: Colors.white)),
        actions: [
          IconButton(tooltip: 'Turn', onPressed: busy ? null : _rotate, icon: const Icon(LucideIcons500.rotateCw, color: Colors.white)),
          if (widget.aspect == null)
            IconButton(tooltip: 'Whole picture', onPressed: busy ? null : () => setState(() => box = const Rect.fromLTWH(0, 0, 1, 1)), icon: const Icon(LucideIcons500.maximize, color: Colors.white)),
          Padding(
            padding: const EdgeInsets.only(right: 12, left: 6),
            child: FilledButton(onPressed: busy || size == null ? null : _done, child: const Text('Done')),
          ),
        ],
      ),
      body: size == null
          ? const Center(child: CircularProgressIndicator())
          : Padding(
              padding: const EdgeInsets.all(24),
              child: Center(
                child: AspectRatio(
                  aspectRatio: size!.width / size!.height,
                  child: LayoutBuilder(builder: (c, k) {
                    final shown = Size(k.maxWidth, k.maxHeight);
                    final r = Rect.fromLTWH(box.left * shown.width, box.top * shown.height, box.width * shown.width, box.height * shown.height);
                    Widget handle(int corner, Offset at) => Positioned(
                          left: at.dx - 14,
                          top: at.dy - 14,
                          child: MouseRegion(
                            cursor: corner.isEven ? SystemMouseCursors.resizeUpLeftDownRight : SystemMouseCursors.resizeUpRightDownLeft,
                            child: GestureDetector(
                              onPanUpdate: (d) => _drag(corner, d.delta, shown),
                              child: Container(
                                width: 28,
                                height: 28,
                                decoration: BoxDecoration(color: t.pen, shape: BoxShape.circle, border: Border.all(color: Colors.white, width: 3)),
                              ),
                            ),
                          ),
                        );
                    return Stack(clipBehavior: Clip.none, children: [
                      Positioned.fill(child: Image.file(File(path), fit: BoxFit.fill, cacheWidth: math.min(size!.width.toInt(), 2400), gaplessPlayback: true)),
                      Positioned.fill(child: CustomPaint(painter: _Shade(r))),
                      Positioned.fromRect(
                        rect: r,
                        child: MouseRegion(
                          cursor: SystemMouseCursors.move,
                          child: GestureDetector(onPanUpdate: (d) => _drag(-1, d.delta, shown), child: const ColoredBox(color: Colors.transparent)),
                        ),
                      ),
                      handle(0, r.topLeft),
                      handle(1, r.topRight),
                      handle(2, r.bottomRight),
                      handle(3, r.bottomLeft),
                      if (busy) const Positioned.fill(child: Center(child: CircularProgressIndicator())),
                    ]);
                  }),
                ),
              ),
            ),
    );
  }
}

class _Shade extends CustomPainter {
  _Shade(this.r);
  final Rect r;
  @override
  void paint(Canvas c, Size s) {
    final outside = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & s)
      ..addRect(r);
    c.drawPath(outside, Paint()..color = Colors.black.withValues(alpha: .55));
    c.drawRect(r, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..color = Colors.white);
    final thin = Paint()
      ..strokeWidth = 1
      ..color = Colors.white.withValues(alpha: .5);
    for (var i = 1; i < 3; i++) {
      c.drawLine(Offset(r.left + r.width * i / 3, r.top), Offset(r.left + r.width * i / 3, r.bottom), thin);
      c.drawLine(Offset(r.left, r.top + r.height * i / 3), Offset(r.right, r.top + r.height * i / 3), thin);
    }
  }

  @override
  bool shouldRepaint(_Shade old) => old.r != r;
}

/// Runs in a background isolate: decode, cut, encode.
Future<void> _cropFile((String, String, List<int>, int) a) async {
  final (src, out, r, quality) = a;
  final decoded = img.decodeImage(await File(src).readAsBytes());
  if (decoded == null) throw StateError('unreadable');
  final x = r[0].clamp(0, decoded.width - 1), y = r[1].clamp(0, decoded.height - 1);
  final cut = img.copyCrop(decoded, x: x, y: y, width: math.min(r[2], decoded.width - x), height: math.min(r[3], decoded.height - y));
  await File(out).writeAsBytes(img.encodeJpg(cut, quality: quality));
}
