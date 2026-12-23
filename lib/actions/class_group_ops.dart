/// Mutations métier d'une classe, avec une notification/persistance explicite.
library;

import '../engine/seating_engine.dart';
import '../models/classroom.dart';
import '../models/room.dart';
import '../models/rule.dart';
import '../models/student.dart';

/// La salle et le plan à un instant donné, pour pouvoir y revenir.
typedef RoomState = ({
  Map<String, dynamic> room,
  Map<String, String> assignment,
  String? savedRoomId,
});

/// Regroupe les mutations qui portent un invariant ou sont partagées par
/// plusieurs onglets. Les widgets gardent leurs dialogues et leur état de
/// présentation ; ils appellent [commit] une seule fois par modification.
class ClassGroupOps {
  ClassGroupOps(this.cls, {required this.commit});

  final ClassGroup cls;
  final void Function() commit;

  /// Retire du plan les affectations qui ne désignent plus une place active.
  void afterRoomEdited() {
    cls.assignment.removeWhere((seat, _) {
      final (row, col) = Room.parse(seat);
      return !cls.room.isSeat(row, col);
    });
    commit();
  }

  void resizeRoom({int? rows, int? cols}) {
    if (rows != null) cls.room.rows = rows.clamp(Room.minSize, Room.maxSize);
    if (cols != null) cls.room.cols = cols.clamp(Room.minSize, Room.maxSize);
    cls.room
      ..pruneColAisles()
      ..pruneRowAisles()
      ..pruneFacing();
    afterRoomEdited();
  }

  void applyRoom(Room room, {String? savedRoomId}) {
    cls
      ..room = room
      ..savedRoomId = savedRoomId;
    afterRoomEdited();
  }

  RoomState roomState() => (
    room: cls.room.toJson(),
    assignment: Map<String, String>.of(cls.assignment),
    savedRoomId: cls.savedRoomId,
  );

  void restoreRoom(RoomState previous) {
    cls
      ..room = Room.fromJson(previous.room)
      ..savedRoomId = previous.savedRoomId;
    restorePlan(previous.assignment);
  }

  /// Remet un plan antérieur, sans les élèves supprimés depuis ni les places
  /// que la salle n'a plus.
  void restorePlan(Map<String, String> assignment) {
    cls.assignment = Map<String, String>.of(assignment)
      ..removeWhere((seat, studentId) {
        final (row, col) = Room.parse(seat);
        return !cls.room.isSeat(row, col) || cls.studentById(studentId) == null;
      });
    commit();
  }

  /// Remet une règle supprimée à sa place, sauf si un élève qu'elle nomme a été
  /// supprimé depuis.
  void restoreRule(Rule rule, int index) {
    final second = rule.studentBId;
    if (cls.studentById(rule.studentAId) == null ||
        (second != null && cls.studentById(second) == null)) {
      return;
    }
    cls.rules.insert(index.clamp(0, cls.rules.length), rule);
    commit();
  }

  void upsertStudent(Student data, {Student? existing}) {
    if (existing == null) {
      cls.students.add(data);
    } else {
      existing
        ..firstName = data.firstName
        ..lastName = data.lastName
        ..gender = data.gender
        ..level = data.level
        ..energy = data.energy
        ..size = data.size
        ..poorEyesight = data.poorEyesight
        ..notes = data.notes;
    }
    commit();
  }

  void removeStudent(Student student) {
    cls.purgeStudent(student.id);
    cls.students.remove(student);
    commit();
  }

  int importStudentsFromLines(String text, String Function() newStudentId) {
    var count = 0;
    for (final line in text.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      final parts = trimmed.split(RegExp(r'\s+'));
      cls.students.add(
        Student(
          id: newStudentId(),
          firstName: parts.first,
          lastName: parts.length > 1 ? parts.sublist(1).join(' ') : '',
        ),
      );
      count++;
    }
    if (count > 0) commit();
    return count;
  }

  void addRule(Rule rule) {
    cls.rules.add(rule);
    commit();
  }

  /// Remplace [previous] par [rule] sans changer sa place dans la liste.
  void replaceRule(Rule previous, Rule rule) {
    cls.rules[cls.rules.indexOf(previous)] = rule;
    commit();
  }

  void removeRule(Rule rule) {
    cls.rules.remove(rule);
    commit();
  }

  void updateBalance(void Function(BalanceSettings settings) update) {
    update(cls.balance);
    commit();
  }

  void rename(String name) {
    cls.name = name;
    commit();
  }

  /// Applique un résultat calculé hors de l'UI et persiste son affectation.
  ///
  /// Le rapport du résultat est conservé : il contient les conflits détectés
  /// pendant l'épinglage des places imposées, qui ne peuvent pas être
  /// reconstruits uniquement depuis l'affectation finale.
  PlanResult applyGeneratedPlan(PlanResult result) {
    cls.assignment = Map<String, String>.from(result.assignment);
    commit();
    return result;
  }

  void swapSeats(String seatA, String seatB) {
    final first = cls.assignment[seatA];
    final second = cls.assignment[seatB];
    if (second == null) {
      cls.assignment.remove(seatA);
    } else {
      cls.assignment[seatA] = second;
    }
    if (first == null) {
      cls.assignment.remove(seatB);
    } else {
      cls.assignment[seatB] = first;
    }
    commit();
  }
}
