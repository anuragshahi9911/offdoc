import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons_500.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';

import '../core/docx.dart';
import '../core/files.dart';
import '../core/native.dart';
import '../core/platform.dart';
import 'common.dart';
import 'theme.dart';
import 'tool_page.dart';

class Note {
  Note({required this.id, this.title = '', this.body = '', DateTime? updated, this.pinned = false, this.color = 0})
      : updated = updated ?? DateTime.now();
  final String id;
  String title, body;
  DateTime updated;
  bool pinned;
  int color;

  String get displayTitle {
    if (title.trim().isNotEmpty) return title.trim();
    final first = body.trim().split('\n').first.trim();
    return first.isEmpty ? 'Untitled note' : first;
  }

  Map<String, Object?> toJson() =>
      {'id': id, 'title': title, 'body': body, 'updated': updated.toIso8601String(), 'pinned': pinned, 'color': color};

  static Note fromJson(Map<String, Object?> j) => Note(
        id: j['id'] as String,
        title: j['title'] as String? ?? '',
        body: j['body'] as String? ?? '',
        updated: DateTime.tryParse(j['updated'] as String? ?? ''),
        pinned: j['pinned'] as bool? ?? false,
        color: j['color'] as int? ?? 0,
      );
}

const noteColors = [Color(0x00000000), Color(0xFFFFF4D6), Color(0xFFE3F2FF), Color(0xFFE7F7EC), Color(0xFFFFE8E3), Color(0xFFF1E9FF)];

/// Notes live as one small JSON file each, on this phone only.
class NotesStore extends ChangeNotifier {
  NotesStore._();
  static final instance = NotesStore._();
  final List<Note> notes = [];
  bool loaded = false;

  Future<void> load() async {
    if (loaded) return;
    notes.clear();
    // Read every note file at once, off the UI thread.
    final paths = [await for (final e in Store.notes.list()) if (e is File && e.path.endsWith('.json')) e];
    final read = await Future.wait(paths.map((f) async {
      try {
        return Note.fromJson(jsonDecode(await f.readAsString()) as Map<String, Object?>);
      } catch (_) {
        return null;
      }
    }));
    notes.addAll(read.nonNulls);
    loaded = true;
    _sort();
    notifyListeners();
  }

  void _sort() => notes.sort((a, b) {
        if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
        return b.updated.compareTo(a.updated);
      });

  File _file(String id) => File(p.join(Store.notes.path, '$id.json'));

  Future<Note> create({String title = '', String body = ''}) async {
    await load();
    final n = Note(id: DateTime.now().microsecondsSinceEpoch.toString(), title: title, body: body);
    notes.add(n);
    await save(n);
    return n;
  }

  Future<void> save(Note n, {bool touch = true}) async {
    if (touch) n.updated = DateTime.now();
    final f = _file(n.id);
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsString(jsonEncode(n.toJson()), flush: true);
    await tmp.rename(f.path);
    _sort();
    notifyListeners();
  }

  Future<void> delete(Note n) async {
    notes.remove(n);
    final f = _file(n.id);
    if (await f.exists()) await f.delete();
    notifyListeners();
  }
}

String _when(DateTime d) {
  final now = DateTime.now();
  final diff = now.difference(d);
  if (diff.inMinutes < 1) return 'Just now';
  if (diff.inHours < 1) return '${diff.inMinutes} min ago';
  if (d.day == now.day && d.month == now.month && d.year == now.year) {
    return '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  }
  const m = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return '${d.day} ${m[d.month - 1]}${d.year == now.year ? '' : ' ${d.year}'}';
}

class NotesPage extends StatefulWidget {
  const NotesPage({super.key});
  @override
  State<NotesPage> createState() => _NotesPageState();
}

class _NotesPageState extends State<NotesPage> {
  final store = NotesStore.instance;
  String query = '';

  @override
  void initState() {
    super.initState();
    store.addListener(_changed);
    store.load();
  }

  void _changed() => setState(() {});

  @override
  void dispose() {
    store.removeListener(_changed);
    super.dispose();
  }

  Future<void> _open(Note n) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => NoteEditor(note: n)));

  @override
  Widget build(BuildContext context) {
    final tone = Tone.of(context);
    final q = query.toLowerCase();
    final shown = store.notes.where((n) => q.isEmpty || n.title.toLowerCase().contains(q) || n.body.toLowerCase().contains(q)).toList();
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: CustomScrollView(slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 12, 24, 18),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                PageTitle('Notes', lead: 'Kept on this ${Host.device}. Turn any note into a PDF or Word file.'),
                const SizedBox(height: 18),
                TextField(
                  onChanged: (v) => setState(() => query = v),
                  decoration: InputDecoration(
                    prefixIcon: Icon(LucideIcons500.search, size: 20, color: tone.ink3),
                    hintText: 'Search notes',
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(999), borderSide: BorderSide(color: tone.line)),
                    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(999), borderSide: BorderSide(color: tone.line)),
                    focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(999), borderSide: BorderSide(color: tone.pen, width: 1.6)),
                  ),
                ),
              ]),
            ),
          ),
          if (store.loaded && shown.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(32, 0, 32, 80),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    const IconWell(LucideIcons500.notebookPen, size: 64),
                    const SizedBox(height: 16),
                    Text(query.isEmpty ? 'No notes yet' : 'Nothing matches', style: Txt.heading(context)),
                    const SizedBox(height: 6),
                    Text(query.isEmpty ? 'Write one with New note. Text from scans and PDFs can be saved here too.' : 'Try another word.',
                        textAlign: TextAlign.center, style: Txt.small(context)),
                  ]),
                ),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 120),
              sliver: SliverList.separated(
                itemCount: shown.length,
                separatorBuilder: (_, _) => const SizedBox(height: 12),
                itemBuilder: (c, i) {
                  final n = shown[i];
                  final preview = n.title.trim().isEmpty ? n.body.trim().split('\n').skip(1).join('\n') : n.body.trim();
                  final bg = n.color > 0 && !tone.dark ? noteColors[n.color] : tone.surface;
                  return Material(
                    color: bg,
                    borderRadius: BorderRadius.circular(20),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () => _open(n),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Row(children: [
                            Expanded(child: Text(n.displayTitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: manrope(17, 700, height: 1.3, color: tone.ink))),
                            if (n.pinned) Text('Pinned', style: manrope(12, 700, color: tone.pen)),
                          ]),
                          if (preview.isNotEmpty) ...[
                            const SizedBox(height: 6),
                            Text(preview.replaceAll('[ ] ', '☐ ').replaceAll('[x] ', '☑ '), maxLines: 3, overflow: TextOverflow.ellipsis, style: Txt.small(context)),
                          ],
                          const SizedBox(height: 10),
                          Text(_when(n.updated), style: Txt.caption(context)),
                        ]),
                      ),
                    ),
                  );
                },
              ),
            ),
        ]),
      ),
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'newNote',
        elevation: 2,
        onPressed: () async => _open(await store.create()),
        icon: const Icon(LucideIcons500.plus, size: 20),
        label: Text('New note', style: manrope(16, 600)),
      ),
    );
  }
}

class NoteEditor extends StatefulWidget {
  const NoteEditor({super.key, required this.note});
  final Note note;
  @override
  State<NoteEditor> createState() => _NoteEditorState();
}

class _NoteEditorState extends State<NoteEditor> {
  late final title = TextEditingController(text: widget.note.title);
  late final body = TextEditingController(text: widget.note.body);
  final bodyFocus = FocusNode();
  Timer? _debounce;

  Note get n => widget.note;

  @override
  void initState() {
    super.initState();
    title.addListener(_changed);
    body.addListener(_changed);
    if (n.body.isEmpty && n.title.isEmpty) WidgetsBinding.instance.addPostFrameCallback((_) => bodyFocus.requestFocus());
  }

  void _changed() {
    if (title.text == n.title && body.text == n.body) return;
    final words = body.text != n.body;
    n.title = title.text;
    n.body = body.text;
    if (words) setState(() {});
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), () => NotesStore.instance.save(n));
  }

  @override
  void dispose() {
    _debounce?.cancel();
    if (n.title.trim().isEmpty && n.body.trim().isEmpty) {
      NotesStore.instance.delete(n);
    } else {
      NotesStore.instance.save(n);
    }
    title.dispose();
    body.dispose();
    bodyFocus.dispose();
    super.dispose();
  }

  /// Puts a marker ("- ", "[ ] ", "# ") at the start of the current line, or takes it off.
  void _linePrefix(String prefix) {
    final text = body.text;
    final sel = body.selection.isValid ? body.selection.start : text.length;
    final start = text.lastIndexOf('\n', sel - 1 < 0 ? 0 : sel - 1) + 1;
    final line = text.substring(start);
    String next;
    int delta;
    if (line.startsWith(prefix)) {
      next = text.replaceRange(start, start + prefix.length, '');
      delta = -prefix.length;
    } else {
      next = text.replaceRange(start, start, prefix);
      delta = prefix.length;
    }
    body.value = TextEditingValue(text: next, selection: TextSelection.collapsed(offset: (sel + delta).clamp(0, next.length)));
    bodyFocus.requestFocus();
  }

  Future<void> _export(String kind) async {
    final dir = await Store.scratch();
    final name = n.displayTitle.length > 60 ? n.displayTitle.substring(0, 60) : n.displayTitle;
    final path = p.join(dir.path, '$name.$kind');
    try {
      if (kind == 'pdf') {
        await Native.instance.richToPdf(textToBlocks(n.body, title: n.title), path);
      } else if (kind == 'docx') {
        await writeDocx(path, n.body, title: n.title);
      } else {
        await File(path).writeAsString(n.title.trim().isEmpty ? n.body : '${n.title.trim()}\n\n${n.body}');
      }
      final kept = await Store.keep(path);
      if (!mounted) return;
      await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => ResultPage(
          tool: ToolDef(id: 'note', title: 'Note', blurb: '', icon: LucideIcons500.notebookPen, color: Brand.pen, family: '', accept: Accept.none, create: () => throw UnimplementedError()),
          result: JobResult(files: [kept]),
          elapsed: Duration.zero,
        ),
      ));
    } catch (e) {
      if (mounted) toast(context, 'Couldn\'t export: $e', error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bg = n.color > 0 && Theme.of(context).brightness == Brightness.light ? noteColors[n.color] : null;
    return Scaffold(
      backgroundColor: bg,
      appBar: AppBar(
        backgroundColor: bg,
        actions: [
          IconButton(
            tooltip: n.pinned ? 'Unpin' : 'Pin',
            icon: Icon(n.pinned ? LucideIcons500.pin : LucideIcons500.pinOff),
            onPressed: () => setState(() {
              n.pinned = !n.pinned;
              NotesStore.instance.save(n, touch: false);
            }),
          ),
          IconButton(
            tooltip: 'Share',
            icon: const Icon(LucideIcons500.share),
            onPressed: () => SharePlus.instance.share(ShareParams(text: '${n.title.trim().isEmpty ? '' : '${n.title.trim()}\n\n'}${n.body}')),
          ),
          PopupMenuButton<String>(
            onSelected: (v) async {
              switch (v) {
                case 'pdf' || 'docx' || 'txt':
                  await _export(v);
                case 'copy':
                  await Clipboard.setData(ClipboardData(text: n.body));
                  if (context.mounted) toast(context, 'Copied.');
                case 'color':
                  setState(() => n.color = (n.color + 1) % noteColors.length);
                  await NotesStore.instance.save(n, touch: false);
                case 'delete':
                  if (await confirm(context, 'Delete this note?', 'It will be gone from this ${Host.device}.')) {
                    n.title = '';
                    n.body = '';
                    if (context.mounted) Navigator.pop(context);
                  }
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'pdf', child: Text('Export as PDF')),
              PopupMenuItem(value: 'docx', child: Text('Export as Word')),
              PopupMenuItem(value: 'txt', child: Text('Export as text')),
              PopupMenuItem(value: 'copy', child: Text('Copy text')),
              PopupMenuItem(value: 'color', child: Text('Change colour')),
              PopupMenuItem(value: 'delete', child: Text('Delete')),
            ],
          ),
        ],
      ),
      body: Column(children: [
        Expanded(
          child: ListView(padding: const EdgeInsets.fromLTRB(20, 0, 20, 20), children: [
            TextField(
              controller: title,
              textCapitalization: TextCapitalization.sentences,
              style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800),
              decoration: const InputDecoration(hintText: 'Title', border: InputBorder.none, enabledBorder: InputBorder.none, focusedBorder: InputBorder.none, filled: false, contentPadding: EdgeInsets.zero),
              onSubmitted: (_) => bodyFocus.requestFocus(),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: body,
              focusNode: bodyFocus,
              maxLines: null,
              minLines: 12,
              keyboardType: TextInputType.multiline,
              textCapitalization: TextCapitalization.sentences,
              style: const TextStyle(fontSize: 16.5, height: 1.5),
              decoration: const InputDecoration(
                hintText: 'Start writing…\n\nTip: "- " makes a list, "[ ] " a checklist, "# " a heading.',
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                filled: false,
                contentPadding: EdgeInsets.zero,
              ),
            ),
          ]),
        ),
        Material(
          color: Theme.of(context).colorScheme.surfaceContainerLowest,
          child: SafeArea(
            top: false,
            child: SizedBox(
              height: 48,
              child: Row(children: [
                const SizedBox(width: 8),
                IconButton(tooltip: 'Heading', icon: const Icon(LucideIcons500.heading), onPressed: () => _linePrefix('# ')),
                IconButton(tooltip: 'List', icon: const Icon(LucideIcons500.list), onPressed: () => _linePrefix('- ')),
                IconButton(tooltip: 'Checklist', icon: const Icon(LucideIcons500.squareCheck), onPressed: () => _linePrefix('[ ] ')),
                IconButton(
                  tooltip: 'Tick',
                  icon: const Icon(LucideIcons500.checkCheck),
                  onPressed: () {
                    final text = body.text;
                    final sel = body.selection.isValid ? body.selection.start : 0;
                    final start = text.lastIndexOf('\n', sel - 1 < 0 ? 0 : sel - 1) + 1;
                    if (text.startsWith('[ ] ', start)) {
                      body.text = text.replaceRange(start, start + 4, '[x] ');
                    } else if (text.startsWith('[x] ', start)) {
                      body.text = text.replaceRange(start, start + 4, '[ ] ');
                    }
                    body.selection = TextSelection.collapsed(offset: sel.clamp(0, body.text.length));
                  },
                ),
                const Spacer(),
                Padding(
                  padding: const EdgeInsets.only(right: 16),
                  child: Text('${body.text.trim().isEmpty ? 0 : body.text.trim().split(RegExp(r'\s+')).length} words',
                      style: Theme.of(context).textTheme.labelSmall),
                ),
              ]),
            ),
          ),
        ),
      ]),
    );
  }
}
