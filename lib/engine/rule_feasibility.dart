/// Existe-t-il un placement qui respecte toutes les règles obligatoires ?
///
/// Sert à refuser une règle à la saisie : les contradictions à plusieurs
/// règles (trois élèves à rapprocher deux à deux, zone avant trop petite…) ne
/// se voient pas règle par règle.
library;

import '../models/room.dart';
import '../models/rule.dart';

/// Nombre d'essais au-delà duquel on renonce à conclure, pour ne pas figer
/// l'écran.
const _kBudget = 20000;

/// Faux seulement si aucun placement n'est possible : quand la recherche
/// s'épuise sans conclure, les règles sont crues compatibles. Les préférences
/// sont ignorées, comme les élèves qu'aucune règle obligatoire ne nomme.
bool rulesAreSatisfiable(
  Iterable<Rule> rules,
  Room room, {
  int budget = _kBudget,
}) => _Search(rules.where((r) => r.hard).toList(), room, budget).run();

/// Place libre ou non pour chaque élève encore à placer.
typedef _Domains = Map<String, Set<String>>;

class _Search {
  _Search(this.rules, this.room, this.budget);

  final List<Rule> rules;
  final Room room;
  int budget;

  /// Calculés une fois : la recherche les relit à chaque essai.
  late final Map<String, Set<String>> _neighbors = {
    for (final seat in room.seatKeys) seat: _neighborsOf(seat),
  };
  late final List<Rule> _pairRules = [
    for (final r in rules)
      if (r.type.needsSecondStudent) r,
  ];

  bool run() {
    final domains = _initialDomains();
    if (domains.values.any((d) => d.isEmpty)) return false;
    return _hasDistinctSeats(domains) && _solve(domains);
  }

  _Domains _initialDomains() {
    final seats = room.seatKeys.toSet();
    final domains = <String, Set<String>>{};
    for (final rule in rules) {
      final a = domains.putIfAbsent(rule.studentAId, () => {...seats});
      final b = rule.studentBId;
      if (b != null) domains.putIfAbsent(b, () => {...seats});
      if (rule.type == RuleType.frontZone) {
        a.removeWhere((seat) => Room.parse(seat).$1 >= rule.frontRows);
      }
      final imposed = _imposedSeat(rule);
      if (imposed != null) a.removeWhere((seat) => seat != imposed);
    }
    return domains;
  }

  /// Une place disparue de la salle n'impose plus rien.
  String? _imposedSeat(Rule rule) {
    final row = rule.seatRow;
    final col = rule.seatCol;
    if (rule.type != RuleType.fixedSeat || row == null || col == null) {
      return null;
    }
    return room.isSeat(row, col) ? Room.keyOf(row, col) : null;
  }

  /// Couplage élèves-places : écarte d'emblée plus d'élèves que de places
  /// permises, que la recherche mettrait très longtemps à constater.
  bool _hasDistinctSeats(_Domains domains) {
    final owner = <String, String>{};
    bool seatFor(String student, Set<String> visited) {
      for (final seat in domains[student]!) {
        if (!visited.add(seat)) continue;
        final other = owner[seat];
        if (other == null || seatFor(other, visited)) {
          owner[seat] = student;
          return true;
        }
      }
      return false;
    }

    return domains.keys.every((student) => seatFor(student, {}));
  }

  bool _solve(_Domains domains) {
    if (domains.isEmpty || budget-- <= 0) return true;
    final student = _mostConstrained(domains);
    for (final seat in domains[student]!) {
      final next = _place(domains, student, seat);
      if (next != null && _solve(next)) return true;
    }
    return false;
  }

  Set<String> _neighborsOf(String seat) {
    final (r, c) = Room.parse(seat);
    return {
      for (final (dr, dc) in const [(0, -1), (0, 1), (-1, 0), (1, 0)])
        if (room.areNeighbors((r, c), (r + dr, c + dc)))
          Room.keyOf(r + dr, c + dc),
    };
  }

  /// Le moins de places possibles d'abord, puis le plus de voisins imposés.
  String _mostConstrained(_Domains domains) {
    final links = <String, int>{};
    for (final r in _pairRules) {
      if (r.type != RuleType.keepTogether) continue;
      for (final student in [r.studentAId, r.studentBId!]) {
        links[student] = (links[student] ?? 0) + 1;
      }
    }
    return domains.keys.reduce((best, student) {
      final difference = domains[student]!.length - domains[best]!.length;
      if (difference != 0) return difference < 0 ? student : best;
      return (links[student] ?? 0) > (links[best] ?? 0) ? student : best;
    });
  }

  /// Les places restantes une fois [student] assis en [seat], ou `null` si un
  /// autre élève n'en a plus aucune.
  _Domains? _place(_Domains domains, String student, String seat) {
    final next = {
      for (final MapEntry(key: other, value: seats) in domains.entries)
        if (other != student) other: {...seats}..remove(seat),
    };
    final around = _neighbors[seat]!;
    for (final rule in _pairRules) {
      final other = _partner(rule, student);
      final seats = next[other];
      if (seats == null) continue;
      final together = rule.type == RuleType.keepTogether;
      seats.removeWhere((s) => around.contains(s) != together);
    }
    return next.values.any((seats) => seats.isEmpty) ? null : next;
  }

  String? _partner(Rule rule, String student) {
    if (rule.studentAId == student) return rule.studentBId;
    return rule.studentBId == student ? rule.studentAId : null;
  }
}
