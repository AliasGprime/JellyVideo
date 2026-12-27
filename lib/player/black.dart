/// Image toute noire, comme juste avant une pause publicitaire ?
///
/// [count] points, [at] donne la valeur (0 à 255) d'une couleur d'un point.
/// Une scène sombre garde des points plus clairs : presque tous doivent
/// être vraiment noirs.
bool isBlackPicture(int count, int Function(int point, int color) at) {
  if (count == 0) return false;
  var sum = 0, bright = 0;
  for (var p = 0; p < count; p++) {
    var top = 0;
    for (var c = 0; c < 3; c++) {
      final v = at(p, c);
      if (v > top) top = v;
    }
    sum += top;
    if (top > 26) bright++;
  }
  return sum / count <= 12 && bright <= count * 0.01;
}

/// Message de mpv quand la photo de l'image n'a pas pu être faite (par
/// exemple « Input image format vaapi not supported by libswscale. »).
bool isPictureCheckError(String message) =>
    message.contains('libswscale') || message.contains('screenshot');
