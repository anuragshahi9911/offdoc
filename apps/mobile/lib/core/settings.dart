import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// The app's version, stamped in by the build (scripts/build-app.sh); "dev" for local runs.
const appVersion = String.fromEnvironment('OFFDOC_VERSION', defaultValue: 'dev');

/// Small preferences kept in a file on this device. The appearance, guides already seen, and the share line.
class AppSettings {
  AppSettings._();
  static final instance = AppSettings._();

  /// Light, dark, or follow the phone (the default).
  final themeMode = ValueNotifier<ThemeMode>(ThemeMode.system);

  /// One-time guides already shown (for example the page editor's gesture guide).
  final Set<String> tipsSeen = {};

  /// Add a short line about OffDoc when sharing a file: null until the person is asked (on their
  /// first share), then their answer, which Settings can change.
  final shareNote = ValueNotifier<bool?>(null);

  Future<File> get _file async => File(p.join((await getApplicationSupportDirectory()).path, 'settings.json'));

  Future<void> load() async {
    try {
      final f = await _file;
      if (!f.existsSync()) return;
      final j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
      themeMode.value = switch (j['theme']) {
        'light' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        _ => ThemeMode.system,
      };
      shareNote.value = j['shareNote'] is bool ? j['shareNote'] as bool : null;
      tipsSeen.addAll([for (final x in (j['tips'] as List?) ?? const []) '$x']);
    } catch (_) {
      // A damaged settings file just means defaults.
    }
  }

  Future<void> setTheme(ThemeMode m) async {
    themeMode.value = m;
    await _save();
  }

  Future<void> setShareNote(bool on) async {
    shareNote.value = on;
    await _save();
  }

  Future<void> markTipSeen(String id) async {
    if (tipsSeen.add(id)) await _save();
  }

  Future<void> _save() async {
    try {
      final f = await _file;
      await f.writeAsString(jsonEncode({'theme': themeMode.value.name, 'tips': tipsSeen.toList(), 'shareNote': shareNote.value}));
    } catch (_) {
      // Not saved (no storage): the choice still holds for this session.
    }
  }
}
