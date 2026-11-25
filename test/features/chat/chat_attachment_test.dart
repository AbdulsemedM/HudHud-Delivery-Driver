import 'package:flutter_test/flutter_test.dart';
import 'package:hudhud_delivery_driver/features/chat/data/models/chat_attachment_model.dart';
import 'package:hudhud_delivery_driver/features/chat/data/models/chat_message_model.dart';

/// A customer photographed their gate and sent it to the courier. The courier
/// saw an empty grey rectangle.
///
/// The API has accepted attachments on delivery conversations all along, and
/// the customer app has sent and rendered them all along. This app parsed
/// `message` and drew it with `Text(...)`. An image message carries no text —
/// the server validates `message` as `required_without:attachments` — so the
/// bubble rendered nothing and said nothing. The photo arrived, was stored,
/// was returned, and was invisible.
void main() {
  group('a message that is a photo', () {
    /// THE ONE THAT MATTERS: before this, the parsed message was empty and
    /// indistinguishable from a blank send.
    test('is not empty just because it has no words', () {
      final message = ChatMessage.fromJson({
        'id': 1,
        'message': '',
        'type': 'image',
        'user_id': 7,
        'attachments': [
          {'url': 'https://cdn.example.com/gate.jpg', 'mime_type': 'image/jpeg'},
        ],
      }, currentUserId: 9);

      expect(message.text, '');
      expect(message.attachments, hasLength(1));
      expect(message.isEmpty, isFalse,
          reason: 'A photo with no caption is a complete message.');
      expect(message.attachments.first.isImage, isTrue);
    });

    test('reads the url under any of the names the API has used', () {
      for (final key in ['url', 'file_url', 'path', 'full_url', 'link']) {
        final parsed = ChatAttachment.fromJson({key: 'https://x/y.png'});
        expect(parsed?.url, 'https://x/y.png', reason: 'for key $key');
      }
    });

    test('accepts a bare string attachment', () {
      expect(ChatAttachment.fromJson('https://x/y.png')?.url, 'https://x/y.png');
    });

    /// An attachment with no usable url cannot be drawn OR named, so it must
    /// not become a row that does nothing when tapped.
    test('drops an attachment with nothing to point at', () {
      expect(ChatAttachment.fromJson({'name': 'no url here'}), isNull);
      expect(ChatAttachment.fromJson({'url': '   '}), isNull);
      expect(ChatAttachment.fromJson(''), isNull);
      expect(ChatAttachment.listFrom(null), isEmpty);
      expect(ChatAttachment.listFrom('not a list'), isEmpty);
    });
  });

  group('is it a picture', () {
    test('the mime type decides when there is one', () {
      expect(
        const ChatAttachment(url: 'https://x/a', mimeType: 'image/png').isImage,
        isTrue,
      );
      expect(
        const ChatAttachment(url: 'https://x/a', mimeType: 'application/pdf')
            .isImage,
        isFalse,
      );
    });

    /// Older rows carry no mime type, so the extension has to answer — and a
    /// signed URL puts a query string after it.
    test('the extension answers when it does not, query string and all', () {
      expect(const ChatAttachment(url: 'https://x/gate.JPG').isImage, isTrue);
      expect(
        const ChatAttachment(url: 'https://x/gate.png?sig=abc123').isImage,
        isTrue,
      );
      expect(const ChatAttachment(url: 'https://x/receipt.pdf').isImage, isFalse);
    });

    /// A file we cannot classify is shown as a file, never skipped. Guessing
    /// wrong draws a broken image; skipping hides the message entirely, which
    /// is the fault being fixed.
    test('an unclassifiable file is still a file, not nothing', () {
      const unknown = ChatAttachment(url: 'https://x/blob');
      expect(unknown.isImage, isFalse);
      expect(unknown.displayName, 'blob');
    });
  });

  group('naming a file', () {
    test('prefers the name the API gave', () {
      expect(
        const ChatAttachment(url: 'https://x/abc123', name: 'waybill.pdf')
            .displayName,
        'waybill.pdf',
      );
    });

    test('falls back to the last path segment', () {
      expect(
        const ChatAttachment(url: 'https://x/files/waybill.pdf').displayName,
        'waybill.pdf',
      );
    });

    /// Never empty: a nameless attachment still has to be tappable and
    /// describable, or it is a blank row — the same bug one level down.
    test('is never empty', () {
      expect(const ChatAttachment(url: 'https://x/').displayName, isNotEmpty);
      expect(const ChatAttachment(url: '  ', name: '  ').displayName,
          isNotEmpty);
    });
  });
}
