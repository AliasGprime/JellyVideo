import 'dart:math';

/// Force visée pour toutes les vidéos (LUFS) : celle de la télévision.
const targetLufs = -23.0;

/// Correction (dB) à faire sur une vidéo de force moyenne [lufs], dont le
/// son le plus fort est à [peak] dB. On ne monte jamais au point de saturer.
double volumeCorrection(double lufs, double peak) {
  if (lufs < -50) return 0; // Presque muette : rien à corriger.
  final wanted = targetLufs - lufs;
  if (wanted <= 0) return max(wanted, -20);
  return min(min(wanted, 10), max(0, -1 - peak));
}

/// Multiplicateur du son pour une correction en dB.
double dbToFactor(double db) => pow(10, db / 20).toDouble();
