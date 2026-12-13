import 'package:flutter_test/flutter_test.dart';
import 'package:offdoc/tools/image_more.dart';

void main() {
  test('photo details read like plain words', () {
    final m = readableMeta({
      'Width': '4032', 'Height': '3024', 'Orientation': '6', 'DPI': '72/1', 'Aperture': '28/10',
      'Focal length': '4200/1000', 'Exposure': '0.008333', 'Altitude': '921/1', 'Camera model': 'Pixel 8',
    });
    expect(m['Turned'], 'Turned 90° right');
    expect(m.containsKey('Orientation'), isFalse);
    expect(m['DPI'], '72');
    expect(m['Aperture'], 'f/2.8');
    expect(m['Focal length'], '4.2 mm');
    expect(m['Exposure'], '1/120 s');
    expect(m['Altitude'], '921 m');
    expect(m['Camera model'], 'Pixel 8');
  });

  test('upright photos have no orientation line; iOS-formatted values stay right', () {
    final m = readableMeta({'Orientation': '1', 'Aperture': 'f/1.8', 'Focal length': '6.86 mm', 'Exposure': '0.01 s', 'DPI': '72'});
    expect(m.containsKey('Turned'), isFalse);
    expect(m['Aperture'], 'f/1.8');
    expect(m['Focal length'], '6.9 mm');
    expect(m['Exposure'], '1/100 s');
    expect(m['DPI'], '72');
  });
}
