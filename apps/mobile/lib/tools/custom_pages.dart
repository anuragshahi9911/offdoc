import 'package:flutter/gestures.dart' show DragStartBehavior;

import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons_500.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pdfrx/pdfrx.dart';

import '../core/files.dart';
import '../core/native.dart';
import '../core/platform.dart';
import '../core/settings.dart';
import '../ui/common.dart';
import '../ui/gesture_coach.dart';
import '../ui/theme.dart';
import '../ui/page_adjust.dart';
import '../ui/tool_page.dart';
import 'doc_image_tools.dart';
import 'pdf_tools.dart';
import 'sign_geometry.dart';

final _n = Native.instance;

Future<void> _showResult(BuildContext context, ToolDef tool, List<String> files, Stopwatch sw) => Navigator.of(context).push(
  MaterialPageRoute(
    builder: (_) => ResultPage(
      tool: tool,
      result: JobResult(files: files),
      elapsed: sw.elapsed,
    ),
  ),
);

/// Asks for a PDF (and its password) when the page opens without one.
mixin OnePdf<T extends StatefulWidget> on State<T> {
  String? path;
  String? password;
  int pageCount = 0;

  Future<bool> loadPdf(String f) async {
    try {
      var info = await _n.info(f);
      String? pw;
      while (info.locked) {
        if (!mounted) return false;
        pw = await askPassword(context, title: 'Password needed', message: '"${p.basename(f)}" is locked.');
        if (pw == null) return false;
        info = await _n.info(f, password: pw);
        if (info.locked && mounted) toast(context, 'That password didn\'t open it.', error: true);
      }
      setState(() {
        path = f;
        password = pw;
        pageCount = info.pages;
      });
      onLoaded();
      return true;
    } on JobFailure catch (e) {
      if (mounted) toast(context, e.message, error: true);
      return false;
    }
  }

  void onLoaded() {}

  Future<void> pickPdf() async {
    final f = await pickFor(context, Accept.pdf);
    if (f.isNotEmpty) await loadPdf(f.first);
  }

  Widget pickPrompt(ToolDef tool) => ListView(
    padding: const EdgeInsets.fromLTRB(24, 0, 24, 28),
    children: [
      PageTitle(tool.title, lead: tool.blurb),
      const SizedBox(height: 26),
      PaperSheet(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            IconWell(tool.icon, size: 48, hue: Hue.of(context, tool.family)),
            const SizedBox(height: 14),
            Text('Choose a PDF', style: manrope(22, 800, height: 1.2, tracking: -2, color: Tone.of(context).ink)),
            const SizedBox(height: 6),
            Text('Or share it to OffDoc from any app.', style: Txt.small(context)),
            const SizedBox(height: 18),
            FilledButton(onPressed: pickPdf, child: const Text('Choose a PDF')),
          ],
        ),
      ),
    ],
  );
}

// ---------- Organize pages ----------

class OrganizePage extends StatefulWidget {
  const OrganizePage({super.key, required this.tool, this.initial = const []});
  final ToolDef tool;
  final List<String> initial;
  @override
  State<OrganizePage> createState() => _OrganizePageState();
}

class _OrganizePageState extends State<OrganizePage> with OnePdf {
  List<(int, int)> pages = [];
  final selected = <int>{};
  bool busy = false;

  @override
  void initState() {
    super.initState();
    final first = widget.initial.where((f) => kindOf(f) == FileKind.pdf).firstOrNull;
    if (first != null) WidgetsBinding.instance.addPostFrameCallback((_) => loadPdf(first));
  }

  @override
  void onLoaded() => setState(() => pages = [for (var i = 0; i < pageCount; i++) (i, 0)]);

  void _rotate(int at, int by) => setState(() => pages[at] = (pages[at].$1, (pages[at].$2 + by) % 360));

  Future<void> _save() async {
    if (pages.isEmpty) return toast(context, 'Keep at least one page.');
    setState(() => busy = true);
    final sw = Stopwatch()..start();
    try {
      final dir = await Store.scratch();
      final out = await _n.organize(path!, pages, p.join(dir.path, '${baseName(path!)} edited.pdf'), password: password);
      final kept = await Store.keep(out);
      if (mounted) await _showResult(context, widget.tool, [kept], sw);
    } on JobFailure catch (e) {
      if (mounted) toast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (path == null) return Scaffold(appBar: AppBar(), body: pickPrompt(widget.tool));
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.tool.title),
        actions: [if (selected.isNotEmpty) TextButton(onPressed: () => setState(selected.clear), child: Text('Clear (${selected.length})'))],
      ),
      body: PdfDocumentViewBuilder.file(
        path!,
        passwordProvider: () => password,
        builder: (context, doc) {
          if (doc == null) return const Center(child: CircularProgressIndicator());
          return ReorderableListView.builder(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
            header: Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text('${pages.length} of $pageCount pages kept. Drag to reorder, tap to select.', style: t.bodySmall),
            ),
            itemCount: pages.length,
            onReorderItem: (a, b) => setState(() {
              pages.insert(b, pages.removeAt(a));
              selected.clear();
            }),
            itemBuilder: (c, i) {
              final (idx, rot) = pages[i];
              final sel = selected.contains(i);
              return Padding(
                key: ValueKey('$idx-$i'),
                padding: const EdgeInsets.only(bottom: 10),
                child: Card(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(18),
                    side: BorderSide(color: sel ? Brand.accent : Theme.of(context).colorScheme.outlineVariant, width: sel ? 2 : 1),
                  ),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(18),
                    onTap: () => setState(() => sel ? selected.remove(i) : selected.add(i)),
                    child: Padding(
                      padding: const EdgeInsets.all(10),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 70,
                            height: 92,
                            child: RotatedBox(
                              quarterTurns: rot ~/ 90,
                              child: PdfPageView(
                                document: doc,
                                pageNumber: idx + 1,
                                maximumDpi: 60,
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .12), blurRadius: 4)],
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('Page ${idx + 1}', style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                                if (rot != 0) Text('Turned $rot°', style: t.bodySmall),
                              ],
                            ),
                          ),
                          IconButton(tooltip: 'Turn left', icon: const Icon(LucideIcons500.rotateCcw), onPressed: () => _rotate(i, 270)),
                          IconButton(tooltip: 'Turn right', icon: const Icon(LucideIcons500.rotateCw), onPressed: () => _rotate(i, 90)),
                          IconButton(
                            tooltip: 'Remove page',
                            icon: const Icon(LucideIcons500.trash2),
                            onPressed: () => setState(() {
                              pages.removeAt(i);
                              selected.clear();
                            }),
                          ),
                          ReorderableDragStartListener(
                            index: i,
                            child: const Padding(padding: EdgeInsets.all(6), child: Icon(LucideIcons500.gripVertical)),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          );
        },
      ),
      bottomNavigationBar: SafeArea(
        minimum: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (selected.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => setState(() {
                          for (final i in selected) {
                            _rotate(i, 90);
                          }
                        }),
                        icon: const Icon(LucideIcons500.rotateCw),
                        label: const Text('Turn'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => setState(() {
                          final keep = [for (final i in selected.toList()..sort()) pages[i]];
                          pages = keep;
                          selected.clear();
                        }),
                        icon: const Icon(LucideIcons500.focus),
                        label: const Text('Keep only'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => setState(() {
                          final drop = selected.toList()..sort((a, b) => b - a);
                          for (final i in drop) {
                            pages.removeAt(i);
                          }
                          selected.clear();
                        }),
                        icon: const Icon(LucideIcons500.trash2),
                        label: const Text('Delete'),
                      ),
                    ),
                  ],
                ),
              ),
            FilledButton(
              onPressed: busy ? null : _save,
              child: busy
                  ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white))
                  : const Text('Save new PDF'),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------- Sign ----------

/// Where a signature sits: page, centre (fractions of the page), width (fraction of page width,
/// before turning), angle (radians, clockwise), and whether "Sign every page" put it there.
typedef _Mark = ({int page, Offset center, double width, double angle, bool copy});

class SignPage extends StatefulWidget {
  const SignPage({super.key, required this.tool, this.initial = const []});
  final ToolDef tool;
  final List<String> initial;
  @override
  State<SignPage> createState() => _SignPageState();
}

class _SignPageState extends State<SignPage> with OnePdf {
  String? signature;
  double sigAspect = 2.5; // width / height of the drawn signature image
  int sigVersion = 0; // bumps when the image file changes, so the page shows the new one
  int page = 0;
  // Every place the signature goes: page, centre (fractions of the page), width (fraction of page
  // width, before turning) and angle (radians, clockwise).
  final marks = <_Mark>[];
  int? selected; // index into marks
  double _pageAspect = 1 / 1.414; // the shown page's width / height (A4 until a page is laid out)
  bool busy = false;

  @override
  void initState() {
    super.initState();
    _loadSaved();
    final first = widget.initial.where((f) => kindOf(f) == FileKind.pdf).firstOrNull;
    if (first != null) WidgetsBinding.instance.addPostFrameCallback((_) => loadPdf(first));
  }

  Future<String> get _sigPath async => p.join((await getApplicationSupportDirectory()).path, 'signature.png');

  Future<void> _loadSaved() async {
    final f = File(await _sigPath);
    if (f.existsSync()) await _useSignature(f.path);
  }

  Future<void> _useSignature(String path) async {
    final img = await decodeImageFromList(await File(path).readAsBytes());
    if (!mounted) return;
    setState(() {
      signature = path;
      sigAspect = img.width / (img.height == 0 ? 1 : img.height);
      sigVersion++;
      // a different signature (or one that loaded after the first was placed) keeps fitting the page
      for (var i = 0; i < marks.length; i++) {
        final m = marks[i];
        final w = math.min(m.width, _startWidth * 1.6);
        marks[i] = (page: m.page, center: _clamp(m.center, w, m.angle, _pageAspect), width: w, angle: m.angle, copy: m.copy);
      }
    });
  }

  @override
  void onLoaded() => setState(() {
    page = pageCount - 1;
    if (marks.isEmpty) {
      marks.add((page: page, center: _clamp(const Offset(.7, .86), _startWidth, 0, _pageAspect), width: _startWidth, angle: 0, copy: false));
      selected = 0;
    }
  });

  /// The shape (width / height) of page [p], once the document is open; the shown page's before that.
  double _aspectOf(int p) => p < _aspects.length ? _aspects[p] : _pageAspect;
  List<double> _aspects = const [];

  Offset _clamp(Offset c, double width, double angle, double pageAspect) => keepOnPage(c, width, angle, sigAspect, pageAspect);

  void _set(int i, {Offset? center, double? width, double? angle, double? pageAspect}) {
    final m = marks[i];
    final a = angle ?? m.angle, pa = pageAspect ?? _aspectOf(m.page);
    final w = fitWidth(width ?? m.width, a, sigAspect, pa); // never bigger than the page, whatever its turn
    setState(() => marks[i] = (page: m.page, center: _clamp(center ?? m.center, w, a, pa), width: w, angle: a, copy: m.copy));
  }

  void _move(int i, Offset c, double pageAspect) => _set(i, center: c, pageAspect: pageAspect);

  void _resize(double width, double pageAspect) {
    final i = selected;
    if (i != null) _set(i, width: width, pageAspect: pageAspect);
  }

  void _add(double pageAspect) {
    final last = selected == null ? null : marks[selected!];
    final w = last?.width ?? _startWidth, a = last?.angle ?? 0;
    setState(() {
      marks.add((page: page, center: _clamp(const Offset(.5, .5), w, a, pageAspect), width: w, angle: a, copy: false));
      selected = marks.length - 1;
    });
  }

  /// A quarter turn clockwise for the selected signature (two fingers turn it to any angle).
  void _turn(double pageAspect) {
    final i = selected;
    if (i == null) return;
    _set(i, angle: snapAngle(marks[i].angle + math.pi / 2), pageAspect: pageAspect);
  }

  /// "Every page": copies the selected signature to each page that has none, each as its own
  /// signature, so any one page's copy can then be moved, turned or resized on its own. Turning it
  /// off removes those copies.
  /// The signatures "Sign every page" added (not ones placed by hand).
  int get _copies => marks.where((m) => m.copy).length;

  /// Turning "every page" off removes the copies, which may have been placed by hand: ask first.
  Future<void> _toggleEveryPage(bool on) async {
    if (!on && _copies > 0) {
      final n = _copies;
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text('Remove from the other $n ${n == 1 ? 'page' : 'pages'}?'),
          content: const Text('The signatures "Sign every page" added go, including any you moved or turned. Ones you placed yourself stay.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Keep them')),
            TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Remove')),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    _everyPage(on);
  }

  /// Puts the selected signature's place, size and turn on every page (each kept on its own page).
  Future<void> _applyToAll() async {
    final i = selected;
    if (i == null || i >= marks.length) return;
    final src = marks[i];
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Use page ${src.page + 1}\'s spot everywhere?'),
        content: const Text('The copies on other pages move to this place, size and turn, including ones you adjusted. Signatures you placed yourself stay.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Use everywhere')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() {
      // only the copies move (one per page); signatures placed by hand stay where they are
      final has = <int>{};
      for (var k = 0; k < marks.length; k++) {
        final m = marks[k];
        has.add(m.page);
        if (k == i || !m.copy) continue;
        final pa = _aspectOf(m.page), w = fitWidth(src.width, src.angle, sigAspect, pa);
        marks[k] = (page: m.page, center: _clamp(src.center, w, src.angle, pa), width: w, angle: src.angle, copy: true);
      }
      for (var p = 0; p < pageCount; p++) {
        if (has.contains(p)) continue;
        final pa = _aspectOf(p), w = fitWidth(src.width, src.angle, sigAspect, pa);
        marks.add((page: p, center: _clamp(src.center, w, src.angle, pa), width: w, angle: src.angle, copy: true));
      }
    });
    toast(context, 'Every page now matches page ${src.page + 1}.');
  }

  void _everyPage(bool on) {
    var added = 0;
    setState(() {
      if (on) {
        final src = selected != null && selected! < marks.length ? marks[selected!] : (marks.isEmpty ? null : marks.first);
        if (src == null) return;
        final has = marks.map((m) => m.page).toSet();
        for (var p = 0; p < pageCount; p++) {
          if (has.contains(p)) continue;
          final pa = _aspectOf(p), w = fitWidth(src.width, src.angle, sigAspect, pa);
          marks.add((page: p, center: _clamp(src.center, w, src.angle, pa), width: w, angle: src.angle, copy: true));
          added++;
        }
      } else {
        marks.removeWhere((m) => m.copy);
        final here = marks.lastIndexWhere((m) => m.page == page);
        selected = here < 0 ? (marks.isEmpty ? null : 0) : here;
      }
    });
    if (on && added == 0) toast(context, 'Every page already has a signature.');
  }

  // One finger drags a signature (or turns it by its round handle); two fingers anywhere on the page
  // turn and pinch the selected one. One finger only acts when it starts on a signature or handle.
  int? _gesture;
  bool _gTurning = false;
  double _gFinger = 0; // the finger's angle around the signature when a handle turn started
  Offset? _downAt; // where the finger first touched: a drag is only recognised after it has moved a little
  Offset _gFocal = Offset.zero, _gCenter = Offset.zero;
  double _gWidth = 0, _gAngle = 0;

  /// The selected signature's turn handle on this page, in page pixels (null when none is shown).
  ({Offset handle, Offset center, bool flipped})? _handleFor(Size box) {
    final i = selected;
    if (i == null || i >= marks.length || marks[i].page != page) return null;
    final m = marks[i];
    final h = turnHandle(m.center, m.width, m.angle, sigAspect, box);
    final inside = (box.width >= 44 && box.height >= 44) && Rect.fromLTWH(22, 22, box.width - 44, box.height - 44).contains(h.handle);
    // no room above (near the page's edge): the handle goes on the other side
    final r = inside ? (handle: h.handle, center: h.center, flipped: false) : (handle: h.center * 2 - h.handle, center: h.center, flipped: true);
    // never half off the page: touches outside it never arrive
    final keep = Offset(r.handle.dx.clamp(22, math.max(22, box.width - 22)).toDouble(), r.handle.dy.clamp(22, math.max(22, box.height - 22)).toDouble());
    return (handle: keep, center: r.center, flipped: r.flipped);
  }

  bool _onHandle(Offset at, Size box) {
    final h = _handleFor(box);
    return h != null && (at - h.handle).distance <= 26;
  }

  void _gestureStart(ScaleStartDetails d, double w, double h, double pageAspect) {
    _gesture = null;
    _gTurning = false;
    final down = d.pointerCount >= 2 ? d.localFocalPoint : (_downAt ?? d.localFocalPoint);
    final at = Offset(down.dx / w, down.dy / h);
    if (d.pointerCount >= 2) {
      final i = selected;
      _gesture = i != null && i < marks.length && marks[i].page == page ? i : marks.indexWhere((m) => m.page == page);
      if (_gesture! < 0) _gesture = null;
    } else if (_onHandle(down, Size(w, h))) {
      _gesture = selected;
      _gTurning = true;
      final m = marks[selected!];
      _gFinger = angleTowards(Offset(m.center.dx * w, m.center.dy * h), down);
    } else {
      final slop = Offset(14 / w, 14 / h);
      for (var i = marks.length - 1; i >= 0; i--) {
        final m = marks[i];
        if (m.page != page) continue;
        final e = signatureExtent(m.width, m.angle, sigAspect, pageAspect);
        final r = Rect.fromCenter(center: m.center, width: e.width + slop.dx * 2, height: e.height + slop.dy * 2);
        if (r.contains(at)) {
          _gesture = i;
          break;
        }
      }
    }
    final i = _gesture;
    if (i == null) return;
    setState(() => selected = i);
    _gFocal = d.localFocalPoint;
    _gCenter = marks[i].center;
    _gWidth = marks[i].width;
    _gAngle = marks[i].angle;
  }

  void _turnTo(int i, double angle, {Offset? center, double? width, required double pageAspect}) {
    final before = marks[i].angle;
    if (isStraight(angle) && (angle - before).abs() > 1e-9) HapticFeedback.selectionClick(); // a tick as it settles straight
    _set(i, center: center, width: width, angle: angle, pageAspect: pageAspect);
  }

  void _gestureUpdate(ScaleUpdateDetails d, double w, double h, double pageAspect) {
    final i = _gesture;
    if (i == null || i >= marks.length) return;
    if (_gTurning) {
      final c = Offset(marks[i].center.dx * w, marks[i].center.dy * h);
      // turn by how far the finger has gone round, so the first touch never makes it jump (the handle
      // may sit on the far side or be pulled in from the page edge)
      _turnTo(i, snapAngle(_gAngle + angleTowards(c, d.localFocalPoint) - _gFinger), pageAspect: pageAspect);
      return;
    }
    final moved = d.localFocalPoint - _gFocal;
    final center = _gCenter + Offset(moved.dx / w, moved.dy / h);
    if (d.pointerCount >= 2) {
      _turnTo(i, snapAngle(_gAngle + d.rotation), center: center, width: (_gWidth * d.scale).clamp(.08, .7).toDouble(), pageAspect: pageAspect);
    } else {
      _move(i, center, pageAspect);
    }
  }

  /// The signature turned to this angle, as a picture just big enough to hold it (made once per angle).
  final _turned = <int, String>{};
  Future<String> _turnedSignature(double angle) async {
    // keyed by signature version too, so a new signature never reuses an old turned picture
    final key = (angle * 180 / math.pi * 10).round() * 100000 + sigVersion;
    final known = _turned[key];
    if (known != null && File(known).existsSync()) return known;
    final src = await decodeImageFromList(await File(signature!).readAsBytes());
    final c = math.cos(angle).abs(), sn = math.sin(angle).abs();
    final bw = (src.width * c + src.height * sn).ceil(), bh = (src.width * sn + src.height * c).ceil();
    final rec = ui.PictureRecorder();
    Canvas(rec)
      ..translate(bw / 2, bh / 2)
      ..rotate(angle)
      ..drawImage(src, Offset(-src.width / 2, -src.height / 2), Paint()..filterQuality = FilterQuality.high);
    final img = await rec.endRecording().toImage(bw, bh);
    final png = await img.toByteData(format: ui.ImageByteFormat.png);
    final out = p.join((await Store.scratch()).path, 'signature-turned-$key-$sigVersion.png');
    await File(out).writeAsBytes(png!.buffer.asUint8List());
    return _turned[key] = out;
  }

  /// One stamp for a placed signature: a turned one goes in as a turned picture, as wide as it now is.
  Future<PdfOverlay> _overlay(_Mark m, {List<int>? pages}) async {
    final straight = m.angle.abs() < 1e-6;
    return PdfOverlay(
      kind: 'image',
      imagePath: straight ? signature : await _turnedSignature(m.angle),
      x: m.center.dx,
      y: m.center.dy,
      w: straight ? m.width : stampWidth(m.width, m.angle, sigAspect),
      pages: pages,
    );
  }

  /// Drops the old picture of the signature file from memory (shown ones too), so the new one loads.
  Future<void> _forget(String path) async {
    await FileImage(File(path)).evict();
    PaintingBinding.instance.imageCache
      ..clear()
      ..clearLiveImages();
  }

  /// A starting width that keeps a tall signature from running off the page.
  double get _startWidth => sigAspect >= 1 ? .32 : (.32 * sigAspect).clamp(.08, .32).toDouble();

  Future<void> _draw() async {
    final png = await Navigator.of(context).push<Uint8List>(MaterialPageRoute(fullscreenDialog: true, builder: (_) => const SignaturePadPage()));
    if (png == null) return;
    final path = await _sigPath;
    await File(path).writeAsBytes(png);
    await _forget(path);
    await _useSignature(path);
  }

  Future<void> _save() async {
    if (marks.isEmpty) return toast(context, 'Tap the page to place your signature.');
    setState(() => busy = true);
    final sw = Stopwatch()..start();
    try {
      final dir = await Store.scratch();
      final out = await _n.stamp(
        path!,
        [for (final m in marks) await _overlay(m, pages: [m.page])],
        p.join(dir.path, '${baseName(path!)} signed.pdf'),
        password: password,
      );
      final kept = await Store.keep(out);
      if (mounted) await _showResult(context, widget.tool, [kept], sw);
    } on JobFailure catch (e) {
      if (mounted) toast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (path == null) return Scaffold(appBar: AppBar(), body: pickPrompt(widget.tool));
    final t = Theme.of(context).textTheme;
    final page = Scaffold(
      appBar: AppBar(
        title: Text(widget.tool.title),
        actions: [
          if (signature != null) ...[
            IconButton(tooltip: 'How to place and turn', icon: const Icon(LucideIcons500.circleHelp), onPressed: () => setState(() => _coach = true)),
            TextButton.icon(onPressed: _draw, icon: const Icon(LucideIcons500.signature, size: 18), label: const Text('New signature')),
          ],
          const SizedBox(width: 4),
        ],
      ),
      body: _body(context, t),
      bottomNavigationBar: _bottom(context),
    );
    // The guide, the first time a signature is placed (and from ?): over the whole screen, modal,
    // and Back closes it.
    if (!(_coach && signature != null)) return page;
    return Stack(
      children: [
        page,
        Positioned.fill(
          child: PopScope(
            canPop: false,
            onPopInvokedWithResult: (_, _) => _closeCoach(),
            child: BlockSemantics(child: GestureCoach(steps: signingSteps, onDone: _closeCoach)),
          ),
        ),
      ],
    );
  }

  bool _coach = !AppSettings.instance.tipsSeen.contains('sign-page');
  void _closeCoach() {
    setState(() => _coach = false);
    AppSettings.instance.markTipSeen('sign-page');
  }

  Widget _body(BuildContext context, TextTheme t) {
    return signature == null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const IconBadge(LucideIcons500.penLine, Brand.pdf, size: 80),
                    const SizedBox(height: 16),
                    Text('First, draw your signature', style: t.titleLarge),
                    const SizedBox(height: 8),
                    Text('It\'s kept on this ${Host.device} for next time.', textAlign: TextAlign.center),
                    const SizedBox(height: 24),
                    FilledButton.icon(onPressed: _draw, icon: const Icon(LucideIcons500.signature), label: const Text('Draw signature')),
                  ],
                ),
              ),
            )
          : PdfDocumentViewBuilder.file(
              path!,
              passwordProvider: () => password,
              builder: (context, doc) {
                if (doc == null) return const Center(child: CircularProgressIndicator());
                final pg = doc.pages[page.clamp(0, doc.pages.length - 1)];
                final onPage = selected != null && selected! < marks.length && marks[selected!].page == page;
                final bigText = MediaQuery.textScalerOf(context).scale(10) > 13;
                // Nothing here scrolls: the page fills the space left, so dragging a signature never scrolls instead.
                return Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // with large text, room goes to the page; the ? guide still explains
                      if (!bigText) Text('Tap to place. Drag to move. Twist or pinch with two fingers to turn or resize.', style: t.bodySmall),
                      if (doc.pages.length > 1) PagePicker(
                          page: page,
                          count: doc.pages.length,
                          onChanged: (v) => setState(() {
                            page = v;
                            // that page's signature is ready to adjust, with no extra tap
                            final here = marks.lastIndexWhere((m) => m.page == v);
                            if (here >= 0) selected = here;
                          }),
                        ),
                      const SizedBox(height: 6),
                      Expanded(
                        child: Center(
                          child: AspectRatio(
                            aspectRatio: pg.width / pg.height,
                            child: LayoutBuilder(
                              builder: (c, box) {
                                final w = box.maxWidth, h = box.maxHeight, aspect = pg.width / pg.height;
                                _pageAspect = aspect;
                                if (_aspects.length != doc.pages.length) _aspects = [for (final p in doc.pages) p.width / p.height];
                                return Listener(
                                  onPointerDown: (e) => _downAt = e.localPosition,
                                  child: GestureDetector(
                                  dragStartBehavior: DragStartBehavior.down, // small nudges move the full distance
                                  // One finger drags a signature; two fingers turn it and pinch its size.
                                  onScaleStart: (d) => _gestureStart(d, w, h, aspect),
                                  onScaleUpdate: (d) => _gestureUpdate(d, w, h, aspect),
                                  onScaleEnd: (_) => _gesture = null,
                                  // A tap on the page moves the selected signature there (or places one if this page has none).
                                  onTapUp: (d) {
                                    if (_onHandle(d.localPosition, Size(w, h))) return; // a tap on the turn handle isn't a placement
                                    final at = Offset(d.localPosition.dx / w, d.localPosition.dy / h);
                                    // a tap on a signature (a turned one reaches past its upright box) selects it
                                    final hit = marks.lastIndexWhere((m) {
                                      if (m.page != page) return false;
                                      final e = signatureExtent(m.width, m.angle, sigAspect, aspect);
                                      return Rect.fromCenter(center: m.center, width: e.width, height: e.height).contains(at);
                                    });
                                    if (hit >= 0) {
                                      setState(() => selected = hit);
                                      return;
                                    }
                                    var i = selected;
                                    if (i == null || marks[i].page != page) {
                                      final here = marks.indexWhere((m) => m.page == page);
                                      if (here < 0) {
                                        _add(aspect);
                                        i = marks.length - 1;
                                      } else {
                                        i = here;
                                      }
                                    }
                                    setState(() => selected = i);
                                    _move(i, at, aspect);
                                  },
                                  child: Stack(
                                    children: [
                                      Positioned.fill(
                                        child: PdfPageView(
                                          document: doc,
                                          pageNumber: page + 1,
                                          decoration: BoxDecoration(
                                            color: Colors.white,
                                            boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .15), blurRadius: 8)],
                                          ),
                                        ),
                                      ),
                                      for (final (i, m) in marks.indexed)
                                        if (m.page == page)
                                          Positioned(
                                            left: m.center.dx * w - m.width * w / 2,
                                            top: m.center.dy * h - m.width * w / sigAspect / 2,
                                            width: m.width * w,
                                            height: m.width * w / sigAspect,
                                            child: Semantics(
                                              button: true,
                                              selected: i == selected,
                                              label: 'Signature, page ${m.page + 1}',
                                              child: Transform.rotate(
                                              angle: m.angle,
                                              child: GestureDetector(
                                              onTap: () => setState(() => selected = i),
                                              child: Container(
                                                decoration: BoxDecoration(
                                                  border: Border.all(
                                                    color: i == selected ? Brand.accent : Brand.accent.withValues(alpha: .35),
                                                    width: i == selected ? 2 : 1,
                                                  ),
                                                  borderRadius: BorderRadius.circular(4),
                                                ),
                                                child: Image.file(File(signature!), key: ValueKey('$signature#$sigVersion'), fit: BoxFit.fill, gaplessPlayback: true),
                                              ),
                                            ),
                                            ),
                                            ),
                                          ),
                                      // The round turn handle above the selected signature: drag it around to turn.
                                      if (_handleFor(Size(w, h)) case final hd?)
                                        Positioned(
                                          left: hd.handle.dx - 18,
                                          top: hd.handle.dy - 18,
                                          width: 36,
                                          height: 36,
                                          child: IgnorePointer( // the page's gesture handles it, with a 52pt reach
                                            child: Semantics(
                                              label: 'Turn signature',
                                              hint: 'Drag around, or use the Turn button',
                                              child: DecoratedBox(
                                                decoration: BoxDecoration(
                                                  color: Brand.accent,
                                                  shape: BoxShape.circle,
                                                  border: Border.all(color: Colors.white, width: 2.5),
                                                  boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .3), blurRadius: 6)],
                                                ),
                                                child: const Icon(LucideIcons500.rotateCw, color: Colors.white, size: 18),
                                              ),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                                );
                              },
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 4,
                        children: [
                          TextButton.icon(
                            onPressed: () => _add(pg.width / pg.height),
                            icon: const Icon(LucideIcons500.plus, size: 18),
                            label: const Text('Add here'),
                          ),
                          TextButton.icon(
                              onPressed: !onPage ? null : () => setState(() {
                                marks.removeAt(selected!);
                                // keep the selection on this page, so Turn and Size never act on one you can't see
                                final here = marks.lastIndexWhere((m) => m.page == page);
                                selected = here < 0 ? null : here;
                              }),
                              icon: const Icon(LucideIcons500.trash2, size: 18),
                              label: const Text('Remove'),
                            ),
                          TextButton.icon(
                            onPressed: onPage ? () => _turn(pg.width / pg.height) : null,
                            icon: const Icon(LucideIcons500.rotateCw, size: 18),
                            label: const Text('Turn'),
                          ),
                        ],
                      ),
                      Row(
                        children: [
                          const SizedBox(width: 12),
                          Text('Size', style: t.bodySmall),
                          Expanded(
                            child: Semantics(
                              label: 'Signature size',
                              child: Slider(
                              value: onPage ? marks[selected!].width.clamp(.08, .7).toDouble() : .32,
                              min: .08,
                              max: .7,
                              onChanged: onPage ? (v) => _resize(v, pg.width / pg.height) : null,
                            ),
                            ),
                          ),
                        ],
                      ),
                      SwitchListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        value: _copies > 0,
                        onChanged: pageCount > 1 && marks.isNotEmpty ? _toggleEveryPage : null,
                        title: const Text('Sign every page'),
                        subtitle: bigText ? null : Text(
                          _copies > 0
                              ? 'Placed on all $pageCount pages. Go to any page to move, turn or resize just that one.'
                              : 'Puts this signature on every page, in the same place.',
                        ),
                      ),
                      // After adjusting one page, copy that spot to the rest in one go.
                      if (_copies > 0 && onPage)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton.icon(
                            onPressed: _applyToAll,
                            icon: const Icon(LucideIcons500.copy, size: 18),
                            label: const Text('Use this spot on all pages'),
                          ),
                        ),
                    ],
                  ),
                );
              },
            );
  }

  Widget? _bottom(BuildContext context) {
    return signature == null
          ? null
          : SafeArea(
              minimum: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: FilledButton(
                onPressed: busy ? null : _save,
                child: busy
                    ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white))
                    : const Text('Sign PDF'),
              ),
            );
  }
}

class SignaturePadPage extends StatefulWidget {
  const SignaturePadPage({super.key});
  @override
  State<SignaturePadPage> createState() => _SignaturePadPageState();
}

class _SignaturePadPageState extends State<SignaturePadPage> {
  final strokes = <List<Offset>>[];
  Color ink = const Color(0xFF1B2A6B);

  Future<void> _done() async {
    if (strokes.isEmpty) return Navigator.pop(context);
    final all = strokes.expand((s) => s);
    var minX = all.first.dx, minY = all.first.dy, maxX = minX, maxY = minY;
    for (final o in all) {
      if (o.dx < minX) minX = o.dx;
      if (o.dy < minY) minY = o.dy;
      if (o.dx > maxX) maxX = o.dx;
      if (o.dy > maxY) maxY = o.dy;
    }
    const pad = 12.0, scale = 4.0;
    final rect = Rect.fromLTRB(minX - pad, minY - pad, maxX + pad, maxY + pad);
    final rec = ui.PictureRecorder();
    final canvas = Canvas(rec)
      ..scale(scale)
      ..translate(-rect.left, -rect.top);
    _SigPainter(strokes, ink).paint(canvas, rect.size);
    final img = await rec.endRecording().toImage((rect.width * scale).round(), (rect.height * scale).round());
    final data = await img.toByteData(format: ui.ImageByteFormat.png);
    if (mounted) Navigator.pop(context, data!.buffer.asUint8List());
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Your signature'),
      actions: [
        TextButton(onPressed: () => setState(strokes.clear), child: const Text('Clear')),
        TextButton(
          onPressed: _done,
          child: const Text('Done', style: TextStyle(fontWeight: FontWeight.w800)),
        ),
      ],
    ),
    body: Column(
      children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Container(
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: Brand.line),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(20),
                child: Stack(
                  children: [
                    const Positioned(left: 24, right: 24, bottom: 90, child: Divider(color: Brand.line, thickness: 1.5)),
                    const Positioned(
                      left: 24,
                      bottom: 96,
                      child: Text('✕', style: TextStyle(color: Brand.ink3, fontSize: 18)),
                    ),
                    GestureDetector(
                      onPanStart: (d) => setState(() => strokes.add([d.localPosition])),
                      onPanUpdate: (d) => setState(() => strokes.last.add(d.localPosition)),
                      child: CustomPaint(painter: _SigPainter(strokes, ink), size: Size.infinite),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        SafeArea(
          minimum: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (final c in const [Color(0xFF1B2A6B), Color(0xFF111111), Color(0xFF0B6E4F)])
                GestureDetector(
                  onTap: () => setState(() => ink = c),
                  child: Container(
                    margin: const EdgeInsets.symmetric(horizontal: 10),
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: c,
                      shape: BoxShape.circle,
                      border: Border.all(color: ink == c ? Brand.accent : Colors.transparent, width: 3),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    ),
  );
}

class _SigPainter extends CustomPainter {
  _SigPainter(this.strokes, this.ink);
  final List<List<Offset>> strokes;
  final Color ink;
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = ink
      ..strokeWidth = 3.2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke
      ..isAntiAlias = true;
    for (final s in strokes) {
      if (s.length == 1) {
        canvas.drawCircle(s.first, 1.6, paint..style = PaintingStyle.fill);
        paint.style = PaintingStyle.stroke;
        continue;
      }
      final path = Path()..moveTo(s.first.dx, s.first.dy);
      for (var i = 1; i < s.length - 1; i++) {
        final mid = Offset((s[i].dx + s[i + 1].dx) / 2, (s[i].dy + s[i + 1].dy) / 2);
        path.quadraticBezierTo(s[i].dx, s[i].dy, mid.dx, mid.dy);
      }
      path.lineTo(s.last.dx, s.last.dy);
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(_SigPainter old) => true;
}

// ---------- Scan ----------

class ScanPage extends StatefulWidget {
  const ScanPage({super.key, required this.tool});
  final ToolDef tool;
  @override
  State<ScanPage> createState() => _ScanPageState();
}

class _ScanPageState extends State<ScanPage> {
  final pages = <String>[];
  bool busy = false;
  String quality = 'good';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _scan());
  }

  /// iPhone camera: Apple's document camera finds and straightens pages as you go.
  /// Android camera: the phone's own camera app takes the photo (OffDoc needs no camera
  /// permission), then OffDoc finds the edges and straightens it. Photos: OffDoc's editor on both.
  /// All of it runs on the phone.
  Future<void> _scan({bool gallery = false}) async {
    try {
      if (!gallery && Platform.isIOS) {
        final dir = await Store.scratch();
        final got = await _n.scanDocument(dir.path);
        if (got.isNotEmpty && mounted) setState(() => pages.addAll(got));
        return;
      }
      final picker = ImagePicker();
      final photos = gallery
          ? await picker.pickMultiImage(requestFullMetadata: false)
          : [?await picker.pickImage(source: ImageSource.camera, requestFullMetadata: false)];
      for (final x in photos) {
        if (!mounted) return;
        final page = await adjustPage(context, x.path);
        if (page != null && mounted) setState(() => pages.add(page));
      }
    } catch (e) {
      if (mounted) toast(context, 'The scanner couldn\'t start: $e', error: true);
    }
  }

  Future<void> _pdf() async {
    setState(() => busy = true);
    final sw = Stopwatch()..start();
    try {
      final dir = await Store.scratch();
      final (q, side) = switch (quality) {
        'small' => (.55, 1600),
        'best' => (.9, 3500),
        _ => (.75, 2400),
      };
      final jpegs = <String>[];
      for (final (i, f) in pages.indexed) {
        jpegs.add((await _n.image(f, p.join(dir.path, 'p$i.jpg'), format: 'jpg', quality: q, maxSide: side)).out);
      }
      final now = DateTime.now();
      final name =
          'Scan ${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')} ${now.hour.toString().padLeft(2, '0')}.${now.minute.toString().padLeft(2, '0')}.pdf';
      final out = p.join(dir.path, name);
      await jpegsToPdf(jpegs, out, page: 'a4');
      final kept = await Store.keep(out);
      if (mounted) await _showResult(context, widget.tool, [kept], sw);
    } catch (e) {
      if (mounted) toast(context, 'Couldn\'t make the PDF: $e', error: true);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _text(String script) async {
    setState(() => busy = true);
    try {
      final text = await recognise(pages, script);
      if (mounted) {
        await Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => TextResultPage(title: 'Text from scan', text: text, sourceName: 'Scan'),
          ),
        );
      }
    } catch (e) {
      if (mounted) toast(context, 'Couldn\'t read the text: $e', error: true);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: Text(widget.tool.title)),
      body: pages.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconBadge(widget.tool.icon, widget.tool.color, size: 88),
                    const SizedBox(height: 20),
                    Text('Scan paper into a PDF', style: t.titleLarge),
                    const SizedBox(height: 8),
                    const Text('Edges are found and straightened for you. Everything stays on this phone.', textAlign: TextAlign.center),
                    const SizedBox(height: 28),
                    FilledButton.icon(onPressed: _scan, icon: const Icon(LucideIcons500.scanLine), label: const Text('Start scanning')),
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(50)),
                      onPressed: () => _scan(gallery: true),
                      icon: const Icon(LucideIcons500.images),
                      label: const Text('Use photos instead'),
                    ),
                  ],
                ),
              ),
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
              children: [
                SectionLabel('${pages.length} page${pages.length == 1 ? '' : 's'}', padding: const EdgeInsets.fromLTRB(4, 4, 4, 10)),
                GridView.count(
                  crossAxisCount: 3,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  mainAxisSpacing: 10,
                  crossAxisSpacing: 10,
                  childAspectRatio: .72,
                  children: [
                    for (final (i, f) in pages.indexed)
                      Stack(
                        children: [
                          Positioned.fill(
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(12),
                              child: Image.file(File(f), fit: BoxFit.cover, cacheWidth: 300),
                            ),
                          ),
                          Positioned(
                            left: 6,
                            bottom: 6,
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                              decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(8)),
                              child: Text(
                                '${i + 1}',
                                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
                              ),
                            ),
                          ),
                          Positioned(
                            right: 2,
                            top: 2,
                            child: IconButton.filledTonal(
                              visualDensity: VisualDensity.compact,
                              icon: const Icon(LucideIcons500.x, size: 18),
                              onPressed: () => setState(() => pages.removeAt(i)),
                            ),
                          ),
                        ],
                      ),
                    InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: _scan,
                      child: Container(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: Theme.of(context).colorScheme.outlineVariant, width: 1.5),
                        ),
                        child: const Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [Icon(LucideIcons500.camera), SizedBox(height: 6), Text('Add pages')],
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                OptionCard(
                  title: 'PDF quality',
                  child: Choice<String>(
                    value: quality,
                    options: const {'small': 'Smaller file', 'good': 'Good', 'best': 'Best'},
                    onChanged: (v) => setState(() => quality = v),
                  ),
                ),
                const SizedBox(height: 12),
                Card(
                  child: Column(
                    children: [
                      ListTile(
                        leading: const Icon(LucideIcons500.textSelect),
                        title: const Text('Get the text (English)'),
                        onTap: busy ? null : () => _text('latin'),
                      ),
                      const Divider(),
                      ListTile(
                        leading: const Icon(LucideIcons500.languages),
                        title: const Text('Get the text (Hindi / Devanagari)'),
                        onTap: busy ? null : () => _text('devanagari'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
      bottomNavigationBar: pages.isEmpty
          ? null
          : SafeArea(
              minimum: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: FilledButton(
                onPressed: busy
                    ? null
                    : () {
                        HapticFeedback.lightImpact();
                        _pdf();
                      },
                child: busy
                    ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white))
                    : const Text('Save as PDF'),
              ),
            ),
    );
  }
}
