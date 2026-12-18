// Falsifiable widget tests for desktop page craftsmanship, frosted-glass cohesion,
// non-overlapping ChatHeader / ChatList / ActivityStrip geometry, sequenced tip
// crossfade, and desktop hover/cursor micro-interactions.

import 'package:dsh_app/desktop/this_computer.dart';
import 'package:dsh_app/desktop/ui/desktop_bits.dart';
import 'package:dsh_app/desktop/ui/desktop_layout_state.dart';
import 'package:dsh_app/desktop/ui/devices_page.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/ui/chat/agent/agent_empty_state.dart';
import 'package:dsh_app/ui/chat/chat_header.dart';
import 'package:dsh_app/ui/chat/chat_list.dart';
import 'package:dsh_app/ui/chat/composer.dart';
import 'package:dsh_app/ui/chat/empty_actions.dart';
import 'package:dsh_app/ui/chat/empty_state.dart';
import 'package:dsh_app/ui/chat/widgets/activity_strip.dart';
import 'package:dsh_app/ui/providers/provider_widgets.dart' show ProviderDot;
import 'package:dsh_app/ui/settings/settings_screen.dart';
import 'package:dsh_app/ui/share/qr_code.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';
import '../shell/adaptive/support.dart';
import 'support.dart';

Future<void> _settle(WidgetTester tester, [int frames = 30]) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

void main() {
  setUpAll(loadDesktopFonts);

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    freezeClocks();
  });

  tearDown(thawClocks);

  group('Desktop ChatHeader, ChatList & ActivityStrip non-overlap geometry', () {
    for (final (size, panelOpen) in [
      (const Size(1180, 760), true),
      (const Size(1180, 760), false),
      (const Size(880, 600), false),
    ]) {
      testWidgets(
        'active chat has zero overlap between ChatHeader, scrolled ChatList, and ActivityStrip at ${size.width.toInt()}x${size.height.toInt()} (panel=$panelOpen)',
        (tester) async {
          useDesktop(tester, size);
          mockClipboard(tester);
          await tester.pumpWidget(
            desktopApp(overrides: desktopOverrides(session: 's1', panelOpen: panelOpen)),
          );
          await _settle(tester);
          expect(tester.takeException(), isNull);

          final headerRect = tester.getRect(find.byKey(const ValueKey('chat-header-bar')));
          final titlePillRect = tester.getRect(find.byKey(const ValueKey('chat-title-pill')));
          final newChatRect = tester.getRect(find.byKey(const ValueKey('chat-new-chat')));
          final listRect = tester.getRect(find.byType(ChatList));
          final stripRect = tester.getRect(find.byType(ActivityStrip));
          final composerRect = tester.getRect(find.byType(Composer));

          // ChatList viewport starts strictly at or below the bottom of ChatHeader:
          // scrolled turn footnotes / metrics can never bleed behind header action pills.
          expect(listRect.top, greaterThanOrEqualTo(headerRect.bottom - 0.1));
          expect(listRect.top, greaterThanOrEqualTo(titlePillRect.bottom));
          expect(listRect.top, greaterThanOrEqualTo(newChatRect.bottom));
          expect(titlePillRect.overlaps(newChatRect), isFalse);

          // ActivityStrip sits cleanly above Composer and strictly below ChatHeader.
          expect(stripRect.top, greaterThanOrEqualTo(headerRect.bottom));
          expect(stripRect.overlaps(headerRect), isFalse);
          expect(stripRect.overlaps(newChatRect), isFalse);
          expect(stripRect.bottom, lessThanOrEqualTo(composerRect.top + 0.5));

          // ActivityStrip text and clock fit inside its pill bounds with zero clipping.
          final stripTexts = find.descendant(of: find.byType(ActivityStrip), matching: find.byType(Text));
          expect(stripTexts, findsWidgets);
          for (final e in stripTexts.evaluate()) {
            final box = e.renderObject! as RenderBox;
            final topLeft = box.localToGlobal(Offset.zero);
            final rect = topLeft & box.size;
            expect(rect.left, greaterThanOrEqualTo(stripRect.left));
            expect(rect.right, lessThanOrEqualTo(stripRect.right + 0.5));
          }

          // TopFade on desktop uses the 18dp feather below the solid header height.
          final topFades = find.descendant(of: find.byType(ChatHeader), matching: find.byType(TopFade));
          if (topFades.evaluate().isNotEmpty) {
            expect(tester.widget<TopFade>(topFades).feather, 18.0);
          }
        },
      );
    }
  });

  group('Desktop empty-state starter cards & non-overlapping TipLine crossfade', () {
    testWidgets('empty chat & agent empty state render GlassTier.card starter cards with hover lift and zero blur', (
      tester,
    ) async {
      useDesktop(tester, const Size(1180, 760));
      mockClipboard(tester);
      await tester.pumpWidget(desktopApp(overrides: desktopOverrides(session: null, panelOpen: false)));
      await _settle(tester);
      expect(tester.takeException(), isNull);

      final cards = find.byType(SuggestionCard);
      expect(cards, findsNWidgets(defaultSuggestions.length));

      // Each desktop starter card uses GlassSurface(tier: GlassTier.card) with 0 BackdropFilters.
      for (var i = 0; i < defaultSuggestions.length; i++) {
        final card = cards.at(i);
        final glassFinder = find.descendant(of: card, matching: find.byType(GlassSurface));
        expect(glassFinder, findsOneWidget);
        final glass = tester.widget<GlassSurface>(glassFinder);
        expect(glass.tier, GlassTier.card);
        expect(find.descendant(of: card, matching: find.byType(BackdropFilter)), findsNothing);
        expect(find.descendant(of: card, matching: find.byType(RepaintBoundary)), findsAtLeastNWidgets(1));

        final detector = tester.widget<FocusableActionDetector>(
          find.descendant(of: card, matching: find.byType(FocusableActionDetector)).first,
        );
        expect(detector.mouseCursor, SystemMouseCursors.click);
      }

      // Hovering the first starter card lifts its hairline border without throwing.
      final firstGlassBefore = tester
          .widget<GlassSurface>(find.descendant(of: cards.first, matching: find.byType(GlassSurface)))
          .style!;
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(cards.first));
      await tester.pump();
      final firstGlassHover = tester
          .widget<GlassSurface>(find.descendant(of: cards.first, matching: find.byType(GlassSurface)))
          .style!;
      expect(firstGlassHover.hairline, isNot(firstGlassBefore.hairline));

      // TipLine on desktop wraps with DesktopHover + click cursor + ClipRect.
      final tipLine = find.byType(TipLine);
      expect(tipLine, findsOneWidget);
      expect(find.descendant(of: tipLine, matching: find.byType(DesktopHover)), findsOneWidget);
      expect(find.descendant(of: tipLine, matching: find.byType(ClipRect)), findsAtLeastNWidgets(1));

      // AgentEmptyState also uses frosted glass starter cards cleanly.
      await tester.pumpWidget(
        ProviderScope(
          overrides: desktopOverrides(session: null, panelOpen: false),
          child: testApp(
            Scaffold(
              body: AgentEmptyState(
                backendId: 'claude',
                label: 'Claude Code',
                opening: false,
                onSuggestion: (_) {},
              ),
            ),
          ),
        ),
      );
      await _settle(tester);
      expect(find.byType(SuggestionCard), findsNWidgets(4));
      for (var i = 0; i < 4; i++) {
        final glassFinder = find.descendant(of: find.byType(SuggestionCard).at(i), matching: find.byType(GlassSurface));
        expect(glassFinder, findsOneWidget);
        expect(tester.widget<GlassSurface>(glassFinder).tier, GlassTier.card);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('TipLine switches cleanly with zero simultaneous visible text overlap across every frame', (
      tester,
    ) async {
      useDesktop(tester, const Size(900, 600));
      await tester.pumpWidget(
        testApp(
          const Scaffold(
            body: Center(
              child: SizedBox(
                width: 520,
                child: TipLine(tips: ['第一条桌面提示文案', '第二条快捷键提示文案'], start: 0),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('第一条桌面提示文案'), findsOneWidget);

      await tester.tap(find.byType(TipLine));
      await tester.pump();

      // Step every 16ms through the entire transition: at NO frame may both tips have opacity > 0.
      for (var elapsed = 0; elapsed <= 360; elapsed += 16) {
        await tester.pump(const Duration(milliseconds: 16));
        final fades = tester.widgetList<FadeTransition>(
          find.descendant(of: find.byType(TipLine), matching: find.byType(FadeTransition)),
        );
        final visibleCount = fades.where((f) => f.opacity.value > 0.001).length;
        expect(visibleCount, lessThanOrEqualTo(1), reason: 'at ${elapsed}ms, two tips were visible simultaneously');
      }

      expect(find.text('第二条快捷键提示文案'), findsOneWidget);
      expect(find.text('第一条桌面提示文案'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('DevicesPage cohesive frosted glass cards & hover feedback', () {
    for (final size in [const Size(1180, 760), const Size(880, 600)]) {
      testWidgets('unifies firewall banner, pair pane and device list onto GlassTier.card with zero overflow at ${size.width.toInt()}x${size.height.toInt()}', (
        tester,
      ) async {
        useDesktop(tester, size);
        mockClipboard(tester);
        final fake = FakeComputer(
          ThisComputer(
            phase: ThisComputerPhase.ready,
            gateway: sampleGateway(pairing: samplePairing(), firewall: 'missing'),
          ),
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: desktopOverrides(fake: fake),
            child: testApp(const DevicesPage()),
          ),
        );
        await _settle(tester);
        expect(tester.takeException(), isNull);

        for (final key in ['devices-firewall-notice', 'devices-pair-pane', 'devices-list-card']) {
          final surface = tester.widget<GlassSurface>(find.byKey(ValueKey(key)));
          expect(surface.tier, GlassTier.card, reason: key);
          expect(surface.borderRadius, AppShape.radiusXl, reason: key);
        }
        // Zero live BackdropFilter blur passes on DevicesPage (GlassTier.card has blurSigma == 0).
        expect(find.byType(BackdropFilter), findsNothing);

        // QR plate stays pure white for reliable camera scanning.
        final qrPlate = tester.widget<Container>(
          find.ancestor(of: find.byType(QrCodeView), matching: find.byType(Container)).first,
        );
        expect((qrPlate.decoration! as ShapeDecoration).color, Colors.white);

        // Side-by-side at >=720px aligns pair pane and device list cards flush at top.
        final pairRect = tester.getRect(find.byKey(const ValueKey('devices-pair-pane')));
        final listRect = tester.getRect(find.byKey(const ValueKey('devices-list-card')));
        expect(pairRect.top, closeTo(listRect.top, 0.5));
        expect(pairRect.overlaps(listRect), isFalse);
      });
    }

    testWidgets('DevicesPage remove icon shows red-tinted hover and click cursor; empty list renders cleanly', (
      tester,
    ) async {
      useDesktop(tester, const Size(1180, 760));
      mockClipboard(tester);
      final fake = FakeComputer(
        ThisComputer(
          phase: ThisComputerPhase.ready,
          gateway: sampleGateway(pairing: samplePairing()),
        ),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: desktopOverrides(fake: fake),
          child: testApp(const DevicesPage()),
        ),
      );
      await _settle(tester);

      final removeFinder = find.byTooltip('移除').first;
      final detector = tester.widget<FocusableActionDetector>(
        find.descendant(of: removeFinder, matching: find.byType(FocusableActionDetector)).first,
      );
      expect(detector.mouseCursor, SystemMouseCursors.click);

      // Hovering remove icon transitions its icon tint to DshColors.danger.
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(removeFinder));
      await tester.pump();
      final icon = tester.widget<Icon>(find.descendant(of: removeFinder, matching: find.byType(Icon)));
      final danger = DshColors.of(tester.element(removeFinder)).danger;
      expect(icon.color, danger);

      // Empty device list renders cleanly inside the same frosted glass card.
      final emptyFake = FakeComputer(
        ThisComputer(
          phase: ThisComputerPhase.ready,
          gateway: sampleGateway(pairing: samplePairing(), devices: const []),
        ),
      );
      await tester.pumpWidget(
        ProviderScope(
          key: const ValueKey('empty-devices-scope'),
          overrides: desktopOverrides(fake: emptyFake),
          child: testApp(const DevicesPage()),
        ),
      );
      await _settle(tester);
      expect(find.byKey(const ValueKey('devices-list-card')), findsOneWidget);
      expect(find.text(appL10n.desktopDevicesNone), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('AgentsPage & Desktop SettingsScreen micro-interactions', () {
    testWidgets('AgentsPage aligns quick-use pill cleanly with status dot and uses click cursor', (tester) async {
      useDesktop(tester, const Size(1180, 760));
      mockClipboard(tester);
      await tester.pumpWidget(desktopApp(overrides: desktopOverrides()));
      await _settle(tester);

      final container = ProviderScope.containerOf(tester.element(find.byType(Scaffold).first));
      container.read(desktopSectionProvider.notifier).show(DesktopSection.agents);
      await _settle(tester);

      final useClaude = find.byKey(const ValueKey('agent-use-claude'));
      expect(useClaude, findsOneWidget);
      final detector = tester.widget<FocusableActionDetector>(
        find.descendant(of: useClaude, matching: find.byType(FocusableActionDetector)).first,
      );
      expect(detector.mouseCursor, SystemMouseCursors.click);

      // Dot and quick-use pill are vertically centered on the same row midline.
      final row = find.ancestor(of: useClaude, matching: find.byType(Row)).first;
      final dotRect = tester.getRect(find.descendant(of: row, matching: find.byType(ProviderDot)));
      final pillRect = tester.getRect(useClaude);
      expect((dotRect.center.dy - pillRect.center.dy).abs(), lessThanOrEqualTo(1.5));
      expect(tester.takeException(), isNull);
    });

    testWidgets('Desktop SettingsScreen uses frosted glass search capsule with click cursor and zero overflow', (
      tester,
    ) async {
      for (final size in [const Size(1180, 760), const Size(880, 600)]) {
        useDesktop(tester, size);
        mockClipboard(tester);
        await tester.pumpWidget(desktopApp(overrides: desktopOverrides()));
        await _settle(tester);

        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.comma);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await _settle(tester);

        expect(find.byType(SettingsScreen), findsOneWidget);
        final search = find.byKey(const ValueKey('settings-search'));
        expect(search, findsOneWidget);
        final glass = tester.widget<GlassSurface>(
          find.descendant(of: search, matching: find.byType(GlassSurface)).first,
        );
        expect(glass.tier, GlassTier.card);
        expect(find.descendant(of: search, matching: find.byType(BackdropFilter)), findsNothing);
        final hover = tester.widget<DesktopHover>(
          find.descendant(of: search, matching: find.byType(DesktopHover)).first,
        );
        expect(hover.cursor, SystemMouseCursors.click);
        expect(tester.takeException(), isNull);
      }
    });
  });
}
