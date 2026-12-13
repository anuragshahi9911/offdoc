import 'dart:math' as math;
import 'dart:io';

import 'package:lucide_icons_flutter/lucide_icons_500.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../core/files.dart';
import '../core/native.dart';
import 'common.dart';
import 'theme.dart';

/// One photographed page: OffDoc finds its corners, you can drag them, then it is straightened
/// and cleaned on the phone. Returns the cleaned page's path, or null to drop the photo.
Future<String?> adjustPage(BuildContext context, String photo) =>
    Navigator.of(context).push<String>(MaterialPageRoute(builder: (_) => PageAdjustPage(photo: photo)));

class PageAdjustPage extends StatefulWidget {
  const PageAdjustPage({super.key, required this.photo});
  final String photo;
  @override
  State<PageAdjustPage> createState() => _PageAdjustPageState();
}

class _PageAdjustPageState extends State<PageAdjustPage> {
  /// tl, tr, br, bl as fractions of the photo.
  List<Offset>? corners;
  Size? photoSize;
  String mode = 'clean';
  bool busy = false;
  int? dragging;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    // Size for laying out the handles, and the detected corners, in parallel and off the UI thread.
    final sizeFuture = _imageSize(widget.photo);
    const frame = [.06, .06, .94, .06, .94, .94, .06, .94];
    var detected = await Native.instance.detectPage(widget.photo).catchError((_) => frame);
    // No clear page in the photo gives odd shapes; start from the whole photo instead.
    if (!plausiblePage(detected)) detected = frame;
    final size = await sizeFuture;
    if (!mounted) return;
    setState(() {
      photoSize = size;
      corners = [for (var i = 0; i < 8; i += 2) Offset(detected[i], detected[i + 1])];
    });
  }

  static Future<Size> _imageSize(String path) async {
    final info = await Native.instance.imageInfo(path);
    return Size(info.width.toDouble(), info.height.toDouble());
  }

  Future<void> _use() async {
    setState(() => busy = true);
    try {
      final dir = await Store.scratch();
      final out = await Native.instance.warpPage(
        widget.photo,
        [for (final c in corners!) ...[c.dx, c.dy]],
        p.join(dir.path, '${p.basenameWithoutExtension(widget.photo)}-page.jpg'),
        mode: mode,
      );
      if (mounted) Navigator.of(context).pop(out);
    } catch (e) {
      if (mounted) {
        setState(() => busy = false);
        toast(context, 'Couldn\'t straighten this page: $e', error: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context);
    return Scaffold(
      backgroundColor: const Color(0xFF151A17),
      appBar: AppBar(
        backgroundColor: const Color(0xFF151A17),
        foregroundColor: Colors.white,
        iconTheme: const IconThemeData(color: Colors.white),
        title: Text('Adjust the page', style: manrope(18, 700, color: Colors.white)),
      ),
      body: corners == null || photoSize == null
          ? const Center(child: CircularProgressIndicator())
          : LayoutBuilder(builder: (context, box) {
              // The photo fitted inside the space, with the corner handles drawn on top.
              final fit = applyBoxFit(BoxFit.contain, photoSize!, Size(box.maxWidth - 32, box.maxHeight - 32)).destination;
              final origin = Offset((box.maxWidth - fit.width) / 2, (box.maxHeight - fit.height) / 2);
              Offset toView(Offset f) => origin + Offset(f.dx * fit.width, f.dy * fit.height);
              Offset toFrac(Offset v) => Offset(((v.dx - origin.dx) / fit.width).clamp(0, 1), ((v.dy - origin.dy) / fit.height).clamp(0, 1));
              final pts = corners!.map(toView).toList();
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanStart: (d) {
                  var best = 0;
                  for (var i = 1; i < 4; i++) {
                    if ((pts[i] - d.localPosition).distance < (pts[best] - d.localPosition).distance) best = i;
                  }
                  dragging = (pts[best] - d.localPosition).distance < 64 ? best : null;
                },
                onPanUpdate: (d) {
                  final i = dragging;
                  if (i == null) return;
                  setState(() => corners![i] = toFrac(d.localPosition));
                },
                onPanEnd: (_) => dragging = null,
                child: Stack(children: [
                  Positioned(
                    left: origin.dx,
                    top: origin.dy,
                    width: fit.width,
                    height: fit.height,
                    // Decoded at screen size only: a 12-megapixel photo stays cheap to show.
                    child: Image.file(File(widget.photo), fit: BoxFit.fill, cacheWidth: (fit.width * MediaQuery.devicePixelRatioOf(context)).round()),
                  ),
                  Positioned.fill(child: CustomPaint(painter: _QuadPainter(pts, t.pen, dragging))),
                ]),
              );
            }),
      bottomNavigationBar: SafeArea(
        child: Container(
          color: const Color(0xFF151A17),
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 14),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text('Drag the corners onto the page edges.', style: manrope(14, 500, color: Colors.white70)),
            const SizedBox(height: 12),
            Theme(
              data: buildTheme(Brightness.dark),
              child: Choice<String>(value: mode, options: const {'clean': 'Clean', 'gray': 'Grey', 'color': 'Colour'}, onChanged: (v) => setState(() => mode = v)),
            ),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    backgroundColor: Colors.transparent,
                    side: const BorderSide(color: Colors.white38),
                    minimumSize: const Size.fromHeight(52),
                  ),
                  onPressed: busy ? null : () => Navigator.of(context).pop(),
                  child: const Text('Skip photo'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton(
                  onPressed: busy || corners == null ? null : _use,
                  child: busy ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white)) : const Text('Use page'),
                ),
              ),
            ]),
          ]),
        ),
      ),
    );
  }
}

class _QuadPainter extends CustomPainter {
  _QuadPainter(this.pts, this.color, this.active);
  final List<Offset> pts;
  final Color color;
  final int? active;

  @override
  void paint(Canvas c, Size s) {
    final quad = Path()..addPolygon(pts, true);
    // Dim everything outside the page so the edges are easy to judge.
    c.drawPath(Path.combine(PathOperation.difference, Path()..addRect(Offset.zero & s), quad), Paint()..color = Colors.black.withValues(alpha: .45));
    c.drawPath(quad, Paint()
      ..color = const Color(0xFF9CC0F2)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5);
    for (final (i, pt) in pts.indexed) {
      c.drawCircle(pt, i == active ? 15 : 12, Paint()..color = Colors.white);
      c.drawCircle(pt, i == active ? 15 : 12, Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3);
    }
  }

  @override
  bool shouldRepaint(_QuadPainter old) => old.pts != pts || old.active != active;
}

/// Leading icon for the scan buttons.
const scanIcon = LucideIcons500.scanLine;

/// Whether 4 corners (x, y pairs as fractions, clockwise from top-left) look like a photographed page:
/// a convex shape covering at least 15% of the photo, opposite edges within 2x of each other, and no corner
/// sharper than 35° or flatter than 145°.
bool plausiblePage(List<double> c) {
  if (c.length != 8) return false;
  final p = [for (var i = 0; i < 8; i += 2) Offset(c[i], c[i + 1])];
  var area = 0.0;
  for (var i = 0; i < 4; i++) {
    final a = p[i], b = p[(i + 1) % 4];
    area += a.dx * b.dy - b.dx * a.dy;
  }
  area = area.abs() / 2;
  if (area < .15) return false;
  // Opposite edges of a photographed page differ by perspective only, never by 2x or more.
  double len(int i) => (p[(i + 1) % 4] - p[i]).distance;
  for (final (a, b) in [(0, 2), (1, 3)]) {
    final r = math.max(len(a), len(b)) / math.max(1e-6, math.min(len(a), len(b)));
    if (r > 2) return false;
  }
  double? sign;
  for (var i = 0; i < 4; i++) {
    final prev = p[(i + 3) % 4], cur = p[i], next = p[(i + 1) % 4];
    final u = prev - cur, v = next - cur;
    final cross = u.dx * v.dy - u.dy * v.dx;
    if (sign == null) {
      sign = cross.sign;
    } else if (cross.sign != sign) {
      return false; // not convex, or crossed over
    }
    final cos = (u.dx * v.dx + u.dy * v.dy) / (u.distance * v.distance);
    final deg = math.acos(cos.clamp(-1.0, 1.0)) * 180 / math.pi;
    if (deg < 35 || deg > 145) return false;
  }
  return true;
}
