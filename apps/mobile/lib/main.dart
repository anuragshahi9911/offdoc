import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'core/files.dart';
import 'core/platform.dart';
import 'core/settings.dart';
import 'ui/desktop.dart';
import 'ui/home.dart';
import 'ui/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // The PDF engine loads on first use (pdfrx widgets do it themselves): faster start.
  await Store.init();
  await AppSettings.instance.load();
  if (!Host.isDesktop) SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  runApp(const OffDocApp());
}

class OffDocApp extends StatelessWidget {
  const OffDocApp({super.key});

  ThemeData _theme(Brightness b) {
    final t = buildTheme(b);
    return Host.isDesktop ? t.copyWith(pageTransitionsTheme: desktopTransitions()) : t;
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<ThemeMode>(
        valueListenable: AppSettings.instance.themeMode,
        builder: (context, mode, _) => MaterialApp(
          title: 'OffDoc',
          debugShowCheckedModeBanner: false,
          navigatorKey: appNavigator,
          theme: _theme(Brightness.light),
          darkTheme: _theme(Brightness.dark),
          themeMode: mode,
          builder: (context, child) => DesktopShell(child: child ?? const SizedBox()),
          home: const HomeShell(),
        ),
      );
}
