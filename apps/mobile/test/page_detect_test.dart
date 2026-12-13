import 'package:flutter_test/flutter_test.dart';
import 'package:offdoc/ui/page_adjust.dart';

void main() {
  test('a real page photo is kept', () {
    expect(plausiblePage([.1, .08, .9, .12, .88, .92, .12, .9]), isTrue);
    expect(plausiblePage([.06, .06, .94, .06, .94, .94, .06, .94]), isTrue);
  });
  test('odd guesses fall back to the whole photo', () {
    expect(plausiblePage([.04, .18, .96, .18, .36, .73, .04, .73]), isFalse, reason: 'lopsided, like the emulator scene');
    expect(plausiblePage([.4, .4, .5, .4, .5, .5, .4, .5]), isFalse, reason: 'tiny');
    expect(plausiblePage([.1, .1, .9, .9, .9, .1, .1, .9]), isFalse, reason: 'crossed over');
    expect(plausiblePage([.1, .1]), isFalse);
  });
}
