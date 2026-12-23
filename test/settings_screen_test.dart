// Écran Réglages : le choix de vue Élèves doit se refléter dans l'état global
// et être persisté (c'est le même réglage que le raccourci dans l'onglet Élèves).
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:plandeclasse/app_state.dart';
import 'package:plandeclasse/l10n/delegates.dart';
import 'package:plandeclasse/l10n/generated/app_localizations.dart';
import 'package:plandeclasse/models/student.dart';
import 'package:plandeclasse/screens/settings_screen.dart';
import 'package:plandeclasse/services/plan_file_service.dart';

final fr = lookupAppLocalizations(const Locale('fr'));

Future<AppState> _pump(WidgetTester tester) async {
  final state = AppState();
  await state.init();
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('fr'),
      localizationsDelegates: appLocalizationDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: SettingsScreen(state: state),
    ),
  );
  await tester.pumpAndSettle();
  return state;
}

Future<void> _pumpEnglishSettings(WidgetTester tester, AppState state) =>
    tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: appLocalizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: SettingsScreen(state: state),
      ),
    );

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('affiche les deux vues, Complète sélectionnée par défaut', (
    t,
  ) async {
    final state = await _pump(t);

    expect(
      find.byWidgetPredicate((widget) {
        return widget is SafeArea && !widget.top && widget.bottom;
      }),
      findsOneWidget,
      reason: 'les réglages restent accessibles au-dessus de la navigation',
    );
    expect(find.text('Réglages'), findsOneWidget);
    expect(find.text('Vue Élèves'), findsOneWidget);
    expect(find.text('Complète'), findsOneWidget);
    expect(find.text('Compacte'), findsOneWidget);
    expect(state.studentsViewMode, StudentsViewMode.complete);
  });

  testWidgets('choisir Compacte met à jour l\'état global', (t) async {
    final state = await _pump(t);

    await t.tap(find.text('Compacte'));
    await t.pumpAndSettle();

    expect(state.studentsViewMode, StudentsViewMode.compact);

    // Le bouton segmenté doit refléter le nouveau choix.
    final button = t.widget<SegmentedButton<StudentsViewMode>>(
      find.byType(SegmentedButton<StudentsViewMode>),
    );
    expect(button.selected, {StudentsViewMode.compact});

    // La persistance elle-même est vérifiée dans app_state_test.dart : ici on
    // ne teste que l'écran. (Attendre une écriture réelle dans un testWidgets
    // demanderait runAsync, l'horloge y étant factice.)
  });

  testWidgets('revenir à Complète refonctionne', (t) async {
    final state = await _pump(t);

    await t.tap(find.text('Compacte'));
    await t.pumpAndSettle();
    await t.tap(find.text('Complète'));
    await t.pumpAndSettle();

    expect(state.studentsViewMode, StudentsViewMode.complete);
  });

  testWidgets(
    'affiche les 5 palettes de couleurs, vert canard/corail sélectionnée par défaut',
    (t) async {
      final state = await _pump(t);

      expect(find.text('Couleurs garçon / fille'), findsOneWidget);
      for (final label in const [
        'Violet / ambre',
        'Vert canard / corail',
        'Bleu / rose',
        'Bleu / orange',
        'Vert / rose',
      ]) {
        expect(find.text(label), findsOneWidget);
      }

      final chip = t.widget<ChoiceChip>(
        find.ancestor(
          of: find.text('Vert canard / corail'),
          matching: find.byType(ChoiceChip),
        ),
      );
      expect(chip.selected, isTrue);
      expect(state.genderColorPalette, GenderColorPalette.tealCorail);
    },
  );

  testWidgets('choisir une palette met à jour l\'état global', (t) async {
    final state = await _pump(t);

    await t.tap(find.text('Vert / rose'));
    await t.pumpAndSettle();

    expect(state.genderColorPalette, GenderColorPalette.vertRose);
  });

  testWidgets('choisir English met à jour la préférence de langue', (t) async {
    final state = await _pump(t);

    await t.tap(find.text('English'));
    await t.pumpAndSettle();

    expect(state.localePreference, LocalePreference.english);
    expect(state.locale?.languageCode, 'en');
  });

  testWidgets('choisir Sombre met à jour la préférence de thème', (t) async {
    final state = await _pump(t);

    expect(find.text('Thème'), findsOneWidget);
    await t.scrollUntilVisible(find.text('Sombre'), 200);
    expect(find.text('Clair'), findsOneWidget);
    expect(find.text('Sombre'), findsOneWidget);

    await t.tap(find.text('Sombre'));
    await t.pumpAndSettle();

    expect(state.themePreference, ThemePreference.dark);
    expect(state.themeMode, ThemeMode.dark);
  });

  testWidgets('les réglages sont affichés en anglais', (t) async {
    final state = AppState();
    await state.init();

    await _pumpEnglishSettings(t, state);
    await t.pumpAndSettle();

    expect(find.text('Settings'), findsOneWidget);
    expect(find.text('Language'), findsOneWidget);
    expect(find.text('Theme'), findsOneWidget);
    expect(find.text('Students view'), findsOneWidget);
  });

  testWidgets('les 5 palettes tiennent sur un écran étroit sans débordement', (
    t,
  ) async {
    t.view.devicePixelRatio = 1.0;
    t.view.physicalSize = const Size(320, 800);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);

    await _pump(t);

    expect(t.takeException(), isNull);
  });

  group('copie de récupération', () {
    Future<List<(String, String)>> open(
      WidgetTester tester, {
      bool fail = false,
    }) async {
      final saved = <(String, String)>[];
      final state = AppState();
      await state.init();
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('fr'),
          localizationsDelegates: appLocalizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: SettingsScreen(
            state: state,
            planFileService: PlanFileService(
              saveFile: (_, name, bytes) async {
                if (fail) throw StateError('disque plein');
                saved.add((name, utf8.decode(bytes)));
                return true;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return saved;
    }

    Future<void> export(WidgetTester tester) async {
      final tile = find.text('Exporter la copie de récupération');
      await tester.scrollUntilVisible(tile, 200);
      await tester.tap(tile);
      await tester.pumpAndSettle();
      await tester.tap(
        find.widgetWithText(FilledButton, 'Exporter la copie de récupération'),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('absente tant qu’aucune donnée n’a été mise de côté', (
      t,
    ) async {
      await open(t);

      expect(find.text('Données'), findsNothing);
    });

    testWidgets('exportée telle quelle, après avertissement', (t) async {
      SharedPreferences.setMockInitialValues({
        'plandeclasse_classes_v1': 'JSON cassé',
      });
      final saved = await open(t);

      await export(t);

      expect(saved.single.$1, 'plan-de-classe-recuperation.json');
      expect(
        (jsonDecode(saved.single.$2) as Map<String, dynamic>)['classes'],
        'JSON cassé',
      );
      expect(find.text('Fichier exporté.'), findsOneWidget);
    });

    testWidgets('un échec est signalé', (t) async {
      SharedPreferences.setMockInitialValues({
        'plandeclasse_saved_rooms_v1': 'JSON cassé',
      });
      await open(t, fail: true);

      await export(t);

      expect(find.text('L’export a échoué. Réessayez.'), findsOneWidget);
    });
  });

  testWidgets('toutes les classes s’exportent puis se réimportent', (t) async {
    final saved = <(String, String)>[];
    final service = PlanFileService(
      saveFile: (_, name, bytes) async {
        saved.add((name, utf8.decode(bytes)));
        return true;
      },
    );
    final state = AppState();
    await state.init();
    state.addClass('6ème A', fr);
    state.addSavedRoom('Labo', state.classes.single.room);
    await state.flushPendingSaves();
    await t.pumpWidget(
      MaterialApp(
        locale: const Locale('fr'),
        localizationsDelegates: appLocalizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: SettingsScreen(state: state, planFileService: service),
      ),
    );
    await t.pumpAndSettle();

    final tile = find.text('Exporter toutes les classes');
    await t.scrollUntilVisible(tile, 200);
    await t.tap(tile);
    await t.pumpAndSettle();
    await t.tap(
      find.widgetWithText(FilledButton, 'Exporter toutes les classes'),
    );
    await t.pumpAndSettle();

    expect(saved.single.$1, 'plan-de-classe-sauvegarde.planclasse');
    final read = service.decodeFile(saved.single.$2);
    state.restoreBackup(read.classes, read.savedRooms);
    await state.flushPendingSaves();

    expect(state.classes.map((c) => c.name), ['6ème A', '6ème A 2']);
    expect(state.classes.map((c) => c.id).toSet(), hasLength(2));
    expect(state.savedRooms.map((r) => r.id).toSet(), hasLength(2));
  });

  test('une sauvegarde abîmée ou d’une autre version est refusée', () {
    final service = PlanFileService();
    for (final source in [
      '{"format":"plandeclasse.backup","schemaVersion":2}',
      '{"format":"plandeclasse.backup","schemaVersion":1,"classes":[1]}',
      'pas du JSON',
    ]) {
      expect(
        () => service.decodeFile(source),
        throwsFormatException,
        reason: source,
      );
    }
  });
}
