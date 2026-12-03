/// Une réplique de sous-titres.
class Cue {
  final Duration start;
  final Duration end;
  final String text;
  const Cue(this.start, this.end, this.text);
}

/// Lit un fichier WebVTT (ou SRT) et renvoie les répliques triées.
List<Cue> parseVtt(String src) {
  final cues = <Cue>[];
  final blocks = src
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n')
      .split(RegExp(r'\n{2,}'));
  final time = RegExp(
    r'((?:\d+:)?\d{1,2}:\d{2}[.,]\d{1,3})\s*-->\s*((?:\d+:)?\d{1,2}:\d{2}[.,]\d{1,3})',
  );
  for (final block in blocks) {
    final lines = block.split('\n');
    final i = lines.indexWhere((l) => time.hasMatch(l));
    if (i < 0) continue;
    final m = time.firstMatch(lines[i])!;
    final text = lines
        .skip(i + 1)
        .map(_clean)
        .where((l) => l.trim().isNotEmpty)
        .join('\n');
    if (text.isEmpty) continue;
    cues.add(Cue(_parseTime(m.group(1)!), _parseTime(m.group(2)!), text));
  }
  cues.sort((a, b) => a.start.compareTo(b.start));
  return cues;
}

Duration _parseTime(String s) {
  final parts = s.replaceAll(',', '.').split(':');
  var h = 0, m = 0;
  double sec;
  if (parts.length == 3) {
    h = int.parse(parts[0]);
    m = int.parse(parts[1]);
    sec = double.parse(parts[2]);
  } else {
    m = int.parse(parts[0]);
    sec = double.parse(parts[1]);
  }
  return Duration(
    milliseconds: ((h * 3600 + m * 60) * 1000 + (sec * 1000).round()),
  );
}

/// Retire les balises (`<i>`, `<b>`, `<c.color>`, {\an8}…) et décode les entités.
String _clean(String line) => line
    .replaceAll(RegExp(r'<[^>]*>'), '')
    .replaceAll(RegExp(r'\{\\[^}]*\}'), '')
    .replaceAll('&amp;', '&')
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&nbsp;', ' ')
    .replaceAll('&lrm;', '')
    .replaceAll('&rlm;', '');

/// Répliques à afficher à l'instant [t] (recherche rapide dans la liste).
String cuesAt(List<Cue> cues, Duration t) {
  if (cues.isEmpty) return '';
  // Première réplique qui commence après t.
  var lo = 0, hi = cues.length;
  while (lo < hi) {
    final mid = (lo + hi) >> 1;
    if (cues[mid].start <= t) {
      lo = mid + 1;
    } else {
      hi = mid;
    }
  }
  final out = <String>[];
  // Les répliques peuvent se chevaucher : on regarde quelques précédentes.
  for (var i = lo - 1; i >= 0 && i >= lo - 8; i--) {
    final c = cues[i];
    if (c.end > t) out.insert(0, c.text);
  }
  return out.join('\n');
}
