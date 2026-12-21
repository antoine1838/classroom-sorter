// Écran d'accueil : liste des classes, création, suppression, accès aux
// réglages et à la classe de démo.
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:plandeclasse/app_state.dart';
import 'package:plandeclasse/l10n/delegates.dart';
import 'package:plandeclasse/l10n/generated/app_localizations.dart';
import 'package:plandeclasse/l10n/generated/app_localizations_en.dart';
import 'package:plandeclasse/models/classroom.dart';
import 'package:plandeclasse/models/room.dart';
import 'package:plandeclasse/models/student.dart';
import 'package:plandeclasse/screens/class_editor_screen.dart';
import 'package:plandeclasse/screens/faq_screen.dart';
import 'package:plandeclasse/screens/home_screen.dart';
import 'package:plandeclasse/screens/settings_screen.dart';
import 'package:plandeclasse/services/plan_file_service.dart';

ClassGroup _cls(String name, {int students = 2, int rows = 2, int cols = 3}) =>
    ClassGroup(
      id: name,
      name: name,
      room: Room(rows: rows, cols: cols),
      students: [for (var i = 0; i < students; i++) Student(id: '$name$i')],
    );

/// Laisse tourner la boucle asynchrone réelle jusqu'à ce que [done] soit vrai.
///
/// La classe de démo est lue depuis un asset : c'est une vraie E/S, que
/// `pumpAndSettle` n'attend pas (il ne traite que frames et minuteurs de
/// l'horloge factice). Une attente de durée fixe marcherait une fois sur deux —
/// on attend donc la condition elle-même.
Future<void> _settleUntil(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 100 && !done(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
  }
  await tester.pumpAndSettle();
}

Future<void> _finishTutorial(WidgetTester tester) async {
  for (var index = 0; index < 3; index++) {
    await tester.tap(find.text('Suivant'));
    await tester.pumpAndSettle();
  }
  await tester.tap(find.text('Fermer'));
  await tester.pumpAndSettle();
}

/// Monte l'accueil. [initialised] à false laisse l'état en cours de chargement.
Future<AppState> _pump(
  WidgetTester tester, {
  List<ClassGroup> classes = const [],
  bool initialised = true,
  PlanFileService? planFileService,
  Locale locale = const Locale('fr'),
}) async {
  await tester.binding.setSurfaceSize(const Size(1000, 1400));
  addTearDown(() => tester.binding.setSurfaceSize(null));

  final state = AppState();
  if (initialised) await state.init();
  state.classes.addAll(classes);

  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      localizationsDelegates: appLocalizationDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: HomeScreen(state: state, planFileService: planFileService),
    ),
  );
  await tester.pumpAndSettle();
  return state;
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({
      'plandeclasse_tutorial_seen_v1': true,
    });
    // rootBundle met en cache le Future de chargement d'un asset. Ce Future est
    // créé dans la zone d'horloge factice du test qui l'a demandé le premier ;
    // un test suivant qui l'attend verrait sa continuation planifiée dans cette
    // zone morte, jamais repompée — et la classe de démo ne se chargerait
    // jamais. On repart donc d'un cache vide à chaque test.
    rootBundle.clear();
  });

  testWidgets('pendant le chargement, un indicateur tourne', (t) async {
    await t.binding.setSurfaceSize(const Size(1000, 1400));
    addTearDown(() => t.binding.setSurfaceSize(null));

    final state = AppState();
    await t.pumpWidget(
      MaterialApp(
        locale: const Locale('fr'),
        localizationsDelegates: appLocalizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: HomeScreen(state: state),
      ),
    );
    await t.pump();

    expect(state.loading, isTrue);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  });

  testWidgets('propose le tutoriel au premier lancement', (t) async {
    SharedPreferences.setMockInitialValues({});
    final state = AppState();
    await state.init();

    await t.pumpWidget(
      MaterialApp(
        locale: const Locale('fr'),
        localizationsDelegates: appLocalizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: HomeScreen(state: state),
      ),
    );
    await t.pumpAndSettle();

    expect(find.text('Besoin d’un coup de main ?'), findsOneWidget);
    await t.tap(find.text('Pas maintenant'));
    await t.pumpAndSettle();
    expect(state.tutorialSeen, isTrue);
  });

  testWidgets('le premier lancement ouvre le parcours de démonstration', (
    t,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final state = AppState();
    await state.init();

    await t.pumpWidget(
      MaterialApp(
        locale: const Locale('fr'),
        localizationsDelegates: appLocalizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: HomeScreen(state: state),
      ),
    );
    await t.pumpAndSettle();

    await t.tap(find.text('Démarrer le tutoriel'));
    await t.pumpAndSettle();
    expect(find.textContaining('Retrouvez vos classes ici'), findsOneWidget);
    expect(find.text('Suivant'), findsOneWidget);
    await t.tap(find.text('Suivant'));
    await t.pumpAndSettle();
    await _settleUntil(
      t,
      () => find.byType(ClassEditorScreen).evaluate().isNotEmpty,
    );

    // L'accueil quitte l'arbre dès que le tutoriel est marqué comme vu : le
    // parcours ne doit pas en dépendre pour enchaîner sur l'éditeur.
    expect(find.byType(ClassEditorScreen), findsOneWidget);
    expect(find.text('Suivant'), findsOneWidget, reason: 'tutoriel affiché');
    expect(state.tutorialSeen, isTrue);
    expect(state.classes, isEmpty, reason: 'la démo reste temporaire');
  });

  testWidgets('une corruption des classes est signalée sans être écrasée', (
    t,
  ) async {
    const raw = 'données illisibles';
    SharedPreferences.setMockInitialValues({
      'plandeclasse_classes_v1': raw,
      'plandeclasse_tutorial_seen_v1': true,
    });

    final state = await _pump(t);

    expect(state.classes, isEmpty);
    expect(find.byType(MaterialBanner), findsOneWidget);
    expect(find.textContaining('aucune sauvegarde valide'), findsOneWidget);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('plandeclasse_classes_v1_corrupt'), raw);

    await t.tap(find.text('Fermer'));
    await t.pumpAndSettle();
    expect(find.byType(MaterialBanner), findsNothing);
  });

  group('Aucune classe', () {
    testWidgets('l\'état vide explique quoi faire', (t) async {
      await _pump(t);

      expect(
        find.byWidgetPredicate((widget) {
          return widget is SafeArea && !widget.top && widget.bottom;
        }),
        findsOneWidget,
        reason: 'le contenu reste hors des barres système en bord à bord',
      );
      expect(find.text('Aucune classe pour le moment'), findsOneWidget);
      expect(find.text('Créer ma première classe'), findsOneWidget);
      expect(find.text('Classe de démo'), findsOneWidget);
    });

    for (final (locale, label, demo) in [
      (const Locale('fr'), 'Créer ma première classe', 'Classe de démo'),
      (const Locale('en'), 'Create my first class', 'Demo class'),
    ]) {
      testWidgets(
        'sur écran étroit, les boutons de l\'état vide restent sur une ligne '
        '(${locale.languageCode})',
        (t) async {
          await _pump(t, locale: locale);
          final wide = [
            t.getSize(find.text(label)).height,
            t.getSize(find.text(demo)).height,
          ];

          // La police de test (Ahem) est bien plus large que Roboto : 600 dp y
          // joue le rôle d'un téléphone étroit. Côte à côte, chaque bouton
          // aurait moins de place que son libellé.
          await t.binding.setSurfaceSize(const Size(600, 800));
          await t.pumpAndSettle();

          expect(t.getSize(find.text(label)).height, wide[0]);
          expect(t.getSize(find.text(demo)).height, wide[1]);
          expect(t.takeException(), isNull);
        },
      );
    }

    testWidgets('« Créer ma première classe » ouvre la saisie du nom', (
      t,
    ) async {
      final state = await _pump(t);

      await t.tap(find.text('Créer ma première classe'));
      await t.pumpAndSettle();

      expect(find.text('Nom de la classe'), findsOneWidget);
      await t.enterText(find.byType(TextField), '5ème A');
      await t.tap(find.text('Créer'));
      await t.pumpAndSettle();

      // Le sélecteur de disposition s'enchaîne aussitôt (issue #28) ;
      // Annuler garde la salle par défaut avant d'ouvrir l'éditeur.
      expect(find.text('Disposition de la salle'), findsOneWidget);
      await t.tap(find.widgetWithText(TextButton, 'Annuler'));
      await t.pumpAndSettle();

      expect(state.classes.map((c) => c.name), ['5ème A']);
      expect(
        find.byType(ClassEditorScreen),
        findsOneWidget,
        reason: 'on enchaîne directement sur l\'édition de la classe',
      );
    });

    testWidgets('la classe de démo est ajoutée et ouverte', (t) async {
      final state = await _pump(t);

      await t.tap(find.text('Classe de démo'));
      await _settleUntil(t, () => state.classes.isNotEmpty);

      expect(state.classes, hasLength(1));
      expect(
        state.classes.single.students,
        isNotEmpty,
        reason: 'la démo arrive déjà remplie',
      );
      expect(find.byType(ClassEditorScreen), findsOneWidget);
    });
  });

  group('Création depuis le bouton flottant', () {
    testWidgets('valider avec la touche Entrée crée la classe', (t) async {
      final state = await _pump(t, classes: [_cls('6ème B')]);

      await t.tap(find.widgetWithText(FloatingActionButton, 'Nouvelle classe'));
      await t.pumpAndSettle();

      await t.enterText(find.byType(TextField), '  5ème A  ');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();

      expect(state.classes.map((c) => c.name), [
        '6ème B',
        '5ème A',
      ], reason: 'le nom doit être rogné');
    });

    testWidgets('Annuler ne crée rien', (t) async {
      final state = await _pump(t);

      await t.tap(find.widgetWithText(FloatingActionButton, 'Nouvelle classe'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), 'Ignorée');
      await t.tap(find.text('Annuler'));
      await t.pumpAndSettle();

      expect(state.classes, isEmpty);
    });

    testWidgets('un nom vide crée quand même une classe nommée par défaut', (
      t,
    ) async {
      final state = await _pump(t);

      await t.tap(find.widgetWithText(FloatingActionButton, 'Nouvelle classe'));
      await t.pumpAndSettle();
      await t.tap(find.text('Créer'));
      await t.pumpAndSettle();

      expect(state.classes.single.name, 'Nouvelle classe');
    });
  });

  group('Disposition proposée à la création (#28)', () {
    Future<AppState> createUpTo(WidgetTester t) async {
      final state = await _pump(t);
      await t.tap(find.widgetWithText(FloatingActionButton, 'Nouvelle classe'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), '5ème A');
      await t.tap(find.text('Créer'));
      await t.pumpAndSettle();
      return state;
    }

    testWidgets('Annuler garde la salle par défaut (5 × 7)', (t) async {
      final state = await createUpTo(t);

      await t.tap(find.widgetWithText(TextButton, 'Annuler'));
      await t.pumpAndSettle();

      final cls = state.classes.single;
      expect(cls.room.rows, 5);
      expect(cls.room.cols, 7);
      expect(cls.savedRoomId, isNull);
      expect(find.byType(ClassEditorScreen), findsOneWidget);
    });

    testWidgets('choisir un modèle applique sa géométrie à la classe créée', (
      t,
    ) async {
      final state = await createUpTo(t);

      await t.tap(find.text('U'));
      await t.pumpAndSettle();
      await t.tap(find.text('Appliquer'));
      await t.pumpAndSettle();

      // Défauts du modèle U : armDepth = 3, bras simples => 4 rangs, 5 colonnes.
      final cls = state.classes.single;
      expect(cls.room.rows, 4);
      expect(cls.room.cols, 5);
      expect(find.byType(ClassEditorScreen), findsOneWidget);
    });

    testWidgets('Mes salles est proposée dès la création', (t) async {
      final state = await _pump(t);
      final saved = state.addSavedRoom('B204', Room(rows: 4, cols: 6));

      await t.tap(find.widgetWithText(FloatingActionButton, 'Nouvelle classe'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), '5ème A');
      await t.tap(find.text('Créer'));
      await t.pumpAndSettle();

      await t.tap(find.text('Mes salles'));
      await t.pumpAndSettle();
      await t.tap(find.text('B204'));
      await t.pumpAndSettle();
      await t.tap(find.text('Appliquer'));
      await t.pumpAndSettle();

      final cls = state.classes.single;
      expect(cls.room.rows, 4);
      expect(cls.room.cols, 6);
      expect(cls.savedRoomId, saved.id);
    });
  });

  group('Liste des classes', () {
    testWidgets('chaque carte résume la classe', (t) async {
      await _pump(t, classes: [_cls('6ème B', students: 3, rows: 2, cols: 4)]);

      expect(find.text('6ème B'), findsOneWidget);
      expect(find.text('3 élèves · 8 places'), findsOneWidget);
      expect(find.text('3'), findsOneWidget, reason: 'la pastille du effectif');
    });

    test('le résumé d\'une classe existe aussi en anglais', () {
      expect(AppLocalizationsEn().classSummary(3, 8), '3 students · 8 seats');
    });

    testWidgets('une classe sans nom s\'affiche « Classe »', (t) async {
      await _pump(t, classes: [_cls('')]);

      expect(find.text('Classe'), findsOneWidget);
    });

    testWidgets('toucher une carte ouvre l\'édition', (t) async {
      await _pump(t, classes: [_cls('6ème B')]);

      await t.tap(find.text('6ème B'));
      await t.pumpAndSettle();

      expect(find.byType(ClassEditorScreen), findsOneWidget);
    });

    testWidgets('plusieurs classes sont listées dans l\'ordre', (t) async {
      await _pump(t, classes: [_cls('6ème B'), _cls('5ème A')]);

      expect(find.byType(Card), findsNWidgets(2));
      expect(find.text('6ème B'), findsOneWidget);
      expect(find.text('5ème A'), findsOneWidget);
    });
  });

  group('Suppression', () {
    testWidgets('confirmer supprime la classe', (t) async {
      final state = await _pump(t, classes: [_cls('6ème B'), _cls('5ème A')]);

      await t.tap(find.byIcon(Icons.delete_outline).first);
      await t.pumpAndSettle();

      expect(find.text('Supprimer la classe ?'), findsOneWidget);
      expect(
        find.textContaining('« 6ème B » sera définitivement supprimée'),
        findsOneWidget,
      );

      await t.tap(find.text('Supprimer'));
      await t.pumpAndSettle();

      expect(state.classes.map((c) => c.name), ['5ème A']);
    });

    testWidgets('Annuler garde la classe', (t) async {
      final state = await _pump(t, classes: [_cls('6ème B')]);

      await t.tap(find.byIcon(Icons.delete_outline));
      await t.pumpAndSettle();
      await t.tap(find.text('Annuler'));
      await t.pumpAndSettle();

      expect(state.classes, hasLength(1));
    });
  });

  group('Barre d\'actions', () {
    testWidgets('importe une classe depuis le fichier choisi', (t) async {
      final source = _cls('5ème A');
      final service = PlanFileService(
        pickFile: () async =>
            Uint8List.fromList(utf8.encode(PlanFileService().encode(source))),
      );
      final state = await _pump(t, planFileService: service);

      await t.tap(find.byTooltip('Importer une classe'));
      await t.pumpAndSettle();

      expect(state.classes, hasLength(1));
      expect(state.classes.single.name, '5ème A (importée)');
      expect(
        find.text('Une nouvelle classe a été créée à partir du fichier.'),
        findsOneWidget,
      );
    });

    testWidgets('signale un fichier de classe invalide', (t) async {
      final service = PlanFileService(
        pickFile: () async => Uint8List.fromList(utf8.encode('invalide')),
      );
      await _pump(t, planFileService: service);

      await t.tap(find.byTooltip('Importer une classe'));
      await t.pumpAndSettle();

      expect(
        find.text('Ce fichier de classe est invalide ou n’est pas compatible.'),
        findsOneWidget,
      );
    });

    testWidgets('exporte après confirmation de confidentialité', (t) async {
      String? savedDialogTitle;
      String? savedName;
      Uint8List? savedBytes;
      final service = PlanFileService(
        saveFile: (dialogTitle, name, bytes) async {
          savedDialogTitle = dialogTitle;
          savedName = name;
          savedBytes = bytes;
          return true;
        },
      );
      await _pump(t, classes: [_cls('6ème B')], planFileService: service);

      await t.tap(find.byTooltip('Exporter la classe'));
      await t.pumpAndSettle();
      expect(find.textContaining('noms et informations'), findsOneWidget);
      await t.tap(find.widgetWithText(FilledButton, 'Exporter la classe'));
      await t.pumpAndSettle();

      expect(savedDialogTitle, 'Exporter la classe');
      expect(savedName, '6ème B.planclasse');
      expect(savedBytes, isNotNull);
      expect(find.text('Fichier exporté.'), findsOneWidget);
    });

    testWidgets('localise le titre de la boîte d’export en anglais', (t) async {
      String? savedDialogTitle;
      final service = PlanFileService(
        saveFile: (dialogTitle, _, _) async {
          savedDialogTitle = dialogTitle;
          return false;
        },
      );
      await _pump(
        t,
        classes: [_cls('Grade 6 B')],
        planFileService: service,
        locale: const Locale('en'),
      );

      await t.tap(find.byTooltip('Export class'));
      await t.pumpAndSettle();
      await t.tap(find.widgetWithText(FilledButton, 'Export class'));
      await t.pumpAndSettle();

      expect(savedDialogTitle, 'Export class');
    });

    testWidgets('dit quand l’export de la classe échoue', (t) async {
      final service = PlanFileService(
        saveFile: (_, _, _) async => throw PlatformException(code: 'denied'),
      );
      await _pump(t, classes: [_cls('6ème B')], planFileService: service);

      await t.tap(find.byTooltip('Exporter la classe'));
      await t.pumpAndSettle();
      await t.tap(find.widgetWithText(FilledButton, 'Exporter la classe'));
      await t.pumpAndSettle();

      expect(find.text('L’export a échoué. Réessayez.'), findsOneWidget);
      expect(find.text('Fichier exporté.'), findsNothing);
    });

    testWidgets('annuler la confidentialité ne lance pas l’export', (t) async {
      var exported = false;
      final service = PlanFileService(
        saveFile: (_, _, _) async {
          exported = true;
          return true;
        },
      );
      await _pump(t, classes: [_cls('6ème B')], planFileService: service);

      await t.tap(find.byTooltip('Exporter la classe'));
      await t.pumpAndSettle();
      await t.tap(find.text('Annuler'));
      await t.pumpAndSettle();

      expect(exported, isFalse);
    });

    testWidgets('le raccourci historique ouvre les archives de la classe', (
      t,
    ) async {
      await _pump(t, classes: [_cls('6ème B')]);

      await t.tap(find.byTooltip('Historique des plans'));
      await t.pumpAndSettle();

      expect(find.text('Historique des plans'), findsOneWidget);
    });

    testWidgets('le bouton aide décrit l’accueil sans lancer le tutoriel', (
      t,
    ) async {
      final state = await _pump(t);

      await t.tap(find.byTooltip('Aide de l’accueil'));
      await t.pumpAndSettle();
      expect(find.text('Aide de l’accueil'), findsOneWidget);
      expect(find.text('Questions fréquentes'), findsOneWidget);
      await t.tap(find.text('Aide de l’accueil'));
      await t.pumpAndSettle();

      expect(find.textContaining('Retrouvez vos classes ici'), findsOneWidget);
      expect(state.tutorialSeen, isTrue);
      expect(state.classes, isEmpty);
      expect(find.byType(ClassEditorScreen), findsNothing);
    });

    testWidgets('le menu aide ouvre la FAQ', (t) async {
      await _pump(t);

      await t.tap(find.byTooltip('Aide de l’accueil'));
      await t.pumpAndSettle();
      await t.tap(find.text('Questions fréquentes'));
      await t.pumpAndSettle();

      expect(find.byType(FaqScreen), findsOneWidget);
    });

    testWidgets('l\'engrenage mène aux réglages', (t) async {
      await _pump(t);

      await t.tap(find.byIcon(Icons.settings_outlined));
      await t.pumpAndSettle();

      expect(find.byType(SettingsScreen), findsOneWidget);
      expect(find.text('Réglages'), findsOneWidget);
    });

    testWidgets('le raccourci démo fonctionne aussi depuis la barre', (
      t,
    ) async {
      // La classe de démo s'appelle elle aussi « 6ème B » : on part d'un autre
      // nom pour que l'assertion reste lisible.
      final state = await _pump(t, classes: [_cls('5ème A')]);

      await t.tap(find.byIcon(Icons.auto_awesome_outlined));
      await _settleUntil(t, () => state.classes.length > 1);

      expect(state.classes.map((c) => c.name), ['5ème A', '6ème B']);
      expect(find.byType(ClassEditorScreen), findsOneWidget);
    });

    testWidgets(
      'écran étroit : barre d’actions sur deux lignes sans débordement',
      (t) async {
        t.view.physicalSize = const Size(360, 800);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);

        await _pump(t, classes: [_cls('6ème B')]);

        expect(
          (t.takeException()?.toString().toLowerCase() ?? '').contains(
            'overflow',
          ),
          isFalse,
        );
        expect(find.byTooltip('Importer une classe'), findsOneWidget);
        expect(find.text('6ème B'), findsOneWidget);
        expect(find.textContaining('élèves'), findsOneWidget);
      },
    );

    testWidgets('le bouton aide relance le tutoriel sans créer de classe', (
      t,
    ) async {
      final state = await _pump(t);

      await t.tap(find.byTooltip('Découvrir Plan de classe'));
      await t.pumpAndSettle();
      expect(find.textContaining('Retrouvez vos classes ici'), findsOneWidget);
      expect(find.text('Suivant'), findsOneWidget);
      await t.tap(find.text('Suivant'));
      await t.pumpAndSettle();
      await _settleUntil(
        t,
        () => find.byType(ClassEditorScreen).evaluate().isNotEmpty,
      );
      await _settleUntil(
        t,
        () => find.textContaining('salles enregistrées').evaluate().isNotEmpty,
      );

      expect(state.tutorialSeen, isTrue);
      expect(state.classes, isEmpty);
      expect(find.textContaining('salles enregistrées'), findsOneWidget);

      await _finishTutorial(t);
      expect(find.byType(ClassEditorScreen), findsNothing);
    });
  });
}
