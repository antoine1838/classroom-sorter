/// Stockage local (hors-ligne) : classes et salles dans des fichiers (dans
/// shared_preferences sur le Web), réglages dans shared_preferences.
library;

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/classroom.dart';
import '../models/saved_room.dart';
import 'file_store.dart';
import 'key_value_store.dart';

enum RepositoryLoadStatus {
  ok,
  recoveredFromBackup,

  /// La liste a été lue, moins quelques enregistrements illisibles.
  recoveredPartially,
  corrupted,
}

class RepositoryLoadResult<T> {
  final T data;
  final RepositoryLoadStatus status;

  /// Enregistrements illisibles laissés de côté, pour
  /// [RepositoryLoadStatus.recoveredPartially] ; 0 sinon.
  final int skipped;

  /// Données internes aux enregistrements qui ont été nettoyées sans écarter
  /// l'enregistrement lui-même.
  final DataCleanup cleanup;

  const RepositoryLoadResult(
    this.data,
    this.status, {
    this.skipped = 0,
    this.cleanup = const DataCleanup(),
  });
}

typedef _DecodedRecord<T> = ({T data, DataCleanup cleanup});

_DecodedRecord<ClassGroup> _decodeClassGroup(Map<String, dynamic> json) {
  final decoded = ClassGroup.fromJsonWithCleanup(json);
  return (data: decoded.classGroup, cleanup: decoded.cleanup);
}

_DecodedRecord<SavedRoom> _decodeSavedRoom(Map<String, dynamic> json) =>
    (data: SavedRoom.fromJson(json), cleanup: const DataCleanup());

class Repository {
  Repository({KeyValueStore? store}) : _store = store ?? defaultStore;

  /// Où vont les listes. [useDeviceStorage] le règle au démarrage de
  /// l'application ; les tests gardent les préférences simulées.
  static KeyValueStore defaultStore = const PreferencesStore();

  static void useDeviceStorage() => defaultStore = createDefaultStore(const [
    _key,
    _backupKey,
    _corruptKey,
    _savedRoomsKey,
    _savedRoomsBackupKey,
    _savedRoomsCorruptKey,
  ]);

  final KeyValueStore _store;

  static const _key = 'plandeclasse_classes_v1';
  static const _backupKey = 'plandeclasse_classes_v1_backup';
  static const _corruptKey = 'plandeclasse_classes_v1_corrupt';
  static const _viewModeKey = 'plandeclasse_students_view_mode_v1';
  static const _windowBoundsKey = 'plandeclasse_window_bounds_v1';
  static const _windowMaximizedKey = 'plandeclasse_window_maximized_v1';
  static const _savedRoomsKey = 'plandeclasse_saved_rooms_v1';
  static const _savedRoomsBackupKey = 'plandeclasse_saved_rooms_v1_backup';
  static const _savedRoomsCorruptKey = 'plandeclasse_saved_rooms_v1_corrupt';
  static const _genderColorPaletteKey = 'plandeclasse_gender_color_palette_v1';
  static const _localePreferenceKey = 'plandeclasse_locale_preference_v1';
  static const _themePreferenceKey = 'plandeclasse_theme_preference_v1';
  static const _tutorialSeenKey = 'plandeclasse_tutorial_seen_v1';

  Future<List<ClassGroup>> load() async => (await loadClassesWithStatus()).data;

  Future<RepositoryLoadResult<List<ClassGroup>>> loadClassesWithStatus() =>
      _loadList(
        key: _key,
        backupKey: _backupKey,
        corruptKey: _corruptKey,
        fromJson: _decodeClassGroup,
      );

  Future<void> save(List<ClassGroup> classes) {
    // Sérialiser avant le premier await fige l'état correspondant exactement
    // à cette demande de sauvegarde, même si les modèles mutables évoluent
    // pendant l'écriture asynchrone.
    final raw = jsonEncode(classes.map((c) => c.toJson()).toList());
    return _saveList(
      key: _key,
      backupKey: _backupKey,
      corruptKey: _corruptKey,
      raw: raw,
      fromJson: _decodeClassGroup,
    );
  }

  /// Retourne le nom brut stocké (ex. `'complete'`/`'compact'`), ou `null` si
  /// jamais réglé. La conversion en [StudentsViewMode] se fait côté AppState.
  Future<String?> loadStudentsViewMode() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_viewModeKey);
  }

  Future<void> saveStudentsViewMode(String mode) async {
    final prefs = await SharedPreferences.getInstance();
    await _setString(prefs, _viewModeKey, mode);
  }

  /// Nom brut de la palette choisie (ex. `'violetAmbre'`), ou `null` si
  /// jamais réglée. La conversion en [GenderColorPalette] se fait côté
  /// AppState.
  Future<String?> loadGenderColorPalette() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_genderColorPaletteKey);
  }

  Future<void> saveGenderColorPalette(String palette) async {
    final prefs = await SharedPreferences.getInstance();
    await _setString(prefs, _genderColorPaletteKey, palette);
  }

  Future<String?> loadLocalePreference() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_localePreferenceKey);
  }

  Future<void> saveLocalePreference(String localePreference) async {
    final prefs = await SharedPreferences.getInstance();
    await _setString(prefs, _localePreferenceKey, localePreference);
  }

  Future<String?> loadThemePreference() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_themePreferenceKey);
  }

  Future<void> saveThemePreference(String themePreference) async {
    final prefs = await SharedPreferences.getInstance();
    await _setString(prefs, _themePreferenceKey, themePreference);
  }

  Future<bool> loadTutorialSeen() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_tutorialSeenKey) ?? false;
  }

  Future<void> saveTutorialSeen(bool seen) async {
    final prefs = await SharedPreferences.getInstance();
    final written = await prefs.setBool(_tutorialSeenKey, seen);
    if (!written) {
      throw StateError('Impossible d\'écrire la préférence $_tutorialSeenKey.');
    }
  }

  /// Taille/position de la fenêtre desktop (Windows/macOS/Linux), ou `null`
  /// si jamais sauvegardée. Pas de dépendance à `dart:ui` ici (types bruts),
  /// c'est à l'appelant (main.dart) de les convertir en Offset/Size.
  Future<({double x, double y, double width, double height})?>
  loadWindowBounds() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_windowBoundsKey);
    if (raw == null) return null;
    final parts = raw.split(',').map(double.tryParse).toList();
    if (parts.length != 4 || parts.any((p) => p == null)) return null;
    return (x: parts[0]!, y: parts[1]!, width: parts[2]!, height: parts[3]!);
  }

  Future<void> saveWindowBounds(
    double x,
    double y,
    double width,
    double height,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    await _setString(prefs, _windowBoundsKey, '$x,$y,$width,$height');
  }

  /// Agrandie ou non, à part des dimensions : celles-ci restent celles de la
  /// fenêtre non agrandie.
  Future<bool> loadWindowMaximized() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_windowMaximizedKey) == 'true';
  }

  Future<void> saveWindowMaximized(bool maximized) async {
    final prefs = await SharedPreferences.getInstance();
    await _setString(prefs, _windowMaximizedKey, '$maximized');
  }

  /// Salles enregistrées par l'utilisateur (voir [SavedRoom]), indépendantes
  /// des classes.
  Future<List<SavedRoom>> loadSavedRooms() async =>
      (await loadSavedRoomsWithStatus()).data;

  Future<RepositoryLoadResult<List<SavedRoom>>> loadSavedRoomsWithStatus() =>
      _loadList(
        key: _savedRoomsKey,
        backupKey: _savedRoomsBackupKey,
        corruptKey: _savedRoomsCorruptKey,
        fromJson: _decodeSavedRoom,
      );

  Future<void> saveSavedRooms(List<SavedRoom> rooms) {
    final raw = jsonEncode(rooms.map((r) => r.toJson()).toList());
    return _saveList(
      key: _savedRoomsKey,
      backupKey: _savedRoomsBackupKey,
      corruptKey: _savedRoomsCorruptKey,
      raw: raw,
      fromJson: _decodeSavedRoom,
    );
  }

  /// Les données d'origine mises de côté parce qu'elles étaient illisibles ou
  /// incohérentes, réunies telles quelles dans un texte JSON ; `null` s'il n'y
  /// en a pas.
  Future<String?> loadRecoveryData() async {
    final classes = await _store.read(_corruptKey);
    final savedRooms = await _store.read(_savedRoomsCorruptKey);
    if (classes == null && savedRooms == null) return null;
    return jsonEncode({
      'format': 'plandeclasse.recovery',
      'classes': classes,
      'savedRooms': savedRooms,
    });
  }

  Future<RepositoryLoadResult<List<T>>> _loadList<T>({
    required String key,
    required String backupKey,
    required String corruptKey,
    required _DecodedRecord<T> Function(Map<String, dynamic>) fromJson,
  }) async {
    final raw = await _store.read(key);
    if (raw == null || raw.isEmpty) {
      // Liste absente ou vidée (écriture interrompue) : la copie de secours,
      // s'il y en a une, évite de repartir de zéro et de l'écraser ensuite.
      return await _loadBackup(key, backupKey, fromJson) ??
          RepositoryLoadResult(
            List<T>.empty(growable: true),
            RepositoryLoadStatus.ok,
          );
    }

    final decoded = _tryDecodeList(raw, fromJson);
    if (decoded != null) {
      return RepositoryLoadResult(
        decoded.data,
        RepositoryLoadStatus.ok,
        cleanup: decoded.cleanup,
      );
    }

    // Ne jamais écraser la seule trace des données illisibles : une copie
    // séparée reste disponible pour une récupération manuelle éventuelle.
    await _preserveCorruptData(corruptKey, raw);

    // Un enregistrement illisible ne doit pas emporter les autres : la liste
    // la plus récente, moins ses enregistrements illisibles, vaut mieux que
    // la dernière sauvegarde, qui ignore le travail fait depuis.
    final partial = _decodeLenient(raw, fromJson);
    if (partial != null && partial.items.isNotEmpty) {
      return RepositoryLoadResult(
        partial.items,
        RepositoryLoadStatus.recoveredPartially,
        skipped: partial.skipped,
        cleanup: partial.cleanup,
      );
    }

    return await _loadBackup(key, backupKey, fromJson) ??
        RepositoryLoadResult(
          List<T>.empty(growable: true),
          RepositoryLoadStatus.corrupted,
        );
  }

  /// La copie de secours si elle est lisible, en réparant au passage la liste
  /// principale ; `null` sinon.
  Future<RepositoryLoadResult<List<T>>?> _loadBackup<T>(
    String key,
    String backupKey,
    _DecodedRecord<T> Function(Map<String, dynamic>) fromJson,
  ) async {
    final raw = await _store.read(backupKey);
    if (raw == null || raw.isEmpty) return null;
    final backup = _tryDecodeList(raw, fromJson);
    if (backup == null) return null;
    try {
      await _store.write(key, raw);
    } catch (_) {
      // Les données de secours restent chargées pour cette session.
    }
    return RepositoryLoadResult(
      backup.data,
      RepositoryLoadStatus.recoveredFromBackup,
      cleanup: backup.cleanup,
    );
  }

  Future<void> _saveList<T>({
    required String key,
    required String backupKey,
    required String corruptKey,
    required String raw,
    required _DecodedRecord<T> Function(Map<String, dynamic>) fromJson,
  }) async {
    final previous = await _store.read(key);
    final decodedPrevious = previous == null || previous.isEmpty
        ? null
        : _tryDecodeList(previous, fromJson);
    final previousIsValid =
        decodedPrevious != null && decodedPrevious.cleanup.isEmpty;

    if (previousIsValid) {
      await _store.write(backupKey, previous!);
    } else if (previous != null && previous.isNotEmpty) {
      await _preserveCorruptData(corruptKey, previous);
    }

    await _store.write(key, raw);

    // Première sauvegarde, ou valeur principale antérieure corrompue sans
    // secours exploitable : initialiser aussi un point de restauration.
    final backup = await _store.read(backupKey);
    final decodedBackup = backup == null || backup.isEmpty
        ? null
        : _tryDecodeList(backup, fromJson);
    final backupIsValid =
        decodedBackup != null && decodedBackup.cleanup.isEmpty;
    if (!previousIsValid && !backupIsValid) {
      await _store.write(backupKey, raw);
    }
  }

  ({List<T> data, DataCleanup cleanup})? _tryDecodeList<T>(
    String raw,
    _DecodedRecord<T> Function(Map<String, dynamic>) fromJson,
  ) {
    try {
      final list = (jsonDecode(raw) as List).cast<Map<String, dynamic>>();
      final data = <T>[];
      var cleanup = const DataCleanup();
      for (final entry in list) {
        final decoded = fromJson(entry);
        data.add(decoded.data);
        cleanup = cleanup + decoded.cleanup;
      }
      return (data: data, cleanup: cleanup);
    } catch (_) {
      return null;
    }
  }

  /// Lit chaque enregistrement séparément : ceux qui échouent sont comptés et
  /// laissés de côté. `null` quand [raw] n'est pas une liste JSON.
  ({List<T> items, int skipped, DataCleanup cleanup})? _decodeLenient<T>(
    String raw,
    _DecodedRecord<T> Function(Map<String, dynamic>) fromJson,
  ) {
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      return null;
    }
    if (decoded is! List<Object?>) return null;
    final items = <T>[];
    var skipped = 0;
    var cleanup = const DataCleanup();
    for (final entry in decoded) {
      try {
        final item = fromJson(entry as Map<String, dynamic>);
        items.add(item.data);
        cleanup = cleanup + item.cleanup;
      } catch (_) {
        skipped++;
      }
    }
    return (items: items, skipped: skipped, cleanup: cleanup);
  }

  Future<void> _preserveCorruptData(String key, String raw) async {
    try {
      await _store.write(key, raw);
    } catch (_) {
      // La lecture reste possible sans faire planter l'application. Le statut
      // « corrupted » avertira l'utilisateur même si cette copie échoue.
    }
  }

  Future<void> _setString(
    SharedPreferences prefs,
    String key,
    String value,
  ) async {
    final written = await prefs.setString(key, value);
    if (!written) {
      throw StateError('Impossible d\'écrire la préférence $key.');
    }
  }
}
