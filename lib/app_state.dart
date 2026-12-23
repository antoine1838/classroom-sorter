/// État global de l'application (liste des classes) + persistance.
///
/// On utilise un simple [ChangeNotifier] du cœur de Flutter : les écrans
/// écoutent via [ListenableBuilder]. Les objets (classe, élève, règle…) sont
/// modifiés directement dans l'UI, puis on appelle [touch] pour notifier et
/// sauvegarder.
library;

import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart' show ThemeMode;
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter/widgets.dart' show Locale;

import 'data/repository.dart';
import 'models/classroom.dart';
import 'models/plan_snapshot.dart';
import 'models/room.dart';
import 'models/saved_room.dart';
import 'models/student.dart' show GenderColorPalette;
import 'l10n/generated/app_localizations.dart';

/// Classe d'exemple prête à l'emploi, pour découvrir l'appli ou refaire des
/// captures d'écran sans ressaisir des données à la main.
const String demoClassAsset = 'assets/demo/demo_class_6emeb.json';

/// Identifiant unique simple (horodatage + aléatoire), sans dépendance externe.
///
/// Le tirage reste sous 2^31 : en dart2js `1 << 32` vaut 0 (décalage sur
/// 32 bits) et `nextInt` lève alors une `RangeError`.
String newId() =>
    '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}'
    '${Random().nextInt(0x7fffffff).toRadixString(36)}';

/// Vue de l'onglet Élèves : [complete] (une colonne par valeur possible, à
/// cocher) ou [compact] (une colonne par attribut, tap pour cycler).
enum StudentsViewMode { complete, compact }

enum LocalePreference { system, french, english }

enum ThemePreference { system, light, dark }

/// Types de messages de persistance affichés par l'interface.
///
/// L'état conserve l'événement, l'écran fournit le texte localisé.
enum PersistenceNotice {
  classesRecovered,
  roomsRecovered,
  classesCleaned,

  /// Quelques classes ou salles illisibles ont été laissées de côté ; leur
  /// nombre est dans [AppState.skippedClassCount] / [AppState.skippedRoomCount].
  classesPartial,
  roomsPartial,
  classesCorrupted,
  roomsCorrupted,

  /// Le stockage n'a pas pu être lu du tout (voir [AppState.loadFailed]).
  loadFailed,
  saveFailed,
}

typedef _PersistenceBatch = ({
  bool saveClasses,
  bool saveRooms,
  String? viewMode,
  String? palette,
  String? localePreference,
  String? themePreference,
  bool? tutorialSeen,
});

class AppState extends ChangeNotifier {
  final Repository _repo;

  AppState({Repository? repository}) : _repo = repository ?? Repository();

  List<ClassGroup> classes = [];
  List<SavedRoom> savedRooms = [];
  bool loading = true;
  StudentsViewMode studentsViewMode = StudentsViewMode.complete;
  GenderColorPalette genderColorPalette = GenderColorPalette.tealCorail;
  LocalePreference localePreference = LocalePreference.system;
  ThemePreference themePreference = ThemePreference.system;
  bool tutorialSeen = false;

  /// Classes et salles enregistrées illisibles, laissées de côté au chargement.
  int skippedClassCount = 0;
  int skippedRoomCount = 0;

  /// Éléments incohérents retirés à l'intérieur des classes chargées. Une
  /// archive invalide apparaît ici sans faire disparaître sa classe.
  DataCleanup loadedClassCleanup = const DataCleanup();

  /// Le stockage n'a pas pu être lu : rien n'est écrit sur les classes et les
  /// salles de cette session, pour ne pas écraser des données que l'on n'a
  /// pas pu lire.
  bool loadFailed = false;

  String? _loadNotice;
  bool _loadNoticeIsError = false;
  List<PersistenceNotice> _loadNotices = const [];
  String? _saveError;
  Object? _lastPersistenceError;

  bool _classesDirty = false;
  bool _savedRoomsDirty = false;
  String? _pendingStudentsViewMode;
  String? _pendingGenderColorPalette;
  String? _pendingLocalePreference;
  String? _pendingThemePreference;
  bool? _pendingTutorialSeen;
  // Parties dont la dernière écriture a échoué : réécrites au prochain lot.
  _PersistenceBatch? _failedParts;
  Future<void>? _persistenceLoop;

  String? get persistenceMessage => _saveError ?? _loadNotice;
  List<PersistenceNotice> get persistenceNotices => _saveError != null
      ? const [PersistenceNotice.saveFailed]
      : List.unmodifiable(_loadNotices);
  bool get persistenceMessageIsError =>
      _saveError != null || _loadNoticeIsError;
  bool get canRetryPersistence => _saveError != null;
  Object? get lastPersistenceError => _lastPersistenceError;

  /// La dernière écriture des classes ou des salles a échoué. Reste vrai même
  /// si le bandeau d'erreur a été fermé.
  bool get saveFailing => _saveFailing;
  bool _saveFailing = false;

  /// Fermer maintenant ferait perdre des classes ou des salles : écriture en
  /// échec ou toujours en cours, ou saisie dans une session qui n'écrit rien.
  bool get wouldLoseData =>
      _saveFailing ||
      _persistenceLoop != null ||
      (loadFailed && (classes.isNotEmpty || savedRooms.isNotEmpty));

  /// Charge les données et les réglages. Ne lève jamais : une erreur de lecture
  /// est signalée par [loadFailed] et un bandeau, jamais par un écran de
  /// chargement qui ne se termine pas.
  Future<void> init() async {
    try {
      final classLoad = await _repo.loadClassesWithStatus();
      final roomLoad = await _repo.loadSavedRoomsWithStatus();
      classes = classLoad.data;
      savedRooms = roomLoad.data;
      _setLoadNotice(classLoad, roomLoad);
      _persistCleanedClasses();
    } catch (_) {
      _setLoadFailed();
    }
    try {
      await _loadPreferences();
    } catch (_) {
      // Les réglages gardent leurs valeurs par défaut : mieux vaut une
      // application qui s'ouvre qu'un écran de chargement infini.
    }
    loading = false;
    notifyListeners();
  }

  /// Le nettoyage fait au chargement n'existe qu'en mémoire : sans réécriture,
  /// le même bandeau reviendrait à chaque lancement tant qu'aucune classe n'est
  /// modifiée. L'écriture garde les données d'origine dans la copie de
  /// récupération du dépôt (clé `_corruptKey` du dépôt).
  void _persistCleanedClasses() {
    if (loadFailed || loadedClassCleanup.isEmpty) return;
    _classesDirty = true;
    _startPersistence();
  }

  Future<void> _loadPreferences() async {
    final rawMode = await _repo.loadStudentsViewMode();
    if (rawMode == StudentsViewMode.compact.name) {
      studentsViewMode = StudentsViewMode.compact;
    }
    final rawPalette = await _repo.loadGenderColorPalette();
    genderColorPalette = GenderColorPalette.values.firstWhere(
      (p) => p.name == rawPalette,
      orElse: () => GenderColorPalette.tealCorail,
    );
    final rawLocalePreference = await _repo.loadLocalePreference();
    localePreference = LocalePreference.values.firstWhere(
      (preference) => preference.name == rawLocalePreference,
      orElse: () => LocalePreference.system,
    );
    final rawThemePreference = await _repo.loadThemePreference();
    themePreference = ThemePreference.values.firstWhere(
      (preference) => preference.name == rawThemePreference,
      orElse: () => ThemePreference.system,
    );
    tutorialSeen = await _repo.loadTutorialSeen();
  }

  void setStudentsViewMode(StudentsViewMode mode) {
    if (studentsViewMode == mode) return;
    studentsViewMode = mode;
    _pendingStudentsViewMode = mode.name;
    notifyListeners();
    _startPersistence();
  }

  void setGenderColorPalette(GenderColorPalette palette) {
    if (genderColorPalette == palette) return;
    genderColorPalette = palette;
    _pendingGenderColorPalette = palette.name;
    notifyListeners();
    _startPersistence();
  }

  Locale? get locale => switch (localePreference) {
    LocalePreference.system => null,
    LocalePreference.french => const Locale('fr'),
    LocalePreference.english => const Locale('en'),
  };

  void setLocalePreference(LocalePreference preference) {
    if (localePreference == preference) return;
    localePreference = preference;
    _pendingLocalePreference = preference.name;
    notifyListeners();
    _startPersistence();
  }

  ThemeMode get themeMode => switch (themePreference) {
    ThemePreference.system => ThemeMode.system,
    ThemePreference.light => ThemeMode.light,
    ThemePreference.dark => ThemeMode.dark,
  };

  void setThemePreference(ThemePreference preference) {
    if (themePreference == preference) return;
    themePreference = preference;
    _pendingThemePreference = preference.name;
    notifyListeners();
    _startPersistence();
  }

  void markTutorialSeen() {
    if (tutorialSeen) return;
    tutorialSeen = true;
    _pendingTutorialSeen = true;
    notifyListeners();
    _startPersistence();
  }

  /// Les noms générés viennent de [l10n] : ils suivent la langue de
  /// l'interface au moment où la classe est créée.
  ClassGroup addClass(String name, AppLocalizations l10n) {
    final c = ClassGroup(
      id: newId(),
      name: name.trim().isEmpty ? l10n.newClass : name.trim(),
    );
    classes.add(c);
    touch();
    return c;
  }

  /// Ajoute la classe de démo (6ème B, 20 élèves déjà remplis) depuis
  /// [demoClassAsset], avec un nouvel id pour ne jamais entrer en conflit
  /// avec une classe déjà ajoutée.
  Future<ClassGroup> addDemoClass() async {
    final c = await loadTemporaryDemoClass();
    classes.add(c);
    touch();
    return c;
  }

  /// Charge la démo pour le tutoriel sans l'ajouter ni la sauvegarder.
  ///
  /// L'éditeur peut la modifier normalement, mais [touch] ne sérialise que
  /// [classes] : fermer le tutoriel ne laisse donc aucune classe d'exemple.
  Future<ClassGroup> loadTemporaryDemoClass() async {
    final raw = await rootBundle.loadString(demoClassAsset);
    final json = jsonDecode(raw) as Map<String, dynamic>;
    return ClassGroup.fromJson({...json, 'id': newId()});
  }

  void deleteClass(ClassGroup c) {
    classes.remove(c);
    touch();
  }

  /// Archive explicitement l'état actuel de [source].
  ///
  /// Cette opération ne dépend pas de la validation du plan : l'utilisateur
  /// choisit lui-même quand une version mérite d'être conservée.
  PlanSnapshot archivePlan(ClassGroup source, String label) {
    final snapshot = PlanSnapshot.fromClassGroup(
      id: newId(),
      label: label.trim(),
      source: source,
    );
    source.snapshots.add(snapshot);
    touch();
    return snapshot;
  }

  void deletePlanSnapshot(ClassGroup source, String snapshotId) {
    source.snapshots.removeWhere((snapshot) => snapshot.id == snapshotId);
    touch();
  }

  /// Restaure un instantané dans une nouvelle classe, sans toucher à la classe
  /// qui porte l'archive ni à l'archive elle-même.
  ClassGroup restorePlanSnapshot(
    ClassGroup source,
    PlanSnapshot snapshot,
    AppLocalizations l10n,
  ) {
    final restored = snapshot.toClassGroup(
      id: newId(),
      name: _restoredClassName(source.name, snapshot.label, l10n),
    );
    classes.add(restored);
    touch();
    return restored;
  }

  /// Ajoute une classe importée sans réutiliser son identifiant local.
  ClassGroup importClass(ClassGroup source, AppLocalizations l10n) {
    final base = source.name.trim().isEmpty ? l10n.importedClass : source.name;
    final imported = ClassGroup.fromJson(source.toJson())
      ..name = _uniqueClassName(l10n.importedName(base));
    // [id] est final : on recrée donc l'objet en remplaçant uniquement son id.
    final data = imported.toJson()..['id'] = newId();
    final copy = ClassGroup.fromJson(data);
    classes.add(copy);
    touch();
    return copy;
  }

  /// Ajoute le contenu d'une sauvegarde complète à l'existant : rien n'est
  /// remplacé. Les noms sont gardés, numérotés seulement s'ils sont déjà pris.
  void restoreBackup(List<ClassGroup> backup, List<SavedRoom> rooms) {
    for (final room in rooms) {
      // La salle garde son identifiant quand il est libre : les classes de la
      // sauvegarde qui en viennent y restent ainsi reliées.
      final id = savedRoomById(room.id) == null ? room.id : newId();
      savedRooms.add(SavedRoom(id: id, name: room.name, room: room.room));
    }
    for (final source in backup) {
      final data = source.toJson()
        ..['id'] = newId()
        ..['name'] = _uniqueClassName(source.name);
      classes.add(ClassGroup.fromJson(data));
    }
    if (rooms.isNotEmpty) _touchSavedRooms();
    touch();
  }

  String _restoredClassName(
    String sourceName,
    String snapshotLabel,
    AppLocalizations l10n,
  ) {
    final base = l10n.copyName(
      snapshotLabel.isEmpty ? sourceName : '$sourceName — $snapshotLabel',
    );
    if (!classes.any((cls) => cls.name == base)) return base;
    var suffix = 2;
    while (classes.any((cls) => cls.name == '$base $suffix')) {
      suffix++;
    }
    return '$base $suffix';
  }

  String _uniqueClassName(String base) {
    if (!classes.any((cls) => cls.name == base)) return base;
    var suffix = 2;
    while (classes.any((cls) => cls.name == '$base $suffix')) {
      suffix++;
    }
    return '$base $suffix';
  }

  /// À appeler après toute modification d'une classe pour rafraîchir + sauver.
  void touch() {
    _classesDirty = true;
    notifyListeners();
    _startPersistence();
  }

  SavedRoom? savedRoomById(String? id) {
    if (id == null) return null;
    for (final r in savedRooms) {
      if (r.id == id) return r;
    }
    return null;
  }

  bool savedRoomNameExists(String name, {String? excludingId}) =>
      savedRooms.any((r) => r.name == name && r.id != excludingId);

  void _touchSavedRooms() {
    _savedRoomsDirty = true;
    notifyListeners();
    _startPersistence();
  }

  /// Enregistre [room] (copiée, jamais partagée) comme une nouvelle salle
  /// nommée [name]. Si une salle porte déjà ce nom, l'appelant doit d'abord
  /// proposer de la remplacer via [updateSavedRoom] — cette méthode ajoute
  /// toujours une entrée distincte.
  SavedRoom addSavedRoom(String name, Room room) {
    final saved = SavedRoom(
      id: newId(),
      name: name,
      room: Room.fromJson(room.toJson()),
    );
    savedRooms.add(saved);
    _touchSavedRooms();
    return saved;
  }

  /// Remplace la géométrie d'une salle enregistrée existante par une copie
  /// de [room], en conservant son id et son nom.
  void updateSavedRoom(String id, Room room) {
    final saved = savedRoomById(id);
    if (saved == null) return;
    saved.room = Room.fromJson(room.toJson());
    _touchSavedRooms();
  }

  void renameSavedRoom(String id, String name) {
    final saved = savedRoomById(id);
    if (saved == null) return;
    saved.name = name;
    _touchSavedRooms();
  }

  void deleteSavedRoom(String id) {
    savedRooms.removeWhere((r) => r.id == id);
    _touchSavedRooms();
  }

  bool get _hasPendingPersistence =>
      _classesDirty ||
      _savedRoomsDirty ||
      _pendingStudentsViewMode != null ||
      _pendingGenderColorPalette != null ||
      _pendingLocalePreference != null ||
      _pendingThemePreference != null ||
      _pendingTutorialSeen != null;

  /// Une seule boucle d'écriture à la fois. Les modifications reçues pendant
  /// une sauvegarde sont regroupées dans le passage suivant, avec l'état le
  /// plus récent, plutôt que de lancer des écritures concurrentes.
  void _startPersistence() {
    if (!_hasPendingPersistence) return;
    _persistenceLoop ??= _drainPersistence();
  }

  Future<void> _drainPersistence() async {
    try {
      while (_hasPendingPersistence) {
        final result = await _persistBatch(_takePersistenceBatch());
        _applyPersistenceResult(result);
      }
    } finally {
      _persistenceLoop = null;
      // Défensif : une nouvelle mutation peut avoir été notifiée pendant la
      // finalisation de la boucle.
      if (_hasPendingPersistence) _startPersistence();
    }
  }

  /// Prend les modifications en attente, plus les parties dont la précédente
  /// écriture a échoué ([_failedParts]) : elles sont réessayées avec ce lot,
  /// une valeur plus récente l'emportant sur celle qui avait échoué.
  _PersistenceBatch _takePersistenceBatch() {
    final failed = _failedParts;
    final batch = (
      saveClasses:
          !loadFailed && (_classesDirty || (failed?.saveClasses ?? false)),
      saveRooms:
          !loadFailed && (_savedRoomsDirty || (failed?.saveRooms ?? false)),
      viewMode: _pendingStudentsViewMode ?? failed?.viewMode,
      palette: _pendingGenderColorPalette ?? failed?.palette,
      localePreference: _pendingLocalePreference ?? failed?.localePreference,
      themePreference: _pendingThemePreference ?? failed?.themePreference,
      tutorialSeen: _pendingTutorialSeen ?? failed?.tutorialSeen,
    );
    _failedParts = null;
    _classesDirty = false;
    _savedRoomsDirty = false;
    _pendingStudentsViewMode = null;
    _pendingGenderColorPalette = null;
    _pendingLocalePreference = null;
    _pendingThemePreference = null;
    _pendingTutorialSeen = null;
    return batch;
  }

  /// Écrit [batch] et renvoie la première erreur ainsi que les parties qui
  /// n'ont pas pu être écrites.
  Future<({Object? error, _PersistenceBatch failed})> _persistBatch(
    _PersistenceBatch batch,
  ) async {
    Object? firstError;
    Future<bool> attempt(Future<void> Function() save) async {
      try {
        await save();
        return true;
      } catch (error) {
        firstError ??= error;
        return false;
      }
    }

    Future<T?> attemptValue<T extends Object>(
      T? value,
      Future<void> Function(T value) save,
    ) async {
      if (value == null) return null;
      return await attempt(() => save(value)) ? null : value;
    }

    final failed = (
      saveClasses:
          batch.saveClasses && !await attempt(() => _repo.save(classes)),
      saveRooms:
          batch.saveRooms &&
          !await attempt(() => _repo.saveSavedRooms(savedRooms)),
      viewMode: await attemptValue(batch.viewMode, _repo.saveStudentsViewMode),
      palette: await attemptValue(batch.palette, _repo.saveGenderColorPalette),
      localePreference: await attemptValue(
        batch.localePreference,
        _repo.saveLocalePreference,
      ),
      themePreference: await attemptValue(
        batch.themePreference,
        _repo.saveThemePreference,
      ),
      tutorialSeen: await attemptValue(
        batch.tutorialSeen,
        _repo.saveTutorialSeen,
      ),
    );
    return (error: firstError, failed: failed);
  }

  /// Conserve les parties en échec pour le prochain lot (sans réessai
  /// automatique, pour ne pas boucler) et n'efface l'erreur affichée qu'une
  /// fois qu'il n'en reste plus aucune.
  void _applyPersistenceResult(
    ({Object? error, _PersistenceBatch failed}) result,
  ) {
    final failed = result.failed;
    final hasFailure =
        failed.saveClasses ||
        failed.saveRooms ||
        failed.viewMode != null ||
        failed.palette != null ||
        failed.localePreference != null ||
        failed.themePreference != null ||
        failed.tutorialSeen != null;
    _failedParts = hasFailure ? failed : null;
    final wasFailing = _saveFailing;
    _saveFailing = failed.saveClasses || failed.saveRooms;
    final error = result.error;
    if (error == null) {
      _clearSaveError();
    } else {
      _setSaveError(error);
    }
    // Le message a pu être fermé : il ne change alors pas, mais l'indicateur
    // permanent, lui, doit se mettre à jour.
    if (wasFailing != _saveFailing) notifyListeners();
  }

  /// Attend que l'état actuellement en attente soit écrit. Utile avant une
  /// opération qui dépend immédiatement des données persistées et dans les
  /// tests ; les interactions UI ordinaires restent non bloquantes.
  Future<void> flushPendingSaves() async {
    while (_persistenceLoop != null) {
      final loop = _persistenceLoop;
      if (loop != null) await loop;
    }
  }

  /// Voir [Repository.loadRecoveryData]. Un stockage illisible ne donne rien à
  /// exporter.
  Future<String?> loadRecoveryData() async {
    try {
      return await _repo.loadRecoveryData();
    } catch (_) {
      return null;
    }
  }

  /// Retente une sauvegarde complète après une erreur signalée à l'écran.
  void retryPersistence() {
    _classesDirty = true;
    _savedRoomsDirty = true;
    _pendingStudentsViewMode = studentsViewMode.name;
    _pendingGenderColorPalette = genderColorPalette.name;
    _pendingLocalePreference = localePreference.name;
    _pendingThemePreference = themePreference.name;
    _pendingTutorialSeen = tutorialSeen;
    _startPersistence();
  }

  void dismissPersistenceMessage() {
    if (_saveError != null) {
      _saveError = null;
      _lastPersistenceError = null;
    } else {
      _loadNotice = null;
      _loadNoticeIsError = false;
      _loadNotices = const [];
    }
    notifyListeners();
  }

  void _setLoadNotice(
    RepositoryLoadResult<List<ClassGroup>> classLoad,
    RepositoryLoadResult<List<SavedRoom>> roomLoad,
  ) {
    final messages = <String>[];
    final notices = <PersistenceNotice>[];
    var hasError = false;
    skippedClassCount = classLoad.skipped;
    skippedRoomCount = roomLoad.skipped;

    void addStatus(
      RepositoryLoadResult<Object?> load,
      String label,
      PersistenceNotice recovered,
      PersistenceNotice partial,
      PersistenceNotice corrupted,
    ) {
      switch (load.status) {
        case RepositoryLoadStatus.ok:
          break;
        case RepositoryLoadStatus.recoveredFromBackup:
          notices.add(recovered);
          messages.add(
            'Les données $label étaient endommagées. La dernière sauvegarde '
            'valide a été chargée.',
          );
        case RepositoryLoadStatus.recoveredPartially:
          hasError = true;
          notices.add(partial);
          messages.add(
            '${load.skipped} enregistrement(s) des données $label étaient '
            "illisibles et n'ont pas été chargés. Les autres sont intacts ; "
            "une copie des données d'origine a été conservée.",
          );
        case RepositoryLoadStatus.corrupted:
          hasError = true;
          notices.add(corrupted);
          messages.add(
            'Les données $label sont illisibles et aucune sauvegarde valide '
            'n\'a été trouvée. Une copie de récupération a été conservée '
            'si possible.',
          );
      }
    }

    addStatus(
      classLoad,
      'des classes',
      PersistenceNotice.classesRecovered,
      PersistenceNotice.classesPartial,
      PersistenceNotice.classesCorrupted,
    );
    addStatus(
      roomLoad,
      'des salles enregistrées',
      PersistenceNotice.roomsRecovered,
      PersistenceNotice.roomsPartial,
      PersistenceNotice.roomsCorrupted,
    );
    loadedClassCleanup = classLoad.cleanup;
    if (!loadedClassCleanup.isEmpty) {
      hasError = true;
      notices.add(PersistenceNotice.classesCleaned);
      messages.add(
        '${loadedClassCleanup.totalRemoved} élément(s) incohérent(s) ont été '
        'ignorés dans les classes chargées. Les classes concernées restent '
        'disponibles.',
      );
    }
    _loadNotice = messages.isEmpty ? null : messages.join('\n');
    _loadNotices = notices;
    _loadNoticeIsError = hasError;
  }

  /// La lecture du stockage a échoué : on n'écrira rien sur les classes ni sur
  /// les salles tant que l'application n'aura pas été relancée.
  void _setLoadFailed() {
    loadFailed = true;
    _loadNotices = const [PersistenceNotice.loadFailed];
    _loadNotice =
        "Les données enregistrées n'ont pas pu être lues. Pour ne pas les "
        'écraser, les modifications de cette session ne seront pas '
        "enregistrées. Relancez l'application.";
    _loadNoticeIsError = true;
  }

  void _setSaveError(Object error) {
    _lastPersistenceError = error;
    const message =
        'La sauvegarde locale a échoué. Vos dernières modifications ne sont '
        'peut-être pas enregistrées.';
    if (_saveError == message) return;
    _saveError = message;
    notifyListeners();
  }

  void _clearSaveError() {
    if (_saveError == null) return;
    _saveError = null;
    _lastPersistenceError = null;
    notifyListeners();
  }
}
