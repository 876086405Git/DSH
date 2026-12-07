// Pure-Dart unit formatting helpers shared across state and settings layers.

/// `262144` → `256K`, `128000` → `128K`, `1000000` → `1M`.
String formatTokens(int value) {
  if (value >= 1000000 && value % 1000000 == 0) return '${value ~/ 1000000}M';
  if (value >= 1048576 && value % 1048576 == 0) return '${value ~/ 1048576}M';
  if (value >= 1000 && value % 1000 == 0) return '${value ~/ 1000}K';
  if (value >= 1024 && value % 1024 == 0) return '${value ~/ 1024}K';
  return '$value';
}
