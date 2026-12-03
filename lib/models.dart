/// Un élément de la bibliothèque Jellyfin : film, série, saison, épisode ou
/// collection.
class VItem {
  final String id;
  final String name;

  /// Movie, Series, Season, Episode, BoxSet…
  final String type;
  final String? overview;
  final int? productionYear;
  final String? officialRating;
  final double? communityRating;
  final List<String> genres;
  final Duration? runTime;

  /// Épisode : numéro, saison et série.
  final int? indexNumber;
  final int? parentIndexNumber;
  final String? seriesId;
  final String? seriesName;
  final String? seasonId;
  final String? seasonName;

  /// Images disponibles sur l'élément lui-même.
  final bool hasPrimary;
  final bool hasThumb;
  final bool hasBackdrop;

  /// Images empruntées à la série (épisodes et saisons sans image propre).
  final String? seriesPrimaryTag;
  final String? seriesThumbTag;
  final String? parentBackdropItemId;
  final String? parentThumbItemId;

  /// État de visionnage pour le compte connecté.
  final bool played;
  final Duration resumePosition;
  final double? playedPercentage;
  final int? unplayedItemCount;
  final bool isFavorite;

  /// Série : nombre d'éléments (saisons, épisodes) ; collection : films.
  final int? childCount;
  final String? status;
  final int? endYear;

  const VItem({
    required this.id,
    required this.name,
    required this.type,
    this.overview,
    this.productionYear,
    this.officialRating,
    this.communityRating,
    this.genres = const [],
    this.runTime,
    this.indexNumber,
    this.parentIndexNumber,
    this.seriesId,
    this.seriesName,
    this.seasonId,
    this.seasonName,
    this.hasPrimary = false,
    this.hasThumb = false,
    this.hasBackdrop = false,
    this.seriesPrimaryTag,
    this.seriesThumbTag,
    this.parentBackdropItemId,
    this.parentThumbItemId,
    this.played = false,
    this.resumePosition = Duration.zero,
    this.playedPercentage,
    this.unplayedItemCount,
    this.isFavorite = false,
    this.childCount,
    this.status,
    this.endYear,
  });

  static Duration? _ticks(Object? t) =>
      t is int ? Duration(microseconds: t ~/ 10) : null;

  factory VItem.fromJson(Map<String, dynamic> j) {
    final tags = j['ImageTags'];
    final backdrops = j['BackdropImageTags'];
    final ud = (j['UserData'] as Map<String, dynamic>?) ?? const {};
    final end = j['EndDate'] as String?;
    return VItem(
      id: j['Id'] as String,
      name: (j['Name'] as String?) ?? 'Sans titre',
      type: (j['Type'] as String?) ?? '',
      overview: j['Overview'] as String?,
      productionYear: j['ProductionYear'] as int?,
      officialRating: j['OfficialRating'] as String?,
      communityRating: (j['CommunityRating'] as num?)?.toDouble(),
      genres: ((j['Genres'] as List?) ?? const []).cast<String>(),
      runTime: _ticks(j['RunTimeTicks']),
      indexNumber: j['IndexNumber'] as int?,
      parentIndexNumber: j['ParentIndexNumber'] as int?,
      seriesId: j['SeriesId'] as String?,
      seriesName: j['SeriesName'] as String?,
      seasonId: j['SeasonId'] as String?,
      seasonName: j['SeasonName'] as String?,
      hasPrimary: tags is Map && tags.containsKey('Primary'),
      hasThumb: tags is Map && tags.containsKey('Thumb'),
      hasBackdrop: backdrops is List && backdrops.isNotEmpty,
      seriesPrimaryTag: j['SeriesPrimaryImageTag'] as String?,
      seriesThumbTag: j['SeriesThumbImageTag'] as String?,
      parentBackdropItemId: j['ParentBackdropItemId'] as String?,
      parentThumbItemId: j['ParentThumbItemId'] as String?,
      played: ud['Played'] == true,
      resumePosition: _ticks(ud['PlaybackPositionTicks']) ?? Duration.zero,
      playedPercentage: (ud['PlayedPercentage'] as num?)?.toDouble(),
      unplayedItemCount: ud['UnplayedItemCount'] as int?,
      isFavorite: ud['IsFavorite'] == true,
      childCount: (j['ChildCount'] ?? j['RecursiveItemCount']) as int?,
      status: j['Status'] as String?,
      endYear: end == null ? null : DateTime.tryParse(end)?.year,
    );
  }

  bool get isEpisode => type == 'Episode';
  bool get isSeries => type == 'Series';
  bool get isMovie => type == 'Movie';
  bool get isCollection => type == 'BoxSet';
  bool get isSeason => type == 'Season';

  /// Peut être lu directement (film, épisode, vidéo).
  bool get playable => !isSeries && !isSeason && !isCollection;

  /// Reprise possible : commencé mais pas terminé.
  bool get canResume => resumePosition > const Duration(seconds: 5);

  /// Proportion vue (0 à 1), pour la petite barre sous les vignettes.
  double? get progress {
    if (!canResume) return null;
    final p = playedPercentage;
    if (p != null) return (p / 100).clamp(0, 1);
    final r = runTime;
    if (r == null || r == Duration.zero) return null;
    return (resumePosition.inMilliseconds / r.inMilliseconds).clamp(0, 1);
  }

  /// Élément qui porte l'affiche (verticale) : l'élément ou sa série.
  String? get posterId {
    if (hasPrimary && !isEpisode) return id;
    if (seriesPrimaryTag != null && seriesId != null) return seriesId;
    if (hasPrimary) return id;
    return null;
  }

  /// « S2 · É5 » pour un épisode.
  String get episodeCode {
    final s = parentIndexNumber;
    final e = indexNumber;
    if (s == null && e == null) return '';
    return [if (s != null) 'S$s', if (e != null) 'É$e'].join(' · ');
  }

  /// Ligne courte sous le titre (année, durée…).
  String get subtitleLine {
    if (isEpisode) {
      return [
        seriesName ?? '',
        episodeCode,
      ].where((s) => s.isNotEmpty).join(' — ');
    }
    if (isSeries) {
      final y = productionYear;
      if (y == null) return '';
      if (status == 'Continuing') return '$y – en cours';
      final e = endYear;
      return e != null && e != y ? '$y – $e' : '$y';
    }
    return [
      if (productionYear != null) '${productionYear!}',
      if (runTime != null) formatRuntime(runTime!),
    ].join(' · ');
  }
}

class ItemsPage {
  final List<VItem> items;
  final int total;
  const ItemsPage(this.items, this.total);
}

/// Une piste (vidéo, audio ou sous-titres) d'un fichier vidéo.
class MediaStream {
  final int index;

  /// Video, Audio, Subtitle
  final String type;
  final String? codec;
  final String? language;
  final String? displayTitle;
  final String? title;
  final bool isDefault;
  final bool isForced;
  final bool isExternal;
  final bool isTextSubtitle;
  final String? deliveryMethod;
  final String? deliveryUrl;
  final int? channels;
  final int? width;
  final int? height;

  const MediaStream({
    required this.index,
    required this.type,
    this.codec,
    this.language,
    this.displayTitle,
    this.title,
    this.isDefault = false,
    this.isForced = false,
    this.isExternal = false,
    this.isTextSubtitle = false,
    this.deliveryMethod,
    this.deliveryUrl,
    this.channels,
    this.width,
    this.height,
  });

  factory MediaStream.fromJson(Map<String, dynamic> j) => MediaStream(
    index: j['Index'] as int,
    type: (j['Type'] as String?) ?? '',
    codec: j['Codec'] as String?,
    language: j['Language'] as String?,
    displayTitle: j['DisplayTitle'] as String?,
    title: j['Title'] as String?,
    isDefault: j['IsDefault'] == true,
    isForced: j['IsForced'] == true,
    isExternal: j['IsExternal'] == true,
    isTextSubtitle: j['IsTextSubtitleStream'] == true,
    deliveryMethod: j['DeliveryMethod'] as String?,
    deliveryUrl: j['DeliveryUrl'] as String?,
    channels: j['Channels'] as int?,
    width: j['Width'] as int?,
    height: j['Height'] as int?,
  );

  String get label {
    final t = displayTitle;
    if (t != null && t.isNotEmpty) return t;
    return [
      language ?? 'Inconnue',
      codec ?? '',
    ].where((s) => s.isNotEmpty).join(' · ');
  }
}

/// Réponse de Jellyfin à « comment lire cette vidéo ? ».
class PlaybackInfo {
  final String playSessionId;
  final String mediaSourceId;
  final List<MediaStream> streams;

  /// Lecture du fichier original (le navigateur sait le lire).
  final bool directPlay;

  /// Adresse de la conversion (HLS) quand le fichier ne peut pas être lu tel
  /// quel ; null en lecture directe.
  final String? transcodingUrl;
  final int? defaultAudioIndex;
  final int? defaultSubtitleIndex;
  final Duration? runTime;
  final int? bitrate;

  const PlaybackInfo({
    required this.playSessionId,
    required this.mediaSourceId,
    required this.streams,
    required this.directPlay,
    this.transcodingUrl,
    this.defaultAudioIndex,
    this.defaultSubtitleIndex,
    this.runTime,
    this.bitrate,
  });

  List<MediaStream> get audio =>
      streams.where((s) => s.type == 'Audio').toList();
  List<MediaStream> get subtitles =>
      streams.where((s) => s.type == 'Subtitle').toList();
  MediaStream? get video {
    for (final s in streams) {
      if (s.type == 'Video') return s;
    }
    return null;
  }
}

String formatRuntime(Duration d) {
  final h = d.inHours;
  final m = d.inMinutes % 60;
  if (h == 0) return '$m min';
  return m == 0 ? '$h h' : '$h h ${m.toString().padLeft(2, '0')}';
}

/// 1:02:03 ou 2:03.
String formatClock(Duration d) {
  if (d.isNegative) d = Duration.zero;
  final h = d.inHours;
  final m = d.inMinutes % 60;
  final s = d.inSeconds % 60;
  final ss = s.toString().padLeft(2, '0');
  if (h > 0) return '$h:${m.toString().padLeft(2, '0')}:$ss';
  return '$m:$ss';
}
