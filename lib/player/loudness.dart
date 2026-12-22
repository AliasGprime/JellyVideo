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

/// Paramètre « Réduire les écarts de volume » : baisse en direct les scènes
/// fortes (explosions…) pour les rapprocher des dialogues.
enum VolumeRange {
  off('Désactivé', 0, 1, 0),
  light('Léger', 8, 3, 1),
  strong('Fort', 15, 8, 3);

  final String label;

  /// Agit sur les sons plus forts que la moyenne de la vidéo moins [depth]
  /// dB ; au-delà, [ratio] dB de plus n'en donnent plus qu'un.
  final double depth, ratio;

  /// Petite hausse (dB) qui compense les scènes baissées.
  final double lift;
  const VolumeRange(this.label, this.depth, this.ratio, this.lift);

  static VolumeRange of(String? name) =>
      values.where((v) => v.name == name).firstOrNull ?? off;

  /// Seuil (dB) pour une vidéo de force moyenne [lufs].
  double threshold(double lufs) => (lufs - depth).clamp(-60, 0);

  /// Hausse (dB) après la compression.
  double get makeup => depth * (1 - 1 / ratio) + lift;
}

/// Force supposée d'une vidéo pas encore mesurée.
const usualLufs = -24.0;
