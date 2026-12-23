// Règles : doublons et contradictions refusés, modification au toucher.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:plandeclasse/app_state.dart';
import 'package:plandeclasse/engine/rule_feasibility.dart';
import 'package:plandeclasse/l10n/delegates.dart';
import 'package:plandeclasse/l10n/generated/app_localizations.dart';
import 'package:plandeclasse/models/classroom.dart';
import 'package:plandeclasse/models/room.dart';
import 'package:plandeclasse/models/rule.dart';
import 'package:plandeclasse/models/student.dart';
import 'package:plandeclasse/screens/class_editor_screen.dart';

Rule _rule(
  String id,
  RuleType type, {
  String a = 'a',
  String? b,
  int? row,
  int? col,
  int frontRows = 1,
  bool hard = true,
}) => Rule(
  id: id,
  type: type,
  studentAId: a,
  studentBId: b,
  seatRow: row,
  seatCol: col,
  frontRows: frontRows,
  hard: hard,
);

Future<ClassGroup> _pump(WidgetTester tester, List<Rule> rules) async {
  await tester.binding.setSurfaceSize(const Size(1000, 2000));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final cls = ClassGroup(
    id: 'c',
    room: Room(rows: 3, cols: 3),
    students: [
      Student(id: 'a', firstName: 'Ada'),
      Student(id: 'b', firstName: 'Lin'),
    ],
    rules: rules,
  );
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('fr'),
      localizationsDelegates: appLocalizationDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: ClassEditorScreen(state: AppState()..classes.add(cls), cls: cls),
    ),
  );
  await tester.pumpAndSettle();
  await _tap(tester, find.widgetWithText(Tab, 'Règles'));
  return cls;
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('findRuleConflict', () {
    final separate = _rule('1', RuleType.separate, a: 'a', b: 'b');
    final seat = _rule('2', RuleType.fixedSeat, row: 0, col: 0);
    RuleConflict? check(Rule candidate) => findRuleConflict(
      [separate, seat],
      candidate,
      Room(rows: 3, cols: 3),
    )?.conflict;

    test('doublon, dans les deux sens et quelle que soit la force', () {
      expect(
        check(_rule('3', RuleType.separate, a: 'b', b: 'a', hard: false)),
        RuleConflict.duplicate,
      );
    });

    test('un élève n’a qu’une place imposée', () {
      expect(
        check(_rule('3', RuleType.fixedSeat, row: 1, col: 1)),
        RuleConflict.duplicate,
      );
    });

    test('séparer contredit rapprocher', () {
      expect(
        check(_rule('3', RuleType.keepTogether, a: 'b', b: 'a')),
        RuleConflict.opposite,
      );
    });

    test('une place n’est imposée qu’à un élève', () {
      expect(
        check(_rule('3', RuleType.fixedSeat, a: 'b', row: 0, col: 0)),
        RuleConflict.seatTaken,
      );
    });

    test('le reste cohabite, comme la règle en cours de modification', () {
      expect(check(_rule('3', RuleType.frontZone)), isNull);
      expect(check(_rule('3', RuleType.separate, b: 'c')), isNull);
      expect(
        check(_rule('3', RuleType.fixedSeat, a: 'b', row: 1, col: 1)),
        isNull,
      );
      expect(check(_rule('1', RuleType.keepTogether, b: 'b')), isNull);
    });
  });

  group('findRuleConflict entre types différents', () {
    final room = Room(rows: 3, cols: 3)..toggleColAisle(1);
    RuleConflict? check(List<Rule> rules, Rule candidate) =>
        findRuleConflict(rules, candidate, room)?.conflict;
    final seatA = _rule('1', RuleType.fixedSeat, row: 1, col: 1);
    Rule seatB(int row, int col) =>
        _rule('2', RuleType.fixedSeat, a: 'b', row: row, col: col);
    final front = _rule('3', RuleType.frontZone);
    final together = _rule('4', RuleType.keepTogether, b: 'b');

    test('place imposée hors de la zone avant, dans les deux ordres', () {
      expect(check([seatA], front), RuleConflict.awayFromBoard);
      expect(check([front], seatA), RuleConflict.awayFromBoard);
      expect(
        check([seatA], _rule('3', RuleType.frontZone, frontRows: 2)),
        isNull,
      );
    });

    test('élèves à rapprocher imposés loin, quel que soit l’ajout', () {
      // (1,2) touche (1,1) sur la grille, mais un couloir les sépare.
      expect(check([seatA, seatB(1, 2)], together), RuleConflict.farApart);
      expect(check([seatA, together], seatB(1, 2)), RuleConflict.farApart);
      expect(check([seatB(1, 2), together], seatA), RuleConflict.farApart);
      expect(check([seatA, together], seatB(1, 0)), isNull);
    });

    test('élèves à séparer imposés côte à côte, quel que soit l’ajout', () {
      final apart = _rule('4', RuleType.separate, b: 'b');
      expect(check([seatA, seatB(1, 0)], apart), RuleConflict.tooClose);
      expect(check([seatA, apart], seatB(1, 0)), RuleConflict.tooClose);
      expect(check([seatB(1, 0), apart], seatA), RuleConflict.tooClose);
      // Le couloir les sépare déjà.
      expect(check([seatA, apart], seatB(1, 2)), isNull);
    });

    test('une contradiction étrangère à l’ajout ne le bloque pas', () {
      expect(
        check([seatA, front], _rule('5', RuleType.separate, b: 'b')),
        isNull,
      );
    });

    test('une place disparue de la salle ne compte pas', () {
      expect(check([seatB(9, 9), seatA], together), isNull);
    });
  });

  testWidgets('les contradictions de place ont leur message', (tester) async {
    await _pump(tester, [
      _rule('1', RuleType.fixedSeat, row: 2, col: 0),
      _rule('2', RuleType.fixedSeat, a: 'b', row: 0, col: 2),
      _rule('3', RuleType.frontZone),
      _rule('4', RuleType.keepTogether, b: 'b'),
    ]);

    await _tap(tester, find.textContaining('Rapprocher Ada'));
    await _tap(tester, find.widgetWithText(FilledButton, 'Enregistrer'));
    expect(find.textContaining('ne sont pas voisines'), findsOneWidget);
    await _tap(tester, find.widgetWithText(TextButton, 'Annuler'));

    await _tap(tester, find.textContaining('(1)'));
    await _tap(tester, find.widgetWithText(FilledButton, 'Enregistrer'));
    expect(find.textContaining('zone près du tableau'), findsOneWidget);
  });

  testWidgets('toucher une règle la modifie à sa place', (tester) async {
    final cls = await _pump(tester, [
      _rule('1', RuleType.frontZone, frontRows: 2, hard: false),
      _rule('2', RuleType.separate, b: 'b'),
    ]);

    await _tap(tester, find.textContaining('(2)'));
    expect(find.text('Modifier la règle'), findsOneWidget);
    await _tap(tester, find.widgetWithText(SwitchListTile, 'Obligatoire'));
    await _tap(tester, find.widgetWithText(FilledButton, 'Enregistrer'));

    expect(cls.rules.map((r) => r.id), ['1', '2']);
    expect(cls.rules.first.hard, isTrue);
    expect(cls.rules.first.frontRows, 2);
  });

  testWidgets('une règle contradictoire est refusée avec un message', (
    tester,
  ) async {
    final cls = await _pump(tester, [_rule('1', RuleType.separate, b: 'b')]);

    await _tap(tester, find.widgetWithText(FilledButton, 'Règle'));
    await _tap(tester, find.widgetWithText(FilledButton, 'Ajouter'));

    expect(
      find.text('Une règle de ce type existe déjà pour ces élèves.'),
      findsOneWidget,
    );
    expect(cls.rules, hasLength(1));
  });

  testWidgets('les messages de contradiction et de place prise', (
    tester,
  ) async {
    await _pump(tester, [
      _rule('1', RuleType.separate, b: 'b'),
      _rule('2', RuleType.keepTogether, b: 'b'),
      _rule('3', RuleType.fixedSeat, row: 0, col: 0),
      _rule('4', RuleType.fixedSeat, a: 'b', row: 0, col: 0),
    ]);

    // Des données antérieures peuvent déjà se contredire : les rouvrir et
    // enregistrer le signale.
    await _tap(tester, find.text('Rapprocher Ada / Lin'));
    await _tap(tester, find.widgetWithText(FilledButton, 'Enregistrer'));
    expect(find.textContaining('la règle contraire'), findsOneWidget);
    await _tap(tester, find.widgetWithText(TextButton, 'Annuler'));

    await _tap(tester, find.textContaining('Lin → '));
    await _tap(tester, find.widgetWithText(FilledButton, 'Enregistrer'));
    expect(find.text('Cette place est déjà imposée à Ada.'), findsOneWidget);
  });

  testWidgets('séparer deux places voisines a son message', (tester) async {
    await _pump(tester, [
      _rule('1', RuleType.fixedSeat, row: 0, col: 0),
      _rule('2', RuleType.fixedSeat, a: 'b', row: 0, col: 1),
      _rule('3', RuleType.separate, b: 'b'),
    ]);

    await _tap(tester, find.text('Séparer Ada / Lin'));
    await _tap(tester, find.widgetWithText(FilledButton, 'Enregistrer'));

    expect(find.textContaining('impossible de les séparer.'), findsOneWidget);
  });

  group('rulesAreSatisfiable', () {
    var id = 0;
    Rule together(String a, String b, {bool hard = true}) =>
        _rule('${id++}', RuleType.keepTogether, a: a, b: b, hard: hard);
    Rule apart(String a, String b) =>
        _rule('${id++}', RuleType.separate, a: a, b: b);
    Rule seat(String a, int row, int col) =>
        _rule('${id++}', RuleType.fixedSeat, a: a, row: row, col: col);
    Rule front(String a) => _rule('${id++}', RuleType.frontZone, a: a);
    final room = Room(rows: 3, cols: 3);

    test('accepte ce qui peut être placé', () {
      expect(
        rulesAreSatisfiable([
          together('a', 'b'),
          together('b', 'c'),
          apart('a', 'c'),
          front('a'),
          seat('d', 2, 2),
        ], room),
        isTrue,
      );
    });

    test('trois élèves à rapprocher deux à deux', () {
      final rules = [
        together('a', 'b'),
        together('b', 'c'),
        together('a', 'c'),
      ];
      expect(rulesAreSatisfiable(rules, room), isFalse);
    });

    test('plus de partenaires que de places voisines', () {
      final rules = [
        for (final other in ['b', 'c', 'd', 'e', 'f']) together('a', other),
      ];
      expect(rulesAreSatisfiable(rules, room), isFalse);
    });

    test('élève imposé sur une place isolée ou encerclée', () {
      final alone = Room(rows: 3, cols: 3)..disabled.addAll(['0,1', '1,0']);
      expect(
        rulesAreSatisfiable([seat('a', 0, 0), together('a', 'b')], alone),
        isFalse,
      );
      expect(
        rulesAreSatisfiable([
          seat('a', 0, 0),
          seat('c', 0, 1),
          seat('d', 1, 0),
          together('a', 'b'),
        ], room),
        isFalse,
      );
    });

    test('partenaire près du tableau d’un élève imposé au fond', () {
      final rules = [seat('a', 2, 0), together('a', 'b'), front('b')];
      expect(rulesAreSatisfiable(rules, room), isFalse);
    });

    test('zone avant trop petite', () {
      final rules = [
        for (final s in ['a', 'b', 'c', 'd']) front(s),
      ];
      expect(rulesAreSatisfiable(rules, room), isFalse);
    });

    test('les préférences ne contraignent pas', () {
      final rules = [
        together('a', 'b'),
        together('b', 'c'),
        together('a', 'c', hard: false),
      ];
      expect(rulesAreSatisfiable(rules, room), isTrue);
    });

    test('sans conclusion, les règles sont crues compatibles', () {
      final rules = [
        together('a', 'b'),
        together('b', 'c'),
        together('a', 'c'),
      ];
      expect(rulesAreSatisfiable(rules, room, budget: 1), isTrue);
    });
  });

  testWidgets('une règle impossible à respecter est refusée', (tester) async {
    final cls = await _pump(tester, [
      _rule('1', RuleType.fixedSeat, row: 2, col: 0),
      _rule('2', RuleType.frontZone, a: 'b'),
      _rule('3', RuleType.keepTogether, b: 'b'),
    ]);

    await _tap(tester, find.textContaining('Rapprocher Ada'));
    await _tap(tester, find.widgetWithText(FilledButton, 'Enregistrer'));
    expect(find.textContaining('Aucun plan ne peut'), findsOneWidget);

    // En préférence, elle redevient possible.
    await _tap(tester, find.widgetWithText(SwitchListTile, 'Obligatoire'));
    await _tap(tester, find.widgetWithText(FilledButton, 'Enregistrer'));
    expect(cls.rules.last.hard, isFalse);
  });

  testWidgets('le bouton de suppression a un nom', (tester) async {
    await _pump(tester, [_rule('1', RuleType.separate, b: 'b')]);

    expect(find.byTooltip('Supprimer la règle'), findsOneWidget);
  });
}
