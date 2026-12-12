import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../model/order_item.dart';
import '../provider/credit_provider.dart';
import '../provider/order_provider.dart';
import '../services/delivery_config_service.dart';
import '../utils/style.dart';
import '../utils/utils.dart';
import 'credit.dart';
import 'hub_handover_card.dart';

/// Badge on an order whose buyer sent proof of payment the seller has not
/// answered yet.
const String paymentToConfirmBadge = 'Amelipa – thibitisha';

/// Short status for a direct (pay-the-seller) order, for lists and chips.
String directOrderLabel(SellerOrder order) {
  if (order.status == OrderStatus.cancelled) {
    switch (order.acceptance) {
      case 'declined':
        return 'Umeikataa';
      case 'expired':
        return 'Muda umeisha';
    }
    return 'Imefutwa';
  }
  if (order.hasOpenItemChange) return 'Inasubiri mnunuzi';
  if (order.needsAcceptance) return 'Inasubiri ukubali';
  if (order.hasOpenProblem) return 'Tatizo limeripotiwa';
  // Hub delivery: once paid, what matters is getting the items to the hub
  // ("Peleka kituoni").
  if (order.isHub &&
      order.status != OrderStatus.delivered &&
      order.status != OrderStatus.completed) {
    final chip = hubHandoverChip(order.hubStage!);
    if (chip != null) return chip;
  }
  switch (order.status) {
    case OrderStatus.escrowFunded:
      return 'Imekubaliwa';
    case OrderStatus.preparingShipment:
      return 'Imefungwa';
    case OrderStatus.outForDelivery:
      return 'Iko njiani';
    case OrderStatus.delivered:
    case OrderStatus.completed:
      return 'Imekamilika';
    default:
      return 'Oda';
  }
}

Color directOrderColor(SellerOrder order) {
  if (order.status == OrderStatus.cancelled) return Colors.grey;
  if (order.needsAcceptance || order.hasOpenProblem) {
    return Colors.orange.shade800;
  }
  if (order.needsHubHandover) {
    return order.hubStage == HubHandoverStage.missing
        ? sellerRed
        : Colors.orange.shade800;
  }
  if (order.status == OrderStatus.completed ||
      order.status == OrderStatus.delivered) {
    return Colors.green.shade700;
  }
  return sellerGreen;
}

/// Everything a seller does with a direct order: accept it (paying the
/// commission from prepaid credit), reach the buyer, move it to delivered,
/// or say the sale did not happen.
class DirectOrderSheet extends StatefulWidget {
  const DirectOrderSheet({super.key, required this.order});

  final SellerOrder order;

  @override
  State<DirectOrderSheet> createState() => _DirectOrderSheetState();
}

class _DirectOrderSheetState extends State<DirectOrderSheet> {
  bool _busy = false;
  String? _error;

  /// The hub's details for a hub order (`marketplace_config/delivery`);
  /// the contract defaults until the doc is read.
  DeliveryHubConfig _hubConfig =
      DeliveryConfigService.cached ?? DeliveryHubConfig.defaults;

  @override
  void initState() {
    super.initState();
    if (widget.order.isHub) _loadHubConfig();
  }

  Future<void> _loadHubConfig() async {
    final config = await DeliveryConfigService().load();
    if (!mounted) return;
    setState(() => _hubConfig = config);
  }

  Future<void> _requestHubPickup(SellerOrder order) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Omba mkusanyaji?'),
        content: const Text(
          'Kariakoonline itatuma mtu kuchukua bidhaa za oda hii dukani '
          'kwako. Ziandae zikiwa zimefungwa vizuri.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Rudi'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: sellerGreen),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Omba'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _run((orders) => orders.requestHubPickup(order.id));
  }

  Future<void> _run(Future<bool> Function(OrderProvider orders) action) async {
    if (_busy) return;
    final orders = context.read<OrderProvider>();
    setState(() {
      _busy = true;
      _error = null;
    });
    final ok = await action(orders);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = ok ? null : (orders.lastError ?? 'Imeshindikana. Jaribu tena.');
    });
  }

  Future<void> _accept(SellerOrder order) async {
    await _run((orders) => orders.acceptOrder(order.id));
    if (!mounted) return;
    final shortfall = context.read<OrderProvider>().creditShortfall;
    if (_error != null && shortfall != null) {
      // The balance on screen was out of date; show the real numbers.
      setState(() {
        _error =
            'Salio halitoshi. Unahitaji ${formatShillings(shortfall.shortBy)} zaidi.';
      });
    }
  }

  Future<void> _openCredit(SellerOrder order) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => CreditScreen(neededFor: order.commission.round()),
      ),
    );
  }

  Future<String?> _askReason({
    required String title,
    required String hint,
    required String confirm,
  }) {
    final controller = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLines: 3,
          maxLength: 300,
          textCapitalization: TextCapitalization.sentences,
          decoration: InputDecoration(
            hintText: hint,
            border: const OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Rudi'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: sellerRed),
            onPressed: () {
              final reason = controller.text.trim();
              if (reason.length < 3) return;
              Navigator.of(dialogContext).pop(reason);
            },
            child: Text(confirm),
          ),
        ],
      ),
    );
  }

  Future<void> _decline(SellerOrder order) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Kataa oda hii?'),
        content: const Text(
          'Mnunuzi ataarifiwa kuwa oda imefutwa. Hutakatwa ada yoyote.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Rudi'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: sellerRed),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Kataa oda'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _run((orders) => orders.declineOrder(order.id));
  }

  Future<void> _noSale(SellerOrder order) async {
    final reason = await _askReason(
      title: 'Mauzo hayakufanyika?',
      hint: 'Eleza kilichotokea, mfano: mnunuzi hapatikani',
      confirm: 'Futa oda',
    );
    if (reason == null || !mounted) return;
    await _run((orders) => orders.declineOrder(order.id, reason: reason));
  }

  Future<void> _askCommissionBack(SellerOrder order) async {
    final reason = await _askReason(
      title: 'Omba ada irudishwe',
      hint: 'Eleza kwa nini mauzo hayakufanyika',
      confirm: 'Tuma ombi',
    );
    if (reason == null || !mounted) return;
    await _run((orders) => orders.requestCommissionBack(order.id, reason));
  }

  Future<void> _proposeItemChange(SellerOrder order) async {
    final proposal = await showItemChangeSheet(context, order);
    if (proposal == null || !mounted) return;
    await _run(
      (orders) => orders.proposeItemChange(
        order.id,
        proposal.removeLines,
        note: proposal.note,
      ),
    );
  }

  Future<void> _reportProblem(SellerOrder order) async {
    final reason = await showReportProblemSheet(context);
    if (reason == null || !mounted) return;
    await _run((orders) => orders.reportProblem(order.id, reason));
  }

  Widget _safetyActions(SellerOrder order, {bool canSayNoSale = true}) {
    return OrderSafetyActions(
      order: order,
      busy: _busy,
      onNoSale: canSayNoSale ? () => _noSale(order) : null,
      onReport: () => _reportProblem(order),
    );
  }

  Future<void> _paymentReceived(SellerOrder order) async {
    final proof = order.paymentProof;
    final amount = proof.amountClaimed ?? proof.amountDue;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Umepokea malipo?'),
        content: Text(
          amount == null
              ? 'Thibitisha tu kama umeona pesa kwenye M-Pesa au taarifa ya '
                  'benki yako, si kwenye SMS aliyotuma mnunuzi.'
              : 'Thibitisha tu kama umeona ${formatShillings(amount)} kwenye '
                  'M-Pesa au taarifa ya benki yako, si kwenye SMS aliyotuma '
                  'mnunuzi.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Rudi'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: sellerGreen),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Ndiyo, nimepokea'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _run((orders) => orders.confirmPayment(order.id, received: true));
  }

  Future<void> _paymentNotReceived(SellerOrder order) async {
    final reason = await _askReason(
      title: 'Hujapokea malipo?',
      hint: 'Mwambie mnunuzi tatizo, mfano: pesa haijaingia',
      confirm: 'Tuma',
    );
    if (reason == null || !mounted) return;
    await _run(
      (orders) =>
          orders.confirmPayment(order.id, received: false, note: reason),
    );
  }

  Widget _paymentSection(SellerOrder order) {
    return BuyerPaymentSection(
      order: order,
      busy: _busy,
      onReceived: () => _paymentReceived(order),
      onNotReceived: () => _paymentNotReceived(order),
    );
  }

  Future<void> _launch(Uri uri) async {
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!ok && mounted) {
      setState(() => _error = 'Imeshindikana kufungua. Jaribu tena.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final orders = context.watch<OrderProvider>();
    final credit = context.watch<CreditProvider>();
    // The sheet was opened with a snapshot; follow the live order so it moves
    // on by itself when the backend confirms a change.
    final order = orders.findById(widget.order.id) ?? widget.order;
    final lines = orders.orders
        .where((row) =>
            row.orderDocumentId.isNotEmpty &&
            row.orderDocumentId == order.orderDocumentId)
        .toList();
    final items = lines.isEmpty ? [order] : lines;

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.9,
      builder: (_, controller) {
        return Container(
          decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
          ),
          child: ListView(
            controller: controller,
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 16),
                  decoration: BoxDecoration(
                    color: Colors.grey.shade300,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Oda #${order.orderNumber}',
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                        color: sellerBlack,
                      ),
                    ),
                  ),
                  _Chip(
                    label: directOrderLabel(order),
                    color: directOrderColor(order),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              _Box(
                child: Column(
                  children: [
                    for (final item in items)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Text(
                                '${item.quantity} × ${item.product.title}',
                                style: const TextStyle(
                                  fontSize: 15,
                                  height: 1.3,
                                  color: sellerBlack,
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Text(
                              formatShillings(item.total),
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                                color: sellerBlack,
                              ),
                            ),
                          ],
                        ),
                      ),
                    Divider(height: 16, color: Colors.grey.shade200),
                    _Line(
                      label: 'Mnunuzi atakulipa',
                      value: formatShillings(order.amountToCollect),
                      strong: true,
                    ),
                    if (order.deliveryMethod.trim().isNotEmpty)
                      _Line(
                        label: 'Upokeaji',
                        value: order.deliveryMethod.toLowerCase() == 'pickup'
                            ? 'Atachukua dukani'
                            : 'Apelekewe',
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              ..._body(order, credit),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(
                  _error!,
                  style: const TextStyle(
                    color: sellerRed,
                    fontSize: 14,
                    height: 1.35,
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  List<Widget> _body(SellerOrder order, CreditProvider credit) {
    if (order.status == OrderStatus.cancelled) return _cancelled(order);
    if (order.needsAcceptance) return _pending(order, credit);
    if (order.status == OrderStatus.completed ||
        order.status == OrderStatus.delivered) {
      return [
        const _Note(
          icon: Icons.check_circle_outline,
          color: sellerGreen,
          text: 'Oda imekamilika. Mnunuzi amepokea mzigo na amekulipa.',
        ),
        const SizedBox(height: 12),
        // A proof the seller has not answered still needs an answer.
        if (order.paymentProof.status != OrderProofStatus.missing) ...[
          _paymentSection(order),
          const SizedBox(height: 12),
        ],
        if (OrderProblemSection.shows(order)) ...[
          OrderProblemSection(order: order),
          const SizedBox(height: 12),
        ],
        _buyerCard(order),
        const SizedBox(height: 4),
        _safetyActions(order, canSayNoSale: false),
      ];
    }
    return _accepted(order);
  }

  List<Widget> _pending(SellerOrder order, CreditProvider credit) {
    final commission = order.commission.round();
    // With an owe limit the fee is added to what the store owes, and only a
    // store at the limit is stopped. Without one the fee must be covered by
    // credit the store already has.
    final usesLimit = credit.usesOweLimit;
    final short = usesLimit
        ? credit.blocked
        : credit.hasBalance && credit.balance < commission;
    final collect = order.amountToCollect.round();
    final changeOpen = order.hasOpenItemChange;
    return [
      if (changeOpen) ...[
        ItemChangeSection(order: order),
        const SizedBox(height: 12),
      ],
      _Box(
        child: Column(
          children: [
            if (usesLimit && collect > 0) ...[
              _Line(
                label: 'Mnunuzi atakulipa',
                value: formatShillings(collect),
              ),
              _Line(
                label: 'Ada ya Kariakoonline',
                value: commission > 0 ? formatShillings(commission) : 'Hakuna',
              ),
              _Line(
                label: 'Unabaki na',
                value: formatShillings(collect - commission),
              ),
              if (credit.hasBalance && credit.owed > 0)
                _Line(
                  label: 'Unadaiwa sasa',
                  value: formatShillings(credit.owed),
                ),
            ] else ...[
              _Line(
                label: 'Ada ya kukubali oda',
                value: commission > 0 ? formatShillings(commission) : 'Hakuna',
              ),
              if (credit.hasBalance)
                _Line(
                  label: credit.balance < 0 ? 'Unadaiwa sasa' : 'Salio lako',
                  value: formatShillings(credit.balance.abs()),
                ),
            ],
          ],
        ),
      ),
      const SizedBox(height: 12),
      if (order.isHub) ...[
        _Note(
          icon: Icons.warehouse_outlined,
          color: sellerGreen,
          text: 'Mnunuzi yuko mkoani. Ukikubali na akakulipa, utapeleka '
              'bidhaa kwenye Kituo cha Kariakoonline ndani ya saa '
              '${_hubConfig.handoverHours}, si kwa mnunuzi.',
        ),
        const SizedBox(height: 8),
      ],
      const _Note(
        icon: Icons.lock_outline,
        color: sellerGray,
        text:
            'Namba ya simu na anwani ya mnunuzi zitaonekana ukishakubali oda.',
      ),
      if (order.acceptBy != null) ...[
        const SizedBox(height: 8),
        Text(
          changeOpen
              ? 'Mnunuzi asipojibu kabla ya ${formatDateTime(order.acceptBy!)}, oda itafutwa.'
              : 'Kubali kabla ya ${formatDateTime(order.acceptBy!)}, la sivyo oda itafutwa.',
          style: TextStyle(fontSize: 13, color: Colors.grey.shade700),
        ),
      ],
      const SizedBox(height: 16),
      if (short) ...[
        _Note(
          icon: Icons.error_outline,
          color: sellerRed,
          text: usesLimit
              ? 'Unadaiwa ${formatShillings(credit.owed)}, na kikomo ni ${formatShillings(credit.oweLimit)}. Lipa Kariakoonline ili ukubali oda hii.'
              : 'Salio halitoshi. Ongeza ${formatShillings(commission - credit.balance)} ili ukubali oda hii.',
        ),
        const SizedBox(height: 12),
        _PrimaryButton(
          label: usesLimit ? 'Jinsi ya kulipa' : 'Ongeza salio',
          busy: false,
          onPressed: _busy ? null : () => _openCredit(order),
        ),
        if (changeOpen) ...[
          const SizedBox(height: 8),
          const _PrimaryButton(
            label: 'Kubali oda',
            busy: false,
            onPressed: null,
          ),
        ],
      ] else
        _PrimaryButton(
          label: commission > 0 && !changeOpen
              ? 'Kubali oda · ada ${formatShillings(commission)}'
              : 'Kubali oda',
          busy: _busy && !changeOpen,
          // The buyer answers the item change first (`change_open`).
          onPressed: _busy || changeOpen ? null : () => _accept(order),
        ),
      if (order.canProposeItemChange) ...[
        const SizedBox(height: 8),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed: _busy ? null : () => _proposeItemChange(order),
            icon: const Icon(Icons.remove_shopping_cart_outlined, size: 18),
            label: const Text(
              'Baadhi ya bidhaa hazipo',
              textAlign: TextAlign.center,
            ),
            style: OutlinedButton.styleFrom(
              foregroundColor: Colors.orange.shade900,
              side: BorderSide(color: Colors.orange.shade800),
              minimumSize: const Size.fromHeight(48),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              textStyle: const TextStyle(
                fontFamily: 'Muli',
                fontSize: 15,
                fontWeight: FontWeight.w700,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
          ),
        ),
      ],
      const SizedBox(height: 4),
      if (order.cancelLock == null)
        Center(
          child: TextButton(
            onPressed: _busy ? null : () => _decline(order),
            style: TextButton.styleFrom(
              foregroundColor: sellerRed,
              textStyle: const TextStyle(
                fontFamily: 'Muli',
                fontSize: 15,
                fontWeight: FontWeight.w700,
              ),
            ),
            child: const Text('Kataa oda'),
          ),
        )
      else
        DirectOrderLockNote(lock: order.cancelLock!),
    ];
  }

  /// A hub order after acceptance: the store gets paid, then takes the
  /// items to the hub. Its own delivery steps are not used.
  List<Widget> _acceptedHub(SellerOrder order) {
    final waiting = order.awaitsPaymentConfirmation;
    final phone = _hubConfig.hubPhone.trim();
    return [
      if (ItemChangeSection.shows(order)) ...[
        ItemChangeSection(order: order),
        const SizedBox(height: 12),
      ],
      if (waiting) ...[
        _paymentSection(order),
        const SizedBox(height: 12),
      ],
      HubHandoverCard(
        order: order,
        config: _hubConfig,
        busy: _busy,
        onRequestPickup: () => _requestHubPickup(order),
        onCallHub: phone.isEmpty
            ? null
            : () => _launch(Uri(scheme: 'tel', path: phone)),
      ),
      const SizedBox(height: 12),
      _buyerCard(order),
      const SizedBox(height: 12),
      if (!waiting) ...[
        _paymentSection(order),
        const SizedBox(height: 12),
      ],
      if (OrderProblemSection.shows(order)) ...[
        OrderProblemSection(order: order),
        const SizedBox(height: 12),
      ],
      const _Note(
        icon: Icons.payments_outlined,
        color: sellerGreen,
        text: 'Mnunuzi anakulipa wewe moja kwa moja kwa njia ya malipo '
            'uliyoweka, kabla bidhaa hazijapelekwa kituoni.',
      ),
      const SizedBox(height: 4),
      _safetyActions(order),
    ];
  }

  List<Widget> _accepted(SellerOrder order) {
    if (order.isHub) return _acceptedHub(order);
    final (String label, Future<bool> Function(OrderProvider) action) =
        switch (order.status) {
      OrderStatus.preparingShipment => (
          'Mzigo uko njiani',
          (OrderProvider orders) => orders.markInTransit(order.id),
        ),
      OrderStatus.outForDelivery => (
          'Mzigo umefika, nimelipwa',
          (OrderProvider orders) => orders.markDelivered(order.id),
        ),
      _ => (
          'Nimefunga mzigo',
          (OrderProvider orders) => orders.markPacked(order.id),
        ),
    };
    // A proof waiting for an answer goes first: it is the next thing to do.
    final waiting = order.awaitsPaymentConfirmation;
    return [
      if (ItemChangeSection.shows(order)) ...[
        ItemChangeSection(order: order),
        const SizedBox(height: 12),
      ],
      if (waiting) ...[
        _paymentSection(order),
        const SizedBox(height: 12),
      ],
      _buyerCard(order),
      const SizedBox(height: 12),
      if (!waiting) ...[
        _paymentSection(order),
        const SizedBox(height: 12),
      ],
      if (OrderProblemSection.shows(order)) ...[
        OrderProblemSection(order: order),
        const SizedBox(height: 12),
      ],
      const _Note(
        icon: Icons.payments_outlined,
        color: sellerGreen,
        text: 'Mnunuzi anakulipa wewe moja kwa moja, kwa njia ya malipo '
            'uliyoweka au akipokea mzigo.',
      ),
      const SizedBox(height: 16),
      _PrimaryButton(
        label: label,
        busy: _busy,
        onPressed: _busy ? null : () => _run(action),
      ),
      const SizedBox(height: 4),
      _safetyActions(order),
    ];
  }

  List<Widget> _cancelled(SellerOrder order) {
    final change = order.itemChange?.status;
    final why = switch (order.cancelledBy) {
      _ when change == OrderItemChange.declined =>
        'Mnunuzi ameghairi oda badala ya kukubali bidhaa zilizobaki. Hutakatwa ada.',
      'buyer' => 'Mnunuzi amefuta oda hii.',
      'system' => 'Oda imefutwa kwa sababu haikukubaliwa kwa wakati.',
      'seller' => 'Umeifuta oda hii.',
      'staff' => 'Imefutwa na Kariakoonline.',
      _ => 'Oda hii imefutwa.',
    };
    final commission = formatShillings(order.commission.round());
    return [
      _Note(icon: Icons.cancel_outlined, color: sellerGray, text: why),
      if (ItemChangeSection.shows(order)) ...[
        const SizedBox(height: 12),
        ItemChangeSection(order: order),
      ],
      if (OrderProblemSection.shows(order)) ...[
        const SizedBox(height: 12),
        OrderProblemSection(order: order),
      ],
      if (order.commissionStatus == 'reversal_requested') ...[
        const SizedBox(height: 12),
        _Note(
          icon: Icons.hourglass_top,
          color: Colors.orange.shade800,
          text:
              'Ombi lako la kurudishiwa ada ya $commission linasubiri Kariakoonline.',
        ),
      ],
      if (order.commissionStatus == 'reversed') ...[
        const SizedBox(height: 12),
        _Note(
          icon: Icons.check_circle_outline,
          color: sellerGreen,
          text: 'Ada ya $commission imerudishwa kwako.',
        ),
      ],
      // Paid, or a report still open: the fee cannot be asked back here.
      if (order.commissionStatus == 'charged' && order.cancelLock != null) ...[
        const SizedBox(height: 12),
        _Note(
          icon: Icons.lock_outline,
          color: sellerGray,
          text: order.cancelLock == DirectOrderLock.disputeOpen
              ? 'Kariakoonline inashughulikia tatizo la oda hii, pamoja na ada ya $commission.'
              : 'Ulithibitisha kupokea malipo ya oda hii, kwa hiyo huwezi kuomba ada ya $commission irudishwe.',
        ),
      ],
      if (order.canRequestCommissionBack) ...[
        const SizedBox(height: 12),
        _Note(
          icon: Icons.info_outline,
          color: sellerGray,
          text: 'Ulitozwa ada ya $commission kwa oda hii.',
        ),
        const SizedBox(height: 12),
        _PrimaryButton(
          label: 'Omba ada irudishwe',
          busy: _busy,
          onPressed: _busy ? null : () => _askCommissionBack(order),
        ),
      ],
    ];
  }

  Widget _buyerCard(SellerOrder order) {
    final phone = order.buyer.phone.trim();
    final digits = phone.replaceAll(RegExp(r'[^0-9]'), '');
    // wa.me needs the international number without the plus sign.
    final whatsapp = digits.startsWith('0') && digits.length == 10
        ? '255${digits.substring(1)}'
        : digits;
    return _Box(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Mnunuzi',
            style: TextStyle(fontSize: 13, color: sellerGray),
          ),
          const SizedBox(height: 4),
          Text(
            order.buyer.name,
            style: const TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w800,
              color: sellerBlack,
            ),
          ),
          if (phone.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              phone,
              style: const TextStyle(fontSize: 16, color: sellerBlack),
            ),
          ],
          if (order.shippingAddress.trim().isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              order.shippingAddress,
              style: TextStyle(
                fontSize: 14,
                height: 1.35,
                color: Colors.grey.shade800,
              ),
            ),
          ],
          if (phone.isNotEmpty) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _launch(Uri(scheme: 'tel', path: phone)),
                    icon: const Icon(Icons.call_outlined, size: 18),
                    label:
                        const Text('Piga simu', maxLines: 1, softWrap: false),
                    style: _contactButtonStyle,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () =>
                        _launch(Uri.parse('https://wa.me/$whatsapp')),
                    icon: const Icon(Icons.chat_outlined, size: 18),
                    label: const Text('WhatsApp', maxLines: 1, softWrap: false),
                    style: _contactButtonStyle,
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

final ButtonStyle _contactButtonStyle = OutlinedButton.styleFrom(
  foregroundColor: sellerGreen,
  side: const BorderSide(color: sellerGreen),
  minimumSize: const Size.fromHeight(46),
  padding: const EdgeInsets.symmetric(horizontal: 8),
  textStyle: const TextStyle(
    fontFamily: 'Muli',
    fontSize: 14,
    fontWeight: FontWeight.w700,
  ),
  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
);

class _PrimaryButton extends StatelessWidget {
  const _PrimaryButton({
    required this.label,
    required this.busy,
    required this.onPressed,
  });

  final String label;
  final bool busy;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 56,
      width: double.infinity,
      child: FilledButton(
        style: FilledButton.styleFrom(
          backgroundColor: sellerGreen,
          foregroundColor: Colors.white,
          disabledBackgroundColor: Colors.grey.shade300,
          textStyle: const TextStyle(
            fontFamily: 'Muli',
            fontSize: 17,
            fontWeight: FontWeight.w700,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
        onPressed: onPressed,
        child: busy
            ? const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(
                  strokeWidth: 2.4,
                  valueColor: AlwaysStoppedAnimation<Color>(sellerGreen),
                ),
              )
            : FittedBox(fit: BoxFit.scaleDown, child: Text(label)),
      ),
    );
  }
}

class _Box extends StatelessWidget {
  const _Box({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFFF6F7F7),
        borderRadius: BorderRadius.circular(16),
      ),
      child: child,
    );
  }
}

class _Line extends StatelessWidget {
  const _Line({required this.label, required this.value, this.strong = false});

  final String label;
  final String value;
  final bool strong;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 15,
                color: strong ? sellerBlack : Colors.grey.shade800,
                fontWeight: strong ? FontWeight.w700 : FontWeight.w400,
              ),
            ),
          ),
          const SizedBox(width: 12),
          // Flexible so a large amount wraps instead of overflowing on a
          // small phone with large text.
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: TextStyle(
                fontSize: strong ? 18 : 15,
                fontWeight: strong ? FontWeight.w800 : FontWeight.w700,
                color: sellerBlack,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note({
    required this.icon,
    required this.color,
    required this.text,
    this.textColor = sellerBlack,
  });

  final IconData icon;
  final Color color;
  final String text;
  final Color textColor;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 20, color: color),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              fontSize: 14,
              height: 1.35,
              color: textColor,
              fontWeight:
                  textColor == sellerBlack ? FontWeight.w400 : FontWeight.w700,
            ),
          ),
        ),
      ],
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w800,
          color: color,
        ),
      ),
    );
  }
}

/// "Malipo ya mnunuzi": on a direct order the buyer pays this seller by
/// mobile money or bank after the order is accepted, then sends the SMS
/// and/or a photo of the receipt. The seller checks their own statement and
/// answers with [onReceived] or [onNotReceived]. The buttons show only while
/// a proof is waiting for that answer.
class BuyerPaymentSection extends StatelessWidget {
  const BuyerPaymentSection({
    super.key,
    required this.order,
    required this.busy,
    required this.onReceived,
    required this.onNotReceived,
  });

  final SellerOrder order;
  final bool busy;
  final VoidCallback onReceived;
  final VoidCallback onNotReceived;

  @override
  Widget build(BuildContext context) {
    final proof = order.paymentProof;
    return _Box(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Malipo ya mnunuzi',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: sellerBlack,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: _Chip(
                  label: _statusLabel(proof.status),
                  color: _statusColor(proof.status),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ..._body(context, proof),
        ],
      ),
    );
  }

  static String _statusLabel(OrderProofStatus status) => switch (status) {
        OrderProofStatus.submitted => 'Thibitisha',
        OrderProofStatus.verified => 'Imelipwa',
        OrderProofStatus.rejected => 'Umekataa',
        OrderProofStatus.missing => 'Bado',
      };

  static Color _statusColor(OrderProofStatus status) => switch (status) {
        OrderProofStatus.submitted => sellerRed,
        OrderProofStatus.verified => sellerGreen,
        OrderProofStatus.rejected => Colors.orange.shade800,
        OrderProofStatus.missing => sellerGray,
      };

  List<Widget> _body(BuildContext context, OrderProof proof) {
    switch (proof.status) {
      case OrderProofStatus.missing:
        return const [
          _Note(
            icon: Icons.hourglass_empty,
            color: sellerGray,
            text: 'Mnunuzi bado hajatuma uthibitisho wa malipo. Akilipa na '
                'kutuma SMS au picha ya risiti, utaiona hapa.',
          ),
        ];
      case OrderProofStatus.verified:
        return [
          const _Note(
            icon: Icons.check_circle_outline,
            color: sellerGreen,
            text: 'Malipo yamethibitishwa.',
          ),
          if (proof.reference.isNotEmpty || proof.amountClaimed != null) ...[
            const SizedBox(height: 8),
            ..._amounts(proof, showDue: false),
          ],
        ];
      case OrderProofStatus.rejected:
        return [
          _Note(
            icon: Icons.report_gmailerrorred_outlined,
            color: Colors.orange.shade800,
            text: proof.sellerNote.isEmpty
                ? 'Ulisema hujapokea malipo.'
                : 'Ulisema hujapokea malipo: "${proof.sellerNote}"',
          ),
          const SizedBox(height: 8),
          const _Note(
            icon: Icons.hourglass_top,
            color: sellerGray,
            text: 'Tunasubiri mnunuzi atume tena.',
          ),
        ];
      case OrderProofStatus.submitted:
        return _submitted(context, proof);
    }
  }

  List<Widget> _amounts(OrderProof proof, {bool showDue = true}) {
    final due = proof.amountDue ?? order.amountToCollect;
    return [
      if (showDue && due > 0)
        _Line(label: 'Bei ya oda', value: formatShillings(due)),
      _Line(
        label: 'Kiasi kwenye SMS',
        value: proof.amountClaimed == null
            ? 'Hakijasomeka'
            : formatShillings(proof.amountClaimed!),
      ),
      if (proof.reference.isNotEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Namba ya muamala',
                  style: TextStyle(fontSize: 15, color: Colors.grey.shade800),
                ),
              ),
              const SizedBox(width: 12),
              Flexible(
                child: SelectableText(
                  proof.reference,
                  textAlign: TextAlign.end,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: sellerBlack,
                  ),
                ),
              ),
            ],
          ),
        ),
    ];
  }

  List<Widget> _submitted(BuildContext context, OrderProof proof) {
    final duplicate = proof.duplicateOrderNumber.trim();
    return [
      ..._amounts(proof),
      if (proof.amountMatches == false) ...[
        const SizedBox(height: 8),
        const _Note(
          icon: Icons.warning_amber_rounded,
          color: sellerRed,
          text: 'Kiasi kwenye SMS ni pungufu ya bei ya oda.',
          textColor: sellerRed,
        ),
      ],
      if (duplicate.isNotEmpty) ...[
        const SizedBox(height: 8),
        _Note(
          icon: Icons.content_copy_outlined,
          color: sellerRed,
          text: 'Namba hii ya muamala imeshatumika kwenye oda '
              '#${duplicate.replaceFirst('#', '')}.',
          textColor: sellerRed,
        ),
      ],
      if (proof.smsText.isNotEmpty) ...[
        const SizedBox(height: 12),
        const Text(
          'SMS aliyotuma mnunuzi',
          style: TextStyle(fontSize: 13, color: sellerGray),
        ),
        const SizedBox(height: 4),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.grey.shade300),
          ),
          child: SelectableText(
            proof.smsText,
            style: const TextStyle(
              fontSize: 14,
              height: 1.4,
              color: sellerBlack,
            ),
          ),
        ),
      ],
      if (proof.assetUrl.isNotEmpty) ...[
        const SizedBox(height: 12),
        const Text(
          'Picha ya risiti',
          style: TextStyle(fontSize: 13, color: sellerGray),
        ),
        const SizedBox(height: 4),
        _ReceiptThumbnail(url: proof.assetUrl),
      ],
      if (proof.note.isNotEmpty) ...[
        const SizedBox(height: 10),
        Text(
          'Ujumbe wa mnunuzi: ${proof.note}',
          style: TextStyle(
            fontSize: 14,
            height: 1.35,
            color: Colors.grey.shade800,
          ),
        ),
      ],
      const SizedBox(height: 14),
      _Note(
        icon: Icons.shield_outlined,
        color: Colors.orange.shade800,
        text: 'Kabla ya kuthibitisha, fungua M-Pesa au taarifa ya benki yako '
            'uone kama pesa imeingia kweli. SMS na picha zinaweza '
            'kughushiwa.',
      ),
      const SizedBox(height: 14),
      _PrimaryButton(
        label: 'Nimepokea malipo',
        busy: busy,
        onPressed: busy ? null : onReceived,
      ),
      const SizedBox(height: 8),
      SizedBox(
        width: double.infinity,
        child: OutlinedButton(
          onPressed: busy ? null : onNotReceived,
          style: OutlinedButton.styleFrom(
            foregroundColor: sellerRed,
            side: const BorderSide(color: sellerRed),
            minimumSize: const Size.fromHeight(48),
            textStyle: const TextStyle(
              fontFamily: 'Muli',
              fontSize: 15,
              fontWeight: FontWeight.w700,
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
          ),
          child: const Text('Sijapokea'),
        ),
      ),
    ];
  }
}

class _ReceiptThumbnail extends StatelessWidget {
  const _ReceiptThumbnail({required this.url});

  final String url;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => ReceiptPhotoScreen(url: url)),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Container(
          width: 120,
          height: 120,
          color: Colors.grey.shade200,
          child: Image.network(
            url,
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => const Center(
              child: Icon(Icons.receipt_long_outlined, color: sellerGray),
            ),
          ),
        ),
      ),
    );
  }
}

/// The buyer's receipt photo, full screen, pinch to zoom.
class ReceiptPhotoScreen extends StatelessWidget {
  const ReceiptPhotoScreen({super.key, required this.url});

  final String url;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: const Text('Picha ya risiti'),
      ),
      body: InteractiveViewer(
        minScale: 1,
        maxScale: 6,
        child: Center(
          child: Image.network(
            url,
            fit: BoxFit.contain,
            errorBuilder: (_, __, ___) => const Text(
              'Picha haikufunguka. Jaribu tena baadaye.',
              style: TextStyle(color: Colors.white),
            ),
          ),
        ),
      ),
    );
  }
}

// ------------------------------------------------ locks and problem reports

/// Why the seller cannot cancel, in the words the order sheet uses instead
/// of the "Mauzo hayakufanyika" / "Kataa oda" buttons.
String directOrderLockMessage(DirectOrderLock lock) => switch (lock) {
      DirectOrderLock.paymentSubmitted =>
        'Jibu malipo ya mnunuzi kwanza ("Nimepokea malipo" au "Sijapokea"). '
            'Hadi hapo oda hii haiwezi kufutwa.',
      DirectOrderLock.paid =>
        'Umethibitisha kupokea malipo – oda hii haiwezi kufutwa. Kama kuna '
            'tatizo, ripoti tatizo.',
      DirectOrderLock.disputeOpen =>
        'Tatizo limeripotiwa – oda hii haiwezi kufutwa. Kariakoonline '
            'itawasiliana nawe.',
    };

class DirectOrderLockNote extends StatelessWidget {
  const DirectOrderLockNote({super.key, required this.lock});

  final DirectOrderLock lock;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: _Note(
        icon: Icons.lock_outline,
        color: sellerGray,
        text: directOrderLockMessage(lock),
      ),
    );
  }
}

/// Below the main button on an accepted direct order: "Mauzo hayakufanyika"
/// while the seller may still cancel (the lock explained instead once money
/// is in play), and "Ripoti tatizo" until the order is cancelled. Pass a null
/// [onNoSale] where cancelling is not offered at all (a finished order).
class OrderSafetyActions extends StatelessWidget {
  const OrderSafetyActions({
    super.key,
    required this.order,
    required this.busy,
    required this.onNoSale,
    required this.onReport,
  });

  final SellerOrder order;
  final bool busy;
  final VoidCallback? onNoSale;
  final VoidCallback onReport;

  @override
  Widget build(BuildContext context) {
    final lock = order.cancelLock;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (onNoSale != null)
          if (lock == null)
            Center(
              child: TextButton(
                onPressed: busy ? null : onNoSale,
                style: TextButton.styleFrom(
                  foregroundColor: sellerRed,
                  textStyle: const TextStyle(
                    fontFamily: 'Muli',
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                child: const Text('Mauzo hayakufanyika'),
              ),
            )
          else
            DirectOrderLockNote(lock: lock),
        if (order.canReportProblem) ...[
          const SizedBox(height: 4),
          OutlinedButton.icon(
            onPressed: busy ? null : onReport,
            icon: const Icon(Icons.flag_outlined, size: 18),
            label: Text(
              order.hasOpenProblem
                  ? 'Ongeza maelezo ya tatizo'
                  : 'Ripoti tatizo',
              textAlign: TextAlign.center,
            ),
            style: OutlinedButton.styleFrom(
              foregroundColor: Colors.orange.shade900,
              side: BorderSide(color: Colors.orange.shade800),
              minimumSize: const Size.fromHeight(48),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              textStyle: const TextStyle(
                fontFamily: 'Muli',
                fontSize: 15,
                fontWeight: FontWeight.w700,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// "Tatizo limeripotiwa": the reports on a direct order and, once staff
/// closed it, what Kariakoonline decided.
class OrderProblemSection extends StatelessWidget {
  const OrderProblemSection({super.key, required this.order});

  final SellerOrder order;

  static bool shows(SellerOrder order) =>
      order.isDirect &&
      (order.disputeStatus == 'open' ||
          order.disputeStatus == 'resolved' ||
          order.problemReports.isNotEmpty);

  static String _who(String by) => switch (by) {
        'seller' => 'Wewe',
        'buyer' => 'Mnunuzi',
        _ => 'Kariakoonline',
      };

  @override
  Widget build(BuildContext context) {
    final open = order.disputeStatus == 'open';
    final reports = order.problemReports.isNotEmpty
        ? order.problemReports
        : [
            if (order.disputeReason.isNotEmpty)
              OrderProblemReport(
                by: order.disputeOpenedBy,
                reason: order.disputeReason,
              ),
          ];
    final note = order.disputeResolutionNote.trim();
    return _Box(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Tatizo kwenye oda',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: sellerBlack,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: _Chip(
                  label: open ? 'Linashughulikiwa' : 'Limefungwa',
                  color: open ? Colors.orange.shade800 : sellerGreen,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (open)
            _Note(
              icon: Icons.support_agent,
              color: Colors.orange.shade800,
              text: 'Tatizo limeripotiwa – Kariakoonline itawasiliana nawe.',
            )
          else
            _Note(
              icon: Icons.check_circle_outline,
              color: sellerGreen,
              text: note.isEmpty
                  ? 'Kariakoonline imeshughulikia tatizo hili.'
                  : 'Kariakoonline: $note',
            ),
          for (final report in reports) ...[
            const SizedBox(height: 10),
            Text(
              report.at == null
                  ? _who(report.by)
                  : '${_who(report.by)} · ${formatDateTime(report.at!)}',
              style: const TextStyle(fontSize: 13, color: sellerGray),
            ),
            const SizedBox(height: 2),
            Text(
              report.reason,
              style: const TextStyle(
                fontSize: 14,
                height: 1.35,
                color: sellerBlack,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Quick choices on the report sheet; the last one needs the seller's own
/// words.
const List<String> problemReportChoices = [
  'Mnunuzi hajalipa',
  'Mnunuzi hachukui mzigo',
  'Mnunuzi anataka kulipa nje ya app',
  'Nyingine',
];

/// The `reason` sent to `reportOrderProblem`, or null when there is not
/// enough to send (the backend wants at least 5 characters). A quick choice
/// is enough on its own; "Nyingine" or no choice needs the text.
String? composeProblemReport(String? choice, String details) {
  final text = details.trim();
  if (choice != null && choice != problemReportChoices.last) {
    return text.isEmpty ? choice : '$choice: $text';
  }
  return text.length >= 5 ? text : null;
}

Future<String?> showReportProblemSheet(BuildContext context) {
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
    ),
    builder: (sheetContext) => ReportProblemSheet(
      onSubmit: (reason) => Navigator.of(sheetContext).pop(reason),
    ),
  );
}

/// "Ripoti tatizo": a quick choice and/or the seller's own words, sent to
/// Kariakoonline with [onSubmit].
class ReportProblemSheet extends StatefulWidget {
  const ReportProblemSheet({super.key, required this.onSubmit});

  final ValueChanged<String> onSubmit;

  @override
  State<ReportProblemSheet> createState() => _ReportProblemSheetState();
}

class _ReportProblemSheetState extends State<ReportProblemSheet> {
  final TextEditingController _details = TextEditingController();
  String? _choice;
  String? _error;

  @override
  void dispose() {
    _details.dispose();
    super.dispose();
  }

  void _submit() {
    final reason = composeProblemReport(_choice, _details.text);
    if (reason == null) {
      setState(() {
        _error = _choice == null
            ? 'Chagua tatizo au lieleze (angalau herufi 5).'
            : 'Eleza tatizo (angalau herufi 5).';
      });
      return;
    }
    widget.onSubmit(reason);
  }

  @override
  Widget build(BuildContext context) {
    final other = _choice == problemReportChoices.last;
    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Ripoti tatizo',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w800,
                color: sellerBlack,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Kariakoonline itaangalia na kuwasiliana nawe na mnunuzi.',
              style: TextStyle(
                fontSize: 14,
                height: 1.35,
                color: Colors.grey.shade800,
              ),
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final choice in problemReportChoices)
                  ChoiceChip(
                    label: Text(choice),
                    selected: _choice == choice,
                    onSelected: (selected) => setState(() {
                      _choice = selected ? choice : null;
                      _error = null;
                    }),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _details,
              maxLines: 3,
              maxLength: 500,
              textCapitalization: TextCapitalization.sentences,
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
              decoration: InputDecoration(
                hintText: other || _choice == null
                    ? 'Eleza kilichotokea'
                    : 'Maelezo zaidi (si lazima)',
                border: const OutlineInputBorder(),
              ),
            ),
            if (_error != null) ...[
              Text(
                _error!,
                style: const TextStyle(color: sellerRed, fontSize: 14),
              ),
              const SizedBox(height: 8),
            ],
            const SizedBox(height: 8),
            _PrimaryButton(
              label: 'Tuma ripoti',
              busy: false,
              onPressed: _submit,
            ),
            const SizedBox(height: 4),
            TextButton(
              onPressed: () => Navigator.of(context).maybePop(),
              child: const Text('Rudi'),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------- "Baadhi ya bidhaa hazipo"

/// Where the store's "some items are not available" proposal stands, in
/// the words the order sheet uses; null when the store made none.
String? itemChangeStateLabel(SellerOrder order) {
  final change = order.itemChange;
  if (change == null) return null;
  switch (change.status) {
    case OrderItemChange.proposed:
      if (order.status == OrderStatus.cancelled) {
        return order.cancelledBy == 'system'
            ? 'Mnunuzi hakujibu kwa wakati – oda imefutwa'
            : 'Oda imefutwa';
      }
      return 'Unasubiri jibu la mnunuzi';
    case OrderItemChange.accepted:
      return 'Mnunuzi amekubali – oda imekubaliwa';
    case OrderItemChange.declined:
      return 'Mnunuzi ameghairi oda';
    case OrderItemChange.withdrawn:
      return 'Uliondoa ombi na kukataa oda';
  }
  return null;
}

/// The lines the proposal takes off: as the backend stored them, else the
/// order's own lines at `removeLines`, else what was removed on agreement.
List<OrderLine> itemChangeRemovedLines(SellerOrder order) {
  final change = order.itemChange;
  if (change != null && change.removedProducts.isNotEmpty) {
    return change.removedProducts;
  }
  if (change != null && change.removeLines.isNotEmpty) {
    final fromLines = order.lines
        .where((line) => change.removeLines.contains(line.index))
        .toList();
    if (fromLines.isNotEmpty) return fromLines;
  }
  return order.removedProducts;
}

/// The proposal on a direct order: which items go, the new total and fee,
/// and whether the buyer answered.
class ItemChangeSection extends StatelessWidget {
  const ItemChangeSection({super.key, required this.order});

  final SellerOrder order;

  static bool shows(SellerOrder order) =>
      order.isDirect && itemChangeStateLabel(order) != null;

  @override
  Widget build(BuildContext context) {
    final change = order.itemChange!;
    final label = itemChangeStateLabel(order) ?? '';
    final removed = itemChangeRemovedLines(order);
    final waiting = change.isProposed && order.needsAcceptance;
    final Color color = switch (change.status) {
      OrderItemChange.accepted => sellerGreen,
      OrderItemChange.proposed when waiting => Colors.orange.shade800,
      _ => sellerGray,
    };
    final IconData icon = switch (change.status) {
      OrderItemChange.accepted => Icons.check_circle_outline,
      OrderItemChange.proposed when waiting => Icons.hourglass_top,
      _ => Icons.cancel_outlined,
    };
    return _Box(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Bidhaa zisizopatikana',
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w800,
              color: sellerBlack,
            ),
          ),
          const SizedBox(height: 10),
          _Note(icon: icon, color: color, text: label, textColor: color),
          if (removed.isNotEmpty) ...[
            const SizedBox(height: 10),
            for (final line in removed)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  '${line.qty} × ${line.name}',
                  style: TextStyle(
                    fontSize: 14,
                    height: 1.3,
                    color: Colors.grey.shade800,
                    decoration: TextDecoration.lineThrough,
                  ),
                ),
              ),
          ],
          if (change.newAmount > 0 || change.newSubtotal > 0) ...[
            Divider(height: 16, color: Colors.grey.shade200),
            if (change.oldAmount > 0)
              _Line(
                label: 'Jumla ya awali',
                value: formatShillings(change.oldAmount),
              ),
            _Line(
              label: 'Jumla mpya',
              value: formatShillings(
                change.newAmount > 0 ? change.newAmount : change.newSubtotal,
              ),
              strong: true,
            ),
            _Line(
              label: 'Ada ya Kariakoonline',
              value: change.newCommission > 0
                  ? formatShillings(change.newCommission)
                  : 'Hakuna',
            ),
          ],
          if (change.note.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              'Ujumbe wako: ${change.note}',
              style: TextStyle(
                fontSize: 14,
                height: 1.35,
                color: Colors.grey.shade800,
              ),
            ),
          ],
          if (waiting) ...[
            const SizedBox(height: 10),
            const _Note(
              icon: Icons.info_outline,
              color: sellerGray,
              text: 'Mnunuzi akikubali, oda itakubaliwa yenyewe na ada '
                  'itakatwa kwa bidhaa zilizobaki. Akighairi, oda itafutwa '
                  'bila ada.',
            ),
          ],
        ],
      ),
    );
  }
}

/// What the seller chose on the sheet.
class ItemChangeProposal {
  const ItemChangeProposal({required this.removeLines, this.note = ''});

  /// Indexes into the order's `products`, smallest first.
  final List<int> removeLines;
  final String note;
}

Future<ItemChangeProposal?> showItemChangeSheet(
  BuildContext context,
  SellerOrder order,
) {
  return showModalBottomSheet<ItemChangeProposal>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
    ),
    builder: (sheetContext) => ItemChangeSheet(
      order: order,
      onSubmit: (proposal) => Navigator.of(sheetContext).pop(proposal),
    ),
  );
}

/// "Baadhi ya bidhaa hazipo": tick the items the store cannot supply, see
/// the new total and fee, and send it to the buyer with an optional note.
class ItemChangeSheet extends StatefulWidget {
  const ItemChangeSheet({
    super.key,
    required this.order,
    required this.onSubmit,
  });

  final SellerOrder order;
  final ValueChanged<ItemChangeProposal> onSubmit;

  @override
  State<ItemChangeSheet> createState() => _ItemChangeSheetState();
}

class _ItemChangeSheetState extends State<ItemChangeSheet> {
  final TextEditingController _note = TextEditingController();
  final Set<int> _removed = {};
  bool _tried = false;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  void _submit() {
    final error = itemChangeSelectionError(widget.order.lines, _removed);
    if (error != null) {
      setState(() => _tried = true);
      return;
    }
    widget.onSubmit(ItemChangeProposal(
      removeLines: _removed.toList()..sort(),
      note: _note.text.trim(),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final order = widget.order;
    final lines = order.lines;
    final allTotal = lines.fold<double>(0, (sum, l) => sum + l.lineTotal);
    final totals = itemChangeTotals(
      lines,
      _removed,
      deliveryFee: order.amountToCollect - allTotal,
      orderCommission: order.commission,
    );
    final error = itemChangeSelectionError(lines, _removed);
    // "All items" is shown straight away; "pick one" only after a try.
    final allPicked = _removed.length >= lines.length && lines.isNotEmpty;
    final showError = error != null && (allPicked || _tried);
    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Baadhi ya bidhaa hazipo',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w800,
                color: sellerBlack,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Chagua bidhaa ambazo huna. Mnunuzi atakubali oda bila hizo, '
              'au ataighairi.',
              style: TextStyle(
                fontSize: 14,
                height: 1.35,
                color: Colors.grey.shade800,
              ),
            ),
            const SizedBox(height: 10),
            for (final line in lines)
              CheckboxListTile(
                value: _removed.contains(line.index),
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                onChanged: (checked) => setState(() {
                  if (checked == true) {
                    _removed.add(line.index);
                  } else {
                    _removed.remove(line.index);
                  }
                }),
                secondary: _LineImage(url: line.image),
                title: Text(
                  line.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: sellerBlack,
                  ),
                ),
                subtitle: Text(
                  '${line.qty} × ${formatShillings(line.unitPrice)}',
                  style: TextStyle(fontSize: 13, color: Colors.grey.shade800),
                ),
              ),
            const SizedBox(height: 8),
            _Box(
              child: Column(
                children: [
                  _Line(
                    label: 'Jumla mpya',
                    value: formatShillings(totals.amount),
                    strong: true,
                  ),
                  _Line(
                    label: 'Ada ya Kariakoonline',
                    value: totals.commission > 0
                        ? formatShillings(totals.commission)
                        : 'Hakuna',
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _note,
              maxLines: 3,
              maxLength: 300,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                labelText: 'Ujumbe kwa mnunuzi',
                hintText: 'Si lazima, mfano: rangi nyekundu imeisha',
                border: OutlineInputBorder(),
              ),
            ),
            if (showError) ...[
              Text(
                error,
                style: const TextStyle(color: sellerRed, fontSize: 14),
              ),
              const SizedBox(height: 8),
            ],
            const SizedBox(height: 8),
            _PrimaryButton(
              label: 'Tuma kwa mnunuzi',
              busy: false,
              onPressed: allPicked ? null : _submit,
            ),
            const SizedBox(height: 4),
            TextButton(
              onPressed: () => Navigator.of(context).maybePop(),
              child: const Text('Rudi'),
            ),
          ],
        ),
      ),
    );
  }
}

class _LineImage extends StatelessWidget {
  const _LineImage({required this.url});

  final String url;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: Container(
        width: 48,
        height: 48,
        color: Colors.grey.shade200,
        child: url.isEmpty
            ? const Icon(Icons.inventory_2_outlined, color: sellerGray)
            : Image.network(
                url,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) =>
                    const Icon(Icons.inventory_2_outlined, color: sellerGray),
              ),
      ),
    );
  }
}
