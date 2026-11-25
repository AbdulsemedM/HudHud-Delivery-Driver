import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:hudhud_delivery_driver/features/chat/data/models/chat_attachment_model.dart';
import 'package:hudhud_delivery_driver/features/chat/data/models/chat_message_model.dart';
import 'package:intl/intl.dart';

class MessageBubble extends StatelessWidget {
  const MessageBubble({
    super.key,
    required this.message,
  });

  final ChatMessage message;

  @override
  Widget build(BuildContext context) {
    final isMine = message.isMine;
    final time = message.createdAt != null
        ? DateFormat('HH:mm').format(message.createdAt!.toLocal())
        : '';

    return Align(
      alignment: isMine ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * 0.75,
        ),
        child: Column(
          crossAxisAlignment:
              isMine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          children: [
            if (!isMine && message.senderName != null)
              Padding(
                padding: const EdgeInsets.only(left: 4, bottom: 4),
                child: Text(
                  message.senderName!,
                  style: TextStyle(
                    fontSize: 12,
                    color: Colors.grey.shade600,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            if (message.attachments.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: _Attachments(
                  attachments: message.attachments,
                  isMine: isMine,
                  pending: message.isPending && message.text.trim().isEmpty,
                ),
              ),
            // A message can be files only - the API validates `message` as
            // required_without:attachments - and an empty bubble under a
            // photo reads as a failed send.
            if (message.text.trim().isNotEmpty)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: isMine
                    ? Colors.deepOrange.shade600
                    : Colors.grey.shade200,
                borderRadius: BorderRadius.only(
                  topLeft: const Radius.circular(16),
                  topRight: const Radius.circular(16),
                  bottomLeft: Radius.circular(isMine ? 16 : 4),
                  bottomRight: Radius.circular(isMine ? 4 : 16),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Flexible(
                    child: Text(
                      message.text,
                      style: TextStyle(
                        fontSize: 15,
                        color: isMine ? Colors.white : Colors.black87,
                        height: 1.3,
                      ),
                    ),
                  ),
                  if (message.isPending) ...[
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 12,
                      height: 12,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: isMine ? Colors.white70 : Colors.orange,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (time.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4, left: 4, right: 4),
                child: Text(
                  time,
                  style: TextStyle(fontSize: 11, color: Colors.grey.shade500),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Photos drawn, everything else named.
///
/// An image is the point of sending it, so it is shown rather than listed.
/// Anything we cannot classify gets a row with its name: a file reduced to a
/// grey box is the fault this whole change is about, and guessing is not
/// better than naming.
class _Attachments extends StatelessWidget {
  const _Attachments({
    required this.attachments,
    required this.isMine,
    this.pending = false,
  });

  final List<ChatAttachment> attachments;
  final bool isMine;
  final bool pending;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment:
          isMine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
      children: [
        for (final attachment in attachments)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: attachment.isImage
                ? _Photo(attachment: attachment)
                : _FileRow(attachment: attachment, isMine: isMine),
          ),
        // A files-only message has no text bubble to carry the pending mark,
        // and a photo that sits there with nothing moving reads as a send
        // that failed.
        if (pending)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: SizedBox(
              width: 12,
              height: 12,
              child: CircularProgressIndicator(
                strokeWidth: 1.5,
                color: Colors.grey.shade500,
              ),
            ),
          ),
      ],
    );
  }
}

class _Photo extends StatelessWidget {
  const _Photo({required this.attachment});

  final ChatAttachment attachment;

  /// A photo still uploading is a file on this phone, not a URL. Handing a
  /// local path to Image.network makes the courier's OWN photo render as
  /// "photo unavailable" the moment they send it - the same blank-bubble
  /// confusion this change exists to remove, inflicted by the fix.
  bool get _isLocal => !attachment.url.startsWith('http');

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => _PhotoViewer(attachment: attachment),
          ),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 220, minWidth: 120),
          child: _isLocal
              ? Image.file(File(attachment.url), fit: BoxFit.cover)
              : Image.network(
            attachment.url,
            fit: BoxFit.cover,
            loadingBuilder: (context, child, progress) {
              if (progress == null) return child;
              return Container(
                width: 160,
                height: 160,
                color: Colors.grey.shade200,
                alignment: Alignment.center,
                child: const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              );
            },
            // A photo that will not load must SAY so. Falling back to
            // nothing would put us back where we started: a message whose
            // contents are invisible and unexplained.
            errorBuilder: (context, _, __) => Container(
              width: 160,
              padding: const EdgeInsets.all(14),
              color: Colors.grey.shade200,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.broken_image_outlined,
                      color: Colors.grey.shade600),
                  const SizedBox(height: 6),
                  Text(
                    'chat.photo_unavailable'.tr(),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12,
                      color: Colors.grey.shade700,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FileRow extends StatelessWidget {
  const _FileRow({required this.attachment, required this.isMine});

  final ChatAttachment attachment;
  final bool isMine;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: isMine ? Colors.deepOrange.shade600 : Colors.grey.shade200,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.attach_file_rounded,
            size: 18,
            color: isMine ? Colors.white : Colors.black87,
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              attachment.displayName,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 14,
                color: isMine ? Colors.white : Colors.black87,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Full screen, because a courier checks a gate number off a photo and the
/// thumbnail is too small to read one.
class _PhotoViewer extends StatelessWidget {
  const _PhotoViewer({required this.attachment});

  final ChatAttachment attachment;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        elevation: 0,
      ),
      body: Center(
        child: InteractiveViewer(
          minScale: 1,
          maxScale: 5,
          child: Image.network(
            attachment.url,
            fit: BoxFit.contain,
            errorBuilder: (context, _, __) => Text(
              'chat.photo_unavailable'.tr(),
              style: const TextStyle(color: Colors.white70),
            ),
          ),
        ),
      ),
    );
  }
}
