/// Une classe : une salle, une liste d'élèves, des règles, des objectifs
/// d'équilibre, et le dernier plan généré.
library;

import 'room.dart';
import 'rule.dart';
import 'student.dart';
import 'plan_snapshot.dart';

/// Objectifs souples appliqués à toute la classe (mixité / mélange).
class BalanceSettings {
  bool mixGender; // alterner filles / garçons dans le voisinage
  bool mixLevel; // alterner les niveaux dans le voisinage
  bool separateAgites; // éviter deux élèves agités voisins
  bool frontForPoorEyesight; // rapprocher du tableau les élèves à mauvaise vue
  bool avoidTallInFrontOfShort; // éviter qu'un grand gêne la vue d'un petit

  BalanceSettings({
    this.mixGender = false,
    this.mixLevel = false,
    this.separateAgites = true,
    this.frontForPoorEyesight = false,
    this.avoidTallInFrontOfShort = false,
  });

  Map<String, dynamic> toJson() => {
    'mixGender': mixGender,
    'mixLevel': mixLevel,
    'separateAgites': separateAgites,
    'frontForPoorEyesight': frontForPoorEyesight,
    'avoidTallInFrontOfShort': avoidTallInFrontOfShort,
  };

  factory BalanceSettings.fromJson(Map<String, dynamic> j) => BalanceSettings(
    mixGender: (j['mixGender'] ?? false) as bool,
    mixLevel: (j['mixLevel'] ?? false) as bool,
    separateAgites: (j['separateAgites'] ?? true) as bool,
    // Repli à false pour les anciennes sauvegardes (attribut jadis « dur »).
    frontForPoorEyesight: (j['frontForPoorEyesight'] ?? false) as bool,
    avoidTallInFrontOfShort: (j['avoidTallInFrontOfShort'] ?? false) as bool,
  );
}

/// Ce que la lecture d'une classe a dû retirer parce que cela ne menait nulle
/// part (voir [ClassGroup.fromJsonWithCleanup]).
class DataCleanup {
  const DataCleanup({
    this.studentsRemoved = 0,
    this.rulesRemoved = 0,
    this.placesRemoved = 0,
    this.snapshotsRemoved = 0,
  });

  /// Élèves dont l'id était déjà pris.
  final int studentsRemoved;

  /// Règles qui nommaient un élève inconnu.
  final int rulesRemoved;

  /// Places du plan incohérentes (clé mal formée, hors grille, place
  /// désactivée, élève inconnu ou déjà placé ailleurs).
  final int placesRemoved;

  /// Archives illisibles, ignorées sans écarter leur classe.
  final int snapshotsRemoved;

  bool get isEmpty =>
      studentsRemoved == 0 &&
      rulesRemoved == 0 &&
      placesRemoved == 0 &&
      snapshotsRemoved == 0;

  int get totalRemoved =>
      studentsRemoved + rulesRemoved + placesRemoved + snapshotsRemoved;

  DataCleanup operator +(DataCleanup other) => DataCleanup(
    studentsRemoved: studentsRemoved + other.studentsRemoved,
    rulesRemoved: rulesRemoved + other.rulesRemoved,
    placesRemoved: placesRemoved + other.placesRemoved,
    snapshotsRemoved: snapshotsRemoved + other.snapshotsRemoved,
  );
}

class ClassGroup {
  final String id;
  String name;
  Room room;
  List<Student> students;
  List<Rule> rules;
  BalanceSettings balance;

  /// Dernier plan généré : clé de place "r,c" -> id de l'élève.
  Map<String, String> assignment;

  /// Id de la [SavedRoom] dont [room] est issue, ou `null` si elle vient
  /// d'une disposition par défaut (Rangées/U/Îlots/Vide) ou d'aucune. Reste
  /// posé même après une retouche locale de [room] — il indique une
  /// provenance, pas une synchronisation. Un id ne correspondant plus à
  /// aucune salle enregistrée (supprimée depuis) doit être traité comme
  /// absent par l'appelant.
  String? savedRoomId;

  /// Versions archivées explicitement par l'utilisateur pour cette classe.
  ///
  /// Elles ne sont jamais modifiées par l'éditeur : une restauration crée une
  /// nouvelle classe, afin de ne pas écraser le travail en cours.
  List<PlanSnapshot> snapshots;

  ClassGroup({
    required this.id,
    this.name = '',
    Room? room,
    List<Student>? students,
    List<Rule>? rules,
    BalanceSettings? balance,
    Map<String, String>? assignment,
    this.savedRoomId,
    List<PlanSnapshot>? snapshots,
  }) : room = room ?? Room(),
       students = students ?? [],
       rules = rules ?? [],
       balance = balance ?? BalanceSettings(),
       assignment = assignment ?? {},
       snapshots = snapshots ?? [];

  Student? studentById(String? id) {
    if (id == null) return null;
    for (final s in students) {
      if (s.id == id) return s;
    }
    return null;
  }

  /// Supprime tout ce qui référence un élève supprimé (règles, plan).
  void purgeStudent(String studentId) {
    rules.removeWhere(
      (r) => r.studentAId == studentId || r.studentBId == studentId,
    );
    assignment.removeWhere((seat, sid) => sid == studentId);
  }

  /// Retire d'une classe lue (stockage local, fichier importé, archive
  /// restaurée) ce qui ne mène nulle part, au lieu de laisser le moteur ou
  /// l'écran tomber dessus plus tard :
  /// - un élève dont l'id est déjà pris (le premier est gardé) ;
  /// - une règle qui nomme un élève inconnu ;
  /// - une place du plan dont la clé est mal formée, hors grille ou désactivée,
  ///   qui désigne un élève inconnu, ou un élève déjà placé ailleurs.
  DataCleanup _dropDanglingReferences() {
    final studentsBefore = students.length;
    final rulesBefore = rules.length;
    final placesBefore = assignment.length;
    final knownIds = <String>{};
    students.removeWhere((s) => !knownIds.add(s.id));
    rules.removeWhere(
      (r) =>
          !knownIds.contains(r.studentAId) ||
          (r.studentBId != null && !knownIds.contains(r.studentBId)),
    );
    final placed = <String>{};
    assignment.removeWhere((seat, sid) {
      final position = Room.tryParse(seat);
      return position == null ||
          !room.isSeat(position.$1, position.$2) ||
          !knownIds.contains(sid) ||
          !placed.add(sid);
    });
    return DataCleanup(
      studentsRemoved: studentsBefore - students.length,
      rulesRemoved: rulesBefore - rules.length,
      placesRemoved: placesBefore - assignment.length,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'room': room.toJson(),
    'students': students.map((s) => s.toJson()).toList(),
    'rules': rules.map((r) => r.toJson()).toList(),
    'balance': balance.toJson(),
    'assignment': assignment,
    'savedRoomId': savedRoomId,
    'snapshots': snapshots.map((snapshot) => snapshot.toJson()).toList(),
  };

  /// Lit une classe et retire ce qui ne mène nulle part : voir
  /// [_dropDanglingReferences].
  factory ClassGroup.fromJson(Map<String, dynamic> j) =>
      ClassGroup.fromJsonWithCleanup(j).classGroup;

  /// Comme [ClassGroup.fromJson], en disant ce qui a été retiré : l'import d'un
  /// fichier s'en sert pour prévenir l'utilisateur.
  static ({ClassGroup classGroup, DataCleanup cleanup}) fromJsonWithCleanup(
    Map<String, dynamic> j,
  ) {
    final decodedSnapshots = _decodeSnapshots(j['snapshots']);
    final classGroup = ClassGroup._fromRawJson(
      j,
      snapshots: decodedSnapshots.snapshots,
    );
    // Les règles d'un type inconnu n'ont pas été lues : elles comptent parmi
    // les retraits annoncés.
    final unknownRules =
        ((j['rules'] ?? const <dynamic>[]) as List).length -
        classGroup.rules.length;
    return (
      classGroup: classGroup,
      cleanup:
          classGroup._dropDanglingReferences() +
          DataCleanup(
            rulesRemoved: unknownRules,
            snapshotsRemoved: decodedSnapshots.removed,
          ),
    );
  }

  static ({List<PlanSnapshot> snapshots, int removed}) _decodeSnapshots(
    Object? raw,
  ) {
    if (raw == null) return (snapshots: <PlanSnapshot>[], removed: 0);
    if (raw is! List<Object?>) {
      return (snapshots: <PlanSnapshot>[], removed: 1);
    }

    final snapshots = <PlanSnapshot>[];
    var removed = 0;
    for (final entry in raw) {
      if (entry is! Map<Object?, Object?>) {
        removed++;
        continue;
      }
      try {
        snapshots.add(PlanSnapshot.fromJson(entry.cast<String, dynamic>()));
      } catch (_) {
        removed++;
      }
    }
    return (snapshots: snapshots, removed: removed);
  }

  factory ClassGroup._fromRawJson(
    Map<String, dynamic> j, {
    required List<PlanSnapshot> snapshots,
  }) => ClassGroup(
    id: j['id'] as String,
    name: (j['name'] ?? '') as String,
    room: Room.fromJson(
      (j['room'] ?? const <String, dynamic>{}) as Map<String, dynamic>,
    ),
    students: ((j['students'] ?? const <dynamic>[]) as List)
        .map((e) => Student.fromJson(e as Map<String, dynamic>))
        .toList(),
    rules: ((j['rules'] ?? const <dynamic>[]) as List)
        .map((e) => Rule.tryFromJson(e as Map<String, dynamic>))
        .nonNulls
        .toList(),
    balance: BalanceSettings.fromJson(
      (j['balance'] ?? const <String, dynamic>{}) as Map<String, dynamic>,
    ),
    assignment: ((j['assignment'] ?? const <String, dynamic>{}) as Map).map(
      (k, v) => MapEntry(k as String, v as String),
    ),
    savedRoomId: j['savedRoomId'] as String?,
    snapshots: snapshots,
  );
}
