import 'dart:math' as math;
import 'dart:ui';

/// Where a placed signature sits, as fractions of its page, and how it is turned. Pure maths, so it
/// can be tested without a PDF.
///
/// Sizes are in "page widths": a signature [width] of .3 spans 30% of the page's width before turning.
/// [sigAspect] is the signature picture's width / height; [pageAspect] is the page's width / height.

/// Keeps an angle in one turn and settles it on straight (0, 90, 180, 270 degrees) when within 4.
double snapAngle(double a) {
  const turn = 2 * math.pi, quarter = math.pi / 2, near = 4 * math.pi / 180;
  a %= turn;
  final q = (a / quarter).round() * quarter;
  return ((a - q).abs() < near ? q : a) % turn;
}

/// True when [a] is a whole number of quarter turns.
bool isStraight(double a) {
  final q = a / (math.pi / 2);
  return (q - q.round()).abs() < 1e-6;
}

/// The space a turned signature takes, as fractions of the page's width and height.
Size signatureExtent(double width, double angle, double sigAspect, double pageAspect) {
  final c = math.cos(angle).abs(), s = math.sin(angle).abs(), h = width / sigAspect;
  return Size(width * c + h * s, (width * s + h * c) * pageAspect);
}

/// The widest a signature at this angle can be and still fit on the page (with a small margin).
double fitWidth(double width, double angle, double sigAspect, double pageAspect) {
  final e = signatureExtent(width, angle, sigAspect, pageAspect);
  final over = math.max(e.width, e.height) / .96;
  return over > 1 ? width / over : width;
}

/// Moves a centre so the whole turned signature stays on the page.
Offset keepOnPage(Offset c, double width, double angle, double sigAspect, double pageAspect) {
  final e = signatureExtent(width, angle, sigAspect, pageAspect);
  double fit(double v, double size) => size >= 1 ? .5 : v.clamp(size / 2, 1 - size / 2).toDouble();
  return Offset(fit(c.dx, e.width), fit(c.dy, e.height));
}

/// The width (in page widths) of the turned picture that goes into the PDF: the turned signature's
/// bounding box, so the stamp's height (from the picture's shape) comes out right too.
double stampWidth(double width, double angle, double sigAspect) {
  final c = math.cos(angle).abs(), s = math.sin(angle).abs();
  return width * c + width / sigAspect * s;
}

/// Where the round "turn" handle sits: [gap] past the top edge of the signature in its own turned
/// frame, in page pixels. Returns the centre of the signature too, for working out angles.
({Offset handle, Offset center}) turnHandle(Offset center, double width, double angle, double sigAspect, Size page, {double gap = 34}) {
  final c = Offset(center.dx * page.width, center.dy * page.height);
  final r = width * page.width / sigAspect / 2 + gap;
  return (handle: c + Offset(r * math.sin(angle), -r * math.cos(angle)), center: c);
}

/// The angle that points the handle at [finger], measured like [turnHandle] (0 = straight up).
double angleTowards(Offset center, Offset finger) => math.atan2(finger.dx - center.dx, -(finger.dy - center.dy));
