import 'dart:io';

import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:path_provider/path_provider.dart';

/// Maximum profile photo upload size (nginx default is often 1 MB).
const maxProfilePhotoBytes = 1 * 1024 * 1024;

/// Longest edge for profile photos before upload.
const maxProfilePhotoLongEdge = 1024;

/// Compresses [input] to JPEG for registration upload.
///
/// Retries at lower quality if the result still exceeds [maxProfilePhotoBytes].
/// Throws [StateError] when compression fails or the file stays too large.
Future<File> compressProfilePhoto(File input) async {
  final tempDir = await getTemporaryDirectory();
  final baseName =
      'profile_${DateTime.now().millisecondsSinceEpoch}_${input.hashCode}';

  for (final quality in [75, 60, 50]) {
    final targetPath = '${tempDir.path}/${baseName}_q$quality.jpg';
    final result = await FlutterImageCompress.compressAndGetFile(
      input.absolute.path,
      targetPath,
      quality: quality,
      minWidth: maxProfilePhotoLongEdge,
      minHeight: maxProfilePhotoLongEdge,
      format: CompressFormat.jpeg,
    );

    if (result == null) continue;

    final compressed = File(result.path);
    if (!compressed.existsSync()) continue;

    final size = compressed.lengthSync();
    if (size <= maxProfilePhotoBytes) {
      return compressed;
    }
  }

  throw StateError(
    'Photo is still too large after compression. Please choose a smaller image.',
  );
}

/// Proof photos (door, item at pickup, parcel stops) above this are
/// re-compressed. The API's front nginx refuses bodies over 1 MB with 413,
/// which riders saw as "Could not update the order" on Mark delivered.
const proofPhotoCompressAboveBytes = 700 * 1024;

/// Target for a proof photo, leaving room for the other multipart fields.
const proofPhotoTargetBytes = 900 * 1024;

/// Longest edge for proof photos: legible, not a print.
const proofPhotoLongEdge = 1280;

/// Makes a just-taken proof photo small enough to upload.
///
/// Returns [input] untouched when it is already small (the camera call is
/// bounded too, so this is usually a no-op). Never throws: if compression
/// fails, the original goes and the server's answer is shown - a rider at a
/// door must not be blocked by this helper.
Future<File> compressProofPhoto(File input) async {
  try {
    if (input.lengthSync() <= proofPhotoCompressAboveBytes) return input;

    final tempDir = await getTemporaryDirectory();
    final baseName =
        'proof_${DateTime.now().millisecondsSinceEpoch}_${input.hashCode}';
    File? smallest;

    for (final quality in [70, 55, 40]) {
      final result = await FlutterImageCompress.compressAndGetFile(
        input.absolute.path,
        '${tempDir.path}/${baseName}_q$quality.jpg',
        quality: quality,
        minWidth: proofPhotoLongEdge,
        minHeight: proofPhotoLongEdge,
        format: CompressFormat.jpeg,
      );
      if (result == null) continue;
      final compressed = File(result.path);
      if (!compressed.existsSync()) continue;
      final size = compressed.lengthSync();
      if (smallest == null || size < smallest.lengthSync()) {
        smallest = compressed;
      }
      if (size <= proofPhotoTargetBytes) return compressed;
    }
    return smallest ?? input;
  } catch (_) {
    return input;
  }
}
