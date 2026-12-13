import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/ui/remote/devices_page.dart';
import 'package:dsh_client/dsh_client.dart' show DeviceBrowserInfo, DeviceInfo;
import 'package:flutter_test/flutter_test.dart';

final _zh = lookupL10n(AppLocale.zhCN);

DeviceInfo _device({String kind = 'unknown', String? model, DeviceBrowserInfo? browser}) =>
    DeviceInfo(id: 'd', kind: kind, secure: true, states: const [], model: model, browser: browser);

void main() {
  test('a device is named by its model, then its browser, then its kind', () {
    expect(deviceName(_zh, _device(kind: 'phone', model: 'iPhone 17 Pro')), 'iPhone 17 Pro');
    expect(
      deviceName(_zh, _device(kind: 'browser', browser: const DeviceBrowserInfo(name: 'Chrome', version: '142'))),
      'Chrome 142',
    );
    expect(deviceName(_zh, _device(kind: 'browser', browser: const DeviceBrowserInfo(name: 'Safari'))), 'Safari');
    expect(deviceName(_zh, _device(kind: 'desktop')), _zh.devicesKindDesktop);
    expect(deviceName(_zh, _device(kind: 'plugin-supplied')), _zh.devicesKindOther);
  });
}
