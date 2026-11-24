/// The customer's photo of the item, from `package_photos` on a delivery
/// (available-requests rows and GET /driver/services/delivery/{id}).
///
/// The server only sends these to the driver being offered the job or the one
/// assigned to it. [url] is a signed link that expires after about ten
/// minutes; it changes on every poll, so images are cached by [id] instead.
class PackagePhoto {
  const PackagePhoto({required this.id, required this.url});

  final int id;
  final String url;

  /// Stable cache key: the URL's signature changes every poll.
  String get cacheKey => 'package-photo-$id';

  /// Parses `delivery['package_photos']`. Anything malformed is skipped
  /// rather than thrown, so an odd payload never breaks the offer card.
  static List<PackagePhoto> fromDelivery(Map<String, dynamic>? delivery) {
    final raw = delivery?['package_photos'];
    if (raw is! List) return const [];

    final photos = <PackagePhoto>[];
    for (final item in raw) {
      if (item is! Map) continue;
      final id = item['id'] is int
          ? item['id'] as int
          : int.tryParse(item['id']?.toString() ?? '');
      final url = item['url']?.toString().trim() ?? '';
      final uri = Uri.tryParse(url);
      if (id == null || uri == null || !uri.hasScheme || !uri.isAbsolute) {
        continue;
      }
      photos.add(PackagePhoto(id: id, url: url));
    }
    return photos;
  }
}
