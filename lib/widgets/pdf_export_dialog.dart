/// Choix du contenu avant un export PDF.
library;

import 'package:material_ui/material_ui.dart';

import '../l10n/generated/app_localizations.dart';

/// Demande quoi imprimer : faux pour les noms seuls (le défaut), vrai pour
/// ajouter les attributs, `null` si l'export est annulé. Un plan finit souvent
/// affiché en salle : les attributs d'élèves ne doivent pas y figurer par
/// inadvertance.
Future<bool?> askPdfDetails(BuildContext context, AppLocalizations l10n) {
  var includeDetails = false;
  return showDialog<bool>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        title: Text(l10n.exportPdf),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: Text(l10n.pdfIncludeDetails),
              value: includeDetails,
              onChanged: (v) => setState(() => includeDetails = v ?? false),
            ),
            if (includeDetails) Text(l10n.privacyExportWarning),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, includeDetails),
            child: Text(l10n.pdfExportAction),
          ),
        ],
      ),
    ),
  );
}
