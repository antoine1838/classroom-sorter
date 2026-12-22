// « Annuler » après les actions qui détruisent du travail.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:plandeclasse/app_state.dart';
import 'package:plandeclasse/engine/seating_engine.dart';
import 'package:plandeclasse/l10n/delegates.dart';
import 'package:plandeclasse/l10n/generated/app_localizations.dart';
import 'package:plandeclasse/models/classroom.dart';
import 'package:plandeclasse/models/room.dart';
import 'package:plandeclasse/models/rule.dart';
import 'package:plandeclasse/models/student.dart';
import 'package:plandeclasse/screens/class_editor_screen.dart';

ClassGroup _cls({Map<String, String>? assignment}) => ClassGroup(
  id: 'c',
  name: '6ème B',
  room: Room(rows: 3, cols: 3),
  students: [
    Student(id: 'a', firstName: 'Ada'),
    Student(id: 'b', firstName: 'Lin'),
  ],
  rules: [
    Rule(id: 'r1', type: RuleType.separate, studentAId: 'a', studentBId: 'b'),
    Rule(id: 'r2', type: RuleType.frontZone, studentAId: 'a'),
  ],
  assignment: assignment ?? {'2,2': 'a', '0,0': 'b'},
);

/// Chaque génération place les élèves ailleurs.
Future<AppState> _pump(WidgetTester tester, ClassGroup cls) async {
  await tester.binding.setSurfaceSize(const Size(1000, 2000));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  var generation = 0;
  final state = AppState()..classes.add(cls);
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('fr'),
      localizationsDelegates: appLocalizationDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: ClassEditorScreen(
        state: state,
        cls: cls,
        planGenerator: (cls) async {
          generation++;
          return PlanResult(
            assignment: {'1,0': generation.isOdd ? 'a' : 'b'},
            unplacedStudentIds: const [],
            issues: const [],
            balance: const [],
            score: 0,
          );
        },
      ),
    ),
  );
  await tester.pumpAndSettle();
  return state;
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _tab(WidgetTester tester, String label) =>
    _tap(tester, find.widgetWithText(Tab, label));

Future<void> _undo(WidgetTester tester) =>
    _tap(tester, find.widgetWithText(SnackBarAction, 'Annuler'));

Future<void> _step(WidgetTester tester, String label, IconData icon) => _tap(
  tester,
  find.descendant(
    of: find
        .ancestor(of: find.text(label), matching: find.byType(Column))
        .first,
    matching: find.byIcon(icon),
  ),
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('régénérer deux fois puis annuler rend le plan de départ', (
    tester,
  ) async {
    final cls = _cls();
    await _pump(tester, cls);
    await _tab(tester, 'Plan');

    await _tap(tester, find.text('Régénérer'));
    await _tap(tester, find.text('Régénérer'));
    expect(find.text('Plan régénéré.'), findsOneWidget);
    await _undo(tester);

    expect(cls.assignment, {'2,2': 'a', '0,0': 'b'});
  });

  testWidgets('la première génération n’a rien à annuler', (tester) async {
    await _pump(tester, _cls(assignment: {}));
    await _tab(tester, 'Plan');

    await _tap(tester, find.text('Générer le plan'));

    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('les règles supprimées reviennent à leur place', (tester) async {
    final cls = _cls();
    await _pump(tester, cls);
    await _tab(tester, 'Règles');

    await _tap(tester, find.byIcon(Icons.delete_outline).first);
    await _tap(tester, find.byIcon(Icons.delete_outline).first);
    expect(cls.rules, isEmpty);
    await _undo(tester);

    expect(cls.rules.map((r) => r.id), ['r1', 'r2']);
  });

  testWidgets('une règle d’un élève supprimé ne revient pas', (tester) async {
    final cls = _cls();
    await _pump(tester, cls);
    await _tab(tester, 'Règles');

    await _tap(tester, find.byIcon(Icons.delete_outline).first);
    cls.students.removeWhere((s) => s.id == 'b');
    await _undo(tester);

    expect(cls.rules.map((r) => r.id), ['r2']);
  });

  testWidgets('réduire la salle s’annule, plan compris', (tester) async {
    final cls = _cls();
    await _pump(tester, cls);
    await _tab(tester, 'Salle');

    await _step(tester, 'Rangs', Icons.remove);
    expect(cls.assignment, {'0,0': 'b'});
    expect(find.text('Des élèves ont été retirés du plan.'), findsOneWidget);
    await _undo(tester);

    expect(cls.room.rows, 3);
    expect(cls.assignment, {'2,2': 'a', '0,0': 'b'});
  });

  testWidgets('agrandir la salle ne propose rien', (tester) async {
    await _pump(tester, _cls());
    await _tab(tester, 'Salle');

    await _step(tester, 'Rangs', Icons.add);

    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('retirer une place occupée s’annule', (tester) async {
    final cls = _cls();
    await _pump(tester, cls);
    await _tab(tester, 'Salle');

    // La case (2,2), occupée, est au fond à droite : la première dessinée de
    // la colonne de droite.
    await tester.longPress(find.byIcon(Icons.event_seat_outlined).at(2));
    await tester.pumpAndSettle();
    expect(cls.assignment, hasLength(1));
    await _undo(tester);

    expect(cls.assignment, {'2,2': 'a', '0,0': 'b'});
    expect(cls.room.disabled, isEmpty);
  });

  testWidgets('remplacer la disposition s’annule', (tester) async {
    final cls = _cls(assignment: {});
    cls.room.disabled.add('1,1');
    await _pump(tester, cls);
    await _tab(tester, 'Salle');

    await _tap(tester, find.text('Disposition'));
    await _tap(tester, find.widgetWithText(FilledButton, 'Appliquer'));
    expect(cls.room.disabled, isEmpty);
    await _undo(tester);

    expect(cls.room.disabled, {'1,1'});
  });

  testWidgets('la barre disparaît d’elle-même', (tester) async {
    await _pump(tester, _cls());
    await _tab(tester, 'Règles');
    await _tap(tester, find.byIcon(Icons.delete_outline).first);

    await tester.pump(const Duration(seconds: 7));
    await tester.pumpAndSettle();

    expect(find.byType(SnackBar), findsNothing);
  });
}
