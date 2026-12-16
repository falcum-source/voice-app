import 'package:material_ui/material_ui.dart';

import 'motion.dart';

/// A password box with an eye button that shows or hides what was typed.
class PasswordField extends StatefulWidget {
  const PasswordField({
    super.key,
    required this.controller,
    this.label = 'Password',
    this.autofillHints,
    this.autofocus = false,
    this.focusNode,
    this.readOnly = false,
    this.helperText,
    this.onSubmitted,
  });

  final TextEditingController controller;
  final String label;
  final Iterable<String>? autofillHints;
  final bool autofocus;
  final FocusNode? focusNode;
  final bool readOnly;
  final String? helperText;
  final ValueChanged<String>? onSubmitted;

  @override
  State<PasswordField> createState() => _PasswordFieldState();
}

class _PasswordFieldState extends State<PasswordField> {
  bool hidden = true;
  bool get isCode => widget.autofillHints?.contains(AutofillHints.oneTimeCode) ?? false;

  @override
  Widget build(BuildContext context) => TextField(
    controller: widget.controller,
    obscureText: hidden,
    readOnly: widget.readOnly,
    autocorrect: false,
    enableSuggestions: false,
    smartDashesType: SmartDashesType.disabled,
    smartQuotesType: SmartQuotesType.disabled,
    autofocus: widget.autofocus,
    focusNode: widget.focusNode,
    autofillHints: widget.autofillHints,
    decoration: InputDecoration(
      labelText: widget.label,
      helperText: widget.helperText,
      helperMaxLines: isCode ? 6 : 3,
      suffixIcon: IconButton(
        tooltip: isCode ? (hidden ? 'Show code' : 'Hide code') : (hidden ? 'Show password' : 'Hide password'),
        icon: MotionIcon(hidden ? Icons.visibility_outlined : Icons.visibility_off_outlined),
        onPressed: () => setState(() => hidden = !hidden),
      ),
    ),
    onSubmitted: widget.onSubmitted,
  );
}
