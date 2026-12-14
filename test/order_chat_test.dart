import 'package:flutter_test/flutter_test.dart';
import 'package:kariakoonline_seller/model/chat_message.dart';
import 'package:kariakoonline_seller/model/order_chat_summary.dart';
import 'package:kariakoonline_seller/services/push_notification_service.dart';

void main() {
  group('chat messages', () {
    test('a photo message with no caption is kept and shows no text', () {
      final m = ChatMessage.fromMap('m1', {
        'type': 'image',
        'imageUrl': 'https://example.test/p.jpg',
        'caption': '',
        'text': '📷 Photo',
        'senderRole': 'buyer',
      });
      expect(m.isImage, isTrue);
      expect(m.hasContent, isTrue);
      expect(m.displayText, '');
    });

    test('a photo message shows its caption, a text message its text', () {
      final photo = ChatMessage.fromMap('m2', {
        'imageUrl': 'https://example.test/p.jpg',
        'caption': 'This one?',
        'text': 'This one?',
      });
      expect(photo.displayText, 'This one?');
      final text = ChatMessage.fromMap('m3', {'text': 'Hello', 'senderRole': 'seller'});
      expect(text.isImage, isFalse);
      expect(text.displayText, 'Hello');
      expect(text.isSellerMessage, isTrue);
      expect(ChatMessage.fromMap('m4', {'text': '  '}).hasContent, isFalse);
    });
  });

  group('order card', () {
    Map<String, dynamic> conversation(Map<String, dynamic> extra) => {
          'orderSummary': {
            'orderNumber': '555',
            'items': [
              {'name': 'Kitenge', 'image': 'https://img/a.jpg', 'qty': 2, 'unitPrice': 15000, 'lineTotal': 30000, 'size': 'L', 'color': 'Default'},
              {'name': 'Shoes', 'qty': 1, 'unitPrice': 15000, 'lineTotal': 15000},
            ],
            'itemCount': 3,
            'itemsTotal': 45000,
            'deliveryFee': 2000,
            'amount': 47000,
            'sellerAcceptanceStatus': 'pending',
            'fulfillmentStatus': 'pending_seller_confirmation',
            'paymentStatus': 'pay_on_delivery',
            ...extra,
          },
        };

    test('is null until the backend has written it', () {
      expect(OrderChatSummary.fromConversation(null), isNull);
      expect(OrderChatSummary.fromConversation({'orderNumber': '1'}), isNull);
    });

    test('reads items, quantities and totals', () {
      final s = OrderChatSummary.fromConversation(conversation({}))!;
      expect(s.items.length, 2);
      expect(s.items.first.qty, 2);
      expect(s.items.first.variant, 'Size L');
      expect(s.items.last.variant, '');
      expect(s.itemCount, 3);
      expect(s.amount, 47000);
      expect(s.deliveryFee, 2000);
    });

    test('says where the order stands, from the store side', () {
      String label(Map<String, dynamic> extra) =>
          OrderChatSummary.fromConversation(conversation(extra))!.status.$1;
      expect(label({}), 'Waiting for you to accept');
      expect(label({'sellerAcceptanceStatus': 'accepted'}), 'Accepted');
      expect(label({'sellerAcceptanceStatus': 'accepted', 'paymentStatus': 'payment_submitted'}), 'Payment proof sent');
      expect(label({'sellerAcceptanceStatus': 'accepted', 'fulfillmentStatus': 'in_transit'}), 'On the way');
      expect(label({'sellerAcceptanceStatus': 'expired'}), 'Expired');
      expect(label({'orderCancel': true}), 'Cancelled');
    });
  });

  test('an acceptance reminder opens the Orders tab', () {
    expect(resolveNotificationTargetTab({'action': 'accept_reminder'}), 1);
  });
}
