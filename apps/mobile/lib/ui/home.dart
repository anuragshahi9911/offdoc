import 'dart:async';
import 'dart:io';

import 'package:lucide_icons_flutter/lucide_icons_500.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';

import '../core/files.dart';
import '../core/settings.dart';
import '../core/native.dart';
import '../core/platform.dart';
import '../tools/registry.dart';
import '../core/folders.dart';
import 'common.dart';
import 'desktop.dart';
import 'folder_page.dart';
import 'more_apps.dart';
import 'notes.dart';
import 'theme.dart';
import 'tool_page.dart';
import 'viewer.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});
  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> with WidgetsBindingObserver {
  int tab = 0;
  StreamSubscription<void>? _sub;
  final _filesKey = GlobalKey<_FilesPageState>();
  bool _showing = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _sub = Native.instance.inboxChanged.listen((_) => _takeInbox());
    WidgetsBinding.instance.addPostFrameCallback((_) => _takeInbox());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) {
      _takeInbox();
      _filesKey.currentState?.refresh();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _sub?.cancel();
    super.dispose();
  }

  /// Files shared to OffDoc: show them and the tools that fit.
  Future<void> _takeInbox() async {
    if (_showing) return;
    final (:files, :view) = await Native.instance.takeInbox();
    if (files.isEmpty || !mounted) return;
    _showing = true;
    Navigator.of(context).popUntil((r) => r.isFirst);
    if (view) {
      // Opened with OffDoc as the viewer: show the file itself; tools are one tap away.
      await openViewer(context, files.first);
    } else {
      await showInbox(context, files, from: 'Shared with OffDoc');
    }
    _showing = false;
    _filesKey.currentState?.refresh();
  }

  void _go(int i) {
    setState(() => tab = i);
    if (i == 2) _filesKey.currentState?.refresh();
  }

  @override
  Widget build(BuildContext context) {
    final pages = IndexedStack(index: tab, children: [
      const ToolsPage(),
      const NotesPage(),
      FilesPage(key: _filesKey),
    ]);
    // Wide windows (desktop, tablets): tabs on the side, content in a readable column.
    if (MediaQuery.sizeOf(context).width >= 760) {
      return Scaffold(
        body: Row(children: [
          _SideTabs(index: tab, onTap: _go),
          Expanded(child: Align(alignment: Alignment.topCenter, child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: readableWidth), child: pages))),
        ]),
      );
    }
    return Scaffold(body: pages, bottomNavigationBar: _TabBar(index: tab, onTap: _go));
  }
}

const _tabs = [(LucideIcons500.house, 'Tools'), (LucideIcons500.notebookPen, 'Notes'), (LucideIcons500.folder, 'Files')];

/// The tab bar turned on its side for wide windows: same icons, labels and colours.
class _SideTabs extends StatelessWidget {
  const _SideTabs({required this.index, required this.onTap});
  final int index;
  final ValueChanged<int> onTap;
  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(color: t.surface, border: Border(right: BorderSide(color: t.line))),
      child: SafeArea(
        right: false,
        child: SizedBox(
          width: 96,
          child: Column(children: [
            const SizedBox(height: 18),
            for (final (i, (icon, label)) in _tabs.indexed)
              Semantics(
                selected: i == index,
                button: true,
                label: label,
                child: InkResponse(
                  onTap: () => onTap(i),
                  radius: 40,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Icon(icon, size: 23, color: i == index ? t.pen : t.ink3),
                      const SizedBox(height: 4),
                      Text(label, style: manrope(13, i == index ? 700 : 500, height: 1.1, color: i == index ? t.pen : t.ink3)),
                    ]),
                  ),
                ),
              ),
          ]),
        ),
      ),
    );
  }
}

/// Figma "Tab bar": white, a hairline on top, line icons, the active label bold in ink blue.
class _TabBar extends StatelessWidget {
  const _TabBar({required this.index, required this.onTap});
  final int index;
  final ValueChanged<int> onTap;
  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context);
    const items = _tabs;
    return DecoratedBox(
      decoration: BoxDecoration(color: t.surface, border: Border(top: BorderSide(color: t.line))),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 4),
          child: Row(children: [
            for (final (i, (icon, label)) in items.indexed)
              Expanded(
                child: Semantics(
                  selected: i == index,
                  button: true,
                  label: label,
                  child: InkResponse(
                    onTap: () => onTap(i),
                    radius: 36,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        Icon(icon, size: 23, color: i == index ? t.pen : t.ink3),
                        const SizedBox(height: 4),
                        Text(label, style: manrope(13, i == index ? 700 : 500, height: 1.1, color: i == index ? t.pen : t.ink3)),
                      ]),
                    ),
                  ),
                ),
              ),
          ]),
        ),
      ),
    );
  }
}

String _greeting() {
  final h = DateTime.now().hour;
  if (h < 5) return 'Up late';
  if (h < 12) return 'Good morning';
  if (h < 17) return 'Good afternoon';
  return 'Good evening';
}

const _usedMost = ['compress', 'unlock', 'merge', 'formphoto', 'sign', 'imgcompress'];

class ToolsPage extends StatefulWidget {
  const ToolsPage({super.key});
  @override
  State<ToolsPage> createState() => _ToolsPageState();
}

class _ToolsPageState extends State<ToolsPage> {
  final search = TextEditingController();
  final focus = FocusNode();
  String query = '';

  Future<void> _choose() async {
    final files = await pickFor(context, Accept.any);
    if (files.isNotEmpty && mounted) await showInbox(context, files, from: 'Your files');
  }

  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context);
    final q = query.trim().toLowerCase();
    final found = q.isEmpty ? const <ToolDef>[] : [for (final x in tools) if (_haystack[x.id]!.contains(q)) x];
    Widget box(Widget w) => SliverToBoxAdapter(child: w);
    Widget rows(List<ToolDef> xs) => GroupedSliver(count: xs.length, builder: (c, i) => _row(c, xs[i]));
    return SafeArea(
      bottom: false,
      child: GestureDetector(
        onTap: () => focus.unfocus(),
        behavior: HitTestBehavior.translucent,
        child: CustomScrollView(slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(24, 12, 24, 32),
            sliver: SliverMainAxisGroup(slivers: [
              box(Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
                Expanded(child: PageTitle('Your files, offline.', kicker: _greeting())),
                const SizedBox(width: 12),
                // The app's logo, also the way to About (privacy, version, support).
                Semantics(
                  button: true,
                  label: 'About OffDoc',
                  child: InkWell(
                    onTap: () => showAbout(context),
                    borderRadius: BorderRadius.circular(13),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(13),
                      child: Image.asset('assets/logo.png', width: 46, height: 46, cacheWidth: 138, filterQuality: FilterQuality.medium),
                    ),
                  ),
                ),
              ]),
              const SizedBox(height: 22),
              if (q.isEmpty) ...[
                PaperSheet(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    IconWell(LucideIcons500.fileUp, size: 44, tint: t.penSoft),
                    const SizedBox(height: 14),
                    Text('Open a file', style: manrope(24, 800, height: 1.15, tracking: -3, color: t.ink)),
                    const SizedBox(height: 6),
                    Text('PDF, Word, Excel, slides or photos. See everything you can do with it, here on your ${Host.device}.', style: Txt.small(context).copyWith(fontSize: 15)),
                    const SizedBox(height: 18),
                    Row(children: [
                      Expanded(child: FilledButton(onPressed: _choose, child: const Text('Choose files'))),
                      if (maybeTool('scan') case final scan?) ...[
                        const SizedBox(width: 10),
                        Expanded(child: SoftButton(label: 'Scan paper', onPressed: () => openTool(context, scan))),
                      ],
                    ]),
                    if (Host.isDesktop) ...[
                      const SizedBox(height: 10),
                      Text('Or drop files on this window.', style: Txt.small(context)),
                    ],
                  ]),
                ),
                const SizedBox(height: 22),
              ],
              TextField(
                controller: search,
                focusNode: focus,
                onChanged: (v) => setState(() => query = v),
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  hintText: 'Search ${tools.length} tools',
                  prefixIcon: Icon(LucideIcons500.search, size: 20, color: t.ink3),
                  suffixIcon: q.isEmpty
                      ? null
                      : IconButton(
                          icon: Icon(LucideIcons500.x, size: 18, color: t.ink3),
                          onPressed: () => setState(() {
                            search.clear();
                            query = '';
                          }),
                        ),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(999), borderSide: BorderSide(color: t.line)),
                  enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(999), borderSide: BorderSide(color: t.line)),
                  focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(999), borderSide: BorderSide(color: t.pen, width: 1.6)),
                ),
              ),
              ])),
              box(const SizedBox(height: 26)),
              if (q.isNotEmpty) ...[
                box(SectionHead(found.isEmpty ? 'No tool matches "$query"' : '${found.length} match${found.length == 1 ? '' : 'es'}')),
                if (found.isNotEmpty) rows(found),
              ] else ...[
                box(const SectionHead('Used most')),
                rows(_used),
                for (final fam in families) ...[
                  box(const SizedBox(height: 28)),
                  box(SectionHead(fam, meta: '${_familySize[fam]} tools')),
                  rows(_byFamily[fam]!),
                ],
                box(const SizedBox(height: 36)),
                box(const MoreFromSlothtech()),
              ],
            ]),
          ),
        ]),
      ),
    );
  }

  // Worked out once: what each section lists, and the lowercase text search looks through.
  static final _used = [for (final id in _usedMost) ?maybeTool(id)];
  static final _byFamily = {for (final f in families) f: [for (final x in tools) if (x.family == f && !_usedMost.contains(x.id)) x]};
  static final _familySize = {for (final f in families) f: tools.where((x) => x.family == f).length};
  static final _haystack = {for (final x in tools) x.id: '${x.title} ${x.blurb} ${x.keywords} ${x.family}'.toLowerCase()};

  Widget _row(BuildContext context, ToolDef x) => ToolRow(icon: x.icon, family: x.family, title: x.title, detail: x.blurb, onTap: () => openTool(context, x));
}

/// Files that came in (shared, or chosen on the home screen), with the tools that fit them.
Future<void> showInbox(BuildContext context, List<String> files, {String? from}) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => InboxSheet(files: files, from: from),
    );

class InboxSheet extends StatefulWidget {
  const InboxSheet({super.key, required this.files, this.from});
  final List<String> files;
  final String? from;
  @override
  State<InboxSheet> createState() => _InboxSheetState();
}

class _InboxSheetState extends State<InboxSheet> {
  List<String> get files => widget.files;
  String? get from => widget.from;

  /// Set once the native engine says one of these PDFs needs a password to open.
  bool locked = false;

  @override
  void initState() {
    super.initState();
    if (files.every((f) => kindOf(f) == FileKind.pdf)) _checkLocked();
  }

  Future<void> _checkLocked() async {
    for (final f in files) {
      try {
        final info = await Native.instance.info(f);
        if (info.encrypted || info.locked) {
          if (mounted) setState(() => locked = true);
          return;
        }
      } catch (_) {}
    }
  }

  String _title() {
    final kinds = files.map(kindOf).toSet();
    final n = files.length;
    if (kinds.length == 1) {
      final word = switch (kinds.first) {
        FileKind.pdf => 'PDF',
        FileKind.image => 'photo',
        FileKind.word => 'Word file',
        FileKind.sheet => 'spreadsheet',
        FileKind.slides => 'presentation',
        FileKind.text => 'text file',
        FileKind.other => 'file',
      };
      return n == 1 ? 'Got your $word' : 'Got $n ${word}s';
    }
    return 'Got $n files';
  }

  @override
  Widget build(BuildContext context) {
    var fit = toolsFor(files);
    // A locked PDF: removing the password is almost always what's wanted first.
    if (locked) fit = [...fit.where((t) => t.id == 'unlock'), ...fit.where((t) => t.id != 'unlock')];
    final kinds = files.map(kindOf).toSet();
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: .78,
      maxChildSize: .95,
      builder: (c, scroll) => ListView(controller: scroll, padding: const EdgeInsets.fromLTRB(24, 0, 24, 28), children: [
        PageTitle(_title(), kicker: from),
        if (locked) ...[
          const SizedBox(height: 10),
          Row(children: [
            Icon(LucideIcons500.lock, size: 16, color: Tone.of(context).ink2),
            const SizedBox(width: 6),
            Expanded(child: Text(files.length == 1 ? 'This PDF needs a password to open.' : 'One of these PDFs needs a password to open.', style: Txt.small(context))),
          ]),
        ],
        const SizedBox(height: 18),
        Grouped(children: [
          for (final f in files.take(5)) FileRow(f, onTap: () => openViewer(context, f)),
          if (files.length > 5) Padding(padding: const EdgeInsets.all(16), child: Text('and ${files.length - 5} more', style: Txt.small(context))),
        ]),
        if (kinds.length == 1 && kinds.first == FileKind.text) ...[
          const SizedBox(height: 14),
          SoftButton(
            label: 'Save as a note',
            icon: LucideIcons500.notebookPen,
            onPressed: () async {
              final text = await File(files.first).readAsString().catchError((_) => '');
              await NotesStore.instance.create(title: p.basenameWithoutExtension(files.first), body: text);
              if (context.mounted) {
                Navigator.pop(context);
                toast(context, 'Saved to Notes.');
              }
            },
          ),
        ],
        const SizedBox(height: 26),
        SectionHead(fit.isEmpty ? 'Nothing fits all of these together' : 'What would you like to do?'),
        if (fit.isEmpty)
          Text('Choose files of one kind at a time, like all PDFs or all photos. These are kept in Files.', style: Txt.lead(context))
        else
          Grouped(children: [
            for (final tool in fit)
              ToolRow(
                icon: tool.icon,
                family: tool.family,
                title: tool.title,
                detail: tool.blurb,
                onTap: () {
                  Navigator.pop(context);
                  openTool(context, tool, files);
                },
              ),
          ]),
      ]),
    );
  }
}

/// Everything OffDoc made, plus files shared into it.
class FilesPage extends StatefulWidget {
  const FilesPage({super.key});
  @override
  State<FilesPage> createState() => _FilesPageState();
}

class _FilesPageState extends State<FilesPage> {
  List<(File, FileStat)> made = [];
  List<(File, FileStat)> received = [];
  String filter = 'all';
  int _gen = 0;

  @override
  void initState() {
    super.initState();
    refresh();
  }

  /// Lists files and their stats off the UI thread; a newer refresh wins over a slower older one.
  Future<void> refresh() async {
    unawaited(Folders.instance.load());
    final gen = ++_gen;
    final inboxes = [Store.inbox];
    final (a, b) = await (Store.listOutputs(), Store.listWithStats(inboxes)).wait;
    if (!mounted || gen != _gen) return;
    for (final (f, st) in [...a, ...b]) {
      FileSizes.put(f.path, st.size);
    }
    setState(() {
      made = a;
      received = b;
    });
  }

  bool _match((File, FileStat) e) => switch (filter) {
        'pdf' => kindOf(e.$1.path) == FileKind.pdf,
        'images' => kindOf(e.$1.path) == FileKind.image,
        'office' => const {FileKind.word, FileKind.sheet, FileKind.slides}.contains(kindOf(e.$1.path)),
        _ => true,
      };

  String _when(DateTime d) {
    final now = DateTime.now();
    final diff = now.difference(d);
    if (diff.inMinutes < 1) return 'just now';
    if (diff.inHours < 1) return '${diff.inMinutes} min ago';
    if (diff.inDays < 1 && d.day == now.day) return '${diff.inHours} h ago';
    const m = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return '${d.day} ${m[d.month - 1]}';
  }

  Future<void> _menu(File f) async {
    final v = await showModalBottomSheet<String>(
      context: context,
      builder: (c) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Grouped(children: [FileRow(f.path, trailing: const SizedBox())]),
            const SizedBox(height: 14),
            Grouped(children: [
              ToolRow(icon: LucideIcons500.eye, title: 'Open', onTap: () => Navigator.pop(c, 'open'), trailing: const SizedBox()),
              ToolRow(icon: LucideIcons500.wrench, title: 'Use in a tool', onTap: () => Navigator.pop(c, 'tool'), trailing: const SizedBox()),
              ToolRow(icon: LucideIcons500.share, title: 'Share', onTap: () => Navigator.pop(c, 'share'), trailing: const SizedBox()),
              ToolRow(icon: LucideIcons500.download, title: 'Save to…', onTap: () => Navigator.pop(c, 'save'), trailing: const SizedBox()),
              if (Host.isDesktop)
                ToolRow(icon: LucideIcons500.folderSearch, title: Platform.isMacOS ? 'Show in Finder' : 'Show in Explorer', onTap: () => Navigator.pop(c, 'reveal'), trailing: const SizedBox()),
              ToolRow(icon: LucideIcons500.pencilLine, title: 'Rename', onTap: () => Navigator.pop(c, 'rename'), trailing: const SizedBox()),
              ToolRow(icon: LucideIcons500.trash2, title: 'Delete', onTap: () => Navigator.pop(c, 'delete'), trailing: const SizedBox()),
            ]),
          ]),
        ),
      ),
    );
    if (!mounted || v == null) return;
    switch (v) {
      case 'open':
        await openViewer(context, f.path);
      case 'tool':
        await showInbox(context, [f.path]);
      case 'share':
        await shareFiles([f.path]);
      case 'reveal':
        await revealFile(f.path);
      case 'save':
        try {
          if (await saveCopy(f.path) && mounted) toast(context, 'Saved.');
        } catch (e) {
          if (mounted) toast(context, 'Couldn\'t save: $e', error: true);
        }
      case 'rename':
        final ext = p.extension(f.path);
        final name = await askText(context, title: 'Rename', initial: p.basenameWithoutExtension(f.path), action: 'Rename');
        if (name != null && name.trim().isNotEmpty) {
          final dest = p.join(p.dirname(f.path), '${name.trim().replaceAll(RegExp(r'[/\\:*?"<>|]'), '-')}$ext');
          if (await File(dest).exists()) {
            if (mounted) toast(context, 'A file with that name already exists.', error: true);
          } else {
            FileSizes.forget(f.path);
            await f.rename(dest);
          }
        }
      case 'delete':
        if (await confirm(context, 'Delete this file?', p.basename(f.path))) {
          FileSizes.forget(f.path);
          await f.delete();
        }
    }
    await refresh();
  }

  @override
  Widget build(BuildContext context) {
    final a = made.where(_match).toList(), b = received.where(_match).toList();
    final today = DateTime.now();
    bool isToday((File, FileStat) e) {
      final m = e.$2.modified;
      return m.year == today.year && m.month == today.month && m.day == today.day;
    }

    Widget list(List<(File, FileStat)> fs) => GroupedSliver(
          count: fs.length,
          builder: (c, i) {
            final (f, st) = fs[i];
            return FileRow(f.path, key: ValueKey(f.path), detail: _when(st.modified), onTap: () => openViewer(context, f.path), trailing: _more(f));
          },
        );
    Widget box(Widget w) => SliverToBoxAdapter(child: w);
    Widget label(String text) => box(Padding(padding: const EdgeInsets.only(bottom: 10), child: Text(text, style: manrope(15, 700, color: Tone.of(context).ink2))));
    const gap = SliverToBoxAdapter(child: SizedBox(height: 22));
    final aToday = a.where(isToday).toList(), aEarlier = a.where((e) => !isToday(e)).toList();
    final nothing = filter == 'in' ? b.isEmpty : (a.isEmpty && b.isEmpty);
    return SafeArea(
      bottom: false,
      child: RefreshIndicator(
        onRefresh: refresh,
        child: CustomScrollView(slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(24, 12, 24, 32),
            sliver: SliverMainAxisGroup(slivers: [
              box(PageTitle('Files', lead: Platform.isIOS ? 'Everything you made, also in the Files app under OffDoc.' : 'Everything you made. Share or save them anywhere.')),
              box(const SizedBox(height: 18)),
              label('Folders'),
              box(const FolderRows()),
              box(const SizedBox(height: 26)),
              box(SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                clipBehavior: Clip.none,
                child: Choice<String>(value: filter, options: const {'all': 'All', 'pdf': 'PDF', 'images': 'Images', 'office': 'Word & Office', 'in': 'Shared in'}, onChanged: (v) => setState(() => filter = v)),
              )),
              gap,
              if (nothing)
                box(Padding(
                  padding: const EdgeInsets.only(top: 40),
                  child: Column(children: [
                    const IconWell(LucideIcons500.folderOpen, size: 64),
                    const SizedBox(height: 16),
                    Text('Nothing here yet', style: Txt.heading(context)),
                    const SizedBox(height: 6),
                    Text('Files you make, and files shared to OffDoc, show up here.', textAlign: TextAlign.center, style: Txt.small(context)),
                  ]),
                )),
              if (filter != 'in') ...[
                if (aToday.isNotEmpty) ...[label('Today'), list(aToday), gap],
                if (aEarlier.isNotEmpty) ...[label('Earlier'), list(aEarlier), gap],
              ],
              if (b.isNotEmpty && (filter == 'in' || filter == 'all')) ...[label('Shared in'), list(b)],
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _more(File f) => IconButton(tooltip: 'More', icon: Icon(LucideIcons500.ellipsis, size: 20, color: Tone.of(context).ink3), onPressed: () => _menu(f));
}

const privacyUrl = 'https://www.slothtechsolutions.com/offdoc/privacy/';

void showAbout(BuildContext context) {
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true, // as tall as its content; scrolls on small screens or with large text
    builder: (c) => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            ClipRRect(borderRadius: BorderRadius.circular(14), child: Image.asset('assets/logo.png', width: 56, height: 56)),
            const SizedBox(width: 14),
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('OffDoc', style: Txt.heading(c)),
              Text('Version $appVersion · Slothtech Solutions', style: Txt.small(c)),
            ]),
          ]),
          const SizedBox(height: 18),
          Text('Everything happens on this ${Host.device}. No account, no ads, no tracking, no uploads. Your files and notes stay here until you delete them.', style: Txt.lead(c)),
          const SizedBox(height: 18),
          Text('Appearance', style: Txt.smallStrong(c)),
          const SizedBox(height: 8),
          ValueListenableBuilder<ThemeMode>(
            valueListenable: AppSettings.instance.themeMode,
            builder: (c, mode, _) => SizedBox(
              width: double.infinity,
              child: SegmentedButton<ThemeMode>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: ThemeMode.system, icon: Icon(LucideIcons500.smartphone, size: 18), label: Text('System')),
                  ButtonSegment(value: ThemeMode.light, icon: Icon(LucideIcons500.sun, size: 18), label: Text('Light')),
                  ButtonSegment(value: ThemeMode.dark, icon: Icon(LucideIcons500.moon, size: 18), label: Text('Dark')),
                ],
                selected: {mode},
                onSelectionChanged: (v) => AppSettings.instance.setTheme(v.first),
              ),
            ),
          ),
          const SizedBox(height: 18),
          ValueListenableBuilder<bool?>(
            valueListenable: AppSettings.instance.shareNote,
            builder: (c, on, _) => SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              value: on ?? false, // not asked yet: off until the first share asks
              onChanged: AppSettings.instance.setShareNote,
              title: Text('Mention OffDoc when sharing', style: Txt.smallStrong(c)),
              subtitle: Text(
                Platform.isIOS
                    ? 'Adds one line about OffDoc to messages and emails. Never added to the file.'
                    : Platform.isAndroid
                    ? 'Adds one line about OffDoc next to the file you share, where the app takes text. Never added to the file.'
                    : 'On phones, adds one line about OffDoc when you share. Never added to the file.',
                style: Txt.small(c),
              ),
            ),
          ),
          const SizedBox(height: 18),
          Grouped(children: [
            ToolRow(icon: LucideIcons500.shieldCheck, title: 'Privacy policy', onTap: () => launchUrl(Uri.parse(privacyUrl), mode: LaunchMode.externalApplication), trailing: Icon(LucideIcons500.externalLink, size: 18, color: Tone.of(c).ink3)),
            ToolRow(icon: LucideIcons500.mail, title: 'support@slothtechsolutions.com', onTap: () => launchUrl(Uri.parse('mailto:support@slothtechsolutions.com?subject=OffDoc')), trailing: const SizedBox()),
            ToolRow(icon: LucideIcons500.layoutGrid, title: 'More apps from Slothtech', onTap: () => openSlothtech(c, slothtechSite), trailing: Icon(LucideIcons500.externalLink, size: 18, color: Tone.of(c).ink3)),
          ]),
        ]),
      ),
    ),
  );
}
