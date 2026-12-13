// OffDoc's own page finder and straightener, on a realistic photo: a white page with text,
// tilted in perspective, lying on a dark textured desk.
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:offdoc/core/files.dart';
import 'package:offdoc/core/imaging.dart';
import 'package:offdoc/core/native.dart';
import 'package:path/path.dart' as p;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  test('finds and straightens a page in a photo', () async {
    await Store.init();
    final dir = await Store.scratch();
    const w = 1500.0, h = 2000.0;
    // The page's true corners (tl, tr, br, bl), as fractions of the photo.
    const truth = [Offset(.18, .14), Offset(.84, .19), Offset(.79, .88), Offset(.13, .82)];
    Offset at(Offset f) => Offset(f.dx * w, f.dy * h);
    final rnd = Random(7);
    final img = await render(w.toInt(), h.toInt(), (c) {
      c.drawRect(const Rect.fromLTWH(0, 0, w, h), Paint()..color = const Color(0xFF4A3B2F));
      for (var i = 0; i < 900; i++) {
        final shade = 50 + rnd.nextInt(40);
        c.drawRect(Rect.fromLTWH(rnd.nextDouble() * w, rnd.nextDouble() * h, 40 + rnd.nextDouble() * 200, 3 + rnd.nextDouble() * 6),
            Paint()..color = Color.fromARGB(255, shade + 20, shade, shade - 15));
      }
      final page = Path()..addPolygon(truth.map(at).toList(), true);
      c.drawPath(page, Paint()..color = const Color(0xFFF4F2EC));
      // Lines of "text" running across the page in perspective.
      for (var r = 0; r < 18; r++) {
        final t = .1 + r * .045;
        final a = Offset.lerp(at(truth[0]), at(truth[3]), t)!, b = Offset.lerp(at(truth[1]), at(truth[2]), t)!;
        c.drawLine(Offset.lerp(a, b, .08)!, Offset.lerp(a, b, r % 4 == 3 ? .55 : .9)!, Paint()
          ..color = const Color(0xFF2B2B2B)
          ..strokeWidth = 9);
      }
    });
    final photo = (await saveImage(img, p.join(dir.path, 'desk.jpg'))).out;

    final sw = Stopwatch()..start();
    final c = await Native.instance.detectPage(photo);
    final detectMs = sw.elapsedMilliseconds;
    for (var i = 0; i < 4; i++) {
      final err = (Offset(c[i * 2], c[i * 2 + 1]) - truth[i]).distance;
      expect(err, lessThan(.04), reason: 'corner $i off by $err (got ${c[i * 2]}, ${c[i * 2 + 1]})');
    }

    sw.reset();
    final out = await Native.instance.warpPage(photo, c, p.join(dir.path, 'page.jpg'));
    final warpMs = sw.elapsedMilliseconds;
    final info = await Native.instance.imageInfo(out);
    // The page is about 0.66 × 0.69 of the photo, so a little taller than wide once straight.
    final aspect = info.height / info.width;
    expect(aspect, inInclusiveRange(1.1, 1.45), reason: 'aspect $aspect');
    expect(File(out).lengthSync(), greaterThan(10000));
    // ignore: avoid_print
    print('SCAN detect ${detectMs}ms warp ${warpMs}ms size ${info.width}x${info.height}');
  });
}
