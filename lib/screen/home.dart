import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_cropper/image_cropper.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:uuid/uuid.dart';

import '../model/app_notification.dart';
import '../model/order_item.dart';
import '../model/payment_channel.dart';
import '../model/seller_profile.dart';
import '../model/product_item.dart';
import '../model/sales_record.dart';
import '../model/seller_payout.dart';
import '../provider/auth_provider.dart';
import '../provider/credit_provider.dart';
import '../provider/notification_provider.dart';
import '../provider/order_provider.dart';
import '../provider/product_provider.dart';
import '../services/account_deletion_service.dart';
import '../services/firebase_session_service.dart';
import '../services/firebase_storage_upload_exception.dart';
import '../services/seller_payout_service.dart';
import '../utils/style.dart';
import '../utils/utils.dart';
import 'credit.dart';
import 'direct_dashboard_card.dart';
import 'direct_order_sheet.dart';
import 'listings.dart';
import 'login.dart';
import 'new_product.dart';
import 'order_chat_screen.dart';
import '../services/seller_review_service.dart';
import 'store_reviews.dart';
import 'messages_screen.dart';
import 'notifications_screen.dart';
import '../provider/chat_inbox_provider.dart';
import '../model/seller_conversation.dart';

class HomeScreen extends StatefulWidget {
  static const routeName = '/home';
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _selectedIndex = 0;
  NotificationProvider? _notificationProvider;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () {
        if (mounted) context.read<CreditProvider>().onAppResumed();
      },
    );
  }

  final List<Widget> _pages = const [
    _DashboardView(),
    OrdersPage(),
    ShippingPage(),
    AccountSection(),
  ];

  void _selectTab(int index) {
    setState(() {
      _selectedIndex = index;
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final notifications = context.read<NotificationProvider>();
    if (!identical(_notificationProvider, notifications)) {
      _notificationProvider?.removeListener(_handlePendingNotification);
      _notificationProvider = notifications;
      _notificationProvider?.addListener(_handlePendingNotification);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _handlePendingNotification();
    });
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _notificationProvider?.removeListener(_handlePendingNotification);
    super.dispose();
  }

  void _handlePendingNotification() {
    if (!mounted || _notificationProvider == null) return;
    final pending = _notificationProvider!.pendingNavigation;
    if (pending == null) return;

    final orderProvider = context.read<OrderProvider>();
    final order = _findNotificationOrder(orderProvider, pending);
    final hasOrderTarget =
        pending.orderId.isNotEmpty || pending.orderDocumentId.isNotEmpty;
    if (hasOrderTarget && order == null && orderProvider.isLoading) {
      return;
    }

    final consumed = _notificationProvider!.consumePendingNavigation();
    if (consumed == null) return;
    final targetTab = consumed.targetTab ?? _resolveNotificationTab(consumed);
    if (targetTab != null && targetTab != _selectedIndex) {
      setState(() {
        _selectedIndex = targetTab;
      });
    }

    // A buyer's message opens the chat itself; with the order not loaded,
    // the Messages list.
    if (consumed.isChat) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final inbox = context.read<ChatInboxProvider>();
        SellerConversation? chat;
        for (final c in inbox.conversations) {
          if (c.id == consumed.conversationId) chat = c;
        }
        final orderDocumentId = order?.orderDocumentId ??
            chat?.orderDocumentId ??
            consumed.orderDocumentId;
        if (chat != null || order != null) {
          openSellerChatForOrder(
            context,
            orderDocumentId,
            conversation: chat,
          );
        } else {
          Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const SellerMessagesScreen()),
          );
        }
      });
      return;
    }

    // A review is read on the Account tab, not on the order.
    if (order != null && consumed.action != 'order_reviewed') {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _showOrderDetailSheet(context, order);
      });
    }
  }

  SellerOrder? _findNotificationOrder(
    OrderProvider orderProvider,
    AppNotification notification,
  ) {
    if (notification.orderId.isNotEmpty) {
      final byId = orderProvider.findById(notification.orderId);
      if (byId != null) return byId;
    }
    if (notification.orderDocumentId.isNotEmpty) {
      for (final order in orderProvider.orders) {
        if (order.orderDocumentId == notification.orderDocumentId) {
          return order;
        }
      }
    }
    return null;
  }

  int? _resolveNotificationTab(AppNotification notification) {
    if (notification.targetTab != null) {
      return notification.targetTab;
    }
    final action = notification.action.toLowerCase();
    if (action.contains('shipping') || action.contains('delivery')) {
      return 2;
    }
    if (notification.orderId.isNotEmpty ||
        notification.orderDocumentId.isNotEmpty) {
      return 1;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xfff5f5f5),
      body: SafeArea(
        bottom: false,
        child: IndexedStack(
          index: _selectedIndex,
          children: _pages,
        ),
      ),
      bottomNavigationBar: _SellerBottomBar(
        selectedIndex: _selectedIndex,
        onItemSelected: _selectTab,
        onPrimaryAction: () {
          Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const NewProductScreen()),
          );
        },
      ),
    );
  }
}

class _SellerBottomBar extends StatelessWidget {
  const _SellerBottomBar({
    required this.selectedIndex,
    required this.onItemSelected,
    required this.onPrimaryAction,
  });

  final int selectedIndex;
  final ValueChanged<int> onItemSelected;
  final VoidCallback onPrimaryAction;

  @override
  Widget build(BuildContext context) {
    final orders = context.watch<OrderProvider>().orders;
    final orderBadgeCount = orders
        .where(
          (order) =>
              order.status == OrderStatus.awaitingPayment ||
              order.status == OrderStatus.escrowFunded ||
              order.status == OrderStatus.preparingShipment ||
              order.status == OrderStatus.disputed ||
              order.awaitsPaymentConfirmation,
        )
        .length;
    final shippingBadgeCount = orders
        .where(
          (order) =>
              order.status == OrderStatus.escrowFunded ||
              order.status == OrderStatus.preparingShipment ||
              order.status == OrderStatus.outForDelivery,
        )
        .length;

    // Edge-to-edge is enforced from targetSdk 35 and cannot be opted out of
    // at 36, so the gesture bar draws over this. Pad by the real inset.
    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;

    return Container(
      padding: EdgeInsets.fromLTRB(16, 8, 16, 12 + bottomInset),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        boxShadow: [
          BoxShadow(
            color: Colors.black12,
            blurRadius: 12,
            offset: Offset(0, -2),
          ),
        ],
      ),
      child: Row(
        children: [
          _NavItem(
            icon: Icons.home_outlined,
            label: 'Home',
            active: selectedIndex == 0,
            onTap: () => onItemSelected(0),
          ),
          _NavItem(
            icon: Icons.receipt_long_outlined,
            label: 'Order',
            active: selectedIndex == 1,
            badgeCount: orderBadgeCount,
            badgeColor: sellerRed,
            onTap: () => onItemSelected(1),
          ),
          Expanded(
            child: GestureDetector(
              onTap: onPrimaryAction,
              child: Container(
                height: 56,
                margin: const EdgeInsets.symmetric(horizontal: 16),
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  color: sellerRed,
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black26,
                      blurRadius: 12,
                      offset: Offset(0, 6),
                    ),
                  ],
                ),
                child: const Icon(
                  Icons.add,
                  color: Colors.white,
                ),
              ),
            ),
          ),
          _NavItem(
            icon: Icons.local_shipping_outlined,
            label: 'Shipping',
            active: selectedIndex == 2,
            badgeCount: shippingBadgeCount,
            badgeColor: const Color(0xffE9A62B),
            onTap: () => onItemSelected(2),
          ),
          _NavItem(
            icon: Icons.person_outline,
            label: 'Account',
            active: selectedIndex == 3,
            onTap: () => onItemSelected(3),
          ),
        ],
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
    this.badgeCount = 0,
    this.badgeColor = sellerRed,
  });

  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;
  final int badgeCount;
  final Color badgeColor;

  @override
  Widget build(BuildContext context) {
    final color = active ? sellerRed : Colors.grey.shade500;
    final displayBadge = badgeCount > 99 ? '99+' : '$badgeCount';
    return Expanded(
      child: InkWell(
        onTap: onTap,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                Icon(icon, color: color),
                if (badgeCount > 0)
                  Positioned(
                    right: -12,
                    top: -8,
                    child: Container(
                      constraints: const BoxConstraints(
                        minWidth: 18,
                        minHeight: 18,
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: badgeColor,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        displayBadge,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              label,
              style: TextStyle(
                color: color,
                fontSize: 12,
                fontWeight: active ? FontWeight.w600 : FontWeight.normal,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DashboardView extends StatelessWidget {
  const _DashboardView();

  @override
  Widget build(BuildContext context) {
    final orders = context.watch<OrderProvider>();
    final notifications = context.watch<NotificationProvider>();
    final products = context.watch<ProductProvider>();
    final salesRecords = orders.weeklySalesRecords;
    final sellerOrders = orders.orders;
    final awaitingPaymentCount = sellerOrders
        .where((order) => order.status == OrderStatus.awaitingPayment)
        .length;
    final readyToShipCount = sellerOrders
        .where(
          (order) =>
              order.status == OrderStatus.escrowFunded ||
              order.status == OrderStatus.preparingShipment,
        )
        .length;
    final awaitingReleaseCount = sellerOrders
        .where((order) => order.status == OrderStatus.delivered)
        .length;

    return RefreshIndicator(
      onRefresh: () => context.read<OrderProvider>().refreshOrders(),
      child: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        children: [
          _DashboardHeader(
            unreadNotifications: notifications.unreadCount,
            unreadMessages: context.watch<ChatInboxProvider>().unreadTotal,
            onNotificationsTap: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => const SellerNotificationsScreen(),
              ),
            ),
            onMessagesTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const SellerMessagesScreen()),
            ),
          ),
          if (context.watch<AuthProvider>().profileError != null) ...[
            const SizedBox(height: 16),
            _ProfileErrorBanner(
              message: context.watch<AuthProvider>().profileError!,
              onDismiss: () => context.read<AuthProvider>().clearProfileError(),
            ),
          ],
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: _SummaryCard(
                  title: 'TZS ${formatCompact(orders.payoutsReady)}',
                  subtitle: 'Sales today',
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _SummaryCard(
                  title: orders.activeOrders.toString(),
                  subtitle: 'Units today',
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          // On prepaid credit there is no escrow to track; what matters is
          // the credit left and any order waiting for an answer.
          if (context.watch<CreditProvider>().enabled)
            DirectDashboardCard(
              balance: context.watch<CreditProvider>().balance,
              balanceKnown: context.watch<CreditProvider>().hasBalance,
              oweLimit: context.watch<CreditProvider>().oweLimit,
              waiting:
                  sellerOrders.where((order) => order.needsAcceptance).toList(),
              paymentsToConfirm: orders.paymentsToConfirm,
              needsPaymentMethod:
                  context.watch<AuthProvider>().profile?.paymentChannels.isEmpty ??
                      false,
              onAddPaymentMethod: () => _openAddPaymentChannel(context),
              onTopUp: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const CreditScreen()),
              ),
              onOpenOrder: (order) => _showOrderDetailSheet(context, order),
            )
          else
            _EscrowFlowSnapshot(
              awaitingPaymentCount: awaitingPaymentCount,
              readyToShipCount: readyToShipCount,
              awaitingReleaseCount: awaitingReleaseCount,
            ),
          const SizedBox(height: 16),
          SalesChartCard(records: salesRecords),
          const SizedBox(height: 16),
          _ActionList(
            onAddProduct: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const NewProductScreen()),
            ),
            onPaymentsTap: () => context.read<CreditProvider>().enabled
                ? Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const CreditScreen(),
                    ),
                  )
                : _showPaymentsFlowSheet(context),
            onReturnsTap: () => _showReturnsSheet(context),
            onCommunicationsTap: () => _showCommunicationsSheet(context),
          ),
          const SizedBox(height: 16),
          ProductHighlightGrid(products: products.products),
        ],
      ),
    );
  }
}

/// Shown when the seller is signed in but their store could not be loaded.
/// Without this the account simply looks empty, which is indistinguishable
/// from having no products and no orders.
class _ProfileErrorBanner extends StatelessWidget {
  const _ProfileErrorBanner({
    required this.message,
    required this.onDismiss,
  });

  final String message;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: sellerRed.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: sellerRed.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.warning_amber_rounded, color: sellerRed, size: 22),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Your store did not load',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: sellerRed,
                  ),
                ),
                const SizedBox(height: 2),
                Text(message, style: const TextStyle(height: 1.35)),
              ],
            ),
          ),
          IconButton(
            onPressed: onDismiss,
            icon: const Icon(Icons.close, size: 18),
            visualDensity: VisualDensity.compact,
          ),
        ],
      ),
    );
  }
}

class _DashboardHeader extends StatelessWidget {
  const _DashboardHeader({
    required this.unreadNotifications,
    required this.unreadMessages,
    required this.onNotificationsTap,
    required this.onMessagesTap,
  });

  final int unreadNotifications;
  final int unreadMessages;
  final VoidCallback onNotificationsTap;
  final VoidCallback onMessagesTap;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        const Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Seller',
                style: TextStyle(
                  fontFamily: 'Fascinate-Regular',
                  fontSize: 24,
                  color: sellerGreen,
                ),
              ),
              // Text.rich(
              //   TextSpan(
              //     text: 'Kariakoonline',
              //     style: TextStyle(
              //       color: sellerGreen,
              //       fontWeight: FontWeight.w700,
              //       fontSize: 24,
              //       letterSpacing: 0.2,
              //     ),
              //     children: [
              //       TextSpan(
              //         text: ' Seller',
              //         style: TextStyle(
              //           fontFamily: 'Fascinate-Regular',
              //           color: sellerRed,
              //           fontSize: 24,
              //           fontWeight: FontWeight.w700,
              //           letterSpacing: 0.2,
              //         ),
              //       ),
              //     ],
              //   ),
              // ),
            ],
          ),
        ),
        HeaderIconBadge(
          icon: Icons.chat_bubble_outline_rounded,
          count: unreadMessages,
          tooltip: 'Messages',
          onPressed: onMessagesTap,
        ),
        HeaderIconBadge(
          icon: Icons.notifications_none_rounded,
          count: unreadNotifications,
          tooltip: 'Notifications',
          onPressed: onNotificationsTap,
        ),
      ],
    );
  }
}

/// An app-bar icon with a count of unread items on it.
class HeaderIconBadge extends StatelessWidget {
  const HeaderIconBadge({
    super.key,
    required this.icon,
    required this.count,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final int count;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: count > 0 ? '$tooltip, $count unread' : tooltip,
      onPressed: onPressed,
      icon: Stack(
        clipBehavior: Clip.none,
        children: [
          Icon(icon, size: 26),
          if (count > 0)
            Positioned(
              right: -6,
              top: -4,
              child: Container(
                constraints: const BoxConstraints(minWidth: 18, minHeight: 18),
                padding: const EdgeInsets.symmetric(horizontal: 4),
                decoration: BoxDecoration(
                  color: sellerRed,
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(color: Colors.white, width: 1.5),
                ),
                alignment: Alignment.center,
                child: Text(
                  count > 99 ? '99+' : '$count',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    height: 1.2,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({required this.title, required this.subtitle});

  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: 20,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            subtitle,
            style: TextStyle(color: Colors.grey.shade600),
          ),
        ],
      ),
    );
  }
}

class _EscrowFlowSnapshot extends StatelessWidget {
  const _EscrowFlowSnapshot({
    required this.awaitingPaymentCount,
    required this.readyToShipCount,
    required this.awaitingReleaseCount,
  });

  final int awaitingPaymentCount;
  final int readyToShipCount;
  final int awaitingReleaseCount;

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: Theme.of(context).copyWith(
        dividerColor: Colors.transparent,
        splashColor: Colors.transparent,
        highlightColor: Colors.transparent,
      ),
      child: Container(
        decoration: BoxDecoration(
          color: sellerGreen,
          borderRadius: BorderRadius.circular(18),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(18),
          child: ExpansionTile(
            tilePadding:
                const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
            childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            iconColor: Colors.white,
            collapsedIconColor: Colors.white,
            title: const Row(
              children: [
                Icon(Icons.verified_user_outlined, color: Colors.white),
                SizedBox(width: 8),
                Text(
                  'Escrow Flow',
                  style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 16,
                  ),
                ),
              ],
            ),
            children: [
              Text(
                'Buyer has 15 minutes to pay. Once escrow is funded, the seller must pack, hand over, and confirm delivery before payout release.',
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.88),
                  height: 1.35,
                ),
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _FlowMetricChip(
                    value: awaitingPaymentCount,
                    label: 'waiting payment',
                  ),
                  _FlowMetricChip(
                    value: readyToShipCount,
                    label: 'seller action',
                  ),
                  _FlowMetricChip(
                    value: awaitingReleaseCount,
                    label: 'awaiting release',
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FlowMetricChip extends StatelessWidget {
  const _FlowMetricChip({required this.value, required this.label});

  final int value;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(30),
        border: Border.all(color: Colors.white.withValues(alpha: 0.22)),
      ),
      child: Text(
        '$value $label',
        style: const TextStyle(
          color: Colors.white,
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

/// The last 7 days of sales, today on the right. Tap a bar to see that
/// day's sales and orders. Cancelled orders are not counted.
class SalesChartCard extends StatefulWidget {
  const SalesChartCard({super.key, required this.records});

  final List<SalesRecord> records;

  @override
  State<SalesChartCard> createState() => SalesChartCardState();
}

class SalesChartCardState extends State<SalesChartCard> {
  // Today (the last bar) is shown until the seller taps another day.
  int? _selected;

  static const double _barAreaHeight = 112;
  static const double _valueLabelHeight = 16;

  @override
  Widget build(BuildContext context) {
    final records = widget.records;
    if (records.isEmpty) return const SizedBox.shrink();
    final selected = (_selected ?? records.length - 1).clamp(0, records.length - 1);
    final maxRevenue = records.fold<double>(
      0,
      (max, record) => record.revenue > max ? record.revenue : max,
    );
    final totalRevenue =
        records.fold<double>(0, (sum, record) => sum + record.revenue);
    final totalOrders = records.fold<int>(0, (sum, record) => sum + record.orders);
    final average = totalOrders == 0 ? 0.0 : totalRevenue / totalOrders;
    final day = records[selected];
    final isToday = selected == records.length - 1;

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.black.withValues(alpha: 0.05)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: sellerGreen.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.bar_chart_rounded, color: sellerGreen, size: 20),
              ),
              const SizedBox(width: 10),
              const Expanded(
                child: Text(
                  'Sales, last 7 days',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(child: _ChartStat(label: 'Total sales', value: formatCurrency(totalRevenue))),
              Expanded(child: _ChartStat(label: 'Orders', value: '$totalOrders')),
              Expanded(
                child: _ChartStat(
                  label: 'Average order',
                  value: totalOrders == 0 ? '-' : formatCurrency(average),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          if (totalRevenue == 0)
            Container(
              constraints: const BoxConstraints(minHeight: _barAreaHeight + _valueLabelHeight + 28),
              width: double.infinity,
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
              decoration: BoxDecoration(
                color: Colors.grey.shade50,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.insights_outlined, color: Colors.grey.shade400, size: 30),
                  const SizedBox(height: 8),
                  Text(
                    'No sales in the last 7 days yet.\nAccepted orders will show here.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.grey.shade600, fontSize: 13, height: 1.35),
                  ),
                ],
              ),
            )
          else ...[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: sellerGreen.withValues(alpha: 0.06),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  Text(
                    isToday ? 'Today' : day.label,
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                  ),
                  const Spacer(),
                  Flexible(
                    child: Text(
                      '${formatCurrency(day.revenue)} · ${day.orders} '
                      '${day.orders == 1 ? 'order' : 'orders'}',
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        color: sellerGreen,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (var i = 0; i < records.length; i++)
                  Expanded(
                    child: _SalesBar(
                      record: records[i],
                      fraction: maxRevenue == 0 ? 0 : (records[i].revenue / maxRevenue).clamp(0, 1).toDouble(),
                      barAreaHeight: _barAreaHeight,
                      valueLabelHeight: _valueLabelHeight,
                      selected: i == selected,
                      isToday: i == records.length - 1,
                      onTap: () => setState(() => _selected = i),
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _ChartStat extends StatelessWidget {
  const _ChartStat({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: TextStyle(fontSize: 11.5, color: Colors.grey.shade600)),
        const SizedBox(height: 2),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            value,
            maxLines: 1,
            style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
          ),
        ),
      ],
    );
  }
}

/// One day: its value above, the bar, and the day name below. Every part
/// has a fixed height, so the tallest bar always fits.
class _SalesBar extends StatelessWidget {
  const _SalesBar({
    required this.record,
    required this.fraction,
    required this.barAreaHeight,
    required this.valueLabelHeight,
    required this.selected,
    required this.isToday,
    required this.onTap,
  });

  final SalesRecord record;
  final double fraction;
  final double barAreaHeight;
  final double valueLabelHeight;
  final bool selected;
  final bool isToday;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final hasSales = record.revenue > 0;
    // A day with no sales still shows a thin stub so the week reads as a row.
    final barHeight = hasSales ? (fraction * barAreaHeight).clamp(6.0, barAreaHeight) : 3.0;
    final color = selected ? sellerGreen : sellerGreen.withValues(alpha: hasSales ? 0.35 : 0.15);
    return Semantics(
      button: true,
      label: '${record.label}: ${formatCurrency(record.revenue)}, ${record.orders} orders',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 3),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                height: valueLabelHeight,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    hasSales ? formatCompact(record.revenue) : '',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      color: selected ? sellerGreen : Colors.grey.shade600,
                    ),
                  ),
                ),
              ),
              SizedBox(
                height: barAreaHeight,
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 250),
                    curve: Curves.easeOut,
                    height: barHeight,
                    constraints: const BoxConstraints(maxWidth: 28),
                    decoration: BoxDecoration(
                      color: color,
                      borderRadius: const BorderRadius.vertical(top: Radius.circular(6), bottom: Radius.circular(2)),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 6),
              SizedBox(
                height: 16,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    isToday ? 'Today' : record.label,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      color: selected ? sellerBlack : Colors.grey.shade600,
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

class _ActionList extends StatelessWidget {
  const _ActionList({
    required this.onAddProduct,
    required this.onPaymentsTap,
    required this.onReturnsTap,
    required this.onCommunicationsTap,
  });

  final VoidCallback onAddProduct;
  final VoidCallback onPaymentsTap;
  final VoidCallback onReturnsTap;
  final VoidCallback onCommunicationsTap;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
      ),
      child: Column(
        children: [
          _ActionTile(
            title: 'Add product',
            subtitle: 'Create new listing in seconds',
            icon: Icons.add_box_outlined,
            onTap: onAddProduct,
          ),
          _ActionTile(
            title: 'Manage returns',
            subtitle: 'Review disputes, cancellations, and return-risk orders',
            icon: Icons.autorenew_outlined,
            onTap: onReturnsTap,
          ),
          _ActionTile(
            title: context.watch<CreditProvider>().enabled
                ? (context.watch<CreditProvider>().usesOweLimit
                    ? 'Ada za Kariakoonline'
                    : 'Salio la duka')
                : 'Payments',
            subtitle: context.watch<CreditProvider>().enabled
                ? (context.watch<CreditProvider>().usesOweLimit
                    ? 'Unachodaiwa, jinsi ya kulipa na historia ya ada'
                    : 'Ongeza salio na uone historia ya ada')
                : '15-min payment window, escrow, payout release',
            icon: Icons.payments_outlined,
            onTap: onPaymentsTap,
          ),
          _ActionTile(
            title: 'Communications',
            subtitle: 'Unread alerts, payment reminders, and delivery updates',
            icon: Icons.message_outlined,
            onTap: onCommunicationsTap,
            showDivider: false,
          ),
        ],
      ),
    );
  }
}

void _showPaymentsFlowSheet(BuildContext context) {
  showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => const _PaymentsFlowSheet(),
  );
}

void _showReturnsSheet(BuildContext context) {
  showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => const _ReturnsCenterSheet(),
  );
}

void _showCommunicationsSheet(BuildContext context) {
  showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => const _CommunicationsSheet(),
  );
}

class _ReturnsCenterSheet extends StatelessWidget {
  const _ReturnsCenterSheet();

  @override
  Widget build(BuildContext context) {
    final orderProvider = context.watch<OrderProvider>();
    final allOrders = orderProvider.orders;
    final reviewQueue = allOrders
        .where(
          (order) =>
              order.status == OrderStatus.disputed ||
              order.status == OrderStatus.cancelled ||
              order.status == OrderStatus.delivered,
        )
        .toList();
    final disputedOrders = reviewQueue
        .where((order) => order.status == OrderStatus.disputed)
        .toList();
    final cancelledOrders = reviewQueue
        .where((order) => order.status == OrderStatus.cancelled)
        .toList();
    final deliveredOrders = reviewQueue
        .where((order) => order.status == OrderStatus.delivered)
        .toList();

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.86,
      builder: (_, controller) {
        return Container(
          padding: const EdgeInsets.all(24),
          decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
          ),
          child: ListView(
            controller: controller,
            children: [
              _SheetHeader(
                title: 'Returns Center',
                subtitle:
                    'Review orders that may need refund, return, or manual follow-up.',
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  _ReturnsMetricCard(
                    label: 'Disputes',
                    value: disputedOrders.length.toString(),
                    color: sellerRed,
                    icon: Icons.report_problem_outlined,
                  ),
                  _ReturnsMetricCard(
                    label: 'Cancelled',
                    value: cancelledOrders.length.toString(),
                    color: Colors.orange,
                    icon: Icons.cancel_outlined,
                  ),
                  _ReturnsMetricCard(
                    label: 'Delivered',
                    value: deliveredOrders.length.toString(),
                    color: Colors.indigo,
                    icon: Icons.inventory_2_outlined,
                  ),
                ],
              ),
              const SizedBox(height: 18),
              const _SellerInfoBanner(
                icon: Icons.assignment_return_outlined,
                color: sellerGreen,
                text:
                    'Use this queue to check delivered orders, track disputes, and respond fast when a buyer requests return or refund evidence.',
              ),
              const SizedBox(height: 18),
              if (reviewQueue.isEmpty)
                _EmptyStateCard(
                  text:
                      'No return or dispute cases need seller review right now.',
                )
              else
                ...reviewQueue.map(
                  (order) => _ReturnsOrderCard(order: order),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _CommunicationsSheet extends StatelessWidget {
  const _CommunicationsSheet();

  @override
  Widget build(BuildContext context) {
    final notifications = context.watch<NotificationProvider>();
    final orderProvider = context.watch<OrderProvider>();
    final unread = notifications.unreadCount;
    final awaitingPayment = orderProvider.orders
        .where((order) => order.status == OrderStatus.awaitingPayment)
        .length;
    final shipping = orderProvider.orders
        .where(
          (order) =>
              order.status == OrderStatus.escrowFunded ||
              order.status == OrderStatus.preparingShipment ||
              order.status == OrderStatus.outForDelivery,
        )
        .length;

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.88,
      builder: (_, controller) {
        return Container(
          padding: const EdgeInsets.all(24),
          decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
          ),
          child: ListView(
            controller: controller,
            children: [
              _SheetHeader(
                title: 'Communications',
                subtitle:
                    'Stay on top of seller alerts and use quick templates for common buyer updates.',
                trailing: TextButton(
                  onPressed: notifications.markAllAsRead,
                  child: const Text('Mark all read'),
                ),
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  _ReturnsMetricCard(
                    label: 'Unread alerts',
                    value: unread.toString(),
                    color: sellerGreen,
                    icon: Icons.notifications_active_outlined,
                  ),
                  _ReturnsMetricCard(
                    label: 'Awaiting payment',
                    value: awaitingPayment.toString(),
                    color: Colors.orange,
                    icon: Icons.schedule_outlined,
                  ),
                  _ReturnsMetricCard(
                    label: 'Shipping updates',
                    value: shipping.toString(),
                    color: Colors.blueGrey,
                    icon: Icons.local_shipping_outlined,
                  ),
                ],
              ),
              const SizedBox(height: 18),
              const Text(
                'Quick templates',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
              ),
              const SizedBox(height: 10),
              const _MessageTemplateCard(
                title: 'Payment reminder',
                body:
                    'Hello, your Kariakoo order is waiting for payment. Please complete payment within 15 minutes so we can prepare your order.',
              ),
              const _MessageTemplateCard(
                title: 'Delivery update',
                body:
                    'Hello, your order has been packed and handed over for delivery. We will update you again when delivery is completed.',
              ),
              const _MessageTemplateCard(
                title: 'Issue follow-up',
                body:
                    'Hello, we are reviewing your order issue. Please keep your payment and delivery proof available while support checks the case.',
              ),
              const SizedBox(height: 18),
              const Text(
                'Recent alerts',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
              ),
              const SizedBox(height: 10),
              if (notifications.notifications.isEmpty)
                _EmptyStateCard(
                  text: 'No seller alerts yet.',
                )
              else
                ...notifications.notifications.take(8).map(
                      (notification) =>
                          _NotificationInboxCard(notification: notification),
                    ),
            ],
          ),
        );
      },
    );
  }
}

class _SheetHeader extends StatelessWidget {
  const _SheetHeader({
    required this.title,
    required this.subtitle,
    this.trailing,
  });

  final String title;
  final String subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style:
                    const TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
              ),
              const SizedBox(height: 6),
              Text(
                subtitle,
                style: TextStyle(color: Colors.grey.shade700, height: 1.35),
              ),
            ],
          ),
        ),
        if (trailing != null) trailing!,
        if (trailing == null)
          IconButton(
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(Icons.close),
          ),
      ],
    );
  }
}

class _SellerInfoBanner extends StatelessWidget {
  const _SellerInfoBanner({
    required this.icon,
    required this.color,
    required this.text,
  });

  final IconData icon;
  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: color.withValues(alpha: 0.16)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: TextStyle(color: Colors.grey.shade800, height: 1.35),
            ),
          ),
        ],
      ),
    );
  }
}

class _ReturnsMetricCard extends StatelessWidget {
  const _ReturnsMetricCard({
    required this.label,
    required this.value,
    required this.color,
    required this.icon,
  });

  final String label;
  final String value;
  final Color color;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minWidth: 104),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color, size: 20),
          const SizedBox(height: 8),
          Text(
            value,
            style: TextStyle(
              color: color,
              fontWeight: FontWeight.bold,
              fontSize: 18,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: TextStyle(color: Colors.grey.shade700, fontSize: 12),
          ),
        ],
      ),
    );
  }
}

class _ReturnsOrderCard extends StatelessWidget {
  const _ReturnsOrderCard({required this.order});

  final SellerOrder order;

  Future<void> _handleAction(
    BuildContext context, {
    required String title,
    required String hint,
    required Future<bool> Function(String note) onSubmit,
    required String successMessage,
  }) async {
    final note = await _showReturnActionSheet(
      context,
      title: title,
      hint: hint,
    );
    if (note == null || note.trim().isEmpty || !context.mounted) return;

    final messenger = ScaffoldMessenger.of(context);
    final success = await onSubmit(note.trim());
    if (!context.mounted) return;
    if (success) {
      messenger.showSnackBar(SnackBar(content: Text(successMessage)));
    } else {
      messenger.showSnackBar(
        const SnackBar(content: Text('Action failed. Try again.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final statusColor = switch (order.status) {
      OrderStatus.disputed => sellerRed,
      OrderStatus.cancelled => Colors.orange,
      OrderStatus.delivered => Colors.indigo,
      _ => Colors.grey,
    };
    final statusText = switch (order.status) {
      OrderStatus.disputed => 'Dispute / return review',
      OrderStatus.cancelled => 'Cancelled order',
      OrderStatus.delivered => 'Delivered - monitor return risk',
      _ => orderStatusLabel(order.status),
    };

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  order.product.title,
                  style: const TextStyle(fontWeight: FontWeight.bold),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              _BadgeChip(
                label: statusText,
                color: statusColor,
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            '${order.orderNumber} • ${order.buyer.name}',
            style: TextStyle(color: Colors.grey.shade700),
          ),
          const SizedBox(height: 6),
          Text(
            order.status == OrderStatus.disputed
                ? 'Check payment proof, delivery proof, and buyer complaint details before approving any refund.'
                : order.status == OrderStatus.cancelled
                    ? 'Confirm no handoff was made and keep evidence if payment had already been claimed.'
                    : 'Keep delivery proof available until the buyer confirms or the marketplace clears the return window.',
            style: TextStyle(color: Colors.grey.shade700, height: 1.35),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              if (order.status == OrderStatus.delivered)
                _ReturnActionButton(
                  label: 'Start review',
                  icon: Icons.assignment_return_outlined,
                  filled: true,
                  onTap: () => _handleAction(
                    context,
                    title: 'Start Return Review',
                    hint:
                        'Add the reason or evidence that requires return/review.',
                    onSubmit: (note) => context
                        .read<OrderProvider>()
                        .openDispute(order.id, note),
                    successMessage: 'Return review started.',
                  ),
                ),
              if (order.status == OrderStatus.disputed)
                _ReturnActionButton(
                  label: 'Approve refund',
                  icon: Icons.check_circle_outline,
                  filled: true,
                  onTap: () => _handleAction(
                    context,
                    title: 'Approve Refund',
                    hint: 'Add refund note or evidence for the payout team.',
                    onSubmit: (note) => context
                        .read<OrderProvider>()
                        .approveRefund(order.id, note),
                    successMessage: 'Refund approval saved.',
                  ),
                ),
              if (order.status == OrderStatus.disputed)
                _ReturnActionButton(
                  label: 'Reject return',
                  icon: Icons.close_rounded,
                  onTap: () => _handleAction(
                    context,
                    title: 'Reject Return',
                    hint:
                        'Explain why the return is rejected and what evidence supports it.',
                    onSubmit: (note) => context
                        .read<OrderProvider>()
                        .rejectReturn(order.id, note),
                    successMessage: 'Return rejection saved.',
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ReturnActionButton extends StatelessWidget {
  const _ReturnActionButton({
    required this.label,
    required this.icon,
    required this.onTap,
    this.filled = false,
  });

  final String label;
  final IconData icon;
  final VoidCallback onTap;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    final style = filled
        ? ElevatedButton.styleFrom(
            backgroundColor: sellerRed,
            foregroundColor: Colors.white,
          )
        : OutlinedButton.styleFrom(
            foregroundColor: sellerRed,
          );

    final child = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 18),
        const SizedBox(width: 6),
        Text(label),
      ],
    );

    return filled
        ? ElevatedButton(onPressed: onTap, style: style, child: child)
        : OutlinedButton(onPressed: onTap, style: style, child: child);
  }
}

Future<String?> _showReturnActionSheet(
  BuildContext context, {
  required String title,
  required String hint,
}) {
  final controller = TextEditingController();

  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    builder: (sheetContext) {
      return Padding(
        padding: EdgeInsets.only(
          left: 24,
          right: 24,
          top: 24,
          bottom: MediaQuery.of(sheetContext).viewInsets.bottom + 24,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              minLines: 4,
              maxLines: 6,
              decoration: InputDecoration(
                hintText: hint,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.of(sheetContext).pop(),
                    child: const Text('Cancel'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: ElevatedButton(
                    onPressed: () =>
                        Navigator.of(sheetContext).pop(controller.text),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: sellerRed,
                      foregroundColor: Colors.white,
                    ),
                    child: const Text('Save'),
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    },
  );
}

class _MessageTemplateCard extends StatelessWidget {
  const _MessageTemplateCard({
    required this.title,
    required this.body,
  });

  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.grey.shade50,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
              TextButton.icon(
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: body));
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('$title copied.')),
                    );
                  }
                },
                icon: const Icon(Icons.copy_all_outlined, size: 18),
                label: const Text('Copy'),
              ),
            ],
          ),
          Text(
            body,
            style: TextStyle(color: Colors.grey.shade700, height: 1.35),
          ),
        ],
      ),
    );
  }
}

class _NotificationInboxCard extends StatelessWidget {
  const _NotificationInboxCard({required this.notification});

  final AppNotification notification;

  @override
  Widget build(BuildContext context) {
    final notifications = context.read<NotificationProvider>();
    final color = switch (notification.type) {
      NotificationType.payment => sellerGreen,
      NotificationType.order => sellerRed,
      NotificationType.message => const Color(0xFF1F6FB5),
      NotificationType.review => Colors.indigo,
      NotificationType.report => Colors.orange,
      NotificationType.system => Colors.blueGrey,
    };

    return InkWell(
      borderRadius: BorderRadius.circular(18),
      onTap: () => notifications.openNotification(notification),
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color:
              notification.read ? Colors.white : color.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: notification.read
                ? Colors.grey.shade200
                : color.withValues(alpha: 0.16),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    notification.title,
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
                Text(
                  formatDateTime(notification.createdAt),
                  style: TextStyle(color: Colors.grey.shade600, fontSize: 12),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              notification.message,
              style: TextStyle(color: Colors.grey.shade700, height: 1.35),
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyStateCard extends StatelessWidget {
  const _EmptyStateCard({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.grey.shade50,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Text(
        text,
        style: TextStyle(color: Colors.grey.shade700),
        textAlign: TextAlign.center,
      ),
    );
  }
}

class _PaymentsFlowSheet extends StatefulWidget {
  const _PaymentsFlowSheet();

  @override
  State<_PaymentsFlowSheet> createState() => _PaymentsFlowSheetState();
}

class _PaymentsFlowSheetState extends State<_PaymentsFlowSheet> {
  late final Stream<List<SellerPayout>> _payouts;

  @override
  void initState() {
    super.initState();
    _payouts = SellerPayoutService(
      sessionService: FirebaseSessionService(),
    ).watchPayouts();
  }

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.85,
      builder: (_, controller) => Container(
        padding: const EdgeInsets.all(24),
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
        ),
        child: ListView(
          controller: controller,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Escrow releases and payouts',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            const SizedBox(height: 8),
            const Text(
              'Seller payments follow the marketplace order flow. Do not ship unpaid orders.',
              style: TextStyle(height: 1.35),
            ),
            const SizedBox(height: 18),
            StreamBuilder<List<SellerPayout>>(
              stream: _payouts,
              builder: (context, snapshot) => _SettlementsSection(
                payouts: snapshot.data ?? const <SellerPayout>[],
                isLoading: snapshot.connectionState == ConnectionState.waiting,
                hasError: snapshot.hasError,
              ),
            ),
            const SizedBox(height: 18),
            const _FlowStep(
              icon: Icons.schedule_outlined,
              title: '1. Buyer payment window',
              description:
                  'The buyer has 15 minutes after placing the order to complete payment using the selected payment method.',
            ),
            const _FlowStep(
              icon: Icons.account_balance_wallet_outlined,
              title: '2. Funds held in escrow',
              description:
                  'After payment is confirmed, the order becomes seller action. Funds stay protected until delivery progress is confirmed.',
            ),
            const _FlowStep(
              icon: Icons.local_shipping_outlined,
              title: '3. Seller delivery responsibility',
              description:
                  'The seller must pack the order, hand it to pickup/delivery, and mark delivery steps truthfully in the seller app.',
            ),
            const _FlowStep(
              icon: Icons.payments_outlined,
              title: '4. Payout release',
              description:
                  'Payout is ready only after delivery is confirmed or the marketplace releases escrow.',
            ),
          ],
        ),
      ),
    );
  }
}

/// Live view of the marketplace settlement ledger for this seller.
class _SettlementsSection extends StatelessWidget {
  const _SettlementsSection({
    required this.payouts,
    required this.isLoading,
    required this.hasError,
  });

  final List<SellerPayout> payouts;
  final bool isLoading;
  final bool hasError;

  @override
  Widget build(BuildContext context) {
    final pending = payouts.where((payout) => !payout.isSettled);
    final pendingTotal =
        pending.fold<double>(0, (sum, payout) => sum + payout.netAmount);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Your settlements',
          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
        ),
        const SizedBox(height: 4),
        Text(
          pending.isEmpty
              ? 'Released orders show up here with what the marketplace owes you.'
              : 'TZS ${formatCompact(pendingTotal)} on the way from '
                  '${pending.length} released order'
                  '${pending.length == 1 ? '' : 's'}.',
          style: TextStyle(color: Colors.grey.shade600, height: 1.35),
        ),
        const SizedBox(height: 12),
        if (isLoading && payouts.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (hasError)
          Text(
            'Could not load your settlements. Pull down to retry.',
            style: TextStyle(color: Colors.red.shade700),
          )
        else if (payouts.isEmpty)
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.grey.shade100,
              borderRadius: BorderRadius.circular(16),
            ),
            child: const Text(
              'No payouts yet. Escrow is released once the buyer confirms '
              'delivery or the release window passes.',
              style: TextStyle(height: 1.35),
            ),
          )
        else
          ...payouts.map((payout) => _SettlementTile(payout: payout)),
      ],
    );
  }
}

class _SettlementTile extends StatelessWidget {
  const _SettlementTile({required this.payout});

  final SellerPayout payout;

  @override
  Widget build(BuildContext context) {
    final settled = payout.isSettled;
    final needsAccount =
        payout.status == SellerPayoutStatus.missingPayoutMethod;
    final accent = settled
        ? sellerGreen
        : needsAccount
            ? sellerRed
            : Colors.orange.shade700;

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.grey.shade50,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Order ${payout.orderNumber}',
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
              Text(
                '${payout.currency} ${formatCompact(payout.netAmount)}',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: accent,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            payout.commissionAmount > 0
                ? 'Sale ${payout.currency} ${formatCompact(payout.grossAmount)} '
                    '· marketplace fee ${formatCompact(payout.commissionAmount)}'
                : 'Sale ${payout.currency} ${formatCompact(payout.grossAmount)} '
                    '· no marketplace fee',
            style: TextStyle(color: Colors.grey.shade600, fontSize: 13),
          ),
          if (payout.destinationLabel.isNotEmpty)
            Text(
              'To ${payout.destinationLabel}',
              style: TextStyle(color: Colors.grey.shade600, fontSize: 13),
            ),
          if (needsAccount)
            Text(
              'Add a payout account so the marketplace can send this.',
              style: TextStyle(color: sellerRed, fontSize: 13),
            ),
          if (settled && payout.settlementReference.isNotEmpty)
            Text(
              'Reference ${payout.settlementReference}',
              style: TextStyle(color: Colors.grey.shade600, fontSize: 13),
            ),
          const SizedBox(height: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
            decoration: BoxDecoration(
              color: accent.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Text(
              payout.status.label,
              style: TextStyle(
                color: accent,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FlowStep extends StatelessWidget {
  const _FlowStep({
    required this.icon,
    required this.title,
    required this.description,
  });

  final IconData icon;
  final String title;
  final String description;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            radius: 18,
            backgroundColor: sellerGreen.withValues(alpha: 0.1),
            child: Icon(icon, color: sellerGreen, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 3),
                Text(
                  description,
                  style: TextStyle(
                    color: Colors.grey.shade700,
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ActionTile extends StatelessWidget {
  const _ActionTile({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.onTap,
    this.showDivider = true,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final VoidCallback onTap;
  final bool showDivider;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        ListTile(
          leading: Icon(icon, color: sellerGreen),
          title: Text(title),
          subtitle: Text(subtitle),
          trailing: const Icon(Icons.chevron_right),
          onTap: onTap,
        ),
        if (showDivider)
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16),
            child: Divider(height: 1),
          ),
      ],
    );
  }
}

class ProductHighlightGrid extends StatelessWidget {
  const ProductHighlightGrid({super.key, required this.products});

  final List<ProductItem> products;

  @override
  Widget build(BuildContext context) {
    if (products.isEmpty) {
      return const SizedBox();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Listings snapshot',
          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: 236,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: products.length,
            separatorBuilder: (_, __) => const SizedBox(width: 12),
            itemBuilder: (_, index) {
              final product = products[index];
              final cover =
                  product.media.isNotEmpty ? product.media.first : null;
              return GestureDetector(
                onTap: () => showProductPreview(context, product),
                child: Container(
                  width: 160,
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: Colors.grey.shade200),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Stack(
                        children: [
                          ClipRRect(
                            borderRadius: const BorderRadius.vertical(
                                top: Radius.circular(20)),
                            child: ListingImage(
                              source: cover,
                              height: 120,
                              width: 160,
                            ),
                          ),
                          Positioned(
                            top: 8,
                            left: 8,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: _productStatusColor(product.status)
                                    .withValues(alpha: 0.9),
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: Text(
                                _productStatusLabel(product.status),
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                          child: _SnapshotDetails(product: product),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// Title, then one price line per mode (Rejareja / Jumla with its minimum),
/// each on a single line so long prices never push the card taller.
class _SnapshotDetails extends StatelessWidget {
  const _SnapshotDetails({required this.product});

  final ProductItem product;

  @override
  Widget build(BuildContext context) {
    final retail = product.availableForRetail && product.retailPrice > 0;
    final wholesale =
        product.availableForWholesale && product.wholesalePrice > 0;
    final lines = <Widget>[
      if (retail)
        _SnapshotPrice(
          label: 'Retail',
          price: formatCurrency(product.retailPrice),
        ),
      if (wholesale)
        _SnapshotPrice(
          label: 'Wholesale',
          price: formatCurrency(product.wholesalePrice),
          note: 'Min ${product.wholesaleMinQty}',
        ),
      if (!retail && !wholesale)
        _SnapshotPrice(
          label: product.availableForWholesale ? 'Wholesale' : 'Retail',
          price: formatCurrency(product.displayPrice),
        ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          product.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
        ),
        const Spacer(),
        for (final line in lines.take(2)) line,
      ],
    );
  }
}

class _SnapshotPrice extends StatelessWidget {
  const _SnapshotPrice({required this.label, required this.price, this.note});

  final String label;
  final String price;
  final String? note;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Row(
        children: [
          Text(
            label,
            style: TextStyle(fontSize: 11, color: Colors.grey.shade600),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: Text(
                note == null ? price : '$price · $note',
                maxLines: 1,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: sellerGreen,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

Color _productStatusColor(ProductStatus status) {
  switch (status) {
    case ProductStatus.pending:
      return Colors.orange;
    case ProductStatus.published:
      return sellerGreen;
    case ProductStatus.archived:
      return Colors.grey;
    case ProductStatus.draft:
      return Colors.blueGrey;
  }
}

String _productStatusLabel(ProductStatus status) {
  switch (status) {
    case ProductStatus.pending:
      return 'Under review';
    case ProductStatus.published:
      return 'Live';
    case ProductStatus.archived:
      return 'Paused';
    case ProductStatus.draft:
      return 'Draft';
  }
}

class _OrderDetailSheet extends StatelessWidget {
  const _OrderDetailSheet({required this.order});

  final SellerOrder order;

  @override
  Widget build(BuildContext context) {
    final provider = context.read<OrderProvider>();
    final sellerProfile = context.read<AuthProvider>().profile;
    final primaryActionLabel = switch (order.status) {
      OrderStatus.escrowFunded => 'Mark packed',
      OrderStatus.preparingShipment => 'Mark in transit',
      OrderStatus.outForDelivery => 'Mark delivered',
      OrderStatus.delivered => 'Awaiting release',
      OrderStatus.awaitingPayment => 'Waiting for buyer',
      _ => 'No action',
    };
    Future<void> runAndClose(Future<bool> Function() action) async {
      final ok = await action();
      if (!context.mounted) return;
      if (ok) {
        Navigator.of(context).pop();
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            provider.lastError ?? 'Could not update this order right now.',
          ),
        ),
      );
    }

    final primaryAction = switch (order.status) {
      OrderStatus.escrowFunded => () =>
          runAndClose(() => provider.markPacked(order.id)),
      OrderStatus.preparingShipment => () =>
          runAndClose(() => provider.markInTransit(order.id)),
      OrderStatus.outForDelivery => () =>
          runAndClose(() => provider.markDelivered(order.id)),
      _ => null,
    };
    final steps = [
      OrderStatus.awaitingPayment,
      OrderStatus.escrowFunded,
      OrderStatus.preparingShipment,
      OrderStatus.outForDelivery,
      OrderStatus.delivered,
    ];
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.9,
      builder: (_, controller) {
        return Container(
          padding: const EdgeInsets.all(24),
          decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
          ),
          child: ListView(
            controller: controller,
            children: [
              Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 16),
                decoration: BoxDecoration(
                  color: Colors.grey.shade300,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
              Row(
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Order ID: ${order.orderNumber}',
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 18,
                        ),
                      ),
                      Text(
                        _statusText(order.status),
                        style: TextStyle(
                          color: _statusColor(order.status),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                  const Spacer(),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Row(
                children: steps.asMap().entries.map((entry) {
                  final index = entry.key;
                  final status = entry.value;
                  final reached = _hasReachedOrderStep(order.status, status);
                  return Expanded(
                    child: Column(
                      children: [
                        Row(
                          children: [
                            CircleAvatar(
                              radius: 12,
                              backgroundColor:
                                  reached ? sellerRed : Colors.grey.shade300,
                              child: const Icon(Icons.check,
                                  size: 14, color: Colors.white),
                            ),
                            if (index != steps.length - 1)
                              Expanded(
                                child: Container(
                                  height: 2,
                                  color: reached
                                      ? sellerRed
                                      : Colors.grey.shade300,
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          _statusText(status),
                          style: const TextStyle(fontSize: 10),
                        ),
                      ],
                    ),
                  );
                }).toList(),
              ),
              const SizedBox(height: 16),
              _OrderPaymentFlowNotice(order: order),
              const SizedBox(height: 16),
              _InfoCard(
                title: 'Customer details',
                content: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _InfoRow(
                      label: 'Shipping Address',
                      value: order.shippingAddress,
                    ),
                    _InfoRow(
                      label: 'Buyer',
                      value: order.buyer.name,
                    ),
                    _InfoRow(
                      label: 'Shipping option',
                      value: order.deliveryMethod.isNotEmpty
                          ? order.deliveryMethod
                          : 'Not specified',
                      highlight: true,
                    ),
                    if (order.trackNumber.isNotEmpty)
                      _InfoRow(
                        label: 'Tracking number',
                        value: order.trackNumber,
                      ),
                    if (order.invoiceNumber.isNotEmpty)
                      _InfoRow(
                        label: 'Invoice number',
                        value: order.invoiceNumber,
                      ),
                    _InfoRow(
                      label: 'Payment',
                      value: order.isPaid ? 'Paid' : 'Awaiting payment',
                      highlight: true,
                    ),
                    if (order.isAwaitingBuyerPayment)
                      _InfoRow(
                        label: 'Payment window',
                        value:
                            '${_paymentWindowText(order)} - deadline ${formatDateTime(order.paymentDeadline)}',
                        highlight: true,
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              if (sellerProfile != null && order.buyer.userId.trim().isNotEmpty)
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: () {
                      final chat = context
                          .read<ChatInboxProvider>()
                          .conversationForOrder(
                            order.orderDocumentId,
                            buyerId: order.buyer.userId.trim(),
                          );
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => SellerOrderChatScreen(
                            order: order,
                            seller: sellerProfile,
                            conversationId: chat?.id ?? '',
                          ),
                        ),
                      );
                    },
                    icon: const Icon(Icons.message_outlined),
                    label: Builder(builder: (context) {
                      final unread = context
                          .watch<ChatInboxProvider>()
                          .unreadForOrder(order.orderDocumentId);
                      return Text(
                        unread > 0
                            ? 'Message buyer · $unread new'
                            : 'Message buyer',
                      );
                    }),
                  ),
                ),
              const SizedBox(height: 16),
              _InfoCard(
                title: 'Order detail',
                content: Column(
                  children: [
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: ClipRRect(
                        borderRadius: BorderRadius.circular(16),
                        child: SellerProductImage(
                          source: order.product.image,
                          width: 56,
                          height: 56,
                        ),
                      ),
                      title: Text(order.product.title),
                      subtitle: Text(
                        'Unit: ${order.quantity}',
                        style: TextStyle(color: Colors.grey.shade600),
                      ),
                      trailing: Text(formatCurrency(order.product.price)),
                    ),
                    const Divider(),
                    _SummaryRow(
                      label: 'Unit price',
                      value: formatCurrency(order.product.price),
                    ),
                    _SummaryRow(
                      label: 'Quantity',
                      value: '${order.quantity}',
                    ),
                    const SizedBox(height: 8),
                    _SummaryRow(
                      label: 'Order Total',
                      value: formatCurrency(order.total),
                      bold: true,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              _InfoCard(
                title: 'Evidence',
                content: Column(
                  children: [
                    _ProofInfoTile(proof: order.paymentProof),
                    const Divider(),
                    _ProofInfoTile(proof: order.deliveryProof),
                  ],
                ),
              ),
              const SizedBox(height: 20),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('Close'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ElevatedButton(
                      onPressed: primaryAction,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: sellerRed,
                        foregroundColor: Colors.white,
                      ),
                      child: Text(primaryActionLabel),
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Color _statusColor(OrderStatus status) {
    switch (status) {
      case OrderStatus.awaitingPayment:
        return Colors.orange;
      case OrderStatus.escrowFunded:
      case OrderStatus.preparingShipment:
        return sellerGreen;
      case OrderStatus.outForDelivery:
        return Colors.blueGrey;
      case OrderStatus.completed:
        return Colors.green;
      case OrderStatus.delivered:
        return Colors.indigo;
      default:
        return Colors.grey;
    }
  }

  String _statusText(OrderStatus status) {
    switch (status) {
      case OrderStatus.awaitingPayment:
        return 'Waiting payment';
      case OrderStatus.escrowFunded:
        return 'Escrow funded';
      case OrderStatus.preparingShipment:
        return 'Preparing shipment';
      case OrderStatus.outForDelivery:
        return 'In transit';
      case OrderStatus.delivered:
        return 'Awaiting release';
      case OrderStatus.completed:
        return 'Payout released';
      default:
        return status.name;
    }
  }
}

String _paymentWindowText(SellerOrder order) {
  final remaining = order.paymentTimeRemaining(DateTime.now());
  if (remaining.inSeconds <= 0) {
    return 'Payment window expired';
  }

  var minutes = (remaining.inSeconds / 60).ceil();
  if (minutes < 1) minutes = 1;
  if (minutes > SellerOrder.buyerPaymentWindow.inMinutes) {
    minutes = SellerOrder.buyerPaymentWindow.inMinutes;
  }
  return '$minutes min left to pay';
}

class _OrderPaymentFlowNotice extends StatelessWidget {
  const _OrderPaymentFlowNotice({required this.order});

  final SellerOrder order;

  @override
  Widget build(BuildContext context) {
    final expired = order.isPaymentWindowExpired(DateTime.now());
    final title = switch (order.status) {
      OrderStatus.awaitingPayment =>
        expired ? 'Payment window expired' : 'Waiting for buyer payment',
      OrderStatus.escrowFunded => 'Escrow funded - seller action pending',
      OrderStatus.preparingShipment => 'Escrow funded - prepare delivery',
      OrderStatus.outForDelivery => 'Delivery in progress',
      OrderStatus.delivered => 'Delivered - awaiting escrow release',
      OrderStatus.completed => 'Payout released',
      OrderStatus.disputed => 'Dispute in review',
      OrderStatus.cancelled => 'Order cancelled',
    };
    final description = switch (order.status) {
      OrderStatus.awaitingPayment => expired
          ? 'The buyer did not complete payment within 15 minutes. Do not pack or dispatch this order unless the marketplace confirms payment.'
          : 'The buyer has 15 minutes from order creation to pay. Seller should wait until funds are confirmed in escrow before packing or delivery handoff.',
      OrderStatus.escrowFunded =>
        'Payment is confirmed and funds are held in escrow. Seller should start packing and prepare the handoff.',
      OrderStatus.preparingShipment =>
        'Payment is held in escrow. Seller is responsible to pack the exact order and hand it to pickup or delivery.',
      OrderStatus.outForDelivery =>
        'Keep facilitating delivery and update the order only when the package is genuinely handed over or delivered.',
      OrderStatus.delivered =>
        'Delivery is marked complete. Payout remains held until buyer confirmation or marketplace escrow release.',
      OrderStatus.completed =>
        'Escrow has been released to the seller payout channel.',
      OrderStatus.disputed =>
        'Provide delivery and payment evidence while marketplace support reviews this order.',
      OrderStatus.cancelled =>
        'No seller fulfilment is required for this order.',
    };
    final color = switch (order.status) {
      OrderStatus.awaitingPayment => expired ? sellerRed : Colors.orange,
      OrderStatus.escrowFunded => sellerGreen,
      OrderStatus.preparingShipment => sellerGreen,
      OrderStatus.outForDelivery => Colors.blueGrey,
      OrderStatus.delivered => Colors.indigo,
      OrderStatus.completed => sellerGreen,
      OrderStatus.disputed => sellerRed,
      _ => Colors.grey,
    };
    final icon = switch (order.status) {
      OrderStatus.awaitingPayment => Icons.schedule_outlined,
      OrderStatus.escrowFunded => Icons.payments_outlined,
      OrderStatus.preparingShipment => Icons.inventory_2_outlined,
      OrderStatus.outForDelivery => Icons.local_shipping_outlined,
      OrderStatus.delivered => Icons.verified_outlined,
      OrderStatus.completed => Icons.payments_outlined,
      OrderStatus.disputed => Icons.report_problem_outlined,
      _ => Icons.info_outline,
    };

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: color.withValues(alpha: 0.18)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            backgroundColor: color.withValues(alpha: 0.14),
            child: Icon(icon, color: color),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: color,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  description,
                  style: TextStyle(
                    color: Colors.grey.shade800,
                    height: 1.35,
                  ),
                ),
                if (order.isAwaitingBuyerPayment) ...[
                  const SizedBox(height: 8),
                  Text(
                    _paymentWindowText(order),
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _InfoCard extends StatelessWidget {
  const _InfoCard({required this.title, required this.content});

  final String title;
  final Widget content;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.grey.shade50,
        borderRadius: BorderRadius.circular(24),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: 16,
            ),
          ),
          const SizedBox(height: 12),
          content,
        ],
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({
    required this.label,
    required this.value,
    this.highlight = false,
  });

  final String label;
  final String value;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(color: Colors.grey.shade600, fontSize: 12),
          ),
          Text(
            value,
            style: TextStyle(
              fontWeight: highlight ? FontWeight.bold : FontWeight.w500,
              color: highlight ? sellerRed : sellerBlack,
            ),
          ),
        ],
      ),
    );
  }
}

class _SummaryRow extends StatelessWidget {
  const _SummaryRow({
    required this.label,
    required this.value,
    this.bold = false,
  });

  final String label;
  final String value;
  final bool bold;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Text(
            label,
            style: TextStyle(
              color: Colors.grey.shade600,
              fontWeight: bold ? FontWeight.bold : FontWeight.normal,
            ),
          ),
          const Spacer(),
          Text(
            value,
            style: TextStyle(
              fontWeight: bold ? FontWeight.bold : FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class OrdersPage extends StatefulWidget {
  const OrdersPage({super.key});

  @override
  State<OrdersPage> createState() => _OrdersPageState();
}

class _OrdersPageState extends State<OrdersPage> {
  int _tabIndex = 0;

  List<SellerOrder> _filterOrders(List<SellerOrder> orders) {
    switch (_tabIndex) {
      case 1:
        return orders
            .where((o) => o.status == OrderStatus.awaitingPayment)
            .toList();
      case 2:
        return orders
            .where((o) =>
                o.status == OrderStatus.escrowFunded ||
                o.status == OrderStatus.preparingShipment ||
                o.status == OrderStatus.outForDelivery)
            .toList();
      case 3:
        return orders
            .where((o) =>
                o.status == OrderStatus.completed ||
                o.status == OrderStatus.delivered)
            .toList();
      default:
        return orders;
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<OrderProvider>();
    final orders = provider.orders;
    final filtered = _filterOrders(orders);
    final tabs = ['All orders', 'Pending', 'Shipping', 'Completed'];
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const _SectionHeader(title: 'Orders'),
        const SizedBox(height: 12),
        Container(
          height: 44,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(30),
          ),
          child: Row(
            children: List.generate(
              tabs.length,
              (index) => Expanded(
                child: InkWell(
                  borderRadius: BorderRadius.circular(30),
                  onTap: () => setState(() => _tabIndex = index),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 250),
                    margin: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: _tabIndex == index
                          ? sellerRed.withOpacity(0.12)
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(24),
                    ),
                    child: Center(
                      child: Text(
                        tabs[index],
                        style: TextStyle(
                            color: _tabIndex == index
                                ? sellerRed
                                : Colors.grey.shade600,
                            fontWeight: FontWeight.w600,
                            fontSize: koScreenWidth(12, context)),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        if (provider.isLoading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 32),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (provider.lastError != null)
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Text(
              provider.lastError!,
              style: TextStyle(color: Colors.grey.shade700),
            ),
          )
        else if (filtered.isEmpty)
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(20),
            ),
            child: const Text(
              'No orders found for this seller yet.',
              textAlign: TextAlign.center,
            ),
          ),
        ...filtered.map(
          (order) => _OrderCard(
            order: order,
            onTap: () => _showOrderDetailSheet(context, order),
          ),
        ),
      ],
    );
  }
}

class _OrderCard extends StatelessWidget {
  const _OrderCard({required this.order, required this.onTap});

  final SellerOrder order;
  final VoidCallback onTap;

  Color _statusColor(OrderStatus status) {
    switch (status) {
      case OrderStatus.awaitingPayment:
        return Colors.orange;
      case OrderStatus.escrowFunded:
        return sellerGreen;
      case OrderStatus.preparingShipment:
      case OrderStatus.outForDelivery:
        return Colors.blueGrey;
      case OrderStatus.completed:
        return Colors.green;
      case OrderStatus.delivered:
        return Colors.indigo;
      case OrderStatus.disputed:
        return sellerRed;
      default:
        return Colors.grey;
    }
  }

  String _statusText(OrderStatus status) {
    switch (status) {
      case OrderStatus.awaitingPayment:
        return 'Waiting payment';
      case OrderStatus.escrowFunded:
        return 'Escrow funded';
      case OrderStatus.preparingShipment:
        return 'Preparing shipment';
      case OrderStatus.outForDelivery:
        return 'Shipping';
      case OrderStatus.delivered:
        return 'Awaiting release';
      case OrderStatus.completed:
        return 'Payout released';
      case OrderStatus.disputed:
        return 'Dispute';
      default:
        return status.name;
    }
  }

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(22),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(0.04),
              blurRadius: 8,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: SellerProductImage(
                source: order.product.image,
                width: 56,
                height: 56,
                fit: BoxFit.cover,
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
                          order.product.title,
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        formatCurrency(order.total),
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: koScreenWidth(14, context),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    order.orderNumber,
                    style: TextStyle(
                      color: Colors.grey.shade500,
                      fontSize: koScreenWidth(12, context),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Wrap(
                    spacing: 4,
                    runSpacing: 4,
                    children: [
                      _BadgeChip(
                        label: order.isDirect
                            ? directOrderLabel(order)
                            : _statusText(order.status),
                        color: order.isDirect
                            ? directOrderColor(order)
                            : _statusColor(order.status),
                      ),
                      if (order.awaitsPaymentConfirmation)
                        const _BadgeChip(
                          label: paymentToConfirmBadge,
                          color: sellerRed,
                        ),
                      if (order.isAwaitingBuyerPayment)
                        _BadgeChip(
                          label: _paymentWindowText(order),
                          color: order.isPaymentWindowExpired(DateTime.now())
                              ? sellerRed
                              : Colors.orange,
                          light: true,
                        ),
                      _BadgeChip(
                        label: order.buyer.name,
                        color: Colors.blueGrey,
                        light: true,
                      ),
                      if (order.hasUnreadUpdates)
                        _BadgeChip(
                          label: 'New update',
                          color: sellerRed,
                          light: true,
                        ),
                      if (order.trackNumber.isNotEmpty)
                        _BadgeChip(
                          label: order.trackNumber,
                          color: Colors.blue,
                          light: true,
                        )
                      else if (order.deliveryMethod.isNotEmpty)
                        _BadgeChip(
                          label: order.deliveryMethod,
                          color: Colors.blue,
                          light: true,
                        ),
                    ],
                  ),
                ],
              ),
            ),
            const Icon(Icons.more_vert, color: Colors.grey),
          ],
        ),
      ),
    );
  }
}

class _BadgeChip extends StatelessWidget {
  const _BadgeChip({
    required this.label,
    required this.color,
    this.light = false,
  });

  final String label;
  final Color color;
  final bool light;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: light ? color.withOpacity(0.12) : color.withOpacity(0.18),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: light ? color : color.darken(0.1),
          fontSize: koScreenWidth(10, context),
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class ShippingPage extends StatelessWidget {
  const ShippingPage({super.key});

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<OrderProvider>();
    final orders = provider.orders;
    final shippingOrders = orders
        .where((order) =>
            order.status == OrderStatus.escrowFunded ||
            order.status == OrderStatus.preparingShipment ||
            order.status == OrderStatus.outForDelivery ||
            order.status == OrderStatus.delivered)
        .toList();

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const _SectionHeader(title: 'Delivery & Shipping'),
        const SizedBox(height: 12),
        const _ShippingResponsibilityBanner(),
        const SizedBox(height: 12),
        if (provider.isLoading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 32),
            child: Center(child: CircularProgressIndicator()),
          ),
        ...shippingOrders.map(
          (order) => _ShippingCard(order: order),
        ),
        if (!provider.isLoading && shippingOrders.isEmpty)
          Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(20),
            ),
            child: const Center(
              child: Text('No packages in transit right now.'),
            ),
          ),
      ],
    );
  }
}

class _ShippingResponsibilityBanner extends StatelessWidget {
  const _ShippingResponsibilityBanner();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: sellerGreen.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: sellerGreen.withValues(alpha: 0.16)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.local_shipping_outlined, color: sellerGreen),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              context.watch<CreditProvider>().enabled
                  ? 'Hapa unaona oda ulizokubali. Mnunuzi anakulipa wewe moja kwa moja anapopokea mzigo.'
                  : 'Only paid escrow orders should be fulfilled. Seller is responsible for packing, handoff, and truthful delivery updates.',
              style: const TextStyle(height: 1.35),
            ),
          ),
        ],
      ),
    );
  }
}

class _ShippingCard extends StatelessWidget {
  const _ShippingCard({required this.order});

  final SellerOrder order;

  @override
  Widget build(BuildContext context) {
    final label = order.isDirect
        ? switch (order.status) {
            OrderStatus.escrowFunded => 'Nimefunga mzigo',
            OrderStatus.preparingShipment => 'Mzigo uko njiani',
            OrderStatus.outForDelivery => 'Mzigo umefika, nimelipwa',
            _ => 'Umefika',
          }
        : switch (order.status) {
            OrderStatus.escrowFunded => 'Mark packed',
            OrderStatus.preparingShipment => 'Mark in transit',
            OrderStatus.outForDelivery => 'Mark delivered',
            _ => 'Delivered',
          };
    Future<void> run(Future<bool> Function() action) async {
      final ok = await action();
      if (ok || !context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            context.read<OrderProvider>().lastError ??
                'Could not update this order right now.',
          ),
        ),
      );
    }

    final action = switch (order.status) {
      OrderStatus.escrowFunded => () =>
          run(() => context.read<OrderProvider>().markPacked(order.id)),
      OrderStatus.preparingShipment => () =>
          run(() => context.read<OrderProvider>().markInTransit(order.id)),
      OrderStatus.outForDelivery => () =>
          run(() => context.read<OrderProvider>().markDelivered(order.id)),
      _ => null,
    };
    final steps = [
      OrderStatus.escrowFunded,
      OrderStatus.preparingShipment,
      OrderStatus.outForDelivery,
      OrderStatus.delivered,
    ];
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              order.product.title,
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 4),
            Text(
              '${order.buyer.name} - ${order.shippingAddress}',
              style: TextStyle(color: Colors.grey.shade600, fontSize: 12),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 8),
            Row(
              children: steps
                  .map(
                    (status) => Expanded(
                      child: Column(
                        children: [
                          CircleAvatar(
                            radius: 10,
                            backgroundColor:
                                _hasReachedOrderStep(order.status, status)
                                    ? sellerGreen
                                    : Colors.grey.shade300,
                            child: const SizedBox(),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            _statusLabel(status),
                            style: TextStyle(
                              fontSize: 10,
                              color: Colors.grey.shade600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                  .toList(),
            ),
            const SizedBox(height: 12),
            Text(
              order.isDirect
                  ? 'Mnunuzi atakulipa wewe moja kwa moja anapopokea mzigo. Bonyeza hatua inayofuata pale tu inapokuwa imefanyika kweli.'
                  : order.status == OrderStatus.escrowFunded
                      ? 'Escrow is funded. Start preparing the package and mark collected only after courier or pickup handoff.'
                      : order.status == OrderStatus.preparingShipment
                          ? 'Escrow is funded. Pack the order and mark collected only after courier/pickup handoff.'
                          : order.status == OrderStatus.outForDelivery
                              ? 'Keep delivery moving and mark delivered only after the buyer receives the package.'
                              : 'Delivery is confirmed; payout release depends on buyer or marketplace confirmation.',
              style: TextStyle(color: Colors.grey.shade700, height: 1.35),
            ),
            const SizedBox(height: 12),
            ElevatedButton.icon(
              onPressed: action,
              icon: Icon(
                order.status == OrderStatus.preparingShipment
                    ? Icons.inventory_2_outlined
                    : Icons.local_shipping_outlined,
              ),
              label: Text(label),
            ),
          ],
        ),
      ),
    );
  }

  String _statusLabel(OrderStatus status) {
    switch (status) {
      case OrderStatus.escrowFunded:
        return order.isDirect ? 'Imekubaliwa' : 'Escrow';
      case OrderStatus.preparingShipment:
        return 'Packing';
      case OrderStatus.outForDelivery:
        return 'In transit';
      case OrderStatus.delivered:
        return 'Delivered';
      default:
        return status.name;
    }
  }
}

class AccountSection extends StatelessWidget {
  const AccountSection({super.key});

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthProvider>();
    final products = context.watch<ProductProvider>().products;
    final profile = auth.profile;
    final channels = profile?.paymentChannels ?? [];

    // Laid out like a social profile, which sellers already know how to
    // read: name bar, photo beside the numbers, bio, buttons, then the grid.
    return ColoredBox(
      color: Colors.white,
      child: Column(
        children: [
          _ProfileTopBar(auth: auth, profile: profile),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.only(bottom: 24),
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                  child: _AccountHeader(
                    profile: profile,
                    listingCount: products.length,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
                  child: _AccountActions(auth: auth, profile: profile),
                ),
                const SizedBox(height: 18),
                _PaymentMethods(channels: channels, auth: auth),
                const SizedBox(height: 14),
                StoreReviewsSection(
                  sellerIds: profile?.productSellerIds ?? const [],
                ),
                const SizedBox(height: 10),
                ListingManager(products: products),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

String _storeTitle(SellerProfile? profile) {
  final name = profile?.storeName.trim() ?? '';
  return name.isEmpty ? 'Kariakoo Seller' : name;
}

void _openSellerSettings(
  BuildContext context,
  AuthProvider auth,
  SellerProfile? profile,
) {
  Navigator.of(context).push(
    MaterialPageRoute(
      builder: (_) => _SettingsScreen(auth: auth, profile: profile),
    ),
  );
}

Future<void> _openAccountSwitcher(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    builder: (sheetContext) {
      final auth = sheetContext.read<AuthProvider>();
      Future<void> signOut() async {
        await auth.logout();
        if (!sheetContext.mounted) return;
        Navigator.of(sheetContext).pop();
        Navigator.of(sheetContext).pushAndRemoveUntil(
          MaterialPageRoute(builder: (_) => const LoginScreen()),
          (route) => false,
        );
      }

      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.grey.shade300,
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              const SizedBox(height: 16),
              ListTile(
                leading: const Icon(Icons.switch_account_outlined),
                title: const Text('Switch seller account'),
                subtitle: const Text(
                  'Go back to login and sign in with another seller account on this device.',
                ),
                onTap: signOut,
              ),
              ListTile(
                leading: const Icon(Icons.logout, color: sellerRed),
                title: const Text('Logout'),
                onTap: signOut,
              ),
            ],
          ),
        ),
      );
    },
  );
}

/// The bar above the profile: store name on the left (tap to switch
/// account), add a product and the menu on the right.
class _ProfileTopBar extends StatelessWidget {
  const _ProfileTopBar({required this.auth, required this.profile});

  final AuthProvider auth;
  final SellerProfile? profile;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 4, 0),
      child: Row(
        children: [
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () => _openAccountSwitcher(context),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          _storeTitle(profile),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                            color: sellerBlack,
                          ),
                        ),
                      ),
                      const Icon(Icons.keyboard_arrow_down_rounded, size: 24),
                    ],
                  ),
                ),
              ),
            ),
          ),
          IconButton(
            tooltip: 'Add product',
            icon: const Icon(Icons.add_box_outlined, size: 28),
            color: sellerBlack,
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const NewProductScreen(),
              ),
            ),
          ),
          IconButton(
            tooltip: 'Settings',
            icon: const Icon(Icons.menu_rounded, size: 28),
            color: sellerBlack,
            onPressed: () => _openSellerSettings(context, auth, profile),
          ),
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    return Text(
      title,
      style: const TextStyle(
        fontSize: 20,
        fontWeight: FontWeight.bold,
      ),
    );
  }
}

class _ProfileStat extends StatelessWidget {
  const _ProfileStat({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    // The numbers sit beside the photo, so their text may grow only a
    // little with the phone's font setting before it is scaled to fit.
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.15,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                value,
                maxLines: 1,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: sellerBlack,
                ),
              ),
            ),
            const SizedBox(height: 2),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                label,
                maxLines: 1,
                style: const TextStyle(fontSize: 13, color: sellerBlack),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AccountHeader extends StatelessWidget {
  const _AccountHeader({
    required this.profile,
    required this.listingCount,
  });

  final SellerProfile? profile;
  final int listingCount;

  Future<void> _onAvatarTap(BuildContext context) async {
    final auth = context.read<AuthProvider>();
    final seller = auth.profile;
    if (seller == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Seller profile is not ready yet. Try again shortly.'),
        ),
      );
      return;
    }

    final source = await _pickImageSource(context);
    if (source == null || !context.mounted) return;

    try {
      final picker = ImagePicker();
      final picked = await picker.pickImage(
        source: source,
        imageQuality: 90,
        maxWidth: 1600,
        maxHeight: 1600,
      );
      if (picked == null || !context.mounted) return;

      final croppedFile = await _cropLogo(context, picked.path);
      final imageFile = File(croppedFile?.path ?? picked.path);

      if (!context.mounted) return;
      final navigator = Navigator.of(context, rootNavigator: true);
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => const Center(child: CircularProgressIndicator()),
      );

      try {
        await auth.uploadProfileImage(imageFile);
      } finally {
        if (navigator.canPop()) {
          navigator.pop();
        }
      }

      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Seller logo updated.')),
      );
    } on FirebaseSessionException catch (error) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error.message)),
      );
    } on PlatformException catch (error) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            error.message ?? 'Could not open images on this device.',
          ),
        ),
      );
    } on FirebaseStorageUploadException catch (error) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error.message)),
      );
    } catch (_) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Failed to update seller logo. Try again.'),
        ),
      );
    }
  }

  Future<ImageSource?> _pickImageSource(BuildContext context) {
    return showModalBottomSheet<ImageSource>(
      context: context,
      builder: (sheetContext) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.grey.shade300,
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                const SizedBox(height: 16),
                const Text(
                  'Update seller logo',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 8),
                ListTile(
                  leading: const CircleAvatar(
                    backgroundColor: Color(0x1A0B7A5F),
                    child:
                        Icon(Icons.photo_library_outlined, color: sellerGreen),
                  ),
                  title: const Text('Choose from gallery'),
                  onTap: () =>
                      Navigator.of(sheetContext).pop(ImageSource.gallery),
                ),
                ListTile(
                  leading: const CircleAvatar(
                    backgroundColor: Color(0x1AFF6B6B),
                    child: Icon(Icons.photo_camera_outlined, color: sellerRed),
                  ),
                  title: const Text('Take a photo'),
                  onTap: () =>
                      Navigator.of(sheetContext).pop(ImageSource.camera),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<CroppedFile?> _cropLogo(
      BuildContext context, String sourcePath) async {
    try {
      return await ImageCropper().cropImage(
        sourcePath: sourcePath,
        maxWidth: 1200,
        maxHeight: 1200,
        compressQuality: 90,
        aspectRatio: const CropAspectRatio(ratioX: 1, ratioY: 1),
        uiSettings: [
          AndroidUiSettings(
            toolbarTitle: 'Crop Logo',
            toolbarColor: sellerRed,
            toolbarWidgetColor: Colors.white,
            activeControlsWidgetColor: sellerRed,
            hideBottomControls: false,
            lockAspectRatio: true,
            initAspectRatio: CropAspectRatioPreset.square,
          ),
          IOSUiSettings(
            title: 'Crop Logo',
            aspectRatioLockEnabled: true,
            resetAspectRatioEnabled: false,
          ),
        ],
      );
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  static const double _avatarSize = 82;

  Widget _initialsAvatar(String initials) {
    return CircleAvatar(
      radius: _avatarSize / 2,
      backgroundColor: sellerGreen.withValues(alpha: 0.15),
      child: Text(
        initials,
        style: const TextStyle(
          fontSize: 30,
          fontWeight: FontWeight.bold,
          color: sellerGreen,
        ),
      ),
    );
  }

  Widget _buildAvatar(String initials) {
    final avatarUrl = profile?.avatarUrl.trim() ?? '';
    if (avatarUrl.isEmpty) return _initialsAvatar(initials);
    return ClipOval(
      child: CachedNetworkImage(
        imageUrl: avatarUrl,
        width: _avatarSize,
        height: _avatarSize,
        fit: BoxFit.cover,
        placeholder: (_, __) => _initialsAvatar(initials),
        errorWidget: (_, __, ___) => _initialsAvatar(initials),
      ),
    );
  }

  Widget _infoLine(IconData icon, String text) {
    return Padding(
      padding: const EdgeInsets.only(top: 3),
      child: Row(
        children: [
          Icon(icon, size: 15, color: Colors.grey.shade700),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 14, color: sellerBlack),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final title = _storeTitle(profile);
    final initials = title.characters.first.toUpperCase();
    final active = profile?.sellerStatus != false;
    final businessType = profile?.businessType.trim() ?? '';
    final bio = profile?.bio.trim() ?? '';
    // The bio a new account starts with is a writing prompt, not a bio.
    final showBio = bio.isNotEmpty && bio != _defaultBio;
    final phone = profile?.phoneNumber.trim() ?? '';
    final email = profile?.email.trim() ?? '';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Semantics(
              button: true,
              label: 'Change store photo',
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: () => _onAvatarTap(context),
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: sellerGreen, width: 2),
                      ),
                      child: _buildAvatar(initials),
                    ),
                    Positioned(
                      bottom: 0,
                      right: 0,
                      child: Container(
                        padding: const EdgeInsets.all(5),
                        decoration: BoxDecoration(
                          color: sellerGreen,
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 2),
                        ),
                        child: const Icon(
                          Icons.camera_alt_rounded,
                          size: 13,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Row(
                children: [
                  Expanded(
                    child: _ProfileStat(
                      label: 'Listings',
                      value: '$listingCount',
                    ),
                  ),
                  Expanded(
                    child: _ProfileStat(
                      label: 'Followers',
                      value: _compactNumber(profile?.followerCount ?? 0),
                    ),
                  ),
                  Expanded(
                    // Buyers rate the store when an order arrives; those
                    // reviews are the rating. Product ratings are the
                    // fallback until they load.
                    child: FutureBuilder<StoreReviewSummary>(
                      future: loadStoreReviewSummary(
                        profile?.productSellerIds ?? const [],
                      ),
                      builder: (context, snapshot) {
                        final rating = snapshot.data?.average ??
                            context.watch<ProductProvider>().averageRating;
                        return _ProfileStat(
                          label: 'Rating',
                          value:
                              rating == null ? '–' : rating.toStringAsFixed(1),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w800,
            color: sellerBlack,
          ),
        ),
        if (businessType.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Text(
              businessType,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 14, color: Colors.grey.shade600),
            ),
          ),
        if (showBio)
          Padding(
            padding: const EdgeInsets.only(top: 3),
            child: Text(
              bio,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 14, color: sellerBlack),
            ),
          ),
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Row(
            children: [
              Icon(
                active ? Icons.verified_rounded : Icons.pause_circle_outline,
                size: 15,
                color: active ? sellerGreen : Colors.grey.shade600,
              ),
              const SizedBox(width: 6),
              Text(
                active ? 'Active seller' : 'Inactive',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: active ? sellerGreen : Colors.grey.shade700,
                ),
              ),
            ],
          ),
        ),
        if (phone.isNotEmpty) _infoLine(Icons.phone_outlined, phone),
        if (email.isNotEmpty) _infoLine(Icons.mail_outline, email),
      ],
    );
  }
}

const _defaultBio = 'Let customers know what makes your store special.';

class _AddChannelSheet extends StatefulWidget {
  const _AddChannelSheet();

  @override
  State<_AddChannelSheet> createState() => _AddChannelSheetState();
}

class _AccountActions extends StatelessWidget {
  const _AccountActions({
    required this.auth,
    required this.profile,
  });

  final AuthProvider auth;
  final SellerProfile? profile;

  @override
  Widget build(BuildContext context) {
    final creditOn = context.watch<CreditProvider>().enabled;
    return Row(
      children: [
        Expanded(
          child: _ProfileButton(
            label: 'Edit profile',
            onTap: () => _showEditProfileSheet(context, auth, profile),
          ),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: _ProfileButton(
            label: 'Contact',
            onTap: () => _showContactSheet(context, profile),
          ),
        ),
        if (creditOn) ...[
          const SizedBox(width: 6),
          Expanded(
            child: _ProfileButton(
              label: context.watch<CreditProvider>().usesOweLimit
                  ? 'Ada'
                  : 'Salio',
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const CreditScreen()),
              ),
            ),
          ),
        ],
      ],
    );
  }

  void _showEditProfileSheet(
    BuildContext context,
    AuthProvider auth,
    SellerProfile? profile,
  ) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _EditProfileSheet(
        auth: auth,
        profile: profile,
      ),
    );
  }

  void _showContactSheet(BuildContext context, SellerProfile? profile) {
    showModalBottomSheet(
      context: context,
      useSafeArea: true,
      builder: (_) => _ContactSheet(profile: profile),
    );
  }
}

class _SettingsScreen extends StatelessWidget {
  const _SettingsScreen({
    required this.auth,
    required this.profile,
  });

  final AuthProvider auth;
  final SellerProfile? profile;

  void _openEditProfileSheet(BuildContext context) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _EditProfileSheet(
        auth: auth,
        profile: profile,
      ),
    );
  }

  void _openContactSheet(BuildContext context) {
    showModalBottomSheet(
      context: context,
      useSafeArea: true,
      builder: (_) => _ContactSheet(profile: profile),
    );
  }

  void _openGeneralStatement(
    BuildContext context,
    NotificationProvider notifications,
  ) {
    showModalBottomSheet(
      context: context,
      useSafeArea: true,
      builder: (_) => _GeneralStatementSheet(
        profile: profile,
        unreadNotifications: notifications.unreadCount,
      ),
    );
  }

  Future<void> _logout(BuildContext context) async {
    await auth.logout();
    if (!context.mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const LoginScreen()),
      (route) => false,
    );
  }

  Future<void> _openPrivacyPolicy(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final uri = Uri.parse(kPrivacyPolicyUrl);
    if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Could not open the privacy policy.')),
      );
    }
  }

  /// Required by App Store Review 5.1.1(v) and Google Play. The backend
  /// refuses while buyer money is still in escrow or a payout is owed, and
  /// says why, so the seller is never silently removed mid-trade.
  Future<void> _deleteAccount(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    final service = AccountDeletionService(
      sessionService: FirebaseSessionService(),
    );

    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const Center(child: CircularProgressIndicator()),
    );

    AccountDeletionCheck check;
    try {
      check = await service.check();
    } on AccountDeletionException catch (error) {
      navigator.pop();
      messenger.showSnackBar(SnackBar(content: Text(error.message)));
      return;
    }
    navigator.pop();
    if (!context.mounted) return;

    if (!check.canDelete) {
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Account cannot be deleted yet'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final blocker in check.blockers)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text('\u2022 $blocker'),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('OK'),
            ),
          ],
        ),
      );
      return;
    }

    final confirmed = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('Delete account'),
            content: const Text(
              'This permanently removes your seller account, your payout '
              'accounts and your access to this app. Your listings are '
              'withdrawn from the marketplace.\n\n'
              'Completed order records are kept for accounting and dispute '
              'purposes, as the law requires.\n\n'
              'This cannot be undone.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: const Text('Cancel'),
              ),
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(true),
                style: TextButton.styleFrom(foregroundColor: sellerRed),
                child: const Text('Delete permanently'),
              ),
            ],
          ),
        ) ??
        false;

    if (!confirmed || !context.mounted) return;

    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const Center(child: CircularProgressIndicator()),
    );
    try {
      await service.deleteAccount();
      await auth.logout();
      navigator.pop();
      navigator.pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const LoginScreen()),
        (route) => false,
      );
      messenger.showSnackBar(
        const SnackBar(content: Text('Your account has been deleted.')),
      );
    } on AccountDeletionException catch (error) {
      navigator.pop();
      messenger.showSnackBar(SnackBar(content: Text(error.message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final notifications = context.watch<NotificationProvider>();

    return Scaffold(
      backgroundColor: const Color(0xfff5f5f5),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: const Text(
          'Settings',
          style: TextStyle(color: sellerBlack, fontWeight: FontWeight.bold),
        ),
        iconTheme: const IconThemeData(color: sellerBlack),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(24),
            ),
            child: Row(
              children: [
                CircleAvatar(
                  radius: 28,
                  backgroundColor: sellerGreen.withValues(alpha: 0.12),
                  child: Text(
                    (profile?.displayName.isNotEmpty == true
                            ? profile!.displayName.characters.first
                            : 'S')
                        .toUpperCase(),
                    style: const TextStyle(
                      color: sellerGreen,
                      fontSize: 22,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        profile?.storeName.isNotEmpty == true
                            ? profile!.storeName
                            : 'Kariakoo Seller',
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 18,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        profile?.phoneNumber.isNotEmpty == true
                            ? profile!.phoneNumber
                            : 'Seller account',
                        style: TextStyle(color: Colors.grey.shade600),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Container(
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(24),
            ),
            child: Column(
              children: [
                _SettingsTile(
                  icon: Icons.person_outline,
                  iconColor: const Color(0xffE9A62B),
                  title: 'Seller Account',
                  subtitle: 'Profile and business details',
                  onTap: () => _openEditProfileSheet(context),
                ),
                _SettingsTile(
                  icon: Icons.description_outlined,
                  iconColor: const Color(0xff6E8EFB),
                  title: 'General Statement',
                  subtitle: 'Store activity and setup overview',
                  onTap: () => _openGeneralStatement(context, notifications),
                ),
                _SettingsTile(
                  icon: Icons.notifications_none_rounded,
                  iconColor: const Color(0xffF08A8A),
                  title: 'Notifications',
                  subtitle: notifications.unreadCount == 0
                      ? 'No unread alerts'
                      : '${notifications.unreadCount} unread alerts',
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const SellerNotificationsScreen(),
                    ),
                  ),
                ),
                _SettingsTile(
                  icon: Icons.language_outlined,
                  iconColor: const Color(0xff6BC7B8),
                  title: 'Language',
                  subtitle: 'English',
                  onTap: () {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Language settings will be added soon.'),
                      ),
                    );
                  },
                ),
                _SettingsTile(
                  icon: Icons.help_outline,
                  iconColor: const Color(0xffF2B84B),
                  title: 'Seller Help Center',
                  subtitle: 'Support and contact channels',
                  onTap: () => _openContactSheet(context),
                ),
                _SettingsTile(
                  icon: Icons.info_outline,
                  iconColor: const Color(0xff84A4FF),
                  title: 'About',
                  subtitle: 'Kariakoo Online Seller App',
                  onTap: () {
                    showAboutDialog(
                      context: context,
                      applicationName: 'Kariakoo Seller',
                      applicationVersion: '1.0.0',
                      applicationLegalese:
                          'Seller operations app for Kariakoo Online Marketplace.',
                    );
                  },
                ),
                _SettingsTile(
                  icon: Icons.privacy_tip_outlined,
                  iconColor: const Color(0xff84A4FF),
                  title: 'Privacy Policy',
                  subtitle: 'How Kariakoonline handles your data',
                  onTap: () => _openPrivacyPolicy(context),
                ),
                _SettingsTile(
                  icon: Icons.logout_rounded,
                  iconColor: sellerRed,
                  title: 'Log Out',
                  subtitle: 'Sign out from this device',
                  isDestructive: true,
                  onTap: () => _logout(context),
                ),
                _SettingsTile(
                  icon: Icons.delete_forever_outlined,
                  iconColor: sellerRed,
                  title: 'Delete Account',
                  subtitle: 'Permanently remove your store and your data',
                  isDestructive: true,
                  onTap: () => _deleteAccount(context),
                  showDivider: false,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SettingsTile extends StatelessWidget {
  const _SettingsTile({
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.isDestructive = false,
    this.showDivider = true,
  });

  final IconData icon;
  final Color iconColor;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final bool isDestructive;
  final bool showDivider;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        ListTile(
          leading: CircleAvatar(
            radius: 18,
            backgroundColor: iconColor.withValues(alpha: 0.12),
            child: Icon(icon, color: iconColor, size: 18),
          ),
          title: Text(
            title,
            style: TextStyle(
              fontWeight: FontWeight.w600,
              color: isDestructive ? sellerRed : sellerBlack,
            ),
          ),
          subtitle: Text(subtitle),
          trailing: Icon(
            Icons.chevron_right,
            color: Colors.grey.shade500,
          ),
          onTap: onTap,
        ),
        if (showDivider)
          Divider(
            height: 1,
            indent: 68,
            endIndent: 16,
            color: Colors.grey.shade100,
          ),
      ],
    );
  }
}

class _GeneralStatementSheet extends StatelessWidget {
  const _GeneralStatementSheet({
    required this.profile,
    required this.unreadNotifications,
  });

  final SellerProfile? profile;
  final int unreadNotifications;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'General Statement',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
          ),
          const SizedBox(height: 14),
          _StatementRow(
            label: 'Store',
            value: profile?.storeName.isNotEmpty == true
                ? profile!.storeName
                : 'Kariakoo Seller',
          ),
          _StatementRow(
            label: 'Business type',
            value: profile?.businessType.isNotEmpty == true
                ? profile!.businessType
                : 'General',
          ),
          _StatementRow(
            label: 'Followers',
            value: '${profile?.followerCount ?? 0}',
          ),
          _StatementRow(
            label: 'Notifications',
            value: unreadNotifications == 0
                ? 'No unread alerts'
                : '$unreadNotifications unread alerts',
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: () => Navigator.of(context).pop(),
              style: ElevatedButton.styleFrom(
                backgroundColor: sellerRed,
                foregroundColor: Colors.white,
              ),
              child: const Text('Close'),
            ),
          ),
        ],
      ),
    );
  }
}

class _StatementRow extends StatelessWidget {
  const _StatementRow({
    required this.label,
    required this.value,
  });

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(color: Colors.grey.shade600),
            ),
          ),
          Text(
            value,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }
}

class _ProfileButton extends StatelessWidget {
  const _ProfileButton({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xFFEFEFEF),
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 40),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
            child: Center(
              // Held near its designed size so the buttons in a row match;
              // the box around it still scales down if a label cannot fit.
              child: MediaQuery.withClampedTextScaling(
                maxScaleFactor: 1.1,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    label,
                    maxLines: 1,
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: sellerBlack,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

String _compactNumber(int value) {
  if (value >= 1000000) {
    return '${(value / 1000000).toStringAsFixed(1)}m';
  }
  if (value >= 1000) {
    return '${(value / 1000).toStringAsFixed(1)}k';
  }
  return '$value';
}

class _ContactSheet extends StatelessWidget {
  const _ContactSheet({required this.profile});

  final SellerProfile? profile;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(30)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Seller Contact',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
          ),
          const SizedBox(height: 16),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.phone_outlined),
            title: const Text('Phone'),
            subtitle: Text(profile?.phoneNumber.isNotEmpty == true
                ? profile!.phoneNumber
                : 'No phone available'),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.mail_outline),
            title: const Text('Email'),
            subtitle: Text(profile?.email.isNotEmpty == true
                ? profile!.email
                : 'No email available'),
          ),
        ],
      ),
    );
  }
}

class _EditProfileSheet extends StatefulWidget {
  const _EditProfileSheet({
    required this.auth,
    required this.profile,
  });

  final AuthProvider auth;
  final SellerProfile? profile;

  @override
  State<_EditProfileSheet> createState() => _EditProfileSheetState();
}

class _EditProfileSheetState extends State<_EditProfileSheet> {
  late final TextEditingController _storeController;
  late final TextEditingController _businessTypeController;
  late final TextEditingController _emailController;
  late final TextEditingController _bioController;
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _storeController =
        TextEditingController(text: widget.profile?.storeName ?? '');
    _businessTypeController =
        TextEditingController(text: widget.profile?.businessType ?? '');
    _emailController = TextEditingController(text: widget.profile?.email ?? '');
    _bioController = TextEditingController(text: widget.profile?.bio ?? '');
  }

  @override
  void dispose() {
    _storeController.dispose();
    _businessTypeController.dispose();
    _emailController.dispose();
    _bioController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        left: 24,
        right: 24,
        top: 24,
        bottom: MediaQuery.of(context).viewInsets.bottom + 24,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: Colors.grey.shade300,
              borderRadius: BorderRadius.circular(4),
            ),
          ),
          const SizedBox(height: 16),
          const Text(
            'Edit Seller Profile',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _storeController,
            decoration: const InputDecoration(labelText: 'Store name'),
          ),
          TextField(
            controller: _businessTypeController,
            decoration: const InputDecoration(labelText: 'Business type'),
          ),
          TextField(
            controller: _emailController,
            decoration: const InputDecoration(labelText: 'Email'),
            keyboardType: TextInputType.emailAddress,
          ),
          TextField(
            controller: _bioController,
            decoration: const InputDecoration(labelText: 'Bio'),
            minLines: 2,
            maxLines: 4,
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: sellerRed,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(30),
                ),
              ),
              onPressed: _isSaving ? null : _save,
              child: _isSaving
                  ? const SizedBox(
                      height: 18,
                      width: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Save Profile'),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _save() async {
    setState(() => _isSaving = true);
    await widget.auth.updateProfile(
      displayName: _storeController.text.trim(),
      storeName: _storeController.text.trim(),
      businessType: _businessTypeController.text.trim(),
      email: _emailController.text.trim(),
      bio: _bioController.text.trim(),
    );
    if (!mounted) return;
    Navigator.of(context).pop();
  }
}

class _PaymentMethods extends StatelessWidget {
  const _PaymentMethods({required this.channels, required this.auth});

  final List<PaymentChannel> channels;
  final AuthProvider auth;

  static const double _circle = 62;

  Widget _item({
    required Widget circle,
    required String label,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox(
        width: _circle + 22,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            circle,
            const SizedBox(height: 5),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 12, color: sellerBlack),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final textScale = MediaQuery.textScalerOf(context);
    // Buyers see these at checkout only in direct mode.
    final direct = context.watch<CreditProvider>().enabled;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Payment methods',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: Colors.grey.shade700,
                ),
              ),
              if (direct) ...[
                const SizedBox(height: 2),
                Text(
                  channels.isEmpty
                      ? 'Ongeza njia ya malipo. $buyersSeePaymentMethodNote'
                      : buyersSeePaymentMethodNote,
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.3,
                    color: channels.isEmpty ? sellerRed : Colors.grey.shade600,
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: _circle + 8 + textScale.scale(18),
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 6),
            itemCount: channels.length + 1,
            separatorBuilder: (_, __) => const SizedBox(width: 2),
            itemBuilder: (context, index) {
              if (index == channels.length) {
                return _item(
                  label: 'Add',
                  onTap: () => _openAddChannel(context),
                  circle: Container(
                    width: _circle,
                    height: _circle,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.grey.shade400),
                    ),
                    child: const Icon(Icons.add, color: sellerBlack, size: 28),
                  ),
                );
              }
              final channel = channels[index];
              return _item(
                label: channel.type.shortLabel,
                onTap: () => _showPaymentDetail(context, channel),
                circle: Container(
                  width: _circle,
                  height: _circle,
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: channel.isPrimary
                          ? sellerGreen
                          : Colors.grey.shade300,
                      width: 2,
                    ),
                  ),
                  child: ClipOval(
                    child: Image.asset(
                      _paymentIcon(channel.type),
                      fit: BoxFit.cover,
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  void _openAddChannel(BuildContext context) => _openAddPaymentChannel(context);

  void _showPaymentDetail(BuildContext context, PaymentChannel channel) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _PaymentDetailSheet(channel: channel),
    );
  }
}

String _paymentIcon(PaymentChannelType type) {
  switch (type) {
    case PaymentChannelType.mpesa:
      return 'assets/icons/mpesa-icon.jpg';
    case PaymentChannelType.airtelMoney:
      return 'assets/icons/airtel-icon.jpg';
    case PaymentChannelType.tigopesa:
      return 'assets/icons/tigopesa-icon.jpg';
    default:
      return 'assets/icons/back-icon.jpg';
  }
}

class _PaymentDetailSheet extends StatelessWidget {
  const _PaymentDetailSheet({required this.channel});

  final PaymentChannel channel;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const Text(
                'Payment Details',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
              ),
              const Spacer(),
              IconButton(
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close),
              ),
            ],
          ),
          const SizedBox(height: 16),
          CircleAvatar(
            backgroundColor: Colors.grey.shade100,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(24),
              child: Image.asset(
                _paymentIcon(channel.type),
                width: 64,
                height: 64,
              ),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            channel.displayName,
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
          ),
          const SizedBox(height: 8),
          Text(channel.accountNumber),
          if (channel.instructions.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                channel.instructions,
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.grey.shade600),
              ),
            ),
          const SizedBox(height: 20),
          Row(
            children: [
              Expanded(
                flex: 1,
                child: OutlinedButton(
                  onPressed: () => Navigator.of(context).pop(),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: sellerRed,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(30),
                    ),
                    side: BorderSide(color: Colors.grey.shade300),
                  ),
                  child: const Text('Close'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 3,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: sellerRed,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(30),
                    ),
                  ),
                  onPressed: channel.isPrimary
                      ? null
                      : () async {
                          final messenger = ScaffoldMessenger.of(context);
                          final navigator = Navigator.of(context);
                          try {
                            await context
                                .read<AuthProvider>()
                                .setPrimaryChannel(channel.id);
                            navigator.pop();
                            messenger.showSnackBar(
                              SnackBar(
                                content: Text(
                                  '${channel.displayName} is now your payout '
                                  'account.',
                                ),
                              ),
                            );
                          } catch (error) {
                            messenger.showSnackBar(
                              SnackBar(
                                content: Text(
                                  'Could not set the payout account: $error',
                                ),
                              ),
                            );
                          }
                        },
                  child: Text(
                    channel.isPrimary ? 'Primary account' : 'Make Primary',
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _AddChannelSheetState extends State<_AddChannelSheet> {
  PaymentChannelType _type = PaymentChannelType.mpesa;
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _accountController = TextEditingController();
  final TextEditingController _instructionController = TextEditingController();
  bool _primary = false;
  bool _isSaving = false;
  String? _nameError;
  String? _numberError;
  String? _instructionsError;

  @override
  void dispose() {
    _nameController.dispose();
    _accountController.dispose();
    _instructionController.dispose();
    super.dispose();
  }

  bool _validate(PaymentChannelFormSpec spec) {
    final name = _nameController.text.trim();
    final instructions = _instructionController.text.trim();
    setState(() {
      _nameError = name.length < 2 ? 'Weka ${spec.nameLabel.toLowerCase()}.' : null;
      _numberError =
          validatePaymentAccountNumber(_type, _accountController.text);
      _instructionsError = spec.instructionsRequired && instructions.length < 2
          ? 'Weka ${spec.instructionsLabel.toLowerCase()}.'
          : null;
    });
    return _nameError == null &&
        _numberError == null &&
        _instructionsError == null;
  }

  Future<void> _save(AuthProvider auth, PaymentChannelFormSpec spec) async {
    if (!_validate(spec)) return;
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    setState(() => _isSaving = true);
    final channel = PaymentChannel(
      id: const Uuid().v4(),
      type: _type,
      displayName: _nameController.text.trim(),
      accountNumber: _accountController.text.trim(),
      instructions: _instructionController.text.trim(),
      // The first method a store adds is the one buyers see first.
      isPrimary: _primary || (auth.profile?.paymentChannels.isEmpty ?? false),
    );

    try {
      await auth.addPaymentChannel(channel);
      if (!mounted) return;
      navigator.pop();
      messenger.showSnackBar(
        SnackBar(content: Text('${_type.shortLabel} imehifadhiwa.')),
      );
    } on FirebaseSessionException catch (error) {
      if (!mounted) return;
      messenger.showSnackBar(SnackBar(content: Text(error.message)));
    } catch (_) {
      if (!mounted) return;
      messenger.showSnackBar(
        const SnackBar(
          content: Text('Imeshindikana kuhifadhi. Jaribu tena.'),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.read<AuthProvider>();
    final spec = paymentChannelFormSpec(_type);
    final hasChannels = auth.profile?.paymentChannels.isNotEmpty ?? false;
    return SingleChildScrollView(
      padding: EdgeInsets.only(
        left: 24,
        right: 24,
        top: 16,
        bottom: MediaQuery.of(context).viewInsets.bottom + 24,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.grey.shade300,
                borderRadius: BorderRadius.circular(4),
              ),
            ),
          ),
          const SizedBox(height: 16),
          const Text(
            'Ongeza njia ya malipo',
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w800,
              color: sellerBlack,
            ),
          ),
          if (context.watch<CreditProvider>().enabled) ...[
            const SizedBox(height: 6),
            const Text(
              buyersSeePaymentMethodNote,
              style: TextStyle(fontSize: 14, height: 1.35, color: sellerGray),
            ),
          ],
          const SizedBox(height: 12),
          DropdownButtonFormField<PaymentChannelType>(
            initialValue: _type,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Aina'),
            items: PaymentChannelType.values
                .map(
                  (type) => DropdownMenuItem(
                    value: type,
                    child: Text(
                      type.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                )
                .toList(),
            onChanged: _isSaving
                ? null
                : (value) => setState(() {
                      _type = value!;
                      _nameError = null;
                      _numberError = null;
                      _instructionsError = null;
                    }),
          ),
          TextField(
            controller: _nameController,
            enabled: !_isSaving,
            textCapitalization: TextCapitalization.characters,
            decoration: InputDecoration(
              labelText: spec.nameLabel,
              hintText: spec.nameHint,
              errorText: _nameError,
            ),
          ),
          TextField(
            controller: _accountController,
            enabled: !_isSaving,
            keyboardType:
                spec.numberIsDigits ? TextInputType.phone : TextInputType.text,
            decoration: InputDecoration(
              labelText: spec.numberLabel,
              hintText: spec.numberHint.isEmpty ? null : spec.numberHint,
              errorText: _numberError,
            ),
          ),
          TextField(
            controller: _instructionController,
            enabled: !_isSaving,
            maxLines: 2,
            minLines: 1,
            maxLength: 300,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(
              labelText: spec.instructionsLabel,
              hintText: spec.instructionsHint,
              errorText: _instructionsError,
            ),
          ),
          if (hasChannels)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Iwe njia kuu ya malipo'),
              subtitle: const Text('Wanunuzi wataiona kwanza.'),
              value: _primary,
              onChanged: _isSaving
                  ? null
                  : (value) => setState(() => _primary = value),
            ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: sellerRed,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(30),
                ),
              ),
              onPressed: _isSaving ? null : () => _save(auth, spec),
              child: _isSaving
                  ? const SizedBox(
                      height: 18,
                      width: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        valueColor: AlwaysStoppedAnimation<Color>(
                          Colors.white,
                        ),
                      ),
                    )
                  : const Text('Hifadhi'),
            ),
          ),
        ],
      ),
    );
  }
}

void _openAddPaymentChannel(BuildContext context) {
  showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => const _AddChannelSheet(),
  );
}

void _showOrderDetailSheet(BuildContext context, SellerOrder order) {
  context.read<OrderProvider>().markUpdatesAsRead(order.id);
  showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    // Direct orders have their own sheet: accepting, reaching the buyer and
    // closing the sale share nothing with the escrow steps.
    builder: (_) => order.isDirect
        ? DirectOrderSheet(order: order)
        : _OrderDetailSheet(order: order),
  );
}

bool _hasReachedOrderStep(OrderStatus current, OrderStatus step) {
  switch (step) {
    case OrderStatus.awaitingPayment:
      return true;
    case OrderStatus.escrowFunded:
      return current != OrderStatus.awaitingPayment &&
          current != OrderStatus.cancelled;
    case OrderStatus.preparingShipment:
      return current == OrderStatus.preparingShipment ||
          current == OrderStatus.outForDelivery ||
          current == OrderStatus.delivered ||
          current == OrderStatus.completed ||
          current == OrderStatus.disputed;
    case OrderStatus.outForDelivery:
      return current == OrderStatus.outForDelivery ||
          current == OrderStatus.delivered ||
          current == OrderStatus.completed ||
          current == OrderStatus.disputed;
    case OrderStatus.delivered:
      return current == OrderStatus.delivered ||
          current == OrderStatus.completed;
    case OrderStatus.completed:
      return current == OrderStatus.completed;
    case OrderStatus.disputed:
      return current == OrderStatus.disputed;
    case OrderStatus.cancelled:
      return current == OrderStatus.cancelled;
  }
}

class _ProofInfoTile extends StatelessWidget {
  const _ProofInfoTile({required this.proof});

  final OrderProof proof;

  @override
  Widget build(BuildContext context) {
    final color = switch (proof.status) {
      OrderProofStatus.verified => sellerGreen,
      OrderProofStatus.submitted => Colors.orange,
      OrderProofStatus.rejected => sellerRed,
      OrderProofStatus.missing => Colors.grey,
    };

    final details = [
      if (proof.reference.isNotEmpty) 'Ref: ${proof.reference}',
      if (proof.note.isNotEmpty) proof.note,
      if (proof.submittedAt != null)
        'Submitted ${formatDateTime(proof.submittedAt!)}',
      if (proof.verifiedAt != null)
        'Verified ${formatDateTime(proof.verifiedAt!)}',
    ].join(' • ');

    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: CircleAvatar(
        radius: 18,
        backgroundColor: color.withValues(alpha: 0.12),
        child: Icon(
          proof.label == 'Payment proof'
              ? Icons.receipt_long_outlined
              : Icons.verified_user_outlined,
          color: color,
          size: 18,
        ),
      ),
      title: Text(
        proof.label,
        style: const TextStyle(fontWeight: FontWeight.w600),
      ),
      subtitle: Text(
        details.isEmpty ? 'No proof has been attached yet.' : details,
        style: TextStyle(color: Colors.grey.shade600),
      ),
      trailing: Text(
        orderProofStatusLabel(proof.status),
        style: TextStyle(
          color: color,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class SellerProductImage extends StatelessWidget {
  const SellerProductImage({
    super.key,
    required this.source,
    this.width,
    this.height,
    this.fit = BoxFit.cover,
  });

  final String source;
  final double? width;
  final double? height;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    if (source.startsWith('http')) {
      return CachedNetworkImage(
        imageUrl: source,
        width: width,
        height: height,
        fit: fit,
      );
    }
    return Image.file(
      File(source),
      width: width,
      height: height,
      fit: fit,
    );
  }
}

extension ColorShade on Color {
  Color darken([double amount = .1]) {
    assert(amount >= 0 && amount <= 1);
    final hsl = HSLColor.fromColor(this);
    final hslDark = hsl.withLightness((hsl.lightness - amount).clamp(0.0, 1.0));
    return hslDark.toColor();
  }
}
