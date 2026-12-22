/// Application proposée au téléchargement sur le site (fichier
/// « App/version.json » à côté de la page), pour Windows ou Linux.
class AppDownload {
  final String version;
  final String url;
  final int? size;

  /// Empreinte SHA-256 du fichier (Linux).
  final String? sha256;
  const AppDownload({
    required this.version,
    required this.url,
    this.size,
    this.sha256,
  });

  /// Lit « version.json » ; [site] est l'adresse de la page JellyVideo.
  /// La partie « linux » décrit le paquet Linux, le reste celui de Windows.
  static AppDownload? fromJson(
    Map<String, dynamic> j,
    Uri site, {
    bool linux = false,
  }) {
    if (linux) {
      final l = j['linux'];
      return l is Map<String, dynamic> ? fromJson(l, site) : null;
    }
    final file = j['file'] as String?;
    final version = j['version'] as String?;
    if (file == null || version == null) return null;
    return AppDownload(
      version: version,
      url: site.resolve('App/${Uri.encodeComponent(file)}').toString(),
      size: (j['size'] as num?)?.toInt(),
      sha256: j['sha256'] as String?,
    );
  }

  /// « 1.4.0, 31 Mo »
  String get details {
    final s = size;
    return s == null ? version : '$version, ${(s / 1048576).round()} Mo';
  }

  /// Vrai si cette version est plus récente que [current] (« 1.10.0 » >
  /// « 1.9.2 »).
  bool isNewerThan(String current) {
    List<int> parts(String v) =>
        v.split('.').map((p) => int.tryParse(p.trim()) ?? 0).toList();
    final a = parts(version), b = parts(current);
    for (var i = 0; i < a.length || i < b.length; i++) {
      final x = i < a.length ? a[i] : 0, y = i < b.length ? b[i] : 0;
      if (x != y) return x > y;
    }
    return false;
  }
}
