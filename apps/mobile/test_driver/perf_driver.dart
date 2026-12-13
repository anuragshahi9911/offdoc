// Writes the frame-timing summaries from integration_test/perf_test.dart to build/perf/.
// flutter drive --profile --driver=test_driver/perf_driver.dart --target=integration_test/perf_test.dart -d <device>
import 'package:flutter_driver/flutter_driver.dart' as driver;
import 'package:integration_test/integration_test_driver.dart';

Future<void> main() => integrationDriver(
      responseDataCallback: (data) async {
        if (data == null) return;
        for (final e in data.entries) {
          final summary = driver.TimelineSummary.summarize(driver.Timeline.fromJson(e.value as Map<String, dynamic>));
          await summary.writeTimelineToFile(e.key, pretty: true, includeSummary: true, destinationDirectory: 'build/perf');
        }
      },
    );
