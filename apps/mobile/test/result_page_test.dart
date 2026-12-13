import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:offdoc/tools/registry.dart';
import 'package:offdoc/ui/tool_page.dart';

void main() {
  for (final android in [false, true]) {
    testWidgets('a finger on the preview scrolls the screen; Edit again goes back${android ? ' (Android touch slop)' : ''}', (t) async {
      t.view.physicalSize = const Size(360, 640) * 3;
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      final dir = Directory.systemTemp.createTempSync('offdoc-result');
      addTearDown(() => dir.deleteSync(recursive: true));
      final out = File('${dir.path}/Report compressed.pdf')..writeAsStringSync('%PDF-1.4 not a real pdf');

      await t.pumpWidget(MaterialApp(
        builder: (c, child) => MediaQuery(
          data: MediaQuery.of(c).copyWith(gestureSettings: android ? const DeviceGestureSettings(touchSlop: 8) : null),
          child: child!,
        ),
        home: Builder(
          builder: (c) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => Navigator.of(c).push(MaterialPageRoute(
                  builder: (_) => ResultPage(tool: toolById('compress'), result: JobResult(files: [out.path], message: 'Smaller by half.'), elapsed: const Duration(milliseconds: 120)),
                )),
                child: const Text('Tool screen'),
              ),
            ),
          ),
        ),
      ));
      await t.tap(find.text('Tool screen'));
      for (var i = 0; i < 10; i++) {
        await t.pump(const Duration(milliseconds: 50));
      }
      expect(find.byType(ResultPage), findsOneWidget);

      // Drag up starting on the preview: the screen scrolls, nothing opens.
      final list = find.descendant(of: find.byType(ResultPage), matching: find.byType(Scrollable)).first;
      final before = t.state<ScrollableState>(list).position.pixels;
      final preview = find.bySemanticsLabel(RegExp('Preview of Report compressed.pdf'));
      expect(preview, findsOneWidget);
      await t.dragFrom(t.getCenter(preview), const Offset(0, -250));
      for (var i = 0; i < 10; i++) {
        await t.pump(const Duration(milliseconds: 50));
      }
      expect(t.state<ScrollableState>(list).position.pixels, greaterThan(before + 100), reason: 'dragging on the preview scrolls the screen');
      expect(find.byType(ResultPage), findsOneWidget, reason: 'a drag does not open the document');

      // Not right? Edit again returns to the tool screen.
      await t.drag(list, const Offset(0, 600));
      for (var i = 0; i < 10; i++) {
        await t.pump(const Duration(milliseconds: 50));
      }
      final change = find.ancestor(of: find.text('Edit again'), matching: find.bySubtype<ButtonStyleButton>());
      await t.ensureVisible(change);
      await t.pump(const Duration(milliseconds: 100));
      await t.tap(change.first);
      for (var i = 0; i < 30; i++) {
        await t.pump(const Duration(milliseconds: 100)); // let the closing animation finish
      }
      expect(find.byType(ResultPage), findsNothing);
      expect(find.text('Tool screen'), findsOneWidget);
    });
  }
}
