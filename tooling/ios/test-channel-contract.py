#!/usr/bin/env python3
"""Keep shared channels wired and App/test sources correctly owned by iOS targets."""
from collections import Counter
from pathlib import Path
import plistlib
import re
import unittest

ROOT = Path(__file__).resolve().parents[2]


class SpeechChannelContract(unittest.TestCase):
    def test_every_new_shared_channel_has_ios_or_an_explicit_platform_exception(self):
        dart_channels = set()
        for source in (ROOT / 'app/lib').rglob('*.dart'):
            if source.name.startswith('._'):
                continue
            dart_channels.update(re.findall(
                r'(?:MethodChannel|EventChannel)\(\s*[\'\"](dsh/[^\'\"]+)', source.read_text(errors='ignore')))
        ios_channels = set()
        for source in (ROOT / 'app/ios/Runner').rglob('*.swift'):
            if source.name.startswith('._'):
                continue
            ios_channels.update(re.findall(
                r'(?:FlutterMethodChannel|FlutterEventChannel|SilentEvents)\(name:\s*"(dsh/[^"]+)',
                source.read_text(errors='ignore')))
        # These are reviewed in CHANNEL_COVERAGE.md. Some are OHOS/Android-only;
        # unresolved iOS capabilities remain visible there until implemented.
        exceptions = {
            'dsh/attachment-files', 'dsh/authorized-workspaces', 'dsh/dynamic_color', 'dsh/media_video',
            'dsh/paste', 'dsh/phone/preview', 'dsh/phone/operator', 'dsh/phone/settings_observing',
            'dsh/picture_shortcut', 'dsh/secrets', 'dsh/streaming_asr', 'dsh/update', 'dsh/web-files',
            'dsh/companion_reminders', 'dsh/companion_maps', 'dsh/companion_embeddings',
            'dsh/companion/always_on', 'dsh/companion_screen/state', 'dsh/companion', 'dsh/phone/trace',
            'dsh/phone/settings_observing', 'dsh/windows', 'dsh/root', 'dsh/root/events',
        }
        self.assertFalse(dart_channels - ios_channels - exceptions,
                         sorted(dart_channels - ios_channels - exceptions))

    def test_shared_speech_channel_is_registered_with_its_methods(self):
        dart = (ROOT / 'app/lib/speech/speech_audio.dart').read_text()
        swift = (ROOT / 'app/ios/Runner/VoiceChannel.swift').read_text()
        plugin = (ROOT / 'app/ios/Runner/DshPlugin.swift').read_text()
        self.assertIn("MethodChannel('dsh/speech')", dart)
        self.assertIn('FlutterMethodChannel(name: "dsh/speech"', swift)
        self.assertIn('IOSSpeechChannel(messenger: messenger)', plugin)

        # Read the public Dart wire calls, rather than maintaining a second
        # handwritten method list that can drift with new call controls.
        dart_methods = set(re.findall(r"_invoke(?:<[^>]+>)?\('([^']+)'", dart))
        native = swift.split('final class IOSSpeechChannel:', 1)[1]
        ios_methods = set(re.findall(r'case "([A-Za-z]+)"', native))
        self.assertTrue({'open', 'write', 'callStart'} <= dart_methods)
        self.assertFalse(dart_methods - ios_methods, sorted(dart_methods - ios_methods))

    def test_gallery_video_save_has_a_native_handler(self):
        dart = (ROOT / 'app/lib/media/gallery.dart').read_text()
        swift = (ROOT / 'app/ios/Runner/DshPlugin.swift').read_text()
        self.assertIn("invokeMethod<String>('saveVideoFile'", dart)
        native = swift.split('private final class MediaChannel', 1)[1].split('// MARK: - dsh/notify', 1)[0]
        self.assertIn('case "saveVideoFile":', native)

    def test_ios_phone_link_methods_match_swift_handler(self):
        dart = (ROOT / 'app/lib/phone/ios_phone_link.dart').read_text()
        swift = (ROOT / 'app/ios/Runner/IOSPhoneLink.swift').read_text()
        dart_methods = set(re.findall(r"(?:_call|invokeMapMethod(?:<[^>]+>)?)\('([A-Za-z]+)'", dart))
        handler = swift.split('private func handle(', 1)[1].split('default: reply(FlutterMethodNotImplemented)', 1)[0]
        ios_methods = {
            name
            for line in handler.splitlines()
            if line.lstrip().startswith('case ')
            for name in re.findall(r'"([A-Za-z]+)"', line)
        }
        self.assertTrue({'status', 'checkConnection', 'downloadDDI', 'mountDDI'} <= dart_methods)
        self.assertFalse(dart_methods - ios_methods, sorted(dart_methods - ios_methods))


class IOSProjectSourceContract(unittest.TestCase):
    @staticmethod
    def project_objects():
        project = (ROOT / 'app/ios/Runner.xcodeproj/project.pbxproj').read_text()
        project = re.sub(r'/\*.*?\*/', '', project, flags=re.S)
        # Top-level object definitions have two tabs; nested TargetAttributes
        # also use UUID keys but do not define project objects with an isa.
        headers = list(re.finditer(r'(?m)^\t\t([A-F0-9]{24})\s*=\s*\{', project))
        return [(header.group(1), project[header.end():headers[index + 1].start()
                 if index + 1 < len(headers) else len(project)])
                for index, header in enumerate(headers)]

    @staticmethod
    def field(body, name):
        match = re.search(r'\b' + re.escape(name) + r'\s*=\s*([^;]+);', body)
        return match.group(1).strip().strip('"') if match else None

    @staticmethod
    def references(body, name):
        match = re.search(r'\b' + re.escape(name) + r'\s*=\s*\((.*?)\);', body, re.S)
        return re.findall(r'\b[A-F0-9]{24}\b', match.group(1)) if match else []

    def test_project_object_ids_are_unique(self):
        objects = self.project_objects()
        self.assertTrue(objects)
        self.assertTrue(all(self.field(body, 'isa') for _, body in objects))
        counts = Counter(identifier for identifier, _ in objects)
        self.assertFalse({identifier: count for identifier, count in counts.items() if count > 1})

    def test_app_and_unit_test_sources_have_distinct_membership(self):
        objects = dict(self.project_objects())

        def find(kind, field, value):
            matches = [identifier for identifier, body in objects.items()
                       if self.field(body, 'isa') == kind and self.field(body, field) == value]
            self.assertEqual(len(matches), 1, (kind, field, value, matches))
            return matches[0]

        def source_files(target_name):
            target = objects[find('PBXNativeTarget', 'name', target_name)]
            phases = [objects[identifier] for identifier in self.references(target, 'buildPhases')
                      if self.field(objects[identifier], 'isa') == 'PBXSourcesBuildPhase']
            self.assertEqual(len(phases), 1, target_name)
            files = set()
            for identifier in self.references(phases[0], 'files'):
                build_file = objects[identifier]
                self.assertEqual(self.field(build_file, 'isa'), 'PBXBuildFile')
                file_ref = self.field(build_file, 'fileRef')
                self.assertEqual(self.field(objects[file_ref], 'isa'), 'PBXFileReference')
                files.add(file_ref)
            return files

        app_sources = source_files('Runner')
        unit_sources = source_files('RunnerTests')
        test_group = objects[find('PBXGroup', 'path', 'RunnerTests')]
        test_files = {identifier for identifier in self.references(test_group, 'children')
                      if (self.field(objects[identifier], 'path') or '').endswith('.swift')}
        self.assertTrue(test_files)
        self.assertLessEqual(test_files, unit_sources, 'Keep every unit test in RunnerTests')
        self.assertFalse(app_sources & test_files, 'Unit tests must not compile into Runner')
        self.assertFalse([self.field(objects[identifier], 'path') for identifier in app_sources
                          if (self.field(objects[identifier], 'path') or '').endswith('Tests.swift')])
        protection = find('PBXFileReference', 'path', 'IOSBackgroundProtection.swift')
        self.assertIn(protection, app_sources)
        self.assertNotIn(protection, unit_sources)
        audio_safe = find('PBXFileReference', 'path', 'DshAudioSafe.m')
        self.assertIn(audio_safe, app_sources)
        self.assertNotIn(audio_safe, unit_sources)

    def test_audio_safe_objc_wrapper_is_bridged_and_wired_into_voice_channel(self):
        bridging = (ROOT / 'app/ios/Runner/Runner-Bridging-Header.h').read_text(encoding='utf-8')
        self.assertIn('#import "DshAudioSafe.h"', bridging)
        header = (ROOT / 'app/ios/Runner/DshAudioSafe.h').read_text(encoding='utf-8')
        impl = (ROOT / 'app/ios/Runner/DshAudioSafe.m').read_text(encoding='utf-8')
        voice = (ROOT / 'app/ios/Runner/VoiceChannel.swift').read_text(encoding='utf-8')
        for fn in (
            'DshAudioTryEngineStart', 'DshAudioTryEngineStop', 'DshAudioTryEngineConnect',
            'DshAudioTryInstallTap', 'DshAudioTryRemoveTap',
            'DshAudioTryPlayerNodePlay', 'DshAudioTryPlayerNodePause',
            'DshAudioTryPlayerNodeStop', 'DshAudioTryPlayerNodeScheduleBuffer',
            'DshAudioTryAudioPlayerPlay', 'DshAudioTryAudioPlayerPause', 'DshAudioTryAudioPlayerStop',
        ):
            self.assertIn(fn, header)
            self.assertIn(fn, impl)
        voice_code = re.sub(r'//[^\n]*', '', re.sub(r'/\*.*?\*/', '', voice, flags=re.S))
        self.assertIn('DshAudioTryPlayerNodePlay(', voice_code)
        self.assertIn('DshAudioTryPlayerNodeScheduleBuffer(', voice_code)
        self.assertIn('wireCallPlayback(', voice_code)
        self.assertNotIn('player.play()', voice_code)
        coordinator = (ROOT / 'app/ios/Runner/IOSAudioSessionCoordinator.swift').read_text(encoding='utf-8')
        self.assertIn('func adoptSessionConfiguration()', coordinator)
        self.assertIn('role == .companion && roles.contains(.call)', coordinator)


class IOSLiveActivityAndNotifyContract(unittest.TestCase):
    def test_info_plist_supports_live_activities_and_frequent_updates(self):
        raw = (ROOT / 'app/ios/Runner/Info.plist').read_bytes()
        plist = plistlib.loads(raw)
        self.assertIs(plist.get('NSSupportsLiveActivities'), True)
        self.assertIs(plist.get('NSSupportsLiveActivitiesFrequentUpdates'), True)

    def test_live_activity_shared_is_extension_safe_and_in_both_targets(self):
        shared = (ROOT / 'app/ios/CompanionWidget/LiveActivityShared.swift').read_text(encoding='utf-8')
        for forbidden in ('import Flutter', 'import UIKit', 'FlutterMethodChannel', 'FlutterEventChannel', 'UIApplication'):
            self.assertNotIn(forbidden, shared, f'LiveActivityShared.swift must stay widget-extension safe: {forbidden}')
        for required in (
            'var isRunning: Bool',
            'var isWaiting: Bool',
            'var isOngoing: Bool',
            'struct DSHLiveStopIntent: LiveActivityIntent',
            'struct DSHLiveApprovalIntent: LiveActivityIntent',
        ):
            self.assertIn(required, shared)
        # Lock-screen Live Activity intents MUST require authentication (Face ID / Passcode).
        stop_intent = shared.split('struct DSHLiveStopIntent: LiveActivityIntent {', 1)[1].split('struct DSHLiveApprovalIntent:', 1)[0]
        approval_intent = shared.split('struct DSHLiveApprovalIntent: LiveActivityIntent {', 1)[1]
        self.assertIn('static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication', stop_intent)
        self.assertIn('static var authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication', approval_intent)

        objects = dict(IOSProjectSourceContract.project_objects())

        def find_one(kind, field, value):
            matches = [identifier for identifier, body in objects.items()
                       if IOSProjectSourceContract.field(body, 'isa') == kind
                       and IOSProjectSourceContract.field(body, field) == value]
            self.assertEqual(len(matches), 1, (kind, field, value, matches))
            return matches[0]

        def target_sources(target_name):
            target = objects[find_one('PBXNativeTarget', 'name', target_name)]
            phases = [objects[identifier] for identifier in IOSProjectSourceContract.references(target, 'buildPhases')
                      if IOSProjectSourceContract.field(objects[identifier], 'isa') == 'PBXSourcesBuildPhase']
            self.assertEqual(len(phases), 1, target_name)
            return {IOSProjectSourceContract.field(objects[bid], 'fileRef')
                    for bid in IOSProjectSourceContract.references(phases[0], 'files')}

        shared_ref = find_one('PBXFileReference', 'path', 'LiveActivityShared.swift')
        self.assertIn(shared_ref, target_sources('Runner'))
        self.assertIn(shared_ref, target_sources('CompanionWidget'))

    def test_ios_live_activity_lifecycle_diffing_orphan_cleanup_and_multi_session(self):
        swift = (ROOT / 'app/ios/Runner/IOSLiveActivity.swift').read_text(encoding='utf-8')
        # Multi-session concurrency: do not end Live Activity when other runs are still active.
        self.assertIn('let hasActiveRuns =', swift)
        self.assertIn('if !state.isOngoing && UIApplication.shared.applicationState != .active && !hasActiveRuns', swift)
        # Per-session run timing dictionary instead of a single tuple.
        self.assertIn('private var runs: [String: (since: Date, until: Date?)] = [:]', swift)
        # Update-budget diffing + forceRefresh support.
        self.assertIn('activity.content.state != state', swift)
        self.assertIn('forceRefresh', swift)
        # Stale timer and staleDate apply only to actively running turns, never waiting approvals.
        stale_fn = swift.split('private func staleDate(_ state: State) -> Date? {', 1)[1].split('}', 1)[0]
        self.assertIn('state.isRunning', stale_fn)
        self.assertNotIn('state.running', stale_fn)
        keep_fresh_fn = swift.split('private func keepFresh(_ state: State) {', 1)[1].split('private func staleDate', 1)[0]
        self.assertIn('guard state.isRunning else', keep_fresh_fn)
        self.assertNotIn('state.running', keep_fresh_fn)
        # Cold-launch orphan cleanup and Stop/Approval cold-launch buffering.
        self.assertIn('func prepare()', swift)
        self.assertIn('current.prepareOnLaunch()', swift)
        self.assertIn('orphanCleanup', swift)
        self.assertIn('pendingStops', swift)
        self.assertIn('pendingApprovals', swift)
        self.assertIn('func completeApproval(requestId: String)', swift)
        self.assertIn('DSHLiveStopIntent.handler =', swift)
        self.assertIn('DSHLiveApprovalIntent.handler =', swift)
        approve_fn = swift.split('private func approve(', 1)[1].split('func completeApproval(', 1)[0]
        self.assertIn('self.pendingApprovals[requestId', approve_fn)
        self.assertIn('DispatchQueue.main.asyncAfter(deadline: .now() + 12', approve_fn)
        # Live status Wire Contract B fields.
        self.assertIn('"backend": "activitykit"', swift)
        self.assertIn('"channelBlocked": false', swift)

    def test_live_activity_widget_waiting_precedence_layout_and_privacy(self):
        widget = (ROOT / 'app/ios/CompanionWidget/LiveActivityWidget.swift').read_text(encoding='utf-8')
        # Waiting state must be checked BEFORE stale in Compact and Clock views.
        compact = widget.split('private struct LiveCompactStatus: View {', 1)[1].split('private struct LiveMinimal', 1)[0]
        self.assertLess(compact.index('if state.isWaiting'), compact.index('else if stale && state.isRunning'))
        clock = widget.split('private struct LiveClock: View {', 1)[1].split('private struct LiveCompactStatus', 1)[0]
        self.assertLess(clock.index('if state.isWaiting'), clock.index('else if showStale'))
        # Expanded center guards stale against waiting and allows 2 lines of detail.
        center = widget.split('DynamicIslandExpandedRegion(.center) {', 1)[1].split('DynamicIslandExpandedRegion(.bottom)', 1)[0]
        self.assertIn('stale && state.isRunning && !state.isWaiting', center)
        self.assertIn('.lineLimit(2)', center)
        # No cramped hardcoded 42pt compact timer width.
        self.assertNotIn('.frame(width: 42)', widget)
        # Lock screen shows title and detail text both marked .privacySensitive(), plus badge & inline approval buttons.
        lock_screen = widget.split('private struct LiveLockScreen: View {', 1)[1]
        self.assertIn('Text(state.title)', lock_screen)
        self.assertIn('Text(showStale ? state.staleLabel : state.text)', lock_screen)
        self.assertGreaterEqual(lock_screen.count('.privacySensitive()'), 2)
        detail_section = lock_screen.split('Text(showStale ? state.staleLabel : state.text)', 1)[1].split('Spacer(', 1)[0]
        self.assertIn('.privacySensitive()', detail_section)
        self.assertIn('LiveApprovalButtons(state: state, dark: dark)', lock_screen)
        self.assertIn('LiveBadge(count: state.badgeCount, dark: dark)', lock_screen)
        # Inline approval buttons invoke DSHLiveApprovalIntent with both decisions.
        self.assertIn('decision: "rejected"', widget)
        self.assertIn('decision: "allowed-once"', widget)

    def test_ios_notify_categories_privacy_interruption_badge_and_actions(self):
        plugin = (ROOT / 'app/ios/Runner/DshPlugin.swift').read_text(encoding='utf-8')
        notify = plugin.split('// MARK: - dsh/notify', 1)[1]
        # Real actions EventChannel backed by NotifyActions with cold-launch buffering.
        self.assertIn('FlutterEventChannel(name: "dsh/notify/actions"', notify)
        self.assertNotIn('SilentEvents(name: "dsh/notify/actions"', notify)
        self.assertIn('actions.setStreamHandler(NotifyActions.shared)', notify)
        self.assertIn('final class NotifyActions: NSObject, FlutterStreamHandler', notify)
        # Notification categories with lock-screen privacy placeholders (no .hiddenPreviewsShowTitle in code).
        notify_code = re.sub(r'//[^\n]*', '', re.sub(r'/\*.*?\*/', '', notify, flags=re.S))
        self.assertIn('static let approvalCategoryId = "dsh_approval"', notify_code)
        self.assertIn('static let doneCategoryId = "dsh_done"', notify_code)
        self.assertIn('static let failedCategoryId = "dsh_failed"', notify_code)
        self.assertIn('static let attentionReadOnlyCategoryId = "dsh_attention_readonly"', notify_code)
        self.assertIn('static let chatCategoryId = "dsh_chat"', notify_code)
        self.assertIn('hiddenPreviewsBodyPlaceholder:', notify_code)
        self.assertNotIn('.hiddenPreviewsShowTitle', notify_code)
        self.assertIn('setNotificationCategories([', notify_code)
        for cat in ('approvalCategory', 'doneCategory', 'failedCategory', 'attentionReadOnlyCategory', 'chatCategory'):
            self.assertIn(cat, notify_code)
        self.assertIn('options: [.authenticationRequired, .destructive]', notify_code)
        self.assertIn('options: [.authenticationRequired]', notify_code)
        # Switching back to Follow system (locale == nil) resets cached locale & category strings.
        register_fn = notify_code.split('static func registerCategories(', 1)[1].split('private static func handle(', 1)[0]
        self.assertIn('resetLocale: Bool = false', register_fn)
        self.assertIn('if resetLocale {', register_fn)
        self.assertIn('lastCategoryLocale = nil', register_fn)
        update_channels = notify_code.split('case "updateChannels", "refreshLiveChannel":', 1)[1].split('case "scheduleTimer":', 1)[0]
        self.assertIn('resetLocale: rawLocale == nil', update_channels)
        # actionResult resolves pending Live Activity approval continuations on cold launch.
        action_result = notify_code.split('case "actionResult":', 1)[1].split('case "liveStatus":', 1)[0]
        self.assertIn('IOSLiveActivity.shared.completeApproval(requestId: requestId)', action_result)
        # Re-alerting clears prior delivered notification; reAlert == false skips already-delivered items and stays silent/passive.
        show_body = notify_code.split('private static func show(', 1)[1].split('final class NotifyActions', 1)[0]
        self.assertIn('categoryId = attentionReadOnlyCategoryId', show_body)
        self.assertIn('let reAlert = (args["reAlert"] as? Bool) ?? true', show_body)
        self.assertIn('content.sound = reAlert ? .default : nil', show_body)
        self.assertIn('content.interruptionLevel = .passive', show_body)
        self.assertIn('center.getDeliveredNotifications', show_body)
        self.assertIn('delivered.contains(where: { $0.request.identifier == id })', show_body)
        self.assertLess(
            show_body.index('center.removeDeliveredNotifications(withIdentifiers: [id])'),
            show_body.index('center.add(UNNotificationRequest(identifier: id'),
        )
        # Prefer fullText over text/body for expanded iOS notification summaries.
        self.assertIn('args["fullText"] as? String', show_body)
        self.assertIn('content.body = fullText ?? text ?? body ?? ""', show_body)
        # Time-sensitive vs active interruptionLevel and distinct relevanceScore (1.0 / 0.85 / 0.5).
        self.assertIn('content.interruptionLevel = attention ? .timeSensitive : .active', show_body)
        self.assertIn('content.relevanceScore = attention ? 1.0 : (kind == "failed" ? 0.85 : 0.5)', show_body)
        # Status map exposes failed channel compatibility alongside done and attention.
        self.assertIn('"failed": true', notify_code)
        # Foreground presentation shows both timer alarms and Settings test notifications.
        will_present = notify_code.split('willPresent notification: UNNotification', 1)[1].split('didReceive response:', 1)[0]
        self.assertIn('kind == "timer"', will_present)
        self.assertIn('kind == "test"', will_present)
        self.assertIn('[.banner, .list, .sound]', will_present)
        # Badge clearing on iOS 16+ and iOS 15, wired to foreground + cancelGroup + cancelAll.
        self.assertIn('UNUserNotificationCenter.current().setBadgeCount(0)', notify)
        self.assertIn('UIApplication.shared.applicationIconBadgeNumber = 0', notify)
        self.assertIn('NotifyChannel.clearBadge()', plugin.split('// MARK: - dsh/notify', 1)[0])
        self.assertIn('didBecomeActiveNotification', notify)
        cancel_group = notify.split('case "cancelGroup":', 1)[1].split('case "cancelAll":', 1)[0]
        cancel_all = notify.split('case "cancelAll":', 1)[1].split('case "openSettings":', 1)[0]
        self.assertIn('clearBadge()', cancel_group)
        self.assertIn('clearBadge()', cancel_all)
        # Inline approval action routing in UNUserNotificationCenterDelegate.didReceive.
        did_receive = notify.split('didReceive response: UNNotificationResponse', 1)[1]
        self.assertIn('NotifyChannel.allowActionId', did_receive)
        self.assertIn('NotifyChannel.rejectActionId', did_receive)
        self.assertIn('NotifyActions.shared.deliver(payload', did_receive)
        # Core dsh/notify methods expected by Dart are handled.
        handle = notify.split('private static func handle(', 1)[1].split('default: result(FlutterMethodNotImplemented)', 1)[0]
        for method in (
            'status', 'requestPermission', 'show', 'cancel', 'cancelGroup', 'cancelAll',
            'openSettings', 'openLiveSettings', 'live', 'liveStatus', 'actionResult', 'updateChannels',
        ):
            self.assertIn(f'"{method}"', handle)


if __name__ == '__main__':
    unittest.main()
