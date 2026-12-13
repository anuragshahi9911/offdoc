import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import 'native.dart';
import 'platform.dart';
import 'settings.dart';
import '../ui/desktop.dart' show appNavigator;

enum FileKind { pdf, word, sheet, slides, image, text, other }

FileKind kindOf(String path) {
  final e = p.extension(path).toLowerCase().replaceFirst('.', '');
  if (e == 'pdf') return FileKind.pdf;
  if (e == 'docx' || e == 'doc' || e == 'odt' || e == 'rtf') return FileKind.word;
  if (e == 'xlsx' || e == 'xls' || e == 'csv' || e == 'ods') return FileKind.sheet;
  if (e == 'pptx' || e == 'ppt' || e == 'odp') return FileKind.slides;
  if (const {'jpg', 'jpeg', 'png', 'heic', 'heif', 'webp', 'gif', 'bmp', 'tif', 'tiff', 'avif'}.contains(e)) {
    return FileKind.image;
  }
  if (const {'txt', 'md', 'json', 'log', 'xml', 'html', 'htm'}.contains(e)) return FileKind.text;
  return FileKind.other;
}

String niceSize(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(bytes < 10 * 1024 ? 1 : 0)} KB';
  if (bytes < 1024 * 1024 * 1024) return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
  return '${(bytes / 1024 / 1024 / 1024).toStringAsFixed(2)} GB';
}

String baseName(String path) => p.basenameWithoutExtension(path);

/// Where OffDoc keeps things. Everything is on this phone.
class Store {
  Store._();
  static late Directory docs; // visible in the Files app on iPhone
  static late Directory outputs;
  static late Directory work;
  static late Directory notes;

  static Future<void> init() async {
    // The three folder lookups are platform-channel round trips: ask for them together.
    final (d, support, tmp) = await (getApplicationDocumentsDirectory(), getApplicationSupportDirectory(), getTemporaryDirectory()).wait;
    docs = d;
    outputs = Directory(p.join(docs.path, 'OffDoc'));
    notes = Directory(p.join(support.path, 'notes'));
    work = Directory(p.join(tmp.path, 'work'));
    final stale = Directory(p.join(tmp.path, 'work-old-${DateTime.now().microsecondsSinceEpoch}'));
    // Move last run's scratch space aside in one rename, then delete it in the background.
    if (await work.exists()) {
      try {
        await work.rename(stale.path);
      } catch (_) {}
    }
    await Future.wait([outputs, notes, work].map((d) => d.create(recursive: true)));
    if (await stale.exists()) unawaited(stale.delete(recursive: true).then((_) {}, onError: (_) {}));
  }

  static int _n = 0;

  /// A fresh scratch folder for one job.
  static Future<Directory> scratch() async {
    final d = Directory(p.join(work.path, '${DateTime.now().microsecondsSinceEpoch}-${_n++}'));
    return d.create(recursive: true);
  }

  /// A path in the outputs folder that doesn't clash with an existing file.
  static String outPath(String name) {
    final clean = name.replaceAll(RegExp(r'[/\\:*?"<>|]'), '-').trim();
    final ext = p.extension(clean);
    final stem = p.basenameWithoutExtension(clean);
    var path = p.join(outputs.path, clean);
    var i = 2;
    while (File(path).existsSync()) {
      path = p.join(outputs.path, '$stem ($i)$ext');
      i++;
    }
    return path;
  }

  /// Moves a finished file from scratch into the outputs folder.
  static Future<String> keep(String path, {String? name}) async {
    final dest = outPath(name ?? p.basename(path));
    try {
      await File(path).rename(dest);
    } on FileSystemException {
      await File(path).copy(dest);
      await File(path).delete();
    }
    return dest;
  }

  /// Where shared-in files are kept (listed under "Shared in" on the Files tab).
  static Directory get inbox => Platform.isAndroid
      ? Directory(p.join(docs.parent.path, 'files', 'Inbox'))
      : Directory(p.join(Host.isApple ? docs.path : outputs.path, 'Inbox'));

  /// Keeps a copy of a file that was only opened to read, so it stays in Files.
  static Future<String> keepInInbox(String path) async {
    await inbox.create(recursive: true);
    var dest = p.join(inbox.path, p.basename(path));
    var n = 2;
    while (await File(dest).exists()) {
      dest = p.join(inbox.path, '${p.basenameWithoutExtension(path)} $n${p.extension(path)}');
      n++;
    }
    return (await File(path).copy(dest)).path;
  }

  /// Every file OffDoc made, newest first, with its stat read off the UI thread.
  static Future<List<(File, FileStat)>> listOutputs() => listWithStats([outputs]);

  /// Files in [dirs] with their stats, newest first. All disk reads are async and run together.
  static Future<List<(File, FileStat)>> listWithStats(List<Directory> dirs) async {
    final files = <File>[];
    for (final d in dirs) {
      if (!await d.exists()) continue;
      await for (final e in d.list()) {
        if (e is File && !p.basename(e.path).startsWith('.')) files.add(e);
      }
    }
    final stats = await Future.wait(files.map((f) => f.stat()));
    final out = [for (var i = 0; i < files.length; i++) (files[i], stats[i])];
    out.sort((a, b) => b.$2.modified.compareTo(a.$2.modified));
    return out;
  }
}

/// Picks files and copies them into scratch space, so every tool works on plain paths.
Future<List<String>> pickFiles({FileType type = FileType.any, List<String>? extensions}) async {
  final picked = await FilePicker.pickFiles(type: extensions != null ? FileType.custom : type, allowedExtensions: extensions);
  if (picked.isEmpty) return const [];
  final dir = await Store.scratch();
  final out = <String>[];
  for (final f in picked) {
    final local = f.path;
    if (local != null && File(local).existsSync()) {
      out.add(local);
      continue;
    }
    final dest = p.join(dir.path, f.name);
    await f.xFile.saveTo(dest);
    out.add(dest);
  }
  return out;
}

/// The line added under a shared file, unless turned off in settings.
const shareNoteText =
    'Made with OffDoc, a free app for PDFs, documents and images that works offline. Files stay on your device. https://slothtechsolutions.com/offdoc/';

/// Asks once, on the first share, whether to add the line about OffDoc, and remembers the answer.
/// Closing the question without answering asks again next time.
Future<void> askShareNote() async {
  final context = appNavigator.currentContext;
  if (context == null) return;
  final yes = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: const Text('Mention OffDoc?'),
      content: const Text(
        'Add this line under the file in messages and emails:\n\n'
        '"$shareNoteText"\n\n'
        'You can change this in Settings.',
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('No thanks')),
        TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Add line')),
      ],
    ),
  );
  if (yes != null) await AppSettings.instance.setShareNote(yes);
}

/// Shares files with their names (and, on iPhone, a preview of the first page) in the share sheet.
Future<void> shareFiles(List<String> paths) async {
  // Phones only: on a computer the share targets are mostly AirDrop, drives and folders, where a
  // line of text would arrive as a stray file.
  final phone = Platform.isIOS || Platform.isAndroid;
  if (phone && AppSettings.instance.shareNote.value == null) await askShareNote();
  final note = phone && AppSettings.instance.shareNote.value == true ? shareNoteText : null;
  if (Platform.isIOS) {
    // Our own share sheet: iOS shows the file's name and first page, and the line goes only to
    // apps that send messages (not into Save to Files, Print or AirDrop).
    try {
      await Native.channel.invokeMethod('share', {'paths': paths, 'text': note});
      return;
    } on MissingPluginException {
      // fall through to the plugin
    }
  }
  final name = paths.length == 1 ? p.basename(paths.first) : '${paths.length} files';
  await SharePlus.instance.share(ShareParams(files: [for (final f in paths) XFile(f)], title: name, subject: name, text: note));
}

/// Opens a file in the app the system picks for it (Finder's / Explorer's default app on desktop).
Future<void> openFile(String path) async {
  if (Host.isDesktop) {
    await launchUrl(Uri.file(path));
    return;
  }
  await OpenFilex.open(path);
}

/// "Save to…": the system save dialog (Files on iPhone, the folder picker on Android).
Future<bool> saveCopy(String path) async {
  final bytes = await File(path).readAsBytes();
  final uri = await FilePicker.saveFile(fileName: p.basename(path), bytes: bytes);
  return uri != null;
}
