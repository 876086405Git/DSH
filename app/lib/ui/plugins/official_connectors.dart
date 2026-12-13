// 官方连接器 (DSH 0.3): 飞书, 企业微信 and the rest are bundles DSH publishes
// at each release and a profile installs separately. The plugin manager lists
// one only once it is installed, so the catalog (names, blurbs, marks) is
// carried here, as DSH Web's Connectors tab carries its own. Signing in
// belongs to the account: its row shows under 「账号」 once a connector is on.

import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../state/plugins_state.dart';
import '../../state/web_target.dart';
import '../common/brief_notice.dart';
import '../common/fade_in.dart';
import '../common/list_page_row.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import '../web/dsh_web_launcher.dart';
import 'plugin_actions.dart';
import 'plugin_detail_sheet.dart';

enum OfficialConnector {
  feishu('feishu'),
  wecom('wecom'),
  dingtalk('dingtalk'),
  tencentMeeting('tencent-meeting'),
  notion('notion'),
  tencentDocs('tencent-docs'),
  linear('linear');

  const OfficialConnector(this.id);

  final String id;

  String get packageName => '@deepseek-ai/dsh-$id';

  String get mark => 'assets/connectors/$id.png';

  String title(L10n l10n) => switch (this) {
    feishu => l10n.connectorFeishu,
    wecom => l10n.connectorWecom,
    dingtalk => l10n.connectorDingtalk,
    tencentMeeting => l10n.connectorTencentMeeting,
    notion => 'Notion',
    tencentDocs => l10n.connectorTencentDocs,
    linear => 'Linear',
  };

  String blurb(L10n l10n) => switch (this) {
    feishu => l10n.connectorFeishuHint,
    wecom => l10n.connectorWecomHint,
    dingtalk => l10n.connectorDingtalkHint,
    tencentMeeting => l10n.connectorTencentMeetingHint,
    notion => l10n.connectorNotionHint,
    tencentDocs => l10n.connectorTencentDocsHint,
    linear => l10n.connectorLinearHint,
  };
}

/// The seven connectors: 安装 for one the profile lacks, a switch for one it
/// has (a tap opens its plugin sheet). Nothing on a Host whose DSH has no
/// Connectors bundle, which is every DSH before 0.3.
class OfficialConnectorsCard extends ConsumerStatefulWidget {
  const OfficialConnectorsCard({super.key});

  @override
  ConsumerState<OfficialConnectorsCard> createState() => _OfficialConnectorsCardState();
}

class _OfficialConnectorsCardState extends ConsumerState<OfficialConnectorsCard> {
  final _switching = <String>{};

  Future<void> _switch(PluginBundle bundle, bool on) async {
    Feel.tick();
    setState(() => _switching.add(bundle.name));
    await togglePluginBundle(context, bundle, on);
    if (mounted) setState(() => _switching.remove(bundle.name));
  }

  Future<void> _install(OfficialConnector connector, String version) async {
    Feel.tick();
    final messenger = ScaffoldMessenger.maybeOf(context);
    final title = connector.title(context.l10n);
    final request = PluginInstallRequest(
      name: connector.packageName,
      spec: '${connector.packageName}@$version',
      title: title,
    );
    try {
      await runPluginInstall(context, request);
    } on StateError {
      // Its uninstall from the plugin sheet has not finished yet.
      messenger?.showBriefNotice(appL10n.connectorStillRemoving(title));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final host = ref.watch(pluginHostProvider);
    final bundles = ref.watch(installedPluginsProvider).value;
    // DSH publishes the connectors at its own version: the Connectors bundle's.
    final version = bundles?.where((b) => b.name == connectorsBundle).firstOrNull?.version;
    if (host == null || bundles == null || version == null) return const SizedBox.shrink();
    final installs = ref.watch(pluginInstallsProvider);
    return Padding(
      padding: const EdgeInsets.only(bottom: 24),
      child: ListPageCard(
        title: l10n.connectorsOfficial,
        children: [
          ...FadeInList.wrap([
            for (final connector in OfficialConnector.values)
              _row(
                context,
                connector,
                bundles.where((b) => b.name == connector.packageName && b.installed).firstOrNull,
                installing: installs[connector.packageName]?.isActive ?? false,
                canInstall: host.canInstall,
                version: version,
              ),
          ]),
          // A relay takes no installs: DSH Web on that computer does.
          if (!host.canInstall)
            ListPageRow(
              icon: AppIcons.web,
              title: l10n.mcpOfficialWeb,
              trailing: const Icon(AppIcons.openExternal, size: 16),
              onTap: () => openDshWeb(
                context,
                ref,
                target: const DshWebTarget(panel: DshWebPanel.plugins, pluginsTab: 'connectors'),
              ),
            ),
        ],
      ),
    );
  }

  Widget _row(
    BuildContext context,
    OfficialConnector connector,
    PluginBundle? bundle, {
    required bool installing,
    required bool canInstall,
    required String version,
  }) {
    final l10n = context.l10n;
    final title = connector.title(l10n);
    final Widget? trailing;
    if (installing || (bundle != null && _switching.contains(bundle.name))) {
      trailing = const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 1.8));
    } else if (bundle != null) {
      trailing = Switch.adaptive(value: bundle.enabled, onChanged: (on) => _switch(bundle, on));
    } else if (canInstall) {
      trailing = OutlinedButton(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(0, 32),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          visualDensity: VisualDensity.compact,
        ),
        onPressed: () => unawaited(_install(connector, version)),
        child: Text(l10n.commonInstall),
      );
    } else {
      trailing = null;
    }
    return ListPageRow(
      key: ValueKey('connector-${connector.id}'),
      leading: _Mark(asset: connector.mark),
      leadingWidth: 40,
      title: title,
      subtitle: connector.blurb(l10n),
      subtitleMaxLines: 2,
      trailing: trailing,
      trailingSemanticLabel: bundle == null ? null : title,
      onTap: bundle == null ? null : () => showBundleSheet(context, bundle),
    );
  }
}

/// A connector's mark on a white tile, so black marks (Notion, Linear) keep
/// their contrast on a dark page.
class _Mark extends StatelessWidget {
  const _Mark({required this.asset});

  final String asset;

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: DecoratedBox(
        decoration: ShapeDecoration(
          color: Colors.white,
          shape: Squircle.border(9, side: BorderSide(color: Theme.of(context).colorScheme.outlineVariant)),
        ),
        child: Image.asset(asset, width: 36, height: 36, filterQuality: FilterQuality.medium),
      ),
    );
  }
}
