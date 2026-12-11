import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../provider/credit_provider.dart';
import '../services/seller_credit_service.dart';
import '../utils/pricing.dart';
import '../utils/style.dart';
import '../utils/utils.dart';

/// What the store and Kariakoonline owe each other in fees.
///
/// With an owe limit (the normal case) the screen shows what the store owes,
/// how close that is to the limit, how to pay and how the fee is worked out.
/// Without one it is the older prepaid screen: credit left and how to add
/// more. [neededFor] is set when the seller arrives from an order they could
/// not accept in the prepaid model, so the screen can say how much is
/// missing.
class CreditScreen extends StatefulWidget {
  const CreditScreen({super.key, this.neededFor});

  final int? neededFor;

  @override
  State<CreditScreen> createState() => _CreditScreenState();
}

class _CreditScreenState extends State<CreditScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final credit = context.read<CreditProvider>();
      credit.clearMessages();
      credit.refresh();
    });
  }

  @override
  Widget build(BuildContext context) {
    final credit = context.watch<CreditProvider>();
    final usesLimit = credit.usesOweLimit;
    final shortBy = usesLimit || widget.neededFor == null
        ? 0
        : (widget.neededFor! - credit.balance).clamp(0, 1 << 31);

    return Scaffold(
      backgroundColor: const Color(0xFFF6F7F7),
      appBar: AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        elevation: 0,
        title: Text(
          usesLimit ? 'Ada za Kariakoonline' : 'Salio la duka',
          style:
              const TextStyle(fontWeight: FontWeight.w800, color: sellerBlack),
        ),
      ),
      body: RefreshIndicator(
        color: sellerGreen,
        onRefresh: credit.refresh,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
          children: [
            if (usesLimit)
              OwedCard(
                balance: credit.balance,
                oweLimit: credit.oweLimit,
                known: credit.hasBalance,
              )
            else
              _BalanceCard(credit: credit),
            if (shortBy > 0) ...[
              const SizedBox(height: 12),
              _Banner(
                color: sellerRed,
                icon: Icons.error_outline,
                text:
                    'Unahitaji ${formatShillings(shortBy)} zaidi ili kukubali oda inayosubiri.',
              ),
            ],
            if (credit.error != null) ...[
              const SizedBox(height: 12),
              _Banner(
                color: sellerRed,
                icon: Icons.error_outline,
                text: credit.error!,
              ),
            ],
            if (credit.notice != null) ...[
              const SizedBox(height: 12),
              _Banner(
                color: sellerGreen,
                icon: Icons.check_circle_outline,
                text: credit.notice!,
              ),
            ],
            const SizedBox(height: 24),
            if (usesLimit) ...[
              const _SectionTitle('Jinsi inavyofanya kazi'),
              const SizedBox(height: 8),
              FeeExample(
                percent: credit.commissionPercent,
                oweLimit: credit.oweLimit,
              ),
              const SizedBox(height: 24),
              const _SectionTitle('Jinsi ya kulipa'),
              const SizedBox(height: 8),
              _HowToPay(credit: credit),
            ] else ...[
              const _SectionTitle('Ongeza salio'),
              const SizedBox(height: 8),
              _TopUp(credit: credit),
              const SizedBox(height: 24),
              const _SectionTitle('Jinsi inavyofanya kazi'),
              const SizedBox(height: 8),
              _HowItWorks(percent: credit.commissionPercent),
            ],
            const SizedBox(height: 24),
            const _SectionTitle('Historia'),
            const SizedBox(height: 8),
            _History(entries: credit.entries, showOwed: usesLimit),
          ],
        ),
      ),
    );
  }
}

class _BalanceCard extends StatelessWidget {
  const _BalanceCard({required this.credit});

  final CreditProvider credit;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: sellerGreen,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Salio lako',
            style: TextStyle(color: Colors.white70, fontSize: 14),
          ),
          const SizedBox(height: 6),
          if (!credit.hasBalance && credit.loading)
            const SizedBox(
              height: 40,
              width: 40,
              child: Padding(
                padding: EdgeInsets.all(8),
                child: CircularProgressIndicator(
                  strokeWidth: 2.4,
                  valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                ),
              ),
            )
          else
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                formatShillings(credit.balance),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 34,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          const SizedBox(height: 10),
          Text(
            credit.balance <= 0
                ? 'Salio limeisha. Ongeza ili uweze kukubali oda.'
                : 'Linatumika kulipa ada unapokubali oda.',
            style: const TextStyle(color: Colors.white, fontSize: 14),
          ),
        ],
      ),
    );
  }
}

/// The headline in the owe-limit model: what the store owes, against the
/// limit at which it stops getting orders.
class OwedCard extends StatelessWidget {
  const OwedCard({
    super.key,
    required this.balance,
    required this.oweLimit,
    required this.known,
  });

  /// Below zero when the store owes fees.
  final int balance;
  final int oweLimit;

  /// False until the balance has been read.
  final bool known;

  @override
  Widget build(BuildContext context) {
    final owed = balance < 0 ? -balance : 0;
    final blocked = known && oweLimit > 0 && owed >= oweLimit;
    final hasCredit = balance > 0;
    final color = blocked ? sellerRed : sellerGreen;
    final String label;
    final String detail;
    if (hasCredit) {
      label = 'Una salio';
      detail = 'Hudaiwi. Ada za oda zijazo zitakatwa kwenye salio hili kwanza.';
    } else if (owed == 0) {
      label = 'Unadaiwa';
      detail = 'Hudaiwi chochote. Ada ya kila oda unayokubali itaonekana hapa.';
    } else if (blocked) {
      label = 'Unadaiwa';
      detail =
          'Umefika kikomo cha ${formatShillings(oweLimit)}. Hupokei oda mpya hadi ulipe.';
    } else {
      label = 'Unadaiwa';
      detail =
          'Unaweza kudaiwa hadi ${formatShillings(oweLimit)}. Ukifika hapo, hupokei oda mpya hadi ulipe.';
    }
    final progress =
        oweLimit <= 0 ? 0.0 : (owed / oweLimit).clamp(0.0, 1.0).toDouble();

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(color: Colors.white70, fontSize: 14),
          ),
          const SizedBox(height: 6),
          if (!known)
            const SizedBox(
              height: 40,
              width: 40,
              child: Padding(
                padding: EdgeInsets.all(8),
                child: CircularProgressIndicator(
                  strokeWidth: 2.4,
                  valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                ),
              ),
            )
          else
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                formatShillings(hasCredit ? balance : owed),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 34,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          if (known && !hasCredit) ...[
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 8,
                backgroundColor: Colors.white24,
                valueColor: const AlwaysStoppedAnimation<Color>(Colors.white),
                semanticsLabel: 'Unadaiwa kiasi gani kati ya kikomo',
                semanticsValue:
                    '${formatShillings(owed)} kati ya ${formatShillings(oweLimit)}',
              ),
            ),
            const SizedBox(height: 6),
            SizedBox(
              width: double.infinity,
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                spacing: 12,
                children: [
                  Text(
                    formatShillings(owed),
                    style: const TextStyle(color: Colors.white, fontSize: 13),
                  ),
                  Text(
                    'Kikomo ${formatShillings(oweLimit)}',
                    style: const TextStyle(color: Colors.white, fontSize: 13),
                  ),
                ],
              ),
            ),
          ],
          if (known) ...[
            const SizedBox(height: 10),
            Text(
              detail,
              style: const TextStyle(
                  color: Colors.white, fontSize: 14, height: 1.35),
            ),
          ],
        ],
      ),
    );
  }
}

/// The fee, worked through with one price, so a seller can check it against
/// their own listings.
class FeeExample extends StatelessWidget {
  const FeeExample({super.key, required this.percent, required this.oweLimit});

  final double percent;
  final int oweLimit;

  @override
  Widget build(BuildContext context) {
    const own = 20000;
    final market = marketPriceFor(own, percent);
    final fee = feeFor(own, percent);
    final rate = formatPercent(percent);
    final steps = percent > 0
        ? [
            'Unaweka bei unayotaka kulipwa. Mfano: ${formatShillings(own)}.',
            'Kariakoonline inaongeza $rate% juu yake. Wanunuzi wanaona ${formatShillings(market)}.',
            'Mnunuzi anakulipa wewe ${formatShillings(market)} anapopokea mzigo. ${formatShillings(own)} ni zako, ${formatShillings(fee)} ni ada ya Kariakoonline.',
            'Unapokubali oda, ada hiyo inaongezwa kwenye unachodaiwa.',
            'Ukidaiwa ${formatShillings(oweLimit)}, hupokei oda mpya hadi ulipe.',
            'Mauzo yasipofanyika, omba ada irudishwe kutoka kwenye oda husika.',
          ]
        : [
            'Mnunuzi anakulipa wewe moja kwa moja anapopokea mzigo.',
            'Kwa sasa Kariakoonline haitozi ada kwenye oda.',
          ];
    return _Panel(child: _Steps(steps: steps));
  }
}

class _HowToPay extends StatelessWidget {
  const _HowToPay({required this.credit});

  final CreditProvider credit;

  @override
  Widget build(BuildContext context) {
    final instructions = credit.paymentInstructions;
    final owed = credit.owed;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Panel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (owed > 0) ...[
                Text(
                  'Kiasi cha kulipa: ${formatShillings(owed)}',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: sellerBlack,
                  ),
                ),
                const SizedBox(height: 8),
              ],
              SelectableText(
                instructions.isNotEmpty
                    ? instructions
                    : 'Wasiliana na Kariakoonline ili ulipe ada unazodaiwa.',
                style: const TextStyle(
                  fontSize: 15,
                  height: 1.4,
                  color: sellerBlack,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Malipo yako yakipokelewa, yataonekana kwenye historia hapa chini na unachodaiwa kitapungua.',
                style: TextStyle(
                  fontSize: 13,
                  height: 1.35,
                  color: Colors.grey.shade700,
                ),
              ),
            ],
          ),
        ),
        if (credit.canBuyInApp) ...[
          const SizedBox(height: 12),
          _TopUp(credit: credit),
        ],
      ],
    );
  }
}

class _Steps extends StatelessWidget {
  const _Steps({required this.steps});

  final List<String> steps;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        for (var i = 0; i < steps.length; i++)
          Padding(
            padding: EdgeInsets.only(bottom: i == steps.length - 1 ? 0 : 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 24,
                  height: 24,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: sellerGreen.withValues(alpha: 0.12),
                    shape: BoxShape.circle,
                  ),
                  child: Text(
                    '${i + 1}',
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      color: sellerGreen,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    steps[i],
                    style: const TextStyle(
                      fontSize: 15,
                      height: 1.35,
                      color: sellerBlack,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _TopUp extends StatelessWidget {
  const _TopUp({required this.credit});

  final CreditProvider credit;

  @override
  Widget build(BuildContext context) {
    if (!credit.storeChecked) {
      return const _Panel(
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: 12),
          child: Center(
            child: SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(
                strokeWidth: 2.2,
                valueColor: AlwaysStoppedAnimation<Color>(sellerGreen),
              ),
            ),
          ),
        ),
      );
    }
    if (!credit.canBuyInApp) {
      // Honest fallback: no pack can be bought on this device (no Google
      // Play, iPhone, or the packs are not on sale yet). Staff can add credit
      // from the Kariakoonline console.
      return const _Panel(
        child: Text(
          'Kununua salio ndani ya app hakupatikani kwenye simu hii kwa sasa. '
          'Wasiliana na Kariakoonline ili uongezewe salio.',
          style: TextStyle(fontSize: 15, height: 1.4, color: sellerBlack),
        ),
      );
    }
    return Column(
      children: [
        for (final option in credit.packs)
          if (option.canBuy)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _PackTile(
                option: option,
                busy: credit.buyingProductId == option.pack.productId,
                enabled: !credit.isBuying,
                onBuy: () => credit.buy(option),
              ),
            ),
        Text(
          'Malipo hufanyika kupitia Google Play.',
          style: TextStyle(fontSize: 13, color: Colors.grey.shade700),
        ),
      ],
    );
  }
}

class _PackTile extends StatelessWidget {
  const _PackTile({
    required this.option,
    required this.busy,
    required this.enabled,
    required this.onBuy,
  });

  final CreditPackOption option;
  final bool busy;
  final bool enabled;
  final VoidCallback onBuy;

  @override
  Widget build(BuildContext context) {
    return _Panel(
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Salio ${formatShillings(option.pack.credit)}',
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: sellerBlack,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Bei: ${option.store!.price}',
                  style: TextStyle(fontSize: 14, color: Colors.grey.shade700),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          SizedBox(
            height: 46,
            child: FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: sellerGreen,
                foregroundColor: Colors.white,
                textStyle: const TextStyle(
                  fontFamily: 'Muli',
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              onPressed: enabled ? onBuy : null,
              child: busy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.2,
                        valueColor: AlwaysStoppedAnimation<Color>(sellerGreen),
                      ),
                    )
                  : const Text('Nunua'),
            ),
          ),
        ],
      ),
    );
  }
}

class _HowItWorks extends StatelessWidget {
  const _HowItWorks({required this.percent});

  final double percent;

  @override
  Widget build(BuildContext context) {
    final rate = formatPercent(percent);
    final steps = [
      'Mnunuzi anakulipa wewe moja kwa moja anapopokea mzigo.',
      percent > 0
          ? 'Kariakoonline inaongeza $rate% juu ya bei yako. Unapokubali oda, ada hiyo inakatwa kwenye salio lako.'
          : 'Kwa sasa hakuna ada inayokatwa unapokubali oda.',
      'Ukishakubali, unaona namba ya simu na anwani ya mnunuzi.',
      'Mauzo yasipofanyika, omba ada irudishwe kutoka kwenye oda husika.',
    ];
    return _Panel(child: _Steps(steps: steps));
  }
}

class _History extends StatelessWidget {
  const _History({required this.entries, this.showOwed = false});

  final List<CreditEntry> entries;

  /// Show what was owed after each movement (the owe-limit model).
  final bool showOwed;

  @override
  Widget build(BuildContext context) {
    if (entries.isEmpty) {
      return _Panel(
        child: Text(
          'Bado hakuna miamala.',
          style: TextStyle(fontSize: 15, color: Colors.grey.shade700),
        ),
      );
    }
    return _Panel(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          for (var i = 0; i < entries.length; i++) ...[
            if (i > 0) Divider(height: 1, color: Colors.grey.shade200),
            _EntryRow(entry: entries[i], showOwed: showOwed),
          ],
        ],
      ),
    );
  }
}

String creditEntryTitle(CreditEntry entry) {
  final order = entry.orderNumber.isEmpty ? '' : ' #${entry.orderNumber}';
  switch (entry.type) {
    case 'starter':
      return 'Salio la kuanzia';
    case 'purchase':
      return 'Umenunua salio';
    case 'commission':
      return 'Ada ya oda$order';
    case 'reversal':
      return 'Ada imerudishwa$order';
    case 'payment':
      return 'Umelipa Kariakoonline';
    case 'admin_adjust':
      return entry.amount >= 0
          ? 'Kariakoonline imeongeza salio'
          : 'Kariakoonline imepunguza salio';
    default:
      return 'Muamala';
  }
}

class _EntryRow extends StatelessWidget {
  const _EntryRow({required this.entry, this.showOwed = false});

  final CreditEntry entry;
  final bool showOwed;

  @override
  Widget build(BuildContext context) {
    final incoming = entry.amount >= 0;
    final showNote =
        (entry.type == 'admin_adjust' || entry.type == 'payment') &&
            entry.note.trim().isNotEmpty;
    final after = entry.balanceAfter;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          Icon(
            incoming ? Icons.add_circle_outline : Icons.remove_circle_outline,
            color: incoming ? sellerGreen : sellerGray,
            size: 22,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  creditEntryTitle(entry),
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: sellerBlack,
                  ),
                ),
                if (showNote)
                  Text(
                    entry.note,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13, color: Colors.grey.shade700),
                  ),
                if (entry.createdAt != null)
                  Text(
                    formatDateTime(entry.createdAt!),
                    style: TextStyle(fontSize: 13, color: Colors.grey.shade600),
                  ),
                if (showOwed)
                  Text(
                    after < 0
                        ? 'Unadaiwa ${formatShillings(-after)}'
                        : after > 0
                            ? 'Salio ${formatShillings(after)}'
                            : 'Hudaiwi',
                    style: TextStyle(fontSize: 13, color: Colors.grey.shade600),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '${incoming ? '+' : '−'} ${formatShillings(entry.amount.abs())}',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w800,
              color: incoming ? sellerGreen : sellerBlack,
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: const TextStyle(
        fontSize: 16,
        fontWeight: FontWeight.w800,
        color: sellerBlack,
      ),
    );
  }
}

class _Panel extends StatelessWidget {
  const _Panel({required this.child, this.padding = const EdgeInsets.all(16)});

  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: padding,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: child,
    );
  }
}

class _Banner extends StatelessWidget {
  const _Banner({required this.color, required this.icon, required this.text});

  final Color color;
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(
                fontSize: 14,
                height: 1.35,
                color: sellerBlack,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
