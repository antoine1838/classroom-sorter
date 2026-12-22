// Stockage en fichiers : remplacement d'un seul coup, reprise des données des
// préférences, et lecture qui survit à un fichier abîmé.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import 'package:plandeclasse/data/file_store_io.dart';
import 'package:plandeclasse/data/key_value_store.dart';
import 'package:plandeclasse/data/repository.dart';
import 'package:plandeclasse/models/classroom.dart';

/// Des préférences qui refusent d'écrire, comme un navigateur au quota plein.
class _ReadOnlyPreferences extends InMemorySharedPreferencesStore {
  _ReadOnlyPreferences() : super.empty();

  @override
  Future<bool> setValue(String valueType, String key, Object value) async =>
      false;
}

const _key = 'plandeclasse_classes_v1';
const _backupKey = 'plandeclasse_classes_v1_backup';

void main() {
  late Directory directory;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    directory = Directory.systemTemp.createTempSync('plandeclasse_test');
  });
  tearDown(() => directory.deleteSync(recursive: true));

  FileStore store({List<String> legacyKeys = const []}) => FileStore(
    directory: () async => Directory('${directory.path}/data'),
    legacyKeys: legacyKeys,
  );
  File file(String key) => File('${directory.path}/data/$key.json');

  test('écrit puis relit, en remplaçant le contenu précédent', () async {
    final files = store();
    expect(await files.read(_key), isNull);

    await files.write(_key, 'un');
    await files.write(_key, 'deux — élève');

    expect(await files.read(_key), 'deux — élève');
    expect(
      Directory('${directory.path}/data').listSync(),
      hasLength(1),
      reason: 'aucun fichier temporaire ne reste',
    );
  });

  test('les données des préférences passent dans des fichiers', () async {
    SharedPreferences.setMockInitialValues({_key: '[1]', _backupKey: '[2]'});

    final files = store(legacyKeys: [_key, _backupKey]);
    expect(await files.read(_key), '[1]');

    expect(file(_backupKey).readAsStringSync(), '[2]');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getKeys(), isEmpty);
  });

  test('un fichier existant différent n’est ni écrasé ni effacé', () async {
    SharedPreferences.setMockInitialValues({_key: 'ancien'});
    file(_key)
      ..createSync(recursive: true)
      ..writeAsStringSync('récent');

    expect(await store(legacyKeys: [_key]).read(_key), 'récent');

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(_key), 'ancien');
  });

  test('une migration impossible garde les données et se retente', () async {
    SharedPreferences.setMockInitialValues({_key: '[1]'});
    // Un fichier là où il faudrait un dossier : l'écriture échoue.
    final blocker = File('${directory.path}/data')..createSync();
    final files = store(legacyKeys: [_key]);

    await expectLater(files.read(_key), throwsA(isA<FileSystemException>()));
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(_key), '[1]');

    blocker.deleteSync();
    expect(await files.read(_key), '[1]');
  });

  test('une écriture refusée par les préférences lève une erreur', () async {
    SharedPreferencesStorePlatform.instance = _ReadOnlyPreferences();

    await expectLater(
      const PreferencesStore().write(_key, '[]'),
      throwsStateError,
    );
  });

  group('avec le dépôt', () {
    Repository repository() => Repository(store: store());

    Future<void> saveTwice() async {
      await repository().save([ClassGroup(id: 'a', name: 'Première')]);
      await repository().save([ClassGroup(id: 'a', name: 'Seconde')]);
    }

    for (final (label, bytes) in [
      ('vidé', <int>[]),
      ('tronqué', '[{"id":'.codeUnits),
      ('aux octets abîmés', <int>[0xff, 0xfe, 0x00]),
    ]) {
      test('un fichier principal $label laisse place au secours', () async {
        await saveTwice();
        file(_key).writeAsBytesSync(bytes);

        final result = await repository().loadClassesWithStatus();

        expect(result.status, RepositoryLoadStatus.recoveredFromBackup);
        expect(result.data.single.name, 'Première');
      });
    }

    test('un fichier principal disparu laisse place au secours', () async {
      await saveTwice();
      file(_key).deleteSync();

      final result = await repository().loadClassesWithStatus();

      expect(result.status, RepositoryLoadStatus.recoveredFromBackup);
      expect(file(_key).existsSync(), isTrue, reason: 'réparé');
    });
  });
}
