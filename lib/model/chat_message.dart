import 'package:cloud_firestore/cloud_firestore.dart';

/// One message in an order chat. Text messages carry `text`; photo messages
/// (sent through the `sendChatImage` callable) carry `type: 'image'`,
/// `imageUrl` and an optional `caption`, with `text` holding the caption or a
/// "📷 Photo" placeholder for older app versions.
class ChatMessage {
  const ChatMessage({
    required this.id,
    required this.senderId,
    required this.senderRole,
    required this.senderDisplayName,
    required this.text,
    required this.createdAt,
    this.type = 'text',
    this.imageUrl = '',
    this.caption = '',
  });

  final String id;
  final String senderId;
  final String senderRole;
  final String senderDisplayName;
  final String text;
  final DateTime? createdAt;
  final String type;
  final String imageUrl;
  final String caption;

  bool get isSellerMessage => senderRole == 'seller';

  bool get isImage => imageUrl.trim().isNotEmpty;

  /// What to print under a photo, or as the message itself.
  String get displayText => isImage ? caption : text;

  /// Worth showing: has words or a picture.
  bool get hasContent => text.trim().isNotEmpty || isImage;

  factory ChatMessage.fromMap(String id, Map<String, dynamic> data) {
    final rawCreatedAt = data['createdAt'];
    return ChatMessage(
      id: id,
      senderId: '${data['senderId'] ?? ''}',
      senderRole: '${data['senderRole'] ?? ''}',
      senderDisplayName: '${data['senderDisplayName'] ?? ''}',
      text: '${data['text'] ?? data['message'] ?? ''}',
      type: '${data['type'] ?? 'text'}',
      imageUrl: '${data['imageUrl'] ?? ''}'.trim(),
      caption: '${data['caption'] ?? ''}'.trim(),
      createdAt: rawCreatedAt is Timestamp
          ? rawCreatedAt.toDate()
          : rawCreatedAt is DateTime
              ? rawCreatedAt
              : null,
    );
  }

  factory ChatMessage.fromFirestore(
    QueryDocumentSnapshot<Map<String, dynamic>> doc,
  ) =>
      ChatMessage.fromMap(doc.id, doc.data());
}
