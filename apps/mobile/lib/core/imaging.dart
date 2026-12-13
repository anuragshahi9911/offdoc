import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:image/image.dart' as im;
import 'package:path/path.dart' as p;
import 'package:qr/qr.dart';

import 'files.dart';
import 'native.dart';

final _n = Native.instance;

bool hasAlpha(String path) => const {'.png', '.webp', '.gif'}.contains(p.extension(path).toLowerCase());

/// Decodes an image upright (orientation applied by the native side), no bigger than [maxSide].
Future<ui.Image> loadUpright(String path, {int maxSide = 3000, bool? alpha}) async {
  final dir = await Store.scratch();
  final keepAlpha = alpha ?? hasAlpha(path);
  final r = await _n.image(path, p.join(dir.path, 'u.${keepAlpha ? 'png' : 'jpg'}'), format: keepAlpha ? 'png' : 'jpg', quality: .95, maxSide: maxSide);
  final codec = await ui.instantiateImageCodecFromBuffer(await ui.ImmutableBuffer.fromFilePath(r.out));
  return (await codec.getNextFrame()).image;
}

Future<ui.Image> render(int w, int h, void Function(Canvas c) paint) async {
  final rec = ui.PictureRecorder();
  paint(Canvas(rec));
  final pic = rec.endRecording();
  try {
    return await pic.toImage(w, h);
  } finally {
    pic.dispose();
  }
}

/// Encodes a canvas image with the phone's encoder (fast, with DPI if asked).
Future<ImageResult> saveImage(ui.Image img, String out, {String format = 'jpg', double quality = .9, int? dpi}) async {
  final data = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
  final dir = await Store.scratch();
  final raw = File(p.join(dir.path, 'raw.rgba'));
  await raw.writeAsBytes(data!.buffer.asUint8List(), flush: true);
  try {
    return await _n.encodeRgba(raw.path, img.width, img.height, out, format: format, quality: quality, dpi: dpi);
  } finally {
    raw.delete().ignore();
  }
}

final _hq = Paint()
  ..filterQuality = FilterQuality.high
  ..isAntiAlias = true;

Rect _full(ui.Image i) => Rect.fromLTWH(0, 0, i.width.toDouble(), i.height.toDouble());

/// Colour matrix for brightness (-1..1), contrast (0..2), saturation (0..2) and warmth (-1..1).
List<double> adjustMatrix({double brightness = 0, double contrast = 1, double saturation = 1, double warmth = 0, bool sepia = false}) {
  List<double> mul(List<double> a, List<double> b) {
    final r = List<double>.filled(20, 0);
    for (var i = 0; i < 4; i++) {
      for (var j = 0; j < 5; j++) {
        var v = j == 4 ? a[i * 5 + 4] : 0.0;
        for (var k = 0; k < 4; k++) {
          v += a[i * 5 + k] * (j == 4 ? b[k * 5 + 4] : b[k * 5 + j]);
        }
        r[i * 5 + j] = v;
      }
    }
    return r;
  }

  const lr = .2126, lg = .7152, lb = .0722;
  final s = saturation;
  final sat = <double>[
    lr * (1 - s) + s, lg * (1 - s), lb * (1 - s), 0, 0,
    lr * (1 - s), lg * (1 - s) + s, lb * (1 - s), 0, 0,
    lr * (1 - s), lg * (1 - s), lb * (1 - s) + s, 0, 0,
    0, 0, 0, 1, 0,
  ];
  final t = 128 * (1 - contrast);
  final con = <double>[contrast, 0, 0, 0, t, 0, contrast, 0, 0, t, 0, 0, contrast, 0, t, 0, 0, 0, 1, 0];
  final b = brightness * 255;
  final bri = <double>[1, 0, 0, 0, b, 0, 1, 0, 0, b, 0, 0, 1, 0, b, 0, 0, 0, 1, 0];
  final w = warmth * 30;
  final warm = <double>[1, 0, 0, 0, w, 0, 1, 0, 0, 0, 0, 0, 1, 0, -w, 0, 0, 0, 1, 0];
  var m = mul(warm, mul(bri, mul(con, sat)));
  if (sepia) {
    m = mul(const [.393, .769, .189, 0, 0, .349, .686, .168, 0, 0, .272, .534, .131, 0, 0, 0, 0, 0, 1, 0], m);
  }
  return m;
}

Future<ui.Image> adjust(ui.Image src, List<double> matrix, {bool flipH = false, bool flipV = false, int turns = 0}) {
  final q = ((turns % 4) + 4) % 4;
  final w = q.isOdd ? src.height : src.width, h = q.isOdd ? src.width : src.height;
  return render(w, h, (c) {
    c.translate(w / 2, h / 2);
    c.rotate(q * math.pi / 2);
    c.scale(flipH ? -1 : 1, flipV ? -1 : 1);
    c.translate(-src.width / 2, -src.height / 2);
    c.drawImage(src, Offset.zero, Paint()..colorFilter = ColorFilter.matrix(matrix));
  });
}

/// Hides parts of an image: rects are fractions (x, y, w, h) from the top left.
Future<ui.Image> hideRegions(ui.Image src, List<Rect> rects, String mode) async {
  final smalls = <Rect, ui.Image>{};
  if (mode == 'pixelate') {
    for (final r in rects) {
      final px = Rect.fromLTWH(r.left * src.width, r.top * src.height, r.width * src.width, r.height * src.height);
      final cells = math.max(6, (px.shortestSide / math.max(src.width, src.height) * 40).round());
      final sw = math.max(1, (cells * px.width / px.shortestSide).round()), sh = math.max(1, (cells * px.height / px.shortestSide).round());
      smalls[r] = await render(sw, sh, (c) => c.drawImageRect(src, px, Rect.fromLTWH(0, 0, sw.toDouble(), sh.toDouble()), Paint()..filterQuality = FilterQuality.medium));
    }
  }
  return render(src.width, src.height, (c) {
    c.drawImage(src, Offset.zero, Paint());
    for (final r in rects) {
      final px = Rect.fromLTWH(r.left * src.width, r.top * src.height, r.width * src.width, r.height * src.height);
      switch (mode) {
        case 'pixelate':
          final s = smalls[r]!;
          c.drawImageRect(s, _full(s), px, Paint()..filterQuality = FilterQuality.none);
        case 'blur':
          final sigma = math.max(8.0, px.shortestSide / 8);
          c.save();
          c.clipRect(px);
          // Blur a slightly larger area so the edges stay solid.
          c.drawImageRect(src, px.inflate(sigma * 2).intersect(_full(src)), px.inflate(sigma * 2).intersect(_full(src)),
              Paint()..imageFilter = ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma, tileMode: TileMode.clamp));
          c.restore();
        default:
          c.drawRect(px, Paint()..color = const Color(0xFF000000));
      }
    }
  });
}

/// Text on an image. position: one of tl t tr l c r bl b br, or 'tile' for a repeated diagonal watermark.
Future<ui.Image> textOn(ui.Image src, String text,
    {String position = 'br', double size = .05, Color color = const Color(0xFFFFFFFF), double opacity = .85, bool bold = true, bool shadow = true}) {
  return render(src.width, src.height, (c) {
    c.drawImage(src, Offset.zero, Paint());
    final fs = math.max(10.0, src.width * size);
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontSize: fs,
          color: color.withValues(alpha: opacity),
          fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
          shadows: shadow ? [Shadow(color: const Color(0x99000000), blurRadius: fs / 8, offset: Offset(0, fs / 20))] : null,
        ),
      ),
      textDirection: TextDirection.ltr,
      textAlign: TextAlign.center,
    )..layout(maxWidth: src.width * .9);
    if (position == 'tile') {
      c.save();
      c.translate(src.width / 2, src.height / 2);
      c.rotate(-math.pi / 6);
      final diag = math.sqrt(src.width * src.width + src.height * src.height);
      final stepX = tp.width + fs * 2, stepY = tp.height + fs * 2.5;
      for (var y = -diag / 2; y < diag / 2; y += stepY) {
        final shift = ((y / stepY).round().isOdd) ? stepX / 2 : 0;
        for (var x = -diag / 2 - shift; x < diag / 2; x += stepX) {
          tp.paint(c, Offset(x, y));
        }
      }
      c.restore();
      return;
    }
    final m = src.width * .04;
    final dx = switch (position[position.length - 1]) { 'l' => m, 'r' => src.width - tp.width - m, _ => (src.width - tp.width) / 2 };
    final dy = switch (position[0]) { 't' => m, 'b' => src.height - tp.height - m, _ => (src.height - tp.height) / 2 };
    tp.paint(c, Offset(dx, dy));
  });
}

/// Border, padding and rounded corners. Sizes are fractions of the shorter side.
Future<ui.Image> frame(ui.Image src, {double border = .03, double radius = 0, Color color = const Color(0xFFFFFFFF)}) {
  final short = math.min(src.width, src.height);
  final b = (short * border).round();
  final w = src.width + 2 * b, h = src.height + 2 * b;
  final r = short * radius;
  return render(w, h, (c) {
    final outer = RRect.fromRectAndRadius(Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()), Radius.circular(r + (r > 0 ? b : 0)));
    if (color.a > 0) c.drawRRect(outer, Paint()..color = color);
    c.save();
    c.clipRRect(RRect.fromRectAndRadius(Rect.fromLTWH(b.toDouble(), b.toDouble(), src.width.toDouble(), src.height.toDouble()), Radius.circular(r)));
    c.drawImage(src, Offset(b.toDouble(), b.toDouble()), _hq);
    c.restore();
  });
}

/// Puts images one after another (a long screenshot, side by side).
Future<ui.Image> join(List<ui.Image> imgs, {bool vertical = true, double gap = 0, Color background = const Color(0xFFFFFFFF), int maxSide = 2400}) {
  final across = vertical ? imgs.map((i) => i.width).reduce(math.max) : imgs.map((i) => i.height).reduce(math.max);
  final common = math.min(across, maxSide).toDouble();
  final sizes = [for (final i in imgs) vertical ? Size(common, i.height * common / i.width) : Size(i.width * common / i.height, common)];
  final g = common * gap;
  var along = sizes.fold<double>(0, (s, z) => s + (vertical ? z.height : z.width)) + g * (imgs.length - 1);
  // Keep inside what the GPU can hold.
  final scale = along > 16000 ? 16000 / along : 1.0;
  along *= scale;
  final w = (vertical ? common * scale : along).round(), h = (vertical ? along : common * scale).round();
  return render(w, h, (c) {
    c.drawRect(Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()), Paint()..color = background);
    c.scale(scale);
    var pos = 0.0;
    for (var k = 0; k < imgs.length; k++) {
      final z = sizes[k];
      final dst = vertical ? Rect.fromLTWH(0, pos, z.width, z.height) : Rect.fromLTWH(pos, 0, z.width, z.height);
      c.drawImageRect(imgs[k], _full(imgs[k]), dst, _hq);
      pos += (vertical ? z.height : z.width) + g;
    }
  });
}

/// A grid collage. Cells are squares (crop) or keep each picture whole (fit).
Future<ui.Image> collage(List<ui.Image> imgs, {int? columns, double gap = .015, bool crop = true, Color background = const Color(0xFFFFFFFF), int width = 2400}) {
  final cols = columns ?? math.max(1, math.sqrt(imgs.length).ceil());
  final rows = (imgs.length / cols).ceil();
  final g = width * gap;
  final cell = (width - g * (cols + 1)) / cols;
  final h = (rows * cell + g * (rows + 1)).round();
  return render(width, h, (c) {
    c.drawRect(Rect.fromLTWH(0, 0, width.toDouble(), h.toDouble()), Paint()..color = background);
    for (var k = 0; k < imgs.length; k++) {
      final img = imgs[k];
      final dst = Rect.fromLTWH(g + (k % cols) * (cell + g), g + (k ~/ cols) * (cell + g), cell, cell);
      if (crop) {
        final s = math.min(img.width, img.height).toDouble();
        final src = Rect.fromLTWH((img.width - s) / 2, (img.height - s) / 2, s, s);
        c.drawImageRect(img, src, dst, _hq);
      } else {
        final f = math.min(cell / img.width, cell / img.height);
        final w = img.width * f, hh = img.height * f;
        c.drawImageRect(img, _full(img), Rect.fromLTWH(dst.left + (cell - w) / 2, dst.top + (cell - hh) / 2, w, hh), _hq);
      }
    }
  });
}

/// Cuts an image into rows x cols pieces, left to right, top to bottom.
Future<List<ui.Image>> splitGrid(ui.Image src, int rows, int cols) async {
  final out = <ui.Image>[];
  final w = src.width / cols, h = src.height / rows;
  for (var r = 0; r < rows; r++) {
    for (var c = 0; c < cols; c++) {
      out.add(await render(w.floor(), h.floor(), (cv) => cv.drawImageRect(src, Rect.fromLTWH(c * w, r * h, w, h), Rect.fromLTWH(0, 0, w.floorToDouble(), h.floorToDouble()), Paint())));
    }
  }
  return out;
}

/// A photographed signature to clean ink on a transparent background, trimmed to the strokes.
Future<ui.Image> cleanSignature(ui.Image src, {double threshold = .55, Color ink = const Color(0xFF1B2A6B)}) async {
  final data = (await src.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer.asUint8List();
  final w = src.width, h = src.height;
  final res = await Isolate.run(() {
    final out = Uint8List(data.length);
    // Paper brightness: a high percentile, so shadows don't count as ink.
    final hist = List<int>.filled(256, 0);
    for (var i = 0; i < data.length; i += 4) {
      hist[(data[i] * 299 + data[i + 1] * 587 + data[i + 2] * 114) ~/ 1000]++;
    }
    var acc = 0, paper = 255;
    for (var v = 255; v >= 0; v--) {
      acc += hist[v];
      if (acc > w * h * .4) {
        paper = v;
        break;
      }
    }
    final cut = paper * threshold, soft = paper * .12;
    var x0 = w, y0 = h, x1 = 0, y1 = 0;
    final ir = (ink.r * 255).round(), ig = (ink.g * 255).round(), ib = (ink.b * 255).round();
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final i = (y * w + x) * 4;
        final lum = (data[i] * 299 + data[i + 1] * 587 + data[i + 2] * 114) / 1000;
        final a = ((cut + soft - lum) / soft * 255).clamp(0, 255).round();
        if (a > 0) {
          out[i] = ir * a ~/ 255;
          out[i + 1] = ig * a ~/ 255;
          out[i + 2] = ib * a ~/ 255;
          out[i + 3] = a;
          if (a > 60) {
            if (x < x0) x0 = x;
            if (x > x1) x1 = x;
            if (y < y0) y0 = y;
            if (y > y1) y1 = y;
          }
        }
      }
    }
    return (out, x0, y0, x1, y1);
  });
  final (pixels, x0, y0, x1, y1) = res;
  if (x1 <= x0 || y1 <= y0) throw JobFailure('nothing', 'No signature found. Use dark ink on plain paper, in good light.');
  final buffer = await ui.ImmutableBuffer.fromUint8List(pixels);
  final desc = ui.ImageDescriptor.raw(buffer, width: w, height: h, pixelFormat: ui.PixelFormat.rgba8888);
  final full = (await (await desc.instantiateCodec()).getNextFrame()).image;
  final pad = (math.max(x1 - x0, y1 - y0) * .04).round();
  final crop = Rect.fromLTRB(math.max(0, x0 - pad).toDouble(), math.max(0, y0 - pad).toDouble(), math.min(w, x1 + pad).toDouble(), math.min(h, y1 + pad).toDouble());
  return render(crop.width.round(), crop.height.round(), (c) => c.drawImageRect(full, crop, Rect.fromLTWH(0, 0, crop.width, crop.height), Paint()));
}

/// The main colours of an image, most common first.
Future<List<Color>> palette(ui.Image src, {int count = 8}) async {
  final small = await render(64, 64, (c) => c.drawImageRect(src, _full(src), const Rect.fromLTWH(0, 0, 64, 64), Paint()..filterQuality = FilterQuality.medium));
  final d = (await small.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer.asUint8List();
  final buckets = <int, List<int>>{};
  for (var i = 0; i < d.length; i += 4) {
    if (d[i + 3] < 128) continue;
    final key = (d[i] >> 4) << 8 | (d[i + 1] >> 4) << 4 | (d[i + 2] >> 4);
    final b = buckets.putIfAbsent(key, () => [0, 0, 0, 0]);
    b[0] += d[i];
    b[1] += d[i + 1];
    b[2] += d[i + 2];
    b[3]++;
  }
  final sorted = buckets.values.toList()..sort((a, b) => b[3].compareTo(a[3]));
  final out = <Color>[];
  for (final b in sorted) {
    final c = Color.fromARGB(255, b[0] ~/ b[3], b[1] ~/ b[3], b[2] ~/ b[3]);
    final near = out.any((o) => ((o.r - c.r).abs() + (o.g - c.g).abs() + (o.b - c.b).abs()) < .18);
    if (!near) out.add(c);
    if (out.length == count) break;
  }
  return out;
}

/// A QR code image with a quiet border.
Future<ui.Image> qrImage(String data, {int module = 16, Color dark = const Color(0xFF000000), Color light = const Color(0xFFFFFFFF)}) {
  final qr = QrImage(QrCode.fromData(data: data, errorCorrectLevel: QrErrorCorrectLevel.M));
  final n = qr.moduleCount, quiet = 4;
  final size = (n + quiet * 2) * module;
  return render(size, size, (c) {
    c.drawRect(Rect.fromLTWH(0, 0, size.toDouble(), size.toDouble()), Paint()..color = light);
    final paint = Paint()..color = dark;
    for (var r = 0; r < n; r++) {
      for (var col = 0; col < n; col++) {
        if (qr.isDark(r, col)) c.drawRect(Rect.fromLTWH(((col + quiet) * module).toDouble(), ((r + quiet) * module).toDouble(), module.toDouble(), module.toDouble()), paint);
      }
    }
  });
}

/// An animated GIF from images, each fitted into the same frame.
Future<void> makeGif(List<ui.Image> frames, String out, {int delayMs = 600, int maxSide = 600}) async {
  final w0 = frames.first.width, h0 = frames.first.height;
  final s = math.min(1.0, maxSide / math.max(w0, h0));
  final w = (w0 * s).round(), h = (h0 * s).round();
  final raws = <Uint8List>[];
  for (final f in frames) {
    final fitted = await render(w, h, (c) {
      c.drawRect(Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()), Paint()..color = const Color(0xFFFFFFFF));
      final k = math.min(w / f.width, h / f.height);
      final dw = f.width * k, dh = f.height * k;
      c.drawImageRect(f, _full(f), Rect.fromLTWH((w - dw) / 2, (h - dh) / 2, dw, dh), _hq);
    });
    raws.add((await fitted.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer.asUint8List());
  }
  final bytes = await Isolate.run(() {
    final enc = im.GifEncoder(delay: (delayMs / 10).round(), repeat: 0, quantizerType: im.QuantizerType.octree, samplingFactor: 10);
    for (final r in raws) {
      enc.addFrame(im.Image.fromBytes(width: w, height: h, bytes: r.buffer, numChannels: 4, order: im.ChannelOrder.rgba));
    }
    return enc.finish()!;
  });
  await File(out).writeAsBytes(bytes);
}
