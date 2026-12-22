// bridge legacy window_manager 0.7 : migration vers l'API nativeapi hors scope.
// ignore_for_file: deprecated_member_use

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:nativeapi/nativeapi.dart' show DisplayManager;
import 'package:window_manager/legacy.dart';

import 'package:plandeclasse/data/repository.dart';
import 'package:plandeclasse/platform/is_desktop.dart';

const _kDefaultWindowSize = Size(1280, 800);

/// En tests widget, nativeapi n’est pas chargée : ce hook évite `getBounds()`
/// toujours à zéro.
@visibleForTesting
Future<Rect> Function()? debugWindowBoundsOverride;

/// Remplacent les lectures natives de l'état de la fenêtre et des écrans, et
/// l'agrandissement.
@visibleForTesting
Future<({bool minimized, bool maximized})> Function()? debugWindowStateOverride;

@visibleForTesting
List<Rect> Function()? debugWorkAreasOverride;

@visibleForTesting
Future<void> Function()? debugWindowMaximizeOverride;

/// Remplace la destruction native dans les tests pour observer le moment exact
/// où la fermeture est enfin autorisée.
@visibleForTesting
Future<void> Function()? debugWindowDestroyOverride;

/// Délai maximal accordé à chaque étape de sauvegarde avant fermeture : une
/// écriture bloquée ne doit pas empêcher de fermer la fenêtre.
const _kCloseStepTimeout = Duration(seconds: 5);

@visibleForTesting
Duration debugCloseStepTimeout = _kCloseStepTimeout;

/// Partie de la barre de titre qui doit rester visible pour pouvoir saisir la
/// fenêtre à la souris.
const _kTitleBarHeight = 32.0;
const _kMinVisibleWidth = 100.0;
const _kMinVisibleHeight = 16.0;

/// Sans écran connu, la position enregistrée est crue sur parole.
bool _isReachable(Rect window) {
  final List<Rect> areas;
  try {
    areas = debugWorkAreasOverride?.call() ?? _workAreas();
  } catch (_) {
    return true;
  }
  if (areas.isEmpty) return true;
  final titleBar = Rect.fromLTWH(
    window.left,
    window.top,
    window.width,
    _kTitleBarHeight,
  );
  return areas.any((area) {
    final visible = area.intersect(titleBar);
    return visible.width >= _kMinVisibleWidth &&
        visible.height >= _kMinVisibleHeight;
  });
}

// coverage:ignore-start
List<Rect> _workAreas() => [
  for (final display in DisplayManager.instance.getAll())
    Rect.fromLTWH(
      display.workArea.x,
      display.workArea.y,
      display.workArea.width,
      display.workArea.height,
    ),
];
// coverage:ignore-end

Future<void> configureDesktopWindowAtStartup() async {
  if (!isDesktopNativeApp) return;
  await windowManager.ensureInitialized();
  final repository = Repository();
  final stored = await repository.loadWindowBounds();
  final maximized = await repository.loadWindowMaximized();
  // Un écran débranché depuis, ou une position fictive enregistrée par une
  // version antérieure : retour à la taille par défaut.
  final saved =
      stored != null &&
          _isReachable(
            Rect.fromLTWH(stored.x, stored.y, stored.width, stored.height),
          )
      ? stored
      : null;
  await windowManager.waitUntilReadyToShow(
    WindowOptions(
      size: saved == null
          ? _kDefaultWindowSize
          : Size(saved.width, saved.height),
      title: 'Plan de classe',
    ),
    () async {
      if (saved != null) {
        await windowManager.setPosition(Offset(saved.x, saved.y));
      }
      await windowManager.show();
      if (maximized) {
        await (debugWindowMaximizeOverride ?? windowManager.maximize)();
      }
      await windowManager.focus();
    },
  );
}

mixin DesktopWindowAppState<T extends StatefulWidget> on State<T> {
  Repository get desktopWindowRepository;

  _DesktopWindowPersistenceListener? _desktopWindowListener;

  /// [confirmClose] est appelé après la dernière sauvegarde : répondre faux
  /// garde la fenêtre ouverte.
  void bindDesktopWindowLifecycle(
    Future<void> Function() flushPendingSaves, {
    FutureOr<bool> Function()? confirmClose,
  }) {
    if (!isDesktopNativeApp) return;
    _desktopWindowListener ??= _DesktopWindowPersistenceListener(
      desktopWindowRepository,
      flushPendingSaves,
      confirmClose,
    );
    windowManager.addListener(_desktopWindowListener!);
    // Le bouton de fermeture déclenche désormais onWindowClose ; le listener
    // détruira réellement la fenêtre une fois les écritures terminées.
    unawaited(windowManager.setPreventClose(true));
  }

  void unbindDesktopWindowLifecycle() {
    if (!isDesktopNativeApp || _desktopWindowListener == null) return;
    windowManager.removeListener(_desktopWindowListener!);
    _desktopWindowListener = null;
    unawaited(windowManager.setPreventClose(false));
  }
}

class _DesktopWindowPersistenceListener with WindowListener {
  _DesktopWindowPersistenceListener(
    this._repository,
    this._flushPendingSaves,
    this._confirmClose,
  );

  final Repository _repository;
  final Future<void> Function() _flushPendingSaves;
  final FutureOr<bool> Function()? _confirmClose;
  bool _closing = false;

  Future<void> _save() async {
    final state = debugWindowStateOverride != null
        ? await debugWindowStateOverride!()
        : (
            minimized: await windowManager.isMinimized(),
            maximized: await windowManager.isMaximized(),
          );
    // Réduite, Windows annonce une position et une taille fictives.
    if (state.minimized) return;
    await _repository.saveWindowMaximized(state.maximized);
    if (state.maximized) return;
    final bounds = debugWindowBoundsOverride != null
        ? await debugWindowBoundsOverride!()
        : await windowManager.getBounds();
    await _repository.saveWindowBounds(
      bounds.left,
      bounds.top,
      bounds.width,
      bounds.height,
    );
  }

  @override
  void onWindowResized() => unawaited(_save());

  @override
  void onWindowMoved() => unawaited(_save());

  @override
  void onWindowClose() {
    if (_closing) return;
    _closing = true;
    unawaited(_closeAfterSaving());
  }

  Future<void> _closeAfterSaving() async {
    await _attempt(
      _flushPendingSaves,
      'pendant la sauvegarde des données avant fermeture',
    );
    var confirmed = true;
    try {
      // Sans rien à demander, la réponse est immédiate : aucune attente.
      final answer = _confirmClose?.call() ?? true;
      confirmed = answer is bool ? answer : await answer;
    } catch (error, stackTrace) {
      // Ne jamais enfermer l'utilisateur parce que la question a échoué.
      _report(error, stackTrace, 'pendant la confirmation de fermeture');
    }
    if (!confirmed) {
      _closing = false;
      return;
    }
    await _attempt(
      _save,
      'pendant la sauvegarde de la fenêtre avant fermeture',
    );
    try {
      await (debugWindowDestroyOverride ?? windowManager.destroy)();
    } catch (error, stackTrace) {
      // La fenêtre est toujours ouverte : on autorise un nouveau clic sur le
      // bouton de fermeture au lieu de l'ignorer pour toujours.
      _closing = false;
      _report(error, stackTrace, 'pendant la fermeture de la fenêtre');
    }
  }

  Future<void> _attempt(Future<void> Function() action, String context) async {
    try {
      await action().timeout(debugCloseStepTimeout);
    } catch (error, stackTrace) {
      _report(error, stackTrace, context);
    }
  }

  void _report(Object error, StackTrace stackTrace, String context) {
    FlutterError.reportError(
      FlutterErrorDetails(
        exception: error,
        stack: stackTrace,
        library: 'Plan de classe',
        context: ErrorDescription(context),
      ),
    );
  }
}
