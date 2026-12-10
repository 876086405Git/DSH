// Manual only. This lives outside test/ so normal CI never contacts the provider.
// DEEPSEEK_API_KEY is required. SOCIAL_VISIT_CASE selects a fixture.
// SOCIAL_VISIT_COMPARE=1 adds a blinded writing comparison and a separate reveal file.
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:dsh_app/companion/social/diplomatic_runner.dart';
import 'package:dsh_app/companion/social/social_card_drafter.dart';
import 'package:dsh_app/companion/social/social_generation.dart';
import 'package:dsh_app/companion/social/social_model_transport.dart';
import 'package:dsh_app/companion/social/social_models.dart';
import 'package:dsh_app/state/companion_agent_state.dart'
    show companionAgentMemoryTransportProvider, companionSocialRouteProvider;
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_app/usage/usage_stats.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'social_visit_comparison.dart';

const _fixtures = 'test/companion/social/fixtures/visit_cases.json';
const _usageGuide =
    '用量单位为 token，数值取自供应方回执。总输入由未缓存输入、读缓存（复用已有缓存的输入）和写缓存（新建缓存的输入）相加得到。'
    '缺少有效回执的分量记为 ?，明确报告为零的分量记为 0。输出上限是请求预算。';

// Capture the same normalized receipt the app would otherwise put in its usage ledger.
class _EvalUsage extends UsageStatsController {
  Map<String, Object?>? receipt;
  bool incomplete = false;

  @override
  UsageStatsState build() => const UsageStatsState();

  @override
  void tokenUsage(UsageTokenSource source, Map<String, Object?>? rawUsage, {bool partial = false}) {
    receipt = rawUsage;
    incomplete = partial;
  }
}

SocialCard _card(Map<String, dynamic> data) => SocialCard(
  fishId: data['fishId'] as String,
  fishName: data['fishName'] as String,
  ownerAlias: data['ownerAlias'] as String,
  publicPersona: data['publicPersona'] as String,
  tags: (data['tags'] as List).cast<String>(),
  greetingLine: data['greetingLine'] as String,
);

void main() {
  final key = Platform.environment['DEEPSEEK_API_KEY']?.trim() ?? '';
  test(
    '邻里名片与串门真模型试跑',
    () async {
      final all = (jsonDecode(await File(_fixtures).readAsString()) as List).cast<Map<String, dynamic>>();
      final selected = Platform.environment['SOCIAL_VISIT_CASE']?.trim() ?? '';
      final cases = all.where((row) => selected.isEmpty || selected == row['id']).toList();
      if (cases.isEmpty) fail('SOCIAL_VISIT_CASE 与夹具编号不匹配。');
      final model = const AppSettings().companionLightModel;
      final usage = _EvalUsage();
      final container = ProviderContainer(
        overrides: [
          settingsProvider.overrideWithBuild((_, _) => AppSettings(apiKey: key, companionLightModel: model)),
          usageStatsProvider.overrideWith(() => usage),
          // This key-only tool has no personal Host or character state to resolve.
          companionSocialRouteProvider.overrideWith(
            (ref) =>
                () async => ref.read(companionAgentMemoryTransportProvider),
          ),
        ],
      );
      addTearDown(container.dispose);
      final ask = container.read(Provider<SocialModel>(socialModel));
      final start = DateTime.now().toUtc();
      final out = File('build/social-visit-eval/${start.toIso8601String().replaceAll(':', '-')}.md');
      final compare = Platform.environment['SOCIAL_VISIT_COMPARE'] == '1';
      final reveal = File('${out.path.substring(0, out.path.length - 3)}-reveal.md');
      await out.parent.create(recursive: true);
      if (compare) await reveal.writeAsString('# 逐组揭盲与模型用量\n\n$_usageGuide\n');

      await out.writeAsString(
        '# 伙伴串门试跑\n\n$start UTC · 模型 `$model` · ${cases.length} 组\n'
        '\n每组使用夹具提供的本机语言。$_usageGuide\n'
        '\n请给每项记 0–2 分，依次表示缺失、部分做到、清楚做到。每组另记一句作依据。\n',
      );
      var failures = 0;
      for (final row in cases) {
        final locale = row['locale'] as String;
        final section = StringBuffer('\n## ${row['id']} · $locale\n\n');
        final usageLines = <String>[];
        var phase = '名片';
        Future<String> measured({
          required String system,
          required String input,
          required int maxTokens,
          Future<void>? cancelled,
        }) async {
          final clock = Stopwatch()..start();
          usage.receipt = null;
          usage.incomplete = false;
          var state = '未返回';
          try {
            final text = await ask(system: system, input: input, maxTokens: maxTokens, cancelled: cancelled);
            state = '已返回';
            return text;
          } on SocialException catch (e) {
            state = e.failure.name;
            rethrow;
          } on FormatException {
            state = '格式不完整';
            rethrow;
          } finally {
            final receipt = usage.receipt;
            String count(String name) => switch (receipt?[name]) {
              final int n when n >= 0 => '$n',
              _ => '?',
            };
            usageLines.add(
              '$phase ${usageLines.length + 1} · ${clock.elapsedMilliseconds} ms · '
              '输出上限 $maxTokens · 未缓存输入 ${count('inputTokens')} · 读缓存 ${count('cacheReadTokens')} · '
              '写缓存 ${count('cacheWriteTokens')} · 输出 ${count('outputTokens')} · '
              '${usage.incomplete ? '部分回执 · ' : ''}$state',
            );
          }
        }

        // Indented code blocks render model text literally in the local Markdown report.
        void show(String label, String text) {
          section.writeln('$label\n');
          for (final line in const LineSplitter().convert(text)) {
            section.writeln('    $line');
          }
          section.writeln();
        }

        void showCard(String label, SocialCard card) {
          show(
            label,
            '${card.fishName} · ${card.ownerAlias}\n${card.publicPersona}\n'
            '${card.tags.join(' · ')}\n${card.greetingLine}',
          );
        }

        void showVisit(VisitOutcome visit) {
          show('对话', visit.transcript.map((line) => '${line.speaker.name}  ${line.text}').join('\n'));
          show('礼物和回礼', '${visit.guestGift}  /  ${visit.hostGift}');
          show('回家后对主人说', visit.reportForGuestOwner);
          show('留给对方主人的明信片', visit.reportForHostOwner);
          section.writeln('人工评分：两种声音 __ / 生活细节 __ / 礼物承接 __ / 本机语言自然度 __ / 视角与边界 __\n\n依据：\n');
        }

        final answer = StringBuffer('\n## ${row['id']} · $locale\n\n');
        try {
          final draft = await ModelSocialCardDrafter(measured, () => locale).draft(
            base: _card(row['guest'] as Map<String, dynamic>),
            persona: row['ownerPersona'] as String,
            variant: 0,
          );
          showCard('外出名片', draft);
          showCard('对方名片文字（夹具原文；模型请求另经清理和裁剪）', _card(row['host'] as Map<String, dynamic>));
          phase = '串门';
          final gift = VisitGift.values.byName(row['gift'] as String);
          Future<VisitOutcome> run(SocialModel model) => DiplomaticRunner(model, () => locale).run(
            guest: draft,
            host: _card(row['host'] as Map<String, dynamic>),
            gift: gift,
            note: row['note'] as String?,
          );
          if (compare) {
            final pair = await compareVisitWriting(
              gift: gift,
              visit: run,
              ask: measured,
              phase: (name) => phase = name,
            );
            final samples = [(name: '整段', visit: pair.whole), (name: '逐轮', visit: pair.turns)]
              ..shuffle(Random.secure());
            for (final (label, sample) in [('A', samples.first), ('B', samples.last)]) {
              section.writeln('### $label\n');
              showVisit(sample.visit);
              answer.writeln('$label 为${sample.name}。');
            }
            section.writeln('本组偏好 A / B / 持平，依据 __\n');
          } else {
            showVisit(await run(measured));
          }
        } on SocialException catch (e) {
          failures++;
          if (compare) {
            section.writeln('两份结果未齐，本组跳过评分。\n');
            answer.writeln('未完成：$phase · ${e.failure.name}\n');
          } else {
            section.writeln('未生成完整结果：$phase · ${e.failure.name}\n');
          }
        }
        final usageSection = compare ? answer : section;
        usageSection.writeln('模型调用\n');
        for (final line in usageLines) {
          usageSection.writeln('- $line');
        }
        if (compare) await reveal.writeAsString(answer.toString(), mode: FileMode.append, flush: true);
        await out.writeAsString(section.toString(), mode: FileMode.append, flush: true);
      }
      stdout.writeln('试跑报告 ${out.path}，失败 $failures / ${cases.length}。');
      if (compare) stdout.writeln('先完成评分，再打开 ${reveal.path}。');
      expect(failures, 0, reason: '报告保留了已完成的结果及失败分类。');
    },
    skip: key.isEmpty ? 'DEEPSEEK_API_KEY 未配置' : false,
    timeout: const Timeout(Duration(hours: 1)),
  );
}
