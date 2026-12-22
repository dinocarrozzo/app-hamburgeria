import 'menu_models.dart';

/// Parti del menu aperte dalle tessere della home (decisions §43): filtrano le categorie
/// mostrate dalla pagina del menu (`/menu?section=special|dolci`); senza filtro c'è tutto il menu.
/// Il confronto è sul nome della categoria, senza distinguere maiuscole.
enum MenuSection {
  /// Panini speciali: «Special Burgers» (Lequile) e «Smashburger» (Lecce, dove sono i panini della casa).
  special('special', 'Special', {'special burgers', 'smashburger'}),

  /// Dolci: la categoria «Dolci».
  dolci('dolci', 'Dolci', {'dolci'});

  const MenuSection(this.param, this.title, this._categoryNames);

  /// Valore di `?section=`.
  final String param;

  /// Titolo della pagina.
  final String title;
  final Set<String> _categoryNames;

  bool matches(MenuCategory c) => _categoryNames.contains(c.name.trim().toLowerCase());

  /// Dal valore dell'indirizzo; null se assente o sconosciuto (= menu completo).
  static MenuSection? parse(String? value) {
    for (final s in values) {
      if (s.param == value) return s;
    }
    return null;
  }
}
