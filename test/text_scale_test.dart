// Les mises en page tiennent compte de la taille de texte du système.
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:plandeclasse/app_state.dart';
import 'package:plandeclasse/engine/seating_engine.dart';
import 'package:plandeclasse/l10n/delegates.dart';
import 'package:plandeclasse/l10n/generated/app_localizations.dart';
import 'package:plandeclasse/models/classroom.dart';
import 'package:plandeclasse/models/room.dart';
import 'package:plandeclasse/models/student.dart';
import 'package:plandeclasse/screens/class_editor_screen.dart';

/// L'éditeur à [size], texte doublé, ouvert sur l'onglet [tab].
Future<void> _pump(WidgetTester tester, Size size, {required int tab}) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  tester.platformDispatcher.textScaleFactorTestValue = 2;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

  final cls = ClassGroup(
    id: 'c',
    room: Room(rows: 2, cols: 3),
    students: [Student(id: 'a', firstName: 'Ada', lastName: 'Lovelace')],
  );
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('fr'),
      localizationsDelegates: appLocalizationDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: ClassEditorScreen(
        state: AppState()..classes.add(cls),
        cls: cls,
        planGenerator: (c) async => SeatingEngine(c, seed: 1).generate(),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byType(Tab).at(tab));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('les onglets qui ne tiennent plus gardent leur icône seule', (
    tester,
  ) async {
    await _pump(tester, const Size(640, 800), tab: 0);

    expect(find.widgetWithText(Tab, 'Élèves'), findsNothing);
  });

  testWidgets('le tableau des élèves ne déborde pas sur un téléphone', (
    tester,
  ) async {
    await _pump(tester, const Size(360, 740), tab: 1);

    expect(tester.takeException(), isNull);
    // Les en-têtes d'attributs ne grossissent pas au-delà de leur colonne.
    void expectCappedHeader() {
      final header = tester.renderObject<RenderParagraph>(find.text('Niveau'));
      expect(header.textScaler.scale(10), 10);
    }

    // Vue Complète, puis Compacte.
    expectCappedHeader();
    await tester.tap(find.byIcon(Icons.view_week_outlined));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expectCappedHeader();
  });

  testWidgets('les boutons du plan ne passent pas à la ligne', (tester) async {
    await _pump(tester, const Size(900, 700), tab: 3);
    await tester.tap(find.text('Générer le plan'));
    await tester.pumpAndSettle();

    for (final label in ['Régénérer', 'Valider']) {
      expect(tester.getSize(find.text(label)).height, lessThanOrEqualTo(40));
    }
  });
}
