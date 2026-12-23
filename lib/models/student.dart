/// Un élève et ses attributs utiles à l'affectation.
library;

import 'package:characters/characters.dart';

import 'sort_key.dart';

enum Gender { fille, garcon, autre }

/// Palette du liseré de genre sur la carte de place (voir [Gender]). Plusieurs
/// choix proposés en Réglages plutôt qu'un unique bleu/rose imposé (issue #27).
enum GenderColorPalette {
  tealCorail,
  violetAmbre,
  bleuRoseAdouci,
  bleuOrange,
  vertRose,
}

enum Level { faible, moyen, fort }

enum Energy { calme, modere, agite }

// Nommé StudentSize (et non « Size ») pour ne pas entrer en conflit avec
// dart:ui/Flutter Size, importé via material_ui ou widgets selon le fichier.
enum StudentSize { petit, moyen, grand }

class Student {
  final String id;
  String firstName;
  String lastName;
  Gender gender;
  Level level;
  Energy energy;
  StudentSize size;

  /// Mauvaise vue : à rapprocher du tableau (moitié avant) si l'objectif
  /// d'équilibre « frontForPoorEyesight » est activé. Préférence souple ;
  /// ce n'est plus une contrainte dure.
  bool poorEyesight;

  String notes;

  Student({
    required this.id,
    this.firstName = '',
    this.lastName = '',
    this.gender = Gender.autre,
    this.level = Level.moyen,
    this.energy = Energy.modere,
    this.size = StudentSize.moyen,
    this.poorEyesight = false,
    this.notes = '',
  });

  /// Prénom et nom, vide quand aucun n'est saisi : l'affichage passe par
  /// `AppLocalizations.studentName`, qui le dit dans la langue de l'interface.
  String get fullName => '$firstName $lastName'.trim();

  /// Initiales pour l'affichage compact sur une place.
  String get initials {
    final f = firstName.trim();
    final l = lastName.trim();
    // Par caractère affiché : `[0]` couperait un emoji ou un accent décomposé.
    final s = '${f.characters.take(1)}${l.characters.take(1)}'.toUpperCase();
    return s.isEmpty ? '?' : s;
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'firstName': firstName,
    'lastName': lastName,
    'gender': gender.name,
    'level': level.name,
    'energy': energy.name,
    'size': size.name,
    'poorEyesight': poorEyesight,
    'notes': notes,
  };

  factory Student.fromJson(Map<String, dynamic> j) => Student(
    id: j['id'] as String,
    firstName: (j['firstName'] ?? '') as String,
    lastName: (j['lastName'] ?? '') as String,
    gender: Gender.values.firstWhere(
      (g) => g.name == j['gender'],
      orElse: () => Gender.autre,
    ),
    level: Level.values.firstWhere(
      (l) => l.name == j['level'],
      orElse: () => Level.moyen,
    ),
    energy: Energy.values.firstWhere(
      // Rétrocompat : lit aussi l'ancienne clé « temperament ».
      (t) => t.name == (j['energy'] ?? j['temperament']),
      orElse: () => Energy.modere,
    ),
    // Absent des sauvegardes antérieures à ce critère : repli sur Moyen.
    size: StudentSize.values.firstWhere(
      (t) => t.name == j['size'],
      orElse: () => StudentSize.moyen,
    ),
    poorEyesight: (j['poorEyesight'] ?? false) as bool,
    notes: (j['notes'] ?? '') as String,
  );
}

/// Étiquettes courtes et, autant que possible, NON AMBIGUËS pour le plan.
///
/// Deux élèves peuvent partager leurs initiales — « Marie Dupont » et « Marc
/// Durand » donnent tous deux `MD`, ce qui ne désigne personne. On allonge donc
/// le nom de famille lettre à lettre pour les seuls groupes en conflit :
/// `M.Du` / `M.Da`, puis `M.Dup` / `M.Dur` s'il le faut. Sans nom de famille,
/// c'est le prénom qu'on allonge (`Mari` / `Marc`), comme pour deux élèves de
/// même nom (`Mari.D` / `Marc.D`).
///
/// En cas d'homonymie complète on s'arrête : deux « Marie Dupont » sont
/// réellement indiscernables sur une case, et c'est le détail de l'élève qui
/// tranchera. Renvoie `id de l'élève -> étiquette`.
Map<String, String> disambiguatedInitials(List<Student> students) {
  final labels = <String, String>{for (final s in students) s.id: s.initials};

  // N'allonge que là où ça collide.
  for (final group in _collisions(students, labels)) {
    labels.addAll(
      _lengthen(
        group,
        _longerLabel,
        (s) => s.lastName.trim().isEmpty ? s.firstName : s.lastName,
      ),
    );
    for (final namesakes in _collisions(group, labels)) {
      if (namesakes.any((s) => s.lastName.trim().isEmpty)) continue;
      labels.addAll(_lengthen(namesakes, _longerFirstName, (s) => s.firstName));
    }
  }

  return labels;
}

/// Les élèves qui portent la même étiquette qu'un autre, groupe par groupe.
Iterable<List<Student>> _collisions(
  List<Student> students,
  Map<String, String> labels,
) {
  final byLabel = <String, List<Student>>{};
  for (final s in students) {
    (byLabel[labels[s.id]!] ??= []).add(s);
  }
  return byLabel.values.where((group) => group.length > 1);
}

/// Allonge les étiquettes de [group] jusqu'à les distinguer, ou jusqu'à épuiser
/// la partie du nom désignée par [part].
Map<String, String> _lengthen(
  List<Student> group,
  String Function(Student, int) label,
  String Function(Student) part,
) {
  for (var keep = 2; ; keep++) {
    final attempt = {for (final s in group) s.id: label(s, keep)};
    final distinct = attempt.values.toSet().length == group.length;
    final exhausted = group.every(
      (s) => part(s).trim().characters.length <= keep,
    );
    if (distinct || exhausted) return attempt;
  }
}

/// Initiale du prénom + [keep] premières lettres du nom : `M.Du`.
String _longerLabel(Student s, int keep) {
  final f = s.firstName.trim();
  final l = s.lastName.trim();
  if (l.isEmpty) return f.isEmpty ? s.initials : _head(f, keep);
  if (f.isEmpty) return _head(l, keep);
  return '${_head(f, 1)}.${_head(l, keep)}';
}

/// [keep] premières lettres du prénom + initiale du nom : `Mari.D`.
String _longerFirstName(Student s, int keep) =>
    '${_head(s.firstName.trim(), keep)}.${_head(s.lastName.trim(), 1)}';

/// Les [keep] premiers caractères, avec une majuscule à l'initiale.
String _head(String text, int keep) {
  final head = text.characters.take(keep);
  return '${head.take(1).toString().toUpperCase()}'
      '${head.skip(1).toString().toLowerCase()}';
}

/// Trie par nom de famille puis prénom, sans tenir compte de la casse ni des
/// accents.
int compareStudentsByName(Student a, Student b) {
  final byLast = compareNames(a.lastName, b.lastName);
  return byLast != 0 ? byLast : compareNames(a.firstName, b.firstName);
}
