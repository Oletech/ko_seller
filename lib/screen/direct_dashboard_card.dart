import 'package:flutter/material.dart';

import '../model/order_item.dart';
import '../utils/style.dart';
import '../utils/utils.dart';

/// The top of the dashboard in direct checkout: what the store owes
/// Kariakoonline in fees (or, in the prepaid model, how much credit is
/// left), and any order waiting for the seller's answer. Those are the two
/// things that decide whether a sale happens today.
class DirectDashboardCard extends StatelessWidget {
  const DirectDashboardCard({
    super.key,
    required this.balance,
    required this.balanceKnown,
    this.oweLimit = 0,
    required this.waiting,
    this.paymentsToConfirm = const [],
    this.hubHandovers = const [],
    this.needsPaymentMethod = false,
    this.onAddPaymentMethod,
    required this.onTopUp,
    required this.onOpenOrder,
  });

  /// Below zero when the store owes fees.
  final int balance;
  final bool balanceKnown;

  /// How much the store may owe before it stops getting orders. 0: prepaid.
  final int oweLimit;

  /// Direct orders the seller has not accepted or declined yet.
  final List<SellerOrder> waiting;

  /// Direct orders whose buyer sent proof of payment, one row per order.
  final List<SellerOrder> paymentsToConfirm;

  /// Hub orders whose items the store still has to take to the Kariakoonline
  /// hub, one row per order.
  final List<SellerOrder> hubHandovers;

  /// The store has no payment method, so buyers have nothing to pay to.
  final bool needsPaymentMethod;
  final VoidCallback? onAddPaymentMethod;
  final VoidCallback onTopUp;
  final void Function(SellerOrder order) onOpenOrder;

  @override
  Widget build(BuildContext context) {
    // Several rows can belong to one order (one per item); count orders.
    final byOrder = <String, SellerOrder>{};
    for (final order in waiting) {
      // An order whose buyer is answering an item change is not waiting
      // for the seller.
      if (order.hasOpenItemChange) continue;
      byOrder.putIfAbsent(order.orderDocumentId, () => order);
    }
    final pending = byOrder.values.toList();
    final usesLimit = oweLimit > 0;
    final owed = balance < 0 ? -balance : 0;
    final empty =
        balanceKnown && (usesLimit ? balance <= -oweLimit : balance <= 0);
    final String title;
    final String amount;
    final String? hint;
    if (!usesLimit) {
      title = 'Salio la duka';
      amount = formatShillings(balance);
      hint = empty ? 'Ongeza salio ili ukubali oda.' : null;
    } else if (balance > 0) {
      title = 'Salio lako kwa Kariakoonline';
      amount = formatShillings(balance);
      hint = 'Ada za oda zijazo zitakatwa hapa kwanza.';
    } else {
      title = 'Ada unazodaiwa na Kariakoonline';
      amount = formatShillings(owed);
      hint = empty
          ? 'Umefika kikomo. Lipa ili upokee oda tena.'
          : 'Kikomo ni ${formatShillings(oweLimit)}.';
    }

    return Column(
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: usesLimit && empty ? sellerRed : sellerGreen,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style:
                          const TextStyle(color: Colors.white70, fontSize: 13),
                    ),
                    const SizedBox(height: 4),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        balanceKnown ? amount : '…',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 26,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    if (balanceKnown && hint != null) ...[
                      const SizedBox(height: 4),
                      Text(
                        hint,
                        style:
                            const TextStyle(color: Colors.white, fontSize: 13),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 12),
              FilledButton(
                onPressed: onTopUp,
                style: FilledButton.styleFrom(
                  backgroundColor: Colors.white,
                  foregroundColor: usesLimit && empty ? sellerRed : sellerGreen,
                  minimumSize: const Size(0, 46),
                  textStyle: const TextStyle(
                    fontFamily: 'Muli',
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: Text(
                  !usesLimit ? 'Ongeza' : (owed > 0 ? 'Lipa' : 'Angalia'),
                ),
              ),
            ],
          ),
        ),
        if (paymentsToConfirm.isNotEmpty) ...[
          const SizedBox(height: 12),
          _Banner(
            icon: Icons.payments_outlined,
            color: sellerRed,
            background: sellerRed.withValues(alpha: 0.08),
            title: paymentsToConfirm.length == 1
                ? 'Mnunuzi amelipa oda #${paymentsToConfirm.first.orderNumber}'
                : 'Wanunuzi ${paymentsToConfirm.length} wamelipa',
            subtitle: 'Angalia kama pesa imeingia, kisha thibitisha.',
            onTap: () => onOpenOrder(paymentsToConfirm.first),
          ),
        ],
        if (hubHandovers.isNotEmpty) ...[
          const SizedBox(height: 12),
          _Banner(
            icon: Icons.warehouse_outlined,
            color: hubHandovers
                    .any((order) => order.hubStage == HubHandoverStage.missing)
                ? sellerRed
                : Colors.orange.shade800,
            background: Colors.orange.shade50,
            title: hubHandovers.length == 1
                ? 'Peleka kituoni: oda #${hubHandovers.first.orderNumber}'
                : 'Peleka kituoni: oda ${hubHandovers.length}',
            subtitle: 'Mnunuzi amekulipa. Peleka bidhaa kwenye Kituo cha '
                'Kariakoonline au omba mkusanyaji.',
            onTap: () => onOpenOrder(hubHandovers.first),
          ),
        ],
        if (pending.isNotEmpty) ...[
          const SizedBox(height: 12),
          _Banner(
            icon: Icons.notifications_active_outlined,
            color: Colors.orange.shade800,
            background: Colors.orange.shade50,
            title: pending.length == 1
                ? 'Una oda 1 inasubiri ukubali'
                : 'Una oda ${pending.length} zinasubiri ukubali',
            subtitle: 'Gusa hapa uifungue.',
            onTap: () => onOpenOrder(pending.first),
          ),
        ],
        if (needsPaymentMethod && onAddPaymentMethod != null) ...[
          const SizedBox(height: 12),
          _Banner(
            icon: Icons.account_balance_wallet_outlined,
            color: Colors.blue.shade800,
            background: Colors.blue.shade50,
            title: 'Ongeza njia ya malipo',
            subtitle: 'Wanunuzi wataiona wanapoagiza, ili wakulipe.',
            onTap: onAddPaymentMethod!,
          ),
        ],
      ],
    );
  }
}

class _Banner extends StatelessWidget {
  const _Banner({
    required this.icon,
    required this.color,
    required this.background,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final Color color;
  final Color background;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: background,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Icon(icon, color: color),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: sellerBlack,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 13,
                        color: Colors.grey.shade800,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right, color: Colors.grey.shade700),
            ],
          ),
        ),
      ),
    );
  }
}
