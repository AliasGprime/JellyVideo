import 'dart:math';

import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

/// Effets visuels ajoutés par-dessus la vidéo, pour le plaisir.
enum VideoEffect {
  none('none', 'Aucun'),
  crt('crt', 'Mode CRT TV'),
  vhs('vhs', 'Mode VHS');

  final String id;
  final String label;
  const VideoEffect(this.id, this.label);

  static VideoEffect fromId(String? id) =>
      values.where((e) => e.id == id).firstOrNull ?? none;

  /// Filtre de couleurs appliqué à l'image (CSS pour le navigateur).
  String get cssFilter => switch (this) {
    none => '',
    crt => 'saturate(1.25) contrast(1.15) brightness(1.08)',
    vhs =>
      'saturate(0.7) contrast(0.92) brightness(1.06) sepia(0.18) '
          'blur(0.7px)',
  };

  /// Même idée pour l'application Windows (matrice de couleurs).
  List<double>? get colorMatrix => switch (this) {
    none => null,
    crt => _saturation(1.25, contrast: 1.15, brightness: 8),
    vhs => _saturation(0.7, contrast: 0.92, brightness: 14, warm: 10),
  };

  static List<double> _saturation(
    double s, {
    double contrast = 1,
    double brightness = 0,
    double warm = 0,
  }) {
    const r = 0.2126, g = 0.7152, b = 0.0722;
    final c = contrast;
    final o = brightness + 128 * (1 - c);
    return [
      c * (r * (1 - s) + s),
      c * g * (1 - s),
      c * b * (1 - s),
      0,
      o + warm,
      c * r * (1 - s),
      c * (g * (1 - s) + s),
      c * b * (1 - s),
      0,
      o,
      c * r * (1 - s),
      c * g * (1 - s),
      c * (b * (1 - s) + s),
      0,
      o - warm,
      0,
      0,
      0,
      1,
      0,
    ];
  }
}

/// Couche dessinée par-dessus la vidéo (ne reçoit pas les clics).
class VideoEffectLayer extends StatefulWidget {
  final VideoEffect effect;

  /// Position et pause, pour l'affichage du magnétoscope (mode VHS).
  final Duration Function() position;
  final bool paused;
  const VideoEffectLayer({
    super.key,
    required this.effect,
    required this.position,
    required this.paused,
  });

  @override
  State<VideoEffectLayer> createState() => _VideoEffectLayerState();
}

class _VideoEffectLayerState extends State<VideoEffectLayer>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  final _time = ValueNotifier<double>(0);
  Duration _last = Duration.zero;

  @override
  void initState() {
    super.initState();
    // Environ 24 images par seconde : assez pour le bruit et le scintillement.
    _ticker = createTicker((d) {
      if (d - _last < const Duration(milliseconds: 41)) return;
      _last = d;
      _time.value = d.inMicroseconds / 1e6;
    })..start();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _time.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: switch (widget.effect) {
        VideoEffect.none => const SizedBox.shrink(),
        // Tout est découpé selon l'image bombée : autour, c'est noir.
        VideoEffect.crt => Stack(
          fit: StackFit.expand,
          children: [
            ClipPath(
              clipper: const _TubeClipper(),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  const RepaintBoundary(
                    child: CustomPaint(painter: _CrtStatic()),
                  ),
                  RepaintBoundary(
                    child: CustomPaint(painter: _CrtMoving(_time)),
                  ),
                ],
              ),
            ),
            const RepaintBoundary(child: CustomPaint(painter: _TubeFrame())),
          ],
        ),
        VideoEffect.vhs => Stack(
          fit: StackFit.expand,
          children: [
            const RepaintBoundary(child: CustomPaint(painter: _VhsStatic())),
            RepaintBoundary(child: CustomPaint(painter: _VhsMoving(_time))),
            _VcrDisplay(
              time: _time,
              position: widget.position,
              paused: widget.paused,
            ),
          ],
        ),
      },
    );
  }
}

// ------------------------------------------------------------------ CRT

/// Lignes de balayage, grille de phosphore, coins arrondis et vignette.
class _CrtStatic extends CustomPainter {
  const _CrtStatic();

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    // Lignes de balayage : une ligne sombre toutes les 3 pixels.
    final lines = Path();
    for (double y = 0; y < h; y += 3) {
      lines.addRect(Rect.fromLTWH(0, y, w, 1.2));
    }
    canvas.drawPath(lines, Paint()..color = const Color(0x52000000));
    // Grille de phosphore : bandes rouges, vertes et bleues très légères.
    final colors = [
      const Color(0x0EFF2020),
      const Color(0x0E20FF20),
      const Color(0x0E2040FF),
    ];
    for (var i = 0; i < 3; i++) {
      final p = Path();
      for (double x = i.toDouble(); x < w; x += 3) {
        p.addRect(Rect.fromLTWH(x, 0, 1, h));
      }
      canvas.drawPath(p, Paint()..color = colors[i]);
    }
    final rect = Offset.zero & size;
    // Vignette : bords plus sombres, comme un écran bombé.
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const RadialGradient(
          radius: 0.85,
          colors: [Color(0x00000000), Color(0x33000000), Color(0xC0000000)],
          stops: [0.55, 0.8, 1],
        ).createShader(rect),
    );
    // Lueur du tube au centre.
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const RadialGradient(
          radius: 0.6,
          colors: [Color(0x0F9FFFE0), Color(0x00000000)],
        ).createShader(rect),
    );
    // Reflet sur le verre bombé, en haut à gauche.
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const RadialGradient(
          center: Alignment(-0.55, -0.65),
          radius: 0.75,
          colors: [Color(0x1CFFFFFF), Color(0x08FFFFFF), Color(0x00FFFFFF)],
          stops: [0, 0.45, 1],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(_CrtStatic old) => false;
}

/// Courbure de l'écran, la même que celle donnée à l'image (filtre du
/// navigateur et programme de mpv sur Windows).
const crtCurve = 0.12;

/// Contour de l'image bombée. L'image est lue au point c·(1 + k·|c|²) :
/// on suit le bord de l'image d'origine et on cherche, pour chaque point,
/// où il se retrouve à l'écran.
Path _tubePath(Size size) {
  Offset place(double sx, double sy) {
    final rho = sqrt(sx * sx + sy * sy);
    var r = rho;
    for (var i = 0; i < 8; i++) {
      r -= (r + crtCurve * r * r * r - rho) / (1 + 3 * crtCurve * r * r);
    }
    final f = r / rho;
    return Offset(
      (sx * f + 1) / 2 * size.width,
      (sy * f + 1) / 2 * size.height,
    );
  }

  // Le contour passe 6 pixels à l'intérieur de l'image : le bord de
  // l'image déformée n'est jamais exact au pixel près (arrondis du filtre,
  // proportions de la vidéo), et l'effet ne doit pas déborder.
  final ex = 1 - 12 / size.width, ey = 1 - 12 / size.height;
  const n = 48;
  return Path()..addPolygon([
    for (var i = 0; i < n; i++) place(ex * (-1 + 2 * i / n), -ey),
    for (var i = 0; i < n; i++) place(ex, ey * (-1 + 2 * i / n)),
    for (var i = 0; i < n; i++) place(ex * (1 - 2 * i / n), ey),
    for (var i = 0; i < n; i++) place(-ex, ey * (1 - 2 * i / n)),
  ], true);
}

class _TubeClipper extends CustomClipper<Path> {
  const _TubeClipper();

  @override
  Path getClip(Size size) => _tubePath(size);

  @override
  bool shouldReclip(_TubeClipper old) => false;
}

/// Noir tout autour de l'image bombée.
class _TubeFrame extends CustomPainter {
  const _TubeFrame();

  @override
  void paint(Canvas canvas, Size size) {
    final frame = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addPath(_tubePath(size), Offset.zero);
    canvas.drawPath(frame, Paint()..color = Colors.black);
  }

  @override
  bool shouldRepaint(_TubeFrame old) => false;
}

/// Scintillement et bande lumineuse qui défile lentement.
class _CrtMoving extends CustomPainter {
  final ValueNotifier<double> time;
  _CrtMoving(this.time) : super(repaint: time);
  final _rand = Random();

  @override
  void paint(Canvas canvas, Size size) {
    final t = time.value;
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..color = Color.fromARGB(
          (_rand.nextDouble() * 10).round(),
          255,
          255,
          255,
        ),
    );
    final bandH = size.height * 0.18;
    final y = (t / 7 % 1) * (size.height + bandH) - bandH;
    final band = Rect.fromLTWH(0, y, size.width, bandH);
    canvas.drawRect(
      band,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0x00FFFFFF), Color(0x0DFFFFFF), Color(0x00FFFFFF)],
        ).createShader(band),
    );
  }

  @override
  bool shouldRepaint(_CrtMoving old) => true;
}

// ------------------------------------------------------------------ VHS

/// Teinte délavée et fines lignes horizontales.
class _VhsStatic extends CustomPainter {
  const _VhsStatic();

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0x14FF40C0), Color(0x0A40FFF0)],
        ).createShader(rect),
    );
    final lines = Path();
    for (double y = 0; y < size.height; y += 4) {
      lines.addRect(Rect.fromLTWH(0, y, size.width, 1));
    }
    canvas.drawPath(lines, Paint()..color = const Color(0x1A000000));
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const RadialGradient(
          radius: 0.95,
          colors: [Color(0x00000000), Color(0x66000000)],
          stops: [0.7, 1],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(_VhsStatic old) => false;
}

/// Neige, bande de « tracking » en bas et petits sauts d'image.
class _VhsMoving extends CustomPainter {
  final ValueNotifier<double> time;
  _VhsMoving(this.time) : super(repaint: time);
  final _rand = Random();

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final t = time.value;
    // Neige : petits points clairs partout.
    final snow = Paint();
    for (var i = 0; i < 700; i++) {
      snow.color = Color.fromARGB(20 + _rand.nextInt(60), 255, 255, 255);
      canvas.drawRect(
        Rect.fromLTWH(_rand.nextDouble() * w, _rand.nextDouble() * h, 2, 1.5),
        snow,
      );
    }
    // Bande de tracking qui ondule en bas de l'image.
    final bandH = h * (0.05 + 0.03 * sin(t * 1.3).abs());
    final bandY = h - bandH - h * 0.02 * (1 + sin(t * 0.7));
    final streak = Paint();
    for (var i = 0; i < 60; i++) {
      final y = bandY + _rand.nextDouble() * bandH;
      final x = _rand.nextDouble() * w;
      streak.color = Color.fromARGB(40 + _rand.nextInt(110), 255, 255, 255);
      canvas.drawRect(
        Rect.fromLTWH(x, y, 20 + _rand.nextDouble() * w * 0.3, 1.5),
        streak,
      );
    }
    canvas.drawRect(
      Rect.fromLTWH(0, bandY, w, bandH),
      Paint()..color = const Color(0x18FFFFFF),
    );
    // De temps en temps, une ligne qui saute à travers l'image.
    if (_rand.nextDouble() < 0.08) {
      final y = _rand.nextDouble() * h;
      canvas.drawRect(
        Rect.fromLTWH(0, y, w, 2 + _rand.nextDouble() * 4),
        Paint()..color = const Color(0x30FFFFFF),
      );
    }
  }

  @override
  bool shouldRepaint(_VhsMoving old) => true;
}

/// Affichage du magnétoscope : « PLAY ► » au début, « PAUSE ❚❚ » en pause,
/// et le compteur en haut à droite.
class _VcrDisplay extends StatefulWidget {
  final ValueNotifier<double> time;
  final Duration Function() position;
  final bool paused;
  const _VcrDisplay({
    required this.time,
    required this.position,
    required this.paused,
  });

  @override
  State<_VcrDisplay> createState() => _VcrDisplayState();
}

class _VcrDisplayState extends State<_VcrDisplay> {
  /// « PLAY » reste affiché 5 secondes après le départ ou la reprise.
  double _playShownAt = 0;
  bool _wasPaused = false;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<double>(
      valueListenable: widget.time,
      builder: (context, t, _) {
        if (_wasPaused && !widget.paused) _playShownAt = t;
        _wasPaused = widget.paused;
        final style = TextStyle(
          color: Colors.white.withValues(alpha: 0.9),
          fontFamily: 'monospace',
          fontWeight: FontWeight.bold,
          fontSize: 28,
          letterSpacing: 2,
          shadows: const [
            Shadow(color: Color(0xAA000000), offset: Offset(2, 2)),
            Shadow(color: Color(0x88FF00FF), offset: Offset(-1.5, 0)),
            Shadow(color: Color(0x8800FFFF), offset: Offset(1.5, 0)),
          ],
        );
        final p = widget.position();
        String two(int n) => n.toString().padLeft(2, '0');
        final counter =
            '${p.inHours}:${two(p.inMinutes % 60)}:${two(p.inSeconds % 60)}';
        final showPlay = !widget.paused && t - _playShownAt < 5;
        // « PAUSE » clignote doucement.
        final showPause = widget.paused && (t * 1.2) % 2 < 1.4;
        return Padding(
          padding: const EdgeInsets.fromLTRB(48, 72, 48, 48),
          child: Stack(
            children: [
              if (showPlay)
                Align(
                  alignment: Alignment.topLeft,
                  child: Text('PLAY ►', style: style),
                ),
              if (showPause)
                Align(
                  alignment: Alignment.topLeft,
                  child: Text('PAUSE ❚❚', style: style),
                ),
              Align(
                alignment: Alignment.topRight,
                child: Text(
                  'SP  $counter',
                  style: style.copyWith(fontSize: 22),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
