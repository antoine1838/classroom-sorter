/// Indicateur permanent : ce qui est saisi n'est pas enregistré.
library;

import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import '../l10n/generated/app_localizations.dart';

/// Une ligne, sans bouton pour la fermer : elle ne disparaît que lorsque les
/// données sont de nouveau enregistrées. Vide tant que tout va bien.
class UnsavedStrip extends StatelessWidget {
  const UnsavedStrip({super.key, required this.state, required this.l10n});

  final AppState state;
  final AppLocalizations l10n;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: state,
    builder: (context, _) {
      if (!state.saveFailing && !state.loadFailed) {
        return const SizedBox.shrink();
      }
      final cs = Theme.of(context).colorScheme;
      return Material(
        color: cs.errorContainer,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: Row(
            children: [
              Icon(Icons.error_outline, size: 18, color: cs.onErrorContainer),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  state.loadFailed
                      ? l10n.nothingSavedThisSession
                      : l10n.unsavedChanges,
                  style: TextStyle(color: cs.onErrorContainer),
                ),
              ),
              if (!state.loadFailed)
                TextButton(
                  onPressed: state.retryPersistence,
                  child: Text(l10n.retry),
                ),
            ],
          ),
        ),
      );
    },
  );
}
