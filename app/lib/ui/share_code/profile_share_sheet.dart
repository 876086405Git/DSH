// 「分享配置」 — pick what of the active engine's setup to include (a checklist with
// sizes), then the link / QR code / file.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../share_code/namespace_labels.dart';
import '../../share_code/profile_export.dart';
import '../../share_code/share_code_state.dart';
import '../../share_code/share_codec.dart';
import '../../share_code/share_link.dart';
import '../../share_code/share_models.dart';
import '../../share_code/share_net.dart';
import '../common/app_sheet.dart';
import '../common/scroll_edge_fade.dart';
import '../common/list_page_row.dart';
import '../common/sheet_navigator.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'share_code_panel.dart';
import 'share_code_widgets.dart';

/// 「分享配置」 (settings): the active engine's setup as a share code.
Future<void> showShareProfileSheet(BuildContext context) => showAppSheet<void>(
  context,
  dismissal: SheetDismissal.drag,
  heightFactor: 0.88,
  builder: (_) => SheetNavigator(root: (_) => const ProfileShareSheet()),
);

/// The second step on its own, for a share built elsewhere.
Future<void> showProfileSharePreview(BuildContext context, ProfileShare share) => showAppSheet<void>(
  context,
  dismissal: SheetDismissal.drag,
  heightFactor: 0.88,
  builder: (_) => SheetNavigator(root: (_) => ProfileSharePreview(share: share)),
);

/// 「分享我的桌搭」: share installed Workshop creations (pet / companion / theme)
/// optionally combined with installed plugins, reusing the standard profile
/// share code (QR / link / `.dshgo` file / Gist).
Future<void> showWorkshopSetupShareSheet(
  BuildContext context, {
  List<SharedWorkshopItem> preselected = const [],
  List<SharedPlugin> plugins = const [],
}) => showAppSheet<void>(
  context,
  dismissal: SheetDismissal.drag,
  heightFactor: 0.88,
  builder: (_) => SheetNavigator(
    root: (_) => _WorkshopSetupShareSheet(preselected: preselected, plugins: plugins),
  ),
);

/// `3 个插件 · 2 件工坊作品 · 5 项设置 · 2 个技能 · AGENTS.md`.
String profileSummary(ProfileShare p) => [
  if (p.plugins.isNotEmpty) appL10n.pluginsPluginCount(p.plugins.length),
  if (p.workshop.isNotEmpty) appL10n.pluginsWorkshopCount(p.workshop.length),
  if (p.settings.isNotEmpty) appL10n.pluginsSettingsCount(p.settings.length),
  if (p.presets.isNotEmpty) appL10n.pluginsPresetCount(p.presets.length),
  if (p.skills.isNotEmpty) appL10n.pluginsSkillCount(p.skills.length),
  if (p.agentsMd != null) 'AGENTS.md',
].join(' · ');

Map<ExportSection, String> get _sectionTitles => {
  ExportSection.settings: appL10n.commonSettings,
  ExportSection.plugins: appL10n.pluginsTitle,
  ExportSection.workshop: appL10n.pluginsWorkshopSection,
  ExportSection.skills: appL10n.pluginsSkills,
  ExportSection.agentsMd: appL10n.pluginsPersonalPreferences,
};

class ProfileShareSheet extends ConsumerStatefulWidget {
  const ProfileShareSheet({super.key});

  @override
  ConsumerState<ProfileShareSheet> createState() => _ProfileShareSheetState();
}

class _ProfileShareSheetState extends ConsumerState<ProfileShareSheet> {
  Set<String>? _selected;
  bool _building = false;

  Future<void> _next(ProfileExportSource source, Set<String> selected) async {
    if (_building) return;
    setState(() => _building = true);
    var share = source.build(selected);
    try {
      share = await withProfileNpmFacts(ref.read(shareNetProvider), share).timeout(const Duration(seconds: 5));
    } catch (_) {
      // Shared without integrity.
    }
    if (!mounted) return;
    setState(() => _building = false);
    SheetNavigator.of(context).push((_) => ProfileSharePreview(share: share));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final source = ref.watch(profileExportProvider);
    final Widget body;
    Widget? footer;
    switch (source) {
      case AsyncData(value: final s?) when s.items.isNotEmpty:
        final selected = _selected ??= s.defaultSelection;
        final share = s.build(selected, now: DateTime.utc(2026));
        final bytes = share.isEmpty ? 0 : ShareLink.inline(ShareKind.profile, encodeShareCode(share)).webLink.length;
        body = ScrollEdgeFade(
          child: ListView(
            padding: const EdgeInsets.only(bottom: 12),
            children: [
              for (final section in ExportSection.values)
                if (s.section(section).isNotEmpty)
                  SheetGroup(
                    title: _sectionTitles[section],
                    children: [
                      for (final item in s.section(section))
                        ListPageRow(
                          key: ValueKey('share-item-${item.id}'),
                          title: item.title,
                          titleStyle: item.monoTitle
                              ? AppType.mono(size: 14, color: theme.colorScheme.onSurface)
                              : null,
                          subtitle: item.subtitle,
                          meta: item.available ? formatShareBytes(item.bytes) : null,
                          trailing: ShareCheck(value: selected.contains(item.id), enabled: item.available),
                          onTap: item.available
                              ? () => setState(() {
                                  final next = {...selected};
                                  if (!next.remove(item.id)) next.add(item.id);
                                  _selected = next;
                                })
                              : null,
                        ),
                    ],
                  ),
            ],
          ),
        );
        footer = Padding(
          padding: const EdgeInsets.fromLTRB(kSheetGutter, 8, kSheetGutter, 12),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  share.isEmpty
                      ? l10n.pluginsNothingSelected
                      : bytes <= maxInlineLinkChars
                      ? l10n.pluginsSelectedQrCount(selected.length)
                      : l10n.pluginsSelectedFileCount(selected.length),
                  key: const ValueKey('share-profile-summary'),
                  style: AppType.tabular(theme.textTheme.bodySmall!.copyWith(color: colors.textTertiary)),
                ),
              ),
              const SizedBox(width: 12),
              FilledButton(
                key: const ValueKey('share-profile-next'),
                style: FilledButton.styleFrom(minimumSize: const Size(112, 44)),
                onPressed: share.isEmpty || _building ? null : () => _next(s, selected),
                child: _building
                    ? SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          strokeCap: StrokeCap.round,
                          color: theme.colorScheme.onPrimary,
                        ),
                      )
                    : Text(l10n.pluginsNext),
              ),
            ],
          ),
        );
      case AsyncData():
        body = _Quiet(
          icon: AppIcons.shareBundle,
          text: source.value == null ? l10n.commonEngineUnreachable : l10n.pluginsNothingToShare,
        );
      case AsyncError():
        body = _Quiet(icon: AppIcons.offline, text: l10n.pluginsProfileReadFailed);
      default:
        body = Center(
          child: SizedBox.square(
            dimension: 22,
            child: CircularProgressIndicator(strokeWidth: 2, strokeCap: StrokeCap.round, color: colors.textTertiary),
          ),
        );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SheetHeader(l10n.pluginsShareProfile),
        Expanded(child: body),
        if (footer != null) SafeArea(top: false, child: footer),
      ],
    );
  }
}

class _Quiet extends StatelessWidget {
  const _Quiet({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 32, color: colors.textTertiary),
          const SizedBox(height: 12),
          Text(text, style: theme.textTheme.bodyMedium?.copyWith(color: colors.textTertiary)),
          const SizedBox(height: 48),
        ],
      ),
    );
  }
}

/// Step two: what is in it, then the ways out.
class ProfileSharePreview extends StatelessWidget {
  const ProfileSharePreview({super.key, required this.share});

  final ProfileShare share;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final title = l10n.pluginsProfileTitle;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SheetHeader(l10n.pluginsShareProfile),
        Padding(
          padding: const EdgeInsets.fromLTRB(kSheetGutter, 4, kSheetGutter, 12),
          child: ShareHero(leading: const ProfileTile(), title: share.name ?? title, subtitle: profileSummary(share)),
        ),
        Expanded(
          child: ScrollEdgeFade(
            child: ListView(
              padding: EdgeInsets.zero,
              children: [
                if (share.plugins.isNotEmpty)
                  SheetGroup(
                    title: l10n.pluginsTitle,
                    children: [
                      for (final p in share.plugins)
                        ListPageRow(
                          title: p.displayTitle,
                          value: p.version ?? (p.source == PluginSourceKind.official ? l10n.pluginsOfficial : p.gitRef),
                        ),
                    ],
                  ),
                if (share.workshop.isNotEmpty)
                  SheetGroup(
                    title: l10n.pluginsWorkshopSection,
                    children: [
                      for (final w in share.workshop)
                        ListPageRow(
                          title: w.displayTitle,
                          subtitle: w.author,
                          value: [workshopShareKindLabel(w.kind), ?w.version].join(' · '),
                        ),
                    ],
                  ),
                if (share.settings.isNotEmpty)
                  SheetGroup(
                    title: l10n.commonSettings,
                    children: [
                      for (final MapEntry(key: ns, value: values) in share.settings.entries)
                        ListPageRow(
                          title: namespaceLabel(ns),
                          titleStyle: hasNamespaceLabel(ns)
                              ? null
                              : AppType.mono(size: 14, color: Theme.of(context).colorScheme.onSurface),
                          value: l10n.commonItemCount(values.length),
                        ),
                    ],
                  ),
                if (share.skills.isNotEmpty)
                  SheetGroup(
                    title: l10n.pluginsSkills,
                    children: [
                      for (final s in share.skills)
                        ListPageRow(title: s.name, value: l10n.pluginsFileCount(s.files.length)),
                    ],
                  ),
                if (share.agentsMd case final text?)
                  SheetGroup(
                    title: l10n.pluginsPersonalPreferences,
                    children: [ListPageRow(title: 'AGENTS.md', value: l10n.pluginsLineCount(text.split('\n').length))],
                  ),
              ],
            ),
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(kSheetGutter, 12, kSheetGutter, 20),
            child: ShareCodePanel(payload: share, title: share.name ?? title),
          ),
        ),
      ],
    );
  }
}

class _WorkshopSetupShareSheet extends ConsumerStatefulWidget {
  const _WorkshopSetupShareSheet({required this.preselected, required this.plugins});

  final List<SharedWorkshopItem> preselected;
  final List<SharedPlugin> plugins;

  @override
  ConsumerState<_WorkshopSetupShareSheet> createState() => _WorkshopSetupShareSheetState();
}

class _WorkshopSetupShareSheetState extends ConsumerState<_WorkshopSetupShareSheet> {
  final _nameController = TextEditingController();
  Set<String>? _selected;
  bool _building = false;

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  ProfileExportSource? _resolveSource(AsyncValue<ProfileExportSource?> remote) {
    final loaded = remote.value;
    final workshop = <String, SharedWorkshopItem>{
      for (final item in widget.preselected) item.identity: item,
      if (loaded != null)
        for (final entry in loaded.workshop.entries) entry.key: entry.value,
    };
    final plugins = <String, SharedPlugin>{
      for (final plugin in widget.plugins) plugin.name: plugin,
      if (loaded != null)
        for (final entry in loaded.plugins.entries) entry.key: entry.value,
    };
    if (workshop.isEmpty && plugins.isEmpty) {
      return remote.isLoading ? null : buildWorkshopSetupExportSource(workshop: const [], plugins: const []);
    }
    return buildWorkshopSetupExportSource(
      workshop: workshop.values.toList(),
      plugins: plugins.values.toList(),
      hostLabel: loaded?.hostLabel ?? '',
      isLocal: loaded?.isLocal ?? true,
    );
  }

  Set<String> _initialSelection(ProfileExportSource source) {
    if (widget.preselected.isEmpty && widget.plugins.isEmpty) {
      return source.defaultSelection;
    }
    return {
      for (final item in widget.preselected) 'workshop:${item.identity}',
      for (final plugin in widget.plugins) 'plugin:${plugin.name}',
    }.intersection(source.defaultSelection);
  }

  Future<void> _next(ProfileExportSource source, Set<String> selected) async {
    if (_building) return;
    setState(() => _building = true);
    final typedName = _nameController.text.trim();
    final name = typedName.isNotEmpty ? typedName : context.l10n.pluginsWorkshopShareDefaultName;
    var share = source.build(selected, name: name);
    try {
      share = await withProfileNpmFacts(ref.read(shareNetProvider), share).timeout(const Duration(seconds: 5));
    } catch (_) {
      // Shared without integrity.
    }
    if (!mounted) return;
    setState(() => _building = false);
    SheetNavigator.of(context).push((_) => ProfileSharePreview(share: share));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final colors = DshColors.of(context);
    final remote = ref.watch(profileExportProvider);
    final resolved = _resolveSource(remote);
    final Widget body;
    Widget? footer;

    if (resolved == null) {
      body = Center(
        child: SizedBox.square(
          dimension: 22,
          child: CircularProgressIndicator(strokeWidth: 2, strokeCap: StrokeCap.round, color: colors.textTertiary),
        ),
      );
    } else if (resolved.items.isEmpty) {
      body = _Quiet(icon: AppIcons.shareBundle, text: l10n.pluginsNothingToShare);
    } else {
      final selected = _selected ??= _initialSelection(resolved);
      final typedName = _nameController.text.trim();
      final share = resolved.build(
        selected,
        name: typedName.isNotEmpty ? typedName : l10n.pluginsWorkshopShareDefaultName,
        now: DateTime.utc(2026),
      );
      final bytes = share.isEmpty ? 0 : ShareLink.inline(ShareKind.profile, encodeShareCode(share)).webLink.length;
      body = ScrollEdgeFade(
        child: ListView(
          padding: const EdgeInsets.only(bottom: 12),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(kSheetGutter, 4, kSheetGutter, 12),
              child: TextField(
                key: const ValueKey('share-workshop-setup-name'),
                controller: _nameController,
                maxLength: 40,
                textInputAction: TextInputAction.done,
                decoration: InputDecoration(
                  hintText: l10n.pluginsWorkshopShareNameHint,
                  counterText: '',
                  isDense: true,
                ),
                onChanged: (_) => setState(() {}),
              ),
            ),
            for (final section in const [ExportSection.workshop, ExportSection.plugins])
              if (resolved.section(section).isNotEmpty)
                SheetGroup(
                  title: _sectionTitles[section],
                  children: [
                    for (final item in resolved.section(section))
                      ListPageRow(
                        key: ValueKey('share-setup-item-${item.id}'),
                        title: item.title,
                        subtitle: item.subtitle,
                        meta: item.available ? formatShareBytes(item.bytes) : null,
                        trailing: ShareCheck(value: selected.contains(item.id), enabled: item.available),
                        onTap: item.available
                            ? () => setState(() {
                                final next = {...selected};
                                if (!next.remove(item.id)) next.add(item.id);
                                _selected = next;
                              })
                            : null,
                      ),
                  ],
                ),
          ],
        ),
      );
      footer = Padding(
        padding: const EdgeInsets.fromLTRB(kSheetGutter, 8, kSheetGutter, 12),
        child: Row(
          children: [
            Expanded(
              child: Text(
                share.isEmpty
                    ? l10n.pluginsNothingSelected
                    : bytes <= maxInlineLinkChars
                    ? l10n.pluginsSelectedQrCount(selected.length)
                    : l10n.pluginsSelectedFileCount(selected.length),
                key: const ValueKey('share-workshop-setup-summary'),
                style: AppType.tabular(theme.textTheme.bodySmall!.copyWith(color: colors.textTertiary)),
              ),
            ),
            const SizedBox(width: 12),
            FilledButton(
              key: const ValueKey('share-workshop-setup-next'),
              style: FilledButton.styleFrom(minimumSize: const Size(112, 44)),
              onPressed: share.isEmpty || _building ? null : () => _next(resolved, selected),
              child: _building
                  ? SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        strokeCap: StrokeCap.round,
                        color: theme.colorScheme.onPrimary,
                      ),
                    )
                  : Text(l10n.pluginsNext),
            ),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SheetHeader(l10n.pluginsWorkshopShareTitle),
        Expanded(child: body),
        if (footer != null) SafeArea(top: false, child: footer),
      ],
    );
  }
}
