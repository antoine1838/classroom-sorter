/// Web : pas de fichiers.
library;

import 'key_value_store.dart';

KeyValueStore createDefaultStore(List<String> keys) => const PreferencesStore();
