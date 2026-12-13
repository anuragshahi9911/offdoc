import 'dart:io';

import 'package:lucide_icons_flutter/lucide_icons_500.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../core/docx.dart';
import '../core/files.dart';
import '../core/office.dart';
import 'common.dart';
import 'theme.dart';

/// Word, PowerPoint and Excel files, read on a background isolate and shown lazily:
/// only what's on screen is built, so a 300-page document opens as fast as a short one.

/// Shown while a file is read; and what's shown when it can't be.
class _Loading extends StatelessWidget {
  const _Loading();
  @override
  Widget build(BuildContext context) => const Center(child: CircularProgressIndicator());
}

class _CantOpen extends StatelessWidget {
  const _CantOpen({required this.path, required this.error});
  final String path;
  final Object error;
  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const IconWell(LucideIcons500.fileWarning, size: 56),
            const SizedBox(height: 16),
            Text('OffDoc can\'t show this file', style: Txt.heading(context), textAlign: TextAlign.center),
            const SizedBox(height: 6),
            Text(error is DocxError ? (error as DocxError).message : 'It may be damaged, or in an older format.', style: Txt.small(context), textAlign: TextAlign.center),
            const SizedBox(height: 18),
            FilledButton(onPressed: () => openFile(path), child: const Text('Open in another app')),
          ]),
        ),
      );
}

/// Word (.docx) and PowerPoint (.pptx): paragraphs, headings, lists and pictures on a page.
class BlocksViewerPage extends StatefulWidget {
  const BlocksViewerPage({super.key, required this.path, required this.actions});
  final String path;
  final List<Widget> actions;
  @override
  State<BlocksViewerPage> createState() => _BlocksViewerPageState();
}

class _BlocksViewerPageState extends State<BlocksViewerPage> {
  late final Future<List<Map<String, Object?>>> blocks = _load();
  bool get slides => kindOf(widget.path) == FileKind.slides;

  Future<List<Map<String, Object?>>> _load() async {
    final media = await Store.scratch();
    return slides ? readPptx(widget.path, media) : (await readDocx(widget.path, media)).blocks;
  }

  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context);
    return Scaffold(
      backgroundColor: t.raised,
      appBar: AppBar(
        backgroundColor: t.raised,
        title: Text(p.basenameWithoutExtension(widget.path), maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: widget.actions,
      ),
      body: FutureBuilder(
        future: blocks,
        builder: (c, s) {
          if (s.hasError) return _CantOpen(path: widget.path, error: s.error!);
          if (!s.hasData) return const _Loading();
          return _Blocks(blocks: s.data!, slides: slides);
        },
      ),
    );
  }
}

class _Blocks extends StatelessWidget {
  const _Blocks({required this.blocks, required this.slides});
  final List<Map<String, Object?>> blocks;
  final bool slides;

  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context);
    // Slides: a heading before each slide after a page break.
    var slide = 1;
    final numbered = <int, int>{};
    for (var i = 0; i < blocks.length; i++) {
      if (blocks[i]['type'] == 'pagebreak') numbered[i] = ++slide;
    }
    return SelectionArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView.builder(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 40),
            itemCount: blocks.length + (slides ? 1 : 0),
            itemBuilder: (c, i) {
              if (slides && i == 0) return _SlideLabel(1);
              final b = blocks[slides ? i - 1 : i];
              final idx = slides ? i - 1 : i;
              final last = idx == blocks.length - 1;
              return Container(
                color: b['type'] == 'pagebreak' ? Colors.transparent : t.surface,
                padding: EdgeInsets.only(bottom: last ? 26 : 0),
                child: switch (b['type']) {
                  'p' => _Paragraph(b),
                  'img' => Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 8),
                      child: Image.file(File(b['path']! as String), cacheWidth: 1400, fit: BoxFit.contain, errorBuilder: (_, _, _) => const SizedBox()),
                    ),
                  'rule' => Padding(padding: const EdgeInsets.symmetric(horizontal: 22), child: Divider(color: t.line)),
                  'pagebreak' => slides ? _SlideLabel(numbered[idx] ?? 0) : const SizedBox(height: 14),
                  _ => const SizedBox(),
                },
              );
            },
          ),
        ),
      ),
    );
  }
}

class _SlideLabel extends StatelessWidget {
  const _SlideLabel(this.n);
  final int n;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 18, 4, 8),
        child: Text('Slide $n', style: manrope(13, 700, color: Tone.of(context).ink3)),
      );
}

class _Paragraph extends StatelessWidget {
  const _Paragraph(this.b);
  final Map<String, Object?> b;

  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context);
    final heading = (b['heading'] as int?) ?? 0;
    final base = switch (heading) {
      1 => manrope(24, 800, height: 1.25, tracking: -2, color: t.ink),
      2 => manrope(20, 700, height: 1.3, color: t.ink),
      3 => manrope(17, 700, height: 1.35, color: t.ink),
      _ => manrope(16, 400, height: 1.55, color: t.ink),
    };
    final runs = ((b['runs'] as List?) ?? const []).cast<Map<String, Object?>>();
    final bullet = b['bullet'] as String?;
    final indent = ((b['indent'] as int?) ?? 0).clamp(0, 6);
    final align = switch (b['align']) {
      'center' => TextAlign.center,
      'right' || 'end' => TextAlign.right,
      'both' || 'justify' => TextAlign.justify,
      _ => TextAlign.left,
    };
    final spans = [
      for (final r in runs)
        TextSpan(
          text: r['t'] as String? ?? '',
          style: TextStyle(
            fontWeight: r['b'] == true ? FontWeight.w700 : null,
            fontVariations: r['b'] == true ? const [FontVariation.weight(700)] : null,
            fontStyle: r['i'] == true ? FontStyle.italic : null,
            decoration: TextDecoration.combine([
              if (r['u'] == true) TextDecoration.underline,
              if (r['x'] == true) TextDecoration.lineThrough,
            ]),
            fontSize: heading == 0 && r['s'] is num ? ((r['s'] as num).toDouble() * 1.2).clamp(11, 34) : null,
            // Dark text colours stay readable in dark mode by falling back to ink.
            color: r['c'] is int && !t.dark ? Color(0xFF000000 | (r['c'] as int)) : null,
          ),
        ),
    ];
    final top = heading > 0 ? 18.0 : 4.0;
    return Padding(
      padding: EdgeInsets.fromLTRB(22 + indent * 18.0, top, 22, 4),
      child: bullet == null
          ? Text.rich(TextSpan(style: base, children: spans), textAlign: align)
          : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(width: 18, child: Text(bullet, style: base)),
              Expanded(child: Text.rich(TextSpan(style: base, children: spans), textAlign: align)),
            ]),
    );
  }
}

/// Excel (.xlsx) and .csv: a grid with column letters and row numbers, one sheet at a time.
class SheetViewerPage extends StatefulWidget {
  const SheetViewerPage({super.key, required this.path, required this.actions});
  final String path;
  final List<Widget> actions;
  @override
  State<SheetViewerPage> createState() => _SheetViewerPageState();
}

class _SheetViewerPageState extends State<SheetViewerPage> {
  late final Future<List<Sheet>> sheets = readSpreadsheetAsync(widget.path);
  int current = 0;

  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(p.basenameWithoutExtension(widget.path), maxLines: 1, overflow: TextOverflow.ellipsis), actions: widget.actions),
      body: FutureBuilder(
        future: sheets,
        builder: (c, s) {
          if (s.hasError) return _CantOpen(path: widget.path, error: s.error!);
          if (!s.hasData) return const _Loading();
          final all = s.data!;
          if (all.isEmpty || all.every((x) => x.rows.isEmpty)) {
            return Center(child: Text('This spreadsheet is empty.', style: Txt.lead(context)));
          }
          final sheet = all[current.clamp(0, all.length - 1)];
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (all.length > 1)
              SizedBox(
                height: 52,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
                  children: [
                    for (final (i, x) in all.indexed)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(label: Text(x.name), selected: i == current, onSelected: (_) => setState(() => current = i)),
                      ),
                  ],
                ),
              ),
            Expanded(child: _Grid(key: ValueKey(current), sheet: sheet)),
            Container(
              color: t.raised,
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
              child: SafeArea(top: false, child: Text('${sheet.rows.length} rows', style: Txt.caption(context))),
            ),
          ]);
        },
      ),
    );
  }
}

class _Grid extends StatelessWidget {
  _Grid({super.key, required this.sheet})
      : cols = sheet.rows.fold<int>(0, (m, r) => r.length > m ? r.length : m),
        widths = _widths(sheet);
  final Sheet sheet;
  final int cols;
  final List<double> widths;
  static const rowH = 40.0, numW = 48.0;

  /// Column widths from the first 300 rows: wide enough to read, never wider than 280.
  static List<double> _widths(Sheet s) {
    final n = s.rows.fold<int>(0, (m, r) => r.length > m ? r.length : m);
    final w = List<double>.filled(n, 64);
    for (final r in s.rows.take(300)) {
      for (var i = 0; i < r.length; i++) {
        final need = 20 + r[i].length * 8.0;
        if (need > w[i]) w[i] = need > 280 ? 280 : need;
      }
    }
    return w;
  }

  static String _letter(int i) {
    var n = i + 1, s = '';
    while (n > 0) {
      final m = (n - 1) % 26;
      s = String.fromCharCode(65 + m) + s;
      n = (n - m - 1) ~/ 26;
    }
    return s;
  }

  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context);
    final total = numW + widths.fold<double>(0, (a, b) => a + b);
    final cellStyle = manrope(14, 400, color: t.ink);
    final headStyle = manrope(12, 700, color: t.ink3);
    Widget cell(String text, double w, TextStyle style, {Color? bg, TextAlign align = TextAlign.left}) => Container(
          width: w,
          height: rowH,
          alignment: align == TextAlign.center ? Alignment.center : Alignment.centerLeft,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(color: bg, border: Border(right: BorderSide(color: t.line, width: .6), bottom: BorderSide(color: t.line, width: .6))),
          child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: style, textAlign: align),
        );
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: SizedBox(
        width: total,
        child: Column(children: [
          // Column letters stay put while rows scroll.
          Row(children: [
            cell('', numW, headStyle, bg: t.raised),
            for (var i = 0; i < cols; i++) cell(_letter(i), widths[i], headStyle, bg: t.raised, align: TextAlign.center),
          ]),
          Expanded(
            child: ListView.builder(
              itemExtent: rowH,
              itemCount: sheet.rows.length,
              itemBuilder: (c, r) {
                final row = sheet.rows[r];
                return Row(children: [
                  cell('${r + 1}', numW, headStyle, bg: t.raised, align: TextAlign.center),
                  for (var i = 0; i < cols; i++) cell(i < row.length ? row[i] : '', widths[i], cellStyle, bg: t.surface),
                ]);
              },
            ),
          ),
        ]),
      ),
    );
  }
}
