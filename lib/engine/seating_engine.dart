/// Moteur d'affectation élèves -> places sous contraintes.
///
/// Approche : recuit simulé (simulated annealing) avec redémarrages
/// multiples. On minimise une fonction de coût :
///   - les contraintes « dures » violées coûtent très cher ;
///   - les contraintes « souples » et les objectifs d'équilibre coûtent peu.
/// Le meilleur plan trouvé (coût le plus bas) est renvoyé, avec un rapport
/// lisible des contraintes non satisfaites.
///
/// Les mouvements du recuit échangent deux élèves, ou déplacent un élève vers
/// une place vide. Quand il y a plus d'élèves que de places, les non-placés
/// sont tirés au sort avant la recherche (voir [SeatingEngine._drawUnplaced]) :
/// le recuit ne les choisit pas, ce qui évite de sacrifier toujours les mêmes.
library;

import 'dart:math';

import '../models/classroom.dart';
import '../models/room.dart';
import '../models/rule.dart';
import '../models/student.dart';
import 'plan_issue.dart';

/// Une violation détectée : sa nature stable et les élèves qu'elle concerne.
typedef _Violation = ({PlanIssueKind kind, List<String> studentIds});

/// Infractions à un objectif d'équilibre : combien, et par qui.
typedef _Tally = ({int count, Set<String> ids});

class PlanResult {
  /// Place "r,c" -> id de l'élève.
  final Map<String, String> assignment;
  final List<String> unplacedStudentIds;

  /// Problèmes issus des règles (dures et souples), chacun rattaché aux élèves
  /// concernés.
  final List<PlanIssue> issues;

  /// Bilan des objectifs d'équilibre activés : pour chacun, respecté ou non,
  /// sa nature stable et les élèves concernés.
  final List<BalanceNote> balance;
  final double score; // coût final (plus bas = meilleur)

  /// Élève -> problèmes le concernant, règles et équilibre confondus.
  final Map<String, List<PlanIssue>> _byStudent;

  PlanResult({
    required this.assignment,
    required this.unplacedStudentIds,
    required this.issues,
    required this.balance,
    required this.score,
  }) : _byStudent = _indexByStudent(issues, balance);

  /// Contraintes dures non respectées.
  List<PlanIssue> get violations => [
    for (final i in issues)
      if (i.isHard) i,
  ];

  /// Contraintes souples non respectées.
  List<PlanIssue> get warnings => [
    for (final i in issues)
      if (!i.isHard) i,
  ];

  bool get hasHardViolations => issues.any((i) => i.isHard);

  /// Nombre de contraintes DURES non respectées : le plan est invalide.
  int get hardCount => issues.where((i) => i.isHard).length;

  /// Nombre de points perfectibles : avertissements souples ET objectifs
  /// d'équilibre non atteints.
  ///
  /// Les notes d'équilibre comptent ici, ce qui n'allait pas de soi : le résumé
  /// annonçait « tout est respecté » alors que des objectifs ne l'étaient pas,
  /// parce qu'ils ne vivent pas dans [issues] mais dans [balance].
  int get softCount =>
      issues.where((i) => !i.isHard).length +
      balance.where((n) => !n.ok).length;

  /// Vrai quand il n'y a strictement rien à signaler.
  bool get isClean => hardCount == 0 && softCount == 0;

  /// Gravité à marquer sur la place de [studentId] : dure si au moins une
  /// contrainte dure le concerne, souple s'il n'y a que du souple, null s'il
  /// n'est concerné par rien.
  IssueSeverity? severityFor(String studentId) {
    final list = _byStudent[studentId];
    if (list == null || list.isEmpty) return null;
    return list.any((i) => i.isHard) ? IssueSeverity.hard : IssueSeverity.soft;
  }

  /// Problèmes concernant [studentId], les contraintes dures d'abord.
  List<PlanIssue> issuesFor(String studentId) {
    final list = _byStudent[studentId];
    if (list == null) return const [];
    return [...list.where((i) => i.isHard), ...list.where((i) => !i.isHard)];
  }

  /// Motifs structurés à afficher au tap sur une place, les plus graves
  /// d'abord. Leur libellé est choisi par la couche d'affichage.
  List<PlanIssue> reasonsFor(String studentId) => issuesFor(studentId);

  /// Élèves concernés par au moins un problème.
  Set<String> get flaggedStudentIds => _byStudent.keys.toSet();

  /// Indexe les problèmes par élève. Un objectif d'équilibre non atteint marque
  /// ses élèves au même titre qu'une contrainte souple.
  static Map<String, List<PlanIssue>> _indexByStudent(
    List<PlanIssue> issues,
    List<BalanceNote> balance,
  ) {
    final map = <String, List<PlanIssue>>{};
    void add(PlanIssue issue) {
      for (final id in issue.studentIds) {
        (map[id] ??= <PlanIssue>[]).add(issue);
      }
    }

    for (final i in issues) {
      add(i);
    }
    for (final n in balance) {
      if (n.ok || n.studentIds.isEmpty) continue;
      add(
        PlanIssue(
          severity: IssueSeverity.soft,
          kind: n.kind,
          count: n.count,
          studentIds: n.studentIds,
        ),
      );
    }
    return map;
  }
}

class SeatingEngine {
  final ClassGroup cls;
  final Random _rng;

  late final List<String> _seats; // places utilisables
  late final Map<String, Set<String>> _neighbors; // place -> voisines (4 dir.)
  late final Map<String, Student> _byId;

  /// Nombre de rangs constituant la « moitié avant » (près du tableau), rang 0
  /// inclus. Pour un nombre impair de rangs, le rang du milieu est compté
  /// devant (moitié généreuse).
  late final int _frontHalfRows;

  // Barème des pénalités. Les contraintes DURES dominent tout : leur coût
  // (≥ [hardPenalty]) reste très loin au-dessus du cumul maximum possible des
  // termes d'équilibre (≈ nb de paires de voisins × poids). Les préférences
  // explicites (règles souples) passent avant les objectifs d'équilibre
  // génériques, eux-mêmes nettement renforcés pour un vrai brassage.
  static const double hardPenalty = 100000.0;
  static const double softPenalty = 40.0;
  static const double balancePenalty = 12.0; // mixité genre / niveau / taille
  static const double agitePenalty = 20.0; // deux agités voisins

  // Recuit : la température est DÉCOUPLÉE de [hardPenalty] et calée sur
  // l'échelle des termes souples ; le refroidissement descend assez bas pour
  // que ces termes soient réellement optimisés en fin de parcours (sinon un
  // poids d'équilibre est presque toujours accepté et n'a aucun effet).
  static const double _initialTemp = 150.0;
  static const double _coolingRate = 0.995;

  // Peu de redémarrages, mais longs : à nombre total d'itérations égal, une
  // recherche courte n'a pas le temps de se stabiliser.
  static const int defaultRestarts = 8;
  static const int defaultIterations = 5000;

  SeatingEngine(this.cls, {int? seed}) : _rng = Random(seed) {
    _seats = cls.room.seatKeys;
    _byId = {for (final s in cls.students) s.id: s};
    _frontHalfRows = (cls.room.rows / 2).ceil();
    // « Voisins » = places orthogonalement adjacentes (gauche, droite, devant,
    // derrière). Pas de diagonale. Un couloir de colonne coupe le lien
    // horizontal, un couloir de rang coupe le lien devant/derrière — mais ni
    // l'un ni l'autre ne coupe la ligne de vue vers le tableau (une allée
    // d'un mètre n'empêche pas un grand élève de gêner la vue de celui situé
    // juste après elle) : voir [_tallInFrontOfShortCount], qui ignore
    // volontairement les couloirs.
    const dirs = [(0, -1), (0, 1), (-1, 0), (1, 0)];
    _neighbors = {};
    for (final k in _seats) {
      final (r, c) = Room.parse(k);
      final set = <String>{};
      for (final (dr, dc) in dirs) {
        final nr = r + dr;
        final nc = c + dc;
        if (!cls.room.isSeat(nr, nc)) continue;
        if (dc != 0 && cls.room.colAisleBetween(c, nc)) continue;
        if (dr != 0 && cls.room.rowAisleBetween(r, nr)) continue;
        set.add(Room.keyOf(nr, nc));
      }
      _neighbors[k] = set;
    }
  }

  /// Génère un plan. [seed] non fourni => résultat différent à chaque appel.
  PlanResult generate({
    int restarts = defaultRestarts,
    int iterations = defaultIterations,
  }) {
    // 1) Places imposées obligatoires, gérées par « épinglage ». Les places
    // imposées souples restent libres : elles sont optimisées par le recuit.
    final pinning = _pinHardFixedSeats();

    // 2) Élèves et places libres.
    final freeStudents = [
      for (final s in cls.students)
        if (!pinning.pinned.containsKey(s.id)) s.id,
    ];
    final freeSeats = [
      for (final k in _seats)
        if (!pinning.takenSeats.contains(k)) k,
    ];

    // 3) Plus d'élèves que de places : les surnuméraires sont désignés AVANT
    // la recherche, par un tirage neutre (voir [_drawUnplaced]). Le recuit ne
    // place ensuite que les autres.
    final unplacedDraw = _drawUnplaced(freeStudents, freeSeats.length);
    final placeable = [
      for (final id in freeStudents)
        if (!unplacedDraw.contains(id)) id,
    ];

    // 4) Recherche par recuit simulé avec redémarrages.
    final search = _anneal(
      placeable,
      freeSeats,
      pinning.pinned,
      restarts,
      iterations,
    );

    // 5) Construire le plan final.
    final seatOf = <String, String>{...pinning.pinned, ...search.best};
    final assignment = <String, String>{};
    seatOf.forEach((sid, seat) => assignment[seat] = sid);

    final unplaced = [
      for (final s in cls.students)
        if (!seatOf.containsKey(s.id)) s.id,
    ];

    // 6) Rapport lisible.
    return PlanResult(
      assignment: assignment,
      unplacedStudentIds: unplaced,
      issues: _report(seatOf, pinning.issues, unplaced),
      balance: _balanceNotes(seatOf),
      score: search.bestCost,
    );
  }

  /// Désigne, quand la salle compte moins de places libres que d'élèves libres,
  /// ceux qui resteront sans place.
  ///
  /// Pourquoi un tirage au sort plutôt que de laisser le recuit choisir, même
  /// avec une pénalité par non-placé : le nombre de non-placés est constant
  /// pendant toute la recherche, donc un coût fixe par non-placé n'a aucun
  /// effet, et seul le COÛT ÉVITÉ en écartant un élève fait la différence. Un
  /// non-placé ne participe à aucun voisinage ni à aucune règle « séparer »,
  /// si bien que le recuit tendait à écarter les élèves qui provoquent le
  /// plus d'infractions (niveau fort / faible, grand / petit, agité, mauvaise
  /// vue, règle obligatoire difficile à tenir). Une pénalité propre à chaque élève ne fait que
  /// déplacer ce biais — l'écart dépend alors du coefficient choisi — alors
  /// qu'un tirage uniforme est neutre par construction, quel que soit le
  /// barème. Il est fait une seule fois par génération (pas par redémarrage :
  /// garder le meilleur des redémarrages le réintroduirait).
  ///
  /// Seule entorse à l'uniformité : les élèves visés par une règle OBLIGATOIRE
  /// ne sont écartés qu'en dernier recours, quand il n'y a pas assez d'élèves
  /// sans règle dure — une règle obligatoire ne peut pas être honorée pour un
  /// élève absent.
  Set<String> _drawUnplaced(List<String> freeStudents, int seatCount) {
    final surplus = freeStudents.length - seatCount;
    if (surplus <= 0) return const {};

    final hardRuled = <String>{
      for (final rule in cls.rules)
        if (rule.hard) ..._ruleStudents(rule),
    };
    final shuffled = [...freeStudents]..shuffle(_rng);
    final order = [
      for (final id in shuffled)
        if (!hardRuled.contains(id)) id,
      for (final id in shuffled)
        if (hardRuled.contains(id)) id,
    ];
    return order.take(surplus).toSet();
  }

  /// Résout les règles [RuleType.fixedSeat] obligatoires par épinglage :
  /// renvoie les places imposées, l'ensemble des places ainsi prises, et les
  /// conflits détectés (place inexistante, déjà prise, ou élève avec plusieurs
  /// places imposées — seule la première est gardée).
  ({Map<String, String> pinned, Set<String> takenSeats, List<PlanIssue> issues})
  _pinHardFixedSeats() {
    final pinned = <String, String>{}; // studentId -> seatKey
    final takenSeats = <String>{};
    final issues = <PlanIssue>[];

    // Un conflit de place imposée est toujours une violation dure : la règle
    // ne peut pas être honorée du tout.
    void conflict(Student s, PlanIssueKind kind) => issues.add(
      PlanIssue(severity: IssueSeverity.hard, kind: kind, studentIds: [s.id]),
    );

    for (final rule in cls.rules.where(
      (r) => r.type == RuleType.fixedSeat && r.hard,
    )) {
      final s = _byId[rule.studentAId];
      if (s == null || rule.seatRow == null || rule.seatCol == null) continue;
      final k = Room.keyOf(rule.seatRow!, rule.seatCol!);
      if (!cls.room.isSeat(rule.seatRow!, rule.seatCol!)) {
        conflict(s, PlanIssueKind.fixedSeatMissing);
        continue;
      }
      if (takenSeats.contains(k)) {
        conflict(s, PlanIssueKind.fixedSeatOccupied);
        continue;
      }
      if (pinned.containsKey(s.id)) {
        conflict(s, PlanIssueKind.multipleFixedSeats);
        continue;
      }
      pinned[s.id] = k;
      takenSeats.add(k);
    }

    return (pinned: pinned, takenSeats: takenSeats, issues: issues);
  }

  /// Recuit simulé avec redémarrages : renvoie le meilleur placement trouvé
  /// (élève -> place libre) et son coût. [freeStudents] ne contient que des
  /// élèves à placer : il y a au moins autant de places que d'élèves.
  ({Map<String, String> best, double bestCost}) _anneal(
    List<String> freeStudents,
    List<String> freeSeats,
    Map<String, String> pinned,
    int restarts,
    int iterations,
  ) {
    Map<String, String> best = {};
    double bestCost = double.infinity;

    for (var restart = 0; restart < restarts; restart++) {
      final current = _randomFill(freeStudents, freeSeats);
      final run = _annealRun(
        current,
        freeStudents,
        freeSeats,
        pinned,
        iterations,
      );
      if (run.cost < bestCost) {
        bestCost = run.cost;
        best = run.best;
      }
    }

    return (best: best, bestCost: bestCost);
  }

  /// Une passe de recuit simulé (un « restart ») : à chaque itération, deux
  /// « éléments » tirés au hasard parmi les élèves ET les places vides
  /// s'échangent leur place — deux élèves, ou un élève et une place vide (il y
  /// a des places vides quand la salle compte plus de places que d'élèves ;
  /// sans ce mouvement, leur choix initial serait figé et ne servirait jamais à
  /// écarter deux élèves). Accepte si ça améliore le coût ou, avec une
  /// probabilité décroissante (température), si ça le dégrade. Modifie
  /// [current] en place ; renvoie le MEILLEUR état rencontré pendant la passe
  /// (et son coût), pas l'état final : à température non nulle, la marche peut
  /// repartir vers le haut après avoir visité un meilleur placement.
  ({Map<String, String> best, double cost}) _annealRun(
    Map<String, String> current,
    List<String> freeStudents,
    List<String> freeSeats,
    Map<String, String> pinned,
    int iterations,
  ) {
    final emptySeats = _emptySeats(current, freeSeats);
    final students = freeStudents.length;
    final slots = students + emptySeats.length;

    double cost = _cost(current, pinned);
    double bestCost = cost;
    final best = Map<String, String>.of(current);
    double temp = _initialTemp;

    // La température baisse à chaque itération, mouvement tiré ou non : sinon
    // une salle très vide (beaucoup de tirages sans effet) refroidit à peine.
    for (
      var it = 0;
      it < iterations && slots >= 2;
      it++, temp *= _coolingRate
    ) {
      final i = _rng.nextInt(slots);
      final j = _rng.nextInt(slots);
      final lo = min(i, j);
      final hi = max(i, j);
      // Même élément tiré deux fois, ou deux places vides : rien à échanger.
      if (lo == hi || lo >= students) continue;

      _swapSlots(current, freeStudents, emptySeats, lo, hi);

      final newCost = _cost(current, pinned);
      if (_accepts(newCost - cost, temp)) {
        cost = newCost;
        if (cost < bestCost) {
          bestCost = cost;
          best.addAll(current); // mêmes clés : recopie sans réallocation
        }
      } else {
        _swapSlots(current, freeStudents, emptySeats, lo, hi); // annuler
      }
    }

    return (best: best, cost: bestCost);
  }

  /// Places libres qu'aucun élève de [current] n'occupe. Il n'y en a que
  /// lorsque la salle compte plus de places que d'élèves à placer.
  List<String> _emptySeats(Map<String, String> current, List<String> seats) {
    final taken = current.values.toSet();
    return [
      for (final seat in seats)
        if (!taken.contains(seat)) seat,
    ];
  }

  /// Échange les places des éléments d'indices [lo] < [hi] : l'élément [lo] est
  /// toujours un élève ; [hi] est un autre élève ou, à partir de
  /// `students.length`, une place vide. Appliquer deux fois le même échange le
  /// défait, ce qui sert à annuler un mouvement refusé.
  void _swapSlots(
    Map<String, String> current,
    List<String> students,
    List<String> emptySeats,
    int lo,
    int hi,
  ) {
    final a = students[lo];
    final seatA = current[a]!;
    if (hi < students.length) {
      final b = students[hi];
      current[a] = current[b]!;
      current[b] = seatA;
    } else {
      final empty = hi - students.length;
      current[a] = emptySeats[empty];
      emptySeats[empty] = seatA;
    }
  }

  /// Critère de Metropolis : un mouvement qui n'aggrave pas le coût est
  /// toujours accepté, un mouvement qui l'aggrave de [delta] l'est avec la
  /// probabilité exp(-delta / température).
  bool _accepts(double delta, double temp) =>
      delta <= 0 || _rng.nextDouble() < exp(-delta / (temp <= 0 ? 1e-4 : temp));

  /// Évalue le placement actuel ([cls.assignment]) sans le modifier : utile
  /// après un ajustement manuel (glisser-déposer) pour vérifier les règles et
  /// les objectifs d'équilibre sans relancer une génération.
  PlanResult evaluate() {
    final seatOf = <String, String>{};
    cls.assignment.forEach((seat, sid) {
      // Un id sans élève (plan d'un fichier modifié à la main, ou état
      // incohérent) n'a rien à évaluer : l'ignorer évite de faire tomber le
      // calcul des voisins sur un élève introuvable.
      if (_byId.containsKey(sid)) seatOf[sid] = seat;
    });

    final unplaced = [
      for (final s in cls.students)
        if (!seatOf.containsKey(s.id)) s.id,
    ];

    final issues = _report(
      seatOf,
      const [],
      unplaced,
      includeHardFixedSeats: true,
    );

    return PlanResult(
      assignment: Map<String, String>.from(cls.assignment),
      unplacedStudentIds: unplaced,
      issues: issues,
      balance: _balanceNotes(seatOf),
      score: _cost(seatOf, const {}),
    );
  }

  /// Placement initial : chaque élève reçoit une place au hasard. Il y a
  /// toujours assez de places (voir [_drawUnplaced]) ; celles en trop restent
  /// vides.
  Map<String, String> _randomFill(List<String> students, List<String> seats) {
    final shuffledSeats = [...seats]..shuffle(_rng);
    final shuffledStudents = [...students]..shuffle(_rng);
    return {
      for (var i = 0; i < shuffledStudents.length; i++)
        shuffledStudents[i]: shuffledSeats[i],
    };
  }

  bool _adjacent(String? seatA, String? seatB) {
    if (seatA == null || seatB == null) return false;
    return _neighbors[seatA]?.contains(seatB) ?? false;
  }

  double _cost(Map<String, String> free, Map<String, String> pinned) {
    // Position de chaque élève placé.
    final seatOf = <String, String>{...pinned, ...free};

    double cost = _ruleCost(seatOf);

    // Mauvaise vue : préférence souple « moitié avant » (objectif d'équilibre,
    // même poids que les autres). Ne s'applique que si la bascule est activée.
    if (cls.balance.frontForPoorEyesight) {
      cost += _poorEyesightBackCount(seatOf) * balancePenalty;
    }

    // Objectifs d'équilibre : pénaliser les voisins identiques.
    if (cls.balance.mixGender ||
        cls.balance.mixLevel ||
        cls.balance.separateAgites) {
      cost += _neighborBalanceCost(seatOf);
    }

    // Taille : éviter qu'un élève grand se retrouve directement devant un
    // petit (rang - 1, même colonne), qui lui bloquerait la vue. Relation
    // dirigée (contrairement aux objectifs ci-dessus) : seule la paire
    // exacte grand-devant / petit-derrière compte.
    if (cls.balance.avoidTallInFrontOfShort) {
      cost += _tallInFrontOfShortCount(seatOf) * balancePenalty;
    }

    return cost;
  }

  /// Coût des règles explicites, pondéré par [hardPenalty] ou [softPenalty]
  /// selon [Rule.hard]. Les places imposées obligatoires sont déjà épinglées ;
  /// seules les souples doivent donc influencer le recuit.
  double _ruleCost(Map<String, String> seatOf) {
    double cost = 0;
    for (final rule in cls.rules) {
      final p = rule.hard ? hardPenalty : softPenalty;
      cost += switch (rule.type) {
        RuleType.separate => _separateCost(rule, seatOf, p),
        RuleType.keepTogether => _keepTogetherCost(rule, seatOf, p),
        RuleType.frontZone => _frontZoneCost(rule, seatOf, p),
        RuleType.fixedSeat => rule.hard ? 0 : _fixedSeatCost(rule, seatOf, p),
      };
    }
    return cost;
  }

  double _separateCost(Rule rule, Map<String, String> seatOf, double p) =>
      _adjacent(seatOf[rule.studentAId], seatOf[rule.studentBId]) ? p : 0;

  double _keepTogetherCost(Rule rule, Map<String, String> seatOf, double p) {
    final ka = seatOf[rule.studentAId];
    final kb = seatOf[rule.studentBId];
    return (ka == null || kb == null || !_adjacent(ka, kb)) ? p : 0;
  }

  double _frontZoneCost(Rule rule, Map<String, String> seatOf, double p) {
    final ka = seatOf[rule.studentAId];
    if (ka == null) return p;
    final (r, _) = Room.parse(ka);
    return r >= rule.frontRows ? p : 0;
  }

  double _fixedSeatCost(Rule rule, Map<String, String> seatOf, double penalty) {
    if (rule.seatRow == null || rule.seatCol == null) return penalty;
    final expected = Room.keyOf(rule.seatRow!, rule.seatCol!);
    return seatOf[rule.studentAId] == expected ? 0 : penalty;
  }

  /// Nombre d'élèves à mauvaise vue placés hors de la moitié avant.
  ///
  /// [ids], quand il est fourni, reçoit les élèves concernés. Il reste nul dans
  /// le chemin chaud du recuit, qui n'a besoin que du compte : aucune
  /// allocation sur les dizaines de milliers d'évaluations de coût.
  int _poorEyesightBackCount(Map<String, String> seatOf, [Set<String>? ids]) {
    var count = 0;
    for (final s in cls.students) {
      if (!s.poorEyesight) continue;
      final seat = seatOf[s.id];
      if (seat != null && Room.parse(seat).$1 >= _frontHalfRows) {
        count++;
        ids?.add(s.id);
      }
    }
    return count;
  }

  /// Parcourt chaque paire de places voisines occupées une seule fois (jamais
  /// deux fois, jamais en diagonale) et appelle [visit] avec les deux élèves
  /// concernés.
  void _forEachNeighborPair(
    Map<String, String> seatOf,
    void Function(Student a, Student b) visit,
  ) {
    final occ = <String, String>{}; // seat -> studentId
    seatOf.forEach((sid, seat) => occ[seat] = sid);
    for (final k in _seats) {
      final sid = occ[k];
      if (sid == null) continue;
      final s = _byId[sid]!;
      for (final nk in _neighbors[k]!) {
        if (nk.compareTo(k) <= 0) continue; // compter chaque paire une fois
        final sid2 = occ[nk];
        if (sid2 == null) continue;
        visit(s, _byId[sid2]!);
      }
    }
  }

  /// Coût des objectifs de mixité entre voisins (genre / niveau / agités).
  double _neighborBalanceCost(Map<String, String> seatOf) {
    double cost = 0;
    _forEachNeighborPair(seatOf, (s, s2) {
      if (cls.balance.mixGender &&
          s.gender != Gender.autre &&
          s2.gender != Gender.autre &&
          s.gender == s2.gender) {
        cost += balancePenalty;
      }
      if (cls.balance.mixLevel &&
          s.level != Level.moyen &&
          s2.level != Level.moyen &&
          s.level == s2.level) {
        cost += balancePenalty;
      }
      if (cls.balance.separateAgites &&
          s.energy == Energy.agite &&
          s2.energy == Energy.agite) {
        cost += agitePenalty;
      }
    });
    return cost;
  }

  /// Nombre de paires grand-devant / petit-derrière (relation dirigée,
  /// indépendante du voisinage symétrique ci-dessus).
  ///
  /// [ids] suit la même convention que [_poorEyesightBackCount] : nul dans le
  /// chemin chaud. Les DEUX élèves de la paire sont concernés — c'est leur
  /// position relative qui pose problème, pas l'un des deux.
  int _tallInFrontOfShortCount(Map<String, String> seatOf, [Set<String>? ids]) {
    final occ = <String, String>{};
    seatOf.forEach((sid, seat) => occ[seat] = sid);
    var count = 0;
    for (final k in _seats) {
      final sid = occ[k];
      if (sid == null || _byId[sid]!.size != StudentSize.grand) continue;
      final (r, c) = Room.parse(k);
      final behindSid = occ[Room.keyOf(r + 1, c)];
      if (behindSid != null && _byId[behindSid]!.size == StudentSize.petit) {
        count++;
        ids
          ?..add(sid)
          ..add(behindSid);
      }
    }
    return count;
  }

  /// Bilan des objectifs d'équilibre ACTIVÉS : compte, parmi les paires de
  /// voisins, celles qui vont à l'encontre de chaque objectif. Renvoie une
  /// ligne par objectif activé (respecté ou non).
  List<BalanceNote> _balanceNotes(Map<String, String> seatOf) {
    final b = cls.balance;
    if (!b.mixGender &&
        !b.mixLevel &&
        !b.separateAgites &&
        !b.frontForPoorEyesight &&
        !b.avoidTallInFrontOfShort) {
      return const [];
    }

    // Pour les objectifs de voisinage, les deux élèves de chaque paire fautive
    // sont concernés : c'est le fait d'être côte à côte qui pose problème.
    var sameGender = 0;
    var sameLevel = 0;
    var bothAgite = 0;
    final sameGenderIds = <String>{};
    final sameLevelIds = <String>{};
    final bothAgiteIds = <String>{};
    _forEachNeighborPair(seatOf, (s, s2) {
      if (b.mixGender &&
          s.gender != Gender.autre &&
          s2.gender != Gender.autre &&
          s.gender == s2.gender) {
        sameGender++;
        sameGenderIds
          ..add(s.id)
          ..add(s2.id);
      }
      if (b.mixLevel &&
          s.level != Level.moyen &&
          s2.level != Level.moyen &&
          s.level == s2.level) {
        sameLevel++;
        sameLevelIds
          ..add(s.id)
          ..add(s2.id);
      }
      if (b.separateAgites &&
          s.energy == Energy.agite &&
          s2.energy == Energy.agite) {
        bothAgite++;
        bothAgiteIds
          ..add(s.id)
          ..add(s2.id);
      }
    });

    // Mauvaise vue : comptage par rang (indépendant du voisinage).
    final eyesightTotal = b.frontForPoorEyesight
        ? cls.students.where((s) => s.poorEyesight).length
        : 0;
    final eyesightIds = <String>{};
    final eyesightBack = b.frontForPoorEyesight
        ? _poorEyesightBackCount(seatOf, eyesightIds)
        : 0;

    // Taille : comptage des paires grand-devant / petit-derrière (relation
    // dirigée, indépendante du voisinage symétrique ci-dessus).
    final tallIds = <String>{};
    final tallFrontOfShort = b.avoidTallInFrontOfShort
        ? _tallInFrontOfShortCount(seatOf, tallIds)
        : 0;

    return _buildBalanceLines(
      b,
      gender: (count: sameGender, ids: sameGenderIds),
      level: (count: sameLevel, ids: sameLevelIds),
      agite: (count: bothAgite, ids: bothAgiteIds),
      eyesightTotal: eyesightTotal,
      eyesight: (count: eyesightBack, ids: eyesightIds),
      size: (count: tallFrontOfShort, ids: tallIds),
    );
  }

  /// Construit les lignes de bilan d'équilibre à partir des compteurs déjà
  /// calculés (une ligne par objectif activé).
  List<BalanceNote> _buildBalanceLines(
    BalanceSettings b, {
    required _Tally gender,
    required _Tally level,
    required _Tally agite,
    required int eyesightTotal,
    required _Tally eyesight,
    required _Tally size,
  }) {
    final notes = <BalanceNote>[];
    _addBalanceNote(
      notes,
      b.mixGender,
      gender,
      PlanIssueKind.sameGenderNeighbors,
    );
    _addBalanceNote(notes, b.mixLevel, level, PlanIssueKind.sameLevelNeighbors);
    _addBalanceNote(
      notes,
      b.separateAgites,
      agite,
      PlanIssueKind.restlessNeighbors,
    );
    // Note affichée seulement s'il existe au moins un élève à mauvaise vue.
    _addBalanceNote(
      notes,
      b.frontForPoorEyesight && eyesightTotal > 0,
      eyesight,
      PlanIssueKind.poorEyesightAtBack,
    );
    _addBalanceNote(
      notes,
      b.avoidTallInFrontOfShort,
      size,
      PlanIssueKind.tallBlocksShort,
    );
    return notes;
  }

  /// Ajoute une ligne de bilan si l'objectif [active] est activé. L'objectif est
  /// atteint quand le compteur est nul ; les élèves ne sont rattachés que dans
  /// le cas contraire.
  void _addBalanceNote(
    List<BalanceNote> notes,
    bool active,
    _Tally tally,
    PlanIssueKind kind,
  ) {
    if (!active) return;
    final ok = tally.count == 0;
    notes.add(
      BalanceNote(
        ok: ok,
        kind: kind,
        count: tally.count,
        studentIds: ok ? const [] : tally.ids.toList(),
      ),
    );
  }

  /// Problèmes issus des règles, rattachés aux élèves concernés.
  List<PlanIssue> _report(
    Map<String, String> seatOf,
    List<PlanIssue> fixedIssues,
    List<String> unplaced, {
    bool includeHardFixedSeats = false,
  }) {
    final issues = <PlanIssue>[...fixedIssues];

    for (final rule in cls.rules) {
      final found = switch (rule.type) {
        RuleType.separate => _separateViolation(rule, seatOf),
        RuleType.keepTogether => _keepTogetherViolation(rule, seatOf),
        RuleType.frontZone => _frontZoneViolation(rule, seatOf),
        RuleType.fixedSeat =>
          !rule.hard || includeHardFixedSeats
              ? _fixedSeatViolation(rule, seatOf)
              : null,
      };
      if (found != null) {
        issues.add(
          PlanIssue(
            severity: rule.hard ? IssueSeverity.hard : IssueSeverity.soft,
            kind: found.kind,
            studentIds: found.studentIds,
          ),
        );
      }
    }

    // Mauvaise vue : plus de violation dure — c'est désormais un objectif
    // d'équilibre souple, rapporté via _balanceNotes (section « Équilibre »).

    if (unplaced.isNotEmpty) {
      // Sans élèves concernés : un élève non placé n'occupe aucune place, il n'y
      // a donc rien à marquer sur le plan. C'est un problème de salle.
      issues.add(
        PlanIssue(
          severity: IssueSeverity.soft,
          kind: PlanIssueKind.unplacedStudents,
          count: unplaced.length,
        ),
      );
    }

    return issues;
  }

  /// Les deux élèves d'une règle, le second seulement s'il existe.
  List<String> _ruleStudents(Rule rule) => [
    rule.studentAId,
    if (rule.studentBId != null) rule.studentBId!,
  ];

  _Violation? _separateViolation(Rule rule, Map<String, String> seatOf) {
    if (!_adjacent(seatOf[rule.studentAId], seatOf[rule.studentBId])) {
      return null;
    }
    return (
      kind: PlanIssueKind.separateStudents,
      studentIds: _ruleStudents(rule),
    );
  }

  _Violation? _keepTogetherViolation(Rule rule, Map<String, String> seatOf) {
    final ka = seatOf[rule.studentAId];
    final kb = seatOf[rule.studentBId];
    if (ka != null && kb != null && _adjacent(ka, kb)) return null;
    return (
      kind: PlanIssueKind.studentsNotTogether,
      studentIds: _ruleStudents(rule),
    );
  }

  _Violation? _frontZoneViolation(Rule rule, Map<String, String> seatOf) {
    final ka = seatOf[rule.studentAId];
    if (ka != null && Room.parse(ka).$1 < rule.frontRows) return null;
    return (
      kind: PlanIssueKind.studentNotNearBoard,
      studentIds: [rule.studentAId],
    );
  }

  _Violation? _fixedSeatViolation(Rule rule, Map<String, String> seatOf) {
    if (rule.seatRow == null || rule.seatCol == null) return null;
    if (!cls.room.isSeat(rule.seatRow!, rule.seatCol!)) {
      return (
        kind: PlanIssueKind.fixedSeatMissing,
        studentIds: [rule.studentAId],
      );
    }
    final expected = Room.keyOf(rule.seatRow!, rule.seatCol!);
    if (seatOf[rule.studentAId] == expected) return null;
    return (
      kind: PlanIssueKind.studentNotAtFixedSeat,
      studentIds: [rule.studentAId],
    );
  }
}
