/// Application Windows proposée au téléchargement sur le site (fichier
/// « App/version.json » à côté de la page).
class AppDownload {
  final String version;
  final String url;
  final int? size;
  const AppDownload({required this.version, required this.url, this.size});

  /// « 1.4.0, 31 Mo »
  String get details {
    final s = size;
    return s == null ? version : '$version, ${(s / 1048576).round()} Mo';
  }
}
