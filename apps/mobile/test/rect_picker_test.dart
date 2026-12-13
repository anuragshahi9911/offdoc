import 'package:flutter_test/flutter_test.dart';
import 'package:lucide_icons_flutter/lucide_icons_500.dart';
import 'package:material_ui/material_ui.dart';
import 'package:offdoc/ui/rect_picker.dart';

/// The page is 400x400; a box covers 10%..30% x 10%..20%.
Future<List<Rect>> _harness(WidgetTester t, {required Future<void> Function() act}) async {
  var rects = [const Rect.fromLTRB(.1, .1, .3, .2)];
  await t.pumpWidget(MaterialApp(
    home: Center(
      child: SizedBox(
        width: 400,
        height: 400,
        child: StatefulBuilder(
          builder: (c, set) => RectPicker(aspect: 1, rects: rects, onChanged: (r) => set(() => rects = r), child: const ColoredBox(color: Colors.white)),
        ),
      ),
    ),
  ));
  await act();
  await t.pumpAndSettle();
  return rects;
}

Offset _page(WidgetTester t) => t.getTopLeft(find.byType(RectPicker));

void main() {
  testWidgets('dragging a box moves it the whole distance', (t) async {
    final rects = await _harness(t, act: () async {
      final g = await t.startGesture(_page(t) + const Offset(80, 60)); // inside the box
      for (var i = 0; i < 20; i++) {
        await g.moveBy(const Offset(10, 0));
        // no pump between moves: events arrive faster than rebuilds, as on a phone
      }
      await g.up();
    });
    // 200 px drag: the box moves the full 200 px (0.5 of the page).
    expect(rects.single.left, closeTo(.1 + .5, .005));
    expect(rects.single.width, closeTo(.2, 1e-9));
  });

  testWidgets('long press and drag moves a box', (t) async {
    final rects = await _harness(t, act: () async {
      final g = await t.startGesture(_page(t) + const Offset(80, 60));
      await t.pump(const Duration(milliseconds: 700));
      for (var i = 0; i < 10; i++) {
        await g.moveBy(const Offset(0, 10));
      }
      await g.up();
    });
    expect(rects.single.top, closeTo(.1 + .25, .005));
  });

  testWidgets('selected box resizes from its corner', (t) async {
    final rects = await _harness(t, act: () async {
      await t.tapAt(_page(t) + const Offset(80, 60)); // select
      await t.pumpAndSettle();
      expect(find.byIcon(LucideIcons500.x), findsOneWidget, reason: 'tap selects the box');
      final g = await t.startGesture(_page(t) + const Offset(120, 80)); // bottom-right corner handle
      for (var i = 0; i < 10; i++) {
        await g.moveBy(const Offset(4, 0));
      }
      await g.up();
    });
    expect(rects.single.right, closeTo(.3 + .1, .005));
    expect(rects.single.left, closeTo(.1, 1e-9));
  });
}
