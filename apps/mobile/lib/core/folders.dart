import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import 'files.dart';
import 'native.dart';

/// A folder the person linked to OffDoc with the system folder picker. OffDoc keeps only a
/// reference (an iOS bookmark, an Android folder grant), never a copy of what's inside.
class LinkedFolder {
  LinkedFolder({required this.ref, required this.name, required this.added});
  factory LinkedFolder.fromJson(Map<String, Object?> j) =>
      LinkedFolder(ref: j['ref']! as String, name: j['name']! as String, added: DateTime.fromMillisecondsSinceEpoch(j['added']! as int));
  String ref;
  final String name;
  final DateTime added;
  Map<String, Object?> toJson() => {'ref': ref, 'name': name, 'added': added.millisecondsSinceEpoch};
}

/// One document inside a linked folder, as listed (not yet opened).
class LinkedFile {
  LinkedFile(Map<Object?, Object?> m)
      : id = m['id']! as String,
        name = m['name']! as String,
        sub = (m['folder'] as String?) ?? '',
        size = (m['size'] as num?)?.toInt() ?? 0,
        modified = DateTime.fromMillisecondsSinceEpoch((m['modified'] as num?)?.toInt() ?? 0),
        path = m['path'] as String?;
  final String id, name, sub;
  final int size;
  final DateTime modified;

  /// iOS: the file's own path (read in place). Android: null until opened.
  final String? path;
}

class Folders extends ChangeNotifier {
  Folders._();
  static final instance = Folders._();
  static MethodChannel get _ch => Native.channel;

  final List<LinkedFolder> folders = [];
  bool loaded = false;
  File get _file => File(p.join(Store.notes.parent.path, 'linked_folders.json'));

  Future<void> load() async {
    if (loaded) return;
    try {
      if (await _file.exists()) {
        final list = jsonDecode(await _file.readAsString()) as List;
        folders
          ..clear()
          ..addAll(list.map((e) => LinkedFolder.fromJson((e as Map).cast())));
      }
    } catch (_) {}
    loaded = true;
    notifyListeners();
  }

  Future<void> _save() => _file.writeAsString(jsonEncode([for (final f in folders) f.toJson()]));

  /// Shows the system folder picker. Null when the person cancels.
  Future<LinkedFolder?> link() async {
    final Map<Object?, Object?>? m;
    try {
      m = await _ch.invokeMethod<Map<Object?, Object?>>('pickFolder');
    } on PlatformException catch (e) {
      throw JobFailure(e.code, e.message ?? 'Couldn\'t link this folder.');
    }
    if (m == null) return null;
    final f = LinkedFolder(ref: m['ref']! as String, name: m['name']! as String, added: DateTime.now());
    // Linking the same folder twice keeps one entry.
    folders
      ..removeWhere((x) => x.name == f.name && x.ref == f.ref)
      ..add(f);
    await _save();
    notifyListeners();
    return f;
  }

  Future<void> unlink(LinkedFolder f) async {
    folders.remove(f);
    await _save();
    notifyListeners();
    try {
      await _ch.invokeMethod('unlinkFolder', {'ref': f.ref});
    } catch (_) {}
  }

  /// The documents in [f], newest first, listed on a background thread. [lost] means access to
  /// the folder is gone (moved, deleted, or permission revoked) and it should be linked again.
  Future<({List<LinkedFile> files, bool lost})> list(LinkedFolder f) async {
    final Map<Object?, Object?> m;
    try {
      m = (await _ch.invokeMethod<Map<Object?, Object?>>('listFolder', {'ref': f.ref}))!;
    } on PlatformException catch (e) {
      throw JobFailure(e.code, e.message ?? 'Couldn\'t read this folder.');
    }
    final fresh = m['ref'] as String?;
    if (fresh != null && fresh != f.ref) {
      f.ref = fresh;
      await _save();
    }
    return (files: [for (final x in (m['files'] as List? ?? const [])) LinkedFile(x as Map)], lost: m['lost'] == true);
  }

  /// A path OffDoc can read: the original on iOS, a cached copy on Android.
  Future<String> open(LinkedFolder f, LinkedFile x) async {
    try {
      return (await _ch.invokeMethod<String>('openLinked', {
        'ref': f.ref,
        'id': x.id,
        'path': x.path,
        'name': x.name,
        'size': x.size,
        'modified': x.modified.millisecondsSinceEpoch,
      }))!;
    } on PlatformException catch (e) {
      throw JobFailure(e.code, e.message ?? 'Couldn\'t open this file.');
    }
  }
}
