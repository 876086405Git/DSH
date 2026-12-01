import 'dart:convert';

import 'phone_operator_plan.dart';

/// [chunks] contains text deltas from one model response. Its producer must
/// signal an error for a truncated or refused response, even after a done line.
Stream<PhoneOperatorCommand> parsePhoneOperatorStream(Stream<String> chunks) async* {
  PhoneOperatorCommand? terminal;
  var receivedStep = false;
  await for (final line in chunks.transform(const LineSplitter())) {
    if (line.trim().isEmpty) continue;
    if (terminal != null) throw const FormatException('data after terminal phone command');
    final command = PhoneOperatorCommand.parse(jsonDecode(line));
    if (command is PhoneOperatorStep) {
      receivedStep = true;
      yield command;
    } else {
      terminal = command;
    }
  }
  if (terminal != null) {
    yield terminal;
  } else if (!receivedStep) {
    throw const FormatException('empty phone plan');
  }
}
