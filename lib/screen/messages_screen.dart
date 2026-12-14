import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../model/order_item.dart';
import '../model/seller_conversation.dart';
import '../provider/auth_provider.dart';
import '../provider/chat_inbox_provider.dart';
import '../provider/order_provider.dart';
import '../utils/style.dart';
import 'order_chat_screen.dart';

/// Opens the buyer chat about [orderDocumentId]: the thread the buyer
/// actually wrote in when there is one ([conversation], or found in the
/// inbox), else a new one built from the order. The order itself need not
/// be in the Orders list; the chat's own details stand in for it.
/// Returns false, and says why, when there is nothing to open.
bool openSellerChatForOrder(
  BuildContext context,
  String orderDocumentId, {
  SellerConversation? conversation,
}) {
  final id = orderDocumentId.trim();
  final seller = context.read<AuthProvider>().profile;
  SellerOrder? order;
  for (final candidate in context.read<OrderProvider>().orders) {
    if (candidate.orderDocumentId == id) {
      order = candidate;
      break;
    }
  }
  final chat = conversation ??
      context.read<ChatInboxProvider>().conversationForOrder(
            id,
            buyerId: order?.buyer.userId.trim() ?? '',
          );

  if (order == null && chat != null) order = chatStandInOrder(chat);
  if (seller == null ||
      order == null ||
      (chat == null && order.buyer.userId.trim().isEmpty)) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('This chat could not be opened. Pull down on Home to '
            'refresh, then try again.'),
      ),
    );
    return false;
  }
  final openOrder = order;
  Navigator.of(context).push(
    MaterialPageRoute(
      builder: (_) => SellerOrderChatScreen(
        order: openOrder,
        seller: seller,
        conversationId: chat?.id ?? '',
      ),
    ),
  );
  return true;
}

/// An order built from a chat's own details, for a chat whose order is not
/// in the Orders list (an older or cancelled order). Only what the chat
/// screen shows and sends with is filled in.
SellerOrder chatStandInOrder(SellerConversation chat) {
  final base = SellerOrder.seed(
    productTitle:
        chat.productName.isNotEmpty ? chat.productName : 'Marketplace order',
    image: '',
    buyerName: chat.buyerName,
  );
  return base.copyWith(
    orderDocumentId: chat.orderDocumentId,
    orderNumber: chat.orderNumber,
    buyer: BuyerInfo(userId: chat.buyerId, name: chat.buyerName, phone: ''),
    product: ProductSnapshot(
      productId: '',
      sellerId: chat.sellerId,
      title: base.product.title,
      price: 0,
      image: '',
    ),
  );
}

/// "Message time": the hour today, "Yesterday", the weekday this week,
/// else the date.
String conversationTimeLabel(DateTime? at, DateTime now) {
  if (at == null) return '';
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(at.year, at.month, at.day);
  final diff = today.difference(day).inDays;
  if (diff == 0) return DateFormat('HH:mm').format(at);
  if (diff == 1) return 'Yesterday';
  if (diff < 7) return DateFormat('EEE').format(at);
  return DateFormat('d MMM').format(at);
}

/// Every buyer chat, one row per order: who, which order, the last
/// message and how many are unread. Unread chats come first.
class SellerMessagesScreen extends StatefulWidget {
  const SellerMessagesScreen({super.key, this.now});

  /// Replaces the clock; for tests.
  final DateTime Function()? now;

  @override
  State<SellerMessagesScreen> createState() => _SellerMessagesScreenState();
}

class _SellerMessagesScreenState extends State<SellerMessagesScreen> {
  bool _unreadOnly = false;

  @override
  Widget build(BuildContext context) {
    final inbox = context.watch<ChatInboxProvider>();
    final now = (widget.now ?? DateTime.now)();
    final chats = inbox.active
        .where((c) => !_unreadOnly || c.unread > 0)
        .toList()
      ..sort((a, b) {
        if ((a.unread > 0) != (b.unread > 0)) return a.unread > 0 ? -1 : 1;
        return SellerConversation.byRecent(a, b);
      });
    final unreadChats = inbox.active.where((c) => c.unread > 0).length;

    Widget body;
    if (inbox.isLoading && inbox.conversations.isEmpty) {
      body = const Center(child: CircularProgressIndicator());
    } else if (inbox.failed && inbox.conversations.isEmpty) {
      body = _Message(
        icon: Icons.cloud_off_rounded,
        title: 'Messages could not load',
        text: 'Check your internet connection.',
        action: TextButton(
          onPressed: inbox.retry,
          child: const Text('Try again'),
        ),
      );
    } else if (chats.isEmpty) {
      body = _Message(
        icon: Icons.forum_outlined,
        title: _unreadOnly ? 'No unread messages' : 'No messages yet',
        text: _unreadOnly
            ? 'You have replied to every buyer.'
            : 'When a buyer messages you about an order, the chat shows '
                'here. You can also message a buyer from any order.',
      );
    } else {
      body = ListView.separated(
        padding: const EdgeInsets.only(bottom: 24),
        itemCount: chats.length,
        separatorBuilder: (_, __) =>
            Divider(height: 1, indent: 76, color: Colors.grey.shade200),
        itemBuilder: (context, index) => ConversationTile(
          conversation: chats[index],
          now: now,
          onTap: () => openSellerChatForOrder(
            context,
            chats[index].orderDocumentId,
            conversation: chats[index],
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        title: const Text(
          'Messages',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
            child: Row(
              children: [
                ChoiceChip(
                  label: const Text('All'),
                  selected: !_unreadOnly,
                  onSelected: (_) => setState(() => _unreadOnly = false),
                ),
                const SizedBox(width: 8),
                ChoiceChip(
                  label: Text(
                    unreadChats > 0 ? 'Unread ($unreadChats)' : 'Unread',
                  ),
                  selected: _unreadOnly,
                  onSelected: (_) => setState(() => _unreadOnly = true),
                ),
              ],
            ),
          ),
          Expanded(child: body),
        ],
      ),
    );
  }
}

/// One chat: buyer, order number and product, the last message and the
/// unread count.
class ConversationTile extends StatelessWidget {
  const ConversationTile({
    super.key,
    required this.conversation,
    required this.now,
    required this.onTap,
  });

  final SellerConversation conversation;
  final DateTime now;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = conversation;
    final unread = c.unread > 0;
    final initial = c.buyerName.isNotEmpty ? c.buyerName[0].toUpperCase() : 'B';
    final orderLine = [
      if (c.orderNumber.isNotEmpty) 'Order #${c.orderNumber}',
      if (c.productName.isNotEmpty) c.productName,
    ].join(' · ');
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CircleAvatar(
              radius: 24,
              backgroundColor: sellerGreen.withValues(alpha: 0.12),
              foregroundImage: c.buyerImage.startsWith('http')
                  ? CachedNetworkImageProvider(c.buyerImage)
                  : null,
              child: Text(
                initial,
                style: const TextStyle(
                  color: sellerGreen,
                  fontWeight: FontWeight.w700,
                  fontSize: 18,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          c.buyerName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight:
                                unread ? FontWeight.w800 : FontWeight.w600,
                            color: sellerBlack,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        conversationTimeLabel(c.lastMessageAt, now),
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight:
                              unread ? FontWeight.w700 : FontWeight.normal,
                          color: unread ? sellerGreen : Colors.grey.shade600,
                        ),
                      ),
                    ],
                  ),
                  if (orderLine.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      orderLine,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: sellerGreen,
                      ),
                    ),
                  ],
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      if (!c.lastMessageFromBuyer)
                        Padding(
                          padding: const EdgeInsets.only(right: 4),
                          child: Icon(Icons.reply_rounded,
                              size: 15, color: Colors.grey.shade500),
                        ),
                      Expanded(
                        child: Text(
                          c.lastMessageFromBuyer
                              ? c.lastMessage
                              : 'You: ${c.lastMessage}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13.5,
                            height: 1.35,
                            color: unread ? sellerBlack : Colors.grey.shade700,
                            fontWeight:
                                unread ? FontWeight.w600 : FontWeight.normal,
                          ),
                        ),
                      ),
                      if (unread) ...[
                        const SizedBox(width: 8),
                        Container(
                          constraints: const BoxConstraints(minWidth: 22),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: sellerGreen,
                            borderRadius: BorderRadius.circular(11),
                          ),
                          child: Text(
                            c.unread > 99 ? '99+' : '${c.unread}',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({
    required this.icon,
    required this.title,
    required this.text,
    this.action,
  });

  final IconData icon;
  final String title;
  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 40),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 48, color: Colors.grey.shade400),
            const SizedBox(height: 12),
            Text(
              title,
              style: const TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: sellerBlack,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              text,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13.5,
                height: 1.4,
                color: Colors.grey.shade600,
              ),
            ),
            if (action != null) ...[
              const SizedBox(height: 8),
              action!,
            ],
          ],
        ),
      ),
    );
  }
}
