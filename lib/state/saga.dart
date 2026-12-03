/// Nom de la saga d'un film : le titre sans numéro de suite ni
/// sous-titre. « Toy Story 2 », « Rocky IV », « Shrek 2 : … » et
/// « Le Parrain, 2e partie » donnent « toy story », « rocky », « shrek »
/// et « le parrain ».
String sagaKey(String title) {
  var t = title.toLowerCase().trim();
  // Sous-titre après « : », « - » ou « , ».
  t = t.split(RegExp(r'\s*[:–—]\s*|\s+-\s+|,\s*')).first;
  // Numéro de suite à la fin : 2, II, part 2, partie 2, chapitre 2…
  t = t.replaceAll(
    RegExp(
      r'\s+(part|partie|chapitre|chapter|vol\.?|volume|episode)?\s*'
      r'(\d+|[ivx]+)$',
    ),
    '',
  );
  return t.replaceAll(RegExp(r'[^a-z0-9à-ÿ ]'), '').trim();
}
