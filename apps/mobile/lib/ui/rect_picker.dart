import 'dart:math' as math;
import 'package:flutter/gestures.dart';
import 'package:lucide_icons_flutter/lucide_icons_500.dart';
import 'package:material_ui/material_ui.dart';

import '../core/settings.dart';
import 'gesture_coach.dart';
import 'theme.dart';

/// Draw boxes over a page or picture with a finger. Boxes are fractions (left, top, width, height).
/// A one-finger drag: it steps aside when a second finger touches, so two fingers always zoom.
class _OneFingerPan extends PanGestureRecognizer {
  _OneFingerPan({super.debugOwner});
  int _down = 0;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    _down++;
    if (_down > 1) {
      resolve(GestureDisposition.rejected);
      return;
    }
    super.addAllowedPointer(event);
  }

  @override
  void didStopTrackingLastPointer(int pointer) {
    _down = 0;
    super.didStopTrackingLastPointer(pointer);
  }

  @override
  void rejectGesture(int pointer) {
    _down = 0;
    super.rejectGesture(pointer);
  }

  // Claim a one-finger drag at the touch slop rather than the (doubled) pan slop, so it always wins
  // over InteractiveViewer's zoom/pan, which accepts at the pan slop. Two fingers still go to the zoom.
  @override
  bool hasSufficientGlobalDistanceToAccept(PointerDeviceKind pointerDeviceKind, double? deviceTouchSlop) =>
      globalDistanceMoved.abs() > computeHitSlop(pointerDeviceKind, gestureSettings);
}

/// GestureDetector-like wrapper whose pan is one finger only: a second finger hands the gesture to a zoom around it.
Widget oneFingerGestures(
  BuildContext context, {
  required Widget child,
  HitTestBehavior? behavior,
  DragStartBehavior start = DragStartBehavior.down,
  GestureTapCallback? onTap,
  GestureTapUpCallback? onTapUp,
  GestureDragStartCallback? onPanStart,
  GestureDragUpdateCallback? onPanUpdate,
  GestureDragEndCallback? onPanEnd,
  GestureDragCancelCallback? onPanCancel,
  GestureLongPressStartCallback? onLongPressStart,
  GestureLongPressMoveUpdateCallback? onLongPressMoveUpdate,
  GestureLongPressEndCallback? onLongPressEnd,
}) => RawGestureDetector(
  behavior: behavior,
  gestures: {
    if (onTap != null || onTapUp != null)
      TapGestureRecognizer: GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(TapGestureRecognizer.new, (r) {
        r
          ..gestureSettings = MediaQuery.maybeGestureSettingsOf(context)
          ..onTap = onTap
          ..onTapUp = onTapUp;
      }),
    if (onPanStart != null || onPanUpdate != null || onPanEnd != null)
      _OneFingerPan: GestureRecognizerFactoryWithHandlers<_OneFingerPan>(_OneFingerPan.new, (r) {
        r
          // The phone's own touch slop, as InteractiveViewer uses (Android reports one; iOS doesn't).
          ..gestureSettings = MediaQuery.maybeGestureSettingsOf(context)
          ..dragStartBehavior = start
          ..onStart = onPanStart
          ..onUpdate = onPanUpdate
          ..onEnd = onPanEnd
          ..onCancel = onPanCancel;
      }),
    if (onLongPressStart != null)
      LongPressGestureRecognizer: GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(LongPressGestureRecognizer.new, (r) {
        r
          ..gestureSettings = MediaQuery.maybeGestureSettingsOf(context)
          ..onLongPressStart = onLongPressStart
          ..onLongPressMoveUpdate = onLongPressMoveUpdate
          ..onLongPressEnd = onLongPressEnd;
      }),
  },
  child: child,
);

class RectPicker extends StatefulWidget {
  const RectPicker({
    super.key,
    required this.aspect,
    required this.child,
    required this.rects,
    required this.onChanged,
    this.color = const Color(0xFF000000),
    this.fillOpacity = .55,
    this.drawEnabled = true,
    this.tapToAdd = false,
    this.strokeScale = 1,
  });
  final double aspect;
  final Widget child;
  final List<Rect> rects;
  final ValueChanged<List<Rect>> onChanged;
  final Color color;
  final double fillOpacity;

  /// Off while the user pans and zooms around the page instead of drawing.
  final bool drawEnabled;

  /// A tap on an empty spot adds a box there (when no box is selected), for people who tap rather than drag.
  final bool tapToAdd;

  /// Thicker outlines when the page is laid out large and shown zoomed out.
  final double strokeScale;
  @override
  State<RectPicker> createState() => _RectPickerState();
}

class _RectPickerState extends State<RectPicker> {
  Offset? start, end;
  int? selected; // the box being adjusted: drag to move, corner handles to resize, x to delete
  // Working copy: drag events arrive faster than the parent rebuilds, so each one must build on the last.
  late List<Rect> rects = [...widget.rects];

  @override
  void didUpdateWidget(RectPicker old) {
    super.didUpdateWidget(old);
    if (!identical(old.rects, widget.rects)) rects = [...widget.rects];
  }

  void _set(List<Rect> list) {
    setState(() => rects = list);
    widget.onChanged(list);
  }

  void _update(int i, Rect r) => _set([...rects]..[i] = r);

  /// Moves box i by a delta in page fractions, keeping it on the page.
  void _move(int i, Offset d) {
    final r = rects[i];
    final dx = d.dx.clamp(-r.left, 1 - r.right), dy = d.dy.clamp(-r.top, 1 - r.bottom);
    _update(i, r.shift(Offset(dx, dy)));
  }

  /// Drags one corner (0 top-left, 1 top-right, 2 bottom-right, 3 bottom-left) of box i.
  void _corner(int i, int corner, Offset d) {
    var r = rects[i];
    double l = r.left, t = r.top, rt = r.right, b = r.bottom;
    if (corner == 0 || corner == 3) l = (l + d.dx).clamp(0, rt - .01);
    if (corner == 1 || corner == 2) rt = (rt + d.dx).clamp(l + .01, 1);
    if (corner == 0 || corner == 1) t = (t + d.dy).clamp(0, b - .005);
    if (corner == 2 || corner == 3) b = (b + d.dy).clamp(t + .005, 1);
    r = Rect.fromLTRB(l, t, rt, b);
    _update(i, r);
  }

  @override
  Widget build(BuildContext context) => AspectRatio(
    aspectRatio: widget.aspect,
    child: LayoutBuilder(
      builder: (c, box) {
        final w = box.maxWidth, h = box.maxHeight, s = widget.strokeScale;
        Offset frac(Offset o) => Offset((o.dx / w).clamp(0, 1), (o.dy / h).clamp(0, 1));
        Offset delta(Offset px) => Offset(px.dx / w, px.dy / h);
        final edit = widget.drawEnabled;
        final sel = selected != null && selected! < rects.length ? selected : null;
        // Finger-sized on screen at any zoom (44 pt touch area, the platforms' minimum).
        final handle = 44.0 * s, dot = 20.0 * s, del = 44.0 * s;
        return oneFingerGestures(
          context,
          start: DragStartBehavior.start,
          onTapUp: !edit
              ? null
              : (d) {
                  if (selected != null || !widget.tapToAdd) return setState(() => selected = null);
                  // A box about one line of text tall, centred on the tap, kept on the page.
                  const bw = .34, bh = .04;
                  final c = frac(d.localPosition);
                  final l = (c.dx - bw / 2).clamp(0.0, 1 - bw), t = (c.dy - bh / 2).clamp(0.0, 1 - bh);
                  _set([...rects, Rect.fromLTWH(l, t, bw, bh)]);
                  setState(() => selected = rects.length - 1);
                },
          onPanCancel: () => setState(() => start = end = null),
          onPanStart: !edit ? null : (d) => setState(() => start = end = frac(d.localPosition)),
          onPanUpdate: !edit ? null : (d) => setState(() => end = frac(d.localPosition)),
          onPanEnd: !edit
              ? null
              : (_) {
                  final r = start != null && end != null ? Rect.fromPoints(start!, end!) : null;
                  setState(() => start = end = null);
                  if (r != null && r.width > .01 && r.height > .005) {
                    _set([...rects, r]);
                    setState(() => selected = rects.length - 1);
                  }
                },
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(child: widget.child),
              for (final (i, r) in rects.indexed)
                Positioned(
                  left: r.left * w,
                  top: r.top * h,
                  width: r.width * w,
                  height: r.height * h,
                  child: oneFingerGestures(
                    context,
                    behavior: HitTestBehavior.opaque,
                    onTap: edit ? () => setState(() => selected = i) : null,
                    // Drag (or long-press and drag) a box to move it.
                    onPanStart: edit ? (_) => setState(() => selected = i) : null,
                    onPanUpdate: edit ? (d) => _move(i, delta(d.delta)) : null,
                    onLongPressStart: edit ? (_) => setState(() => selected = i) : null,
                    onLongPressMoveUpdate: edit
                        ? (d) {
                            // offsetFromOrigin is cumulative; move by the change since the last update.
                            _move(i, delta(d.localOffsetFromOrigin - (_lastLong ?? Offset.zero)));
                            _lastLong = d.localOffsetFromOrigin;
                          }
                        : null,
                    onLongPressEnd: edit ? (_) => _lastLong = null : null,
                    child: Container(
                      decoration: BoxDecoration(
                        color: widget.color.withValues(alpha: widget.fillOpacity),
                        border: Border.all(color: Brand.accent, width: (i == sel ? 2.5 : 1.5) * s),
                      ),
                    ),
                  ),
                ),
              if (sel != null && edit) ...[
                for (final (k, corner) in [rects[sel].topLeft, rects[sel].topRight, rects[sel].bottomRight, rects[sel].bottomLeft].indexed)
                  // The touch area stays inside the page (touches outside it never arrive), so a box
                  // against the page's edge keeps its full 44pt handles; the dot still sits on the corner.
                  for (final at in [Offset((corner.dx * w - handle / 2).clamp(0, math.max(0, w - handle)).toDouble(), (corner.dy * h - handle / 2).clamp(0, math.max(0, h - handle)).toDouble())])
                  Positioned(
                    left: at.dx,
                    top: at.dy,
                    width: handle,
                    height: handle,
                    child: oneFingerGestures(
                      context,
                      behavior: HitTestBehavior.opaque,
                      onPanUpdate: (d) => _corner(sel, k, delta(d.delta)),
                      child: Transform.translate(
                        offset: Offset(corner.dx * w - handle / 2 - at.dx, corner.dy * h - handle / 2 - at.dy),
                        child: Center(
                        child: Container(
                          width: dot,
                          height: dot,
                          decoration: BoxDecoration(
                            color: Colors.white,
                            shape: BoxShape.circle,
                            border: Border.all(color: Brand.accent, width: 2 * s),
                          ),
                        ),
                        ),
                      ),
                    ),
                  ),
                Positioned(
                  // Above the box (below when there's no room), clear of the corner handles.
                  left: (rects[sel].center.dx * w - del / 2).clamp(0, w - del),
                  // clear of the corner handles, even on narrow boxes
                  top: rects[sel].top * h - del - (handle / 2 + 4 * s) >= 0
                      ? rects[sel].top * h - del - (handle / 2 + 4 * s)
                      : (rects[sel].bottom * h + handle / 2 + 4 * s).clamp(0, h - del),
                  width: del,
                  height: del,
                  child: Semantics(
                    button: true,
                    label: 'Remove box',
                    child: GestureDetector(
                    onTap: () {
                      _set([...rects]..removeAt(sel));
                      setState(() => selected = null);
                    },
                    child: Container(
                      // A white ring keeps it visible on black boxes and dark pages.
                      decoration: BoxDecoration(
                        color: Brand.danger,
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 2.5 * s),
                        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .3), blurRadius: 6 * s)],
                      ),
                      child: Icon(LucideIcons500.x, color: Colors.white, size: del * .55),
                    ),
                  ),
                  ),
                ),
              ],
              if (start != null && end != null)
                Positioned.fromRect(
                  rect: Rect.fromPoints(Offset(start!.dx * w, start!.dy * h), Offset(end!.dx * w, end!.dy * h)),
                  child: Container(
                    decoration: BoxDecoration(
                      color: widget.color.withValues(alpha: .3),
                      border: Border.all(color: Brand.accent, width: 2 * s),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    ),
  );

  Offset? _lastLong;
}

/// Marks boxes on the pages of a document, full screen, one page at a time.
///
/// Nothing on this screen scrolls, so one finger always means drawing: it draws a box, or moves and
/// resizes the box it lands on. Two fingers zoom and pan. Previous / next change the page without
/// leaving. Each page is laid out [_k] times larger than the screen so it stays sharp when zoomed in.
class PageMarkEditor extends StatefulWidget {
  const PageMarkEditor({
    super.key,
    required this.pageCount,
    required this.initialPage,
    required this.aspectOf,
    required this.pageBuilder,
    required this.boxes,
    required this.onChanged,
  });
  final int pageCount, initialPage;
  final double Function(int page) aspectOf;
  final Widget Function(int page) pageBuilder;
  final Map<int, List<Rect>> boxes;
  final ValueChanged<Map<int, List<Rect>>> onChanged;
  @override
  State<PageMarkEditor> createState() => _PageMarkEditorState();
}

class _PageMarkEditorState extends State<PageMarkEditor> with SingleTickerProviderStateMixin {
  static const _k = 3.0;
  late int page = widget.initialPage;
  late final Map<int, List<Rect>> boxes = {
    for (final e in widget.boxes.entries) e.key: [...e.value],
  };
  final zoom = TransformationController();
  double scale = 1 / _k; // current zoom, so outlines and handles keep the same size on screen
  Size? fittedFor; // the area the current page was fitted to; null means fit again
  bool fitting = false;
  Matrix4? fitted; // the whole page on screen, for double-tap back out
  Offset? doubleTapAt;
  late final zoomAnim = AnimationController(vsync: this, duration: const Duration(milliseconds: 220));
  Animation<Matrix4>? zoomTween;
  // The gesture guide: shown the first time, and again from the ? button.
  bool coach = !AppSettings.instance.tipsSeen.contains(_coachId);
  static const _coachId = 'page-mark-editor';

  @override
  void initState() {
    super.initState();
    zoomAnim.addListener(() {
      final v = zoomTween?.value;
      if (v != null) zoom.value = v;
    });
    zoom.addListener(() {
      if (fitting) return; // the fit happens during build, where scale is set directly
      final v = zoom.value.getMaxScaleOnAxis();
      if ((v - scale).abs() > .01) setState(() => scale = v);
    });
  }

  @override
  void dispose() {
    zoomAnim.dispose();
    zoom.dispose();
    super.dispose();
  }

  /// Double-tap: zoom to 2.5x around the finger, or back to the whole page if already zoomed in.
  void _doubleTap() {
    final at = doubleTapAt, base = fitted;
    if (at == null || base == null) return;
    final now = zoom.value.getMaxScaleOnAxis(), fit = base.getMaxScaleOnAxis();
    final Matrix4 target;
    if (now > fit * 1.3) {
      target = base.clone();
    } else {
      final scene = zoom.toScene(at);
      final k = fit * 2.5;
      target = Matrix4.identity()
        ..translateByDouble(at.dx - scene.dx * k, at.dy - scene.dy * k, 0, 1)
        ..scaleByDouble(k, k, k, 1); // z too, as InteractiveViewer does, so getMaxScaleOnAxis reads k
    }
    zoomTween = Matrix4Tween(begin: zoom.value.clone(), end: target).animate(CurvedAnimation(parent: zoomAnim, curve: Curves.easeOutCubic));
    zoomAnim.forward(from: 0);
  }

  void _closeCoach() {
    setState(() => coach = false);
    AppSettings.instance.markTipSeen(_coachId);
  }

  List<Rect> get rects => boxes[page] ?? const [];

  void _set(List<Rect> r) {
    setState(() => r.isEmpty ? boxes.remove(page) : boxes[page] = r);
    widget.onChanged({
      for (final e in boxes.entries) e.key: [...e.value],
    });
  }

  void _go(int p) => setState(() {
    page = p;
    fittedFor = null; // each page starts fitted to the screen
  });

  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context);
    final aspect = widget.aspectOf(page);
    final total = boxes.values.fold<int>(0, (n, l) => n + l.length);
    final editor = Scaffold(
      appBar: AppBar(
        title: Text(widget.pageCount > 1 ? 'Page ${page + 1} of ${widget.pageCount}' : 'Mark areas'),
        actions: [
          IconButton(tooltip: 'How to hide things', icon: const Icon(LucideIcons500.circleHelp), onPressed: () => setState(() => coach = true)),
          IconButton(
            tooltip: 'Undo last box on this page',
            icon: const Icon(LucideIcons500.undo2),
            onPressed: rects.isEmpty ? null : () => _set([...rects]..removeLast()),
          ),
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Done')),
          const SizedBox(width: 4),
        ],
      ),
      body: LayoutBuilder(
        builder: (c, box) {
          var fw = box.maxWidth - 16, fh = fw / aspect;
          if (fh > box.maxHeight - 16) {
            fh = box.maxHeight - 16;
            fw = fh * aspect;
          }
          // fit again when the space changes (rotation, split view, window resize)
          if (fittedFor != null && fittedFor != Size(box.maxWidth, box.maxHeight)) fittedFor = null;
          if (fittedFor == null) {
            fittedFor = Size(box.maxWidth, box.maxHeight);
            fitting = true;
            zoom.value = Matrix4.identity()
              ..translateByDouble((box.maxWidth - fw) / 2, (box.maxHeight - fh) / 2, 0, 1)
              ..scaleByDouble(1 / _k, 1 / _k, 1 / _k, 1); // z too, so getMaxScaleOnAxis reads the real scale
            fitted = zoom.value.clone();
            scale = 1 / _k;
            fitting = false;
          }
          return Stack(
            children: [
              Positioned.fill(
                child: ColoredBox(
                  color: Theme.of(context).brightness == Brightness.dark ? const Color(0xFF0B0B0E) : const Color(0xFFE9E7E1),
                  child: GestureDetector(
                    // Double-tap zooms in where you tap, or back out to the whole page.
                    onDoubleTapDown: (d) => doubleTapAt = d.localPosition,
                    onDoubleTap: _doubleTap,
                    child: InteractiveViewer(
                      key: ValueKey(page),
                      transformationController: zoom,
                      constrained: false,
                      minScale: 1 / _k,
                      maxScale: 5, // about 15x the fitted page
                      boundaryMargin: EdgeInsets.all(box.maxWidth),
                      // One finger: RectPicker's recognizers are deeper and claim the drag first (drawing, moving).
                      // Two fingers: RectPicker steps aside, so the pinch and pan reach InteractiveViewer.
                      child: SizedBox(
                        width: fw * _k,
                        height: fh * _k,
                        child: RectPicker(
                          key: ValueKey('rects-$page'),
                          aspect: aspect,
                          rects: rects,
                          onChanged: _set,
                          strokeScale: 1 / scale,
                          fillOpacity: .92, // looks like the final black-out
                          tapToAdd: true,
                          child: widget.pageBuilder(page),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              // Until the first box, say plainly how to mark something.
              if (total == 0)
                Positioned(
                  top: 12,
                  left: 16,
                  right: 16,
                  child: IgnorePointer(
                    child: Center(
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                        decoration: BoxDecoration(color: Colors.black.withValues(alpha: .8), borderRadius: BorderRadius.circular(24)),
                        child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(LucideIcons500.pointer, size: 18, color: Colors.white),
                            SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                'Drag over what to hide, or tap to add a box',
                                style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 15),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
      bottomNavigationBar: SafeArea(
        minimum: const EdgeInsets.fromLTRB(8, 6, 8, 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'One finger draws · two fingers or a double-tap zoom · tap a box to change it',
              style: Txt.small(context),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                IconButton.filledTonal(
                  tooltip: 'Previous page',
                  onPressed: page > 0 ? () => _go(page - 1) : null,
                  icon: const Icon(LucideIcons500.chevronLeft),
                ),
                Expanded(
                  child: Text(
                    [
                      rects.isEmpty ? 'No boxes on this page' : '${rects.length} box${rects.length == 1 ? '' : 'es'} on this page',
                      if (widget.pageCount > 1 && total != rects.length) '$total in all',
                    ].join(' · '),
                    textAlign: TextAlign.center,
                    style: Txt.smallStrong(context).copyWith(color: t.ink),
                  ),
                ),
                IconButton.filledTonal(
                  tooltip: 'Next page',
                  onPressed: page < widget.pageCount - 1 ? () => _go(page + 1) : null,
                  icon: const Icon(LucideIcons500.chevronRight),
                ),
              ],
            ),
          ],
        ),
      ),
    );
    // The guide over the whole screen (app bar and buttons too): modal, and Back closes the guide,
    // not the editor.
    if (!coach) return editor;
    return Stack(
      children: [
        editor,
        Positioned.fill(
          child: PopScope(
            canPop: false,
            onPopInvokedWithResult: (_, _) => _closeCoach(),
            child: BlockSemantics(child: GestureCoach(steps: markingSteps, onDone: _closeCoach)),
          ),
        ),
      ],
    );
  }
}
