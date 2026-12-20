import 'package:dsh_app/state/market_sidecar.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object?> _entry({
  String level = 'low',
  List<String> flags = const [],
  List<String> features = const [],
}) => {
  'version': '1.0.0',
  'tier': 'community',
  'title': {'zh': '测试插件', 'en': 'Test Plugin'},
  'dshGo': {'adapted': true, 'features': features},
  'risk': {'level': level, 'flags': flags},
};

void main() {
  group('NA v1.5 market sidecar flags and features', () {
    test('before-send raises risk to medium and requires confirmation', () {
      final sidecar = parseMarketSidecar({
        'schema': 1,
        'plugins': {
          '@acme/guard': _entry(level: 'low', flags: ['before-send']),
        },
      });
      final listing = sidecar.plugins['@acme/guard']!;
      expect(marketRiskFlagLevels['before-send'], MarketRisk.medium);
      expect(listing.risk, MarketRisk.medium);
      expect(listing.needsConfirm, isTrue);
    });

    test('canvas flag is low risk and does not block normal installs', () {
      final sidecar = parseMarketSidecar({
        'schema': 1,
        'plugins': {
          '@acme/board': _entry(level: 'low', flags: ['canvas'], features: ['native-canvas', 'native-theme', 'native-hooks']),
        },
      });
      final listing = sidecar.plugins['@acme/board']!;
      expect(marketRiskFlagLevels['canvas'], MarketRisk.low);
      expect(listing.risk, MarketRisk.low);
      expect(listing.needsConfirm, isFalse);
      expect(listing.features, containsAll(['native-canvas', 'native-theme', 'native-hooks']));
      expect(marketKnownFeatures, containsAll(['native-canvas', 'native-theme', 'native-hooks']));
    });
  });
}
