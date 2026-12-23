// Les noms générés suivent la langue de l'interface.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:plandeclasse/app_state.dart';
import 'package:plandeclasse/engine/plan_issue.dart';
import 'package:plandeclasse/l10n/delegates.dart';
import 'package:plandeclasse/l10n/generated/app_localizations.dart';
import 'package:plandeclasse/l10n/plan_issue_localizations.dart';
import 'package:plandeclasse/l10n/student_name.dart';
import 'package:plandeclasse/models/classroom.dart';
import 'package:plandeclasse/models/room.dart';
import 'package:plandeclasse/models/student.dart';
import 'package:plandeclasse/widgets/seat_grid.dart';

void main() {
  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
  });

  final en = lookupAppLocalizations(const Locale('en'));

  test('classes créées, importées et restaurées en anglais', () {
    final state = AppState();

    final created = state.addClass(' ', en);
    final imported = state.importClass(created..name = '', en);
    final snapshot = state.archivePlan(imported, '');
    final restored = state.restorePlanSnapshot(imported, snapshot, en);

    expect(imported.name, 'Imported class (imported)');
    expect(restored.name, 'Imported class (imported) (copy)');
    expect(state.addClass('', en).name, 'New class');
  });

  test('un élève sans nom est annoncé dans la langue', () {
    expect(en.studentName(Student(id: '1')), 'Unnamed student');
    expect(en.studentName(Student(id: '1', firstName: 'Ada')), 'Ada');
  });

  test('un problème de règle nomme aussi un élève sans nom', () {
    final text = localizedPlanIssue(
      const PlanIssue(
        severity: IssueSeverity.hard,
        kind: PlanIssueKind.studentNotNearBoard,
        studentIds: ['1'],
      ),
      en,
      (id) => Student(id: id),
    );

    expect(text, contains('Unnamed student'));
  });

  testWidgets('le déplacement au clavier annonce un élève sans nom', (
    tester,
  ) async {
    final announcements = <Object?>[];
    tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler<dynamic>(
      SystemChannels.accessibility,
      (dynamic message) async => announcements.add(message),
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger
          .setMockDecodedMessageHandler<dynamic>(
            SystemChannels.accessibility,
            null,
          ),
    );
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: appLocalizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: PlanGrid(
            cls: ClassGroup(
              id: 'c',
              room: Room(rows: 1, cols: 2),
              students: [Student(id: 'a')],
              assignment: {Room.keyOf(0, 0): 'a'},
            ),
            onSwap: (_, _) {},
          ),
        ),
      ),
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyM);
    await tester.pump();

    expect(announcements.toString(), contains('Unnamed student'));
  });
}
