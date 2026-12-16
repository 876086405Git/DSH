// 测试连接 / 重启 of one MCP server the Host manages, shared by the
// connectors list and a custom server's page.

import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';

import '../../../feel/feel.dart';
import '../../../l10n/l10n.dart';
import '../../common/app_sheet.dart';
import '../../common/brief_notice.dart';
import '../../common/sheet_title_bar.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';

/// Probes [name] and shows what it found.
Future<void> probeMcpServer(BuildContext context, DshClient client, String name) async {
  Feel.tick();
  McpProbeResult? result;
  Object? error;
  try {
    result = await client.probeMcpServer(name);
  } catch (e) {
    error = e;
  }
  if (!context.mounted) return;
  if (error != null && client.isOptionalEndpointAbsent(error, 'mcpManager/probe')) {
    ScaffoldMessenger.maybeOf(context)?.showBriefNotice(context.l10n.remoteWorkspaceErrUnsupported);
    return;
  }
  unawaited(
    showAppSheet<void>(
      context,
      builder: (_) => McpProbeSheet(name: name, result: result, error: error),
    ),
  );
}

/// Restarts [name]; a failure is said in a brief notice.
Future<void> restartMcpServer(BuildContext context, DshClient client, String name) async {
  Feel.tick();
  try {
    await client.restartMcpServer(name);
  } catch (error) {
    if (!context.mounted) return;
    final message = client.isOptionalEndpointAbsent(error, 'mcpManager/restart')
        ? context.l10n.remoteWorkspaceErrUnsupported
        : context.l10n.connectorsFailed;
    ScaffoldMessenger.maybeOf(context)?.showBriefNotice(message);
  }
}

/// What a test connection found: whether it answered and how fast, the
/// server's name and version, and the tools it offers.
class McpProbeSheet extends StatelessWidget {
  const McpProbeSheet({super.key, required this.name, required this.result, required this.error});

  final String name;
  final McpProbeResult? result;
  final Object? error;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final dsh = DshColors.of(context);
    final result = this.result;
    final ok = result?.ok ?? false;
    final info = result?.serverInfo;
    final serverName = [info?['name'], info?['version']].whereType<String>().join(' ');
    final message = result?.message ?? (error is DshRemoteException ? (error as DshRemoteException).message : null);
    return SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SheetTitleBar(name),
          Padding(
            padding: const EdgeInsets.fromLTRB(SheetTitleBar.inset, 0, SheetTitleBar.inset, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    TweenAnimationBuilder<double>(
                      tween: Tween(begin: 0.6, end: 1),
                      duration: AppMotion.of(context, AppMotion.slow),
                      curve: Curves.easeOutBack,
                      builder: (context, scale, child) => Transform.scale(scale: scale, child: child),
                      child: Icon(ok ? AppIcons.done : AppIcons.error, size: 22, color: ok ? dsh.success : dsh.warning),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        ok ? l10n.connectorsProbeOk((result!.durationMs).round()) : l10n.connectorsProbeFailed,
                        style: theme.textTheme.titleSmall,
                      ),
                    ),
                  ],
                ),
                if (serverName.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(serverName, style: theme.textTheme.bodySmall!.copyWith(color: dsh.textTertiary)),
                ],
                if (message != null && message.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(message, style: theme.textTheme.bodySmall!.copyWith(color: ok ? dsh.textTertiary : dsh.warning)),
                ],
                if (result != null && result.toolNames.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  Text(
                    l10n.connectorsTools(result.toolNames.length),
                    style: theme.textTheme.labelMedium!.copyWith(color: dsh.textTertiary),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final tool in result.toolNames)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: colors.onSurface.withValues(alpha: 0.05),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(tool, style: AppType.monoLabel(color: colors.onSurfaceVariant)),
                        ),
                    ],
                  ),
                  if (result.truncated == true)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        l10n.connectorsToolsTruncated,
                        style: theme.textTheme.labelSmall!.copyWith(color: dsh.textTertiary),
                      ),
                    ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
