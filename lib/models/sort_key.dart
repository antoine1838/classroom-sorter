/// Comparaison de noms telle qu'on la lit : « Émile » avant « Zola ».
library;

const _withoutAccent = {
  'à': 'a',
  'á': 'a',
  'â': 'a',
  'ã': 'a',
  'ä': 'a',
  'å': 'a',
  'ç': 'c',
  'è': 'e',
  'é': 'e',
  'ê': 'e',
  'ë': 'e',
  'ì': 'i',
  'í': 'i',
  'î': 'i',
  'ï': 'i',
  'ñ': 'n',
  'ò': 'o',
  'ó': 'o',
  'ô': 'o',
  'õ': 'o',
  'ö': 'o',
  'ø': 'o',
  'ù': 'u',
  'ú': 'u',
  'û': 'u',
  'ü': 'u',
  'ý': 'y',
  'ÿ': 'y',
  'æ': 'ae',
  'œ': 'oe',
};

/// Accents écrits à part (lettre suivie d'un signe combinant).
final _combiningMarks = RegExp('[\u0300-\u036f]');

String sortKey(String text) => text
    .toLowerCase()
    .replaceAll(_combiningMarks, '')
    .split('')
    .map((c) => _withoutAccent[c] ?? c)
    .join();

int compareNames(String a, String b) {
  final folded = sortKey(a).compareTo(sortKey(b));
  // À accents près identiques : un ordre quand même stable.
  return folded != 0 ? folded : a.toLowerCase().compareTo(b.toLowerCase());
}
