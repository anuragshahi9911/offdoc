import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons_500.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../core/platform.dart';
import '../core/docx.dart';
import '../core/files.dart';
import '../core/native.dart';
import 'common.dart';
import 'pdf_thumb.dart';
import 'notes.dart';
import 'theme.dart';
import 'viewer.dart';
import '../tools/registry.dart';

enum Accept { pdf, word, sheet, slides, image, text, any, none }

bool accepts(Accept a, String path) {
  final k = kindOf(path);
  return switch (a) {
    Accept.pdf => k == FileKind.pdf,
    Accept.word => k == FileKind.word,
    Accept.sheet => k == FileKind.sheet,
    Accept.slides => k == FileKind.slides,
    Accept.image => k == FileKind.image,
    Accept.text => k == FileKind.text,
    Accept.any => true,
    Accept.none => false,
  };
}

/// One tool on the home screen.
class ToolDef {
  const ToolDef({
    required this.id,
    required this.title,
    required this.blurb,
    required this.icon,
    required this.color,
    required this.family,
    required this.accept,
    required this.create,
    this.multi = false,
    this.minFiles = 1,
    this.maxFiles,
    this.keywords = '',
    this.custom,
  });
  final String id, title, blurb, family, keywords;
  final IconData icon;
  final Color color;
  final Accept accept;
  final bool multi;
  final int minFiles;

  /// Most files the tool takes, when it has a limit (Compare takes exactly two).
  final int? maxFiles;
  final ToolJob Function() create;

  /// A tool with its own screen instead of the standard file-in, file-out page.
  final Widget Function(List<String> files)? custom;
}

class JobContext {
  JobContext(this.passwords, this._progress);
  final Map<String, String> passwords;
  final void Function(String message, double? fraction) _progress;
  void progress(String message, [double? fraction]) => _progress(message, fraction);
  String? password(String path) => passwords[path];
}

class JobResult {
  JobResult({this.files = const [], this.text, this.textTitle, this.before = const {}, this.message, this.custom});

  /// A tool's own result screen (compare, palette, photo details…).
  final WidgetBuilder? custom;
  final List<String> files;
  final String? text;
  final String? textTitle;

  /// Output path -> size of what it was made from, to show what was saved.
  final Map<String, int> before;
  final String? message;

  /// Output path -> its size, read off the UI thread before the result screen opens.
  final Map<String, int> after = {};
}

/// The work behind a standard tool page. Options live here, the page renders them.
abstract class ToolJob extends ChangeNotifier {
  String get action;
  bool get reorderable => false;
  Widget? options(BuildContext context, List<String> files) => null;
  String? check(List<String> files) => null;
  Future<JobResult> run(JobContext ctx, List<String> files);
  void update(VoidCallback f) {
    f();
    notifyListeners();
  }
}

String familyOf(Accept a) => switch (a) {
      Accept.pdf => 'PDF',
      Accept.word => 'Word',
      Accept.sheet => 'spreadsheet',
      Accept.slides => 'PowerPoint',
      Accept.image => 'image',
      Accept.text => 'text',
      _ => '',
    };

/// Picks files for a tool, in the right way for what it accepts.
Future<List<String>> pickFor(BuildContext context, Accept accept, {bool photos = false}) async {
  try {
    return switch (accept) {
      Accept.pdf => await pickFiles(extensions: ['pdf']),
      Accept.word => await pickFiles(extensions: ['docx', 'doc']),
      Accept.sheet => await pickFiles(extensions: ['xlsx', 'csv']),
      Accept.slides => await pickFiles(extensions: ['pptx']),
      Accept.image => photos ? await pickFiles(type: FileType.image) : await pickFiles(extensions: ['jpg', 'jpeg', 'png', 'heic', 'heif', 'webp', 'gif', 'bmp', 'tif', 'tiff']),
      Accept.text => await pickFiles(extensions: ['txt', 'md', 'csv']),
      _ => await pickFiles(),
    };
  } catch (e) {
    if (context.mounted) toast(context, 'Couldn\'t open the picker: $e', error: true);
    return const [];
  }
}

class FileToolPage extends StatefulWidget {
  const FileToolPage({super.key, required this.tool, this.initial = const []});
  final ToolDef tool;
  final List<String> initial;
  @override
  State<FileToolPage> createState() => _FileToolPageState();
}

class _FileToolPageState extends State<FileToolPage> {
  late final ToolJob job = widget.tool.create();
  final files = <String>[];
  final passwords = <String, String>{};
  final details = <String, String>{};
  bool busy = false;
  String status = '';
  double? fraction;

  ToolDef get tool => widget.tool;

  @override
  void initState() {
    super.initState();
    job.addListener(_changed);
    WidgetsBinding.instance.addPostFrameCallback((_) => _add(widget.initial));
  }

  void _changed() => setState(() {});

  @override
  void dispose() {
    job.removeListener(_changed);
    job.dispose();
    super.dispose();
  }

  Future<void> _add(List<String> paths) async {
    final ok = paths.where((f) => accepts(tool.accept, f)).toList();
    if (ok.length < paths.length && mounted) {
      toast(context, '${paths.length - ok.length} file(s) skipped: this tool takes ${familyOf(tool.accept)} files.');
    }
    if (ok.isEmpty) return;
    setState(() {
      if (!tool.multi) files.clear();
      files.addAll(ok.where((f) => !files.contains(f)));
      if (!tool.multi && files.length > 1) files.removeRange(1, files.length);
    });
    for (final f in ok) {
      if (kindOf(f) == FileKind.pdf) await _checkPdf(f);
    }
    // Tools like "Organize" need to know the file changed.
    job.update(() {});
  }

  Future<void> _checkPdf(String f) async {
    try {
      var info = await Native.instance.info(f, password: passwords[f]);
      while (info.locked) {
        if (!mounted) return;
        final pw = await askPassword(context,
            title: 'Password needed', message: '"${p.basename(f)}" is locked. Type its password to use it.');
        if (pw == null) {
          setState(() => files.remove(f));
          return;
        }
        info = await Native.instance.info(f, password: pw);
        if (info.locked) {
          if (mounted) toast(context, 'That password didn\'t open it. Try again.', error: true);
        } else {
          passwords[f] = pw;
        }
      }
      if (mounted) setState(() => details[f] = '${info.pages} page${info.pages == 1 ? '' : 's'}${info.encrypted ? '  ·  locked' : ''}');
    } on JobFailure catch (e) {
      if (mounted) {
        toast(context, '${p.basename(f)}: ${e.message}', error: true);
        setState(() => files.remove(f));
      }
    }
  }

  Future<void> _pick({bool photos = false}) async => _add(await pickFor(context, tool.accept, photos: photos));

  Future<void> _run() async {
    HapticFeedback.lightImpact();
    final sw = Stopwatch()..start();
    setState(() {
      busy = true;
      status = 'Working…';
      fraction = null;
    });
    try {
      final r = await job.run(JobContext(passwords, (m, f) {
        if (mounted) {
          setState(() {
            status = m;
            fraction = f;
          });
        }
      }), List.of(files));
      sw.stop();
      final sizes = await Future.wait(r.files.map(FileSizes.load));
      for (var i = 0; i < r.files.length; i++) {
        if (sizes[i] != null) r.after[r.files[i]] = sizes[i]!;
      }
      if (!mounted) return;
      HapticFeedback.mediumImpact();
      if (r.custom != null) {
        await Navigator.of(context).push(MaterialPageRoute(builder: r.custom!));
      } else if (r.text != null) {
        await Navigator.of(context).push(MaterialPageRoute(builder: (_) => TextResultPage(title: r.textTitle ?? tool.title, text: r.text!, sourceName: files.isEmpty ? 'Text' : baseName(files.first))));
      } else {
        await Navigator.of(context).push(MaterialPageRoute(builder: (_) => ResultPage(tool: tool, result: r, elapsed: sw.elapsed)));
      }
    } on JobFailure catch (e) {
      if (mounted) toast(context, e.message, error: true);
    } on DocxError catch (e) {
      if (mounted) toast(context, e.message, error: true);
    } catch (e) {
      if (mounted) toast(context, 'That didn\'t work: $e', error: true);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context);
    final problem = files.length < tool.minFiles
        ? (tool.minFiles > 1 ? 'Add at least ${tool.minFiles} files.' : null)
        : job.check(files);
    final options = files.isEmpty ? null : job.options(context, files);
    final empty = files.isEmpty && tool.accept != Accept.none;
    return Scaffold(
      appBar: AppBar(leading: const BackArrow(), automaticallyImplyLeading: false),
      body: empty
          ? _Empty(tool: tool, onPick: _pick)
          : ListView(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 28),
              children: [
                PageTitle(tool.title, lead: tool.blurb),
                if (tool.accept != Accept.none) ...[
                  const SizedBox(height: 22),
                  Material(
                    color: t.surface,
                    borderRadius: BorderRadius.circular(24),
                    clipBehavior: Clip.antiAlias,
                    child: Column(children: [
                      if (job.reorderable && files.length > 1)
                        ReorderableListView(
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          buildDefaultDragHandles: false,
                          onReorderItem: (a, b) => setState(() => files.insert(b, files.removeAt(a))),
                          children: [
                            for (var i = 0; i < files.length; i++)
                              Material(
                                key: ValueKey(files[i]),
                                color: t.surface,
                                child: FileRow(files[i],
                                    detail: details[files[i]],
                                    leadingExtra: ReorderableDragStartListener(
                                      index: i,
                                      child: Padding(padding: const EdgeInsets.only(right: 10), child: Icon(LucideIcons500.gripVertical, size: 20, color: t.ink3)),
                                    ),
                                    trailing: _remove(files[i])),
                              ),
                          ],
                        )
                      else
                        for (final (i, f) in files.indexed) ...[
                          if (i > 0) Divider(height: 1, indent: 16, endIndent: 16, color: t.line),
                          FileRow(f, detail: details[f], trailing: _remove(f), onTap: () => openViewer(context, f)),
                        ],
                      if (tool.multi && (tool.maxFiles == null || files.length < tool.maxFiles!)) ...[
                        Divider(height: 1, color: t.line),
                        _AddRow(label: 'Add more ${familyOf(tool.accept)} files', icon: LucideIcons500.plus, onTap: busy ? null : () => _pick()),
                        if (tool.accept == Accept.image) ...[
                          Divider(height: 1, indent: 16, endIndent: 16, color: t.line),
                          _AddRow(label: 'Add from Photos', icon: LucideIcons500.images, onTap: busy ? null : () => _pick(photos: true)),
                        ],
                      ],
                    ]),
                  ),
                  if (job.reorderable && files.length > 1)
                    Padding(padding: const EdgeInsets.only(top: 10, left: 4), child: Text('Hold and drag to change the order.', style: Txt.caption(context))),
                ],
                if (options != null) ...[const SizedBox(height: 22), options],
              ],
            ),
      bottomNavigationBar: empty
          ? null
          : SafeArea(
              minimum: const EdgeInsets.fromLTRB(24, 10, 24, 14),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                if (busy)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Column(children: [
                      LinearProgressIndicator(value: fraction, minHeight: 6, borderRadius: BorderRadius.circular(3)),
                      const SizedBox(height: 8),
                      Text(status, style: Txt.small(context)),
                    ]),
                  )
                else if (problem != null)
                  Padding(padding: const EdgeInsets.only(bottom: 10), child: Text(problem, style: Txt.small(context), textAlign: TextAlign.center)),
                FilledButton(
                  onPressed: busy || problem != null ? null : _run,
                  child: busy
                      ? SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: t.onPen))
                      : Text(job.action),
                ),
              ]),
            ),
    );
  }

  Widget _remove(String f) => IconButton(
        tooltip: 'Remove',
        icon: Icon(LucideIcons500.x, size: 20, color: Tone.of(context).ink3),
        onPressed: busy ? null : () => setState(() => files.remove(f)),
      );
}

class _AddRow extends StatelessWidget {
  const _AddRow({required this.label, required this.icon, this.onTap});
  final String label;
  final IconData icon;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
          child: Row(children: [
            Icon(icon, size: 20, color: Tone.of(context).pen),
            const SizedBox(width: 12),
            Text(label, style: manrope(15, 600, color: Tone.of(context).pen)),
          ]),
        ),
      );
}

/// Before any file is chosen: one sheet of paper asking for one.
class _Empty extends StatelessWidget {
  const _Empty({required this.tool, required this.onPick});
  final ToolDef tool;
  final Future<void> Function({bool photos}) onPick;
  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context);
    final kind = familyOf(tool.accept);
    return ListView(padding: const EdgeInsets.fromLTRB(24, 0, 24, 28), children: [
      PageTitle(tool.title, lead: tool.blurb),
      const SizedBox(height: 26),
      PaperSheet(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          IconWell(tool.icon, size: 48, hue: Hue.of(context, tool.family)),
          const SizedBox(height: 14),
          Text(tool.multi ? 'Choose your $kind files' : 'Choose ${RegExp('^[aeiouAEIOU]').hasMatch(kind) ? 'an' : 'a'} $kind file', style: manrope(22, 800, height: 1.2, tracking: -2, color: t.ink)),
          const SizedBox(height: 6),
          Text(tool.multi ? 'Or share them to OffDoc from any app.' : 'Or share it to OffDoc from any app.', style: Txt.small(context)),
          const SizedBox(height: 18),
          if (tool.accept == Accept.image)
            Row(children: [
              Expanded(child: FilledButton(onPressed: () => onPick(photos: true), child: const Text('Photos'))),
              const SizedBox(width: 10),
              Expanded(child: SoftButton(label: 'Files', onPressed: () => onPick())),
            ])
          else
            FilledButton(onPressed: () => onPick(), child: const Text('Choose files')),
        ]),
      ),
    ]);
  }
}

/// A sheet of paper with a folded corner and a stack behind it: OffDoc's signature shape.
class PaperSheet extends StatelessWidget {
  const PaperSheet({super.key, required this.child, this.stack = true});
  final Widget child;
  final bool stack;
  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context);
    final under1 = t.dark ? const Color(0xFF20272A) : const Color(0xFFECE6DD);
    final under2 = t.dark ? const Color(0xFF1B2124) : const Color(0xFFE4DDD2);
    return Padding(
      padding: EdgeInsets.only(bottom: stack ? 16 : 0),
      child: Stack(clipBehavior: Clip.none, children: [
        if (stack) ...[
          Positioned.fill(top: 22, bottom: -14, left: 12, right: 8, child: Transform.rotate(angle: .04, child: DecoratedBox(decoration: BoxDecoration(color: under2, borderRadius: BorderRadius.circular(22))))),
          Positioned.fill(top: 12, bottom: -8, left: 4, right: 2, child: Transform.rotate(angle: -.028, child: DecoratedBox(decoration: BoxDecoration(color: under1, borderRadius: BorderRadius.circular(22))))),
        ],
        ClipPath(
          clipper: const _FoldClipper(34),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.all(22),
            decoration: BoxDecoration(color: t.surface, borderRadius: BorderRadius.circular(22)),
            child: child,
          ),
        ),
        Positioned(top: 0, right: 0, child: CustomPaint(size: const Size(34, 34), painter: _FoldPainter(t.raised))),
      ]),
    );
  }
}

class _FoldClipper extends CustomClipper<Path> {
  const _FoldClipper(this.fold);
  final double fold;
  @override
  Path getClip(Size s) => Path()
    ..moveTo(0, 0)
    ..lineTo(s.width - fold, 0)
    ..lineTo(s.width, fold)
    ..lineTo(s.width, s.height)
    ..lineTo(0, s.height)
    ..close();
  @override
  bool shouldReclip(_FoldClipper old) => old.fold != fold;
}

class _FoldPainter extends CustomPainter {
  _FoldPainter(this.color);
  final Color color;
  @override
  void paint(Canvas c, Size s) {
    final path = Path()
      ..moveTo(0, 0)
      ..lineTo(s.width, s.height)
      ..lineTo(10, s.height)
      ..quadraticBezierTo(0, s.height, 0, s.height - 10)
      ..close();
    c.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_FoldPainter old) => old.color != color;
}

/// The secondary pill (Figma "Button/Soft").
class SoftButton extends StatelessWidget {
  const SoftButton({super.key, required this.label, this.onPressed, this.icon});
  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context);
    final style = FilledButton.styleFrom(backgroundColor: t.penSoft, foregroundColor: t.pen);
    return icon == null
        ? FilledButton(style: style, onPressed: onPressed, child: Text(label))
        : FilledButton.icon(style: style, onPressed: onPressed, icon: Icon(icon, size: 20), label: Text(label));
  }
}

/// What a tool made: the outcome first, then the files, then where to go next.
class ResultPage extends StatelessWidget {
  const ResultPage({super.key, required this.tool, required this.result, required this.elapsed});
  final ToolDef tool;
  final JobResult result;
  final Duration elapsed;

  (String, String?) _headline() {
    final files = result.files;
    if (result.before.isNotEmpty) {
      final before = result.before.values.fold<int>(0, (a, b) => a + b);
      final after = files.fold<int>(0, (a, f) => a + (result.after[f] ?? 0));
      if (after < before && before > 0) return ('${((1 - after / before) * 100).round()}% smaller', '${niceSize(before)}  →  ${niceSize(after)}');
      return ('Already small', '${niceSize(after)}. Not much left to save.');
    }
    if (files.length == 1) return ('Ready', p.basename(files.first));
    return ('${files.length} files ready', null);
  }

  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context);
    final files = result.files;
    final ms = elapsed.inMilliseconds;
    final took = ms == 0 ? 'Made on this ${Host.device}' : 'Made on this ${Host.device} in ${ms < 1000 ? '$ms ms' : '${(ms / 1000).toStringAsFixed(1)} s'}';
    final (headline, sub) = _headline();
    final next = files.length == 1 ? toolsFor(files).where((x) => x.id != tool.id).take(3).toList() : <ToolDef>[];
    return Scaffold(
      appBar: AppBar(
        leading: const BackArrow(),
        automaticallyImplyLeading: false,
        actions: [TextButton(onPressed: () => Navigator.of(context).popUntil((r) => r.isFirst), child: const Text('Done')), const SizedBox(width: 8)],
      ),
      body: ListView(padding: const EdgeInsets.fromLTRB(24, 0, 24, 32), children: [
        Container(
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(color: Brand.pen, borderRadius: BorderRadius.circular(28)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(took, style: manrope(14, 500, color: Colors.white.withValues(alpha: .75))),
            const SizedBox(height: 8),
            _Highlighted(headline),
            if (sub != null) ...[const SizedBox(height: 6), Text(sub, maxLines: 2, overflow: TextOverflow.ellipsis, style: manrope(17, 600, color: Colors.white))],
            const SizedBox(height: 18),
            // Seeing the result comes first; sharing and saving follow.
            Row(children: [
              Expanded(
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: Brand.pen),
                  onPressed: () => openViewer(context, files.first),
                  icon: const Icon(LucideIcons500.eye, size: 18),
                  label: Text(files.length == 1 ? 'Open' : 'Open first'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(backgroundColor: Colors.white.withValues(alpha: .14), foregroundColor: Colors.white),
                  onPressed: () => shareFiles(files),
                  icon: const Icon(LucideIcons500.share, size: 18),
                  label: Text(files.length == 1 ? 'Share' : 'Share all'),
                ),
              ),
            ]),
            // Not right yet? Go back to the tool: its files, settings and marks are still there.
            // Wraps onto two lines on narrow phones or with large text.
            SizedBox(width: double.infinity, child: Wrap(alignment: WrapAlignment.spaceEvenly, children: [
              if (files.length == 1)
                TextButton.icon(
                  style: TextButton.styleFrom(foregroundColor: Colors.white),
                  onPressed: () => _act(context, 'save', files.first),
                  icon: const Icon(LucideIcons500.download, size: 18),
                  label: const Text('Save'),
                ),
              TextButton.icon(
                style: TextButton.styleFrom(foregroundColor: Colors.white),
                onPressed: () => Navigator.of(context).maybePop(),
                icon: const Icon(LucideIcons500.pencil, size: 18),
                label: const Text('Edit again'),
              ),
            ])),
          ]),
        ),
        if (files.isNotEmpty && const {FileKind.pdf, FileKind.image}.contains(kindOf(files.first))) ...[
          const SizedBox(height: 16),
          _OutputPreview(files.first, more: files.length - 1),
        ],
        if (result.message != null) ...[
          const SizedBox(height: 14),
          Text(result.message!, style: Txt.lead(context)),
        ],
        const SizedBox(height: 22),
        Grouped(children: [
          for (final f in files)
            FileRow(
              f,
              onTap: () => openViewer(context, f),
              trailing: PopupMenuButton<String>(
                icon: Icon(LucideIcons500.ellipsis, size: 20, color: t.ink3),
                onSelected: (v) => _act(context, v, f),
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'open', child: Text('Open')),
                  PopupMenuItem(value: 'share', child: Text('Share')),
                  PopupMenuItem(value: 'save', child: Text('Save to…')),
                  PopupMenuItem(value: 'other', child: Text('Open in another app')),
                ],
              ),
            ),
        ]),
        if (next.isNotEmpty) ...[
          const SizedBox(height: 26),
          const SectionHead('Keep going with this file'),
          Grouped(children: [
            for (final x in next) ToolRow(icon: x.icon, family: x.family, title: x.title, detail: x.blurb, onTap: () => openTool(context, x, files)),
          ]),
        ],
      ]),
    );
  }

  static Future<void> _act(BuildContext context, String v, String f) async {
    switch (v) {
      case 'open':
        await openViewer(context, f);
      case 'share':
        await shareFiles([f]);
      case 'save':
        try {
          if (await saveCopy(f) && context.mounted) toast(context, 'Saved.');
        } catch (e) {
          if (context.mounted) toast(context, 'Couldn\'t save: $e', error: true);
        }
      case 'other':
        await openFile(f);
    }
  }
}

/// The result, underlined with a highlighter stroke.
class _Highlighted extends StatelessWidget {
  const _Highlighted(this.text);
  final String text;
  @override
  Widget build(BuildContext context) {
    final style = Txt.result(context);
    final first = text.split(' ').first;
    final tp = TextPainter(text: TextSpan(text: first, style: style), textDirection: TextDirection.ltr)..layout();
    return Stack(clipBehavior: Clip.none, children: [
      Positioned(left: -4, top: tp.height * .7, child: Container(width: tp.width + 8, height: tp.height * .2, decoration: BoxDecoration(color: Brand.marker.withValues(alpha: .92), borderRadius: BorderRadius.circular(3)))),
      Text(text, style: style),
    ]);
  }
}

/// Text that came out of a PDF, a photo or a Word file: copy it, keep it as a note or save it.
class TextResultPage extends StatefulWidget {
  const TextResultPage({super.key, required this.title, required this.text, required this.sourceName});
  final String title, text, sourceName;
  @override
  State<TextResultPage> createState() => _TextResultPageState();
}

class _TextResultPageState extends State<TextResultPage> {
  late final c = TextEditingController(text: widget.text.trim());

  Future<void> _save(String ext) async {
    final dir = await Store.scratch();
    final path = p.join(dir.path, '${widget.sourceName}.$ext');
    if (ext == 'docx') {
      await writeDocx(path, c.text);
    } else if (ext == 'pdf') {
      await Native.instance.richToPdf(textToBlocks(c.text), path);
    } else {
      await File(path).writeAsString(c.text);
    }
    final kept = await Store.keep(path);
    if (mounted) {
      await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => ResultPage(
          tool: ToolDef(id: 'text', title: 'Text', blurb: '', icon: LucideIcons500.fileText, color: Brand.pen, family: '', accept: Accept.none, create: () => throw UnimplementedError()),
          result: JobResult(files: [kept]),
          elapsed: Duration.zero,
        ),
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context);
    final empty = widget.text.trim().isEmpty;
    final words = RegExp(r'[\p{L}\p{M}\p{N}]+', unicode: true).allMatches(widget.text).length; // bullets and symbols aren't words
    return Scaffold(
      appBar: AppBar(leading: const BackArrow(), automaticallyImplyLeading: false, actions: [
        if (!empty)
          IconButton(
            tooltip: 'Copy',
            icon: const Icon(LucideIcons500.copy, size: 22),
            onPressed: () {
              Clipboard.setData(ClipboardData(text: c.text));
              toast(context, 'Copied.');
            },
          ),
        const SizedBox(width: 8),
      ]),
      body: Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          PageTitle(widget.title, lead: empty ? 'No text found. If this is a scan or a photo, try Image to text.' : '$words ${words == 1 ? 'word' : 'words'}. Edit before you save, if you like.'),
          const SizedBox(height: 18),
          if (!empty)
            Expanded(
              child: Container(
                decoration: BoxDecoration(color: t.surface, borderRadius: BorderRadius.circular(24)),
                padding: const EdgeInsets.fromLTRB(18, 6, 18, 6),
                child: TextField(
                  controller: c,
                  maxLines: null,
                  expands: true,
                  textAlignVertical: TextAlignVertical.top,
                  style: manrope(16, 400, height: 1.55, color: t.ink),
                  decoration: const InputDecoration(border: InputBorder.none, enabledBorder: InputBorder.none, focusedBorder: InputBorder.none, filled: false),
                ),
              ),
            ),
        ]),
      ),
      bottomNavigationBar: empty
          ? null
          : SafeArea(
              minimum: const EdgeInsets.fromLTRB(24, 10, 24, 14),
              child: Row(children: [
                Expanded(
                  child: SoftButton(
                    label: 'Save as note',
                    onPressed: () async {
                      await NotesStore.instance.create(title: widget.sourceName, body: c.text);
                      if (context.mounted) toast(context, 'Saved to Notes.');
                    },
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: PopupMenuButton<String>(
                    onSelected: _save,
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: 'docx', child: Text('Word document (.docx)')),
                      PopupMenuItem(value: 'pdf', child: Text('PDF')),
                      PopupMenuItem(value: 'txt', child: Text('Text file (.txt)')),
                    ],
                    child: IgnorePointer(child: FilledButton(onPressed: () {}, child: const Text('Save as…'))),
                  ),
                ),
              ]),
            ),
    );
  }
}

/// The result itself, big enough to check at a glance: a PDF's first page or the picture. Tap to open it.
class _OutputPreview extends StatelessWidget {
  const _OutputPreview(this.path, {this.more = 0});
  final String path;
  final int more;
  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context);
    final pdf = kindOf(path) == FileKind.pdf;
    return Semantics(
      button: true,
      label: 'Preview of ${p.basename(path)}. Tap to open.',
      child: InkWell(
        onTap: () => openViewer(context, path),
        borderRadius: BorderRadius.circular(20),
        child: Container(
          height: 300,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(color: t.surface, borderRadius: BorderRadius.circular(20), border: Border.all(color: t.line)),
          child: Stack(children: [
            Positioned.fill(
              child: Center(
                child: DecoratedBox(
                  decoration: BoxDecoration(boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .12), blurRadius: 10)]),
                  child: pdf
                      ? PdfFirstPage(path,
                          px: 900,
                          fit: BoxFit.contain,
                          alignment: Alignment.center,
                          fallback: const SizedBox(width: 40, height: 40, child: CircularProgressIndicator(strokeWidth: 2.4)),
                          locked: Column(mainAxisSize: MainAxisSize.min, children: [
                            Icon(LucideIcons500.lock, size: 40, color: t.ink2),
                            const SizedBox(height: 10),
                            Text('Protected with a password.\nTap to open.', textAlign: TextAlign.center, style: TextStyle(color: t.ink2, fontWeight: FontWeight.w600)),
                          ]))
                      : Image.file(File(path), fit: BoxFit.contain, cacheWidth: 900, errorBuilder: (_, _, _) => const SizedBox()),
                ),
              ),
            ),
            Positioned(
              right: 0,
              bottom: 0,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                decoration: BoxDecoration(color: Colors.black.withValues(alpha: .7), borderRadius: BorderRadius.circular(20)),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(LucideIcons500.maximize2, size: 15, color: Colors.white),
                  const SizedBox(width: 6),
                  Text(more > 0 ? 'Tap to open · +$more more' : 'Tap to open', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 13)),
                ]),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}
