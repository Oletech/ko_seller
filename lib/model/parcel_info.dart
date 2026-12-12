// Hub delivery, Phase 1, section 2: every product says how big a parcel it
// makes (`parcelSize`), whether it breaks easily (`fragile`) and, if the
// seller knows it, its weight (`weightKg`). The hub uses them to price
// packing and the bus. Missing on an older product: `medium`, not fragile,
// no weight.

/// The values `parcelSize` takes, smallest first.
const List<String> parcelSizes = ['small', 'medium', 'large', 'heavy'];

const String defaultParcelSize = 'medium';

/// What the seller sees for each size.
String parcelSizeLabel(String size) {
  switch (size) {
    case 'small':
      return 'Ndogo';
    case 'medium':
      return 'Kati';
    case 'large':
      return 'Kubwa';
    case 'heavy':
      return 'Nzito';
  }
  return size;
}

/// A hint for each size, so the seller picks the right one.
String parcelSizeHint(String size) {
  switch (size) {
    case 'small':
      return 'Inaingia mfukoni, mfano simu au vipodozi';
    case 'medium':
      return 'Kama sanduku la viatu';
    case 'large':
      return 'Kama boksi la TV ndogo au begi';
    case 'heavy':
      return 'Zaidi ya kilo 10, mfano jiko au mashine';
  }
  return '';
}

/// [raw] as one of [parcelSizes], or null when it is not one.
String? parcelSizeOrNull(dynamic raw) {
  final value = '${raw ?? ''}'.trim().toLowerCase();
  return parcelSizes.contains(value) ? value : null;
}

/// [raw] as one of [parcelSizes]; [defaultParcelSize] when missing or unknown.
String normalizeParcelSize(dynamic raw) =>
    parcelSizeOrNull(raw) ?? defaultParcelSize;

/// Why the size cannot be saved, or null. A new listing must pick one.
String? parcelSizeError(String? size) =>
    parcelSizeOrNull(size) == null ? 'Chagua ukubwa wa mzigo.' : null;

/// The weight the seller typed, in kg; null when empty or not valid.
/// Accepts a comma as the decimal sign.
double? parseParcelWeight(String text) {
  final value = double.tryParse(text.trim().replaceAll(',', '.'));
  if (value == null || !value.isFinite || value <= 0) return null;
  return value;
}

/// Why the weight field cannot be saved, or null. It is optional; when
/// filled it must be a number above 0 (and a sane one).
String? parcelWeightError(String? text) {
  final trimmed = (text ?? '').trim();
  if (trimmed.isEmpty) return null;
  final value = double.tryParse(trimmed.replaceAll(',', '.'));
  if (value == null || !value.isFinite) return 'Andika uzito kwa namba.';
  if (value <= 0) return 'Uzito lazima uwe zaidi ya 0.';
  if (value > 1000) return 'Uzito ni mkubwa mno. Andika kwa kilo.';
  return null;
}
