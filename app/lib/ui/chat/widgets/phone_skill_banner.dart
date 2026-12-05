import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n.dart';
import '../../../runtime/runtime_state.dart';
import '../../../state/phone_skill_draft_target.dart';
import '../../../state/phone_skills_state.dart';
import '../../../state/phone_state.dart';
import '../../common/brief_notice.dart';
import '../../phone/phone_skills_page.dart';

/// Above the composer of the chat a phone task ran in (docs/design/phone-skills.md
/// §6.4): the skill DSH drafted from it, to accept, edit or discard; and a
/// short note when one of its skills is promoted or turned off. Draws nothing
/// off Android or without a draft from this chat.
class PhoneSkillBanner extends ConsumerStatefulWidget {
  const PhoneSkillBanner({super.key, required this.sessionId, this.padding = EdgeInsets.zero});

  final String sessionId;
  final EdgeInsets padding;

  static bool get supported => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  ConsumerState<PhoneSkillBanner> createState() => _PhoneSkillBannerState();
}

class _PhoneSkillBannerState extends ConsumerState<PhoneSkillBanner> {
  AppLifecycleListener? _lifecycle;
  Stream<PhoneSkillOutcomeEvent>? _earlyOutcomes;
  Stream<PhoneSkillEvent>? _source;
  StreamSubscription<PhoneSkillEvent>? _outcomes;

  @override
  void initState() {
    super.initState();
    if (PhoneSkillBanner.supported) {
      _lifecycle = AppLifecycleListener(
        onResume: () {
          if (ModalRoute.isCurrentOf(context) == false) return;
          final listing = ref.read(phoneSkillsProvider);
          if (listing.hasError &&
              !listing.hasValue &&
              !listing.isLoading &&
              !listing.retrying &&
              ref.read(localRuntimeProvider).status.installedVersion != null) {
            // A failed first list released its subscription. Rebuilding reinstates both.
            ref.invalidate(phoneSkillsProvider);
          }
        },
      );
    }
  }

  void _listen({required bool listed}) {
    final early = ref.read(phoneSkillsProvider.notifier).outcomes;
    final native = ref.read(phoneChannelProvider).skillEvents;
    // After a successful list, keep this chat's native subscription through later list failures.
    if (!listed && _earlyOutcomes == early && _source == native) return;
    _earlyOutcomes = early;
    final source = listed ? native : early;
    if (_source == source) return;
    unawaited(_outcomes?.cancel());
    _source = source;
    _outcomes = source.listen((event) {
      if (event is PhoneSkillOutcomeEvent && event.from.sessionId == widget.sessionId) _note(event);
    }, onError: (_) {}); // The listing controller handles malformed events.
  }

  @override
  void dispose() {
    _lifecycle?.dispose();
    unawaited(_outcomes?.cancel());
    super.dispose();
  }

  void _note(PhoneSkillOutcomeEvent event) {
    if (!mounted) return;
    final l10n = context.l10n;
    final suspended = event.change == PhoneSkillChange.suspended;
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.showSnackBar(
      SnackBar(
        // A screen reader needs the time to reach 「恢复」.
        persist: MediaQuery.of(context).accessibleNavigation,
        showCloseIcon: MediaQuery.of(context).accessibleNavigation,
        content: Text(suspended ? l10n.phoneSkillSuspended(event.display) : l10n.phoneSkillPromoted(event.display)),
        action: suspended
            ? SnackBarAction(label: l10n.phoneSkillTurnOn, onPressed: _turnOnAction(event.name, messenger))
            : null,
      ),
    );
  }

  VoidCallback _turnOnAction(String name, ScaffoldMessengerState messenger) {
    // The messenger can keep the action visible after this chat banner is gone.
    final scope = context.findAncestorStateOfType<State<UncontrolledProviderScope>>()!;
    final container = scope.widget.container;
    return () async {
      if (!scope.mounted || scope.widget.container != container) return;
      try {
        await container.read(phoneSkillsProvider.notifier).setEnabled(name, true);
      } on PhoneSkillException catch (e) {
        if (messenger.mounted) messenger.showBriefNotice(skillErrorText(messenger.context, e));
      }
    };
  }

  @override
  Widget build(BuildContext context) {
    if (!PhoneSkillBanner.supported) return const SizedBox.shrink();
    final hidden = ref.watch(hiddenSkillDraftsProvider);
    final data = ref.watch(phoneSkillsProvider);
    final listing = data.value;
    _listen(listed: listing != null);
    final drafts = listing?.drafts ?? const <PhoneSkillDraft>[];
    final mine = drafts.where((d) => d.from.sessionId == widget.sessionId && !hidden.contains(d.id)).toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    final target = ref.watch(phoneSkillDraftTargetProvider);
    var draft = mine.firstOrNull;
    VoidCallback? onHandled;
    if (target != null && target.sessionId == widget.sessionId) {
      if (data.isLoading || data.hasError) return const SizedBox.shrink();
      draft = mine.where((d) => d.id == target.draftId).firstOrNull;
      onHandled = () {
        if (mounted && identical(ref.read(phoneSkillDraftTargetProvider), target)) {
          ref.read(phoneSkillDraftTargetProvider.notifier).open(target.sessionId, null);
        }
      };
    }
    if (draft == null) return const SizedBox.shrink();
    return Padding(
      padding: widget.padding,
      child: PhoneSkillDraftCard(
        key: ValueKey('phone-skill-banner-${draft.id}'),
        draft: draft,
        showSource: false,
        onHandled: onHandled,
        compact: true,
      ),
    );
  }
}
