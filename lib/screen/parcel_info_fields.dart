import 'package:flutter/material.dart';

import '../model/parcel_info.dart';
import '../utils/style.dart';

/// "Ukubwa wa mzigo" on the product form: the parcel size (required for a
/// new listing), whether it breaks easily, and an optional weight. Kept out
/// of the form's state so it can be tested on its own; the form owns the
/// values and [weightController]. Validates with the enclosing [Form].
class ParcelInfoFields extends StatelessWidget {
  const ParcelInfoFields({
    super.key,
    required this.parcelSize,
    required this.fragile,
    required this.weightController,
    required this.onSizeChanged,
    required this.onFragileChanged,
  });

  /// One of [parcelSizes], or null while a new listing has not picked one.
  final String? parcelSize;
  final bool fragile;
  final TextEditingController weightController;
  final ValueChanged<String> onSizeChanged;
  final ValueChanged<bool> onFragileChanged;

  @override
  Widget build(BuildContext context) {
    final selected = parcelSizeOrNull(parcelSize);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFF6F8F8),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: sellerGreen.withValues(alpha: 0.14)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Ukubwa wa mzigo',
            style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
          ),
          const SizedBox(height: 4),
          const Text(
            'Kituo cha Kariakoonline kinatumia hivi kufunga na kusafirisha '
            'mzigo kwa mnunuzi aliye mkoani.',
            style: TextStyle(color: sellerGray, height: 1.4, fontSize: 13),
          ),
          const SizedBox(height: 10),
          FormField<String>(
            // The value lives in the form screen; check what it has now.
            validator: (_) => parcelSizeError(parcelSize),
            builder: (field) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final size in parcelSizes)
                      ChoiceChip(
                        label: Text(parcelSizeLabel(size)),
                        selected: selected == size,
                        selectedColor: sellerGreen.withValues(alpha: 0.18),
                        labelStyle: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: selected == size ? sellerGreen : sellerBlack,
                        ),
                        onSelected: (_) {
                          onSizeChanged(size);
                          field.didChange(size);
                        },
                      ),
                  ],
                ),
                if (selected != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    parcelSizeHint(selected),
                    style: TextStyle(
                      fontSize: 13,
                      color: Colors.grey.shade700,
                    ),
                  ),
                ],
                if (field.hasError) ...[
                  const SizedBox(height: 6),
                  Text(
                    field.errorText!,
                    style: TextStyle(
                      fontSize: 13,
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 4),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Inavunjika kwa urahisi'),
            subtitle: const Text('Mfano glasi, vioo au vifaa vya umeme'),
            value: fragile,
            onChanged: onFragileChanged,
          ),
          TextFormField(
            controller: weightController,
            decoration: const InputDecoration(
              labelText: 'Uzito (kg)',
              helperText: 'Si lazima. Uzito wa kipande kimoja.',
            ),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            validator: parcelWeightError,
          ),
        ],
      ),
    );
  }
}
