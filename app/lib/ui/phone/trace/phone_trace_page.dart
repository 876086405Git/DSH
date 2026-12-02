import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../../l10n/l10n.dart';
import '../../../phone/trace/phone_trace.dart';
import '../../../phone/trace/phone_trace_channel.dart';
import '../../../state/artifacts.dart';
import '../../../state/connection_state.dart';
import '../../../state/phone_operator_state.dart';
import '../../common/brief_notice.dart';
import '../../common/list_page_row.dart';
import '../../shell/page_frame.dart';
import '../../theme/app_icons.dart';

/// A deliberately small developer view of the bounded local task records.
class PhoneTracePage extends ConsumerStatefulWidget {
  const PhoneTracePage({super.key});

  @override
  ConsumerState<PhoneTracePage> createState() => _PhoneTracePageState();
}

class _PhoneTracePageState extends ConsumerState<PhoneTracePage> {
  static const _channel = PhoneTraceChannel();
  late Future<List<PhoneTraceEntry>> _entries;
  String? _exporting;

  @override
  void initState() {
    super.initState();
    _entries = _channel.list();
  }

  Future<void> _export(PhoneTraceEntry entry, {required bool save}) async {
    if (_exporting != null) return;
    final client = ref.read(localConnectionProvider).value?.client;
    final files = ref.read(filesChannelProvider);
    setState(() => _exporting = entry.traceId);
    try {
      final json = await _channel.exportJson(
        entry.traceId,
        localClient: client,
        requestLog: ref.read(phoneOperatorRequestLogProvider),
      );
      if (json == null) throw const FormatException('Phone trace no longer retained');
      if (save) {
        final operation = await (await getTemporaryDirectory()).createTemp('phone-trace-');
        try {
          final name = 'phone-trace-${entry.traceId}.json';
          final file = await File('${operation.path}/$name').writeAsString(json, flush: true);
          final location = await files.saveToDownloads(file.path, name: name, mime: 'application/json');
          if (mounted) showBriefNotice(context, context.l10n.stateDiagnosticsSaved(location));
        } finally {
          try {
            await operation.delete(recursive: true);
          } on FileSystemException {
            // A cache cleanup failure cannot replace the native copy result.
          }
        }
      } else {
        await Clipboard.setData(ClipboardData(text: json));
        if (mounted) showBriefNotice(context, context.l10n.pluginsDiagnosticsCopied);
      }
    } catch (error) {
      if (mounted && !saveWindowDismissed(error)) showBriefNotice(context, context.l10n.commonFailedTryAgain);
    } finally {
      if (mounted) setState(() => _exporting = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AppPage.list(
      title: '${l10n.phoneControlTitle} · ${l10n.activityTraceTitle}',
      actions: [
        IconButton(
          icon: const Icon(AppIcons.refresh),
          tooltip: l10n.phoneActionLogRefresh,
          onPressed: () => setState(() => _entries = _channel.list()),
        ),
      ],
      children: [
        FutureBuilder<List<PhoneTraceEntry>>(
          future: _entries,
          builder: (context, snapshot) {
            if (snapshot.hasError) return Center(child: Text(l10n.commonFailedTryAgain));
            final entries = snapshot.data;
            if (entries == null) return const Center(child: CircularProgressIndicator());
            if (entries.isEmpty) return Center(child: Text(l10n.phoneActionLogEmpty));
            return ListPageCard(
              children: [
                for (final entry in entries)
                  ListPageRow(
                    title: '${l10n.botsTaskId}: ${entry.taskId ?? '—'}',
                    subtitle: '${entry.callCount} · ${entry.elapsedMs == null ? '—' : '${entry.elapsedMs} ms'}',
                    trailing: _exporting == entry.traceId
                        ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2))
                        : Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                icon: const Icon(AppIcons.copy),
                                tooltip: l10n.commonCopy,
                                onPressed: _exporting == null ? () => _export(entry, save: false) : null,
                              ),
                              IconButton(
                                icon: const Icon(AppIcons.download),
                                tooltip: l10n.phoneDiagnosticsSave,
                                onPressed: _exporting == null ? () => _export(entry, save: true) : null,
                              ),
                            ],
                          ),
                    chevron: false,
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}
