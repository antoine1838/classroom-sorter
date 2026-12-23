/// Le nom d'un élève tel qu'il s'affiche, dans la langue de l'interface.
library;

import '../models/student.dart';
import 'generated/app_localizations.dart';

extension StudentNameLocalizations on AppLocalizations {
  String studentName(Student student) =>
      student.fullName.isEmpty ? unnamedStudent : student.fullName;
}
