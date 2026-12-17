import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../state/locale_state.dart';
import '../common/app_sheet.dart';
import '../common/list_page_row.dart';
import '../common/sheet_title_bar.dart';
import '../theme/app_icons.dart';
import 'settings_widgets.dart';

/// 设置 → 通用: 语言 (跟随系统 / 简体中文 / English / 日本語 / Русский / Español / 한국어).
/// Language names are written in their own language, the way system pickers show them.
class LanguageSettingsTile extends ConsumerWidget {
  const LanguageSettingsTile({super.key, this.tint = 0});

  final int tint;

  static String labelFor(L10n l10n, AppLanguage language) => switch (language) {
    AppLanguage.system => l10n.localeSystem,
    AppLanguage.zh => l10n.localeZh,
    AppLanguage.en => l10n.localeEn,
    AppLanguage.ja => l10n.localeJa,
    AppLanguage.ru => l10n.localeRu,
    AppLanguage.es => l10n.localeEs,
    AppLanguage.ko => l10n.localeKo,
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final language = ref.watch(appLanguageProvider);
    return SettingsTile(
      key: const ValueKey('settings-language'),
      icon: AppIcons.translate,
      tint: tint,
      spot: Spots.language,
      value: Text(labelFor(l10n, language)),
      onTap: () => unawaited(_pick(context, ref, language)),
    );
  }

  Future<void> _pick(BuildContext context, WidgetRef ref, AppLanguage selected) async {
    final l10n = context.l10n;
    final picked = await showAppSheet<AppLanguage>(
      context,
      isScrollControlled: true,
      builder: (sheet) {
        final max = MediaQuery.sizeOf(sheet).height * 0.62;
        final primary = Theme.of(sheet).colorScheme.primary;
        return SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SheetTitleBar(l10n.localeTitle),
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: max),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: SheetGroup(
                    children: [
                      for (final option in AppLanguage.values)
                        Semantics(
                          selected: option == selected,
                          inMutuallyExclusiveGroup: true,
                          child: ListPageRow(
                            key: ValueKey('language-option-${option.name}'),
                            title: labelFor(l10n, option),
                            trailing: option == selected ? Icon(AppIcons.selected, size: 20, color: primary) : null,
                            chevron: false,
                            onTap: () => Navigator.pop(sheet, option),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
    if (picked != null && picked != selected) {
      await ref.read(appLanguageProvider.notifier).set(picked);
    }
  }
}
