/// Import/export local d'un plan modifiable, sans dépendance réseau.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

import '../models/classroom.dart';

typedef PlanFileSaver = Future<bool> Function(
  String dialogTitle,
  String filename,
  Uint8List bytes,
);
typedef PlanFilePicker = Future<Uint8List?> Function();

class PlanFileService {
  static const format = 'plandeclasse.plan';
  static const schemaVersion = 1;
  static const extension = 'planclasse';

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
      if (decoded is! Map ||
          decoded['format'] != format ||
          decoded['schemaVersion'] != schemaVersion ||
          decoded['class'] is! Map) {
        throw const FormatException('Format de fichier de plan invalide.');
      }
      return ClassGroup.fromJsonWithCleanup(
        (decoded['class'] as Map).cast<String, dynamic>(),
      );
    } on FormatException {
      rethrow;
    } catch (_) {
      throw const FormatException('Format de fichier de plan invalide.');
    }
  }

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

  Future<ClassGroup?> importClass() async =>
      (await importClassWithCleanup())?.classGroup;

  /// Comme [importClass], avec ce qui a été retiré du fichier lu.
  Future<({ClassGroup classGroup, DataCleanup cleanup})?>
  importClassWithCleanup() async {
    final bytes = await _pickFile();
    return bytes == null ? null : decodeWithCleanup(utf8.decode(bytes));
  }

  static Future<Uint8List?> _pickWithPlatform() async {
    final file = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: [extension, 'json'],
    );
    if (file == null) return null;
    return file.readAsBytes();
  }

  String _safeFilename(String value) {
    final collapsed = value.trim().replaceAll(RegExp(r'[\\/:*?"<>|]+'), '-');
    return collapsed.isEmpty ? 'plan-de-classe' : collapsed;
  }
}
