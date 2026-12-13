import 'dart:io';

import 'package:lucide_icons_flutter/lucide_icons_500.dart';
import 'package:material_ui/material_ui.dart';

import '../core/platform.dart';
import '../core/files.dart';
import '../core/folders.dart';
import 'common.dart';
import 'home.dart';
import 'theme.dart';
import 'viewer.dart';

/// "Folders" on the Files tab: linked folders, and the row that links a new one.
class FolderRows extends StatelessWidget {
  const FolderRows({super.key});

  Future<void> _link(BuildContext context) async {
    try {
      final f = await Folders.instance.link();
      if (f != null && context.mounted) await Navigator.of(context).push(MaterialPageRoute(builder: (_) => FolderPage(folder: f)));
    } catch (e) {
      if (context.mounted) toast(context, '$e', error: true);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Folders.instance,
        builder: (context, _) {
          final t = Tone.of(context);
          return Grouped(children: [
            for (final f in Folders.instance.folders)
              ToolRow(
                icon: LucideIcons500.folder,
                title: f.name,
                detail: 'Linked folder',
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => FolderPage(folder: f))),
              ),
            InkWell(
              onTap: () => _link(context),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                child: Row(children: [
                  IconWell(LucideIcons500.folderPlus, tint: t.penSoft),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('Link a folder', style: manrope(16, 700, color: t.pen)),
                      Text(
                          Host.isDesktop
                              ? 'Like Downloads, Documents or a project folder. OffDoc lists what\'s inside and copies nothing.'
                              : Platform.isIOS
                              ? 'Like Downloads or a folder in iCloud Drive. OffDoc lists what\'s inside and copies nothing.'
                              : 'Like Documents or a WhatsApp folder. OffDoc lists what\'s inside and copies nothing into Files.',
                          style: Txt.small(context)),
                    ]),
                  ),
                ]),
              ),
            ),
          ]);
        },
      );
}

/// Everything in one linked folder, newest first, read where it lives.
class FolderPage extends StatefulWidget {
  const FolderPage({super.key, required this.folder});
  final LinkedFolder folder;
  @override
  State<FolderPage> createState() => _FolderPageState();
}

class _FolderPageState extends State<FolderPage> {
  List<LinkedFile>? files;
  bool lost = false;
  String filter = 'all';
  Object? error;
  String? opening;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await Folders.instance.list(widget.folder);
      if (mounted) {
        setState(() {
          files = r.files;
          lost = r.lost;
          error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => error = e);
    }
  }

  bool _match(LinkedFile x) => switch (filter) {
        'pdf' => kindOf(x.name) == FileKind.pdf,
        'images' => kindOf(x.name) == FileKind.image,
        'office' => const {FileKind.word, FileKind.sheet, FileKind.slides}.contains(kindOf(x.name)),
        _ => true,
      };

  Future<String?> _path(LinkedFile x) async {
    setState(() => opening = x.id);
    try {
      return await Folders.instance.open(widget.folder, x);
    } catch (e) {
      if (mounted) toast(context, '$e', error: true);
      return null;
    } finally {
      if (mounted) setState(() => opening = null);
    }
  }

  Future<void> _menu(LinkedFile x) async {
    final v = await showModalBottomSheet<String>(
      context: context,
      builder: (c) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
          child: Grouped(children: [
            ToolRow(icon: LucideIcons500.eye, title: 'Open', onTap: () => Navigator.pop(c, 'open'), trailing: const SizedBox()),
            ToolRow(icon: LucideIcons500.wrench, title: 'Use in a tool', onTap: () => Navigator.pop(c, 'tool'), trailing: const SizedBox()),
            ToolRow(icon: LucideIcons500.share, title: 'Share', onTap: () => Navigator.pop(c, 'share'), trailing: const SizedBox()),
          ]),
        ),
      ),
    );
    if (v == null || !mounted) return;
    final path = await _path(x);
    if (path == null || !mounted) return;
    switch (v) {
      case 'open':
        await openViewer(context, path);
      case 'tool':
        await showInbox(context, [path], from: widget.folder.name);
      case 'share':
        await shareFiles([path]);
    }
  }

  Future<void> _unlink() async {
    if (!await confirm(context, 'Unlink "${widget.folder.name}"?', 'The folder and its files stay where they are. OffDoc just stops listing them.')) return;
    await Folders.instance.unlink(widget.folder);
    if (mounted) Navigator.of(context).pop();
  }

  String _when(DateTime d) {
    if (d.millisecondsSinceEpoch == 0) return '';
    const m = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return '${d.day} ${m[d.month - 1]}${d.year == DateTime.now().year ? '' : ' ${d.year}'}';
  }

  @override
  Widget build(BuildContext context) {
    final t = Tone.of(context);
    final shown = files?.where(_match).toList();
    Widget box(Widget w) => SliverToBoxAdapter(child: w);
    return Scaffold(
      appBar: AppBar(
        leading: const BackArrow(),
        automaticallyImplyLeading: false,
        actions: [
          PopupMenuButton<String>(
            icon: const Icon(LucideIcons500.ellipsis),
            onSelected: (_) => _unlink(),
            itemBuilder: (_) => const [PopupMenuItem(value: 'unlink', child: Text('Unlink folder'))],
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: CustomScrollView(slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 32),
            sliver: SliverMainAxisGroup(slivers: [
              box(PageTitle(widget.folder.name,
                  lead: files == null
                      ? 'Reading the folder…'
                      : '${files!.length} document${files!.length == 1 ? '' : 's'}. ${!Platform.isAndroid ? 'Opened where they are; nothing is copied into OffDoc.' : 'Listed live from the folder; nothing is added to your Files.'}')),
              box(const SizedBox(height: 18)),
              if (lost)
                box(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('OffDoc can\'t reach this folder any more. It may have moved, or access was turned off.', style: Txt.lead(context)),
                  const SizedBox(height: 14),
                  FilledButton(onPressed: _unlink, child: const Text('Unlink it')),
                ]))
              else if (error != null)
                box(Text('$error', style: Txt.lead(context)))
              else if (files == null)
                box(const Padding(padding: EdgeInsets.only(top: 40), child: Center(child: CircularProgressIndicator())))
              else ...[
                box(SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  clipBehavior: Clip.none,
                  child: Choice<String>(value: filter, options: const {'all': 'All', 'pdf': 'PDF', 'images': 'Images', 'office': 'Word & Office'}, onChanged: (v) => setState(() => filter = v)),
                )),
                box(const SizedBox(height: 18)),
                if (shown!.isEmpty)
                  box(Padding(padding: const EdgeInsets.only(top: 24), child: Text('No documents here that OffDoc can open.', style: Txt.lead(context))))
                else
                  GroupedSliver(
                    count: shown.length,
                    builder: (c, i) {
                      final x = shown[i];
                      final detail = [if (x.sub.isNotEmpty) x.sub, _when(x.modified), if (x.size > 0) niceSize(x.size)].join(' · ');
                      return InkWell(
                        key: ValueKey(x.id),
                        onTap: () async {
                          final path = await _path(x);
                          if (path != null && context.mounted) await openViewer(context, path);
                        },
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
                          child: Row(children: [
                            // iOS lists real paths (thumbnails for photos); Android shows the format.
                            FileThumb(x.path ?? x.name),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                Text(x.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: Txt.bodyStrong(context)),
                                const SizedBox(height: 2),
                                Text(detail, maxLines: 1, overflow: TextOverflow.ellipsis, style: Txt.small(context)),
                              ]),
                            ),
                            if (opening == x.id)
                              const Padding(padding: EdgeInsets.all(12), child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)))
                            else
                              IconButton(tooltip: 'More', icon: Icon(LucideIcons500.ellipsis, size: 20, color: t.ink3), onPressed: () => _menu(x)),
                          ]),
                        ),
                      );
                    },
                  ),
              ],
            ]),
          ),
        ]),
      ),
    );
  }
}

/// Files opened only to read live in a temporary folder; this keeps one in OffDoc's Files.
bool isTemporaryOpen(String path) => path.contains('${Platform.pathSeparator}opened${Platform.pathSeparator}');
