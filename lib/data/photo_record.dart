import '../ml/embedding.dart';
import '../search/search_query.dart';

/// Where a photo was taken, at city precision.
class Place {
  const Place({required this.city, required this.region, required this.country});

  final String city;
  final String region;
  final String country;

  /// "Lyon, Auvergne-Rhône-Alpes, France", without empty or repeated parts.
  String get label => <String>{
    for (final part in [city, region, country])
      if (part.isNotEmpty) part,
  }.join(', ');
}

/// Everything the index stores about one photo. The photo itself is never
/// copied; [assetId] points at the original in the system gallery.
class PhotoRecord {
  const PhotoRecord({
    required this.assetId,
    required this.modifiedAt,
    required this.takenAt,
    required this.width,
    required this.height,
    required this.name,
    required this.album,
    required this.kind,
    required this.text,
    required this.embedding,
    this.latitude,
    this.longitude,
    this.place,
  });

  final String assetId;

  /// Seconds since the epoch, as the system gallery reports it.
  final int modifiedAt;
  final DateTime takenAt;
  final int width;
  final int height;
  final String name;
  final String album;
  final PhotoKind kind;

  /// Text recognised in the photo.
  final String text;
  final PackedEmbedding embedding;
  final double? latitude;
  final double? longitude;
  final Place? place;
}

/// What the viewer shows about a photo.
class PhotoDetails {
  const PhotoDetails({
    required this.takenAt,
    required this.width,
    required this.height,
    required this.name,
    required this.album,
    required this.kind,
    required this.text,
    required this.place,
  });

  final DateTime takenAt;
  final int width;
  final int height;
  final String name;
  final String album;
  final PhotoKind kind;
  final String text;
  final String place;
}
