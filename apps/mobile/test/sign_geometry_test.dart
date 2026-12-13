import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:offdoc/tools/sign_geometry.dart';

const a4 = 1 / 1.414; // portrait page, width / height
const deg = math.pi / 180;

void main() {
  test('angles settle straight within 4 degrees, and stay in one turn', () {
    expect(snapAngle(3 * deg), 0);
    expect(snapAngle(88 * deg), closeTo(90 * deg, 1e-9));
    expect(snapAngle(30 * deg), closeTo(30 * deg, 1e-9));
    expect(snapAngle(-2 * deg), closeTo(0, 1e-9));
    expect(snapAngle(370 * deg), closeTo(10 * deg, 1e-9));
    expect(isStraight(math.pi), isTrue);
    expect(isStraight(30 * deg), isFalse);
  });

  test('a quarter-turned signature swaps its width and height', () {
    final flat = signatureExtent(.4, 0, 4, a4), turned = signatureExtent(.4, math.pi / 2, 4, a4);
    expect(flat.width, closeTo(.4, 1e-9));
    expect(flat.height, closeTo(.1 * a4, 1e-9));
    expect(turned.width, closeTo(.1, 1e-9));
    expect(turned.height, closeTo(.4 * a4, 1e-9));
  });

  test('a signature never grows past the page, whatever its turn', () {
    // a tall, thin signature (drawn sideways) at full width would be far taller than the page
    final w = fitWidth(.7, 0, .15, a4);
    final e = signatureExtent(w, 0, .15, a4);
    expect(e.height, lessThanOrEqualTo(.96 + 1e-9));
    expect(fitWidth(.3, 0, 4, a4), .3, reason: 'a normal signature is left alone');
  });

  test('the whole turned signature stays on the page', () {
    final c = keepOnPage(const Offset(.98, .99), .3, 30 * deg, 3, a4);
    final e = signatureExtent(.3, 30 * deg, 3, a4);
    expect(c.dx + e.width / 2, lessThanOrEqualTo(1 + 1e-9));
    expect(c.dy + e.height / 2, lessThanOrEqualTo(1 + 1e-9));
    // and on a landscape page too ("every page" copies use each page's own shape)
    final l = keepOnPage(const Offset(.5, .95), .3, math.pi / 2, 3, 1.414);
    expect(l.dy + signatureExtent(.3, math.pi / 2, 3, 1.414).height / 2, lessThanOrEqualTo(1 + 1e-9));
  });

  test('the stamp is as wide as the turned picture', () {
    expect(stampWidth(.3, 0, 3), closeTo(.3, 1e-9));
    expect(stampWidth(.3, math.pi / 2, 3), closeTo(.1, 1e-9));
    final w30 = stampWidth(.3, 30 * deg, 3);
    expect(w30, closeTo(.3 * math.cos(30 * deg) + .1 * math.sin(30 * deg), 1e-9));
  });

  test('the turn handle sits above the signature and its angle reads back', () {
    const page = Size(400, 560);
    final h = turnHandle(const Offset(.5, .5), .3, 0, 3, page);
    expect(h.handle.dx, closeTo(200, 1e-9));
    expect(h.handle.dy, lessThan(h.center.dy));
    final turned = turnHandle(const Offset(.5, .5), .3, math.pi / 2, 3, page);
    expect(turned.handle.dx, greaterThan(turned.center.dx), reason: 'a quarter turn clockwise puts it on the right');
    expect(angleTowards(turned.center, turned.handle), closeTo(math.pi / 2, 1e-9));
  });
}
