import 'dart:io';

import 'package:lucide_icons_flutter/lucide_icons_500.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:pdfrx/pdfrx.dart';

import '../core/files.dart';
import '../core/native.dart';
import 'common.dart';
import 'desktop.dart';
import 'doc_viewers.dart';
import 'folder_page.dart';
import 'home.dart';
import 'theme.dart';

/// Opens a file inside OffDoc: PDF, Word, PowerPoint, Excel/CSV, images and text.
/// Anything else goes to the phone's own viewer.
Future<void> openViewer(BuildContext context, String path) async {
  final k = kindOf(path);
  final page = switch (k) {
    FileKind.pdf => PdfViewerPage(path: path),
    FileKind.image => ImageViewerPage(path: path),
    FileKind.text => TextViewerPage(path: path),
    FileKind.word || FileKind.slides => BlocksViewerPage(path: path, actions: _fileActions(context, path)),
    FileKind.sheet => SheetViewerPage(path: path, actions: _fileActions(context, path)),
    _ => null,
  };
  if (page == null) {
    await openFile(path);
    return;
  }
  // Named, so desktop gives documents the whole window (see desktop.dart).
  await Navigator.of(context).push(MaterialPageRoute(settings: const RouteSettings(name: viewerRoute), builder: (_) => page));
}

List<Widget> _fileActions(BuildContext context, String path) => [
      // Everything OffDoc can do with this file: unlock, compress, sign, convert…
      TextButton.icon(onPressed: () => showInbox(context, [path]), icon: const Icon(LucideIcons500.wrench, size: 18), label: const Text('Tools')),
      IconButton(tooltip: 'Share', icon: const Icon(LucideIcons500.share), onPressed: () => shareFiles([path])),
      PopupMenuButton<String>(
        onSelected: (v) async {
          if (v == 'keep') {
            await Store.keepInInbox(path);
            if (context.mounted) toast(context, 'Kept in Files, under Shared in.');
          } else if (v == 'save') {
            try {
              if (await saveCopy(path) && context.mounted) toast(context, 'Saved.');
            } catch (e) {
              if (context.mounted) toast(context, 'Couldn\'t save: $e', error: true);
            }
          } else {
            await openFile(path);
          }
        },
        itemBuilder: (_) => [
          if (isTemporaryOpen(path)) const PopupMenuItem(value: 'keep', child: Text('Keep in OffDoc Files')),
          const PopupMenuItem(value: 'save', child: Text('Save to…')),
          const PopupMenuItem(value: 'other', child: Text('Open in another app')),
        ],
      ),
    ];

class PdfViewerPage extends StatefulWidget {
  const PdfViewerPage({super.key, required this.path});
  final String path;
  @override
  State<PdfViewerPage> createState() => _PdfViewerPageState();
}

class _PdfViewerPageState extends State<PdfViewerPage> {
  final controller = PdfViewerController();
  int page = 1, pages = 0;
  int tries = 0; // password prompts shown for this open; the second one onward means a wrong password
  bool asked = false; // the password box only opens once the person taps Enter password

  /// A locked PDF first shows its locked page, not a password box: a box on top would catch the first tap
  /// meant for Tools, Share or Back.
  Future<String?> _askPassword() {
    if (!asked) return Future.value(null);
    final wrong = tries++ > 0;
    return askPassword(context, title: 'Password needed', message: wrong ? 'That password didn\'t open it. Try again.' : 'This PDF is locked.');
  }

  /// Remove password, right here: ask for it once, save a copy without it and show that copy.
  Future<void> _removePassword() async {
    var wrong = false;
    String? out;
    while (out == null) {
      if (!mounted) return;
      final pw = await askPassword(context,
          title: 'Remove password',
          message: wrong ? 'That password didn\'t open it. Try again.' : 'OffDoc saves a copy that opens without a password. The original stays as it is.',
          action: 'Remove');
      if (pw == null || !mounted) return;
      try {
        final dir = await Store.scratch();
        out = await Store.keep(await Native.instance.unlock(widget.path, pw, p.join(dir.path, '${baseName(widget.path)} unlocked.pdf')));
      } on JobFailure catch (e) {
        if (e.needsPassword) {
          wrong = true;
          continue;
        }
        if (mounted) toast(context, e.message, error: true);
        return;
      }
    }
    if (!mounted) return;
    toast(context, 'Password removed. This copy opens without it; the original is unchanged.');
    Navigator.of(context).pushReplacement(MaterialPageRoute(settings: const RouteSettings(name: viewerRoute), builder: (_) => PdfViewerPage(path: out!)));
  }

  /// Shown instead of the viewer when the PDF can't be opened, such as when the password box was cancelled.
  Widget _cantOpen(BuildContext context, Object error, StackTrace? _, PdfDocumentRef ref) {
    final locked = error is PdfPasswordException;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(locked ? LucideIcons500.lock : LucideIcons500.fileX, size: 44),
          const SizedBox(height: 14),
          Text(locked ? 'This PDF is locked' : 'Can\'t open this PDF', style: Txt.heading(context), textAlign: TextAlign.center),
          const SizedBox(height: 8),
          Text(
            locked ? 'Type its password to read it, or make an unlocked copy if you know the password.' : 'The file may be damaged or not a real PDF. Try Repair in Tools, or open it in another app.',
            style: Txt.lead(context),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 20),
          if (locked)
            FilledButton.icon(
              onPressed: () {
                tries = 0;
                asked = true;
                ref.resolveListenable().load(forceReload: true);
              },
              icon: const Icon(LucideIcons500.keyRound, size: 18),
              label: const Text('Enter password'),
            ),
          const SizedBox(height: 8),
          TextButton.icon(
            onPressed: locked ? _removePassword : () => showInbox(context, [widget.path]),
            icon: Icon(locked ? LucideIcons500.lockOpen : LucideIcons500.wrench, size: 18),
            label: Text(locked ? 'Remove password' : 'Open Tools'),
          ),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(p.basenameWithoutExtension(widget.path), maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: _fileActions(context, widget.path),
      ),
      body: Stack(children: [
        PdfViewer.file(
          widget.path,
          controller: controller,
          passwordProvider: _askPassword,
          params: PdfViewerParams(
            errorBannerBuilder: _cantOpen,
            backgroundColor: Theme.of(context).brightness == Brightness.dark ? const Color(0xFF0B0B0E) : const Color(0xFFE9E7E1),
            onViewerReady: (doc, c) => setState(() => pages = doc.pages.length),
            onPageChanged: (n) => setState(() => page = n ?? page),
          ),
        ),
        if (pages > 0)
          Positioned(
            right: 14,
            bottom: 18,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(color: Colors.black.withValues(alpha: .7), borderRadius: BorderRadius.circular(20)),
              child: Text('$page / $pages', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
            ),
          ),
      ]),
    );
  }
}

class ImageViewerPage extends StatelessWidget {
  const ImageViewerPage({super.key, required this.path});
  final String path;
  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          backgroundColor: Colors.black,
          foregroundColor: Colors.white,
          title: Text(p.basename(path), style: const TextStyle(color: Colors.white, fontSize: 16)),
          actions: _fileActions(context, path),
        ),
        body: InteractiveViewer(
          maxScale: 8,
          child: Center(child: Image.file(File(path), fit: BoxFit.contain, errorBuilder: (_, _, _) => const Text('Can\'t show this image', style: TextStyle(color: Colors.white)))),
        ),
      );
}

class TextViewerPage extends StatelessWidget {
  const TextViewerPage({super.key, required this.path});
  final String path;
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(p.basename(path)), actions: _fileActions(context, path)),
        body: FutureBuilder<String>(
          future: File(path).readAsString().catchError((_) => File(path).readAsBytes().then((b) => String.fromCharCodes(b))),
          builder: (c, s) => s.hasData
              ? SingleChildScrollView(padding: const EdgeInsets.all(16), child: SelectableText(s.data!, style: const TextStyle(fontSize: 15, height: 1.45)))
              : const Center(child: CircularProgressIndicator()),
        ),
      );
}
