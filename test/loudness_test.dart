import 'package:flutter_test/flutter_test.dart';
import 'package:jellyvideo/player/loudness.dart';

void main() {
  test('les pubs faibles atteignent la force visée', () {
    expect(adBoost(-38.5), 15.5);
    expect(adBoost(-48.9), closeTo(25.9, 1e-9));
    expect(adBoost(-11), 0);
    expect(adBoost(-70), 0); // Muette : on ne monte pas le bruit de fond.
  });

  test('filtre audio', () {
    expect(audioFilter(VolumeRange.off, -23, 0), '');
    expect(
      audioFilter(VolumeRange.off, -38.5, 15.5, clean: true),
      'lavfi=[highpass=f=30,afade=t=in:d=0.2,volume=15.5dB,alimiter=limit=-1dB:level=0]',
    );
    // Comme avant pour un programme.
    expect(
      audioFilter(VolumeRange.light, -24, 0),
      'lavfi=[acompressor=threshold=-32.0dB:ratio=3.0:attack=15:release=500'
      ':makeup=${VolumeRange.light.makeup}dB,alimiter=limit=-1dB:level=0]',
    );
    // Le seuil suit le son déjà monté.
    expect(
      audioFilter(VolumeRange.strong, -38, 15),
      contains('volume=15.0dB,acompressor=threshold=-38.0dB'),
    );
  });
}
