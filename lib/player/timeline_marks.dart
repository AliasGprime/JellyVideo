import 'package:material_ui/material_ui.dart';

/// Barre de temps avec un petit trait jaune à chaque pause publicitaire
/// prévue. [marks] : places dans la vidéo (0 : début, 1 : fin).
class MarkedTrackShape extends RoundedRectSliderTrackShape {
  final List<double> marks;
  const MarkedTrackShape(this.marks);

  @override
  void paint(
    PaintingContext context,
    Offset offset, {
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required Animation<double> enableAnimation,
    required TextDirection textDirection,
    required Offset thumbCenter,
    Offset? secondaryOffset,
    bool isDiscrete = false,
    bool isEnabled = false,
    double additionalActiveTrackHeight = 2,
  }) {
    super.paint(
      context,
      offset,
      parentBox: parentBox,
      sliderTheme: sliderTheme,
      enableAnimation: enableAnimation,
      textDirection: textDirection,
      thumbCenter: thumbCenter,
      secondaryOffset: secondaryOffset,
      isDiscrete: isDiscrete,
      isEnabled: isEnabled,
      additionalActiveTrackHeight: additionalActiveTrackHeight,
    );
    final track = getPreferredRect(
      parentBox: parentBox,
      offset: offset,
      sliderTheme: sliderTheme,
      isEnabled: isEnabled,
      isDiscrete: isDiscrete,
    );
    final paint = Paint()..color = Colors.amber;
    for (final m in marks) {
      context.canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(
            center: Offset(track.left + m * track.width, track.center.dy),
            width: 4,
            height: 14,
          ),
          const Radius.circular(2),
        ),
        paint,
      );
    }
  }
}
