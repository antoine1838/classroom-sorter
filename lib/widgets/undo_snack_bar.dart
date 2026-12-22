/// Barre d'information « Annuler » après une action qui détruit du travail :
/// plus légère qu'une confirmation.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

class _Pending {
  const _Pending(this.key, this.undo);

  final String key;
  final VoidCallback undo;
}

final _pending = Expando<_Pending>();

/// Propose d'annuler une action. Quand la barre précédente, de même [key], est
/// encore affichée, « Annuler » remonte les deux : régénérer deux fois de suite
/// ne fait pas perdre le plan de départ.
void showUndoSnackBar(
  ScaffoldMessengerState messenger, {
  required String key,
  required String message,
  required String undoLabel,
  required VoidCallback undo,
}) {
  final previous = _pending[messenger];
  void undoAll() {
    undo();
    if (previous != null && previous.key == key) previous.undo();
  }

  final entry = _Pending(key, undoAll);
  _pending[messenger] = entry;
  messenger.removeCurrentSnackBar();
  final shown = messenger.showSnackBar(
    SnackBar(
      content: Text(message),
      duration: const Duration(seconds: 6),
      // Sans cela, une barre avec action reste affichée indéfiniment.
      persist: false,
      action: SnackBarAction(label: undoLabel, onPressed: undoAll),
    ),
  );
  unawaited(
    shown.closed.then((_) {
      if (identical(_pending[messenger], entry)) _pending[messenger] = null;
    }),
  );
}
