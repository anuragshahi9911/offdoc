// Frame timings for the busiest screens, in profile mode. Run with test_driver/perf_driver.dart;
// summaries land in build/perf/<name>.timeline_summary.json (build and raster times, missed frames).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:offdoc/core/files.dart';
import 'package:offdoc/main.dart';
import 'package:path/path.dart' as p;

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('scrolling stays smooth', (tester) async {
    await Store.init();
    // 120 made files so the Files tab has real work to do.
    final seed = File(p.join(Store.outputs.path, 'Seed.pdf'));
    if (!seed.existsSync()) await seed.writeAsBytes(List.filled(4096, 37));
    for (var i = 0; i < 120; i++) {
      final f = File(p.join(Store.outputs.path, 'Report $i.pdf'));
      if (!f.existsSync()) await seed.copy(f.path);
    }

    await tester.pumpWidget(const OffDocApp());
    await tester.pumpAndSettle();
    final list = find.byType(Scrollable).first;

    await binding.traceAction(() async {
      for (var i = 0; i < 3; i++) {
        await tester.fling(list, const Offset(0, -2400), 3000);
        await tester.pumpAndSettle();
        await tester.fling(list, const Offset(0, 2400), 3000);
        await tester.pumpAndSettle();
      }
    }, reportKey: 'tools_scroll');

    await tester.tap(find.text('Files'));
    await tester.pumpAndSettle(const Duration(milliseconds: 500));
    final files = find.byType(Scrollable).last;
    await binding.traceAction(() async {
      for (var i = 0; i < 3; i++) {
        await tester.fling(files, const Offset(0, -3000), 3000);
        await tester.pumpAndSettle();
        await tester.fling(files, const Offset(0, 3000), 3000);
        await tester.pumpAndSettle();
      }
    }, reportKey: 'files_scroll');

    for (var i = 0; i < 120; i++) {
      final f = File(p.join(Store.outputs.path, 'Report $i.pdf'));
      if (f.existsSync()) await f.delete();
    }
    await seed.delete();
  });
}
