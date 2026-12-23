// ignore_for_file: deprecated_member_use

// Mémorisation de la taille et de la position de la fenêtre sur bureau
// (lib/main.dart). window_manager 0.7 s’appuie sur nativeapi : en VM de test,
// on simule les limites via [debugWindowBoundsOverride] et on déclenche les
// rappels [WindowListener] à la main.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:window_manager/legacy.dart';

import 'package:plandeclasse/app_state.dart';
import 'package:plandeclasse/data/repository.dart';
import 'package:plandeclasse/desktop_window.dart';
import 'package:plandeclasse/main.dart';
import 'package:plandeclasse/models/classroom.dart';
import 'package:plandeclasse/l10n/generated/app_localizations.dart';

final fr = lookupAppLocalizations(const Locale('fr'));

typedef _Bounds = ({double x, double y, double width, double height});

class _BlockingRepository extends Repository {
  final saveStarted = Completer<void>();
  final allowSave = Completer<void>();
  List<String>? savedClassNames;

  @override
  Future<void> save(List<ClassGroup> classes) async {
    savedClassNames = classes.map((classGroup) => classGroup.name).toList();
    if (!saveStarted.isCompleted) saveStarted.complete();
    await allowSave.future;
  }
}

class _FailingRepository extends Repository {
  @override
  Future<void> save(List<ClassGroup> classes) async =>
      throw StateError('écriture simulée impossible');
}

/// Hôte minimal dont la question de fermeture lève une erreur.
class _FailingConfirmHost extends StatefulWidget {
  const _FailingConfirmHost();

  @override
  State<_FailingConfirmHost> createState() => _FailingConfirmHostState();
}

class _FailingConfirmHostState extends State<_FailingConfirmHost>
    with DesktopWindowAppState {
  @override
  Repository get desktopWindowRepository => Repository();

  @override
  void initState() {
    super.initState();
    bindDesktopWindowLifecycle(
      () async {},
      confirmClose: () => throw StateError('confirmation impossible'),
    );
  }

  @override
  void dispose() {
    unbindDesktopWindowLifecycle();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox();
}

class _FailingFlushAppState extends AppState {
  @override
  Future<void> flushPendingSaves() async {
    throw StateError('échec de sauvegarde simulé');
  }
}

Future<_Bounds?> _savedBounds(WidgetTester tester) async =>
    tester.runAsync<_Bounds?>(Repository().loadWindowBounds);

/// Exécute [body] avec Windows comme plateforme. flutter_test vérifie à la fin
/// du test que la surcharge a été retirée : elle l’est donc ici, pas dans un
/// `tearDown`, qui passerait trop tard.
Future<void> _onDesktop(
  WidgetTester tester,
  Future<void> Function() body,
) async {
  debugDefaultTargetPlatformOverride = TargetPlatform.windows;
  try {
    await body();
    await tester.pumpWidget(const SizedBox());
  } finally {
    debugDefaultTargetPlatformOverride = null;
    debugWindowBoundsOverride = null;
    debugWindowDestroyOverride = null;
    debugCloseStepTimeout = const Duration(seconds: 5);
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets(
    'sur bureau, redimensionner puis déplacer la fenêtre est mémorisé',
    (tester) => _onDesktop(tester, () async {
      var bounds = const Rect.fromLTWH(10, 20, 900, 600);
      debugWindowBoundsOverride = () async => bounds;
      await tester.pumpWidget(const ClassroomSortApp());
      await tester.pump();

      expect(await _savedBounds(tester), isNull);

      final listener = windowManager.listeners.single;
      listener.onWindowResized();
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );

      expect(await _savedBounds(tester), (
        x: 10.0,
        y: 20.0,
        width: 900.0,
        height: 600.0,
      ));

      bounds = const Rect.fromLTWH(300, 120, 1100, 700);
      listener.onWindowMoved();
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );

      expect(await _savedBounds(tester), (
        x: 300.0,
        y: 120.0,
        width: 1100.0,
        height: 700.0,
      ));
    }),
  );

  testWidgets(
    'fermer l\'application cesse d\'écouter la fenêtre',
    (tester) => _onDesktop(tester, () async {
      debugWindowBoundsOverride = () async =>
          const Rect.fromLTWH(10, 20, 900, 600);
      await tester.pumpWidget(const ClassroomSortApp());
      await tester.pump();

      final listener = windowManager.listeners.single;
      listener.onWindowResized();
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );

      await tester.pumpWidget(const SizedBox());
      await tester.pump();

      expect(windowManager.listeners, isEmpty);
      listener.onWindowMoved();
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );

      expect((await _savedBounds(tester))?.x, 10.0);
    }),
  );

  testWidgets(
    'fermer la fenêtre attend la dernière sauvegarde',
    (tester) => _onDesktop(tester, () async {
      final repository = _BlockingRepository();
      final state = AppState(repository: repository);
      await tester.runAsync(state.init);
      addTearDown(state.dispose);

      var destroyed = false;
      final destroyCalled = Completer<void>();
      debugWindowBoundsOverride = () async =>
          const Rect.fromLTWH(10, 20, 900, 600);
      debugWindowDestroyOverride = () async {
        destroyed = true;
        destroyCalled.complete();
      };

      await tester.pumpWidget(ClassroomSortApp(debugState: state));
      await tester.pump();
      expect(await windowManager.isPreventClose(), isTrue);

      state.addClass('6ème A', fr);
      await tester.runAsync(() => repository.saveStarted.future);

      windowManager.listeners.single.onWindowClose();
      await tester.pump();

      expect(destroyed, isFalse);
      repository.allowSave.complete();
      await tester.runAsync(() => destroyCalled.future);

      expect(destroyed, isTrue);
      expect(repository.savedClassNames, ['6ème A']);
    }),
  );

  testWidgets(
    'une sauvegarde bloquée n\'empêche pas de fermer la fenêtre',
    (tester) => _onDesktop(tester, () async {
      // allowSave n'est jamais complété : l'écriture ne se termine pas.
      final repository = _BlockingRepository();
      final state = AppState(repository: repository);
      await tester.runAsync(state.init);
      addTearDown(state.dispose);

      final reportedErrors = <FlutterErrorDetails>[];
      final previousErrorHandler = FlutterError.onError;
      final destroyCalled = Completer<void>();
      debugCloseStepTimeout = const Duration(milliseconds: 50);
      debugWindowBoundsOverride = () async =>
          const Rect.fromLTWH(10, 20, 900, 600);
      debugWindowDestroyOverride = () async => destroyCalled.complete();
      FlutterError.onError = reportedErrors.add;
      try {
        await tester.pumpWidget(ClassroomSortApp(debugState: state));
        await tester.pump();

        state.addClass('6ème A', fr);
        await tester.runAsync(() => repository.saveStarted.future);

        windowManager.listeners.single.onWindowClose();
        // Le délai tourne dans la zone de temps simulé du test : on avance
        // l'horloge au-delà de debugCloseStepTimeout (une fois par étape).
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump(const Duration(seconds: 1));
        // L'écriture n'est pas terminée : la fermeture demande confirmation.
        await tester.tap(find.text('Close anyway'));
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump(const Duration(milliseconds: 100));
        await tester.runAsync(() => destroyCalled.future);

        expect(destroyCalled.isCompleted, isTrue);
        expect(reportedErrors.map((e) => e.exception), [
          isA<TimeoutException>(),
        ]);
      } finally {
        FlutterError.onError = previousErrorHandler;
      }
    }),
  );

  testWidgets(
    'si la destruction échoue, un nouveau clic sur fermer réessaie',
    (tester) => _onDesktop(tester, () async {
      final state = AppState(repository: Repository());
      await tester.runAsync(state.init);
      addTearDown(state.dispose);

      final reportedErrors = <FlutterErrorDetails>[];
      final previousErrorHandler = FlutterError.onError;
      var attempts = 0;
      var failFirst = true;
      final secondAttempt = Completer<void>();
      final firstFailed = Completer<void>();
      debugWindowBoundsOverride = () async =>
          const Rect.fromLTWH(10, 20, 900, 600);
      debugWindowDestroyOverride = () async {
        attempts++;
        if (failFirst) {
          failFirst = false;
          firstFailed.complete();
          throw StateError('destruction impossible');
        }
        secondAttempt.complete();
      };
      FlutterError.onError = reportedErrors.add;
      try {
        await tester.pumpWidget(ClassroomSortApp(debugState: state));
        await tester.pump();

        final listener = windowManager.listeners.single;
        listener.onWindowClose();
        await tester.runAsync(() => firstFailed.future);
        // Laisse le listener traiter l'erreur avant le second clic.
        await tester.runAsync(() => Future<void>.delayed(Duration.zero));

        listener.onWindowClose();
        await tester.runAsync(() => secondAttempt.future);

        expect(attempts, 2);
        expect(reportedErrors.map((e) => e.exception), [isA<StateError>()]);
      } finally {
        FlutterError.onError = previousErrorHandler;
      }
    }),
  );

  testWidgets(
    'une erreur de sauvegarde est signalée sans bloquer la fermeture',
    (tester) => _onDesktop(tester, () async {
      final state = _FailingFlushAppState();
      await tester.runAsync(state.init);
      addTearDown(state.dispose);

      final reportedErrors = <FlutterErrorDetails>[];
      final previousErrorHandler = FlutterError.onError;
      final destroyCalled = Completer<void>();
      debugWindowBoundsOverride = () async =>
          const Rect.fromLTWH(10, 20, 900, 600);
      debugWindowDestroyOverride = () async => destroyCalled.complete();
      FlutterError.onError = reportedErrors.add;
      try {
        await tester.pumpWidget(ClassroomSortApp(debugState: state));
        await tester.pump();

        windowManager.listeners.single.onWindowClose();
        await tester.runAsync(() => destroyCalled.future);

        expect(reportedErrors, hasLength(1));
        expect(reportedErrors.single.exception, isA<StateError>());
        expect(
          reportedErrors.single.context.toString(),
          contains('avant fermeture'),
        );
      } finally {
        FlutterError.onError = previousErrorHandler;
      }
    }),
  );

  testWidgets(
    'sans override, la sauvegarde utilise getBounds',
    (tester) => _onDesktop(tester, () async {
      debugWindowBoundsOverride = null;
      await tester.pumpWidget(const ClassroomSortApp());
      await tester.pump();

      final listener = windowManager.listeners.single;
      listener.onWindowResized();
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );

      // En VM, getBounds() renvoie (0,0,0,0) : l’important est d’exécuter la branche prod.
      expect(await _savedBounds(tester), (
        x: 0.0,
        y: 0.0,
        width: 0.0,
        height: 0.0,
      ));
    }),
  );

  testWidgets(
    'si la confirmation échoue, la fenêtre se ferme quand même',
    (tester) => _onDesktop(tester, () async {
      final reportedErrors = <FlutterErrorDetails>[];
      final previousErrorHandler = FlutterError.onError;
      final destroyCalled = Completer<void>();
      debugWindowBoundsOverride = () async =>
          const Rect.fromLTWH(10, 20, 900, 600);
      debugWindowDestroyOverride = () async => destroyCalled.complete();
      FlutterError.onError = reportedErrors.add;
      try {
        await tester.pumpWidget(const _FailingConfirmHost());
        windowManager.listeners.single.onWindowClose();
        await tester.runAsync(() => destroyCalled.future);

        expect(reportedErrors.map((e) => e.exception), [isA<StateError>()]);
      } finally {
        FlutterError.onError = previousErrorHandler;
      }
    }),
  );

  testWidgets(
    'après un échec de sauvegarde, fermer demande confirmation',
    (tester) => _onDesktop(tester, () async {
      final state = AppState(repository: _FailingRepository());
      await tester.runAsync(state.init);
      addTearDown(state.dispose);
      var destroyed = 0;
      debugWindowBoundsOverride = () async =>
          const Rect.fromLTWH(10, 20, 900, 600);
      debugWindowDestroyOverride = () async => destroyed++;

      await tester.pumpWidget(ClassroomSortApp(debugState: state));
      await tester.pump();
      state.addClass('6ème A', fr);
      await tester.runAsync(state.flushPendingSaves);
      await tester.pump();

      final listener = windowManager.listeners.single;
      Future<void> close() async {
        listener.onWindowClose();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump(const Duration(seconds: 1));
      }

      await close();
      await tester.tap(find.text('Cancel'));
      await tester.pump(const Duration(seconds: 1));
      expect(destroyed, 0);

      await close();
      await tester.tap(find.text('Close anyway'));
      await tester.pump(const Duration(seconds: 1));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      expect(destroyed, 1);
    }),
  );

  testWidgets('sur mobile, la fenêtre n\'est pas écoutée', (tester) async {
    await tester.pumpWidget(const ClassroomSortApp());
    await tester.pump();

    expect(windowManager.listeners, isEmpty);
    expect(await _savedBounds(tester), isNull);
  });
}
