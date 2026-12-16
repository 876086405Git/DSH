import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../feel/feel.dart';
import '../../../l10n/l10n.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import '../render/markdown_body.dart';
import '../widgets/chat_card.dart';
import '../widgets/question_card.dart';

/// Which card a backend's question needs: a plan to approve, a sign-in step,
/// or DSH's own question card.
Widget agentQuestionCard({
  required UserQuestionRequest request,
  required QuestionResponder onAnswer,
  required Future<void> Function(UserQuestionRequest request) onDismiss,
}) {
  if (request.isPlanReview) return PlanReviewCard(request: request, onAnswer: onAnswer);
  if (request.isSignIn) return AgentAuthCard(request: request, onAnswer: onAnswer, onDismiss: onDismiss);
  return QuestionCard(request: request, onAnswer: onAnswer, onReject: onDismiss);
}

/// Claude Code's ExitPlanMode / Codex's plan review: the plan, the backend's
/// ways to go ahead, and 「继续规划」 with an optional note.
class PlanReviewCard extends StatefulWidget {
  const PlanReviewCard({super.key, required this.request, required this.onAnswer});

  final UserQuestionRequest request;
  final QuestionResponder onAnswer;

  @override
  State<PlanReviewCard> createState() => _PlanReviewCardState();
}

class _PlanReviewCardState extends State<PlanReviewCard> {
  final _note = TextEditingController();
  bool _expanded = false;
  bool _revising = false;
  String? _busy;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  UserQuestion get _question => widget.request.questions.first;

  Future<void> _answer(String label, {String? custom}) async {
    Feel.tick();
    setState(() => _busy = label);
    try {
      await widget.onAnswer(widget.request, [
        QuestionAnswer(_question.id, selected: [label], custom: custom),
      ]);
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dsh = DshColors.of(context);
    final (:approve, :also, decline: keep) = widget.request.planChoices;
    final plan = _question.detail?.trim() ?? '';
    const button = Size(0, 44);

    return ChatCard(
      icon: AppIcons.planMode,
      title: _question.header?.isNotEmpty == true ? _question.header! : l10n.agentPlanReviewTitle,
      tone: ChatCardTone.ask,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(ChatCard.inset, 0, ChatCard.inset, ChatCard.inset),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_question.question.trim().isNotEmpty)
                Text(_question.question, style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant)),
              if (plan.isNotEmpty) ...[
                const SizedBox(height: 10),
                AgentPlanWell(text: plan, expanded: _expanded),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: () => setState(() => _expanded = !_expanded),
                    style: TextButton.styleFrom(
                      foregroundColor: dsh.textTertiary,
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      minimumSize: const Size(0, 36),
                    ),
                    icon: Icon(_expanded ? AppIcons.collapse : AppIcons.expand, size: 16),
                    label: Text(_expanded ? l10n.agentPlanReviewCollapse : l10n.agentPlanReviewExpand),
                  ),
                ),
              ],
              const SizedBox(height: 6),
              AnimatedSize(
                duration: AppMotion.of(context, AppMotion.standard),
                curve: AppMotion.std,
                alignment: Alignment.topCenter,
                child: _revising
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          TextField(
                            controller: _note,
                            autofocus: true,
                            minLines: 1,
                            maxLines: 5,
                            decoration: InputDecoration(
                              hintText: l10n.agentPlanReviewNoteHint,
                              isDense: true,
                              border: OutlineInputBorder(borderRadius: AppShape.radiusSm),
                            ),
                          ),
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              Expanded(
                                child: OutlinedButton(
                                  onPressed: () => setState(() => _revising = false),
                                  style: OutlinedButton.styleFrom(minimumSize: button),
                                  child: Text(l10n.commonCancel),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: FilledButton(
                                  onPressed: _busy == null
                                      ? () => _answer(
                                          keep ?? '',
                                          custom: _note.text.trim().isEmpty ? null : _note.text.trim(),
                                        )
                                      : null,
                                  style: FilledButton.styleFrom(minimumSize: button),
                                  child: Text(l10n.agentPlanReviewSendNote),
                                ),
                              ),
                            ],
                          ),
                        ],
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          FilledButton(
                            onPressed: _busy == null ? () => _answer(approve) : null,
                            style: FilledButton.styleFrom(minimumSize: button),
                            child: Text(approve),
                          ),
                          for (final label in also) ...[
                            const SizedBox(height: 8),
                            OutlinedButton(
                              onPressed: _busy == null ? () => _answer(label) : null,
                              style: OutlinedButton.styleFrom(
                                minimumSize: button,
                                side: BorderSide(color: scheme.outline.withValues(alpha: 0.5)),
                              ),
                              child: Text(label),
                            ),
                          ],
                          if (keep != null)
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Center(
                                child: TextButton(
                                  onPressed: _busy == null ? () => setState(() => _revising = true) : null,
                                  style: TextButton.styleFrom(
                                    foregroundColor: scheme.onSurfaceVariant,
                                    minimumSize: const Size(0, 40),
                                    textStyle: theme.textTheme.labelMedium?.copyWith(fontSize: 13),
                                  ),
                                  child: Text(keep),
                                ),
                              ),
                            ),
                        ],
                      ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The plan in a quiet well: a few screens' worth folded, the rest on demand.
class AgentPlanWell extends StatelessWidget {
  const AgentPlanWell({super.key, required this.text, required this.expanded});

  final String text;
  final bool expanded;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final body = Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      child: MarkdownBody(text: text, selectable: true),
    );
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: scheme.onSurface.withValues(alpha: 0.035),
        shape: RoundedSuperellipseBorder(borderRadius: AppShape.radiusSm),
      ),
      child: AnimatedSize(
        duration: AppMotion.of(context, AppMotion.standard),
        curve: AppMotion.std,
        alignment: Alignment.topCenter,
        child: expanded
            ? body
            : ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 260),
                child: ShaderMask(
                  shaderCallback: (rect) => const LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.black, Colors.black, Colors.transparent],
                    stops: [0, 0.78, 1],
                  ).createShader(rect),
                  blendMode: BlendMode.dstIn,
                  child: SingleChildScrollView(physics: const NeverScrollableScrollPhysics(), child: body),
                ),
              ),
      ),
    );
  }
}

/// A sign-in step (Codex `/login`): pick a method, open a device-code link,
/// or paste a key that is never shown again.
class AgentAuthCard extends StatefulWidget {
  const AgentAuthCard({super.key, required this.request, required this.onAnswer, required this.onDismiss});

  final UserQuestionRequest request;
  final QuestionResponder onAnswer;
  final Future<void> Function(UserQuestionRequest request) onDismiss;

  @override
  State<AgentAuthCard> createState() => _AgentAuthCardState();
}

class _AgentAuthCardState extends State<AgentAuthCard> {
  final _input = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _answer({String? option, String? custom}) async {
    Feel.tick();
    setState(() => _busy = true);
    try {
      await widget.onAnswer(widget.request, [
        for (final q in widget.request.questions)
          QuestionAnswer(q.id, selected: option == null ? const [] : [option], custom: custom),
      ]);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final question = widget.request.questions.first;
    final link = widget.request.link;
    final secret = widget.request.isSecret;
    final freeText = widget.request.allowsFreeText && (secret || question.options.isEmpty);
    const button = Size(0, 44);

    return ChatCard(
      icon: secret ? AppIcons.lock : AppIcons.link,
      title: question.header?.isNotEmpty == true ? question.header! : l10n.agentAuthTitle,
      tone: ChatCardTone.ask,
      titleMaxLines: 2,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(ChatCard.inset, 0, ChatCard.inset, ChatCard.inset),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(question.question, style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant)),
              if (question.detail?.trim().isNotEmpty == true) ...[
                const SizedBox(height: 8),
                SelectableText(question.detail!.trim(), style: AppType.mono()),
              ],
              if (link != null) ...[
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: () => unawaited(launchUrl(Uri.parse(link), mode: LaunchMode.externalApplication)),
                  style: OutlinedButton.styleFrom(minimumSize: button),
                  icon: const Icon(AppIcons.openExternal, size: 18),
                  label: Text(l10n.agentAuthOpenLink),
                ),
              ],
              for (final option in question.options) ...[
                const SizedBox(height: 8),
                OutlinedButton(
                  onPressed: _busy ? null : () => _answer(option: option.label),
                  style: OutlinedButton.styleFrom(minimumSize: button, alignment: Alignment.centerLeft),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(option.label),
                      if (option.description?.isNotEmpty == true)
                        Text(
                          option.description!,
                          style: theme.textTheme.bodySmall?.copyWith(color: DshColors.of(context).textTertiary),
                        ),
                    ],
                  ),
                ),
              ],
              if (freeText) ...[
                const SizedBox(height: 12),
                TextField(
                  controller: _input,
                  obscureText: secret,
                  enableSuggestions: !secret,
                  autocorrect: !secret,
                  decoration: InputDecoration(
                    hintText: l10n.agentAuthInputHint,
                    isDense: true,
                    border: OutlineInputBorder(borderRadius: AppShape.radiusSm),
                  ),
                  onSubmitted: (value) => value.trim().isEmpty ? null : _answer(custom: value.trim()),
                ),
              ],
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _busy ? null : () => unawaited(widget.onDismiss(widget.request)),
                      style: OutlinedButton.styleFrom(minimumSize: button),
                      child: Text(l10n.commonCancel),
                    ),
                  ),
                  if (freeText) ...[
                    const SizedBox(width: 12),
                    Expanded(
                      child: ListenableBuilder(
                        listenable: _input,
                        builder: (context, _) => FilledButton(
                          onPressed: _busy || _input.text.trim().isEmpty
                              ? null
                              : () => _answer(custom: _input.text.trim()),
                          style: FilledButton.styleFrom(minimumSize: button),
                          child: Text(l10n.agentAuthSubmit),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}
