import 'dart:io';

import 'package:lucide_icons_flutter/lucide_icons_500.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../core/files.dart';
import 'pdf_thumb.dart';
import 'theme.dart';

IconData iconFor(FileKind k) => switch (k) {
      FileKind.pdf => LucideIcons500.fileText,
      FileKind.word => LucideIcons500.fileType,
      FileKind.sheet => LucideIcons500.sheet,
      FileKind.slides => LucideIcons500.presentation,
      FileKind.image => LucideIcons500.image,
      FileKind.text => LucideIcons500.notebookPen,
      FileKind.other => LucideIcons500.file,
    };

Color colorFor(FileKind k) => Brand.pen;

String extLabel(String path) => p.extension(path).replaceFirst('.', '').toUpperCase();

/// The rounded square that holds a line icon (Figma "Icon well").
class IconWell extends StatelessWidget {
  const IconWell(this.icon, {super.key, this.size = 42, this.tint, this.hue});
  final IconData icon;
  final double size;
  final Color? tint;

  /// A tool family's colour; overrides [tint].
  final Hue? hue;
  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context);
    final bg = hue?.tint ?? tint ?? t.raised;
    final fg = hue?.ink ?? (tint == null ? t.ink : t.pen);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(size * .3)),
      child: Icon(icon, size: (size * .52).roundToDouble(), color: fg),
    );
  }
}

/// Kept for screens built before the redesign.
class IconBadge extends StatelessWidget {
  const IconBadge(this.icon, this.color, {super.key, this.size = 44});
  final IconData icon;
  final Color color;
  final double size;
  @override
  Widget build(BuildContext context) => IconWell(icon, size: size, tint: Tone.of(context).penSoft);
}

/// A small sheet of paper: what a document looks like in a list.
class PageThumb extends StatelessWidget {
  const PageThumb({super.key, this.width = 36, this.height = 46, this.label});
  final double width, height;
  final String? label;
  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context);
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(color: t.surface, borderRadius: BorderRadius.circular(4), border: Border.all(color: t.ink3.withValues(alpha: .55))),
      padding: EdgeInsets.fromLTRB(width * .16, height * .16, width * .16, 4),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Container(height: 2, width: width * .4, color: t.ink),
        for (var i = 0; i < 3; i++) ...[SizedBox(height: height * .09), Container(height: 2, width: width * (i.isEven ? .62 : .5), color: t.ink3.withValues(alpha: .7))],
        const Spacer(),
        if (label != null) Text(label!, maxLines: 1, style: manrope(7, 800, height: 1, color: t.pen)),
      ]),
    );
  }
}

/// A file as the user sees it: photo, or a page of paper with its format.
class FileThumb extends StatelessWidget {
  const FileThumb(this.path, {super.key, this.size = 44});
  final String path;
  final double size;
  @override
  Widget build(BuildContext context) {
    final k = kindOf(path);
    final ext = p.extension(path).toLowerCase();
    if (k == FileKind.image && ext != '.heic' && ext != '.heif') {
      return Container(
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(8), border: Border.all(color: Tone.of(context).line)),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(7),
          // Top-anchored: a page image shows its heading rather than a strip from the middle.
          // White behind the picture: see-through images (signatures, cut-outs) stay visible in dark mode.
          child: ColoredBox(
            color: Colors.white,
            child: Image.file(File(path), width: size, height: size, fit: BoxFit.cover, alignment: Alignment.topCenter, cacheWidth: (size * 3).round(),
                errorBuilder: (_, _, _) => IconWell(iconFor(k), size: size)),
          ),
        ),
      );
    }
    if (k == FileKind.image || k == FileKind.other) return IconWell(iconFor(k), size: size);
    final icon = SizedBox(width: size, height: size, child: Center(child: PageThumb(width: size * .8, height: size, label: extLabel(path))));
    if (k != FileKind.pdf) return icon;
    // A PDF shows its real first page; the page icon stays while it renders, and for locked PDFs.
    return SizedBox(
      width: size,
      height: size,
      child: Center(
        child: Container(
          width: size * .8,
          height: size,
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(5), border: Border.all(color: Tone.of(context).line)),
          clipBehavior: Clip.antiAlias,
          child: PdfFirstPage(path, px: (size * 3).round(), fallback: PageThumb(width: size * .8, height: size, label: extLabel(path))),
        ),
      ),
    );
  }
}

/// File sizes read off the UI thread, kept so a row never touches the disk while it builds.
class FileSizes {
  static final Map<String, int> _known = {};
  static int? known(String path) => _known[path];
  static void put(String path, int size) => _known[path] = size;
  static void forget(String path) => _known.remove(path);
  static Future<int?> load(String path) async {
    final s = await File(path).stat();
    if (s.type == FileSystemEntityType.notFound) return null;
    return _known[path] = s.size;
  }
}

class FileRow extends StatelessWidget {
  const FileRow(this.path, {super.key, this.detail, this.trailing, this.onTap, this.leadingExtra});
  final String path;
  final String? detail;
  final Widget? trailing;
  final Widget? leadingExtra;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
          child: Row(children: [
            ?leadingExtra,
            FileThumb(path),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(p.basename(path), maxLines: 1, overflow: TextOverflow.ellipsis, style: Txt.bodyStrong(context)),
                const SizedBox(height: 2),
                _FileMeta(path: path, detail: detail),
              ]),
            ),
            trailing ?? Icon(LucideIcons500.chevronRight, size: 18, color: Tone.of(context).ink3),
          ]),
        ),
      );
}

class _FileMeta extends StatefulWidget {
  const _FileMeta({required this.path, this.detail});
  final String path;
  final String? detail;
  @override
  State<_FileMeta> createState() => _FileMetaState();
}

class _FileMetaState extends State<_FileMeta> {
  int? size;

  @override
  void initState() {
    super.initState();
    _read();
  }

  @override
  void didUpdateWidget(_FileMeta old) {
    super.didUpdateWidget(old);
    if (old.path != widget.path) _read();
  }

  void _read() {
    size = FileSizes.known(widget.path);
    if (size == null) {
      final path = widget.path;
      FileSizes.load(path).then((v) {
        if (mounted && widget.path == path && v != null) setState(() => size = v);
      });
    }
  }

  @override
  Widget build(BuildContext context) => Text(
        [?widget.detail, if (size != null) niceSize(size!)].join(' · '),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: Txt.small(context),
      );
}

/// Rows in one white card, divided by hairlines (Figma "Group").
class Grouped extends StatelessWidget {
  const Grouped({super.key, required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context);
    return Material(
      color: t.surface,
      borderRadius: BorderRadius.circular(24),
      clipBehavior: Clip.antiAlias,
      child: Column(children: [
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0) Divider(height: 1, indent: 16, endIndent: 16, color: t.line),
          children[i],
        ],
      ]),
    );
  }
}

/// The same white card as [Grouped], built lazily: only rows on screen are built and laid out.
/// Each row draws its own slice of the card, so long lists cost the same as short ones.
class GroupedSliver extends StatelessWidget {
  const GroupedSliver({super.key, required this.count, required this.builder});
  final int count;
  final IndexedWidgetBuilder builder;
  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context);
    return SliverList.builder(
      itemCount: count,
      itemBuilder: (c, i) {
        final first = i == 0, last = i == count - 1;
        final round = first || last;
        return Material(
          color: t.surface,
          borderRadius: round ? BorderRadius.vertical(top: Radius.circular(first ? 24 : 0), bottom: Radius.circular(last ? 24 : 0)) : null,
          // Only the two rounded ends need clipping; middle rows are plain rectangles.
          clipBehavior: round ? Clip.antiAlias : Clip.none,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (!first) Divider(height: 1, indent: 16, endIndent: 16, color: t.line),
            builder(c, i),
          ]),
        );
      },
    );
  }
}

/// A tool as a row: line icon, name, one line on what it does (Figma "Tool row").
class ToolRow extends StatelessWidget {
  const ToolRow({super.key, required this.icon, required this.title, this.detail, this.onTap, this.trailing, this.family});
  final IconData icon;

  /// The tool's family, for its colour.
  final String? family;
  final String title;
  final String? detail;
  final VoidCallback? onTap;
  final Widget? trailing;
  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 14, 12),
          child: Row(children: [
            IconWell(icon, hue: family == null ? null : Hue.of(context, family)),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: Txt.bodyStrong(context)),
                if (detail != null && detail!.isNotEmpty) Text(detail!, maxLines: 2, overflow: TextOverflow.ellipsis, style: Txt.small(context)),
              ]),
            ),
            trailing ?? Icon(LucideIcons500.chevronRight, size: 18, color: Tone.of(context).ink3),
          ]),
        ),
      );
}

/// A heading on the left and a quiet note or link on the right.
class SectionHead extends StatelessWidget {
  const SectionHead(this.title, {super.key, this.meta, this.onMeta});
  final String title;
  final String? meta;
  final VoidCallback? onMeta;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(2, 0, 2, 12),
        child: Row(children: [
          Expanded(child: Text(title, style: Txt.heading(context))),
          if (meta != null)
            GestureDetector(
              onTap: onMeta,
              child: Text(meta!, style: manrope(14, 600, color: onMeta == null ? Tone.of(context).ink3 : Tone.of(context).pen)),
            ),
        ]),
      );
}

/// Older call sites: a quiet label above a block.
class SectionLabel extends StatelessWidget {
  const SectionLabel(this.text, {super.key, this.padding = const EdgeInsets.fromLTRB(2, 22, 2, 10)});
  final String text;
  final EdgeInsets padding;
  @override
  Widget build(BuildContext context) => Padding(padding: padding, child: Text(text, style: Txt.heading(context)));
}

/// Page title with a plain sentence under it.
class PageTitle extends StatelessWidget {
  const PageTitle(this.title, {super.key, this.lead, this.kicker});
  final String title;
  final String? lead, kicker;
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (kicker != null) Padding(padding: const EdgeInsets.only(bottom: 4), child: Text(kicker!, style: manrope(15, 500, color: Tone.of(context).ink2))),
        Text(title, style: Txt.title(context)),
        if (lead != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(lead!, style: Txt.lead(context))),
      ]);
}

/// Choices as pills. Three or fewer short ones become a segmented control.
class Choice<T> extends StatelessWidget {
  const Choice({super.key, required this.value, required this.options, required this.onChanged});
  final T value;
  final Map<T, String> options;
  final ValueChanged<T> onChanged;
  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context);
    final short = options.length <= 3 && options.values.every((v) => v.length <= 14);
    if (short) {
      return Container(
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(color: t.raised, borderRadius: BorderRadius.circular(999)),
        child: Row(children: [
          for (final e in options.entries)
            Expanded(
              child: GestureDetector(
                onTap: () => onChanged(e.key),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOut,
                  padding: const EdgeInsets.symmetric(vertical: 11),
                  decoration: BoxDecoration(
                    color: e.key == value ? t.surface : Colors.transparent,
                    borderRadius: BorderRadius.circular(999),
                    boxShadow: e.key == value ? [BoxShadow(color: Colors.black.withValues(alpha: .08), blurRadius: 4, offset: const Offset(0, 1))] : null,
                  ),
                  alignment: Alignment.center,
                  child: Text(e.value, maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: manrope(15, e.key == value ? 700 : 600, height: 1.2, color: e.key == value ? t.ink : t.ink2)),
                ),
              ),
            ),
        ]),
      );
    }
    return Wrap(spacing: 8, runSpacing: 8, children: [
      for (final e in options.entries)
        GestureDetector(
          onTap: () => onChanged(e.key),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 9),
            decoration: BoxDecoration(
              color: e.key == value ? t.penSoft : t.surface,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: e.key == value ? t.pen : t.line),
            ),
            child: Text(e.value, style: manrope(14, e.key == value ? 700 : 600, height: 1.2, color: e.key == value ? t.pen : t.ink)),
          ),
        ),
    ]);
  }
}

/// A titled block of options. No box around it: the heading carries the grouping.
class OptionCard extends StatelessWidget {
  const OptionCard({super.key, required this.title, required this.child, this.subtitle});
  final String title;
  final String? subtitle;
  final Widget child;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 6),
        // Full width: inside a centring Column a narrow section would otherwise look indented.
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          SizedBox(width: double.infinity, child: Text(title, style: Txt.heading(context))),
          const SizedBox(height: 12),
          child,
          if (subtitle != null) ...[const SizedBox(height: 10), Text(subtitle!, style: Txt.small(context))],
        ]),
      );
}

/// A switch on a white row.
class SwitchRow extends StatelessWidget {
  const SwitchRow({super.key, required this.value, required this.onChanged, required this.title, this.subtitle});
  final bool value;
  final ValueChanged<bool> onChanged;
  final String title;
  final String? subtitle;
  @override
  Widget build(BuildContext context) => Grouped(children: [
        SwitchListTile(value: value, onChanged: onChanged, title: Text(title), subtitle: subtitle == null ? null : Text(subtitle!), contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 2)),
      ]);
}

void toast(BuildContext context, String message, {bool error = false}) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message), backgroundColor: error ? Brand.danger : null));
}

Future<String?> askPassword(BuildContext context, {required String title, String? message, String action = 'Open'}) {
  final c = TextEditingController();
  var hide = true;
  return showDialog<String>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) => AlertDialog(
        title: Text(title),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (message != null) Padding(padding: const EdgeInsets.only(bottom: 14), child: Text(message, style: Txt.lead(ctx))),
          TextField(
            controller: c,
            autofocus: true,
            obscureText: hide,
            onSubmitted: (v) => Navigator.pop(ctx, v),
            decoration: InputDecoration(
              hintText: 'Password',
              suffixIcon: IconButton(icon: Icon(hide ? LucideIcons500.eye : LucideIcons500.eyeOff, size: 20), onPressed: () => set(() => hide = !hide)),
            ),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(96, 46)), onPressed: () => Navigator.pop(ctx, c.text), child: Text(action)),
        ],
      ),
    ),
  );
}

Future<String?> askText(BuildContext context, {required String title, String initial = '', String action = 'Save', String? hint}) {
  final c = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: TextField(controller: c, autofocus: true, decoration: InputDecoration(hintText: hint), onSubmitted: (v) => Navigator.pop(ctx, v)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
        FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(96, 46)), onPressed: () => Navigator.pop(ctx, c.text), child: Text(action)),
      ],
    ),
  );
}

Future<bool> confirm(BuildContext context, String title, String message, {String action = 'Delete'}) async =>
    await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(message, style: Txt.lead(ctx)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(96, 46), backgroundColor: Brand.danger, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;

/// The back arrow every tool screen starts with.
class BackArrow extends StatelessWidget {
  const BackArrow({super.key});
  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: 'Back',
        icon: const Icon(LucideIcons500.arrowLeft, size: 24),
        onPressed: () => Navigator.of(context).maybePop(),
      );
}

/// "Page 2 of 4" with previous / next and a slider, shown above a page preview.
class PagePicker extends StatelessWidget {
  const PagePicker({super.key, required this.page, required this.count, required this.onChanged});
  final int page, count;
  final ValueChanged<int> onChanged;
  @override
  Widget build(BuildContext context) => Row(children: [
        IconButton(tooltip: 'Previous page', onPressed: page > 0 ? () => onChanged(page - 1) : null, icon: const Icon(LucideIcons500.chevronLeft)),
        Text('Page ${page + 1} of $count', style: Txt.smallStrong(context)),
        Expanded(
          child: count > 2
              ? Slider(value: page.toDouble(), max: (count - 1).toDouble(), divisions: count - 1, onChanged: (v) => onChanged(v.round()))
              : const SizedBox(),
        ),
        IconButton(tooltip: 'Next page', onPressed: page < count - 1 ? () => onChanged(page + 1) : null, icon: const Icon(LucideIcons500.chevronRight)),
      ]);
}
