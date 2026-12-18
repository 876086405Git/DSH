import 'dart:convert';

import 'package:dsh_app/remote/secret_store.dart';
import 'package:dsh_app/remote/ssh/ssh_transport.dart';
import 'package:dsh_app/state/attachments.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/ui/common/discard_guard.dart';
import 'package:dsh_app/ui/remote/ssh_host_form.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../shell/golden_harness.dart';

const _keyHost = SshHostConfig(
  id: 'ssh-redaction-key',
  name: 'Mac Studio',
  host: '10.0.0.21',
  user: 'dev',
  auth: SshAuthMethod.privateKey,
);

const _pwHost = SshHostConfig(
  id: 'ssh-redaction-pw',
  name: 'Linux Box',
  host: '10.0.0.22',
  user: 'dev',
  auth: SshAuthMethod.password,
  dshMode: SshDshMode.attachOnly,
  remotePort: 3080,
);

const _savedKey = '-----BEGIN OPENSSH PRIVATE KEY-----\nSECRET-KEY-BODY-DO-NOT-DISPLAY\n-----END OPENSSH PRIVATE KEY-----';
const _replacementKey =
    '-----BEGIN OPENSSH PRIVATE KEY-----\nNEW-REPLACEMENT-KEY-MATERIAL\n-----END OPENSSH PRIVATE KEY-----';
const _savedPassphrase = 'saved-key-passphrase-999';
const _savedPassword = 'saved-ssh-password-888';
const _savedAttachToken = 'saved-attach-token-777';

class _StubPicker implements AttachmentPicker {
  _StubPicker(this.fileText);

  final String fileText;

  @override
  Future<String?> pickTextFile({int maxBytes = 64 * 1024}) async => fileText;

  @override
  Future<PickedAttachments> pickFiles({int limit = maxAttachments, int heldBytes = 0}) => throw UnimplementedError();

  @override
  Future<List<DraftAttachment>> pickImages({required int limit}) => throw UnimplementedError();

  @override
  Future<DraftAttachment?> takePhoto() => throw UnimplementedError();
}

void _assertNoSecretInAnyEditable(WidgetTester tester, List<String> forbiddenFragments) {
  final textFields = tester.widgetList<TextField>(find.byType(TextField));
  final editables = tester.widgetList<EditableText>(find.byType(EditableText));
  for (final fragment in forbiddenFragments) {
    for (final field in textFields) {
      expect(
        field.controller?.text ?? '',
        isNot(contains(fragment)),
        reason: 'TextField controller must never be prefilled with saved secret "$fragment"',
      );
    }
    for (final editable in editables) {
      expect(
        editable.controller.text,
        isNot(contains(fragment)),
        reason: 'EditableText controller must never contain saved secret "$fragment"',
      );
    }
    expect(
      find.textContaining(fragment),
      findsNothing,
      reason: 'Saved secret "$fragment" must never appear in the rendered widget tree',
    );
  }
}

Future<List<SshHostConfig?>> _openEditForm(
  WidgetTester tester, {
  required SshHostConfig host,
  required MemorySecretStore secrets,
  AttachmentPicker? picker,
  SshTransportFactory? transportFactory,
}) async {
  usePhoneSurface(tester);
  SharedPreferences.setMockInitialValues({
    HostsController.prefsKey: jsonEncode([host.toJson()]),
  });
  final returned = <SshHostConfig?>[];
  await tester.pumpWidget(
    goldenApp(
      brightness: Brightness.light,
      overrides: [
        secretStoreProvider.overrideWithValue(secrets),
        if (picker != null) attachmentPickerProvider.overrideWithValue(picker),
        if (transportFactory != null) sshTransportFactoryProvider.overrideWithValue(transportFactory),
      ],
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () async {
                final saved = await Navigator.of(context)
                    .push<SshHostConfig>(MaterialPageRoute(builder: (_) => SshHostFormPage(existing: host)));
                returned.add(saved);
              },
              child: const Text('Edit host'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Edit host'));
  await tester.pumpAndSettle();
  return returned;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('editing a saved private-key host never prefills key or passphrase and keeps them when left empty', (
    tester,
  ) async {
    final secrets = MemorySecretStore({
      SshSecrets.privateKeyKey(_keyHost.id): _savedKey,
      SshSecrets.passphraseKey(_keyHost.id): _savedPassphrase,
    });
    final returned = await _openEditForm(tester, host: _keyHost, secrets: secrets);

    _assertNoSecretInAnyEditable(tester, [_savedKey, 'SECRET-KEY-BODY-DO-NOT-DISPLAY', _savedPassphrase]);
    expect(find.byKey(const ValueKey('ssh-saved-private-key-banner')), findsOneWidget);
    expect(find.text('已保存私钥（留空保持不变）'), findsOneWidget);
    expect(find.text('已保存私钥密码（留空保持不变）'), findsOneWidget);
    expect(tester.widget<DiscardGuard>(find.byType(DiscardGuard)).isDirty(), isFalse);

    // Edit only the display name and save with secret fields untouched.
    await tester.enterText(find.widgetWithText(TextField, _keyHost.name), 'Mac Studio Renamed');
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();

    expect(returned.single?.name, 'Mac Studio Renamed');
    expect(secrets.values[SshSecrets.privateKeyKey(_keyHost.id)], _savedKey);
    expect(secrets.values[SshSecrets.passphraseKey(_keyHost.id)], _savedPassphrase);
  });

  testWidgets('entering a new private key or importing a key file replaces the stored private key', (tester) async {
    final secrets = MemorySecretStore({
      SshSecrets.privateKeyKey(_keyHost.id): _savedKey,
    });
    final returned = await _openEditForm(
      tester,
      host: _keyHost,
      secrets: secrets,
      picker: _StubPicker(_replacementKey),
    );

    _assertNoSecretInAnyEditable(tester, [_savedKey, 'SECRET-KEY-BODY-DO-NOT-DISPLAY']);

    final importBtn = find.text('从文件导入');
    await tester.ensureVisible(importBtn);
    await tester.tap(importBtn);
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('ssh-saved-private-key-banner')), findsNothing);
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();

    expect(returned.single?.id, _keyHost.id);
    expect(secrets.values[SshSecrets.privateKeyKey(_keyHost.id)], _replacementKey);
  });

  testWidgets('explicitly clearing saved private key requires a new key or switching auth method', (tester) async {
    final secrets = MemorySecretStore({
      SshSecrets.privateKeyKey(_keyHost.id): _savedKey,
      SshSecrets.passphraseKey(_keyHost.id): _savedPassphrase,
    });
    final returned = await _openEditForm(tester, host: _keyHost, secrets: secrets);

    final clearBtn = find.byKey(const ValueKey('ssh-clear-private-key'));
    await tester.ensureVisible(clearBtn);
    await tester.tap(clearBtn);
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('ssh-saved-private-key-banner')), findsNothing);
    expect(tester.widget<DiscardGuard>(find.byType(DiscardGuard)).isDirty(), isTrue);

    // Saving without a replacement private key is rejected while private-key auth is selected.
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();
    expect(find.byType(SshHostFormPage), findsOneWidget);
    expect(find.text('粘贴私钥（以 -----BEGIN 开头的整段文本）'), findsOneWidget);
    expect(returned, isEmpty);

    // Switching to password auth and saving removes the old private key and passphrase.
    final passwordTab = find.text('密码');
    await tester.ensureVisible(passwordTab);
    await tester.tap(passwordTab);
    await tester.pumpAndSettle();
    final pwField = find.byWidgetPredicate(
      (widget) => widget is TextField && widget.keyboardType == TextInputType.visiblePassword,
    );
    await tester.enterText(pwField, 'new-ssh-password');
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();

    expect(returned.single?.auth, SshAuthMethod.password);
    expect(secrets.values[SshSecrets.passwordKey(_keyHost.id)], 'new-ssh-password');
    expect(secrets.values.containsKey(SshSecrets.privateKeyKey(_keyHost.id)), isFalse);
    expect(secrets.values.containsKey(SshSecrets.passphraseKey(_keyHost.id)), isFalse);
  });

  testWidgets('password and attach token are never prefilled in plaintext even when tapping Show', (tester) async {
    final secrets = MemorySecretStore({
      SshSecrets.passwordKey(_pwHost.id): _savedPassword,
      SshSecrets.attachTokenKey(_pwHost.id): _savedAttachToken,
    });
    final returned = await _openEditForm(tester, host: _pwHost, secrets: secrets);

    _assertNoSecretInAnyEditable(tester, [_savedPassword, _savedAttachToken]);
    expect(find.text('已保存密码（留空保持不变）'), findsOneWidget);
    expect(find.text('已保存登录令牌（留空保持不变）'), findsOneWidget);

    // Tapping the Show eye button must never reveal the stored password.
    final showBtn = find.byTooltip('显示');
    await tester.ensureVisible(showBtn);
    await tester.tap(showBtn);
    await tester.pumpAndSettle();
    _assertNoSecretInAnyEditable(tester, [_savedPassword, _savedAttachToken]);

    // Saving with blank fields preserves both password and attach token.
    await tester.enterText(find.widgetWithText(TextField, _pwHost.name), 'Linux Box 2');
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();

    expect(returned.single?.name, 'Linux Box 2');
    expect(secrets.values[SshSecrets.passwordKey(_pwHost.id)], _savedPassword);
    expect(secrets.values[SshSecrets.attachTokenKey(_pwHost.id)], _savedAttachToken);
  });

  testWidgets('testing connection uses the saved private key without populating any text field', (tester) async {
    final secrets = MemorySecretStore({
      SshSecrets.privateKeyKey(_keyHost.id): _savedKey,
      SshSecrets.passphraseKey(_keyHost.id): _savedPassphrase,
    });
    SshConnectParams? seenParams;
    await _openEditForm(
      tester,
      host: _keyHost,
      secrets: secrets,
      transportFactory: (params, _) async {
        seenParams = params;
        throw StateError('stop after capturing connect params');
      },
    );

    _assertNoSecretInAnyEditable(tester, [_savedKey, _savedPassphrase]);
    await tester.tap(find.widgetWithText(FilledButton, '测试连接'));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();

    expect(seenParams?.secrets.privateKey, _savedKey);
    expect(seenParams?.secrets.passphrase, _savedPassphrase);
    _assertNoSecretInAnyEditable(tester, [_savedKey, _savedPassphrase]);
  });
}
