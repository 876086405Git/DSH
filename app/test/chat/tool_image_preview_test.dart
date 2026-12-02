import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/state/artifact_files.dart';
import 'package:dsh_app/state/artifacts.dart';
import 'package:dsh_app/state/attachments.dart';
import 'package:dsh_app/state/chat_state.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/image_snapshots.dart';
import 'package:dsh_app/ui/chat/artifact_preview.dart';
import 'package:dsh_app/ui/chat/chat_list.dart';
import 'package:dsh_app/ui/chat/chat_rows.dart';
import 'package:dsh_app/ui/chat/render/markdown_image.dart';
import 'package:dsh_app/ui/chat/tool_view.dart';
import 'package:dsh_app/ui/chat/widgets/tool_images.dart';
import 'package:dsh_app/ui/chat/widgets/tool_row.dart';
import 'package:dsh_app/ui/chat/widgets/turn_process.dart';
import 'package:dsh_app/ui/common/tool_glyph.dart';
import 'package:dsh_app/ui/theme/app_icons.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

import 'support/harness.dart';
import 'support/sample_chat.dart';
import 'tool_images_test.dart' show RemoteImages, imageAt, png, portrait;

ToolChatItem _imageTool(
  String callId, {
  String name = 'read_image',
  Map<String, Object?> args = const {'file_path': '/workspace/dev3-run-4.png'},
  List<ImageAttachment> attachments = const [],
  Map<String, Object?>? meta,
  ToolStatus status = ToolStatus.succeeded,
}) => ToolChatItem(
  callId: callId,
  name: name,
  arguments: jsonEncode(args),
  status: status,
  meta: meta,
  resultParts: [for (final a in attachments) ImagePart(a)],
);

Future<void> _decodeAllImages(WidgetTester tester) async {
  await tester.pumpAndSettle();
  await tester.runAsync(() async {
    for (final element in find.byType(Image).evaluate()) {
      await precacheImage((element.widget as Image).image, element, onError: (_, _) {});
    }
  });
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadTestFonts);

  group('ToolView.hasInlineImagePreview and collectToolImageRefs', () {
    test('enables inline preview only for explicit image reads, not capture or generated media tools', () {
      final readImg = _imageTool('r1', name: 'read_image', attachments: [imageAt(0)]);
      final readPathOnly = _imageTool('r2', name: 'read_image');
      final readWithPart = _imageTool('r3', name: 'read', attachments: [imageAt(0)]);
      final readTextOnly = _imageTool('r4', name: 'read');
      final phoneShot = _imageTool('p1', name: 'mcp__phone__screenshot', attachments: [imageAt(0)]);
      final generated = _imageTool(
        'm1',
        name: 'read_image',
        attachments: [imageAt(0)],
        meta: {
          mediaMetaKey: {
            'kind': 'image',
            'status': 'ready',
            'items': [
              {'path': '/workspace/gen.png', 'mime': 'image/png'},
            ],
          },
        },
      );

      expect(ToolView.of(readImg).hasInlineImagePreview, isTrue);
      expect(ToolView.of(readPathOnly).hasInlineImagePreview, isTrue);
      expect(ToolView.of(readWithPart).hasInlineImagePreview, isTrue);
      expect(ToolView.of(readTextOnly).hasInlineImagePreview, isFalse);
      expect(ToolView.of(phoneShot).hasInlineImagePreview, isFalse);
      expect(ToolView.of(generated).hasInlineImagePreview, isFalse);
    });

    test('collectToolImageRefs keeps call order, skips generated media and failed calls, and deduplicates', () {
      final tools = [
        tool('b1', 'bash', {'command': 'ls'}),
        _imageTool('p1', name: 'mcp__phone__screenshot', attachments: [imageAt(0)]),
        _imageTool('p2', name: 'mcp__phone__screenshot', attachments: [imageAt(0)]), // duplicate attachmentId
        _imageTool('p3', name: 'read_image', attachments: [imageAt(1)], status: ToolStatus.failed),
        _imageTool('r1', name: 'read_image', args: {'file_path': '/workspace/a.png'}),
        _imageTool('r2', name: 'read_image', args: {'file_path': '/workspace/a.png'}), // duplicate path
        _imageTool(
          'm1',
          name: 'generate_image',
          attachments: [imageAt(2)],
          meta: {
            mediaMetaKey: {
              'kind': 'image',
              'status': 'ready',
              'items': [
                {'path': '/workspace/gen.png', 'mime': 'image/png'},
              ],
            },
          },
        ),
        _imageTool('p4', name: 'read', attachments: [imageAt(3)]),
      ];

      final refs = collectToolImageRefs(tools);
      expect(refs.map((r) => r.dedupeKey).toList(), ['a:image-0', 'p:/workspace/a.png', 'a:image-3']);
    });
  });

  group('standalone ToolRow inline image preview', () {
    testWidgets('read_image previews inline without expanding raw ToolDetail and opens viewer on tap', (tester) async {
      usePhoneView(tester);
      final attachment = ImageAttachment(
        attachmentId: 'shot-1',
        mediaType: 'image/png',
        bytes: portrait.length,
        width: 180,
        height: 400,
        name: 'dev3-run-4.png',
      );
      final item = _imageTool('r1', name: 'read_image', attachments: [attachment]);

      await tester.pumpWidget(
        testApp(
          Scaffold(
            body: MarkdownImageScope(
              sessionId: 's1',
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: ToolRow(item: item, onRespond: (_, _) async {}),
              ),
            ),
          ),
          overrides: [sessionImageProvider(('s1', attachment)).overrideWith((ref) async => portrait)],
        ),
      );
      await _decodeAllImages(tester);

      // Preview is visible immediately without opening ToolDetail.
      expect(find.byType(ToolDetail), findsNothing);
      expect(find.byType(ToolImages), findsOneWidget);
      expect(find.byType(Image), findsOneWidget);

      // Portrait image keeps natural portrait aspect ratio within the 280dp cap.
      final imageRect = tester.getRect(find.byType(Image));
      expect(imageRect.height, lessThanOrEqualTo(280.01));
      expect(imageRect.width, lessThan(imageRect.height));

      // Expanding the row header shows file details without duplicating the image.
      await tester.tap(find.textContaining('dev3-run-4.png'));
      await tester.pumpAndSettle();
      expect(find.byType(ToolDetail), findsOneWidget);
      expect(find.byType(ToolImages), findsOneWidget);
      expect(find.byType(Image), findsOneWidget);

      // Tapping the preview opens the full-screen image viewer.
      await tester.tap(find.byType(Image));
      await tester.pumpAndSettle();
      expect(find.byType(ImageViewerPage), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('phone_screenshot stays collapsed until expanded so capture bursts do not flood', (tester) async {
      usePhoneView(tester);
      var fetched = 0;
      final item = _imageTool('p1', name: 'mcp__phone__screenshot', attachments: [imageAt(0)]);
      await tester.pumpWidget(
        testApp(
          Scaffold(
            body: MarkdownImageScope(
              sessionId: 's1',
              child: ToolRow(item: item, onRespond: (_, _) async {}),
            ),
          ),
          overrides: [
            sessionImageProvider(('s1', imageAt(0))).overrideWith((ref) async {
              fetched++;
              return png;
            }),
          ],
        ),
      );
      await tester.pumpAndSettle();
      expect(fetched, 0);
      expect(find.byType(ToolImages), findsNothing);
      expect(find.byType(Image), findsNothing);
    });
  });

  group('ToolGroup thumbnail strip', () {
    testWidgets('shows up to 3 mini tiles + overflow badge, stays 32dp tall, lazy-loads overflow on tap', (tester) async {
      usePhoneView(tester);
      final requested = <int>{};
      final tools = [
        tool('c1', 'bash', {'command': 'flutter test'}),
        for (var i = 0; i < 5; i++)
          _imageTool(
            'p$i',
            name: 'mcp__phone__screenshot',
            args: {'step': i},
            attachments: [imageAt(i)],
          ),
      ];
      final overrides = <Override>[
        for (var i = 0; i < 5; i++)
          sessionImageProvider(('s1', imageAt(i))).overrideWith((ref) async {
            requested.add(i);
            return i.isEven ? portrait : png;
          }),
      ];

      await tester.pumpWidget(
        testApp(
          Scaffold(
            body: MarkdownImageScope(
              sessionId: 's1',
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: ToolGroup(tools: tools, onRespond: (_, _) async {}),
              ),
            ),
          ),
          overrides: overrides,
        ),
      );
      await _decodeAllImages(tester);

      // Collapsed header stays 32dp tall with 3 thumbnails + "+2" overflow.
      expect(tester.getSize(find.byType(ToolGroup)).height, 32);
      expect(find.byType(ToolImageStrip), findsOneWidget);
      expect(find.byType(Image), findsNWidgets(3));
      expect(find.text('+2'), findsOneWidget);
      // Only the 3 visible thumbnails are decoded eagerly; images 3 & 4 stay lazy.
      expect(requested, {0, 1, 2});

      // Tapping "+2" opens the gallery directly at index 3 (loading image 3) without expanding ToolGroup.
      await tester.tap(find.text('+2'));
      await tester.pumpAndSettle();
      expect(find.byType(ImageViewerPage), findsOneWidget);
      expect(requested.contains(3), isTrue);
      expect(find.text('screen-3.png'), findsOneWidget);

      // Close gallery and confirm ToolGroup stayed collapsed, then expand hides strip.
      Navigator.of(tester.element(find.byType(ImageViewerPage))).pop();
      await tester.pumpAndSettle();
      expect(find.byType(ToolImageStrip), findsOneWidget);

      await tester.tap(find.textContaining('执行'));
      await tester.pumpAndSettle();
      expect(find.byType(ToolImageStrip), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('TurnProcess thumbnail strip', () {
    testWidgets('shows thumbnails on folded turn header and opens gallery directly without expanding turn', (
      tester,
    ) async {
      usePhoneView(tester);
      final now = DateTime(2026, 12, 3);
      final trace = TurnTrace(
        turn: 2,
        startSeq: 1,
        start: now,
        spans: const [],
        endSeq: 6,
        end: now.add(const Duration(seconds: 12)),
        endReason: const TurnEndReason('completed'),
      );
      final carrier = RemoteImages(png);
      final cache = Directory.systemTemp.createTempSync('turn-process-strip-');
      addTearDown(() {
        ImageSnapshots.forgetHeldIndexes();
        cache.deleteSync(recursive: true);
      });
      final files = ArtifactFiles(
        connection: HostConnection(client: DshClient.withCarrier(carrier), isLocal: false, hostId: 'remote'),
        channel: const FilesChannel(),
        cacheRoot: () async => cache,
      );
      final readTool = _imageTool('r1', name: 'read_image', args: {'file_path': '/remote/screen.png'});
      final shotTool = _imageTool('p1', name: 'mcp__phone__screenshot', attachments: [imageAt(0)]);
      final processRow = TurnProcessRow(
        trace,
        [
          ToolGroupRow([
            tool('b1', 'bash', {'command': 'echo ok'}),
            shotTool,
            readTool,
          ]),
        ],
        toolCalls: 3,
        messages: 0,
      );

      await tester.runAsync(() async {
        await tester.pumpWidget(
          testApp(
            Scaffold(
              body: MarkdownImageScope(
                sessionId: 's1',
                turn: 2,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: TurnProcess(
                    row: processRow,
                    buildRow: (r) => switch (r) {
                      ToolGroupRow(:final tools) => ToolGroup(tools: tools, onRespond: (_, _) async {}),
                      _ => const SizedBox.shrink(),
                    },
                    gapBefore: (_, _) => 4,
                  ),
                ),
              ),
            ),
            overrides: [
              artifactFilesProvider.overrideWithValue(files),
              sessionImageProvider(('s1', imageAt(0))).overrideWith((ref) async => portrait),
            ],
          ),
        );
        await tester.pump();
        final container = ProviderScope.containerOf(tester.element(find.byType(ToolImageStrip)));
        await container.read(turnArtifactThumbnailProvider(('s1', '/remote/screen.png', 2)).future);
        await tester.pump();
        for (final element in find.byType(Image).evaluate()) {
          await precacheImage((element.widget as Image).image, element, onError: (_, _) {});
        }
      });
      await tester.pumpAndSettle();

      // Collapsed turn process stays 32dp tall and displays both thumbnails.
      expect(tester.getSize(find.byType(TurnProcess)).height, 32);
      expect(find.byType(ToolImageStrip), findsOneWidget);
      expect(find.byType(Image), findsNWidgets(2));
      expect(carrier.calls.any((c) => c.$1 == 'workspaceFiles/readBytes'), isTrue);

      // Tapping first thumbnail opens gallery directly while TurnProcess remains collapsed.
      await tester.tap(find.byType(Image).first);
      await tester.pumpAndSettle();
      expect(find.byType(ImageViewerPage), findsOneWidget);
      Navigator.of(tester.element(find.byType(ImageViewerPage))).pop();
      await tester.pumpAndSettle();
      expect(find.byType(ToolImageStrip), findsOneWidget);

      // Expanding TurnProcess hides header strip so expanded rows do not duplicate thumbnails.
      await tester.tap(find.textContaining('已完成'));
      await tester.pumpAndSettle();
      expect(find.byType(ToolImageStrip), findsOneWidget); // inner collapsed ToolGroup still shows its strip
      expect(tester.takeException(), isNull);
    });

    testWidgets('ChatList scopes folded TurnProcessRow to its turn and keeps header geometry aligned', (tester) async {
      usePhoneView(tester);
      final now = DateTime(2026, 12, 3);
      final watchedKeys = <(String, String, int)>[];
      final readTool = ToolChatItem(
        seq: 3,
        callId: 'r1',
        name: 'read_image',
        arguments: '{"file_path":"/workspace/shot.png"}',
        status: ToolStatus.succeeded,
      );
      final harness = ChatHarness(
        session: 's1',
        states: {
          's1': ChatState(
            loading: false,
            running: false,
            items: [
              user(1, '看看页面'),
              tool('b1', 'bash', {'command': 'flutter test'}, result: 'ok'),
              readTool,
              assistant(5, '已经验收好了。', rowKey: 'm7.1'),
            ],
            turns: [
              TurnTrace(
                turn: 7,
                startSeq: 1,
                start: now,
                spans: const [],
                endSeq: 6,
                end: now.add(const Duration(seconds: 8)),
                endReason: const TurnEndReason('completed'),
              ),
            ],
          ),
        },
      );

      await tester.pumpWidget(
        testApp(
          const Scaffold(body: ChatList(sessionId: 's1', topInset: 0, bottomInset: 0)),
          overrides: [
            ...harness.overrides,
            turnArtifactThumbnailProvider.overrideWith((ref, key) async {
              watchedKeys.add(key);
              return MemoryImage(portrait);
            }),
          ],
        ),
      );
      await _decodeAllImages(tester);

      expect(find.byType(TurnProcess), findsOneWidget);
      expect(find.byType(ToolImageStrip), findsOneWidget);
      expect(watchedKeys, [('s1', '/workspace/shot.png', 7)]);

      // Geometry check: glyph flush left, chevron flush right, strip sits between text and chevron, row stays 32dp.
      final rowRect = tester.getRect(find.byType(TurnProcess));
      final chevronRect = tester.getRect(
        find.descendant(of: find.byType(TurnProcess), matching: find.byIcon(AppIcons.expand)),
      );
      final stripRect = tester.getRect(find.byType(ToolImageStrip));
      expect(rowRect.height, moreOrLessEquals(32, epsilon: 0.01));
      expect(chevronRect.right, moreOrLessEquals(rowRect.right, epsilon: 0.01));
      expect(stripRect.right, lessThan(chevronRect.left));
      expect(tester.takeException(), isNull);
    });

    testWidgets('ToolGroup with ToolImageStrip preserves StreamRow left/right alignment', (tester) async {
      usePhoneView(tester);
      final tools = [
        tool('b1', 'bash', {'command': 'echo 1'}),
        tool('b2', 'bash', {'command': 'echo 2'}),
        _imageTool('p1', name: 'mcp__phone__screenshot', attachments: [imageAt(0)]),
        _imageTool('p2', name: 'mcp__phone__screenshot', attachments: [imageAt(1)]),
        _imageTool('p3', name: 'mcp__phone__screenshot', attachments: [imageAt(2)]),
        _imageTool('p4', name: 'mcp__phone__screenshot', attachments: [imageAt(3)]),
      ];
      await tester.pumpWidget(
        testApp(
          Scaffold(
            body: MarkdownImageScope(
              sessionId: 's1',
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  key: const ValueKey('col'),
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [ToolGroup(tools: tools, onRespond: (_, _) async {})],
                ),
              ),
            ),
          ),
          overrides: [
            for (var i = 0; i < 4; i++)
              sessionImageProvider(('s1', imageAt(i))).overrideWith((ref) async => png),
          ],
        ),
      );
      await _decodeAllImages(tester);

      final col = tester.getRect(find.byKey(const ValueKey('col')));
      final glyph = tester.getRect(find.byType(ToolGlyph));
      final chevron = tester.getRect(find.byIcon(AppIcons.expand));
      final strip = tester.getRect(find.byType(ToolImageStrip));
      expect(glyph.left, moreOrLessEquals(col.left, epsilon: 0.01));
      expect(chevron.right, moreOrLessEquals(col.right, epsilon: 0.01));
      expect(strip.right, lessThan(chevron.left));
      expect(tester.getSize(find.byType(ToolGroup)).height, moreOrLessEquals(32, epsilon: 0.01));
      expect(tester.takeException(), isNull);
    });

    testWidgets('oversized image placeholder stays tappable and strip exposes independent semantics actions', (
      tester,
    ) async {
      usePhoneView(tester);
      final handle = tester.ensureSemantics();
      try {
        var lazyLoads = 0;
        final large = ImageAttachment(
          attachmentId: 'large-1',
          mediaType: 'image/png',
          bytes: maxThumbnailBytes + 1024,
          name: 'huge-shot.png',
        );
        final tools = [
          tool('b1', 'bash', {'command': 'echo 1'}),
          tool('b2', 'bash', {'command': 'echo 2'}),
          _imageTool('p1', name: 'mcp__phone__screenshot', attachments: [large]),
        ];

        await tester.pumpWidget(
          testApp(
            Scaffold(
              body: MarkdownImageScope(
                sessionId: 's1',
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: ToolGroup(tools: tools, onRespond: (_, _) async {}),
                ),
              ),
            ),
            overrides: [
              sessionImageProvider(('s1', large)).overrideWith((ref) async {
                lazyLoads++;
                return png;
              }),
            ],
          ),
        );
        await tester.pumpAndSettle();

        // Thumbnail skipped due to > maxThumbnailBytes, yet exposed as a labeled semantics button.
        expect(lazyLoads, 0);
        final thumbNode = tester.getSemantics(find.bySemanticsLabel('huge-shot.png'));
        expect(thumbNode.flagsCollection.isImage, isTrue);
        expect(thumbNode.flagsCollection.isButton, isTrue);
        expect(thumbNode.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);

        // Tapping the placeholder still opens the viewer and loads the full image on demand.
        await tester.tap(find.bySemanticsLabel('huge-shot.png'));
        await tester.pumpAndSettle();
        expect(find.byType(ImageViewerPage), findsOneWidget);
        expect(lazyLoads, 1);
        expect(tester.takeException(), isNull);
      } finally {
        handle.dispose();
      }
    });
  });
}
