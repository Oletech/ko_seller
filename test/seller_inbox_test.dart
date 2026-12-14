import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_core_platform_interface/test.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:kariakoonline_seller/model/app_notification.dart';
import 'package:kariakoonline_seller/model/seller_conversation.dart';
import 'package:kariakoonline_seller/provider/chat_inbox_provider.dart';
import 'package:kariakoonline_seller/provider/notification_provider.dart';
import 'package:kariakoonline_seller/model/seller_profile.dart';
import 'package:kariakoonline_seller/screen/home.dart';
import 'package:kariakoonline_seller/screen/messages_screen.dart';
import 'package:kariakoonline_seller/services/order_chat_service.dart';
import 'package:kariakoonline_seller/screen/notifications_screen.dart';
import 'package:kariakoonline_seller/services/local_storage_service.dart';
import 'package:kariakoonline_seller/services/push_notification_service.dart';

class _QuietPush extends PushNotificationService {
  @override
  Future<void> initialize({
    required AppNotificationHandler onNotification,
    AppNotificationHandler? onNotificationOpened,
  }) async {}
}

final _now = DateTime(2026, 12, 14, 15, 0);

AppNotification _n(
  String id, {
  String title = 'Update',
  String message = '',
  String type = 'order',
  String action = '',
  String orderId = '',
  String orderNumber = '',
  String conversationId = '',
  DateTime? at,
  bool read = false,
}) =>
    AppNotification(
      id: id,
      type: NotificationTypeParser.fromString(type),
      title: title,
      message: message,
      createdAt: at ?? _now.subtract(const Duration(minutes: 5)),
      action: action,
      orderId: orderId,
      orderNumber: orderNumber,
      conversationId: conversationId,
      read: read,
    );

Future<NotificationProvider> _notifications(List<AppNotification> list) async {
  SharedPreferences.setMockInitialValues({});
  final storage = LocalStorageService(await SharedPreferences.getInstance());
  await storage.saveNotifications(list);
  return NotificationProvider(storage: storage, pushNotificationService: _QuietPush());
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setupFirebaseCoreMocks();
  setUpAll(() async => Firebase.initializeApp());

  group('notification kinds', () {
    test('chat pushes are messages', () {
      expect(notificationCategory(_n('a', type: 'chat', action: 'new_message')),
          NotificationCategory.message);
    });
    test('order pushes are sorted by what happened', () {
      expect(notificationCategory(_n('a', action: 'payment_submitted')),
          NotificationCategory.payment);
      expect(notificationCategory(_n('a', action: 'problem_reported')),
          NotificationCategory.problem);
      expect(notificationCategory(_n('a', action: 'order_reviewed')),
          NotificationCategory.review);
      expect(notificationCategory(_n('a', action: 'order_placed')),
          NotificationCategory.order);
    });
    test('days read Today, Yesterday, then the date', () {
      expect(notificationDayLabel(_now, _now), 'Today');
      expect(notificationDayLabel(_now.subtract(const Duration(days: 1)), _now),
          'Yesterday');
      expect(notificationDayLabel(DateTime(2026, 12, 1), _now), 'Tue, 1 Dec');
    });
  });

  test('sample notifications from old versions are dropped', () async {
    final provider = await _notifications([
      _n('order-intro', title: 'New order ready for confirmation'),
      _n('real', title: 'New order #12'),
    ]);
    expect(provider.notifications.map((n) => n.id), ['real']);
  });

  testWidgets('notifications screen groups, filters and marks read',
      (tester) async {
    final provider = await _notifications([
      _n('1', title: 'New order', message: 'Asha ordered 2 items.',
          action: 'order_placed', orderId: 'A1', orderNumber: '970397'),
      _n('2', title: 'Asha', message: 'Is this in stock?', type: 'chat',
          action: 'new_message', conversationId: 'c1', orderNumber: '970397'),
      _n('3', title: 'Payment sent', action: 'payment_submitted',
          orderId: 'A2', at: _now.subtract(const Duration(days: 1)),
          read: true),
    ]);
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: provider,
      child: MaterialApp(home: SellerNotificationsScreen(now: () => _now)),
    ));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text('TODAY'), findsOneWidget);
    expect(find.text('YESTERDAY'), findsOneWidget);
    expect(find.text('Is this in stock?'), findsOneWidget);
    expect(find.text('Order #970397'), findsNWidgets(2));
    expect(find.text('Reply'), findsOneWidget);

    await tester.tap(find.text('Messages'));
    await tester.pump();
    expect(find.text('New order'), findsNothing);
    expect(find.text('Is this in stock?'), findsOneWidget);

    await tester.tap(find.text('Mark all read'));
    await tester.pump();
    expect(provider.unreadCount, 0);
    expect(find.text('Mark all read'), findsNothing);
  });

  testWidgets('no notifications: a calm empty state', (tester) async {
    final provider = await _notifications([]);
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: provider,
      child: MaterialApp(home: SellerNotificationsScreen(now: () => _now)),
    ));
    await tester.pump();
    expect(find.text("You're all caught up"), findsOneWidget);
  });

  group('buyer chats', () {
    test('read from the conversation document', () {
      final c = SellerConversation.fromMap('c1', {
        'orderDocumentId': 'doc1',
        'orderNumber': '970397',
        'buyerName': 'Asha',
        'lastMessage': 'Is this in stock?',
        'lastMessageSenderRole': 'buyer',
        'sellerUnreadCount': 2,
        'lastMessageAt': Timestamp.fromDate(_now),
        'orderSummary': {
          'items': [
            {'name': 'Spika'},
            {'name': 'Cable'},
          ],
        },
      });
      expect(c.unread, 2);
      expect(c.lastMessageFromBuyer, isTrue);
      expect(c.productName, 'Spika +1 more');
    });

    test('the inbox counts unread per order and in all', () async {
      final controller = StreamController<List<SellerConversation>>();
      final inbox = ChatInboxProvider(watch: () => controller.stream);
      inbox.bindSeller(SellerProfile.empty('+255700000000').copyWith(id: 'seller1'));
      controller.add([
        SellerConversation.fromMap('c1', {
          'orderDocumentId': 'doc1', 'lastMessage': 'hi',
          'sellerUnreadCount': 2,
        }),
        SellerConversation.fromMap('c2', {
          'orderDocumentId': 'doc2', 'lastMessage': 'ok',
          'sellerUnreadCount': 1,
        }),
      ]);
      await Future<void>.delayed(Duration.zero);
      expect(inbox.unreadTotal, 3);
      expect(inbox.unreadForOrder('doc1'), 2);
      expect(inbox.unreadForOrder('nope'), 0);
      await controller.close();
    });

    test('an order finds the thread the buyer wrote in', () async {
      final controller = StreamController<List<SellerConversation>>();
      final inbox = ChatInboxProvider(watch: () => controller.stream);
      inbox.bindSeller(SellerProfile.empty('+255700000000').copyWith(id: 'seller1'));
      controller.add([
        SellerConversation.fromMap('doc1__sellerDocId__buyer1', {
          'orderDocumentId': 'doc1', 'buyerId': 'buyer1',
          'sellerId': 'sellerDocId', 'lastMessage': 'Is this in stock?',
        }),
      ]);
      await Future<void>.delayed(Duration.zero);
      final chat = inbox.conversationForOrder('doc1', buyerId: 'buyer1');
      // Not the id the seller app would build from its own seller id.
      expect(chat?.id, 'doc1__sellerDocId__buyer1');
      expect(inbox.conversationForOrder('doc1', buyerId: 'other'), isNull);
      await controller.close();
    });

    test('a chat whose order is not loaded still opens with its details', () {
      final order = chatStandInOrder(SellerConversation.fromMap('c9', {
        'orderDocumentId': 'doc9', 'orderNumber': '970397',
        'buyerId': 'buyer1', 'buyerName': 'Asha', 'sellerId': 'sellerDocId',
        'productName': 'Spika',
      }));
      expect(order.orderDocumentId, 'doc9');
      expect(order.orderNumber, '970397');
      expect(order.buyer.userId, 'buyer1');
      expect(order.product.sellerId, 'sellerDocId');
      expect(order.product.title, 'Spika');
      // Built the seller's way, the id would match the buyer's thread.
      expect(
        OrderChatService(firestore: null).buildConversationId(
          orderDocumentId: order.orderDocumentId,
          sellerId: order.product.sellerId,
          buyerId: order.buyer.userId,
        ),
        'doc9__sellerDocId__buyer1',
      );
    });

    testWidgets('messages list: unread first, with order and preview',
        (tester) async {
      final controller = StreamController<List<SellerConversation>>();
      final inbox = ChatInboxProvider(watch: () => controller.stream);
      inbox.bindSeller(SellerProfile.empty('+255700000000').copyWith(id: 'seller1'));
      await tester.pumpWidget(ChangeNotifierProvider.value(
        value: inbox,
        child: MaterialApp(home: SellerMessagesScreen(now: () => _now)),
      ));
      controller.add([
        SellerConversation.fromMap('c1', {
          'orderDocumentId': 'doc1', 'orderNumber': '111',
          'buyerName': 'Juma', 'lastMessage': 'Thanks!',
          'lastMessageSenderRole': 'seller',
          'lastMessageAt': Timestamp.fromDate(_now),
        }),
        SellerConversation.fromMap('c2', {
          'orderDocumentId': 'doc2', 'orderNumber': '970397',
          'buyerName': 'Asha', 'lastMessage': 'Is this in stock?',
          'lastMessageSenderRole': 'buyer', 'sellerUnreadCount': 2,
          'lastMessageAt':
              Timestamp.fromDate(_now.subtract(const Duration(hours: 3))),
        }),
      ]);
      await tester.pump();
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text('Is this in stock?'), findsOneWidget);
      expect(find.text('You: Thanks!'), findsOneWidget);
      expect(find.text('Order #970397'), findsOneWidget);
      expect(find.text('2'), findsOneWidget);
      // Asha has unread messages, so her chat is on top.
      expect(
        tester.getTopLeft(find.text('Asha')).dy,
        lessThan(tester.getTopLeft(find.text('Juma')).dy),
      );
      await tester.tap(find.textContaining('Unread'));
      await tester.pump();
      expect(find.text('Juma'), findsNothing);
      await controller.close();
    });
  });

  testWidgets('header icons show their unread counts', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Row(children: [
          HeaderIconBadge(
            icon: Icons.chat_bubble_outline_rounded,
            count: 3,
            tooltip: 'Messages',
            onPressed: () {},
          ),
          HeaderIconBadge(
            icon: Icons.notifications_none_rounded,
            count: 0,
            tooltip: 'Notifications',
            onPressed: () {},
          ),
        ]),
      ),
    ));
    expect(find.text('3'), findsOneWidget);
    expect(find.byTooltip('Messages, 3 unread'), findsOneWidget);
  });
}
