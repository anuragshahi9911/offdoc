import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';

/// First pages of PDFs as pictures, rendered on the device and kept in memory for this session.
/// Renders run two at a time so a long file list stays smooth. Locked or broken PDFs give null.
class PdfFirstPages {
  PdfFirstPages._();
  static final _done = <String, ui.Image>{};
  static final _failed = <String>{};
  static final _locked = <String>{};
  static final _pending = <String, Future<ui.Image?>>{};
  static int _running = 0;
  static final _queue = <Completer<void>>[];
  static const _keep = 80;

  static String _key(String path, int px) {
    final s = File(path).statSync();
    return '$path|${s.size}|${s.modified.millisecondsSinceEpoch}|$px';
  }

  /// The cached picture, if it is ready, so a list can draw it without a frame of placeholder.
  static ui.Image? ready(String path, int px) {
    try {
      return _done[_key(path, px)];
    } catch (_) {
      return null;
    }
  }

  /// Whether the PDF couldn't be drawn because it needs a password (known once [get] has finished).
  static bool isLocked(String path, int px) {
    try {
      return _locked.contains(_key(path, px));
    } catch (_) {
      return false;
    }
  }

  /// The first page, [px] pixels on its longer side.
  static Future<ui.Image?> get(String path, int px) {
    final String key;
    try {
      key = _key(path, px);
    } catch (_) {
      return Future.value(null);
    }
    final hit = _done[key];
    if (hit != null) return Future.value(hit);
    if (_failed.contains(key)) return Future.value(null);
    // The block body matters: `=> _pending.remove(key)` would return this very future and wait on itself forever.
    return _pending[key] ??= _render(path, px, key).whenComplete(() {
      _pending.remove(key);
    });
  }

  static Future<ui.Image?> _render(String path, int px, String key) async {
    if (_running >= 2) {
      final turn = Completer<void>();
      _queue.add(turn);
      await turn.future;
    }
    _running++;
    PdfDocument? doc;
    try {
      await pdfrxFlutterInitialize(); // the viewer widgets do this themselves; direct use must too
      // No password prompt: a locked PDF shows its icon instead.
      doc = await PdfDocument.openFile(path, passwordProvider: null, firstAttemptByEmptyPassword: true);
      final page = doc.pages.first;
      final scale = px / (page.width > page.height ? page.width : page.height);
      final w = (page.width * scale).round(), h = (page.height * scale).round();
      final img = await page.renderForDisplay(width: w, height: h, fullWidth: w.toDouble(), fullHeight: h.toDouble(), backgroundColor: 0xFFFFFFFF);
      if (img == null) {
        _failed.add(key);
        return null;
      }
      if (_done.length >= _keep) _done.remove(_done.keys.first); // not disposed: a list may still be drawing it
      return _done[key] = img;
    } catch (e) {
      _failed.add(key);
      if (e is PdfPasswordException) _locked.add(key);
      return null;
    } finally {
      // Not awaited: closing can wait on the engine's queue, and the picture is ready already.
      unawaited(doc?.dispose());
      _running--;
      if (_queue.isNotEmpty) _queue.removeAt(0).complete();
    }
  }
}

/// A PDF's real first page, or [fallback] while it renders and when it can't (locked, damaged).
class PdfFirstPage extends StatefulWidget {
  const PdfFirstPage(this.path, {super.key, required this.px, required this.fallback, this.fit = BoxFit.cover, this.alignment = Alignment.topCenter, this.locked});
  final String path;
  /// Shown instead of [fallback] when the PDF needs a password.
  final Widget? locked;
  final int px;
  final Widget fallback;
  final BoxFit fit;
  final Alignment alignment;
  @override
  State<PdfFirstPage> createState() => _PdfFirstPageState();
}

class _PdfFirstPageState extends State<PdfFirstPage> {
  ui.Image? image;
  bool locked = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(PdfFirstPage old) {
    super.didUpdateWidget(old);
    if (old.path != widget.path || old.px != widget.px) _load();
  }

  void _load() {
    image = PdfFirstPages.ready(widget.path, widget.px);
    locked = false;
    if (image != null) return;
    final path = widget.path, px = widget.px;
    PdfFirstPages.get(path, px).then((img) {
      if (!mounted || path != widget.path) return;
      if (img != null) {
        setState(() => image = img);
      } else if (PdfFirstPages.isLocked(path, px)) {
        setState(() => locked = true);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final img = image;
    if (img == null) return locked ? (widget.locked ?? widget.fallback) : widget.fallback;
    return ColoredBox(color: Colors.white, child: RawImage(image: img, fit: widget.fit, alignment: widget.alignment));
  }
}
