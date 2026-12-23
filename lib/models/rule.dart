/// Une règle/contrainte d'affectation.
///
/// - [fixedSeat]    : un élève doit occuper une place précise.
/// - [frontZone]    : un élève doit être placé près du tableau.
/// - [separate]     : deux élèves ne doivent PAS être voisins.
/// - [keepTogether] : deux élèves doivent être voisins.
///
/// Chaque règle est « dure » (obligatoire) ou « souple » (préférence).
library;

import 'room.dart';

enum RuleType { fixedSeat, frontZone, separate, keepTogether }

extension RuleTypeInfo on RuleType {
  /// Nombre d'élèves concernés (1 ou 2).
  bool get needsSecondStudent =>
      this == RuleType.separate || this == RuleType.keepTogether;
}

/// Ce qui empêche une règle de cohabiter avec une autre.
enum RuleConflict {
  /// Une règle de même type existe déjà pour les mêmes élèves.
  duplicate,

  /// « Séparer » et « Rapprocher » demandés pour les mêmes élèves.
  opposite,

  /// La place est déjà imposée à un autre élève.
  seatTaken,

  /// La place imposée à un élève est hors de sa zone « près du tableau ».
  awayFromBoard,

  /// Deux élèves à rapprocher ont des places imposées non voisines.
  farApart,

  /// Deux élèves à séparer ont des places imposées voisines.
  tooClose,
}

/// Première règle de [rules] incompatible avec [candidate] dans [room]. Celle
/// qui porte le même id est ignorée : c'est la règle en cours de modification.
({RuleConflict conflict, Rule other})? findRuleConflict(
  Iterable<Rule> rules,
  Rule candidate,
  Room room,
) {
  final others = [
    for (final r in rules)
      if (r.id != candidate.id) r,
  ];
  for (final other in others) {
    final conflict = _pairConflict(other, candidate);
    if (conflict != null) return (conflict: conflict, other: other);
  }
  return _seatContradiction(others, candidate, room);
}

Set<String?> _studentsOf(Rule r) => {
  r.studentAId,
  if (r.type.needsSecondStudent) r.studentBId,
};

/// Incompatibilité lisible sur les deux seules règles.
RuleConflict? _pairConflict(Rule other, Rule candidate) {
  final students = _studentsOf(candidate);
  final sameStudents =
      _studentsOf(other).length == students.length &&
      _studentsOf(other).containsAll(students);
  if (sameStudents && other.type == candidate.type) {
    return RuleConflict.duplicate;
  }
  if (sameStudents &&
      other.type.needsSecondStudent &&
      candidate.type.needsSecondStudent) {
    return RuleConflict.opposite;
  }
  final sameSeat =
      candidate.type == RuleType.fixedSeat &&
      other.type == RuleType.fixedSeat &&
      other.seatRow == candidate.seatRow &&
      other.seatCol == candidate.seatCol;
  return sameSeat ? RuleConflict.seatTaken : null;
}

/// Contradiction entre une place imposée et une règle d'un autre type, l'une
/// des deux étant amenée par [candidate].
({RuleConflict conflict, Rule other})? _seatContradiction(
  List<Rule> others,
  Rule candidate,
  Room room,
) {
  final all = [...others, candidate];
  final seats = <String, (int, int)>{};
  for (final r in all) {
    final row = r.seatRow;
    final col = r.seatCol;
    if (r.type == RuleType.fixedSeat &&
        row != null &&
        col != null &&
        room.isSeat(row, col)) {
      seats.putIfAbsent(r.studentAId, () => (row, col));
    }
  }

  // Une nouvelle place peut contredire les règles déjà posées sur son élève.
  final concerned = candidate.type == RuleType.fixedSeat
      ? all.where((r) => _studentsOf(r).contains(candidate.studentAId))
      : [candidate];
  for (final rule in concerned) {
    final conflict = _seatRuleConflict(rule, seats, room);
    if (conflict != null) return (conflict: conflict, other: rule);
  }
  return null;
}

/// Ce que les places imposées [seats] rendent impossible dans [rule].
RuleConflict? _seatRuleConflict(
  Rule rule,
  Map<String, (int, int)> seats,
  Room room,
) {
  final a = seats[rule.studentAId];
  if (a == null) return null;
  if (rule.type == RuleType.frontZone && a.$1 >= rule.frontRows) {
    return RuleConflict.awayFromBoard;
  }
  final b = seats[rule.studentBId];
  if (b == null) return null;
  final neighbors = room.areNeighbors(a, b);
  if (rule.type == RuleType.keepTogether && !neighbors) {
    return RuleConflict.farApart;
  }
  if (rule.type == RuleType.separate && neighbors) return RuleConflict.tooClose;
  return null;
}

class Rule {
  final String id;
  RuleType type;
  String studentAId;
  String? studentBId; // pour separate / keepTogether
  int? seatRow; // pour fixedSeat
  int? seatCol; // pour fixedSeat
  int frontRows; // pour frontZone : à N rangs du tableau (0 = au premier)
  bool hard; // true = obligatoire, false = préférence

  Rule({
    required this.id,
    required this.type,
    required this.studentAId,
    this.studentBId,
    this.seatRow,
    this.seatCol,
    this.frontRows = 1,
    this.hard = true,
  });

  Map<String, dynamic> toJson() => {
    'id': id,
    'type': type.name,
    'studentAId': studentAId,
    'studentBId': studentBId,
    'seatRow': seatRow,
    'seatCol': seatCol,
    'frontRows': frontRows,
    'hard': hard,
  };

  /// `null` pour un type inconnu, venu d'une version plus récente : deviner
  /// produirait une règle fausse, souvent obligatoire.
  static Rule? tryFromJson(Map<String, dynamic> j) {
    final type = RuleType.values.where((t) => t.name == j['type']).firstOrNull;
    if (type == null) return null;
    return Rule(
      id: j['id'] as String,
      type: type,
      studentAId: j['studentAId'] as String,
      studentBId: j['studentBId'] as String?,
      seatRow: j['seatRow'] as int?,
      seatCol: j['seatCol'] as int?,
      frontRows: (j['frontRows'] ?? 1) as int,
      hard: (j['hard'] ?? true) as bool,
    );
  }
}
