/// Où le dépôt range les listes (classes, salles) : des textes désignés par une
/// clé. Les préférences de l'application restent, elles, dans
/// shared_preferences.
library;

import 'package:shared_preferences/shared_preferences.dart';

abstract class KeyValueStore {
  /// Le texte rangé sous [key], ou `null` s'il n'y en a pas. Lève une erreur
  /// si le stockage ne peut pas être lu.
  Future<String?> read(String key);

  /// Lève une erreur si l'écriture échoue.
  Future<void> write(String key, String value);
}

/// Rangement dans shared_preferences : le seul possible sur le Web.
class PreferencesStore implements KeyValueStore {
  const PreferencesStore();

  @override
  Future<String?> read(String key) async =>
      (await SharedPreferences.getInstance()).getString(key);

  @override
  Future<void> write(String key, String value) async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setString(key, value)) {
      throw StateError('Impossible d\'écrire la préférence $key.');
    }
  }
}
