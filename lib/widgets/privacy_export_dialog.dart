/// Confirmation demandée avant d'écrire un fichier contenant des données
/// d'élèves.
library;

import 'package:material_ui/material_ui.dart';

import '../l10n/generated/app_localizations.dart';

/// Vrai si l'utilisateur confirme, avec [confirmLabel] pour libellé.
Future<bool> confirmPrivacyExport(
  BuildContext context,
  String confirmLabel,
) async {
  final l10n = AppLocalizations.of(context)!;
  return await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          content: Text(l10n.privacyExportWarning),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(l10n.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(confirmLabel),
            ),
          ],
        ),
      ) ??
      false;
}
