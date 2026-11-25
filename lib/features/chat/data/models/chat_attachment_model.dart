/// A file on a chat message: a photo of the gate, the parcel at the door.
///
/// THE REASON THIS EXISTS. The API has accepted attachments on delivery
/// conversations all along — images, video, audio and documents, up to ten per
/// message — and the customer app has sent and shown them all along. This app
/// parsed only `message` and drew it with `Text(...)`.
///
/// So a customer photographing their gate sent it into a grey rectangle. The
/// API returned 200, the message arrived, the bubble rendered, and it was
/// EMPTY, because an image message carries no text: the server validates
/// `message` as `required_without:attachments`. Nothing anywhere said a file
/// had been dropped — the oldest fault in this codebase, in a new place.
class ChatAttachment {
  const ChatAttachment({
    required this.url,
    this.name,
    this.mimeType,
    this.sizeBytes,
  });

  final String url;
  final String? name;
  final String? mimeType;
  final int? sizeBytes;

  /// Worth drawing rather than listing.
  ///
  /// Reads the MIME type first and falls back to the extension, because the
  /// API stores what the uploader sent and an older row may carry neither a
  /// type nor a recognisable name. A file we cannot classify is shown as a
  /// file, never silently skipped.
  bool get isImage {
    final mime = mimeType?.toLowerCase();
    if (mime != null && mime.startsWith('image/')) return true;

    final target = (name ?? url).toLowerCase().split('?').first;
    for (final ext in const ['.jpg', '.jpeg', '.png', '.gif', '.webp', '.heic']) {
      if (target.endsWith(ext)) return true;
    }
    return false;
  }

  /// Something to put under a file icon. Never empty: a nameless attachment
  /// still has to be tappable and describable.
  String get displayName {
    final candidate = name?.trim();
    if (candidate != null && candidate.isNotEmpty) return candidate;

    // No lastOrNull: that is an IterableExtension from package:collection,
    // which this app does not depend on directly.
    final path = Uri.tryParse(url)?.path ?? url;
    final segments = path.split('/').where((s) => s.isNotEmpty).toList();
    if (segments.isNotEmpty) return segments.last;

    return 'Attachment';
  }

  static ChatAttachment? fromJson(dynamic value) {
    if (value is String) {
      return value.trim().isEmpty ? null : ChatAttachment(url: value.trim());
    }
    if (value is! Map) return null;

    final map = Map<String, dynamic>.from(value);
    // The API has written this under several names across its life; a URL we
    // cannot find means a file we cannot show, so try all of them.
    for (final key in ['url', 'file_url', 'path', 'full_url', 'link']) {
      final raw = map[key]?.toString().trim();
      if (raw != null && raw.isNotEmpty) {
        return ChatAttachment(
          url: raw,
          name: map['name']?.toString() ?? map['file_name']?.toString(),
          mimeType: map['mime_type']?.toString() ?? map['type']?.toString(),
          sizeBytes: int.tryParse('${map['size'] ?? map['size_bytes'] ?? ''}'),
        );
      }
    }
    return null;
  }

  static List<ChatAttachment> listFrom(dynamic value) {
    if (value is! List) return const [];
    final out = <ChatAttachment>[];
    for (final item in value) {
      final parsed = fromJson(item);
      if (parsed != null) out.add(parsed);
    }
    return out;
  }
}
