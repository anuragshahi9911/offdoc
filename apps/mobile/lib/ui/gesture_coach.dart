import 'dart:math' as math;

import 'package:lucide_icons_flutter/lucide_icons_500.dart';
import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// One step of a gesture guide: a looping demo, a title and one line of help.
enum CoachDemo { drag, pinch, doubleTap, adjust, move, twist }

class CoachStep {
  const CoachStep(this.demo, this.title, this.text);
  final CoachDemo demo;
  final String title, text;
}

/// Sign PDF's steps: place, turn and size a signature.
const signingSteps = [
  CoachStep(CoachDemo.move, 'Place it', 'Tap the page to put your signature there, or drag it with one finger.'),
  CoachStep(CoachDemo.twist, 'Turn it', 'Twist with two fingers, or drag the round arrow above it. It settles straight on its own.'),
  CoachStep(CoachDemo.pinch, 'Size it', 'Pinch with two fingers to make it bigger or smaller.'),
];

/// The page editor's steps: how to draw, zoom and fix a box.
const markingSteps = [
  CoachStep(CoachDemo.drag, 'Draw a box', 'Drag one finger over anything you want to hide. What is under a box is removed from the saved copy.'),
  CoachStep(CoachDemo.pinch, 'Zoom in', 'Pinch with two fingers to zoom in on small text.'),
  CoachStep(CoachDemo.doubleTap, 'Quick zoom', 'Double-tap to zoom in. Double-tap again to see the whole page.'),
  CoachStep(CoachDemo.adjust, 'Fix a box', 'Tap a box, then drag it or its corners. Tap the red × to remove it.'),
];

/// A full-screen guide over the editor, with an animated hand showing each gesture.
class GestureCoach extends StatefulWidget {
  const GestureCoach({super.key, required this.steps, required this.onDone});
  final List<CoachStep> steps;
  final VoidCallback onDone;
  @override
  State<GestureCoach> createState() => _GestureCoachState();
}

class _GestureCoachState extends State<GestureCoach> with SingleTickerProviderStateMixin {
  late final anim = AnimationController(vsync: this, duration: const Duration(milliseconds: 1900))..repeat();
  int step = 0;

  @override
  void dispose() {
    anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.steps[step];
    final last = step == widget.steps.length - 1;
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (reduceMotion && anim.isAnimating) anim.stop();
    if (!reduceMotion && !anim.isAnimating) anim.repeat();
    return Material(
      color: Colors.black.withValues(alpha: .62),
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            // scrolls when large text makes the card taller than the screen
            child: Container(
              margin: const EdgeInsets.all(24),
              padding: const EdgeInsets.fromLTRB(22, 22, 22, 14),
              constraints: const BoxConstraints(maxWidth: 380),
              decoration: BoxDecoration(color: Tone.of(context).surface, borderRadius: BorderRadius.circular(24)),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ExcludeSemantics( // the words below say the same; read them once
                    child: SizedBox(
                      height: 150,
                      width: double.infinity,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: Tone.of(context).line),
                        ),
                        child: AnimatedBuilder(
                          animation: anim,
                          builder: (c, _) => CustomPaint(painter: _DemoPainter(s.demo, reduceMotion ? (s.demo == CoachDemo.move || s.demo == CoachDemo.twist ? .4 : .75) : anim.value, still: reduceMotion)),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  Text(s.title, style: Txt.heading(context), textAlign: TextAlign.center),
                  const SizedBox(height: 6),
                  Text(s.text, style: Txt.lead(context), textAlign: TextAlign.center),
                  const SizedBox(height: 14),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      for (var i = 0; i < widget.steps.length; i++)
                        Container(
                          width: i == step ? 18 : 7,
                          height: 7,
                          margin: const EdgeInsets.symmetric(horizontal: 3),
                          decoration: BoxDecoration(
                            color: i == step ? Tone.of(context).pen : Tone.of(context).line,
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      TextButton(onPressed: widget.onDone, child: const Text('Skip')),
                      const Spacer(),
                      FilledButton(
                        // the app theme makes buttons full width; in a Row that would be unbounded
                        style: FilledButton.styleFrom(minimumSize: const Size(112, 48)),
                        onPressed: last ? widget.onDone : () => setState(() => step++),
                        child: Text(last ? 'Got it' : 'Next'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Draws a small page with lines of "text" and a hand acting out the gesture at time [t] (0..1).
class _DemoPainter extends CustomPainter {
  _DemoPainter(this.demo, this.t, {this.still = false});
  final CoachDemo demo;
  final double t;
  final bool still; // reduced motion: one picture that shows the whole gesture

  @override
  void paint(Canvas c, Size size) {
    final ink = Paint()..color = const Color(0xFFB8B8B8);
    final w = size.width, h = size.height;
    // Lines of text on the page.
    for (var i = 0; i < 6; i++) {
      final y = 22.0 + i * 20;
      c.drawRRect(RRect.fromLTRBR(24, y, w - 24 - (i.isOdd ? 50 : 0), y + 7, const Radius.circular(3)), ink);
    }
    final ease = Curves.easeInOut.transform((t * 1.25).clamp(0.0, 1.0));
    switch (demo) {
      case CoachDemo.drag:
        const from = Offset(32, 58);
        final to = Offset(w * .62, 82);
        final now = Offset.lerp(from, to, ease)!;
        c.drawRect(Rect.fromPoints(from, now), Paint()..color = Colors.black.withValues(alpha: .92));
        _finger(c, now);
      case CoachDemo.pinch:
        final mid = Offset(w / 2, h / 2);
        final gap = 18 + 44 * ease;
        // The page grows as the fingers spread.
        c.drawCircle(mid, 10 + 18 * ease, Paint()..color = Brand.pen.withValues(alpha: .12));
        _finger(c, mid + Offset(-gap, gap * .35));
        _finger(c, mid + Offset(gap, -gap * .35));
      case CoachDemo.doubleTap:
        final at = Offset(w / 2, h / 2);
        // still picture (reduced motion): both taps' rings at once
        for (final p in still ? const [.4, .7] : [for (final k in [0.0, .3]) ((t - k) * 2.6).clamp(0.0, 1.0)]) {
          if (p > 0 && p < 1) c.drawCircle(at, 10 + 26 * p, Paint()..color = Brand.pen.withValues(alpha: .35 * (1 - p)));
        }
        _finger(c, at + Offset(0, t < .55 ? 0 : 2));
      case CoachDemo.adjust:
        final box = Rect.fromLTWH(30, 54, w * .45, 26);
        c.drawRect(box, Paint()..color = Colors.black.withValues(alpha: .92));
        c.drawRect(
          box,
          Paint()
            ..color = Brand.pen
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2,
        );
        final corner = box.bottomRight + Offset(30 * ease, 6 * ease);
        c.drawRect(Rect.fromPoints(box.topLeft, corner), Paint()..color = Colors.black.withValues(alpha: .92));
        for (final p in [box.topLeft, Offset(corner.dx, box.top), corner, Offset(box.left, corner.dy)]) {
          c.drawCircle(p, 6, Paint()..color = Colors.white);
          c.drawCircle(
            p,
            6,
            Paint()
              ..color = Brand.pen
              ..style = PaintingStyle.stroke
              ..strokeWidth = 2,
          );
        }
        c.drawCircle(Offset(box.center.dx, box.top - 16), 10, Paint()..color = Brand.danger);
        _finger(c, corner);
      case CoachDemo.move:
        final at = Offset.lerp(Offset(w * .32, h * .62), Offset(w * .68, h * .78), ease)!;
        _signature(c, at, 0);
        _finger(c, at + const Offset(0, 4));
      case CoachDemo.twist:
        final mid = Offset(w / 2, h * .6), a = -.9 * (1 - ease); // turns from crooked to straight
        _signature(c, mid, a);
        // the round turn handle above the signature, turning with it
        final knob = Offset(mid.dx + 41 * math.sin(a), mid.dy - 41 * math.cos(a));
        c.drawCircle(knob, 7, Paint()..color = Colors.white);
        c.drawCircle(knob, 5.5, Paint()..color = Brand.accent);
        final r = Offset(40 * _cos(a + .5), 40 * _sin(a + .5));
        _finger(c, mid - r);
        _finger(c, mid + r);
    }
  }

  static double _cos(double a) => Offset.fromDirection(a).dx;
  static double _sin(double a) => Offset.fromDirection(a).dy;

  /// A signature in its selection box, turned by [angle] around [at].
  void _signature(Canvas c, Offset at, double angle) {
    c.save();
    c.translate(at.dx, at.dy);
    c.rotate(angle);
    final box = Rect.fromCenter(center: Offset.zero, width: 92, height: 30);
    c.drawRect(box, Paint()..color = Colors.white);
    final ink = Paint()
      ..color = const Color(0xFF1B2A6B)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round;
    c.drawPath(
      Path()
        ..moveTo(-38, 6)
        ..cubicTo(-30, -16, -22, 14, -12, -2)
        ..cubicTo(-4, -14, 4, 12, 14, -4)
        ..cubicTo(22, -14, 30, 10, 38, -6),
      ink,
    );
    c.drawRect(
      box,
      Paint()
        ..color = Brand.accent
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6,
    );
    c.restore();
  }

  /// A fingertip: a soft circle with a hand icon's feel, drawn simply so it works in any theme.
  void _finger(Canvas c, Offset at) {
    c.drawCircle(at, 14, Paint()..color = Brand.pen.withValues(alpha: .25));
    c.drawCircle(at, 8, Paint()..color = Brand.pen);
    final icon = TextPainter(
      text: TextSpan(
        text: String.fromCharCode(LucideIcons500.pointer.codePoint),
        style: TextStyle(
          fontSize: 30,
          fontFamily: LucideIcons500.pointer.fontFamily,
          package: LucideIcons500.pointer.fontPackage,
          color: const Color(0xFF1B1B1B),
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    icon.paint(c, at + const Offset(-6, 2));
  }

  @override
  bool shouldRepaint(_DemoPainter old) => old.t != t || old.demo != demo || old.still != still;
}
