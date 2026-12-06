enum PhoneOperatorRequestOutcome { success, failure, cancelled }

/// One attempted HTTP request. Both timestamps use the same monotonic clock.
final class PhoneOperatorRequestReceipt {
  const PhoneOperatorRequestReceipt({
    required this.requestId,
    required this.nativeTaskId,
    required this.startedAt,
    required this.endedAt,
    required this.outcome,
    required this.inputTokens,
    required this.outputTokens,
    required this.cachedInputTokens,
    required this.cachedInputSource,
  });

  final String requestId;
  final int nativeTaskId;
  final Duration startedAt;
  final Duration endedAt;
  final PhoneOperatorRequestOutcome outcome;

  /// Provider-reported counts, with the provider's own cache semantics. Null means absent.
  final int? inputTokens;
  final int? outputTokens;
  final int? cachedInputTokens;

  /// Field path relative to the provider's usage object, e.g. prompt_tokens_details.cached_tokens.
  final String? cachedInputSource;
}
