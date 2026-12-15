// A key field that hides what is typed without being a password field. A
// password field (obscureText, or one with suggestions switched off) brings
// up the phone's secure keyboard, which on several phones cannot switch
// input method, paste from the clipboard strip or use the person's own
// keyboard at all. This one stays an ordinary text field and only draws its
// text as dots while [masked].

import 'package:flutter/widgets.dart';

class MaskedTextController extends TextEditingController {
  MaskedTextController({super.text});

  bool get masked => _masked;
  bool _masked = true;
  set masked(bool value) {
    if (value == _masked) return;
    _masked = value;
    notifyListeners();
  }

  @override
  TextSpan buildTextSpan({required BuildContext context, TextStyle? style, required bool withComposing}) => _masked
      ? TextSpan(style: style, text: '•' * text.length)
      : super.buildTextSpan(context: context, style: style, withComposing: withComposing);
}
