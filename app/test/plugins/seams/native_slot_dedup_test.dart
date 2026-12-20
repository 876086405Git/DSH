import 'package:dsh_app/l10n/gen/app_localizations_en.dart';
import 'package:dsh_app/l10n/gen/app_localizations_zh.dart';
import 'package:dsh_app/plugins/native/native_model.dart';
import 'package:dsh_app/plugins/seams/seams.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/ui/plugins/market_widgets.dart';
import 'package:dsh_app/ui/plugins/seats/plugin_web_places.dart';
import 'package:dsh_client/dsh_client.dart' show ClientInventoryTier;
import 'package:flutter_test/flutter_test.dart';

const _ssh = HostRef.ssh('box');

SeatContext _seat({SeatPlacement placement = SeatPlacement.page, String? sessionId = 's1'}) =>
    SeatContext(host: _ssh, placement: placement, sessionId: sessionId, webAvailable: true);

SlotOccupant _occ(String slot, String pkg, {String cell = 'cell-1'}) =>
    SlotOccupant(slot: slot, package: pkg, cell: cell);

SeatInventory _inv({
  Map<String, List<SlotOccupant>>? occupancy,
  Map<String, Set<NativeSurface>> nativeSurfacesByPackage = const {},
  List<NativePanel> nativePanels = const [],
}) => SeatInventory(
  tier: ClientInventoryTier.bridge,
  routeGuard: true,
  webReachable: true,
  packages: {
    'pkg-a': const PluginClientInfo(package: 'pkg-a', hasClient: true, enabled: true, installed: true),
    'pkg-b': const PluginClientInfo(package: 'pkg-b', hasClient: true, enabled: true, installed: true),
  },
  occupancy: occupancy,
  nativePanels: nativePanels,
  nativeSurfacesByPackage: nativeSurfacesByPackage,
);

void main() {
  group('nativeCoveredSlots redlines and catalog invariants', () {
    test('every covered slot exists, is seatable, and never touches HOC, never, or plugins.item.control', () {
      expect(nativeCoveredSlots, isNotEmpty);
      expect(nativeCoveredSlots.containsKey('plugins.item.control'), isFalse);
      for (final MapEntry(:key, :value) in nativeCoveredSlots.entries) {
        final info = slotInfo(key);
        expect(info, isNotNull, reason: 'missing from slotCatalog: $key');
        expect(info!.seatable, isTrue, reason: 'SeatPolicy.never must not be covered: $key');
        expect(info.wrapsOwnerContent, isFalse, reason: 'wraps-owner-content must not be covered: $key');
        expect(info.kind, isNot(SlotKind.hoc), reason: 'HOC slot must not be covered: $key');
        expect(value, isNotEmpty, reason: 'empty surface set for $key');
      }

      for (final hocKey in ['conversation.chat.markdown.fence', 'conversation.hero.frame', 'sidebar.session.action']) {
        final info = slotInfo(hocKey)!;
        expect(info.wrapsOwnerContent, isTrue, reason: hocKey);
        expect(info.policy.islands, isEmpty, reason: hocKey);
        expect(Slots.seated.contains(hocKey), isFalse, reason: hocKey);
        expect(nativeCoveredSlots.containsKey(hocKey), isFalse, reason: hocKey);
      }

      for (final info in slotCatalog.values) {
        if (info.policy == SeatPolicy.never) {
          expect(nativeCoveredSlots.containsKey(info.key), isFalse, reason: info.key);
        }
      }
    });

    test('message action slots share SeatPolicy.message without web islands', () {
      for (final key in [
        'conversation.chat.assistant-actions',
        'conversation.chat.user-actions',
        'conversation.chat.selection-actions',
        'conversation.chat.turnTail',
      ]) {
        expect(seatPolicyOf(key), SeatPolicy.message, reason: key);
        expect(seatPolicyOf(key).islands, isEmpty, reason: key);
      }
    });
  });

  group('SlotAdapterRegistry.plan deduplicates natively covered web slots', () {
    final planner = SlotAdapterRegistry.standard();

    test('suppresses web occupants for every slot in nativeCoveredSlots while leaving uncovered packages intact', () {
      for (final MapEntry(key: slot, value: surfaces) in nativeCoveredSlots.entries) {
        final surface = surfaces.first;
        final inv = _inv(nativeSurfacesByPackage: {'pkg-a': {surface}});
        final placement = seatPolicyOf(slot).islands.contains(IslandForm.panel)
            ? SeatPlacement.panel
            : SeatPlacement.page;
        final planned = planner.plan(
          slot,
          [_occ(slot, 'pkg-a', cell: 'a'), _occ(slot, 'pkg-b', cell: 'b')],
          _seat(placement: placement),
          budget: const OpenIslandBudget(),
          overrides: SeatOverrides.none,
          inventory: inv,
        );
        expect(
          planned.where((i) => i.occupant.package == 'pkg-a'),
          isEmpty,
          reason: '$slot should deduplicate pkg-a via ${surface.wire}',
        );
        expect(
          planned.where((i) => i.occupant.package == 'pkg-b'),
          isNotEmpty,
          reason: '$slot should keep pkg-b without native surface',
        );
      }
    });

    test('ui.json island/web override bypasses dedup; turning off native surface restores web fallback', () {
      const slot = Slots.generalItem;
      final occs = [_occ(slot, 'pkg-a', cell: 'general-1')];
      final coveredInv = _inv(nativeSurfacesByPackage: const {'pkg-a': {NativeSurface.settingsItems}});

      expect(
        planner.plan(
          slot,
          occs,
          _seat(),
          budget: const OpenIslandBudget(),
          overrides: SeatOverrides.none,
          inventory: coveredInv,
        ),
        isEmpty,
      );

      final forcedIsland = planner.plan(
        slot,
        occs,
        _seat(),
        budget: const OpenIslandBudget(),
        overrides: const SeatOverrides({slot: {'pkg-a': SeatOverride.island}}),
        inventory: coveredInv,
      );
      expect(forcedIsland.map((i) => i.mode), [SeatMode.island]);

      final forcedWeb = planner.plan(
        slot,
        occs,
        _seat(),
        budget: const OpenIslandBudget(),
        overrides: const SeatOverrides({slot: {'pkg-a': SeatOverride.web}}),
        inventory: coveredInv,
      );
      expect(forcedWeb.map((i) => i.mode), [SeatMode.webLink]);

      // Removing the surface (user switched it off) restores the web seat.
      final disabledInv = _inv(nativeSurfacesByPackage: const {});
      final restored = planner.plan(
        slot,
        occs,
        _seat(),
        budget: const OpenIslandBudget(),
        overrides: SeatOverrides.none,
        inventory: disabledInv,
      );
      expect(restored.map((i) => i.mode), [SeatMode.island]);
    });
  });

  group('pluginWebPlaces skips natively covered slots without dropping uncovered web parts', () {
    test('omits places whose slots are covered by NA v1.5 native surfaces', () {
      final occupancy = <String, List<SlotOccupant>>{
        'settings.general.group.display.item': [_occ('settings.general.group.display.item', 'pkg-a')],
        'conversation.hero.options': [_occ('conversation.hero.options', 'pkg-a')],
        'sidebar.session.row.leading': [_occ('sidebar.session.row.leading', 'pkg-a')],
        'conversation.session.panel.section': [_occ('conversation.session.panel.section', 'pkg-a')],
        'deliverables.file.actions': [_occ('deliverables.file.actions', 'pkg-a')],
        'forge.changes.toolbar': [_occ('forge.changes.toolbar', 'pkg-a')],
        'conversation.chat.user-actions': [_occ('conversation.chat.user-actions', 'pkg-a')],
        'plugins.detail.badge': [_occ('plugins.detail.badge', 'pkg-a')],
      };

      final uncovered = pluginWebPlaces(_inv(occupancy: occupancy), 'pkg-a');
      expect(
        uncovered,
        containsAll([
          WebPlace.settings,
          WebPlace.newChat,
          WebPlace.sidebar,
          WebPlace.files,
          WebPlace.messages,
          WebPlace.plugins,
          WebPlace.elsewhere,
        ]),
      );

      final covered = pluginWebPlaces(
        _inv(
          occupancy: occupancy,
          nativeSurfacesByPackage: const {
            'pkg-a': {
              NativeSurface.settingsItems,
              NativeSurface.emptyStateStarters,
              NativeSurface.drawerSessionBadge,
              NativeSurface.overviewCards,
              NativeSurface.filesActions,
              NativeSurface.diffActions,
              NativeSurface.messageActions,
              NativeSurface.canvases,
            },
          },
        ),
        'pkg-a',
      );
      expect(covered, isEmpty);
    });

    test('retains uncovered HOC and plugins.item.control slots in pluginWebPlaces', () {
      final occupancy = <String, List<SlotOccupant>>{
        'conversation.chat.markdown.fence': [_occ('conversation.chat.markdown.fence', 'pkg-a')],
        'plugins.item.control': [_occ('plugins.item.control', 'pkg-a')],
      };
      final places = pluginWebPlaces(
        _inv(
          occupancy: occupancy,
          nativeSurfacesByPackage: const {
            'pkg-a': {NativeSurface.messageFences, NativeSurface.panel, NativeSurface.canvases},
          },
        ),
        'pkg-a',
      );
      expect(places, [WebPlace.messages, WebPlace.plugins]);
    });
  });

  group('market_widgets NA v1.5 badges and flags', () {
    test('maps before-send, canvas flags and native-canvas/theme/hooks features in zh and en', () {
      for (final l10n in [L10nZh(), L10nEn()]) {
        expect(marketFeatureText(l10n, 'native-canvas'), isNot('native-canvas'));
        expect(marketFeatureText(l10n, 'native-theme'), isNot('native-theme'));
        expect(marketFeatureText(l10n, 'native-hooks'), isNot('native-hooks'));

        final beforeSend = marketFlagText(l10n, 'before-send');
        expect(beforeSend.$1, isNot('before-send'));
        expect(beforeSend.$2, isNot(l10n.marketFlagOtherBody));

        final canvas = marketFlagText(l10n, 'canvas');
        expect(canvas.$1, isNot('canvas'));
        expect(canvas.$2, isNot(l10n.marketFlagOtherBody));
      }
    });
  });
}
