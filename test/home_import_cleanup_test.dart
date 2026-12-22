// Après l'import d'un fichier de classe, l'utilisateur doit savoir si des
// données incohérentes ont été retirées : sans ce message, des places du plan
// ou des règles disparaîtraient sans explication.
import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:plandeclasse/app_state.dart';
import 'package:plandeclasse/l10n/delegates.dart';
import 'package:plandeclasse/l10n/generated/app_localizations.dart';
import 'package:plandeclasse/models/classroom.dart';
import 'package:plandeclasse/models/room.dart';
import 'package:plandeclasse/models/rule.dart';
import 'package:plandeclasse/models/student.dart';
import 'package:plandeclasse/screens/home_screen.dart';
import 'package:plandeclasse/services/plan_file_service.dart';

ClassGroup _class({required bool dirty}) => ClassGroup(
  id: 'c',
  name: '5ème A',
  room: Room(rows: 1, cols: 3),
  students: [
    Student(id: 'ada', firstName: 'Ada'),
    Student(id: 'lin', firstName: 'Lin'),
  ],
  rules: [
    if (dirty)
      Rule(
        id: 'r',
        type: RuleType.separate,
        studentAId: 'ada',
        studentBId: 'fantôme',
      ),
  ],
  assignment: {'0,0': 'ada', if (dirty) '0,1': 'fantôme', '0,2': 'lin'},
);

Future<AppState> _importFrom(
  WidgetTester tester,
  ClassGroup source, {
  Locale locale = const Locale('fr'),
  String? encoded,
}) async {
  SharedPreferences.setMockInitialValues({
    'plandeclasse_tutorial_seen_v1': true,
  });
  await tester.binding.setSurfaceSize(const Size(1000, 1400));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final state = AppState();
  await tester.runAsync(state.init);
  final service = PlanFileService(
    pickFile: () async => Uint8List.fromList(
      utf8.encode(encoded ?? PlanFileService().encode(source)),
    ),
  );
  await tester.pumpWidget(
    MaterialApp(
      locale: locale,
      localizationsDelegates: appLocalizationDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: HomeScreen(state: state, planFileService: service),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byIcon(Icons.file_open_outlined));
  await tester.pumpAndSettle();
  return state;
}

void main() {
  testWidgets('un fichier nettoyé le dit, en comptant ce qui a été retiré', (
    tester,
  ) async {
    final state = await _importFrom(tester, _class(dirty: true));

    expect(state.classes, hasLength(1));
    expect(
      find.textContaining(
        'Une nouvelle classe a été créée à partir du fichier.',
      ),
      findsOneWidget,
    );
    expect(
      find.textContaining(
        'Pour rester cohérent, l’import a retiré 1 place du plan incohérente, '
        '1 règle qui nommait un élève absent.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('une sauvegarde complète ajoute toutes ses classes', (
    tester,
  ) async {
    final source = _class(dirty: false);
    final state = await _importFrom(
      tester,
      source,
      encoded: PlanFileService().encodeBackup([source, source], const []),
    );

    expect(state.classes, hasLength(2));
    expect(
      find.text('Sauvegarde importée. Classes ajoutées : 2.'),
      findsOneWidget,
    );
  });

  for (final (label, content, message) in [
    ('invalide', 'pas du JSON', 'Ce fichier de classe est invalide'),
    (
      'd’une version plus récente',
      '{"format":"plandeclasse.plan","schemaVersion":2}',
      'créé par une version plus récente',
    ),
    (
      'qui est une sauvegarde plus récente',
      '{"format":"plandeclasse.backup","schemaVersion":2}',
      'créé par une version plus récente',
    ),
  ]) {
    testWidgets('un fichier $label le dit', (tester) async {
      final state = await _importFrom(
        tester,
        _class(dirty: false),
        encoded: content,
      );

      expect(find.textContaining(message), findsOneWidget);
      expect(state.classes, isEmpty);
    });
  }

  testWidgets('un fichier que le système refuse de lire le dit', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'plandeclasse_tutorial_seen_v1': true,
    });
    final state = AppState();
    await tester.runAsync(state.init);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('fr'),
        localizationsDelegates: appLocalizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: HomeScreen(
          state: state,
          planFileService: PlanFileService(
            pickFile: () async => throw StateError('accès refusé'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.file_open_outlined));
    await tester.pumpAndSettle();

    expect(
      find.text('Impossible de lire ce fichier. Réessayez.'),
      findsOneWidget,
    );
  });

  testWidgets('en anglais aussi', (tester) async {
    await _importFrom(tester, _class(dirty: true), locale: const Locale('en'));

    expect(
      find.textContaining(
        'To stay consistent, the import removed 1 inconsistent seat '
        'assignment, 1 rule naming a missing student.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('un fichier sain n\'ajoute rien au message', (tester) async {
    await _importFrom(tester, _class(dirty: false));

    expect(
      find.text('Une nouvelle classe a été créée à partir du fichier.'),
      findsOneWidget,
    );
    expect(find.textContaining('Pour rester cohérent'), findsNothing);
  });

  testWidgets('une archive illisible est comptée sans perdre la classe', (
    tester,
  ) async {
    final source = _class(dirty: false);
    final envelope =
        jsonDecode(PlanFileService().encode(source)) as Map<String, dynamic>;
    final classJson = envelope['class'] as Map<String, dynamic>;
    classJson['snapshots'] = [
      {
        'id': 'cassée',
        'label': 'Trimestre 1',
        'createdAt': 'pas une date',
        'schemaVersion': 1,
        'classData': <String, dynamic>{},
      },
    ];

    final state = await _importFrom(
      tester,
      source,
      encoded: jsonEncode(envelope),
    );

    expect(state.classes.single.name, '5ème A (importée)');
    expect(state.classes.single.snapshots, isEmpty);
    expect(find.textContaining('1 archive illisible'), findsOneWidget);
  });
}
