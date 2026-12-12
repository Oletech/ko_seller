import 'package:flutter/material.dart';

import '../model/order_item.dart';
import '../utils/style.dart';
import '../utils/utils.dart';

/// "Peleka kwenye Kituo cha Kariakoonline": on a hub order the store does
/// not deliver to the buyer. Once it has confirmed the buyer's payment it
/// takes the items to the hub within [DeliveryHubConfig.handoverHours], or
/// asks for a collector ([onRequestPickup], `requestHubPickup`). The hub
/// then says whether it received them. Replaces the store's own delivery
/// steps on the order sheet.
class HubHandoverCard extends StatelessWidget {
  const HubHandoverCard({
    super.key,
    required this.order,
    this.config = DeliveryHubConfig.defaults,
    this.busy = false,
    this.onRequestPickup,
    this.onCallHub,
    this.now,
  });

  final SellerOrder order;
  final DeliveryHubConfig config;
  final bool busy;
  final VoidCallback? onRequestPickup;

  /// Opens the phone app with the hub's number; hidden when null or the hub
  /// has no phone.
  final VoidCallback? onCallHub;

  /// For tests; the current time otherwise.
  final DateTime? now;

  @override
  Widget build(BuildContext context) {
    final stage = order.hubStage ?? HubHandoverStage.awaitingPayment;
    final handover = order.hubHandover;
    final deadline =
        hubHandoverDeadline(order.paymentConfirmedAt, config.handoverHours);
    final late = deadline != null && (now ?? DateTime.now()).isAfter(deadline);
    final (IconData icon, Color color) = switch (stage) {
      HubHandoverStage.received => (Icons.check_circle_outline, sellerGreen),
      HubHandoverStage.missing => (Icons.report_gmailerrorred, sellerRed),
      HubHandoverStage.pickupRequested => (
          Icons.directions_bike_outlined,
          sellerGreen,
        ),
      _ => (Icons.warehouse_outlined, sellerGreen),
    };
    final showHub = stage != HubHandoverStage.received;
    final canAskPickup = onRequestPickup != null &&
        (stage == HubHandoverStage.waiting ||
            stage == HubHandoverStage.missing);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: color.withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, color: color),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  hubHandoverTitle(stage, note: handover?.note ?? ''),
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    height: 1.3,
                    color: stage == HubHandoverStage.missing
                        ? sellerRed
                        : sellerBlack,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            _message(stage),
            style: const TextStyle(fontSize: 14, height: 1.4),
          ),
          if (stage == HubHandoverStage.received &&
              handover?.receivedAt != null) ...[
            const SizedBox(height: 6),
            Text(
              'Kimepokea: ${formatDateTime(handover!.receivedAt!)}',
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: sellerBlack,
              ),
            ),
          ],
          if (stage == HubHandoverStage.pickupRequested &&
              handover?.requestedAt != null) ...[
            const SizedBox(height: 6),
            Text(
              'Uliomba: ${formatDateTime(handover!.requestedAt!)}',
              style: TextStyle(fontSize: 13, color: Colors.grey.shade800),
            ),
          ],
          if (stage == HubHandoverStage.waiting ||
              stage == HubHandoverStage.pickupRequested ||
              stage == HubHandoverStage.missing) ...[
            const SizedBox(height: 8),
            Text(
              deadline == null
                  ? 'Peleka ndani ya saa ${config.handoverHours} tangu '
                      'uthibitishe malipo.'
                  : late
                      ? 'Muda umepita (${formatDateTime(deadline)}). '
                          'Peleka leo.'
                      : 'Peleka kabla ya ${formatDateTime(deadline)}',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w800,
                color: late ? sellerRed : sellerBlack,
              ),
            ),
          ],
          if (showHub) ...[
            const SizedBox(height: 12),
            _HubDetails(config: config, onCall: onCallHub),
          ],
          if (canAskPickup) ...[
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: busy ? null : onRequestPickup,
                icon: busy
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2.2),
                      )
                    : const Icon(Icons.directions_bike_outlined, size: 20),
                label: const Text(
                  'Omba mkusanyaji',
                  textAlign: TextAlign.center,
                ),
                style: FilledButton.styleFrom(
                  backgroundColor: sellerGreen,
                  foregroundColor: Colors.white,
                  minimumSize: const Size.fromHeight(52),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  textStyle: const TextStyle(
                    fontFamily: 'Muli',
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  String _message(HubHandoverStage stage) {
    switch (stage) {
      case HubHandoverStage.awaitingPayment:
        return 'Mnunuzi yuko mkoani, na Kariakoonline itamsafirishia mzigo. '
            'Akishakulipa na ukathibitisha malipo, peleka bidhaa kwenye '
            'Kituo cha Kariakoonline ndani ya saa ${config.handoverHours}.';
      case HubHandoverStage.waiting:
        return 'Mnunuzi amekulipa. Funga bidhaa vizuri na uzipeleke kituoni, '
            'au omba mkusanyaji aje kuzichukua. Usimpelekee mnunuzi mwenyewe.';
      case HubHandoverStage.pickupRequested:
        return 'Kariakoonline itatuma mtu kuchukua bidhaa. Ziandae zikiwa '
            'zimefungwa vizuri.';
      case HubHandoverStage.received:
        return 'Kariakoonline itafunga na kusafirisha mzigo kwa mnunuzi. '
            'Huna kingine cha kufanya kwenye oda hii.';
      case HubHandoverStage.missing:
        return 'Wasiliana na Kituo cha Kariakoonline haraka, kisha peleka '
            'bidhaa au omba mkusanyaji tena.';
    }
  }
}

class _HubDetails extends StatelessWidget {
  const _HubDetails({required this.config, this.onCall});

  final DeliveryHubConfig config;
  final VoidCallback? onCall;

  @override
  Widget build(BuildContext context) {
    final phone = config.hubPhone.trim();
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            config.hubName,
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w800,
              color: sellerBlack,
            ),
          ),
          const SizedBox(height: 6),
          _row(Icons.place_outlined, config.hubAddress),
          if (config.hubHours.trim().isNotEmpty)
            _row(Icons.schedule_outlined, config.hubHours),
          if (phone.isNotEmpty) _row(Icons.call_outlined, phone),
          if (phone.isNotEmpty && onCall != null) ...[
            const SizedBox(height: 6),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: onCall,
                icon: const Icon(Icons.call_outlined, size: 18),
                label: const Text('Piga simu kituo'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: sellerGreen,
                  side: const BorderSide(color: sellerGreen),
                  minimumSize: const Size.fromHeight(44),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _row(IconData icon, String text) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: sellerGray),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(fontSize: 14, height: 1.35),
            ),
          ),
        ],
      ),
    );
  }
}
