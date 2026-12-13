import 'dart:async';

import 'package:dsh_client/dsh_client.dart' hide SettingsSection;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/connection_state.dart';
import '../../state/voice_state.dart';
import 'settings_widgets.dart';

/// Host-owned models have no files to manage on this phone.
class RemoteSpeechSettings extends ConsumerStatefulWidget {
  const RemoteSpeechSettings({super.key, required this.host});
  final HostConnection? host;

  @override
  ConsumerState<RemoteSpeechSettings> createState() => _RemoteSpeechSettingsState();
}

class _RemoteSpeechSettingsState extends ConsumerState<RemoteSpeechSettings> {
  String? _pending;

  Future<void> _change(String id, Future<void> Function() action) async {
    if (_pending != null) return;
    setState(() => _pending = id);
    try {
      await action();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(context.l10n.commonFailedTryAgain)));
      }
    } finally {
      if (mounted) {
        setState(() => _pending = null);
        // Only read the result; a lost reply is not a reason to repeat a write.
        ref.invalidate(remoteSpeechCatalogProvider);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final host = widget.host;
    if (host == null) {
      return SettingsSection(title: l10n.commonRemoteHost, children: [SettingsTile(title: l10n.commonNotConnected)]);
    }
    final catalog = ref.watch(remoteSpeechCatalogProvider);
    return SettingsSection(
      title: '${l10n.voiceModelSection} · ${host.label}',
      footer: catalog.value?.providers.isNotEmpty == true ? Text(l10n.voiceRemoteFooter) : null,
      children: catalog.when(
        loading: () => [SettingsTile(title: l10n.stateLoading)],
        error: (_, _) => [
          SettingsTile(
            title: l10n.voiceSettingsFailed,
            trailing: TextButton(
              onPressed: () => ref.invalidate(remoteSpeechCatalogProvider),
              child: Text(l10n.commonRetry),
            ),
          ),
        ],
        data: (data) => data == null || data.providers.isEmpty
            ? [SettingsTile(title: l10n.voiceRemoteUnavailable)]
            : [for (final provider in data.providers) _row(host.client, data, provider, catalog.isLoading)],
      ),
    );
  }

  Widget _row(DshClient client, SpeechCatalog catalog, SpeechProviderView provider, bool loading) {
    final l10n = context.l10n;
    final id = provider.id;
    final selected = id == catalog.providerId;
    final location = provider.location == 'cloud' ? l10n.voiceRemoteCloud : l10n.commonRemoteHost;
    final status = switch (provider.phase) {
      'downloading' => l10n.voiceModelDownloading,
      'checking' || 'loading' => l10n.voiceModelPreparing,
      'cancelling' => l10n.commonStopping,
      'failed' => l10n.voiceModelFailed,
      'cancelled' || 'unprepared' => l10n.voiceModelAbsent,
      _ => provider.usable ? l10n.voiceModelReady : l10n.stateChatModelUnavailable,
    };
    final (String, Future<void> Function())? action = switch (provider.phase) {
      'unprepared' || 'cancelled' || 'failed' => (l10n.voiceModelDownload, () => client.prepareSpeech(id)),
      'checking' || 'downloading' || 'loading' => (l10n.commonCancel, () => client.cancelSpeechPreparation(id)),
      _ when provider.usable && !selected => (l10n.voiceRemoteUse, () => client.configureSpeech(providerId: id)),
      _ => null,
    };
    return SettingsTile(
      key: ValueKey('remote-speech-$id'),
      title: provider.name,
      subtitle: [location, status, if (selected) l10n.commonDefault].join(' · '),
      trailing: _pending == id
          ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2))
          : action == null
          ? null
          : TextButton(
              onPressed: _pending != null || loading ? null : () => unawaited(_change(id, action.$2)),
              child: Text(action.$1),
            ),
    );
  }
}
