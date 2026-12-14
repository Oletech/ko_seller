import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../model/app_notification.dart';
import '../provider/notification_provider.dart';
import '../utils/style.dart';

/// What a notification is about, for its icon, colour and filter.
enum NotificationCategory { order, payment, message, review, problem, system }

/// The backend sends every order push as type `order`; its action says
/// what happened.
NotificationCategory notificationCategory(AppNotification n) {
  if (n.isChat) return NotificationCategory.message;
  final action = n.action.toLowerCase();
  if (n.type == NotificationType.review || action == 'order_reviewed') {
    return NotificationCategory.review;
  }
  if (n.type == NotificationType.report ||
      action.startsWith('problem_') ||
      action.contains('refund') ||
      action.contains('return') ||
      action.contains('missing')) {
    return NotificationCategory.problem;
  }
  if (n.type == NotificationType.payment ||
      action.contains('payment') ||
      action.contains('escrow') ||
      action.contains('payout')) {
    return NotificationCategory.payment;
  }
  if (n.type == NotificationType.order ||
      n.orderId.isNotEmpty ||
      n.orderDocumentId.isNotEmpty) {
    return NotificationCategory.order;
  }
  return NotificationCategory.system;
}

class _Look {
  const _Look(this.icon, this.color);
  final IconData icon;
  final Color color;
}

_Look _lookFor(AppNotification n) {
  final action = n.action.toLowerCase();
  switch (notificationCategory(n)) {
    case NotificationCategory.message:
      return const _Look(Icons.chat_bubble_outline_rounded, Color(0xFF1F6FB5));
    case NotificationCategory.payment:
      return action.contains('rejected') || action.contains('expired')
          ? const _Look(Icons.money_off_rounded, Color(0xFFC93A3A))
          : const _Look(Icons.payments_outlined, Color(0xFF1C8A55));
    case NotificationCategory.review:
      return const _Look(Icons.star_rounded, Color(0xFFE9A62B));
    case NotificationCategory.problem:
      return const _Look(Icons.report_gmailerrorred_rounded, Color(0xFFC93A3A));
    case NotificationCategory.order:
      if (action == 'accept_reminder') {
        return const _Look(Icons.alarm_rounded, Color(0xFFB87A00));
      }
      if (action.contains('cancel')) {
        return const _Look(Icons.cancel_outlined, Color(0xFFC93A3A));
      }
      if (action.contains('deliver') ||
          action.contains('transit') ||
          action.contains('ship') ||
          action.startsWith('hub_')) {
        return const _Look(Icons.local_shipping_outlined, Color(0xFF6A4FB3));
      }
      return const _Look(Icons.receipt_long_outlined, sellerGreen);
    case NotificationCategory.system:
      return const _Look(Icons.campaign_outlined, sellerGray);
  }
}

enum _Filter { all, orders, payments, messages, reviews }

extension on _Filter {
  String get label {
    switch (this) {
      case _Filter.all:
        return 'All';
      case _Filter.orders:
        return 'Orders';
      case _Filter.payments:
        return 'Payments';
      case _Filter.messages:
        return 'Messages';
      case _Filter.reviews:
        return 'Reviews';
    }
  }

  bool matches(AppNotification n) {
    final category = notificationCategory(n);
    switch (this) {
      case _Filter.all:
        return true;
      case _Filter.orders:
        return category == NotificationCategory.order ||
            category == NotificationCategory.problem;
      case _Filter.payments:
        return category == NotificationCategory.payment;
      case _Filter.messages:
        return category == NotificationCategory.message;
      case _Filter.reviews:
        return category == NotificationCategory.review;
    }
  }
}

/// "Today", "Yesterday", then "Mon, 12 Dec".
String notificationDayLabel(DateTime day, DateTime now) {
  final today = DateTime(now.year, now.month, now.day);
  final date = DateTime(day.year, day.month, day.day);
  final diff = today.difference(date).inDays;
  if (diff == 0) return 'Today';
  if (diff == 1) return 'Yesterday';
  if (date.year == today.year) return DateFormat('EEE, d MMM').format(date);
  return DateFormat('d MMM y').format(date);
}

/// Every update the store received: orders, payments, buyer messages and
/// reviews, newest first and grouped by day. Tapping one opens what it is
/// about; Home does the opening once this screen closes.
class SellerNotificationsScreen extends StatefulWidget {
  const SellerNotificationsScreen({super.key, this.now});

  /// Replaces the clock; for tests.
  final DateTime Function()? now;

  @override
  State<SellerNotificationsScreen> createState() =>
      _SellerNotificationsScreenState();
}

class _SellerNotificationsScreenState extends State<SellerNotificationsScreen> {
  _Filter _filter = _Filter.all;

  Future<void> _open(AppNotification notification) async {
    final provider = context.read<NotificationProvider>();
    final navigator = Navigator.of(context);
    if (!notification.read) await provider.markAsRead(notification.id);
    final opensSomething = notification.hasNavigationTarget ||
        notification.isChat;
    if (!opensSomething) return;
    await provider.openNotification(notification);
    if (navigator.canPop()) navigator.pop();
  }

  void _delete(AppNotification notification) {
    final provider = context.read<NotificationProvider>();
    provider.delete(notification.id);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: const Text('Notification removed'),
          action: SnackBarAction(
            label: 'Undo',
            onPressed: () => provider.push(notification),
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<NotificationProvider>();
    final all = [...provider.notifications]
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    final shown = all.where(_filter.matches).toList();
    final now = (widget.now ?? DateTime.now)();

    final rows = <Widget>[];
    String? lastDay;
    for (final n in shown) {
      final day = notificationDayLabel(n.createdAt, now);
      if (day != lastDay) {
        rows.add(_DayHeader(day));
        lastDay = day;
      }
      rows.add(Dismissible(
        key: ValueKey('notification-${n.id}'),
        direction: DismissDirection.endToStart,
        background: Container(
          alignment: Alignment.centerRight,
          padding: const EdgeInsets.only(right: 24),
          color: const Color(0xFFFDECEC),
          child: const Icon(Icons.delete_outline, color: Color(0xFFC93A3A)),
        ),
        onDismissed: (_) => _delete(n),
        child: NotificationTile(
          notification: n,
          now: now,
          onTap: () => _open(n),
        ),
      ));
    }

    return Scaffold(
      backgroundColor: const Color(0xFFF5F6F7),
      appBar: AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        title: const Text(
          'Notifications',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
        actions: [
          if (provider.unreadCount > 0)
            TextButton.icon(
              onPressed: provider.markAllAsRead,
              icon: const Icon(Icons.done_all_rounded, size: 18),
              label: const Text('Mark all read'),
            ),
        ],
      ),
      body: Column(
        children: [
          Container(
            color: Colors.white,
            height: 52,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
              children: [
                for (final filter in _Filter.values)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: _FilterChip(
                      label: filter.label,
                      unread: all
                          .where((n) => !n.read && filter.matches(n))
                          .length,
                      selected: _filter == filter,
                      onTap: () => setState(() => _filter = filter),
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: shown.isEmpty
                ? _EmptyState(filter: _filter)
                : ListView(
                    padding: const EdgeInsets.only(bottom: 24),
                    children: rows,
                  ),
          ),
        ],
      ),
    );
  }
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({
    required this.label,
    required this.unread,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final int unread;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? sellerGreen : const Color(0xFFF1F3F4),
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: selected ? Colors.white : sellerBlack,
                ),
              ),
              if (unread > 0) ...[
                const SizedBox(width: 6),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                  decoration: BoxDecoration(
                    color: selected ? Colors.white : sellerRed,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    unread > 99 ? '99+' : '$unread',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: selected ? sellerGreen : Colors.white,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _DayHeader extends StatelessWidget {
  const _DayHeader(this.label);
  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 6),
      child: Text(
        label.toUpperCase(),
        style: TextStyle(
          fontSize: 12,
          letterSpacing: 0.6,
          fontWeight: FontWeight.w700,
          color: Colors.grey.shade600,
        ),
      ),
    );
  }
}

/// One notification: what kind it is, what happened, which order, when.
class NotificationTile extends StatelessWidget {
  const NotificationTile({
    super.key,
    required this.notification,
    required this.now,
    required this.onTap,
  });

  final AppNotification notification;
  final DateTime now;
  final VoidCallback onTap;

  String _time() {
    final at = notification.createdAt;
    final minutes = now.difference(at).inMinutes;
    if (minutes < 1) return 'Just now';
    if (minutes < 60) return '$minutes min ago';
    return DateFormat('HH:mm').format(at);
  }

  String get _orderLabel {
    if (notification.orderNumber.isNotEmpty) {
      return 'Order #${notification.orderNumber}';
    }
    if (notification.orderId.isNotEmpty) {
      return 'Order #${notification.orderId}';
    }
    return '';
  }

  String get _actionLabel {
    switch (notificationCategory(notification)) {
      case NotificationCategory.message:
        return 'Reply';
      case NotificationCategory.review:
        return 'See review';
      case NotificationCategory.system:
        return '';
      default:
        return notification.hasNavigationTarget ? 'Open order' : '';
    }
  }

  @override
  Widget build(BuildContext context) {
    final look = _lookFor(notification);
    final unread = !notification.read;
    final orderLabel = _orderLabel;
    final actionLabel = _actionLabel;
    return Material(
      color: unread ? const Color(0xFFF0F7F3) : Colors.white,
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: Colors.grey.shade200)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: look.color.withValues(alpha: 0.12),
                  shape: BoxShape.circle,
                ),
                child: Icon(look.icon, color: look.color, size: 22),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Text(
                            notification.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 14.5,
                              height: 1.3,
                              fontWeight:
                                  unread ? FontWeight.w800 : FontWeight.w600,
                              color: sellerBlack,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          _time(),
                          style: TextStyle(
                            fontSize: 12,
                            color: unread ? sellerGreen : Colors.grey.shade600,
                            fontWeight:
                                unread ? FontWeight.w700 : FontWeight.normal,
                          ),
                        ),
                      ],
                    ),
                    if (notification.message.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        notification.message,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13.5,
                          height: 1.4,
                          color: Colors.grey.shade800,
                        ),
                      ),
                    ],
                    if (orderLabel.isNotEmpty || actionLabel.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          if (orderLabel.isNotEmpty)
                            Flexible(
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFF1F3F4),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  orderLabel,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: sellerBlack,
                                  ),
                                ),
                              ),
                            ),
                          const Spacer(),
                          if (actionLabel.isNotEmpty)
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  actionLabel,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                    color: look.color,
                                  ),
                                ),
                                Icon(Icons.chevron_right_rounded,
                                    size: 18, color: look.color),
                              ],
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              if (unread)
                Padding(
                  padding: const EdgeInsets.only(left: 8, top: 4),
                  child: Semantics(
                    label: 'Unread',
                    child: Container(
                      width: 9,
                      height: 9,
                      decoration: const BoxDecoration(
                        color: sellerRed,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.filter});
  final _Filter filter;

  @override
  Widget build(BuildContext context) {
    final message = filter == _Filter.all
        ? 'New orders, payments, buyer messages and reviews will show '
            'here as they happen.'
        : 'No ${filter.label.toLowerCase()} updates yet.';
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 40),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                color: sellerGreen.withValues(alpha: 0.1),
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.notifications_none_rounded,
                  color: sellerGreen, size: 36),
            ),
            const SizedBox(height: 16),
            const Text(
              "You're all caught up",
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: sellerBlack,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13.5,
                height: 1.4,
                color: Colors.grey.shade600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
