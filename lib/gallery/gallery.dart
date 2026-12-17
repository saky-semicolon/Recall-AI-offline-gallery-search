import 'dart:io';

import 'package:photo_manager/photo_manager.dart';
import 'package:recall_media/recall_media.dart';

import '../search/search_query.dart';

/// How much of the gallery the user lets the app see.
enum GalleryAccess { none, selected, full }

/// A photo in the system gallery, before indexing.
class GalleryPhoto {
  const GalleryPhoto({
    required this.id,
    required this.modifiedAt,
    required this.takenAt,
    required this.width,
    required this.height,
    required this.name,
    required this.album,
    required this.isScreenshot,
  });

  final String id;

  /// Seconds since the epoch.
  final int modifiedAt;
  final DateTime takenAt;
  final int width;
  final int height;
  final String name;
  final String album;
  final bool isScreenshot;
}

/// Read-only access to the system gallery.
abstract interface class Gallery {
  /// The current access level, without prompting.
  Future<GalleryAccess> access();

  /// Every visible photo, newest first.
  Future<List<GalleryPhoto>> photos();

  Future<bool> exists(String id);

  /// Where a photo was taken, if the file says so and access allows it.
  Future<({double latitude, double longitude})?> location(String id);
}

/// [Gallery] on top of MediaStore and PhotoKit.
class DeviceGallery implements Gallery {
  const DeviceGallery();

  static const _permission = PermissionRequestOption(
    androidPermission: AndroidPermission(
      type: RequestType.image,
      mediaLocation: true,
    ),
  );
  static const _pageSize = 500;

  static GalleryAccess _accessFrom(PermissionState state) => switch (state) {
    PermissionState.authorized => GalleryAccess.full,
    PermissionState.limited => GalleryAccess.selected,
    _ => GalleryAccess.none,
  };

  @override
  Future<GalleryAccess> access() async => Platform.isAndroid
      // PhotoManager cannot answer this without an activity, so not in the
      // background worker.
      ? GalleryAccess.values.byName(await RecallMedia.access())
      : _accessFrom(await PhotoManager.getPermissionState(requestOption: _permission));

  /// Shows the system permission prompt if it may still be shown.
  Future<GalleryAccess> requestAccess() async {
    await PhotoManager.requestPermissionExtend(requestOption: _permission);
    return access();
  }

  @override
  Future<List<GalleryPhoto>> photos() async {
    final filter = FilterOptionGroup(
      imageOption: const FilterOption(
        needTitle: true,
        sizeConstraint: SizeConstraint(ignoreSize: true),
      ),
      orders: const [OrderOption(type: OrderOptionType.createDate)],
    );
    final seen = <String>{};
    final result = <GalleryPhoto>[];
    for (var start = 0; ; start += _pageSize) {
      final page = await PhotoManager.getAssetListRange(
        start: start,
        end: start + _pageSize,
        type: RequestType.image,
        filterOption: filter,
      );
      for (final asset in page) {
        if (seen.add(asset.id)) result.add(_convert(asset));
      }
      if (page.length < _pageSize) return result;
    }
  }

  static final _screenshotName = RegExp(
    r'screen[ _-]?(?:shots?|cap)|bildschirmfoto|captura[ _-]de|capture[ _-]d',
    caseSensitive: false,
  );

  static GalleryPhoto _convert(AssetEntity asset) {
    final path = asset.relativePath ?? '';
    final name = asset.title ?? '';
    final folders = path.split('/').where((s) => s.isNotEmpty);
    // PHAssetMediaSubtype.photoScreenshot
    final appleScreenshot = Platform.isIOS && asset.subtype & 4 != 0;
    return GalleryPhoto(
      id: asset.id,
      modifiedAt: asset.modifiedDateSecond ?? 0,
      takenAt: asset.createDateTime,
      width: asset.orientatedWidth,
      height: asset.orientatedHeight,
      name: name,
      album: folders.isEmpty ? '' : folders.last,
      isScreenshot:
          appleScreenshot ||
          _screenshotName.hasMatch(path) ||
          _screenshotName.hasMatch(name),
    );
  }

  @override
  Future<bool> exists(String id) => _entity(id).exists;

  @override
  Future<({double latitude, double longitude})?> location(String id) async {
    final position = await _entity(id).latlngAsync();
    if (position == null) return null;
    return (latitude: position.latitude, longitude: position.longitude);
  }

  static AssetEntity _entity(String id) =>
      AssetEntity(id: id, typeInt: AssetType.image.index, width: 0, height: 0);
}

PhotoKind kindOf({required bool isScreenshot, required bool looksLikeDocument}) =>
    isScreenshot
    ? PhotoKind.screenshot
    : looksLikeDocument
    ? PhotoKind.document
    : PhotoKind.photo;
