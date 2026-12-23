// Stockage local : ce qui est écrit doit se relire, et surtout des données
// corrompues ou tronquées ne doivent jamais faire planter le démarrage.
import 'dart:convert';
import 'dart:ui' show Locale;

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:plandeclasse/app_state.dart';
import 'package:plandeclasse/data/repository.dart';
import 'package:plandeclasse/models/classroom.dart';
import 'package:plandeclasse/models/room.dart';
import 'package:plandeclasse/models/saved_room.dart';
import 'package:plandeclasse/models/student.dart';
import 'package:plandeclasse/l10n/generated/app_localizations.dart';

final fr = lookupAppLocalizations(const Locale('fr'));

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('Repository — classes', () {
    test('aucune donnée : liste vide et modifiable', () async {
      final classes = await Repository().load();

      expect(classes, isEmpty);
      classes.add(ClassGroup(id: 'a', name: '5ème A'));
      expect(
        classes,
        hasLength(1),
        reason: 'la liste chargée alimente directement AppState',
      );
    });

    test('aller-retour save / load', () async {
      final repo = Repository();
      await repo.save([
        ClassGroup(
          id: 'c1',
          name: '6ème B',
          room: Room(rows: 2, cols: 3),
          students: [Student(id: 'a', firstName: 'Léa')],
        ),
      ]);

      final back = await repo.load();

      expect(back, hasLength(1));
      expect(back.single.name, '6ème B');
      expect(back.single.room.cols, 3);
      expect(back.single.students.single.firstName, 'Léa');
    });

    test('chaîne vide traitée comme absence de données', () async {
      SharedPreferences.setMockInitialValues({'plandeclasse_classes_v1': ''});
      expect(await Repository().load(), isEmpty);
    });

    test('données corrompues : statut explicite et copie préservée', () async {
      const raw = 'ceci n\'est pas du JSON';
      SharedPreferences.setMockInitialValues({'plandeclasse_classes_v1': raw});

      final result = await Repository().loadClassesWithStatus();
      final prefs = await SharedPreferences.getInstance();

      expect(result.data, isEmpty);
      expect(result.status, RepositoryLoadStatus.corrupted);
      expect(prefs.getString('plandeclasse_classes_v1_corrupt'), raw);
    });

    test(
      'JSON valide mais de forme inattendue : corruption signalée',
      () async {
        // Un objet là où on attend une liste : le try/catch doit encaisser.
        SharedPreferences.setMockInitialValues({
          'plandeclasse_classes_v1': jsonEncode({'pas': 'une liste'}),
        });

        final result = await Repository().loadClassesWithStatus();

        expect(result.data, isEmpty);
        expect(result.status, RepositoryLoadStatus.corrupted);
      },
    );

    test(
      'restaure la dernière sauvegarde valide si la principale est corrompue',
      () async {
        final backup = jsonEncode([
          ClassGroup(id: 'secours', name: '5ème A').toJson(),
        ]);
        const corrupt = 'JSON cassé';
        SharedPreferences.setMockInitialValues({
          'plandeclasse_classes_v1': corrupt,
          'plandeclasse_classes_v1_backup': backup,
        });

        final result = await Repository().loadClassesWithStatus();
        final prefs = await SharedPreferences.getInstance();

        expect(result.status, RepositoryLoadStatus.recoveredFromBackup);
        expect(result.data.single.name, '5ème A');
        expect(
          prefs.getString('plandeclasse_classes_v1'),
          backup,
          reason: 'la valeur principale doit être réparée',
        );
        expect(prefs.getString('plandeclasse_classes_v1_corrupt'), corrupt);
      },
    );

    test('chaque sauvegarde conserve la version valide précédente', () async {
      final repo = Repository();
      await repo.save([ClassGroup(id: 'a', name: '5ème A')]);
      await repo.save([ClassGroup(id: 'b', name: '6ème B')]);

      final prefs = await SharedPreferences.getInstance();
      final backup = jsonDecode(
        prefs.getString('plandeclasse_classes_v1_backup')!,
      ) as List<dynamic>;
      final current = jsonDecode(
        prefs.getString('plandeclasse_classes_v1')!,
      ) as List<dynamic>;

      expect((backup.single as Map<String, dynamic>)['name'], '5ème A');
      expect((current.single as Map<String, dynamic>)['name'], '6ème B');
    });

    test('la sauvegarde fige les données avant la première attente', () async {
      final repo = Repository();
      final classes = [ClassGroup(id: 'a', name: '5ème A')];

      final saving = repo.save(classes);
      classes.add(ClassGroup(id: 'b', name: '6ème B'));
      await saving;

      expect((await repo.load()).map((c) => c.name), [
        '5ème A',
      ], reason: 'une mutation ultérieure ne doit pas modifier le snapshot');
    });
  });

  group('Repository — vue Élèves', () {
    test('null quand jamais réglée, puis relue', () async {
      final repo = Repository();
      expect(await repo.loadStudentsViewMode(), isNull);

      await repo.saveStudentsViewMode('compact');
      expect(await repo.loadStudentsViewMode(), 'compact');
    });
  });

  group('Repository — position de la fenêtre desktop', () {
    test('null quand jamais sauvegardée', () async {
      expect(await Repository().loadWindowBounds(), isNull);
    });

    test('aller-retour', () async {
      final repo = Repository();
      await repo.saveWindowBounds(10, 20, 1280, 720);

      final b = await repo.loadWindowBounds();

      expect(b, isNotNull);
      expect(b!.x, 10);
      expect(b.y, 20);
      expect(b.width, 1280);
      expect(b.height, 720);
    });

    test('valeur tronquée : ignorée plutôt que devinée', () async {
      SharedPreferences.setMockInitialValues({
        'plandeclasse_window_bounds_v1': '10,20,1280',
      });
      expect(await Repository().loadWindowBounds(), isNull);
    });

    test('valeur non numérique : ignorée', () async {
      SharedPreferences.setMockInitialValues({
        'plandeclasse_window_bounds_v1': '10,20,large,720',
      });
      expect(await Repository().loadWindowBounds(), isNull);
    });
  });

  group('Repository — salles enregistrées', () {
    test('aucune salle : liste vide', () async {
      expect(await Repository().loadSavedRooms(), isEmpty);
    });

    test('aller-retour save / load', () async {
      final repo = Repository();
      await repo.saveSavedRooms([
        SavedRoom(id: 's1', name: 'B204', room: Room(rows: 3, cols: 4)),
      ]);

      final back = await repo.loadSavedRooms();

      expect(back, hasLength(1));
      expect(back.single.name, 'B204');
      expect(back.single.room.cols, 4);
    });

    test('données corrompues : statut explicite et copie préservée', () async {
      const raw = 'ceci n\'est pas du JSON';
      SharedPreferences.setMockInitialValues({
        'plandeclasse_saved_rooms_v1': raw,
      });

      final result = await Repository().loadSavedRoomsWithStatus();
      final prefs = await SharedPreferences.getInstance();

      expect(result.data, isEmpty);
      expect(result.status, RepositoryLoadStatus.corrupted);
      expect(prefs.getString('plandeclasse_saved_rooms_v1_corrupt'), raw);
    });

    test('restaure les salles depuis la dernière sauvegarde valide', () async {
      final backup = jsonEncode([
        SavedRoom(
          id: 's1',
          name: 'B204',
          room: Room(rows: 3, cols: 4),
        ).toJson(),
      ]);
      SharedPreferences.setMockInitialValues({
        'plandeclasse_saved_rooms_v1': 'JSON cassé',
        'plandeclasse_saved_rooms_v1_backup': backup,
      });

      final result = await Repository().loadSavedRoomsWithStatus();

      expect(result.status, RepositoryLoadStatus.recoveredFromBackup);
      expect(result.data.single.name, 'B204');
    });
  });

  group('AppState — cycle de vie des classes', () {
    test('addClass nomme la classe, ou lui donne un nom par défaut', () async {
      final state = AppState();
      await state.init();

      final a = state.addClass('5ème A', fr);
      expect(a.name, '5ème A');

      final b = state.addClass('   ', fr);
      expect(
        b.name,
        'Nouvelle classe',
        reason: 'un nom vide ne doit pas passer',
      );

      final c = state.addClass('  6ème B  ', fr);
      expect(c.name, '6ème B', reason: 'les espaces sont rognés');

      expect(state.classes, hasLength(3));
      expect(a.id, isNot(b.id));
    });

    test('les classes ajoutées survivent à un redémarrage', () async {
      final state = AppState();
      await state.init();
      state.addClass('5ème A', fr);

      await state.flushPendingSaves();

      final reloaded = AppState();
      await reloaded.init();
      expect(reloaded.classes.map((c) => c.name), ['5ème A']);
    });

    test('deleteClass retire la classe et persiste', () async {
      final state = AppState();
      await state.init();
      final a = state.addClass('5ème A', fr);
      state.addClass('6ème B', fr);

      state.deleteClass(a);
      await state.flushPendingSaves();

      expect(state.classes.map((c) => c.name), ['6ème B']);

      final reloaded = AppState();
      await reloaded.init();
      expect(reloaded.classes.map((c) => c.name), ['6ème B']);
    });

    test('notifie ses auditeurs à chaque modification', () async {
      final state = AppState();
      await state.init();

      var notifications = 0;
      state.addListener(() => notifications++);

      state.addClass('5ème A', fr);
      expect(notifications, 1);

      state.deleteClass(state.classes.first);
      expect(notifications, 2);
    });
  });

  group('AppState — salles enregistrées', () {
    test('addSavedRoom ajoute une copie, pas une référence', () async {
      final state = AppState();
      await state.init();
      final room = Room(rows: 2, cols: 2);

      final saved = state.addSavedRoom('B204', room);
      room.toggle(
        0,
        0,
      ); // retouche la salle d'origine après l'avoir enregistrée

      expect(state.savedRooms, hasLength(1));
      expect(
        saved.room.isSeat(0, 0),
        isTrue,
        reason: 'la salle enregistrée ne doit pas suivre l\'originale',
      );
    });

    test('les salles enregistrées survivent à un redémarrage', () async {
      final state = AppState();
      await state.init();
      state.addSavedRoom('B204', Room(rows: 3, cols: 4));

      await state.flushPendingSaves();

      final reloaded = AppState();
      await reloaded.init();
      expect(reloaded.savedRooms.map((r) => r.name), ['B204']);
    });

    test(
      'updateSavedRoom remplace la géométrie sans changer id ni nom',
      () async {
        final state = AppState();
        await state.init();
        final saved = state.addSavedRoom('B204', Room(rows: 2, cols: 2));

        state.updateSavedRoom(saved.id, Room(rows: 5, cols: 6));

        expect(state.savedRooms.single.id, saved.id);
        expect(state.savedRooms.single.name, 'B204');
        expect(state.savedRooms.single.room.rows, 5);
        expect(state.savedRooms.single.room.cols, 6);
      },
    );

    test('updateSavedRoom sur un id inconnu ne fait rien', () async {
      final state = AppState();
      await state.init();
      state.addSavedRoom('B204', Room(rows: 2, cols: 2));

      state.updateSavedRoom('inconnu', Room(rows: 9, cols: 9));

      expect(state.savedRooms.single.room.rows, 2);
    });

    test('renameSavedRoom change le nom', () async {
      final state = AppState();
      await state.init();
      final saved = state.addSavedRoom('B204', Room());

      state.renameSavedRoom(saved.id, 'C105');

      expect(state.savedRooms.single.name, 'C105');
    });

    test('deleteSavedRoom retire la salle et persiste', () async {
      final state = AppState();
      await state.init();
      final saved = state.addSavedRoom('B204', Room());
      state.addSavedRoom('C105', Room());

      state.deleteSavedRoom(saved.id);
      await state.flushPendingSaves();

      expect(state.savedRooms.map((r) => r.name), ['C105']);

      final reloaded = AppState();
      await reloaded.init();
      expect(reloaded.savedRooms.map((r) => r.name), ['C105']);
    });

    test('savedRoomById retrouve la salle, ou renvoie null si absente ou '
        'orpheline', () async {
      final state = AppState();
      await state.init();
      final saved = state.addSavedRoom('B204', Room());

      expect(state.savedRoomById(saved.id)?.name, 'B204');
      expect(state.savedRoomById('inconnu'), isNull);
      expect(state.savedRoomById(null), isNull);
    });

    test('savedRoomNameExists détecte les doublons, en excluant une salle '
        'donnée', () async {
      final state = AppState();
      await state.init();
      final saved = state.addSavedRoom('B204', Room());

      expect(state.savedRoomNameExists('B204'), isTrue);
      expect(state.savedRoomNameExists('C105'), isFalse);
      expect(
        state.savedRoomNameExists('B204', excludingId: saved.id),
        isFalse,
        reason: 'une salle ne doit pas être comptée en doublon d\'elle-même',
      );
    });
  });
}
