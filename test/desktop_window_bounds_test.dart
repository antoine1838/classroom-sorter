// Position et taille de la fenêtre : ce qui est enregistré et ce qui est repris.
// ignore_for_file: deprecated_member_use

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:window_manager/legacy.dart';

import 'package:plandeclasse/data/repository.dart';
import 'package:plandeclasse/desktop_window.dart';

const _screen = Rect.fromLTWH(0, 0, 1920, 1040);

class _Host extends StatefulWidget {
  const _Host();

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> with DesktopWindowAppState {
  @override
  Repository get desktopWindowRepository => Repository();

  @override
  void initState() {
    super.initState();
    bindDesktopWindowLifecycle(() async {});
  }

  @override
  void dispose() {
    unbindDesktopWindowLifecycle();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const SizedBox();
}

/// Déplace une fenêtre dans l'état donné et rend ce qui a été enregistré.
Future<void> _moveWindow(
  WidgetTester tester, {
  bool minimized = false,
  bool maximized = false,
  Rect bounds = const Rect.fromLTWH(200, 100, 900, 600),
}) async {
  debugDefaultTargetPlatformOverride = TargetPlatform.windows;
  debugWindowStateOverride = () async =>
      (minimized: minimized, maximized: maximized);
  debugWindowBoundsOverride = () async => bounds;
  try {
    await tester.pumpWidget(const _Host());
    for (final listener in windowManager.listeners) {
      listener.onWindowMoved();
    }
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
  } finally {
    debugDefaultTargetPlatformOverride = null;
  }
}

/// Démarre avec [prefs] et dit si la fenêtre a été agrandie.
Future<bool> _start(Map<String, Object> prefs) async {
  SharedPreferences.setMockInitialValues(prefs);
  var maximized = false;
  debugDefaultTargetPlatformOverride = TargetPlatform.windows;
  debugWorkAreasOverride = () => [_screen];
  debugWindowMaximizeOverride = () async => maximized = true;
  await configureDesktopWindowAtStartup();
  // La suite du démarrage n’est pas attendue par window_manager.
  await pumpEventQueue();
  return maximized;
}

void main() {
  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({
      'plandeclasse_window_bounds_v1': '120,80,1100,700',
    });
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    debugWindowStateOverride = null;
    debugWindowBoundsOverride = null;
    debugWorkAreasOverride = null;
    debugWindowMaximizeOverride = null;
  });

  testWidgets('une fenêtre réduite n’enregistre rien', (tester) async {
    await _moveWindow(tester, minimized: true);

    final saved = await Repository().loadWindowBounds();
    expect(saved?.x, 120);
  });

  testWidgets('agrandie : l’état est retenu, pas les dimensions', (
    tester,
  ) async {
    await _moveWindow(tester, maximized: true);

    expect((await Repository().loadWindowBounds())?.width, 1100);
    expect(await Repository().loadWindowMaximized(), isTrue);
  });

  testWidgets('désagrandie : dimensions et état sont mis à jour', (
    tester,
  ) async {
    await Repository().saveWindowMaximized(true);

    await _moveWindow(tester);

    expect((await Repository().loadWindowBounds())?.width, 900);
    expect(await Repository().loadWindowMaximized(), isFalse);
  });

  test('une fenêtre enregistrée agrandie est ré-agrandie', () async {
    expect(await _start({'plandeclasse_window_maximized_v1': 'true'}), isTrue);
    expect(await _start({}), isFalse);
  });

  for (final (name, bounds) in [
    ('hors écran', '9000,9000,1100,700'),
    ('réduite, d’une version antérieure', '-21333,-21333,164,22'),
    ('barre de titre au-dessus de l’écran', '100,-300,1100,700'),
    ('sur l’écran', '120,80,1100,700'),
  ]) {
    test('démarre avec une position $name', () async {
      expect(await _start({'plandeclasse_window_bounds_v1': bounds}), isFalse);
    });
  }

  test('démarre quand les écrans sont illisibles ou inconnus', () async {
    for (final areas in <List<Rect> Function()>[
      () => [],
      () => throw StateError('écrans illisibles'),
    ]) {
      await _start({});
      debugWorkAreasOverride = areas;
      SharedPreferences.setMockInitialValues({
        'plandeclasse_window_bounds_v1': '120,80,1100,700',
      });
      await configureDesktopWindowAtStartup();
    }
  });
}
