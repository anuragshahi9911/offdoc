import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/files.dart';
import '../core/platform.dart';
import 'home.dart';
import 'viewer.dart';

/// The app's navigator, for the desktop menu and keyboard shortcuts (they live above it).
final appNavigator = GlobalKey<NavigatorState>();

/// Routes that use the whole window (documents and pictures). Every other page is held to a
/// readable column on wide windows instead of stretching across the screen.
const viewerRoute = 'viewer';
const readableWidth = 820.0;

/// Window chores the Flutter engine can't do itself (macos/Runner/MainFlutterWindow.swift,
/// windows/runner/flutter_window.cpp).
const _desktop = MethodChannel('offdoc/desktop');

/// Page transitions that also keep pushed pages to a readable width on desktop.
class ReadableTransitions extends PageTransitionsBuilder {
  const ReadableTransitions(this.base);
  final PageTransitionsBuilder base;
  @override
  Widget buildTransitions<T>(PageRoute<T> route, BuildContext context, Animation<double> a, Animation<double> b, Widget child) {
    final wide = MediaQuery.sizeOf(context).width > readableWidth + 40;
    final framed = (!wide || route.isFirst || route.settings.name == viewerRoute)
        ? child
        : ColoredBox(
            color: Theme.of(context).scaffoldBackgroundColor,
            child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: readableWidth), child: child)),
          );
    return base.buildTransitions(route, context, a, b, framed);
  }
}

PageTransitionsTheme desktopTransitions() => const PageTransitionsTheme(builders: {
      TargetPlatform.macOS: ReadableTransitions(FadeForwardsPageTransitionsBuilder()),
      TargetPlatform.windows: ReadableTransitions(FadeForwardsPageTransitionsBuilder()),
      TargetPlatform.linux: ReadableTransitions(FadeForwardsPageTransitionsBuilder()),
    });

/// Open (⌘O / Ctrl+O): one file opens in the viewer, several are offered to the tools,
/// just like files opened from Finder or Explorer.
Future<void> desktopOpen() async {
  final nav = appNavigator.currentState;
  if (nav == null) return;
  final files = await pickFiles();
  final ctx = appNavigator.currentContext;
  if (files.isEmpty || ctx == null || !ctx.mounted) return;
  if (files.length == 1) {
    await openViewer(ctx, files.first);
  } else {
    await showInbox(ctx, files, from: 'Your files');
  }
}

/// Close (⌘W / Ctrl+W): the open page or sheet first, then the window.
Future<void> desktopClose() async {
  final nav = appNavigator.currentState;
  if (nav == null) return;
  if (await nav.maybePop()) return;
  try {
    await _desktop.invokeMethod('closeWindow');
  } catch (_) {}
}

/// Shows a file OffDoc made in Finder or Explorer.
Future<void> revealFile(String path) async {
  try {
    await _desktop.invokeMethod('reveal', {'path': path});
  } catch (_) {}
}

/// The menu bar on macOS, keyboard shortcuts on Windows and Linux.
class DesktopShell extends StatelessWidget {
  const DesktopShell({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!Host.isDesktop) return child;
    if (Platform.isMacOS) {
      return PlatformMenuBar(
        menus: [
          PlatformMenu(label: 'OffDoc', menus: [
            PlatformMenuItemGroup(members: [
              if (PlatformProvidedMenuItem.hasMenu(PlatformProvidedMenuItemType.about))
                const PlatformProvidedMenuItem(type: PlatformProvidedMenuItemType.about),
            ]),
            PlatformMenuItemGroup(members: [
              if (PlatformProvidedMenuItem.hasMenu(PlatformProvidedMenuItemType.servicesSubmenu))
                const PlatformProvidedMenuItem(type: PlatformProvidedMenuItemType.servicesSubmenu),
            ]),
            PlatformMenuItemGroup(members: [
              for (final t in const [
                PlatformProvidedMenuItemType.hide,
                PlatformProvidedMenuItemType.hideOtherApplications,
                PlatformProvidedMenuItemType.showAllApplications,
              ])
                if (PlatformProvidedMenuItem.hasMenu(t)) PlatformProvidedMenuItem(type: t),
            ]),
            if (PlatformProvidedMenuItem.hasMenu(PlatformProvidedMenuItemType.quit))
              const PlatformProvidedMenuItem(type: PlatformProvidedMenuItemType.quit),
          ]),
          PlatformMenu(label: 'File', menus: [
            PlatformMenuItem(label: 'Open…', shortcut: const SingleActivator(LogicalKeyboardKey.keyO, meta: true), onSelected: desktopOpen),
            PlatformMenuItem(label: 'Close', shortcut: const SingleActivator(LogicalKeyboardKey.keyW, meta: true), onSelected: desktopClose),
          ]),
          PlatformMenu(label: 'Window', menus: [
            for (final t in const [
              PlatformProvidedMenuItemType.minimizeWindow,
              PlatformProvidedMenuItemType.zoomWindow,
              PlatformProvidedMenuItemType.toggleFullScreen,
              PlatformProvidedMenuItemType.arrangeWindowsInFront,
            ])
              if (PlatformProvidedMenuItem.hasMenu(t)) PlatformProvidedMenuItem(type: t),
          ]),
        ],
        child: child,
      );
    }
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyO, control: true): () => unawaited(desktopOpen()),
        const SingleActivator(LogicalKeyboardKey.keyW, control: true): () => unawaited(desktopClose()),
      },
      child: Focus(autofocus: true, child: child),
    );
  }
}
