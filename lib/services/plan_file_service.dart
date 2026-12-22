/// Import/export local d'un plan modifiable, sans dépendance réseau.
library;

import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';

import '../models/classroom.dart';
import '../models/saved_room.dart';

/// Ce qu'un fichier apporte : une classe ([isBackup] faux) ou toute une
/// sauvegarde.
typedef PlanImport = ({
  bool isBackup,
  List<ClassGroup> classes,
  List<SavedRoom> savedRooms,
  DataCleanup cleanup,
});

/// Le fichier vient d'une version de l'application qui en a changé le format.
class NewerPlanFileException extends FormatException {
  const NewerPlanFileException()
    : super('Fichier d\'une version plus récente.');
}

typedef PlanFileSaver = Future<bool> Function(
  String dialogTitle,
  String filename,
  Uint8List bytes,
);
typedef PlanFilePicker = Future<Uint8List?> Function();

class PlanFileService {
  static const format = 'plandeclasse.plan';
  static const backupFormat = 'plandeclasse.backup';
  static const schemaVersion = 1;
  static const extension = 'planclasse';
  static const _invalidFile = 'Format de fichier de plan invalide.';

  PlanFileService({PlanFileSaver? saveFile, PlanFilePicker? pickFile})
    : _saveFile = saveFile ?? _saveWithPlatform,
      _pickFile = pickFile ?? _pickWithPlatform;

  final PlanFileSaver _saveFile;
  final PlanFilePicker _pickFile;

  String encode(ClassGroup classGroup) => const JsonEncoder.withIndent('  ')
      .convert({
        'format': format,
        'schemaVersion': schemaVersion,
        'class': classGroup.toJson(),
      });

  ClassGroup decode(String source) => decodeWithCleanup(source).classGroup;

  /// Comme [decode], en disant ce qui a été retiré du fichier parce que cela ne
  /// menait nulle part (élèves ou places absents).
  ({ClassGroup classGroup, DataCleanup cleanup}) decodeWithCleanup(
    String source,
  ) {
    try {
      final decoded = jsonDecode(source);
      _rejectNewer(decoded, format);
      if (decoded is! Map ||
          decoded['format'] != format ||
          decoded['schemaVersion'] != schemaVersion ||
          decoded['class'] is! Map) {
        throw const FormatException(_invalidFile);
      }
      return ClassGroup.fromJsonWithCleanup(
        (decoded['class'] as Map).cast<String, dynamic>(),
      );
    } on FormatException {
      rethrow;
    } catch (_) {
      throw const FormatException(_invalidFile);
    }
  }

  static void _rejectNewer(Object? decoded, String expectedFormat) {
    if (decoded is! Map || decoded['format'] != expectedFormat) return;
    final version = decoded['schemaVersion'];
    if (version is int && version > schemaVersion) {
      throw const NewerPlanFileException();
    }
  }

  String encodeBackup(List<ClassGroup> classes, List<SavedRoom> savedRooms) =>
      const JsonEncoder.withIndent('  ').convert({
        'format': backupFormat,
        'schemaVersion': schemaVersion,
        'classes': [for (final c in classes) c.toJson()],
        'savedRooms': [for (final r in savedRooms) r.toJson()],
      });

  /// Lit un fichier de classe ou une sauvegarde complète. Une sauvegarde dont
  /// un élément est illisible est refusée en entier : mieux vaut le dire que
  /// d'en importer une partie en silence.
  PlanImport decodeFile(String source) {
    try {
      final decoded = jsonDecode(source);
      if (decoded is! Map || decoded['format'] != backupFormat) {
        final single = decodeWithCleanup(source);
        return (
          isBackup: false,
          classes: [single.classGroup],
          savedRooms: const <SavedRoom>[],
          cleanup: single.cleanup,
        );
      }
      _rejectNewer(decoded, backupFormat);
      if (decoded['schemaVersion'] != schemaVersion) {
        throw const FormatException('Version de sauvegarde inconnue.');
      }
      final classes = <ClassGroup>[];
      var cleanup = const DataCleanup();
      for (final entry in decoded['classes'] as List) {
        final read = ClassGroup.fromJsonWithCleanup(
          (entry as Map).cast<String, dynamic>(),
        );
        classes.add(read.classGroup);
        cleanup = cleanup + read.cleanup;
      }
      return (
        isBackup: true,
        classes: classes,
        savedRooms: [
          for (final entry in decoded['savedRooms'] as List)
            SavedRoom.fromJson((entry as Map).cast<String, dynamic>()),
        ],
        cleanup: cleanup,
      );
    } on FormatException {
      rethrow;
    } catch (_) {
      throw const FormatException(_invalidFile);
    }
  }

  Future<bool> exportBackup(
    List<ClassGroup> classes,
    List<SavedRoom> savedRooms, {
    required String dialogTitle,
  }) => _saveFile(
    dialogTitle,
    'plan-de-classe-sauvegarde.$extension',
    Uint8List.fromList(utf8.encode(encodeBackup(classes, savedRooms))),
  );

  /// Exporte [classGroup] avec un titre de boîte de dialogue fourni par l'UI,
  /// seule couche qui connaît la langue active.
  Future<bool> exportClass(
    ClassGroup classGroup, {
    required String dialogTitle,
  }) async {
    final filename = '${_safeFilename(classGroup.name)}.$extension';
    return _saveFile(
      dialogTitle,
      filename,
      Uint8List.fromList(utf8.encode(encode(classGroup))),
    );
  }

  /// Enregistre la copie de récupération telle qu'elle a été conservée.
  Future<bool> exportRecovery(String content, {required String dialogTitle}) =>
      _saveFile(
        dialogTitle,
        'plan-de-classe-recuperation.json',
        Uint8List.fromList(utf8.encode(content)),
      );

  static Future<bool> _saveWithPlatform(
    String dialogTitle,
    String filename,
    Uint8List bytes,
  ) async {
    final destination = await FilePicker.saveFile(
      dialogTitle: dialogTitle,
      fileName: filename,
      bytes: bytes,
    );
    return destination != null;
  }

  /// Le fichier choisi par l'utilisateur, ou `null` s'il renonce.
  Future<PlanImport?> importFile() async {
    final bytes = await _pickFile();
    return bytes == null ? null : decodeFile(utf8.decode(bytes));
  }

  static Future<Uint8List?> _pickWithPlatform() async {
    // Android filtre par type MIME et n'en connaît aucun pour
    // « .$extension » : les fichiers exportés y seraient grisés. Le contenu
    // est de toute façon vérifié à la lecture.
    final filtered = defaultTargetPlatform != TargetPlatform.android;
    final file = await FilePicker.pickFile(
      type: filtered ? FileType.custom : FileType.any,
      allowedExtensions: filtered ? [extension, 'json'] : null,
    );
    if (file == null) return null;
    return file.readAsBytes();
  }

  String _safeFilename(String value) {
    final collapsed = value.trim().replaceAll(RegExp(r'[\\/:*?"<>|]+'), '-');
    return collapsed.isEmpty ? 'plan-de-classe' : collapsed;
  }
}
