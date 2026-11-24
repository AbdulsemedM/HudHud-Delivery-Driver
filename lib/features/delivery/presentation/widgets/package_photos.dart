import 'package:cached_network_image/cached_network_image.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:hudhud_delivery_driver/core/models/package_photo.dart';

/// Thumbnails of the customer's photo of the item, so the rider can judge
/// size and fragility before accepting. Renders nothing when there are none,
/// so callers can drop it in unconditionally.
class PackagePhotoStrip extends StatelessWidget {
  const PackagePhotoStrip({
    super.key,
    required this.photos,
    this.size = 64,
    this.showTitle = false,
  });

  /// Reads `package_photos` straight off a delivery map.
  factory PackagePhotoStrip.fromDelivery(
    Map<String, dynamic>? delivery, {
    Key? key,
    double size = 64,
    bool showTitle = false,
  }) {
    return PackagePhotoStrip(
      key: key,
      photos: PackagePhoto.fromDelivery(delivery),
      size: size,
      showTitle: showTitle,
    );
  }

  final List<PackagePhoto> photos;
  final double size;
  final bool showTitle;

  @override
  Widget build(BuildContext context) {
    if (photos.isEmpty) return const SizedBox.shrink();

    final strip = SizedBox(
      height: size,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: photos.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final photo = photos[index];
          return Semantics(
            button: true,
            label: 'package_photo.title'.tr(),
            child: GestureDetector(
              onTap: () => PackagePhotoViewer.open(context, photos, index),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: SizedBox(
                  width: size,
                  height: size,
                  child: _PackagePhotoImage(photo: photo, fit: BoxFit.cover),
                ),
              ),
            ),
          );
        },
      ),
    );

    if (!showTitle) return strip;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Icon(Icons.photo_camera_outlined,
                size: 16, color: Colors.orange.shade700),
            const SizedBox(width: 6),
            Text(
              'package_photo.title'.tr(),
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'package_photo.tap_to_enlarge'.tr(),
                style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        strip,
      ],
    );
  }
}

/// Full-screen, swipeable, pinch-to-zoom view of the package photos.
class PackagePhotoViewer extends StatefulWidget {
  const PackagePhotoViewer({
    super.key,
    required this.photos,
    this.initialIndex = 0,
  });

  final List<PackagePhoto> photos;
  final int initialIndex;

  static Future<void> open(
    BuildContext context,
    List<PackagePhoto> photos,
    int index,
  ) {
    return Navigator.of(context).push(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => PackagePhotoViewer(photos: photos, initialIndex: index),
      ),
    );
  }

  @override
  State<PackagePhotoViewer> createState() => _PackagePhotoViewerState();
}

class _PackagePhotoViewerState extends State<PackagePhotoViewer> {
  late final PageController _controller =
      PageController(initialPage: widget.initialIndex);
  late int _index = widget.initialIndex;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final count = widget.photos.length;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(
          count > 1
              ? '${'package_photo.title'.tr()} (${_index + 1}/$count)'
              : 'package_photo.title'.tr(),
        ),
      ),
      body: PageView.builder(
        controller: _controller,
        itemCount: count,
        onPageChanged: (i) => setState(() => _index = i),
        itemBuilder: (context, i) => InteractiveViewer(
          minScale: 1,
          maxScale: 4,
          child: Center(
            child: _PackagePhotoImage(
              photo: widget.photos[i],
              fit: BoxFit.contain,
              dark: true,
            ),
          ),
        ),
      ),
    );
  }
}

class _PackagePhotoImage extends StatelessWidget {
  const _PackagePhotoImage({
    required this.photo,
    required this.fit,
    this.dark = false,
  });

  final PackagePhoto photo;
  final BoxFit fit;
  final bool dark;

  @override
  Widget build(BuildContext context) {
    final background = dark ? Colors.black : Colors.grey.shade200;
    final foreground = dark ? Colors.white54 : Colors.grey.shade500;

    return CachedNetworkImage(
      imageUrl: photo.url,
      cacheKey: photo.cacheKey,
      fit: fit,
      placeholder: (_, __) => ColoredBox(
        color: background,
        child: Center(
          child: SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2, color: foreground),
          ),
        ),
      ),
      // An expired signed link (403) or no connection: say so quietly rather
      // than breaking the card. The next poll brings a fresh link.
      errorWidget: (_, __, ___) => ColoredBox(
        color: background,
        child: Center(
          child: Tooltip(
            message: 'package_photo.unavailable'.tr(),
            child: Icon(Icons.broken_image_outlined, color: foreground),
          ),
        ),
      ),
    );
  }
}
