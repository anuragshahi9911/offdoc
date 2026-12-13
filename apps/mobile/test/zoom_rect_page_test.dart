import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:offdoc/core/settings.dart';
import 'package:offdoc/ui/rect_picker.dart';
import 'package:offdoc/ui/theme.dart';

double _scale(WidgetTester t) =>
    t.widget<InteractiveViewer>(find.byType(InteractiveViewer)).transformationController!.value.getMaxScaleOnAxis();
Matrix4 _matrix(WidgetTester t) => t.widget<InteractiveViewer>(find.byType(InteractiveViewer)).transformationController!.value.clone();

Future<void> _pinch(WidgetTester t, Offset c, double from, double to) async {
  final a = await t.startGesture(c - Offset(from, 0), pointer: 1);
  final b = await t.startGesture(c + Offset(from, 0), pointer: 2);
  for (var i = 1; i <= 10; i++) {
    final d = from + (to - from) * i / 10;
    await a.moveTo(c - Offset(d, 0));
    await b.moveTo(c + Offset(d, 0));
    await t.pump();
  }
  await a.up();
  await b.up();
  await t.pumpAndSettle();
}

Future<void> _draw(WidgetTester t, Offset from) async {
  final g = await t.startGesture(from);
  for (var i = 0; i < 12; i++) {
    await g.moveBy(const Offset(10, 4));
    await t.pump();
  }
  await g.up();
  await t.pumpAndSettle();
}

/// The editor as the Redact screen opens it, on a phone, optionally with Android's own touch slop.
Future<Map<int, List<Rect>>> _open(
  WidgetTester t, {
  required bool android,
  int pages = 3,
  double textScale = 1,
  Size size = const Size(390, 844),
  bool skipGuide = true,
}) async {
  AppSettings.instance.tipsSeen.clear();
  t.view.physicalSize = size * 3;
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
  final out = <int, List<Rect>>{};
  await t.pumpWidget(
    MaterialApp(
      // the real theme: its full-width buttons once broke the guide on devices
      theme: buildTheme(Brightness.light),
      builder: (c, child) => MediaQuery(
        data: MediaQuery.of(c).copyWith(
          textScaler: TextScaler.linear(textScale),
          // Android reports its own touch slop (8 dp on many phones); iOS and tests use the default.
          gestureSettings: android ? const DeviceGestureSettings(touchSlop: 8) : null,
        ),
        child: child!,
      ),
      home: PageMarkEditor(
        pageCount: pages,
        initialPage: 0,
        aspectOf: (_) => 612 / 792,
        pageBuilder: (i) => ColoredBox(
          color: Colors.white,
          child: Center(child: Text('page ${i + 1}')),
        ),
        boxes: const {},
        onChanged: (b) => out
          ..clear()
          ..addAll(b),
      ),
    ),
  );
  await t.pump(const Duration(milliseconds: 300));
  // The first-time gesture guide covers the editor: dismiss it like a user would.
  if (skipGuide && find.text('Skip').evaluate().isNotEmpty) {
    await t.ensureVisible(find.text('Skip')); // with large text the guide scrolls
    await t.pump(const Duration(milliseconds: 100));
    await t.tap(find.text('Skip'));
  }
  await t.pump(const Duration(milliseconds: 300));
  return out;
}

void main() {
  for (final android in [false, true]) {
    final how = android ? ' (Android touch slop)' : '';

    testWidgets('one finger draws, two fingers zoom, nothing else moves$how', (t) async {
      final boxes = await _open(t, android: android);
      final centre = t.getCenter(find.byType(InteractiveViewer));
      final fitted = _scale(t), before = _matrix(t);

      await _draw(t, centre - const Offset(60, 20));
      expect(boxes[0]?.length, 1, reason: 'one finger draws a box');
      expect(_matrix(t), before, reason: 'drawing does not move the page');

      await _pinch(t, centre + const Offset(0, 120), 40, 120);
      expect(_scale(t), greaterThan(fitted * 1.5), reason: 'two fingers zoom');
      expect(boxes[0]?.length, 1, reason: 'pinching draws no box');

      // Drawing still works while zoomed in.
      await _draw(t, centre - const Offset(30, 60));
      expect(boxes[0]?.length, 2, reason: 'one finger draws when zoomed in');
    });

    testWidgets('pages keep their own boxes and each opens fitted$how', (t) async {
      final boxes = await _open(t, android: android);
      final centre = t.getCenter(find.byType(InteractiveViewer));
      final fitted = _matrix(t);
      expect(find.text('Page 1 of 3'), findsOneWidget);

      await _draw(t, centre - const Offset(60, 20));
      await _pinch(t, centre + const Offset(0, 120), 40, 120);
      await t.tap(find.byTooltip('Next page'));
      await t.pumpAndSettle();
      expect(find.text('Page 2 of 3'), findsOneWidget);
      expect(_matrix(t), fitted, reason: 'the next page opens fitted, not at the last zoom');
      expect(find.text('No boxes on this page · 1 in all'), findsOneWidget);

      await _draw(t, centre - const Offset(60, 20));
      await _draw(t, centre + const Offset(-60, 80));
      expect(boxes[1]?.length, 2);
      expect(boxes[0]?.length, 1, reason: 'page 1 keeps its box');

      await t.tap(find.byTooltip('Previous page'));
      await t.pumpAndSettle();
      expect(find.text('1 box on this page · 3 in all'), findsOneWidget);
      await t.tap(find.byTooltip('Undo last box on this page'));
      await t.pumpAndSettle();
      expect(boxes.containsKey(0), isFalse, reason: 'undo removes page 1 box only');
      expect(boxes[1]?.length, 2);
    });
  }

  for (final android in [false, true]) {
    testWidgets('a tap adds a box; the instruction shows until the first box${android ? ' (Android touch slop)' : ''}', (t) async {
      final boxes = await _open(t, android: android);
      final centre = t.getCenter(find.byType(InteractiveViewer));
      expect(find.text('Drag over what to hide, or tap to add a box'), findsOneWidget);

      await t.tapAt(centre);
      await t.pump(const Duration(milliseconds: 400)); // a single tap waits out the double-tap window
      await t.pumpAndSettle();
      expect(boxes[0]?.length, 1, reason: 'a tap adds a box');
      expect(find.text('Drag over what to hide, or tap to add a box'), findsNothing, reason: 'instruction goes once there is a box');

      await t.tapAt(centre + const Offset(0, 200));
      await t.pump(const Duration(milliseconds: 400));
      await t.pumpAndSettle();
      expect(boxes[0]?.length, 1, reason: 'with a box selected, a tap elsewhere just deselects');

      await t.tapAt(centre + const Offset(0, 200));
      await t.pump(const Duration(milliseconds: 400));
      await t.pumpAndSettle();
      expect(boxes[0]?.length, 2, reason: 'the next tap adds another box');
    });
  }

  testWidgets('large text on a narrow phone: nothing overflows', (t) async {
    await _open(t, android: true, textScale: 1.6, size: const Size(360, 740));
    expect(t.takeException(), isNull);
    await t.tap(find.byTooltip('Next page'));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  });

  testWidgets('the guide shows on first open, steps through, and comes back from ?', (t) async {
    await _open(t, android: true, skipGuide: false);
    expect(find.text('Draw a box'), findsOneWidget);
    for (final title in ['Zoom in', 'Quick zoom', 'Fix a box']) {
      await t.tap(find.text('Next'));
      await t.pump(const Duration(milliseconds: 100));
      expect(find.text(title), findsOneWidget);
    }
    await t.tap(find.text('Got it'));
    await t.pump(const Duration(milliseconds: 100));
    expect(find.text('Draw a box'), findsNothing);
    expect(AppSettings.instance.tipsSeen, contains('page-mark-editor'));
    await t.tap(find.byTooltip('How to hide things'));
    await t.pump(const Duration(milliseconds: 100));
    expect(find.text('Draw a box'), findsOneWidget, reason: '? shows the guide again');
  });

  testWidgets('double-tap zooms in, double-tap again fits the page; no box is added', (t) async {
    final boxes = await _open(t, android: true);
    final centre = t.getCenter(find.byType(InteractiveViewer));
    final fitted = _scale(t);
    // the page is laid out at 3x and fitted by scaling down, so a fitted page reads well under 1
    expect(fitted, lessThan(.5), reason: 'the fitted scale is the real one, not 1 from an unscaled z axis');
    Future<void> doubleTap() async {
      await t.tapAt(centre);
      await t.pump(const Duration(milliseconds: 60));
      await t.tapAt(centre);
      await t.pumpAndSettle();
    }

    await doubleTap();
    expect(_scale(t), closeTo(fitted * 2.5, .01), reason: 'double-tap zooms in');
    await doubleTap();
    expect(_scale(t), closeTo(fitted, .01), reason: 'double-tap again fits the page');
    expect(boxes.values.expand((l) => l), isEmpty, reason: 'double-taps add no boxes');
  });
}
