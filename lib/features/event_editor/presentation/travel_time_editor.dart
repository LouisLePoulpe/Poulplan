import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/input/digits_formatter.dart';
import '../../../l10n/generated/app_localizations.dart';

/// « Temps de trajet »: a box to tick, then the minutes to plan before and
/// after the event. 0 means no travel time.
class TravelTimeEditor extends StatefulWidget {
  const TravelTimeEditor({
    super.key,
    required this.minutes,
    required this.onChanged,
  });

  final int minutes;
  final ValueChanged<int> onChanged;

  @override
  State<TravelTimeEditor> createState() => _TravelTimeEditorState();
}

class _TravelTimeEditorState extends State<TravelTimeEditor> {
  static const _suggested = 15;

  late bool _on = widget.minutes > 0;
  bool _justTicked = false;
  late final _text = TextEditingController(
    text: widget.minutes > 0 ? '${widget.minutes}' : '',
  );

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _toggle(bool? on) {
    setState(() {
      _on = on ?? false;
      _justTicked = _on;
    });
    if (_on) {
      // Selected, so that typing replaces the suggestion.
      _text.value = const TextEditingValue(
        text: '$_suggested',
        selection: TextSelection(baseOffset: 0, extentOffset: 2),
      );
    }
    widget.onChanged(_on ? _suggested : 0);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          secondary: const Icon(Icons.commute_outlined),
          title: Text(l10n.travelTime),
          subtitle: Text(l10n.travelTimeSubtitle),
          value: _on,
          onChanged: _toggle,
        ),
        if (_on)
          Padding(
            padding: const EdgeInsets.only(left: 40, bottom: 8),
            child: TextField(
              controller: _text,
              // Only when just ticked, not when opening an event.
              autofocus: _justTicked,
              keyboardType: TextInputType.number,
              maxLength: 3,
              inputFormatters: [
                const DigitsInputFormatter(),
                FilteringTextInputFormatter.digitsOnly,
              ],
              decoration: InputDecoration(
                labelText: l10n.travelMinutes,
                suffixText: 'min',
                counterText: '',
              ),
              onChanged: (text) => widget.onChanged(int.tryParse(text) ?? 0),
            ),
          ),
      ],
    );
  }
}
