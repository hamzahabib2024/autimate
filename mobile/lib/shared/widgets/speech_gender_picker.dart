import 'package:flutter/material.dart';

import '../../features/communication/domain/sentence_realiser.dart';
import '../../l10n/generated/app_localizations.dart';

/// Asks whether the child speaks as a boy or a girl.
///
/// Urdu verbs change with the speaker ("چاہتا ہوں" / "چاہتی ہوں"), so the
/// board cannot speak correctly for a girl without knowing. Optional, and it
/// says why it is asked, because it is used for nothing else.
class SpeechGenderPicker extends StatelessWidget {
  const SpeechGenderPicker({
    required this.value,
    required this.onChanged,
    super.key,
  });

  final UrduGender? value;
  final ValueChanged<UrduGender> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          l10n.speechGenderTitle,
          style: Theme.of(context).textTheme.titleSmall,
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            ChoiceChip(
              key: const ValueKey('speech-gender-girl'),
              label: Text(l10n.speechGenderGirl),
              selected: value == UrduGender.feminine,
              onSelected: (_) => onChanged(UrduGender.feminine),
            ),
            ChoiceChip(
              key: const ValueKey('speech-gender-boy'),
              label: Text(l10n.speechGenderBoy),
              selected: value == UrduGender.masculine,
              onSelected: (_) => onChanged(UrduGender.masculine),
            ),
          ],
        ),
      ],
    );
  }
}
