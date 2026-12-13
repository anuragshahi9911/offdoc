import 'dart:io';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:lucide_icons_flutter/lucide_icons_500.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:pdfrx/pdfrx.dart';

import '../core/files.dart';
import '../core/imaging.dart';
import '../core/native.dart';
import '../ui/common.dart';
import '../ui/rect_picker.dart' show oneFingerGestures;
import '../ui/theme.dart';
import '../ui/tool_page.dart';
import 'custom_pages.dart';
import 'sign_geometry.dart';

enum EditMode { text, highlight, whiteout, draw, picture }

/// Something placed on a page. Position and size are fractions of the page; [angle] is in radians,
/// clockwise. Text has no stored size: its box comes from the words and [size] (points).
class _Item {
  _Item(this.page, this.kind, {this.center = Offset.zero, this.box = Size.zero, this.text = '', this.size = 14, this.color = 0xFF111111, this.image, List<Offset>? stroke})
      : stroke = stroke ?? [];
  final int page;
  final EditMode kind;
  Offset center;
  Size box; // fractions of page width and height (pictures and boxes)
  double angle = 0;
  String text;
  double size;
  int color;
  final String? image;
  final List<Offset> stroke;

  bool get turns => kind == EditMode.text || kind == EditMode.picture;
  bool get keepsShape => kind == EditMode.text || kind == EditMode.picture;
}

/// Type on a PDF, highlight, white-out, draw and place pictures. Everything placed can be selected, moved,
/// resized, turned and removed; two fingers zoom. Pages stay sharp (vector).
class EditPdfPage extends StatefulWidget {
  const EditPdfPage({super.key, required this.tool, this.initial = const []});
  final ToolDef tool;
  final List<String> initial;
  @override
  State<EditPdfPage> createState() => _EditPdfPageState();
}

enum _Grip { none, move, corner, turn, newBox, stroke }

class _EditPdfPageState extends State<EditPdfPage> with OnePdf {
  final items = <_Item>[];
  final zoom = TransformationController();
  EditMode mode = EditMode.text;
  int page = 0;
  double textSize = 14;
  int ink = 0xFF111111;
  _Item? selected;
  bool busy = false;

  // The drag in progress.
  _Grip grip = _Grip.none;
  Offset dragFrom = Offset.zero; // pixels on the page
  Offset startCenter = Offset.zero;
  Size startBox = Size.zero;
  double startSize = 14, startAngle = 0, fingerAngle0 = 0;
  Offset fixedCorner = Offset.zero; // local pixels of the corner that stays put
  ({int sx, int sy}) corner = (sx: 1, sy: 1);

  @override
  void initState() {
    super.initState();
    zoom.addListener(() => setState(() {}));
    final first = widget.initial.where((f) => kindOf(f) == FileKind.pdf).firstOrNull;
    if (first != null) WidgetsBinding.instance.addPostFrameCallback((_) => loadPdf(first));
  }

  @override
  void dispose() {
    zoom.dispose();
    super.dispose();
  }

  double get _k => 1 / zoom.value.getMaxScaleOnAxis(); // handle sizes stay finger-sized when zoomed

  // Geometry in page pixels -------------------------------------------------------------------------------

  /// Half width and height of [e] in page pixels.
  Size _half(_Item e, Size pagePx, double ptScale) {
    if (e.kind == EditMode.text) {
      final tp = TextPainter(text: TextSpan(text: e.text, style: TextStyle(fontSize: e.size * ptScale, height: 1.2)), textDirection: TextDirection.ltr)..layout();
      return Size(tp.width / 2 + 4, tp.height / 2 + 2);
    }
    return Size(e.box.width * pagePx.width / 2, e.box.height * pagePx.height / 2);
  }

  Offset _px(Offset frac, Size pagePx) => Offset(frac.dx * pagePx.width, frac.dy * pagePx.height);
  Offset _frac(Offset px, Size pagePx) => Offset((px.dx / pagePx.width).clamp(0, 1), (px.dy / pagePx.height).clamp(0, 1));
  Offset _rot(Offset v, double a) => Offset(v.dx * math.cos(a) - v.dy * math.sin(a), v.dx * math.sin(a) + v.dy * math.cos(a));

  /// [at] in [e]'s own, unturned coordinates around its centre.
  Offset _local(_Item e, Offset at, Size pagePx) => _rot(at - _px(e.center, pagePx), -e.angle);

  bool _hits(_Item e, Offset at, Size pagePx, double ptScale) {
    if (e.kind == EditMode.draw) return false;
    final h = _half(e, pagePx, ptScale), l = _local(e, at, pagePx), pad = 8 * _k;
    return l.dx.abs() <= h.width + pad && l.dy.abs() <= h.height + pad;
  }

  /// Where the selected item's handles are, in page pixels.
  ({Offset delete, List<(Offset, int, int)> corners, Offset? knob}) _handles(_Item e, Size pagePx, double ptScale) {
    final h = _half(e, pagePx, ptScale), c = _px(e.center, pagePx);
    Offset w(double x, double y) => c + _rot(Offset(x, y), e.angle);
    final gap = 14 * _k;
    return (
      delete: w(-h.width - gap, -h.height - gap),
      corners: [(w(h.width, -h.height), 1, -1), (w(h.width, h.height), 1, 1), (w(-h.width, h.height), -1, 1)],
      knob: e.turns ? w(0, -h.height - 40 * _k) : null,
    );
  }

  // Taps and drags ----------------------------------------------------------------------------------------

  Future<void> _tap(Offset at, Size pagePx, double ptScale) async {
    final s = selected;
    if (s != null && s.page == page) {
      final hd = _handles(s, pagePx, ptScale);
      if ((at - hd.delete).distance <= 26 * _k) {
        setState(() {
          items.remove(s);
          selected = null;
        });
        return;
      }
      if (s.kind == EditMode.text && _hits(s, at, pagePx, ptScale)) {
        final t = await askText(context, title: 'Change text', initial: s.text, action: 'Done');
        if (t != null && t.trim().isNotEmpty) setState(() => s.text = t.trim());
        return;
      }
    }
    final hit = items.reversed.where((e) => e.page == page && _hits(e, at, pagePx, ptScale)).firstOrNull;
    if (hit != null) return setState(() => selected = hit);
    if (selected != null) return setState(() => selected = null);
    final f = _frac(at, pagePx);
    if (mode == EditMode.text) {
      final t = await askText(context, title: 'Text', action: 'Add', hint: 'Type here');
      if (t == null || t.trim().isEmpty) return;
      final e = _Item(page, EditMode.text, center: f, text: t.trim(), size: textSize, color: ink);
      setState(() {
        items.add(e);
        selected = e;
      });
    } else if (mode == EditMode.picture) {
      final picked = await FilePicker.pickFiles(type: FileType.image);
      if (picked.isEmpty) return;
      final dir = await Store.scratch();
      final src = picked.first.path ?? p.join(dir.path, picked.first.name);
      if (picked.first.path == null) await picked.first.xFile.saveTo(src);
      final png = await Native.instance.image(src, p.join(dir.path, 'pic ${DateTime.now().microsecondsSinceEpoch}.png'), format: 'png', maxSide: 1600);
      final w = .35, h = w * pagePx.width / pagePx.height * png.height / png.width;
      final e = _Item(page, EditMode.picture, center: f, box: Size(w, h), image: png.out);
      setState(() {
        items.add(e);
        selected = e;
      });
    }
  }

  void _panStart(Offset at, Size pagePx, double ptScale) {
    dragFrom = at;
    grip = _Grip.none;
    final s = selected;
    if (s != null && s.page == page) {
      final hd = _handles(s, pagePx, ptScale);
      if (hd.knob != null && (at - hd.knob!).distance <= 26 * _k) {
        grip = _Grip.turn;
        startAngle = s.angle;
        fingerAngle0 = angleTowards(_px(s.center, pagePx), at);
        return;
      }
      for (final (pt, sx, sy) in hd.corners) {
        if ((at - pt).distance <= 26 * _k) {
          final h = _half(s, pagePx, ptScale);
          grip = _Grip.corner;
          corner = (sx: sx, sy: sy);
          fixedCorner = Offset(-sx * h.width, -sy * h.height);
          startBox = s.box;
          startSize = s.size;
          startCenter = s.center;
          return;
        }
      }
    }
    final hit = items.reversed.where((e) => e.page == page && _hits(e, at, pagePx, ptScale)).firstOrNull;
    if (hit != null) {
      setState(() => selected = hit);
      grip = _Grip.move;
      startCenter = hit.center;
      return;
    }
    final f = _frac(at, pagePx);
    if (mode == EditMode.draw) {
      grip = _Grip.stroke;
      setState(() {
        selected = null;
        items.add(_Item(page, EditMode.draw, color: ink, stroke: [f]));
      });
    } else if (mode == EditMode.whiteout || mode == EditMode.highlight) {
      grip = _Grip.newBox;
      final e = _Item(page, mode, center: f, box: Size.zero);
      startCenter = f;
      setState(() {
        items.add(e);
        selected = e;
      });
    }
  }

  void _panUpdate(Offset at, Size pagePx, double ptScale) {
    final s = selected;
    switch (grip) {
      case _Grip.none:
        return;
      case _Grip.stroke:
        setState(() => items.last.stroke.add(_frac(at, pagePx)));
      case _Grip.newBox:
        final a = startCenter, b = _frac(at, pagePx);
        setState(() {
          s!.center = Offset((a.dx + b.dx) / 2, (a.dy + b.dy) / 2);
          s.box = Size((a.dx - b.dx).abs(), (a.dy - b.dy).abs());
        });
      case _Grip.move:
        final d = at - dragFrom;
        setState(() => s!.center = _frac(_px(startCenter, pagePx) + d, pagePx));
      case _Grip.turn:
        final a = angleTowards(_px(s!.center, pagePx), at);
        setState(() => s.angle = snapAngle(startAngle + a - fingerAngle0));
      case _Grip.corner:
        // The opposite corner stays where it is; the dragged one follows the finger (in the item's own turn).
        final c0 = _px(startCenter, pagePx);
        final l = _rot(at - c0, -s!.angle);
        final f = fixedCorner;
        final hw0 = f.dx.abs(), hh0 = f.dy.abs();
        double nw = (l.dx - f.dx).abs() / 2, nh = (l.dy - f.dy).abs() / 2;
        if (s.keepsShape) {
          final k = math.max(nw / math.max(hw0, 1), nh / math.max(hh0, 1)).clamp(.15, 8.0);
          nw = hw0 * k;
          nh = hh0 * k;
        }
        final minPx = 10 * _k;
        nw = math.max(nw, minPx);
        nh = math.max(nh, minPx);
        final newLocalCenter = f + Offset(corner.sx * nw, corner.sy * nh);
        final c = c0 + _rot(newLocalCenter, s.angle);
        setState(() {
          s.center = _frac(c, pagePx);
          if (s.kind == EditMode.text) {
            s.size = (startSize * nw / math.max(hw0, 1)).clamp(5.0, 120.0);
          } else {
            s.box = Size(nw * 2 / pagePx.width, nh * 2 / pagePx.height);
          }
        });
    }
  }

  void _panEnd() {
    final s = selected;
    if (grip == _Grip.newBox && s != null && (s.box.width < .01 || s.box.height < .005)) {
      setState(() {
        items.remove(s);
        selected = null;
      });
    }
    grip = _Grip.none;
  }

  // Saving -------------------------------------------------------------------------------------------------

  Future<String> _inkPng(int pg, double aspect, List<_Item> strokes) async {
    const w = 1400;
    final h = (w / aspect).round();
    final img = await render(w, h, (c) {
      for (final s in strokes) {
        final paint = Paint()
          ..color = Color(s.color)
          ..strokeWidth = 4
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..style = PaintingStyle.stroke;
        final path = Path();
        for (final (i, o) in s.stroke.indexed) {
          i == 0 ? path.moveTo(o.dx * w, o.dy * h) : path.lineTo(o.dx * w, o.dy * h);
        }
        c.drawPath(path, paint);
      }
    });
    final dir = await Store.scratch();
    return (await saveImage(img, p.join(dir.path, 'ink$pg.png'), format: 'png')).out;
  }

  Future<void> _save(PdfDocument doc) async {
    if (items.isEmpty) return toast(context, 'Add something to the page first.');
    setState(() => busy = true);
    final sw = Stopwatch()..start();
    try {
      final overlays = <PdfOverlay>[];
      double deg(double a) => a * 180 / math.pi;
      for (final e in items) {
        switch (e.kind) {
          case EditMode.text:
            overlays.add(PdfOverlay(kind: 'text', text: e.text, x: e.center.dx, y: e.center.dy, size: e.size, color: e.color, bold: false, angle: deg(e.angle), pages: [e.page]));
          case EditMode.highlight:
            overlays.add(PdfOverlay(kind: 'rect', x: e.center.dx, y: e.center.dy, w: e.box.width, h: e.box.height, color: 0xFFFFE14D, opacity: .45, pages: [e.page]));
          case EditMode.whiteout:
            overlays.add(PdfOverlay(kind: 'rect', x: e.center.dx, y: e.center.dy, w: e.box.width, h: e.box.height, color: 0xFFFFFFFF, pages: [e.page]));
          case EditMode.picture:
            overlays.add(PdfOverlay(kind: 'image', imagePath: e.image, x: e.center.dx, y: e.center.dy, w: e.box.width, h: e.box.height, angle: deg(e.angle), pages: [e.page]));
          case EditMode.draw:
            break;
        }
      }
      final drawn = items.where((e) => e.kind == EditMode.draw).map((e) => e.page).toSet();
      for (final pg in drawn) {
        final pdfPage = doc.pages[pg];
        final png = await _inkPng(pg, pdfPage.width / pdfPage.height, items.where((e) => e.kind == EditMode.draw && e.page == pg).toList());
        overlays.add(PdfOverlay(kind: 'image', imagePath: png, x: .5, y: .5, w: 1, h: 1, pages: [pg]));
      }
      // White-outs first, so text typed on top of them stays visible.
      overlays.sort((a, b) => (a.kind == 'rect' && a.color == 0xFFFFFFFF ? 0 : 1).compareTo(b.kind == 'rect' && b.color == 0xFFFFFFFF ? 0 : 1));
      final dir = await Store.scratch();
      final out = await Native.instance.stamp(path!, overlays, p.join(dir.path, '${baseName(path!)} edited.pdf'), password: password);
      final kept = await Store.keep(out);
      if (mounted) await Navigator.of(context).push(MaterialPageRoute(builder: (_) => ResultPage(tool: widget.tool, result: JobResult(files: [kept]), elapsed: sw.elapsed)));
    } on JobFailure catch (e) {
      if (mounted) toast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  // Screen -------------------------------------------------------------------------------------------------

  void _goPage(int to) => setState(() {
        page = to;
        selected = null;
        zoom.value = Matrix4.identity();
      });

  String get _hint {
    final s = selected;
    if (s != null) {
      return switch (s.kind) {
        EditMode.text => 'Drag to move. Corner: size. Round knob: turn. Tap the words to change them.',
        EditMode.picture => 'Drag to move. Corner: size. Round knob: turn. × removes it.',
        _ => 'Drag to move, drag a corner to resize, × to remove.',
      };
    }
    return switch (mode) {
      EditMode.text => 'Tap where the text should go. Two fingers zoom.',
      EditMode.highlight => 'Drag over what to highlight. Two fingers zoom.',
      EditMode.whiteout => 'Drag over what to cover, then add text on top. Two fingers zoom.',
      EditMode.draw => 'Draw with one finger. Two fingers zoom.',
      EditMode.picture => 'Tap where the picture should go. Two fingers zoom.',
    };
  }

  @override
  Widget build(BuildContext context) {
    if (path == null) return Scaffold(appBar: AppBar(), body: pickPrompt(widget.tool));
    return PdfDocumentViewBuilder.file(path!, passwordProvider: () => password, builder: (context, doc) {
      if (doc == null) return Scaffold(appBar: AppBar(title: Text(widget.tool.title)), body: const Center(child: CircularProgressIndicator()));
      final pg = doc.pages[page];
      final here = items.where((e) => e.page == page).toList();
      final sel = selected?.page == page ? selected : null;
      final textSelected = sel?.kind == EditMode.text;
      return Scaffold(
        appBar: AppBar(title: Text(widget.tool.title), actions: [
          IconButton(
            tooltip: 'Undo',
            icon: const Icon(LucideIcons500.undo2),
            onPressed: items.isEmpty
                ? null
                : () => setState(() {
                      final last = items.removeLast();
                      if (identical(last, selected)) selected = null;
                    }),
          ),
        ]),
        body: Column(children: [
          SizedBox(
            height: 56,
            child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8), children: [
              for (final (m, icon, label) in const [
                (EditMode.text, LucideIcons500.type, 'Text'),
                (EditMode.picture, LucideIcons500.imagePlus, 'Picture'),
                (EditMode.whiteout, LucideIcons500.eraser, 'White-out'),
                (EditMode.highlight, LucideIcons500.highlighter, 'Highlight'),
                (EditMode.draw, LucideIcons500.signature, 'Draw'),
              ])
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    avatar: Icon(icon, size: 18, color: mode == m ? Brand.accent : null),
                    label: Text(label),
                    selected: mode == m,
                    selectedColor: Brand.accent.withValues(alpha: .14),
                    onSelected: (_) => setState(() {
                      mode = m;
                      selected = null;
                    }),
                  ),
                ),
            ]),
          ),
          if (mode == EditMode.text || mode == EditMode.draw || textSelected)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(children: [
                for (final c in const [0xFF111111, 0xFF1D4ED8, 0xFFD92D20, 0xFF067647])
                  Semantics(
                    button: true,
                    selected: (textSelected ? sel!.color : ink) == c,
                    label: 'Colour',
                    child: GestureDetector(
                      onTap: () => setState(() {
                        ink = c;
                        if (textSelected) sel!.color = c;
                      }),
                      child: Container(
                        margin: const EdgeInsets.only(right: 10),
                        width: 28,
                        height: 28,
                        decoration: BoxDecoration(color: Color(c), shape: BoxShape.circle, border: Border.all(color: (textSelected ? sel!.color : ink) == c ? Brand.accent : Colors.transparent, width: 3)),
                      ),
                    ),
                  ),
                if (mode == EditMode.text || textSelected) ...[
                  const Spacer(),
                  Choice<double>(
                    value: textSelected ? ({10.0, 14.0, 20.0, 28.0}.contains(sel!.size) ? sel.size : -1) : textSize,
                    options: {10.0: 'S', 14.0: 'M', 20.0: 'L', 28.0: 'XL'},
                    onChanged: (v) => setState(() {
                      textSize = v;
                      if (textSelected) sel!.size = v;
                    }),
                  ),
                ],
              ]),
            ),
          Expanded(
            child: ClipRect(
              child: InteractiveViewer(
                transformationController: zoom,
                maxScale: 6,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Center(
                    child: AspectRatio(
                      aspectRatio: pg.width / pg.height,
                      child: LayoutBuilder(builder: (c, box) {
                        final pagePx = Size(box.maxWidth, box.maxHeight);
                        final ptScale = pagePx.width / pg.width;
                        // One finger edits; a second finger hands the gesture to the zoom around it.
                        return oneFingerGestures(
                          context,
                          behavior: HitTestBehavior.opaque,
                          onTapUp: (d) => _tap(d.localPosition, pagePx, ptScale),
                          onPanStart: (d) => _panStart(d.localPosition, pagePx, ptScale),
                          onPanUpdate: (d) => _panUpdate(d.localPosition, pagePx, ptScale),
                          onPanEnd: (_) => _panEnd(),
                          child: Stack(clipBehavior: Clip.none, children: [
                            Positioned.fill(
                              child: PdfPageView(document: doc, pageNumber: page + 1, decoration: BoxDecoration(color: Colors.white, boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .15), blurRadius: 8)])),
                            ),
                            // White-outs under everything else, as they will be saved.
                            for (final e in [...here.where((e) => e.kind == EditMode.whiteout), ...here.where((e) => e.kind != EditMode.whiteout && e.kind != EditMode.draw)])
                              _placed(e, pagePx, ptScale),
                            Positioned.fill(child: IgnorePointer(child: CustomPaint(painter: _InkPainter(here.where((e) => e.kind == EditMode.draw).toList())))),
                            if (sel != null) ..._selection(sel, pagePx, ptScale),
                          ]),
                        );
                      }),
                    ),
                  ),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 2, 16, 0),
            child: Text(_hint, style: Theme.of(context).textTheme.bodySmall, textAlign: TextAlign.center),
          ),
        ]),
        bottomNavigationBar: SafeArea(
          minimum: const EdgeInsets.fromLTRB(12, 4, 16, 10),
          child: Row(children: [
            if (doc.pages.length > 1) ...[
              IconButton(tooltip: 'Previous page', onPressed: page == 0 ? null : () => _goPage(page - 1), icon: const Icon(LucideIcons500.chevronLeft)),
              Text('${page + 1} / ${doc.pages.length}', style: Txt.small(context)),
              IconButton(tooltip: 'Next page', onPressed: page == doc.pages.length - 1 ? null : () => _goPage(page + 1), icon: const Icon(LucideIcons500.chevronRight)),
              const SizedBox(width: 8),
            ],
            Expanded(
              child: FilledButton(
                onPressed: busy ? null : () => _save(doc),
                child: busy
                    ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white))
                    : Text(items.isEmpty ? 'Save' : 'Save (${items.length} change${items.length == 1 ? '' : 's'})'),
              ),
            ),
          ]),
        ),
      );
    });
  }

  /// A placed item, drawn as it will be saved.
  Widget _placed(_Item e, Size pagePx, double ptScale) {
    final c = _px(e.center, pagePx), h = _half(e, pagePx, ptScale);
    final Widget body = switch (e.kind) {
      EditMode.whiteout => const ColoredBox(color: Colors.white),
      EditMode.highlight => const ColoredBox(color: Color(0x73FFE14D)),
      EditMode.picture => Image.file(File(e.image!), fit: BoxFit.fill),
      _ => Center(child: Text(e.text, maxLines: 1, softWrap: false, style: TextStyle(fontSize: e.size * ptScale, color: Color(e.color), height: 1.2))),
    };
    return Positioned(
      left: c.dx - h.width,
      top: c.dy - h.height,
      width: h.width * 2,
      height: h.height * 2,
      child: IgnorePointer(child: Transform.rotate(angle: e.angle, child: body)),
    );
  }

  /// The selected item's frame and handles: × to remove, corners to resize, a knob to turn.
  List<Widget> _selection(_Item e, Size pagePx, double ptScale) {
    final c = _px(e.center, pagePx), h = _half(e, pagePx, ptScale), hd = _handles(e, pagePx, ptScale), k = _k;
    Widget at(Offset p, double size, Widget child) => Positioned(left: p.dx - size / 2, top: p.dy - size / 2, width: size, height: size, child: IgnorePointer(child: Center(child: child)));
    return [
      Positioned(
        left: c.dx - h.width,
        top: c.dy - h.height,
        width: h.width * 2,
        height: h.height * 2,
        child: IgnorePointer(
          child: Transform.rotate(angle: e.angle, child: DecoratedBox(decoration: BoxDecoration(border: Border.all(color: Brand.accent, width: 2 * k)))),
        ),
      ),
      if (hd.knob != null) ...[
        Positioned.fill(child: IgnorePointer(child: CustomPaint(painter: _Stem(c + _rot(Offset(0, -h.height), e.angle), hd.knob!, 2 * k)))),
        at(hd.knob!, 40 * k, Container(width: 26 * k, height: 26 * k, decoration: BoxDecoration(color: Brand.accent, shape: BoxShape.circle, border: Border.all(color: Colors.white, width: 2 * k)), child: Icon(LucideIcons500.rotateCw, size: 14 * k, color: Colors.white))),
      ],
      for (final (pt, _, _) in hd.corners)
        at(pt, 40 * k, Container(width: 18 * k, height: 18 * k, decoration: BoxDecoration(color: Colors.white, shape: BoxShape.circle, border: Border.all(color: Brand.accent, width: 3 * k)))),
      at(hd.delete, 44 * k, Semantics(
        button: true,
        label: 'Remove',
        child: Container(width: 30 * k, height: 30 * k, decoration: const BoxDecoration(color: Brand.danger, shape: BoxShape.circle), child: Icon(LucideIcons500.x, size: 18 * k, color: Colors.white)),
      )),
    ];
  }
}

class _Stem extends CustomPainter {
  _Stem(this.from, this.to, this.width);
  final Offset from, to;
  final double width;
  @override
  void paint(Canvas canvas, Size size) => canvas.drawLine(from, to, Paint()
    ..color = Brand.accent
    ..strokeWidth = width);
  @override
  bool shouldRepaint(_Stem old) => old.from != from || old.to != to || old.width != width;
}

class _InkPainter extends CustomPainter {
  _InkPainter(this.strokes);
  final List<_Item> strokes;
  @override
  void paint(Canvas canvas, Size size) {
    for (final s in strokes) {
      final paint = Paint()
        ..color = Color(s.color)
        ..strokeWidth = 2.5
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke;
      final path = Path();
      for (final (i, o) in s.stroke.indexed) {
        i == 0 ? path.moveTo(o.dx * size.width, o.dy * size.height) : path.lineTo(o.dx * size.width, o.dy * size.height);
      }
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(_InkPainter old) => true;
}
