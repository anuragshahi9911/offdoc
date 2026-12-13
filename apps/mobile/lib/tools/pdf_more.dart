
import 'package:lucide_icons_flutter/lucide_icons_500.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:pdfrx/pdfrx.dart';

import '../core/compare.dart';
import '../core/files.dart';
import '../core/native.dart';
import '../core/office.dart';
import '../core/platform.dart';
import '../ui/common.dart';
import '../ui/rect_picker.dart';
import '../ui/theme.dart';
import '../ui/tool_page.dart';
import 'custom_pages.dart';
import 'pdf_tools.dart';

final _n = Native.instance;

class OcrPdfJob extends ToolJob {
  String script = 'latin';
  bool force = false;
  @override
  String get action => 'Make searchable';
  @override
  Widget options(BuildContext context, List<String> files) => Column(children: [
        OptionCard(
          title: 'Writing',
          subtitle: 'Each scanned page is read on this ${Host.device} and an invisible text layer is added, so you can search, select and copy.',
          child: Choice<String>(
            value: script,
            options: {'latin': 'English and other Latin-alphabet languages', if (Host.isApple) 'devanagari': 'Hindi / Devanagari'},
            onChanged: (v) => update(() => script = v),
          ),
        ),
        const SizedBox(height: 12),
        Card(child: SwitchListTile(value: force, onChanged: (v) => update(() => force = v), title: const Text('Read pages that already have text'))),
      ]);
  @override
  Future<JobResult> run(JobContext ctx, List<String> files) async {
    final f = files.first;
    ctx.progress('Reading pages…');
    final dir = await Store.scratch();
    final out = p.join(dir.path, '${baseName(f)} searchable.pdf');
    final n = await _n.ocrPdf(f, out, script: script, force: force, password: ctx.password(f));
    return JobResult(
      files: [await Store.keep(out)],
      message: n == 0 ? 'Every page already had text, so nothing needed reading.' : 'Read $n page${n == 1 ? '' : 's'}. You can now search and copy the text.',
    );
  }
}

/// Crop PDF: the page big, with a frame whose edges and corners you drag. Arrows move between pages; one crop for
/// every page, or a different one per page.
class CropPage extends StatefulWidget {
  const CropPage({super.key, required this.tool, this.initial = const []});
  final ToolDef tool;
  final List<String> initial;
  @override
  State<CropPage> createState() => _CropPageState();
}

class _CropPageState extends State<CropPage> with OnePdf {
  static const _none = Rect.fromLTRB(0, 0, 1, 1);
  final pager = PageController();
  List<Rect> keep = []; // per page, the part to keep, as fractions of the page as seen
  int current = 0;
  final own = <int>{}; // pages changed on their own; the rest follow page 1
  bool keepSize = true; // white over the trimmed part, page size unchanged
  bool busy = false;
  final zoom = TransformationController();

  @override
  void initState() {
    super.initState();
    zoom.addListener(() => setState(() {}));
    final first = widget.initial.where((f) => kindOf(f) == FileKind.pdf).firstOrNull;
    if (first != null) WidgetsBinding.instance.addPostFrameCallback((_) => loadPdf(first));
  }

  @override
  void onLoaded() => setState(() {
        keep = List.filled(pageCount, _none);
        current = 0;
      });

  @override
  void dispose() {
    pager.dispose();
    zoom.dispose();
    super.dispose();
  }

  bool _cropped(Rect r) => r.left > .002 || r.top > .002 || r.right < .998 || r.bottom < .998;
  int get _count => keep.where(_cropped).length;

  /// Page 1's frame applies to every page not changed on its own; changing another page changes only it.
  void _set(int page, Rect r) => setState(() {
        keep[page] = r;
        if (page == 0) {
          for (var i = 1; i < pageCount; i++) {
            if (!own.contains(i)) keep[i] = r;
          }
        } else {
          own.add(page);
        }
      });

  void _matchFirst(int page) => setState(() {
        own.remove(page);
        keep[page] = keep[0];
      });

  bool get _allSame => keep.every((r) => r == keep.first);

  String get _summary {
    final n = _count;
    if (n == 0) return 'Drag the edges or corners of the frame.';
    if (_allSame) return pageCount == 1 ? 'Cropping this page.' : 'Cropping every page the same way.';
    return 'Cropping $n of $pageCount pages.';
  }

  Future<void> _save() async {
    setState(() => busy = true);
    final sw = Stopwatch()..start();
    try {
      final dir = await Store.scratch();
      final out = p.join(dir.path, '${baseName(path!)} cropped.pdf');
      Map<String, double> margins(Rect r) => {'l': r.left, 't': r.top, 'r': 1 - r.right, 'b': 1 - r.bottom};
      if (keepSize) {
        // White bands over everything outside the frame; the page keeps its size.
        List<PdfOverlay> bands(Rect r, List<int>? pages) => [
              for (final b in [
                Rect.fromLTRB(0, 0, r.left, 1),
                Rect.fromLTRB(r.right, 0, 1, 1),
                Rect.fromLTRB(r.left, 0, r.right, r.top),
                Rect.fromLTRB(r.left, r.bottom, r.right, 1),
              ])
                if (b.width > .001 && b.height > .001)
                  PdfOverlay(kind: 'rect', x: b.center.dx, y: b.center.dy, w: b.width, h: b.height, color: 0xFFFFFFFF, pages: pages),
            ];
        final overlays = _allSame
            ? bands(keep.first, null)
            : [for (var i = 0; i < pageCount; i++) if (_cropped(keep[i])) ...bands(keep[i], [i])];
        await _n.stamp(path!, overlays, out, password: password);
      } else if (_allSame) {
        await _n.crop(path!, margins(keep.first), out, password: password);
      } else {
        // One pass per crop shape; each pass works on the previous result.
        final groups = <Rect, List<int>>{};
        for (var i = 0; i < pageCount; i++) {
          if (_cropped(keep[i])) (groups[keep[i]] ??= []).add(i);
        }
        var src = path!;
        String? pw = password;
        var k = 0;
        for (final e in groups.entries) {
          final step = k == groups.length - 1 ? out : p.join(dir.path, 'crop step ${k++}.pdf');
          await _n.crop(src, margins(e.key), step, pages: e.value, password: pw);
          src = step;
          pw = null;
        }
      }
      final kept = await Store.keep(out);
      if (!mounted) return;
      await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => ResultPage(tool: widget.tool, elapsed: sw.elapsed, result: JobResult(files: [kept], message: keepSize ? '$_summary Pages keep their size; the trimmed part is white.' : _summary)),
      ));
    } on JobFailure catch (e) {
      if (mounted) toast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (path == null) return Scaffold(appBar: AppBar(), body: pickPrompt(widget.tool));
    return Scaffold(
      appBar: AppBar(title: Text(widget.tool.title), actions: [
        if (keep.isNotEmpty && _cropped(keep[current]))
          TextButton(onPressed: busy ? null : () => _set(current, _none), child: const Text('Reset')),
      ]),
      body: PdfDocumentViewBuilder.file(path!, passwordProvider: () => password, builder: (c, doc) {
        if (doc == null || keep.length != doc.pages.length) return const Center(child: CircularProgressIndicator());
        return PageView.builder(
          controller: pager,
          itemCount: doc.pages.length,
          // No swiping: a sideways drag on the page belongs to the frame. The arrows below change pages.
          physics: const NeverScrollableScrollPhysics(),
          onPageChanged: (i) => setState(() {
            current = i;
            zoom.value = Matrix4.identity();
          }),
          // Two fingers zoom and move the view; one finger drags the frame.
          itemBuilder: (c, i) => ClipRect(
            child: InteractiveViewer(
              transformationController: i == current ? zoom : null,
              maxScale: 6,
              child: Padding(
                padding: const EdgeInsets.all(22), // room for the handles that sit on the page edge
                child: Center(
                  child: AspectRatio(
                    aspectRatio: doc.pages[i].width / doc.pages[i].height,
                    child: CropFrame(
                      value: keep[i],
                      whiteOut: keepSize,
                      scale: i == current ? zoom.value.getMaxScaleOnAxis() : 1,
                      onChanged: busy ? null : (r) => _set(i, r),
                      child: PdfPageView(document: doc, pageNumber: i + 1, decoration: const BoxDecoration(color: Colors.white)),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      }),
      bottomNavigationBar: SafeArea(
        minimum: const EdgeInsets.fromLTRB(12, 0, 16, 10),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Row(children: [
            if (pageCount > 1) ...[
              IconButton(
                tooltip: 'Previous page',
                onPressed: current == 0 ? null : () => pager.animateToPage(current - 1, duration: const Duration(milliseconds: 220), curve: Curves.easeOut),
                icon: const Icon(LucideIcons500.chevronLeft),
              ),
              Text('${current + 1} / $pageCount', style: Txt.small(context)),
              IconButton(
                tooltip: 'Next page',
                onPressed: current == pageCount - 1 ? null : () => pager.animateToPage(current + 1, duration: const Duration(milliseconds: 220), curve: Curves.easeOut),
                icon: const Icon(LucideIcons500.chevronRight),
              ),
            ],
            const Spacer(),
            FilterChip(
              label: const Text('Keep size'),
              tooltip: keepSize ? 'Pages keep their size; the trimmed part turns white' : 'Pages are trimmed smaller',
              selected: keepSize,
              onSelected: busy ? null : (v) => setState(() => keepSize = v),
            ),
          ]),
          if (pageCount > 1)
            SizedBox(
              height: 44, // the same on every page, so the arrows above never move
              child: Center(child: current == 0
                  ? Text('Page 1\'s crop applies to every page you don\'t change yourself.', style: Txt.caption(context), textAlign: TextAlign.center)
                  : own.contains(current)
                      ? Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                          Flexible(child: Text('This page has its own crop.', style: Txt.caption(context))),
                          TextButton(onPressed: busy ? null : () => _matchFirst(current), child: const Text('Match page 1')),
                        ])
                      : Text('Same as page 1. Drag to change just this page.', style: Txt.caption(context), textAlign: TextAlign.center)),
            ),
          const SizedBox(height: 4),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: busy || _count == 0 ? null : _save,
              child: busy ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white)) : Text(_count == 0 ? 'Drag the edges to crop' : 'Save cropped PDF'),
            ),
          ),
        ]),
      ),
    );
  }
}

/// A crop frame over [child]: drag an edge to move that side, a corner to move two, the middle to move it all.
/// One touch area covers the whole page, so a second finger always passes to the zoom around it.
/// [value] is the part kept, as fractions of the child; [scale] is the current zoom, to keep handles finger-sized.
class CropFrame extends StatefulWidget {
  const CropFrame({super.key, required this.value, required this.onChanged, required this.child, this.whiteOut = false, this.scale = 1});
  final Rect value;
  final ValueChanged<Rect>? onChanged;
  final Widget child;
  final bool whiteOut;
  final double scale;
  @override
  State<CropFrame> createState() => _CropFrameState();
}

class _CropFrameState extends State<CropFrame> {
  static const _min = .08; // the kept part is never smaller than this, on either side
  Rect? _start;
  Offset _from = Offset.zero;
  int _sx = 0, _sy = 0; // which sides the drag moves: -1 left/top, 1 right/bottom; both 0 moves the frame
  bool _active = false;

  Rect _clamp(Rect r) {
    final l = r.left.clamp(0.0, 1 - _min), t = r.top.clamp(0.0, 1 - _min);
    var rr = r.right.clamp(_min, 1.0), b = r.bottom.clamp(_min, 1.0);
    if (rr - l < _min) rr = l + _min;
    if (b - t < _min) b = t + _min;
    return Rect.fromLTRB(l, t, rr.clamp(_min, 1.0), b.clamp(_min, 1.0));
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (c, box) {
      final w = box.maxWidth, h = box.maxHeight, v = widget.value, k = 1 / widget.scale;
      final r = Rect.fromLTRB(v.left * w, v.top * h, v.right * w, v.bottom * h);
      final reach = 26 * k; // how far from an edge a touch still grabs it
      void start(Offset at) {
        _sx = (at.dx - r.left).abs() <= reach ? -1 : ((at.dx - r.right).abs() <= reach ? 1 : 0);
        _sy = (at.dy - r.top).abs() <= reach ? -1 : ((at.dy - r.bottom).abs() <= reach ? 1 : 0);
        // An edge only counts along its own length (a little past the corners).
        if (_sx != 0 && (at.dy < r.top - reach || at.dy > r.bottom + reach)) _sx = 0;
        if (_sy != 0 && (at.dx < r.left - reach || at.dx > r.right + reach)) _sy = 0;
        _active = _sx != 0 || _sy != 0 || r.contains(at);
        _start = widget.value;
        _from = at;
      }

      void update(Offset at) {
        if (!_active || widget.onChanged == null) return;
        final s = _start!, dx = (at.dx - _from.dx) / w, dy = (at.dy - _from.dy) / h;
        if (_sx == 0 && _sy == 0) {
          widget.onChanged!(s.shift(Offset(dx.clamp(-s.left, 1 - s.right), dy.clamp(-s.top, 1 - s.bottom))));
          return;
        }
        widget.onChanged!(_clamp(Rect.fromLTRB(
          _sx < 0 ? s.left + dx : s.left,
          _sy < 0 ? s.top + dy : s.top,
          _sx > 0 ? s.right + dx : s.right,
          _sy > 0 ? s.bottom + dy : s.bottom,
        )));
      }

      const accent = Brand.accent;
      Widget at(Offset p, Widget mark) => Positioned(left: p.dx - 20 * k, top: p.dy - 20 * k, width: 40 * k, height: 40 * k, child: Center(child: mark));
      final corner = Container(width: 18 * k, height: 18 * k, decoration: BoxDecoration(color: Colors.white, border: Border.all(color: accent, width: 3 * k), shape: BoxShape.circle));
      Widget bar(bool across) => Container(width: (across ? 30 : 6) * k, height: (across ? 6 : 30) * k, decoration: BoxDecoration(color: accent, borderRadius: BorderRadius.circular(3 * k)));
      return Semantics(
        label: 'Crop frame. Drag its edges or corners with one finger; pinch with two fingers to zoom.',
        child: oneFingerGestures(
          context,
          behavior: HitTestBehavior.opaque,
          onPanStart: widget.onChanged == null ? null : (d) => start(d.localPosition),
          onPanUpdate: widget.onChanged == null ? null : (d) => update(d.localPosition),
          child: Stack(clipBehavior: Clip.none, children: [
            Positioned.fill(child: widget.child),
            // The part trimmed off: white when the page keeps its size (as it will look), else darkened.
            Positioned.fill(child: IgnorePointer(child: CustomPaint(painter: _Shade(r, widget.whiteOut)))),
            Positioned.fromRect(rect: r, child: IgnorePointer(child: DecoratedBox(decoration: BoxDecoration(border: Border.all(color: accent, width: 2 * k))))),
            Positioned.fill(
              child: IgnorePointer(
                child: Stack(clipBehavior: Clip.none, children: [
                  at(Offset(r.left, r.center.dy), bar(false)),
                  at(Offset(r.right, r.center.dy), bar(false)),
                  at(Offset(r.center.dx, r.top), bar(true)),
                  at(Offset(r.center.dx, r.bottom), bar(true)),
                  at(r.topLeft, corner),
                  at(r.topRight, corner),
                  at(r.bottomLeft, corner),
                  at(r.bottomRight, corner),
                ]),
              ),
            ),
          ]),
        ),
      );
    });
  }
}

class _Shade extends CustomPainter {
  _Shade(this.keep, this.white);
  final Rect keep;
  final bool white;
  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addRect(keep);
    canvas.drawPath(path, Paint()..color = white ? Colors.white.withValues(alpha: .9) : Colors.black.withValues(alpha: .45));
  }

  @override
  bool shouldRepaint(_Shade old) => old.keep != keep || old.white != white;
}

class FlattenJob extends ToolJob {
  @override
  String get action => 'Flatten';
  @override
  Widget options(BuildContext context, List<String> files) =>
      const OptionCard(title: 'What this does', child: Text('Filled-in form fields, comments and signatures become part of the page, so nobody can change them and they print the same everywhere.'));
  @override
  Future<JobResult> run(JobContext ctx, List<String> files) async {
    final f = files.first;
    final dir = await Store.scratch();
    return JobResult(files: [await Store.keep(await _n.flatten(f, p.join(dir.path, '${baseName(f)} flat.pdf'), password: ctx.password(f)))]);
  }
}

class ExtractImagesJob extends ToolJob {
  @override
  String get action => 'Get pictures';
  @override
  Future<JobResult> run(JobContext ctx, List<String> files) async {
    final f = files.first;
    ctx.progress('Looking for pictures…');
    final dir = await Store.scratch();
    final outs = await _n.extractImages(f, dir.path, baseName(f), password: ctx.password(f));
    if (outs.isEmpty) throw JobFailure('none', 'No pictures found in this PDF. If it\'s a scan, use "PDF to images" instead.');
    return JobResult(files: [for (final o in outs) await Store.keep(o)]);
  }
}

class RepairJob extends ToolJob {
  @override
  String get action => 'Repair';
  @override
  Widget options(BuildContext context, List<String> files) =>
      const OptionCard(title: 'What this does', child: Text('Opens the PDF the forgiving way and saves a clean copy. Fixes many files that other apps refuse to open.'));
  @override
  Future<JobResult> run(JobContext ctx, List<String> files) async {
    final f = files.first;
    final dir = await Store.scratch();
    return JobResult(files: [await Store.keep(await _n.repair(f, p.join(dir.path, '${baseName(f)} repaired.pdf'), password: ctx.password(f)))]);
  }
}

/// Rotate PDF: the pages themselves, big, with turn left and turn right under them. Swipe between pages;
/// each page keeps its own turn, or all turn together.
class RotatePage extends StatefulWidget {
  const RotatePage({super.key, required this.tool, this.initial = const []});
  final ToolDef tool;
  final List<String> initial;
  @override
  State<RotatePage> createState() => _RotatePageState();
}

class _RotatePageState extends State<RotatePage> with OnePdf {
  final pager = PageController();
  List<int> turns = []; // degrees clockwise, per page, as the person sees them (kept unnormalized so the animation turns the short way)
  int current = 0;
  bool together = false;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    final first = widget.initial.where((f) => kindOf(f) == FileKind.pdf).firstOrNull;
    if (first != null) WidgetsBinding.instance.addPostFrameCallback((_) => loadPdf(first));
  }

  @override
  void onLoaded() => setState(() {
        turns = List.filled(pageCount, 0);
        current = 0;
        together = pageCount > 1;
      });

  @override
  void dispose() {
    pager.dispose();
    super.dispose();
  }

  int _norm(int d) => ((d % 360) + 360) % 360;
  int get _turned => turns.where((t) => _norm(t) != 0).length;

  void _turn(int by) => setState(() {
        if (together) {
          for (var i = 0; i < turns.length; i++) {
            turns[i] += by;
          }
        } else {
          turns[current] += by;
        }
      });

  String get _summary {
    final n = _turned;
    if (n == 0) return 'Nothing turned yet.';
    if (pageCount == 1) return 'Turned ${_name(turns[0])}.';
    if (n == pageCount && turns.every((t) => _norm(t) == _norm(turns[0]))) return 'Every page turned ${_name(turns[0])}.';
    return '$n of $pageCount pages turned.';
  }

  String _name(int d) => switch (_norm(d)) { 90 => 'right', 180 => 'upside down', 270 => 'left', _ => 'back' };

  Future<void> _save() async {
    setState(() => busy = true);
    final sw = Stopwatch()..start();
    try {
      final dir = await Store.scratch();
      final out = await _n.organize(path!, [for (var i = 0; i < pageCount; i++) (i, _norm(turns[i]))], p.join(dir.path, '${baseName(path!)} rotated.pdf'), password: password);
      final kept = await Store.keep(out);
      if (!mounted) return;
      await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => ResultPage(tool: widget.tool, elapsed: sw.elapsed, result: JobResult(files: [kept], message: _summary)),
      ));
    } on JobFailure catch (e) {
      if (mounted) toast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget _turnButton(IconData icon, String label, int by) => Semantics(
        button: true,
        label: together ? '$label, every page' : '$label, page ${current + 1}',
        excludeSemantics: true,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          IconButton.filledTonal(onPressed: busy ? null : () => _turn(by), iconSize: 28, padding: const EdgeInsets.all(16), icon: Icon(icon)),
          const SizedBox(height: 4),
          Text(label, style: Txt.caption(context)),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    if (path == null) return Scaffold(appBar: AppBar(), body: pickPrompt(widget.tool));
    final t = Tone.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(widget.tool.title)),
      body: PdfDocumentViewBuilder.file(path!, passwordProvider: () => password, builder: (c, doc) {
        if (doc == null || turns.length != doc.pages.length) return const Center(child: CircularProgressIndicator());
        return PageView.builder(
          controller: pager,
          itemCount: doc.pages.length,
          onPageChanged: (i) => setState(() => current = i),
          itemBuilder: (c, i) => Padding(
            padding: const EdgeInsets.all(20),
            child: LayoutBuilder(builder: (c, box) {
              // Sized to fit either way up, so the page keeps its size while it turns.
              final pg = doc.pages[i];
              final s = (box.maxWidth < box.maxHeight ? box.maxWidth : box.maxHeight) / (pg.width > pg.height ? pg.width : pg.height);
              return Center(
                child: AnimatedRotation(
                  turns: turns[i] / 360,
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOut,
                  child: Container(
                    width: pg.width * s,
                    height: pg.height * s,
                    decoration: BoxDecoration(color: Colors.white, boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .14), blurRadius: 12)]),
                    child: PdfPageView(document: doc, pageNumber: i + 1, decoration: const BoxDecoration(color: Colors.white)),
                  ),
                ),
              );
            }),
          ),
        );
      }),
      bottomNavigationBar: SafeArea(
        minimum: const EdgeInsets.fromLTRB(16, 4, 16, 12),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Row(children: [
            _turnButton(LucideIcons500.rotateCcw, 'Left', -90),
            Expanded(
              child: Text(pageCount > 1 ? 'Page ${current + 1} of $pageCount' : '', textAlign: TextAlign.center, style: Txt.small(context)),
            ),
            _turnButton(LucideIcons500.rotateCw, 'Right', 90),
          ]),
          if (pageCount > 1)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Turn every page together'),
              subtitle: Text(together ? 'Left and Right turn all pages.' : 'Left and Right turn only this page. Swipe for others.', style: Txt.caption(context)),
              value: together,
              onChanged: busy ? null : (v) => setState(() => together = v),
            ),
          const SizedBox(height: 6),
          Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(_summary, style: Txt.small(context).copyWith(color: t.ink2), textAlign: TextAlign.center)),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: busy || _turned == 0 ? null : _save,
              child: busy ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white)) : const Text('Save turned PDF'),
            ),
          ),
        ]),
      ),
    );
  }
}

class DeletePagesJob extends ToolJob {
  final pages = TextEditingController();
  @override
  String get action => 'Delete pages';
  @override
  String? check(List<String> files) => pages.text.trim().isEmpty ? 'Type the pages to delete.' : null;
  @override
  Widget options(BuildContext context, List<String> files) => OptionCard(
        title: 'Pages to delete',
        subtitle: 'For example: 2, 5-7',
        child: TextField(controller: pages, onChanged: (_) => update(() {}), decoration: const InputDecoration(hintText: '2, 5-7')),
      );
  @override
  Future<JobResult> run(JobContext ctx, List<String> files) async {
    final f = files.first;
    final pw = ctx.password(f);
    final n = (await _n.info(f, password: pw)).pages;
    final drop = parseRanges(pages.text, n);
    if (drop == null) throw JobFailure('ranges', 'Those pages don\'t fit this PDF (it has $n pages).');
    final keep = [for (var i = 0; i < n; i++) if (!drop.any((r) => i >= r.$1 && i <= r.$2)) (i, 0)];
    if (keep.isEmpty) throw JobFailure('empty', 'That would delete every page.');
    final dir = await Store.scratch();
    return JobResult(files: [await Store.keep(await _n.organize(f, keep, p.join(dir.path, '${baseName(f)} trimmed.pdf'), password: pw))]);
  }
}

class SheetToPdfJob extends ToolJob {
  @override
  String get action => 'Make PDF';
  @override
  Widget options(BuildContext context, List<String> files) => const OptionCard(
        title: 'What you get',
        child: Text('Every sheet as a table, on as many pages as it needs. Wide sheets are turned sideways. Values are shown as stored (formulas show their last result).'),
      );
  @override
  Future<JobResult> run(JobContext ctx, List<String> files) async {
    final outs = <String>[];
    for (final f in files) {
      ctx.progress('Converting ${p.basename(f)}…');
      final sheets = await readSpreadsheetAsync(f);
      if (sheets.every((s) => s.rows.isEmpty)) throw JobFailure('empty', '"${p.basename(f)}" has no cells with values.');
      final dir = await Store.scratch();
      final out = p.join(dir.path, '${baseName(f)}.pdf');
      await sheetsToPdf(sheets, out);
      outs.add(await Store.keep(out));
    }
    return JobResult(files: outs);
  }
}

class SlidesToPdfJob extends ToolJob {
  @override
  String get action => 'Make PDF';
  @override
  Widget options(BuildContext context, List<String> files) => const OptionCard(
        title: 'What you get',
        child: Text('One page per slide with its title, text and pictures. Slide designs and animations are left out.'),
      );
  @override
  Future<JobResult> run(JobContext ctx, List<String> files) async {
    final outs = <String>[];
    for (final f in files) {
      ctx.progress('Converting ${p.basename(f)}…');
      final dir = await Store.scratch();
      final blocks = await readPptx(f, dir);
      outs.add(await Store.keep(await _n.richToPdf(blocks, p.join(dir.path, '${baseName(f)}.pdf'))));
    }
    return JobResult(files: outs);
  }
}

class PdfToSheetJob extends ToolJob {
  bool perPage = false;
  @override
  String get action => 'Make Excel file';
  @override
  Widget options(BuildContext context, List<String> files) => Column(children: [
        const OptionCard(
          title: 'How it works',
          child: Text('Each line of text becomes a row; wide gaps between words split it into columns. Works best for simple tables made on a computer, not for scans.'),
        ),
        const SizedBox(height: 12),
        Card(child: SwitchListTile(value: perPage, onChanged: (v) => update(() => perPage = v), title: const Text('A sheet for each page'))),
      ]);
  @override
  Future<JobResult> run(JobContext ctx, List<String> files) async {
    final f = files.first;
    ctx.progress('Reading the PDF…');
    final text = await _n.text(f, password: ctx.password(f));
    if (text.replaceAll(RegExp(r'\s'), '').isEmpty) throw JobFailure('noText', 'This PDF has no text in it (it may be a scan). Make it searchable first.');
    final pages = text.split('\u000C');
    final sheets = perPage
        ? [for (final (i, pg) in pages.indexed) if (pg.trim().isNotEmpty) Sheet('Page ${i + 1}', textToRows(pg))]
        : [Sheet(baseName(f), textToRows(pages.join('\n')))];
    final dir = await Store.scratch();
    final out = p.join(dir.path, '${baseName(f)}.xlsx');
    await writeXlsx(out, sheets);
    return JobResult(files: [await Store.keep(out)]);
  }
}

class PdfToSlidesJob extends ToolJob {
  @override
  String get action => 'Make PowerPoint';
  @override
  Widget options(BuildContext context, List<String> files) =>
      const OptionCard(title: 'What you get', child: Text('A .pptx with one slide per page, each page as a sharp picture. Opens in PowerPoint, Keynote and Google Slides.'));
  @override
  Future<JobResult> run(JobContext ctx, List<String> files) async {
    final f = files.first;
    ctx.progress('Drawing pages…');
    final dir = await Store.scratch();
    final imgs = await _n.toImages(f, dir.path, 'slide', dpi: 160, quality: .88, password: ctx.password(f));
    final pics = <({String file, int width, int height})>[];
    for (final i in imgs) {
      final info = await _n.imageInfo(i);
      pics.add((file: i, width: info.width, height: info.height));
    }
    ctx.progress('Making slides…');
    final out = p.join(dir.path, '${baseName(f)}.pptx');
    await writePptx(out, pics);
    return JobResult(files: [await Store.keep(out)]);
  }
}

class ComparePdfJob extends ToolJob {
  @override
  String get action => 'Compare';
  @override
  String? check(List<String> files) => files.length != 2 ? 'Add exactly two PDFs.' : null;
  @override
  bool get reorderable => true;
  @override
  Future<JobResult> run(JobContext ctx, List<String> files) async {
    ctx.progress('Reading both PDFs…');
    final a = await _n.text(files[0], password: ctx.password(files[0]));
    final b = await _n.text(files[1], password: ctx.password(files[1]));
    ctx.progress('Comparing…');
    final diff = await diffLines(a, b);
    return JobResult(custom: (context) => CompareResultPage(a: files[0], b: files[1], diff: diff));
  }
}

class CompareResultPage extends StatefulWidget {
  const CompareResultPage({super.key, required this.a, required this.b, required this.diff});
  final String a, b;
  final List<DiffLine> diff;
  @override
  State<CompareResultPage> createState() => _CompareResultPageState();
}

class _CompareResultPageState extends State<CompareResultPage> {
  bool onlyChanges = true;
  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final added = widget.diff.where((d) => d.op == DiffOp.added).length;
    final removed = widget.diff.where((d) => d.op == DiffOp.removed).length;
    final shown = onlyChanges ? widget.diff.where((d) => d.op != DiffOp.same).toList() : widget.diff;
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Differences')),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(added + removed == 0 ? 'The text of both PDFs is the same.' : '$removed line${removed == 1 ? '' : 's'} only in the first, $added only in the second.', style: t.titleMedium),
            const SizedBox(height: 6),
            Text('− ${p.basename(widget.a)}', style: t.bodySmall?.copyWith(color: dark ? const Color(0xFFFDA29B) : const Color(0xFFB42318))),
            Text('+ ${p.basename(widget.b)}', style: t.bodySmall?.copyWith(color: dark ? const Color(0xFF75E0A7) : const Color(0xFF067647))),
            SwitchListTile(contentPadding: EdgeInsets.zero, value: onlyChanges, onChanged: (v) => setState(() => onlyChanges = v), title: const Text('Show only changes')),
          ]),
        ),
        const Divider(),
        Expanded(
          child: ListView.builder(
            itemCount: shown.length,
            itemBuilder: (c, i) {
              final d = shown[i];
              final (bg, sign) = switch (d.op) {
                DiffOp.added => (const Color(0x2212A150), '+'),
                DiffOp.removed => (const Color(0x22E5484D), '−'),
                _ => (Colors.transparent, ' '),
              };
              return Container(
                color: bg,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                child: Text('$sign  ${d.text}', style: const TextStyle(fontFamily: 'monospace', fontSize: 13, height: 1.35)),
              );
            },
          ),
        ),
      ]),
    );
  }
}

/// Words to black out, and boxes drawn on pages.
class RedactPage extends StatefulWidget {
  const RedactPage({super.key, required this.tool, this.initial = const []});
  final ToolDef tool;
  final List<String> initial;
  @override
  State<RedactPage> createState() => _RedactPageState();
}

class _RedactPageState extends State<RedactPage> with OnePdf {
  final terms = TextEditingController();
  final boxes = <int, List<Rect>>{};

  bool busy = false;

  @override
  void initState() {
    super.initState();
    final first = widget.initial.where((f) => kindOf(f) == FileKind.pdf).firstOrNull;
    if (first != null) WidgetsBinding.instance.addPostFrameCallback((_) => loadPdf(first));
  }

  Future<void> _save() async {
    final words = terms.text.split(RegExp(r'[,\n]')).map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
    final list = [
      for (final e in boxes.entries)
        for (final r in e.value) {'page': e.key, 'x': r.left, 'y': r.top, 'w': r.width, 'h': r.height},
    ];
    if (words.isEmpty && list.isEmpty) return toast(context, 'Type words to hide, or tap a page to mark areas.');
    setState(() => busy = true);
    final sw = Stopwatch()..start();
    try {
      final dir = await Store.scratch();
      final r = await _n.redact(path!, p.join(dir.path, '${baseName(path!)} redacted.pdf'), boxes: list, terms: words, password: password);
      final kept = await Store.keep(r.out);
      if (!mounted) return;
      await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => ResultPage(
          tool: widget.tool,
          elapsed: sw.elapsed,
          result: JobResult(
            files: [kept],
            message: '${words.isEmpty ? '' : 'Found ${r.found} match${r.found == 1 ? '' : 'es'}. '}Blacked out on ${r.pages} page${r.pages == 1 ? '' : 's'}. '
                'Those pages are now pictures, so the hidden text is really gone.',
          ),
        ),
      ));
    } on JobFailure catch (e) {
      if (mounted) toast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  List<String> get _words => terms.text.split(RegExp(r'[,\n]')).map((s) => s.trim()).where((s) => s.isNotEmpty).toList();

  /// What will be hidden, in one line above the button.
  String get _summary {
    final w = _words.length, areas = boxes.values.fold<int>(0, (n, l) => n + l.length), pages = boxes.values.where((l) => l.isNotEmpty).length;
    if (w == 0 && areas == 0) return 'Type words to hide, or tap a page to mark areas.';
    return 'Hiding ${[
      if (w > 0) '$w word${w == 1 ? '' : 's'} everywhere',
      if (areas > 0) '$areas area${areas == 1 ? '' : 's'} on $pages page${pages == 1 ? '' : 's'}',
    ].join(' and ')}.';
  }

  @override
  Widget build(BuildContext context) {
    if (path == null) return Scaffold(appBar: AppBar(), body: pickPrompt(widget.tool));
    return Scaffold(
      appBar: AppBar(title: Text(widget.tool.title)),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: [
        OptionCard(
          title: 'Words to hide everywhere',
          subtitle: 'Names, phone numbers, account numbers… separate with commas.',
          child: TextField(controller: terms, minLines: 1, maxLines: 3, onChanged: (_) => setState(() {}), decoration: const InputDecoration(hintText: 'e.g. Ravi Kumar, 98765 43210')),
        ),
        const SizedBox(height: 12),
        OptionCard(
          title: 'Mark areas by hand',
          subtitle: 'Tap a page to draw boxes over signatures, photos or anything else.',
          child: PdfDocumentViewBuilder.file(path!, passwordProvider: () => password, builder: (c, doc) {
            if (doc == null) return const SizedBox(height: 200, child: Center(child: CircularProgressIndicator()));
            Widget pageView(int i) => PdfPageView(document: doc, pageNumber: i + 1, decoration: const BoxDecoration(color: Colors.white));
            void edit(int i) => Navigator.of(context).push(MaterialPageRoute(
                  fullscreenDialog: true,
                  builder: (_) => PageMarkEditor(
                    pageCount: doc.pages.length,
                    initialPage: i,
                    aspectOf: (p) => doc.pages[p].width / doc.pages[p].height,
                    pageBuilder: pageView,
                    boxes: boxes,
                    onChanged: (b) => setState(() => boxes
                      ..clear()
                      ..addAll(b)),
                  ),
                ));
            // Thumbnails only take taps, so the screen always scrolls; drawing happens in the editor.
            return GridView.count(
              crossAxisCount: 3,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 12,
              crossAxisSpacing: 12,
              childAspectRatio: .62,
              children: [
                for (var i = 0; i < doc.pages.length; i++)
                  Semantics(
                    button: true,
                    label: 'Page ${i + 1}, ${(boxes[i] ?? const []).length} boxes. Tap to mark areas.',
                    child: InkWell(
                      onTap: () => edit(i),
                      borderRadius: BorderRadius.circular(10),
                      child: Column(children: [
                        Expanded(
                          child: Center(
                            child: AspectRatio(
                              aspectRatio: doc.pages[i].width / doc.pages[i].height,
                              child: Container(
                                decoration: BoxDecoration(
                                  border: Border.all(color: (boxes[i] ?? const []).isEmpty ? Tone.of(context).line : Brand.accent, width: (boxes[i] ?? const []).isEmpty ? 1 : 2),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                clipBehavior: Clip.antiAlias,
                                child: LayoutBuilder(builder: (c, box) => Stack(children: [
                                      Positioned.fill(child: pageView(i)),
                                      for (final r in boxes[i] ?? const <Rect>[])
                                        Positioned(left: r.left * box.maxWidth, top: r.top * box.maxHeight, width: r.width * box.maxWidth, height: r.height * box.maxHeight, child: const ColoredBox(color: Colors.black)),
                                    ])),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          (boxes[i] ?? const []).isEmpty ? 'Page ${i + 1}' : 'Page ${i + 1} · ${(boxes[i] ?? const []).length} box${(boxes[i] ?? const []).length == 1 ? '' : 'es'}',
                          style: Txt.caption(context),
                        ),
                      ]),
                    ),
                  ),
              ],
            );
          }),
        ),
      ]),
      bottomNavigationBar: SafeArea(
        minimum: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(_summary, style: Txt.small(context), textAlign: TextAlign.center)),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: busy ? null : _save,
              child: busy ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white)) : const Text('Black out'),
            ),
          ),
        ]),
      ),
    );
  }
}

/// Fill in a PDF form: every field as a normal input.
class FillFormPage extends StatefulWidget {
  const FillFormPage({super.key, required this.tool, this.initial = const []});
  final ToolDef tool;
  final List<String> initial;
  @override
  State<FillFormPage> createState() => _FillFormPageState();
}

class _FillFormPageState extends State<FillFormPage> with OnePdf {
  List<PdfFormField>? fields;
  final controllers = <String, TextEditingController>{};
  bool flatten = false, busy = false;

  @override
  void initState() {
    super.initState();
    final first = widget.initial.where((f) => kindOf(f) == FileKind.pdf).firstOrNull;
    if (first != null) WidgetsBinding.instance.addPostFrameCallback((_) => loadPdf(first));
  }

  @override
  void onLoaded() async {
    try {
      final f = await _n.formFields(path!, password: password);
      setState(() {
        fields = f;
        for (final x in f) {
          if (x.type == 'text') controllers[x.id] = TextEditingController(text: x.value);
        }
      });
    } on JobFailure catch (e) {
      if (mounted) toast(context, e.message, error: true);
    }
  }

  Future<void> _save() async {
    setState(() => busy = true);
    final sw = Stopwatch()..start();
    try {
      final values = <String, String>{for (final f in fields!) f.id: f.type == 'text' ? controllers[f.id]!.text : f.value};
      final dir = await Store.scratch();
      final out = await _n.fillForm(path!, values, p.join(dir.path, '${baseName(path!)} filled.pdf'), flatten: flatten, password: password);
      final kept = await Store.keep(out);
      if (mounted) await Navigator.of(context).push(MaterialPageRoute(builder: (_) => ResultPage(tool: widget.tool, result: JobResult(files: [kept]), elapsed: sw.elapsed)));
    } on JobFailure catch (e) {
      if (mounted) toast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (path == null) return Scaffold(appBar: AppBar(), body: pickPrompt(widget.tool));
    final f = fields;
    return Scaffold(
      appBar: AppBar(title: Text(widget.tool.title)),
      body: f == null
          ? const Center(child: CircularProgressIndicator())
          : f.isEmpty
              ? const Center(child: Padding(padding: EdgeInsets.all(32), child: Text('This PDF has no fillable fields. Use "Edit PDF" to type on it instead.', textAlign: TextAlign.center)))
              : ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: [
                  Text('${f.length} field${f.length == 1 ? '' : 's'}', style: Theme.of(context).textTheme.bodySmall),
                  const SizedBox(height: 8),
                  for (final x in f)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: switch (x.type) {
                        'check' => Card(child: CheckboxListTile(value: x.value == 'true', title: Text(fieldLabel(x.name)), subtitle: Text('Page ${x.page + 1}'), onChanged: (v) => setState(() => x.value = '${v ?? false}'))),
                        'radio' || 'choice' => Card(
                            child: ListTile(
                              title: Text(fieldLabel(x.name)),
                              subtitle: Text('Page ${x.page + 1}'),
                              trailing: DropdownButton<String>(
                                value: x.options.contains(x.value) ? x.value : null,
                                hint: const Text('Choose'),
                                items: [for (final o in x.options) DropdownMenuItem(value: o, child: Text(o))],
                                onChanged: (v) => setState(() => x.value = v ?? ''),
                              ),
                            ),
                          ),
                        _ => TextField(controller: controllers[x.id], decoration: InputDecoration(labelText: fieldLabel(x.name), helperText: 'Page ${x.page + 1}')),
                      },
                    ),
                  Card(child: SwitchListTile(value: flatten, onChanged: (v) => setState(() => flatten = v), title: const Text('Lock the answers'), subtitle: const Text('Flatten so they can\'t be changed'))),
                ]),
      bottomNavigationBar: (f == null || f.isEmpty)
          ? null
          : SafeArea(
              minimum: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: FilledButton(onPressed: busy ? null : _save, child: busy ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white)) : const Text('Save filled PDF')),
            ),
    );
  }
}

/// A PDF form field's internal name in plain words: "applicant.full_name" -> "Full name".
String fieldLabel(String name) {
  var n = name.split('.').last.replaceAll(RegExp(r'\[\d+\]$'), '');
  n = n.replaceAllMapped(RegExp(r'([a-z])([A-Z])'), (m) => '${m[1]} ${m[2]}').replaceAll(RegExp(r'[_\-]+'), ' ').trim();
  if (n.isEmpty) return name;
  return n[0].toUpperCase() + n.substring(1).toLowerCase();
}

/// "2026-12-12T22:12:57+05:30" -> "12 Dec 2026, 22:12"; anything unreadable is shown as it is.
String readableDate(String raw) {
  final d = DateTime.tryParse(raw);
  if (d == null) return raw;
  final l = d.toLocal();
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return '${l.day} ${months[l.month - 1]} ${l.year}, ${l.hour.toString().padLeft(2, '0')}:${l.minute.toString().padLeft(2, '0')}';
}

/// Title, author and the like: view, change or wipe.
class MetadataPage extends StatefulWidget {
  const MetadataPage({super.key, required this.tool, this.initial = const []});
  final ToolDef tool;
  final List<String> initial;
  @override
  State<MetadataPage> createState() => _MetadataPageState();
}

class _MetadataPageState extends State<MetadataPage> with OnePdf {
  Map<String, Object?>? meta;
  final c = {for (final k in const ['title', 'author', 'subject', 'keywords', 'creator', 'producer']) k: TextEditingController()};
  bool busy = false;

  @override
  void initState() {
    super.initState();
    final first = widget.initial.where((f) => kindOf(f) == FileKind.pdf).firstOrNull;
    if (first != null) WidgetsBinding.instance.addPostFrameCallback((_) => loadPdf(first));
  }

  @override
  void onLoaded() async {
    try {
      final m = await _n.metadata(path!, password: password);
      setState(() {
        meta = m;
        for (final e in c.entries) {
          e.value.text = '${m[e.key] ?? ''}';
        }
      });
    } on JobFailure catch (e) {
      if (mounted) toast(context, e.message, error: true);
    }
  }

  Future<void> _save({bool wipe = false}) async {
    setState(() => busy = true);
    final sw = Stopwatch()..start();
    try {
      final dir = await Store.scratch();
      final out = await _n.setMetadata(path!, wipe ? {} : {for (final e in c.entries) e.key: e.value.text.trim()}, p.join(dir.path, '${baseName(path!)}${wipe ? ' clean' : ''}.pdf'), password: password);
      final kept = await Store.keep(out);
      if (mounted) {
        await Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => ResultPage(tool: widget.tool, result: JobResult(files: [kept], message: wipe ? 'Author, title, app names and dates were removed.' : null), elapsed: sw.elapsed),
        ));
      }
    } on JobFailure catch (e) {
      if (mounted) toast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (path == null) return Scaffold(appBar: AppBar(), body: pickPrompt(widget.tool));
    final m = meta;
    const labels = {'title': 'Title', 'author': 'Author', 'subject': 'Subject', 'keywords': 'Keywords', 'creator': 'Made in (app)', 'producer': 'Turned into PDF by (app)'};
    return Scaffold(
      appBar: AppBar(title: Text(widget.tool.title)),
      body: m == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Text([
                    '${m['pages']} page${m['pages'] == 1 ? '' : 's'}${m['encrypted'] == true ? ' · locked' : ''}',
                    if ('${m['created'] ?? ''}'.isNotEmpty) 'Created ${readableDate('${m['created']}')}',
                    if ('${m['modified'] ?? ''}'.isNotEmpty) 'Last changed ${readableDate('${m['modified']}')}',
                  ].join('\n')),
                ),
              ),
              const SizedBox(height: 12),
              for (final e in c.entries)
                Padding(padding: const EdgeInsets.only(bottom: 10), child: TextField(controller: e.value, decoration: InputDecoration(labelText: labels[e.key]))),
            ]),
      bottomNavigationBar: m == null
          ? null
          : SafeArea(
              minimum: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: Row(children: [
                Expanded(
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(54)),
                    onPressed: busy ? null : () => _save(wipe: true),
                    child: const Text('Remove all'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(child: FilledButton(onPressed: busy ? null : _save, child: const Text('Save'))),
              ]),
            ),
    );
  }
}
