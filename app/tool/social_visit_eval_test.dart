// Manual only. This lives outside test/ so normal CI never contacts the provider.
// DEEPSEEK_API_KEY is required. SOCIAL_VISIT_CASE selects a fixture.
// SOCIAL_VISIT_COMPARE=1 adds a blinded writing comparison and a separate reveal file.
// SOCIAL_VISIT_ASYNC=1 evaluates four own-side replies and two own-owner reports.
// SOCIAL_VISIT_MODEL selects a supported Light model (default: the app default).
// ASYNC-only SOCIAL_VISIT_HOST_MODEL selects the host model; when omitted,
// the host uses the same selected model.
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:dsh_app/companion/companion_light.dart' show companionLightModels;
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
const _asyncFixtures = 'test/companion/social/fixtures/async_visit_cases.json';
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

SocialModel _evalModel(String key, String model, _EvalUsage usage) {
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
  return container.read(Provider<SocialModel>(socialModel));
}

void main() {
  final key = Platform.environment['DEEPSEEK_API_KEY']?.trim() ?? '';
  test(
    '邻里名片与串门真模型试跑',
    () async {
      final asyncMode = Platform.environment['SOCIAL_VISIT_ASYNC'] == '1';
      final compare = Platform.environment['SOCIAL_VISIT_COMPARE'] == '1';
      if (asyncMode && compare) fail('SOCIAL_VISIT_ASYNC 与 SOCIAL_VISIT_COMPARE 不能同时启用。');
      if (!asyncMode && Platform.environment.containsKey('SOCIAL_VISIT_HOST_MODEL')) {
        fail('SOCIAL_VISIT_HOST_MODEL 仅可在 SOCIAL_VISIT_ASYNC=1 时使用。');
      }
      for (final name in ['SOCIAL_VISIT_MODEL', 'SOCIAL_VISIT_HOST_MODEL']) {
        final value = Platform.environment[name];
        if (value != null && !companionLightModels.contains(value)) {
          fail('$name 仅支持 ${companionLightModels.join('、')}，请使用完整模型名。');
        }
      }
      final model = Platform.environment['SOCIAL_VISIT_MODEL'] ?? const AppSettings().companionLightModel;
      final hostModel = Platform.environment['SOCIAL_VISIT_HOST_MODEL'] ?? model;
      final fixturePath = asyncMode ? _asyncFixtures : _fixtures;
      final all = (jsonDecode(await File(fixturePath).readAsString()) as List).cast<Map<String, dynamic>>();
      final selected = Platform.environment['SOCIAL_VISIT_CASE']?.trim() ?? '';
      final cases = all.where((row) => selected.isEmpty || selected == row['id']).toList();
      if (cases.isEmpty) fail('SOCIAL_VISIT_CASE 与夹具编号不匹配。');
      final usage = _EvalUsage();
      final ask = _evalModel(key, model, usage);
      final hostUsage = asyncMode ? _EvalUsage() : null;
      final hostAsk = hostUsage == null ? null : _evalModel(key, hostModel, hostUsage);
      final start = DateTime.now().toUtc();
      final out = File('build/social-visit-eval/${start.toIso8601String().replaceAll(':', '-')}.md');
      final reveal = File('${out.path.substring(0, out.path.length - 3)}-reveal.md');
      await out.parent.create(recursive: true);
      if (compare) await reveal.writeAsString('# 逐组揭盲与模型用量\n\n$_usageGuide\n');

      await out.writeAsString(
        '# 伙伴串门试跑\n\n$start UTC · '
        '${asyncMode ? '访客请求模型 `$model` / 接待方请求模型 `$hostModel`' : '请求模型 `$model`'} · ${cases.length} 组\n'
        '${asyncMode ? '\n异步入口：本地两角色、两个独立容器，共用本次评测账号；未使用两台手机或两个账号。\n' : ''}'
        '\n每组使用夹具提供的本机语言。$_usageGuide\n'
        '\n请给每项记 0–2 分，依次表示缺失、部分做到、清楚做到。每组另记一句作依据。\n',
      );
      var failures = 0;
      for (final row in cases) {
        final locale = row[asyncMode ? 'guestLocale' : 'locale'] as String;
        final hostLocale = asyncMode ? row['hostLocale'] as String : null;
        final languageLabel = asyncMode ? 'guest $locale / host $hostLocale' : locale;
        final section = StringBuffer('\n## ${row['id']} · $languageLabel\n\n');
        final usageLines = <String>[];
        final phaseCalls = {
          for (final phase in ['G0', 'H0', 'G1', 'H1', 'guest-report', 'host-report']) phase: 0,
        };
        var phase = '名片';
        SocialModel measuredWith(SocialModel target, _EvalUsage targetUsage, String requestModel) {
          return ({required system, required input, required maxTokens, cancelled}) async {
            final clock = Stopwatch()..start();
            final stage = phase;
            targetUsage.receipt = null;
            targetUsage.incomplete = false;
            var state = '未返回';
            try {
              final text = await target(system: system, input: input, maxTokens: maxTokens, cancelled: cancelled);
              state = '已返回';
              return text;
            } on SocialException catch (e) {
              state = e.failure.name;
              rethrow;
            } on FormatException {
              state = '格式不完整';
              rethrow;
            } finally {
              if (asyncMode) phaseCalls[stage] = phaseCalls[stage]! + 1;
              final receipt = targetUsage.receipt;
              String count(String name) => switch (receipt?[name]) {
                final int n when n >= 0 => '$n',
                _ => '?',
              };
              usageLines.add(
                '$stage ${usageLines.length + 1} · ${clock.elapsedMilliseconds} ms · '
                '请求模型 `$requestModel` · 输出上限 $maxTokens · 未缓存输入 ${count('inputTokens')} · 读缓存 ${count('cacheReadTokens')} · '
                '写缓存 ${count('cacheWriteTokens')} · 输出 ${count('outputTokens')} · '
                '${targetUsage.incomplete ? '部分回执 · ' : ''}$state',
              );
            }
          };
        }

        final measured = measuredWith(ask, usage, model);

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
        if (asyncMode) {
          final guest = _card(row['guest'] as Map<String, dynamic>);
          final host = _card(row['host'] as Map<String, dynamic>);
          final gift = VisitGift.values.byName(row['gift'] as String);
          final visitorNote = row['note'] as String?;
          final guestPersona = row['guestPersona'] as String;
          final hostPersona = row['hostPersona'] as String;
          final guestRunner = DiplomaticRunner(measured, () => locale);
          final hostRunner = DiplomaticRunner(measuredWith(hostAsk!, hostUsage!, hostModel), () => hostLocale!);
          final prefix = <VisitLine>[];
          String? guestGift = gift == VisitGift.none ? '' : null;
          String? hostGift;
          var failed = false;
          try {
            for (var slot = 0; slot < 4; slot++) {
              final selfRole = slot.isEven ? VisitSpeaker.guest : VisitSpeaker.host;
              final isGuest = selfRole == VisitSpeaker.guest;
              phase = '${isGuest ? 'G' : 'H'}${slot ~/ 2}';
              final reply = await (isGuest ? guestRunner : hostRunner).reply(
                guest: guest,
                host: host,
                selfRole: selfRole,
                persona: isGuest ? guestPersona : hostPersona,
                prefix: prefix,
                gift: gift,
                guestGift: guestGift,
                hostGift: hostGift,
                visitorNote: visitorNote,
              );
              prefix.add(reply.line);
              if (reply.giftName case final name?) {
                if (isGuest) {
                  guestGift = name;
                } else {
                  hostGift = name;
                }
              }
              show(phase, reply.line.text);
            }
          } on SocialException catch (e) {
            failed = true;
            section.writeln('未完成：$phase · ${e.failure.name}\n');
          }
          if (guestGift case final name?) show('访客带去的礼物', name.isEmpty ? '（空手）' : name);
          if (hostGift case final name?) show('接待方送出的回礼', name);
          if (prefix.length == 4) {
            final transcript = List<VisitLine>.unmodifiable(prefix);
            // The two reports are independent once the four accepted lines are fixed.
            for (final selfRole in VisitSpeaker.values) {
              final isGuest = selfRole == VisitSpeaker.guest;
              phase = isGuest ? 'guest-report' : 'host-report';
              try {
                final summary = await (isGuest ? guestRunner : hostRunner).summarize(
                  guest: guest,
                  host: host,
                  selfRole: selfRole,
                  persona: isGuest ? guestPersona : hostPersona,
                  transcript: transcript,
                  guestGift: guestGift!,
                  hostGift: hostGift!,
                  visitorNote: visitorNote,
                );
                show(isGuest ? '访客对自己的主人说' : '接待方对自己的主人说', summary.reportForOwner);
                show('$phase · memoryIndices（0-based）', summary.memoryIndices.join(', '));
              } on SocialException catch (e) {
                failed = true;
                section.writeln('未完成：$phase · ${e.failure.name}\n');
              }
            }
          }
          if (failed) {
            failures++;
            section.writeln('本组未完整，保留已接受的部分；跳过整组评分。\n');
          } else {
            section.writeln('人工评分：两种声音 __ / 生活细节 __ / 礼物承接 __ / 本机语言自然度 __ / 视角与边界 __\n\n依据：\n');
          }
          section.writeln('阶段调用次数（含格式更正，按模型入口计数）\n');
          for (final entry in phaseCalls.entries) {
            section.writeln('- ${entry.key}: ${entry.value}');
          }
          section.writeln();
        } else {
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
