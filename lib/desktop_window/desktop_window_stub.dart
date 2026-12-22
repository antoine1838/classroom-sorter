import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:plandeclasse/data/repository.dart';

/// Sur Web, aucune liaison `window_manager` (non compilable par dart2js).
@visibleForTesting
Future<Rect> Function()? debugWindowBoundsOverride;

@visibleForTesting
Future<void> Function()? debugWindowDestroyOverride;

@visibleForTesting
Future<({bool minimized, bool maximized})> Function()? debugWindowStateOverride;

@visibleForTesting
List<Rect> Function()? debugWorkAreasOverride;

@visibleForTesting
Future<void> Function()? debugWindowMaximizeOverride;

@visibleForTesting
Duration debugCloseStepTimeout = const Duration(seconds: 5);

Future<void> configureDesktopWindowAtStartup() async {}

mixin DesktopWindowAppState<T extends StatefulWidget> on State<T> {
  /// Référence au [Repository] pour persister les dimensions de fenêtre.
  Repository get desktopWindowRepository;

  void bindDesktopWindowLifecycle(
    Future<void> Function() flushPendingSaves, {
    FutureOr<bool> Function()? confirmClose,
  }) {}

  void unbindDesktopWindowLifecycle() {}
}
