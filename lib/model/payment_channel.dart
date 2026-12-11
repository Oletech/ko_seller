import 'package:equatable/equatable.dart';

enum PaymentChannelType {
  lipaNamba,
  mpesa,
  tigopesa,
  airtelMoney,
  bankAccount,
  cashPickup,
  crypto,
  custom,
}

extension PaymentChannelTypeX on PaymentChannelType {
  String get label {
    switch (this) {
      case PaymentChannelType.lipaNamba:
        return 'Lipa Namba';
      case PaymentChannelType.mpesa:
        return 'M-Pesa';
      case PaymentChannelType.tigopesa:
        // Tigo Pesa was renamed Mixx by Yas; sellers know it by both names.
        return 'Mixx by Yas (Tigo Pesa)';
      case PaymentChannelType.airtelMoney:
        return 'Airtel Money';
      case PaymentChannelType.bankAccount:
        return 'Bank';
      case PaymentChannelType.cashPickup:
        return 'Cash Pickup';
      case PaymentChannelType.crypto:
        return 'Crypto';
      case PaymentChannelType.custom:
        return 'Custom';
    }
  }

  /// Fits under a payment-method circle.
  String get shortLabel =>
      this == PaymentChannelType.tigopesa ? 'Mixx by Yas' : label;

  static PaymentChannelType fromString(String raw) {
    return PaymentChannelType.values.firstWhere(
      (value) => value.name == raw,
      orElse: () => PaymentChannelType.custom,
    );
  }
}

class PaymentChannel extends Equatable {
  final String id;
  final PaymentChannelType type;
  final String displayName;
  final String accountNumber;
  final String instructions;
  final bool isPrimary;

  const PaymentChannel({
    required this.id,
    required this.type,
    required this.displayName,
    required this.accountNumber,
    this.instructions = '',
    this.isPrimary = false,
  });

  PaymentChannel copyWith({
    String? id,
    PaymentChannelType? type,
    String? displayName,
    String? accountNumber,
    String? instructions,
    bool? isPrimary,
  }) {
    return PaymentChannel(
      id: id ?? this.id,
      type: type ?? this.type,
      displayName: displayName ?? this.displayName,
      accountNumber: accountNumber ?? this.accountNumber,
      instructions: instructions ?? this.instructions,
      isPrimary: isPrimary ?? this.isPrimary,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'type': type.name,
      'displayName': displayName,
      'accountNumber': accountNumber,
      'instructions': instructions,
      'isPrimary': isPrimary,
    };
  }

  factory PaymentChannel.fromJson(Map<String, dynamic> json) {
    return PaymentChannel(
      id: json['id'] as String,
      type: PaymentChannelTypeX.fromString(
        (json['type'] ?? PaymentChannelType.custom.name) as String,
      ),
      displayName: json['displayName'] as String? ?? '',
      accountNumber: json['accountNumber'] as String? ?? '',
      instructions: json['instructions'] as String? ?? '',
      isPrimary: json['isPrimary'] as bool? ?? false,
    );
  }

  @override
  List<Object?> get props => [
        id,
        type,
        displayName,
        accountNumber,
        instructions,
        isPrimary,
      ];
}

/// Said wherever a seller adds or looks at payment methods: in direct
/// checkout these are copied onto every order and shown to the buyer.
const String buyersSeePaymentMethodNote =
    'Wanunuzi wanaona jina, namba na maelekezo haya wanapoagiza, ili wakulipe '
    'moja kwa moja.';

/// What the add-payment-method form asks for, per kind of method. Buyers see
/// the name, the number and the instructions when they order, so each field
/// is worded the way it appears on the seller's own account.
class PaymentChannelFormSpec {
  const PaymentChannelFormSpec({
    required this.nameLabel,
    required this.nameHint,
    required this.numberLabel,
    required this.numberHint,
    this.numberIsDigits = true,
    this.numberRequired = true,
    this.instructionsLabel = 'Maelekezo kwa mnunuzi (si lazima)',
    this.instructionsHint = 'Mfano: Tuma kisha utume SMS ya muamala',
    this.instructionsRequired = false,
  });

  final String nameLabel;
  final String nameHint;
  final String numberLabel;
  final String numberHint;
  final bool numberIsDigits;
  final bool numberRequired;
  final String instructionsLabel;
  final String instructionsHint;
  final bool instructionsRequired;
}

PaymentChannelFormSpec paymentChannelFormSpec(PaymentChannelType type) {
  switch (type) {
    case PaymentChannelType.lipaNamba:
      return const PaymentChannelFormSpec(
        nameLabel: 'Jina la biashara',
        nameHint: 'Jina linaloonekana mnunuzi akilipa',
        numberLabel: 'Lipa Namba',
        numberHint: 'Mfano: 5123456',
        instructionsHint: 'Mfano: M-Pesa Lipa Namba, au Mixx by Yas',
      );
    case PaymentChannelType.mpesa:
    case PaymentChannelType.tigopesa:
    case PaymentChannelType.airtelMoney:
      return PaymentChannelFormSpec(
        nameLabel: 'Jina kwenye ${type.shortLabel}',
        nameHint: 'Kama linavyoonekana mnunuzi akituma pesa',
        numberLabel: 'Namba ya ${type.shortLabel}',
        numberHint: 'Mfano: 0754 123 456',
      );
    case PaymentChannelType.bankAccount:
      return const PaymentChannelFormSpec(
        nameLabel: 'Jina la akaunti',
        nameHint: 'Jina lililo kwenye akaunti ya benki',
        numberLabel: 'Namba ya akaunti',
        numberHint: 'Mfano: 0150 1234 5678 00',
        numberIsDigits: false,
        instructionsLabel: 'Benki na tawi',
        instructionsHint: 'Mfano: CRDB, tawi la Kariakoo',
        instructionsRequired: true,
      );
    case PaymentChannelType.cashPickup:
      return const PaymentChannelFormSpec(
        nameLabel: 'Jina',
        nameHint: 'Jina la duka au la anayepokea pesa',
        numberLabel: 'Namba ya simu (si lazima)',
        numberHint: 'Mfano: 0754 123 456',
        numberRequired: false,
        instructionsLabel: 'Mahali pa kulipia',
        instructionsHint: 'Mfano: Dukani, Mtaa wa Congo, Kariakoo',
      );
    case PaymentChannelType.crypto:
    case PaymentChannelType.custom:
      return const PaymentChannelFormSpec(
        nameLabel: 'Jina',
        nameHint: 'Jina la akaunti',
        numberLabel: 'Namba au anwani ya kulipia',
        numberHint: '',
        numberIsDigits: false,
        instructionsLabel: 'Maelekezo kwa mnunuzi',
        instructionsHint: 'Eleza jinsi ya kukulipa',
        instructionsRequired: true,
      );
  }
}

/// Null when [number] is usable for [type]; otherwise what to fix, in
/// Swahili. Spaces and dashes are allowed; they are how people write numbers.
String? validatePaymentAccountNumber(PaymentChannelType type, String number) {
  final raw = number.trim();
  final digits = raw.replaceAll(RegExp(r'[\s-]'), '');
  final spec = paymentChannelFormSpec(type);
  if (raw.isEmpty) {
    return spec.numberRequired ? 'Weka ${spec.numberLabel.toLowerCase()}.' : null;
  }
  switch (type) {
    case PaymentChannelType.mpesa:
    case PaymentChannelType.tigopesa:
    case PaymentChannelType.airtelMoney:
    case PaymentChannelType.cashPickup:
      final ok = RegExp(r'^(0[67]\d{8}|\+?255[67]\d{8}|[67]\d{8})$')
          .hasMatch(digits);
      return ok ? null : 'Weka namba ya simu sahihi, mfano 0754 123 456.';
    case PaymentChannelType.lipaNamba:
      return RegExp(r'^\d{4,12}$').hasMatch(digits)
          ? null
          : 'Lipa Namba ni tarakimu 4 hadi 12 tu.';
    case PaymentChannelType.bankAccount:
      return RegExp(r'^[A-Za-z0-9]{6,25}$').hasMatch(digits)
          ? null
          : 'Weka namba ya akaunti ya benki (herufi na tarakimu 6 hadi 25).';
    case PaymentChannelType.crypto:
    case PaymentChannelType.custom:
      return null;
  }
}
