// Démarrage avec des données partiellement ou totalement illisibles : une
// erreur de lecture doit se voir (bandeau) et ne doit jamais laisser l'écran de
// chargement tourner sans fin, ni conduire à écraser ce qu'on n'a pas pu lire.
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:plandeclasse/app_state.dart';
import 'package:plandeclasse/l10n/delegates.dart';
import 'package:plandeclasse/l10n/generated/app_localizations.dart';
import 'package:plandeclasse/models/classroom.dart';
import 'package:plandeclasse/models/room.dart';
import 'package:plandeclasse/models/saved_room.dart';
import 'package:plandeclasse/screens/home_screen.dart';

final fr = lookupAppLocalizations(const Locale('fr'));

const _classesKey = 'plandeclasse_classes_v1';
const _roomsKey = 'plandeclasse_saved_rooms_v1';
const _tutorialSeenKey = 'plandeclasse_tutorial_seen_v1';

Map<String, dynamic> _classWithBrokenSnapshot(String id) => {
  ...ClassGroup(id: id, name: 'Classe $id').toJson(),
  'snapshots': [
    {
      'id': 's',
      'label': 'Trimestre 1',
      'createdAt': 'pas une date',
      'schemaVersion': 1,
      'classData': <String, dynamic>{},
    },
  ],
};

Map<String, dynamic> _unreadableClass(String id) => {
  ...ClassGroup(id: id, name: 'Cassée $id').toJson(),
  'id': 42,
};

String _partialClasses(int broken) => jsonEncode([
  ClassGroup(id: 'a', name: '6ème A').toJson(),
  for (var i = 0; i < broken; i++) _unreadableClass('b$i'),
]);

String _classesWithBrokenSnapshots(int broken) => jsonEncode([
  ClassGroup(id: 'a', name: '6ème A').toJson(),
  for (var i = 0; i < broken; i++) _classWithBrokenSnapshot('b$i'),
]);

void main() {
  group('AppState.init', () {
    test('des classes illisibles sont comptées et signalées', () async {
      SharedPreferences.setMockInitialValues({_classesKey: _partialClasses(2)});
      final state = AppState();

      await state.init();

      expect(state.loading, isFalse);
      expect(state.classes.map((c) => c.name), ['6ème A']);
      expect(state.skippedClassCount, 2);
      expect(state.persistenceNotices, [PersistenceNotice.classesPartial]);
      expect(state.persistenceMessageIsError, isTrue);
      expect(state.loadFailed, isFalse);
    });

    test(
      'des archives illisibles sont comptées sans écarter leur classe',
      () async {
        SharedPreferences.setMockInitialValues({
          _classesKey: _classesWithBrokenSnapshots(2),
        });
        final state = AppState();

        await state.init();

        expect(state.classes.map((c) => c.name), [
          '6ème A',
          'Classe b0',
          'Classe b1',
        ]);
        expect(state.classes.expand((c) => c.snapshots), isEmpty);
        expect(state.skippedClassCount, 0);
        expect(state.loadedClassCleanup.snapshotsRemoved, 2);
        expect(state.persistenceNotices, [PersistenceNotice.classesCleaned]);
        expect(state.persistenceMessageIsError, isTrue);
      },
    );

    test('le nettoyage est réécrit : le bandeau ne revient pas au lancement suivant', () async {
      final original = _classesWithBrokenSnapshots(2);
      SharedPreferences.setMockInitialValues({_classesKey: original});

      final first = AppState();
      await first.init();
      await first.flushPendingSaves();
      expect(first.persistenceNotices, [PersistenceNotice.classesCleaned]);

      final second = AppState();
      await second.init();

      expect(second.persistenceNotices, isEmpty);
      expect(second.loadedClassCleanup.isEmpty, isTrue);
      expect(second.classes.map((c) => c.name), [
        '6ème A',
        'Classe b0',
        'Classe b1',
      ]);
      // Les données d'origine restent récupérables dans la copie dédiée.
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('plandeclasse_classes_v1_corrupt'), original);
    });

    test(
      'un stockage illisible ne laisse pas le chargement tourner sans fin',
      () async {
        // Un entier là où l'application a toujours écrit du texte : la lecture
        // lève. Avant, `init()` n'était pas protégé et `loading` restait vrai.
        SharedPreferences.setMockInitialValues({_classesKey: 42});
        final state = AppState();

        await state.init();

        expect(state.loading, isFalse);
        expect(state.loadFailed, isTrue);
        expect(state.classes, isEmpty);
        expect(state.persistenceNotices, [PersistenceNotice.loadFailed]);
        expect(state.persistenceMessageIsError, isTrue);
      },
    );

    test('après un échec de lecture, rien n\'écrase les données', () async {
      SharedPreferences.setMockInitialValues({_classesKey: 42});
      final state = AppState();
      await state.init();

      state.addClass('Nouvelle classe', fr);
      await state.flushPendingSaves();
      final prefs = await SharedPreferences.getInstance();

      expect(
        prefs.get(_classesKey),
        42,
        reason: 'la valeur que l\'on n\'a pas pu lire doit rester en place',
      );
      expect(state.persistenceNotices, [PersistenceNotice.loadFailed]);
    });

    test(
      'après un échec de lecture, les réglages restent enregistrés',
      () async {
        SharedPreferences.setMockInitialValues({_classesKey: 42});
        final state = AppState();
        await state.init();

        state.setThemePreference(ThemePreference.dark);
        await state.flushPendingSaves();
        final prefs = await SharedPreferences.getInstance();

        expect(prefs.getString('plandeclasse_theme_preference_v1'), 'dark');
      },
    );

    test('des données saines ne produisent aucun avertissement', () async {
      SharedPreferences.setMockInitialValues({_classesKey: _partialClasses(0)});
      final state = AppState();

      await state.init();

      expect(state.persistenceNotices, isEmpty);
      expect(state.skippedClassCount, 0);
      expect(state.loadedClassCleanup.isEmpty, isTrue);
      expect(state.loadFailed, isFalse);
    });
  });

  group('bandeau de l\'accueil', () {
    Future<void> pumpHome(
      WidgetTester tester,
      Map<String, Object> prefs, {
      Locale locale = const Locale('fr'),
    }) async {
      SharedPreferences.setMockInitialValues({
        _tutorialSeenKey: true,
        ...prefs,
      });
      final state = AppState();
      await tester.runAsync(state.init);
      await tester.pumpWidget(
        MaterialApp(
          locale: locale,
          localizationsDelegates: appLocalizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: HomeScreen(state: state),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('une classe illisible : le texte la compte (singulier)', (
      tester,
    ) async {
      await pumpHome(tester, {_classesKey: _partialClasses(1)});

      expect(
        find.textContaining('1 classe était illisible et n’a pas été chargée'),
        findsOneWidget,
      );
      expect(find.textContaining('Les autres sont intactes'), findsOneWidget);
    });

    testWidgets(
      'plusieurs classes illisibles : le texte les compte (pluriel)',
      (tester) async {
        await pumpHome(tester, {_classesKey: _partialClasses(3)});

        expect(
          find.textContaining(
            '3 classes étaient illisibles et n’ont pas été chargées',
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets('une archive illisible : la classe reste affichée', (
      tester,
    ) async {
      await pumpHome(tester, {_classesKey: _classesWithBrokenSnapshots(1)});

      expect(find.textContaining('1 archive illisible'), findsOneWidget);
      expect(
        find.textContaining('Les classes concernées restent disponibles'),
        findsOneWidget,
      );
      expect(find.text('Classe b0'), findsOneWidget);
    });

    testWidgets('plusieurs archives illisibles sont comptées en anglais', (
      tester,
    ) async {
      await pumpHome(tester, {
        _classesKey: _classesWithBrokenSnapshots(2),
      }, locale: const Locale('en'));

      expect(find.textContaining('2 unreadable archives'), findsOneWidget);
      expect(
        find.textContaining('The affected classes remain available'),
        findsOneWidget,
      );
    });

    testWidgets('une salle enregistrée illisible : le texte la compte', (
      tester,
    ) async {
      await pumpHome(tester, {
        _roomsKey: jsonEncode([
          SavedRoom(
            id: 'a',
            name: 'B204',
            room: Room(rows: 2, cols: 2),
          ).toJson(),
          {'id': 'b', 'name': 'Cassée', 'room': 'pas une salle'},
        ]),
      });

      expect(
        find.textContaining(
          '1 salle enregistrée était illisible et n’a pas été chargée',
        ),
        findsOneWidget,
      );
    });

    testWidgets('en anglais aussi', (tester) async {
      await pumpHome(tester, {
        _classesKey: _partialClasses(2),
      }, locale: const Locale('en'));

      expect(
        find.textContaining('2 classes were unreadable and were not loaded'),
        findsOneWidget,
      );
    });

    testWidgets(
      'un stockage illisible : le texte explique que rien ne sera écrit',
      (tester) async {
        await pumpHome(tester, {_classesKey: 42});

        expect(find.textContaining('Pour ne pas les écraser'), findsOneWidget);
        expect(find.text('Mes classes'), findsOneWidget);
      },
    );
  });
}
