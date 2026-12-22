/// Un fichier par clé, remplacé d'un seul coup : une coupure pendant une
/// écriture laisse l'ancienne version intacte, et n'atteint pas les autres
/// fichiers (dont la copie de secours).
library;

import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'key_value_store.dart';

KeyValueStore createDefaultStore(List<String> keys) => FileStore(
  directory: () async =>
      Directory('${(await getApplicationSupportDirectory()).path}/data'),
  legacyKeys: keys,
);

class FileStore implements KeyValueStore {
  FileStore({required this._directory, this.legacyKeys = const []});

  final Future<Directory> Function() _directory;

  /// Clés que les versions précédentes rangeaient dans shared_preferences.
  final List<String> legacyKeys;

  Future<void>? _migration;

  @override
  Future<String?> read(String key) async {
    await _migrate();
    final file = await _file(key);
    if (!await file.exists()) return null;
    // Des octets abîmés ne doivent pas empêcher de lire : le texte obtenu sera
    // reconnu illisible, et la copie de secours prendra le relais.
    return utf8.decode(await file.readAsBytes(), allowMalformed: true);
  }

  @override
  Future<void> write(String key, String value) async {
    await _migrate();
    await _replace(await _file(key), value);
  }

  Future<File> _file(String key) async =>
      File('${(await _directory()).path}/$key.json');

  Future<void> _replace(File file, String value) async {
    await file.parent.create(recursive: true);
    final temporary = File('${file.path}.tmp');
    await temporary.writeAsString(value, flush: true);
    await temporary.rename(file.path);
  }

  /// Une seule migration à la fois ; en cas d'échec, elle sera retentée.
  Future<void> _migrate() => _migration ??= _moveLegacyValues().onError((
    Object error,
    StackTrace stackTrace,
  ) {
    _migration = null;
    Error.throwWithStackTrace(error, stackTrace);
  });

  /// Déplace les données des préférences vers les fichiers. Une valeur n'est
  /// retirée des préférences qu'une fois relue à l'identique dans son fichier ;
  /// si le fichier existe avec un autre contenu, rien n'est touché.
  Future<void> _moveLegacyValues() async {
    final prefs = await SharedPreferences.getInstance();
    for (final key in legacyKeys) {
      final value = prefs.getString(key);
      if (value == null) continue;
      final file = await _file(key);
      if (!await file.exists()) await _replace(file, value);
      if (await file.readAsString() == value) await prefs.remove(key);
    }
  }
}
