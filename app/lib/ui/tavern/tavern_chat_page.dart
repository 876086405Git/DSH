// One tavern chat (docs/design/roleplay.md): the current path of the
// tree, the reply as it streams, alternatives under the last reply (‹ 2/5 ›),
// and a long-press menu for the rest. Messages draw with the chat's own
// widgets, or on the whole-page canvas when it is turned on (a trial, 酒馆设置).

import 'dart:async';
import 'dart:convert';

import 'package:dsh_tavern/dsh_tavern.dart';
import 'package:flutter/foundation.dart' show DiagnosticPropertiesBuilder, IntProperty, ValueListenable, listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart' show SchedulerBinding, SchedulerPhase;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../feel/feel.dart';
import '../../l10n/l10n.dart';
import '../../speech/read_aloud.dart';
import '../../speech/voice_cloud.dart';
import '../common/edge_fade.dart';
import '../speech/speech_ui.dart';
import '../../state/connection_state.dart';
import '../../state/provider_keys.dart';
import '../../state/providers_state.dart';
import '../../state/settings_state.dart';
import '../../state/talk_days_state.dart';
import '../../state/voice_model_state.dart';
import '../../state/voice_settings.dart';
import '../../state/voice_state.dart';
import '../../tavern/tavern_app_channel.dart';
import '../../tavern/tavern_backgrounds.dart';
import '../../tavern/tavern_bookmarks.dart';
import '../../tavern/tavern_live2d.dart';
import '../../tavern/tavern_preview.dart';
import '../../tavern/tavern_card_theme.dart';
import '../../tavern/tavern_interact.dart';
import '../../tavern/tavern_islands.dart';
import '../../tavern/tavern_canvas.dart';
import '../../tavern/tavern_canvas_calls.dart';
import '../../tavern/tavern_canvas_host.dart' show tavernHostButtonPrefix;
import '../../tavern/tavern_card_scripts.dart';
import '../../tavern/tavern_channels.dart' show tavernChannelKeysProvider;
import '../../tavern/tavern_script_wire.dart' show tavernScriptKey;
import '../../tavern/tavern_components.dart' show tavernComponentTagsOut;
import '../../tavern/tavern_jump.dart';
import '../../tavern/tavern_markers.dart';
import '../../tavern/tavern_pinned.dart';
import '../../tavern/tavern_provider.dart';
import '../../tavern/tavern_quick_replies.dart';
import '../../tavern/tavern_session_usage.dart';
import '../../tavern/tavern_settings.dart';
import '../../tavern/tavern_tool_turns.dart';
import '../../tavern/tavern_slash.dart';
import '../../tavern/tavern_sprites.dart';
import '../../usage/usage_stats.dart';
import '../bots/bot_chat_kit.dart';
import '../chat/composer.dart';
import '../chat/render/markdown_body.dart';
import '../chat/voice/voice_controller.dart';
import '../chat/widgets/notice_row.dart';
import '../chat/widgets/stream_row.dart';
import '../chat/widgets/thinking_pill.dart';
import '../common/app_sheet.dart';
import '../common/brief_notice.dart';
import '../common/capsule_chip.dart';
import '../common/smooth_size.dart';
import '../common/status_dot.dart';
import '../common/typing_indicator.dart';
import '../companion/companion_stage.dart';
import '../features/feature_kit.dart' show QuietSpinner;
import '../onboarding/api_key_page.dart';
import '../settings/settings_widgets.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import '../wallpaper/wallpaper_backdrop.dart';
import 'tavern_arrive.dart';
import 'tavern_channels_page.dart' show TavernChannelEditPage;
import 'tavern_canvas_view.dart';
import 'tavern_component_view.dart';
import 'tavern_group_page.dart';
import 'tavern_character_page.dart';
import 'tavern_dice_sheet.dart';
import 'tavern_ink.dart';
import 'tavern_island.dart';
import 'tavern_inspector_page.dart';
import 'tavern_interact_view.dart';
import 'tavern_live_display.dart';
import 'tavern_presets_page.dart' show tavernPresetSelectionProvider;
import 'tavern_message_edit_page.dart';
import 'tavern_personas.dart';
import 'tavern_quick_replies_page.dart';
import 'tavern_reading.dart';
import 'tavern_stage_panel.dart';
import 'tavern_vn_view.dart';
import 'tavern_tool_strip.dart';
import 'tavern_transcript.dart';
import 'tavern_widgets.dart';

typedef _CanvasText = ({String source, String html, bool unmarked});

_CanvasText _canvasText(String shown, _CanvasText? previous) {
  if (previous != null && previous.unmarked && previous.source == shown) return previous;
  final source = tavernStripMarkers(shown);
  final unmarked = identical(source, shown);
  if (previous != null && previous.source == source) {
    if (unmarked && !previous.unmarked) return (source: source, html: previous.html, unmarked: true);
    return previous;
  }
  // Stripping a marker can join its neighbours into another marker. Only the
  // untouched input can safely skip stripping when it appears again.
  return (source: source, html: tavernStoryHtml(source), unmarked: unmarked);
}

class TavernChatPage extends ConsumerStatefulWidget {
  const TavernChatPage({super.key, required this.chatId});

  final String chatId;

  static Route<void> route(String chatId) => MaterialPageRoute<void>(builder: (_) => TavernChatPage(chatId: chatId));

  @override
  ConsumerState<TavernChatPage> createState() => _TavernChatPageState();
}

class _TavernChatPageState extends ConsumerState<TavernChatPage> {
  final _input = TextEditingController();
  final _focus = FocusNode();
  final _scrolled = ValueNotifier(0.0);

  /// The HTML page scrolls inside itself: the header is always over the story.
  final _shaded = ValueNotifier(1.0);

  /// Scrolled back into the story, away from the newest lines: the chips over
  /// the box fold away for the reading (back when typing).
  final _readingBack = ValueNotifier(false);

  /// 小说, reading back: the header and the composer step aside for the story,
  /// returning on the way down to the newest lines, near them, or on tap.
  final _immersive = ValueNotifier(false);
  int _vnFollowRequest = 0;

  /// The frame's Scaffold: 舞台 slides in from its right edge.
  final _scaffold = GlobalKey<ScaffoldState>();

  /// Wide enough for 舞台 to stand beside the story instead of sliding in.
  static const _stageBesideFrom = 900.0;
  static const _stageWidth = 340.0;

  /// The character's Live2D model in the visual novel, when she has one; set
  /// once it can't be shown, and the card's picture stands in.
  final _stage = CompanionStageController();
  bool _stageFailed = false;

  /// The page the stage last played, played again when it (re)loads.
  TavernPage? _staged;
  late final Tavern _tavern = ref.read(tavernProvider);

  /// Held from the start: the page stops what it read aloud as it closes,
  /// when it can no longer read providers.
  late final ReadAloudController _readAloud = ref.read(readAloudProvider.notifier);

  /// Stops reading aloud if what is being read is one of the tavern's lines,
  /// and drops a read still waiting for its display text.
  void _quietTavern() {
    _readAsk = null;
    _readAloud.stopWhere((id) => id.startsWith('tavern:'));
  }

  /// The latest start request. A second start, even for the same line, gets its own token.
  ({String id, Object token})? _readAsk;
  StreamSubscription<void>? _changes;
  StreamSubscription<Object?>? _turn;

  /// This chat's group, when it is one: its roster and how it takes turns; and,
  /// while a batch runs, who speaks and who follows.
  StreamSubscription<TavernGroupChat?>? _groupWatch;
  TavernGroupChat? _group;

  /// This chat is a group's: by its own details, or its summary before they
  /// are in (a line sent then still goes to the group).
  bool _groupChat = false;
  TavernGroupProgress? _groupProgress;

  /// The director's three suggestions for now, first in the row over the
  /// composer; none when it has not run, or its last thought is for an earlier
  /// moment.
  StreamSubscription<TavernDirectorSnapshot>? _director;
  List<String> _directed = const [];

  List<TavernMessage>? _messages;

  /// The reply being written: its node, and the text so far. Only the reply
  /// listens to the text: a piece arriving rebuilds it, not the page and every
  /// message on it.
  String? _streamNode;
  final _stream = ValueNotifier<_Streamed>(_nothing);

  /// Whole seconds the model has thought this turn, counting until its reply
  /// starts; null before any thinking. A tick, not a clock, so it can be read
  /// without asking the time.
  final _thinking = ValueNotifier<int?>(null);
  Timer? _thinkingTick;

  void _stopThinking() {
    _thinkingTick?.cancel();
    _thinkingTick = null;
  }

  /// The reply's text through the display regex, as it will show once stored.
  late final _live = TavernLiveDisplay((text) => _tavern.displayText(widget.chatId, nodeId: _streamNode, text: text));

  /// The reply being written as 整页画布 takes it: who says it and its HTML;
  /// null while nothing is being written. Fed only while the canvas shows.
  final _canvasStream = ValueNotifier<(String, String)?>(null);
  bool _canvasOn = false;
  String? _canvasDraftSource;

  /// Each message's HTML on the canvas, by node, with the text it was made
  /// from.
  var _canvasHtml = <String, _CanvasText>{};

  void _pruneCanvasHtml() {
    if (_canvasHtml.isEmpty) return;
    final current = ref.read(tavernDisplayDepthsProvider(widget.chatId));
    _canvasHtml.removeWhere((node, _) => !current.containsKey(node));
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(IntProperty('cached canvas floors', _canvasHtml.length));
  }

  /// [m] as the pages and the canvas show it. A page of display passes comes
  /// in one a frame; each building the whole page (and the canvas's every
  /// message) again would be a page build a frame, so they are taken in
  /// together ([_takeShown]).
  String _shownOf(TavernMessage m) {
    final shown = tavernShownTextProvider((widget.chatId, m.nodeId, m.text));
    final text = shown.select((state) => state.value ?? m.text);
    ref.listen(text, (_, _) => unawaited(_takeShown()));
    return ref.read(text);
  }

  bool _takingShown = false;

  /// Builds the page again for the display passes that came in: once all
  /// those asked for are done, or [_shownBeat] after the first of them,
  /// whichever is sooner.
  Future<void> _takeShown() async {
    if (_takingShown) return;
    _takingShown = true;
    final queue = ref.read(_displayQueueProvider);
    final since = Stopwatch()..start();
    while (!queue.idle && since.elapsed < _shownBeat) {
      await SchedulerBinding.instance.endOfFrame;
    }
    _takingShown = false;
    if (mounted) setState(() {});
  }

  static const _shownBeat = Duration(milliseconds: 200);

  /// A card's script on the canvas asking the engine (dsh.call): in this
  /// chat's own script context, opened on its first call.
  TavernCanvasCalls? _calls;
  String? _canvasCharacter;
  TavernCanvasCalls get _canvasCalls => _calls ??= TavernCanvasCalls(
    _tavern.scripts,
    chatId: widget.chatId,
    characterId: () => _canvasCharacter,
    pages: ref.read(tavernScriptPagesProvider),
    avatar: (id) async => tavernImageDataUrl((await _tavern.character(id))?.avatarPath),
    interact: _interact,
  );

  /// Whether this page has looked at the card for MVU.
  bool _mvuAsked = false;

  /// MVU being turned on for this chat; a reply starts after it, so its
  /// variables are counted from the first.
  Future<void>? _mvuOn;
  bool _mvuSettled = false;
  bool _waitingMvuReply = false;

  // The turn's draft until send hands it to the engine.
  String? _waitingMvuDraft;

  Stream<TavernEvent> _afterMvu(Stream<TavernEvent> Function() start) {
    final on = _mvuOn;
    return on == null ? start() : Stream.fromFuture(on.catchError((_) {})).asyncExpand((_) => start());
  }

  Stream<TavernEvent> _sendAfterMvu(String text) {
    Stream<TavernEvent> send() {
      _waitingMvuDraft = null;
      _countMessage(said: text.trim().isNotEmpty);
      return _tavern.send(widget.chatId, text);
    }

    final on = _mvuOn;
    if (on == null) return send();
    _waitingMvuDraft = text;
    return Stream.fromFuture(on.catchError((_) {})).asyncExpand((_) => send());
  }

  /// Turns the engine's MVU on for this chat, once: the card's [initvar]
  /// read in, and its replies' variable updates kept from then on.
  Future<void> _turnOnMvu() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final key = '$tavernMvuOnKey${widget.chatId}';
      if (prefs.getBool(key) ?? false) return;
      final reply = await _canvasCalls.handle({
        'id': 0,
        'method': 'setMvuEnabled',
        'params': {'enabled': true},
      });
      if (reply['ok'] == true) await prefs.setBool(key, true);
    } finally {
      _mvuSettled = true;
    }
  }

  /// A card script's request to the person, shown here: a dialog, a notice,
  /// or words put in the composer (/setinput).
  Future<TavernInteractAnswer> _interact(
    TavernInteractKind kind,
    Map<String, Object?> fields, {
    required Future<void> withdraw,
  }) async {
    if (!mounted) return const TavernInteractAnswer(TavernInteractStatus.cancelled);
    return showTavernInteract(
      context,
      kind,
      fields,
      withdraw: withdraw,
      onSetInput: (text) {
        _input.value = TextEditingValue(
          text: text,
          selection: TextSelection.collapsed(offset: text.length),
        );
      },
    );
  }

  /// The chat's character (or a group's title), and the names of all.
  String _canvasSpeaker = '';
  Map<String, String> _canvasNames = const {};

  void _feedCanvas() {
    final text = _live.shown;
    if (!_canvasOn || !_running || _drafting || text.isEmpty) {
      _canvasDraftSource = null;
      _canvasStream.value = null;
      return;
    }
    // A page rebuild and a stream beat can see the same displayed reply.
    // Its author may still change independently in a group.
    final speaker = _canvasNames[_group == null ? null : _groupProgress?.speakerCharacterId] ?? _canvasSpeaker;
    final previous = _canvasStream.value;
    final html = previous != null && text == _canvasDraftSource
        ? previous.$2
        : tavernStoryHtml(tavernComponentTagsOut(tavernStripMarkers(text)), streaming: true);
    _canvasDraftSource = text;
    _canvasStream.value = (speaker, html);
  }

  /// The reply as it grows, fed to the canvas at most once every
  /// [_EveryBeat.beat] (the last piece always): it is made into HTML whole
  /// each time, not for every piece that arrives.
  Timer? _canvasBeat;
  bool _canvasMissed = false;
  final _texture = StreamTexture();

  /// 声音与触感: the reply's beats as they show, felt while this page is in front; a new
  /// paragraph a little firmer than the words.
  void _feelBeat() {
    // Cleared for the next reply: its first piece is a first piece again, unfelt.
    if (_live.text.isEmpty) return _texture.reset();
    final beat = _texture.next(_live.shown);
    if (beat != null && (ModalRoute.isCurrentOf(context) ?? true)) Feel.stream(beat);
  }

  void _feedCanvasOnBeat() {
    if (!_canvasOn) return;
    if (_canvasBeat != null) {
      _canvasMissed = true;
      return;
    }
    _feedCanvas();
    _canvasBeat = Timer(_EveryBeat.beat, () {
      _canvasBeat = null;
      if (_canvasMissed && mounted) {
        _canvasMissed = false;
        _feedCanvasOnBeat();
      }
    });
  }

  String? _error;

  /// [_error] is how a reply ended, not a failure: said without alarm.
  bool _calm = false;

  /// The error's button: 「重试」 when trying again can help, 「设置」 when
  /// the key is missing or refused.
  ({String label, VoidCallback onPressed})? _action;

  bool get _running => _turn != null && !_rejoining;

  /// A script's non-silent 酒馆助手 generation is running (in any page).
  bool _helperBusy = false;
  StreamSubscription<TavernHelperGenerationControlState>? _helperWatch;

  /// Listening for a reply from before this page opened, none seen yet: not
  /// running until one shows.
  bool _rejoining = false;

  /// The running turn writes into the box (帮我写), not the story.
  bool _drafting = false;

  /// Dictation into the box (§6), the main chat's: the system's recognizer,
  /// or the engine's voice model where the on-device host has it.
  late final VoiceInputController _voice;
  late final VoiceInputActiveController _voiceFlag;

  /// The host's connection, only if the app already has one: a chat page
  /// never starts connecting just to offer dictation.
  HostConnection? get _connection =>
      mounted && ref.exists(activeConnectionProvider) ? ref.read(activeConnectionProvider).value : null;

  void _reportVoice() => _voiceFlag.set(_voice.active);

  @override
  void initState() {
    super.initState();
    _readAloud; // Bound now: dispose can't read providers.
    _changes = _tavern.pathChanges(widget.chatId).listen((_) {
      _pathRevision++;
      unawaited(_reload());
    });
    // A script's 酒馆助手 generation that is not silent holds the composer,
    // as ST's send button is held.
    if (_tavern.scripts case final TavernHelperGenerationControl helper) {
      _helperWatch = helper.watchHelperGenerations().listen((state) {
        if (mounted && state.blocksMainGeneration != _helperBusy) {
          setState(() => _helperBusy = state.blocksMainGeneration);
        }
      });
    }
    _director = _tavern.watchDirector(widget.chatId).listen(
      (view) {
        final run = view.latestSuccess;
        final next = [
          if (run != null && !view.stale)
            for (final suggestion in run.suggestions)
              if (suggestion['text'] case final String text when text.trim().isNotEmpty) text.trim(),
        ];
        if (!listEquals(next, _directed)) setState(() => _directed = next);
      },
      // The row goes on without them.
      onError: (Object _) {},
    );
    unawaited(_reload());
    _groupWatch = _tavern
        .watchGroupChat(widget.chatId)
        .listen((group) => mounted ? setState(() => _group = group) : null, onError: (Object _) {});
    unawaited(_rejoin());
    _voice = VoiceInputController(
      input: _input,
      bridge: ref.read(voiceBridgeProvider),
      allowRemote: (client) => mounted && ref.read(voiceSettingsProvider.notifier).allowsRemote(client),
      mode: () => ref.read(voiceSettingsProvider.notifier).ready(),
      cloud: (mode) => ref.read(voiceCloudProvider)(mode),
      cloudLikely: () => ref.read(voiceCloudLikelyProvider)(),
      // The voice model lives in the on-device engine: it counts for that host only.
      modelReady: () =>
          (_connection?.isLocal ?? false) && ref.read(voiceModelProvider).status == VoiceModelStatus.ready,
      client: () => _connection?.client,
    );
    _voiceFlag = ref.read(voiceInputActiveProvider.notifier);
    _voice.addListener(_reportVoice);
    _live.addListener(_feedCanvasOnBeat);
    _live.addListener(_feelBeat);
    _watchAppChannel();
  }

  /// The on-device engine's providers, followed while this tavern has no model.
  ProviderSubscription<AsyncValue<ProvidersSnapshot?>>? _appProviders;
  ProvidersSnapshot? _appSnapshot;
  final _appWatch = <ProviderSubscription<Object?>>[];
  bool _adopting = false;
  bool _adoptAgain = false;

  /// DeepSeek's own channel and no key there: a third-party model the app already talks to takes
  /// over (as 添加渠道 › 从 App 复制 would), so it is not set up twice. Followed for as long as the
  /// page is open: the engine may connect, the settings read back or the channel change later.
  void _watchAppChannel() {
    if (_tavern is TavernPreview) return;
    void check() => unawaited(_takeAppChannel());
    _appWatch.addAll([
      ref.listenManual(tavernNeedsKeyProvider, (_, _) => check()),
      ref.listenManual(tavernSettingsProvider.select((s) => s.loaded), (_, _) => check()),
      ref.listenManual(settingsProvider.select((s) => s.loaded), (_, _) => check()),
    ]);
    check();
  }

  /// No model at all: both settings read back (before that an empty channel list and no key only
  /// mean "not loaded yet"), DeepSeek's own channel, and no key for it.
  bool get _noModel =>
      ref.read(tavernSettingsProvider).loaded && ref.read(settingsProvider).loaded && ref.read(tavernNeedsKeyProvider);

  Future<void> _takeAppChannel() async {
    if (!mounted) return;
    // Without a connection there are no providers to read (and none is started from here).
    if (!_noModel || !ref.exists(activeConnectionProvider)) {
      _appProviders?.close();
      _appProviders = null;
      _appSnapshot = null;
      return;
    }
    if (_appProviders == null) {
      _appProviders = ref.listenManual(customProvidersProvider, (_, next) {
        _appSnapshot = next.value;
        unawaited(_takeAppChannel());
      });
      _appSnapshot = _appProviders!.read().value;
    }
    final snapshot = _appSnapshot;
    // Only the phone's own engine: its providers' keys are the ones the phone keeps, by id. A
    // remote host's provider of the same id may point somewhere else entirely.
    if (snapshot == null || !snapshot.local || snapshot.providers.isEmpty) return;
    if (_adopting) {
      _adoptAgain = true;
      return;
    }
    _adopting = true;
    try {
      final keys = await ref.read(providerKeyVaultProvider).readAll();
      if (!mounted || !_noModel || !identical(snapshot, _appSnapshot)) {
        _adoptAgain = true;
        return;
      }
      final stored = ref.read(tavernChannelKeysProvider);
      final name = await adoptTavernAppChannel(
        ref.read(tavernSettingsProvider.notifier),
        ref.read(tavernSettingsProvider),
        snapshot.providers,
        keys,
        storedKey: stored.read,
      );
      if (name == null || !mounted) return;
      showBriefNotice(context, context.l10n.tavernChannelFromApp(name));
    } on Object {
      // The banner over the box still offers to set one up.
    } finally {
      _adopting = false;
      if (_adoptAgain && mounted) {
        _adoptAgain = false;
        unawaited(_takeAppChannel());
      }
    }
  }

  /// No model to answer with yet: DeepSeek's own key, or a channel of one's own (the app's
  /// providers are offered there too). Either one does.
  Future<void> _openModelSetup() async {
    final l10n = context.l10n;
    final route = await showAppSheet<Route<void>>(
      context,
      builder: (sheet) => SafeArea(
        top: false,
        child: SheetGroup(
          margin: _sheetMargin,
          children: [
            SettingsTile(
              key: const ValueKey('tavern-setup-deepseek'),
              icon: AppIcons.apiKey,
              tinted: false,
              title: l10n.tavernSetupDeepSeek,
              onTap: () =>
                  Navigator.of(sheet).pop(MaterialPageRoute<void>(builder: (_) => const ApiKeyPage(onboarding: false))),
            ),
            SettingsTile(
              key: const ValueKey('tavern-setup-channel'),
              icon: AppIcons.add,
              tinted: false,
              title: l10n.tavernChannelAdd,
              subtitle: l10n.tavernSetupChannelNote,
              onTap: () => Navigator.of(sheet).pop(TavernChannelEditPage.route(null)),
            ),
          ],
        ),
      ),
    );
    if (route == null || !mounted) return;
    await Navigator.of(context).push(route);
  }

  @override
  void dispose() {
    _appProviders?.close();
    for (final watch in _appWatch) {
      watch.close();
    }
    unawaited(_changes?.cancel());
    unawaited(_helperWatch?.cancel());
    unawaited(_director?.cancel());
    unawaited(_groupWatch?.cancel());
    // A reply goes on without the page and is picked up when it opens again;
    // a line being written into this page's box has nowhere to go.
    if (_running && _drafting) _tavern.stop(widget.chatId);
    // Its lines are not read on after the story is left (providers change after the tree settles).
    final readAloud = _readAloud;
    scheduleMicrotask(() => readAloud.stopWhere((id) => id.startsWith('tavern:')));
    unawaited(_turn?.cancel());
    _stream.dispose();
    _live.removeListener(_feedCanvasOnBeat);
    _live.removeListener(_feelBeat);
    _canvasBeat?.cancel();
    _live.dispose();
    _canvasDraftSource = null;
    _canvasStream.value = null;
    _canvasStream.dispose();
    unawaited(_calls?.close());
    _stopThinking();
    _thinking.dispose();
    _voice.removeListener(_reportVoice);
    _voice.dispose();
    // The page is gone, and its dictation with it.
    final flag = _voiceFlag;
    scheduleMicrotask(() => flag.set(false));
    _input.dispose();
    _focus.dispose();
    _scrolled.dispose();
    _shaded.dispose();
    _readingBack.dispose();
    _transcript.dispose();
    _immersive.dispose();
    super.dispose();
  }

  /// Messages per page when scrolling back.
  static const _page = 60;

  /// How many of the latest messages are loaded; grows a page at a time as
  /// you scroll back, and every reload keeps it.
  int _window = _page;

  /// A full window came back: there may be older ones.
  bool _hasOlder = false;
  bool _loadingOlder = false;
  int _pathRevision = 0;
  int _shownPath = -1;

  /// [whole]: read the whole window even while a reply is written (an edit
  /// further back than the newest page).
  Future<void> _reload({bool whole = false}) async {
    final window = _window;
    final revision = _pathRevision;
    // While a reply is written (kept every half second), the newest page
    // tells whether anything besides it changed: the whole window, hundreds
    // of messages once scrolled back, is not read again twice a second. What
    // changed further back is read when the reply is done.
    final loaded = _messages;
    if (!whole && _running && loaded != null && loaded.length > _page && (loaded.length >= window || !_hasOlder)) {
      final newest = await _tavern.path(widget.chatId, limit: _page);
      if (!mounted) return;
      if (_sameBesides(loaded.sublist(loaded.length - _page), newest, _streamNode)) return;
    }
    // One extra row distinguishes a complete window from an exact multiple of a page.
    final path = await _tavern.path(widget.chatId, limit: window + 1);
    if (!mounted || window != _window || revision != _pathRevision) return;
    final hasOlder = path.length > window;
    final messages = hasOlder ? path.sublist(path.length - window) : path;
    // The engine keeps the reply being written every half second; that one
    // is drawn from the stream, so the rest staying as they were is nothing
    // to draw again.
    if (_running && _sameBesides(_messages, messages, _streamNode) && hasOlder == _hasOlder) return;
    ref.read(tavernDisplayDepthsProvider(widget.chatId).notifier).update(messages);
    if (!_canvasOn) _pruneCanvasHtml();
    setState(() {
      _messages = messages;
      _shownPath = revision;
      _hasOlder = hasOlder;
    });
    unawaited(_readPinned());
  }

  static bool _sameBesides(List<TavernMessage>? old, List<TavernMessage> next, String? streaming) {
    if (old == null || old.length != next.length) return false;
    for (var i = 0; i < old.length; i++) {
      final (a, b) = (old[i], next[i]);
      if (a.nodeId != b.nodeId) return false;
      if (a.nodeId == streaming) continue;
      if (a.speaker != b.speaker ||
          a.role != b.role ||
          a.text != b.text ||
          a.reasoning != b.reasoning ||
          a.hidden != b.hidden ||
          a.siblingIndex != b.siblingIndex ||
          a.siblingCount != b.siblingCount) {
        return false;
      }
    }
    return true;
  }

  /// The transcript's rows (by key) as last built, in order; null before the
  /// story first showed. A row not among them that turns up at the newest
  /// end has arrived and fades in, once; what was there on opening, and
  /// older pages loaded on the way back, just are.
  List<String>? _lastRows;

  /// More new rows at once than a line and its reply (and a chapter's start)
  /// is not an arrival but another branch: it shows at once.
  static const _arrivalMost = 3;

  /// A reply is being continued and its turn has not said which yet: the
  /// pending row standing in for it is no arrival.
  bool _continuing = false;

  /// The reply this page's turn wrote: it was on screen as it was written, so
  /// its stored row goes on from that, however many builds came between.
  String? _streamed;

  /// The rows arriving in this build of [keys]: true for one that took
  /// another message's place (an alternative switched to), which only fades; false
  /// for a new one, which also rises. A row that goes on with what was
  /// already on screen (the reply being written, then written) is not
  /// among them.
  Map<String, bool> _arrivals(List<String> keys) {
    final last = _lastRows;
    _lastRows = keys;
    final streamed = _streamed;
    // Its stored row is drawn: from here on it is a reply like any other.
    if (streamed != null && keys.contains(streamed)) _streamed = null;
    // Only an unseen suffix can arrive. With the same last row there is
    // no suffix to check, even if older rows changed during this build.
    if (last == null || keys.isEmpty || (last.isNotEmpty && last.last == keys.last)) return const {};
    final before = last.toSet();
    var start = keys.length;
    while (start > 0 && !before.contains(keys[start - 1])) {
      start--;
    }
    if (start == keys.length || keys.length - start > _arrivalMost) return const {};
    final now = keys.toSet();
    return {
      for (var i = start; i < keys.length; i++)
        // A reply being written goes on from the pending row, or from itself
        // when it is continued; a written reply goes on from its stream row.
        if (!(keys[i] == 'stream-pending' && _continuing) &&
            !(keys[i].startsWith('stream-')
                ? before.contains('stream-pending') || before.contains(keys[i].substring('stream-'.length))
                : before.contains('stream-${keys[i]}') || keys[i] == streamed))
          keys[i]: i < last.length && !last[i].startsWith('stream-') && !now.contains(last[i]),
    };
  }

  /// The state the card pins, for the header's line; none when it pins nothing
  /// or the state cannot be read.
  String? _pinned;

  Future<void> _readPinned() async {
    String? line;
    try {
      line = tavernPinnedLine(await _tavern.readState(widget.chatId));
    } on Object {
      line = null;
    }
    if (mounted && line != _pinned) setState(() => _pinned = line);
  }

  /// The transcript's scroll (newest at 0: it runs reversed).
  final _transcript = ScrollController();

  /// The message being gone to (a search hit), marked a moment once there.
  String? _jumpTarget;
  final _jumpKey = GlobalKey();

  /// Goes to [nodeId] in the story, already on the current path: loads back
  /// a page at a time until it is in the transcript, then scrolls back until
  /// it is built and brings it to the middle. Gives up quietly after a while.
  Future<void> _jumpTo(String nodeId) async {
    ref.read(tavernJumpProvider(widget.chatId).notifier).done();
    bool loaded() => _messages?.any((m) => m.nodeId == nodeId) ?? false;
    // Its branch was just switched to: read the path again, then page back.
    await _reload();
    for (var i = 0; i < 40 && mounted && !loaded() && _hasOlder; i++) {
      _window += _page;
      await _reload();
    }
    if (!mounted || !loaded()) return;
    setState(() => _jumpTarget = nodeId);
    for (var i = 0; i < 60; i++) {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      if (_jumpKey.currentContext case final row? when row.mounted) {
        await Scrollable.ensureVisible(row, alignment: 0.5, duration: const Duration(milliseconds: 280));
        break;
      }
      if (!_transcript.hasClients) continue;
      final position = _transcript.position;
      if (position.pixels >= position.maxScrollExtent) {
        // At the top of what is loaded: the row is built by now or never.
        if (i > 2) break;
        continue;
      }
      _transcript.jumpTo((position.pixels + position.viewportDimension * 0.8).clamp(0, position.maxScrollExtent));
    }
    // The mark fades after a moment.
    await Future<void>.delayed(const Duration(milliseconds: 1600));
    if (mounted && _jumpTarget == nodeId) setState(() => _jumpTarget = null);
  }

  /// Near the oldest loaded message: load another page before it.
  Future<void> _loadOlder() async {
    final shown = _messages;
    if (!_hasOlder || _loadingOlder || shown == null || shown.isEmpty) return;
    final window = _window;
    var expanded = false;
    setState(() => _loadingOlder = true);
    try {
      List<TavernMessage>? earlier;
      try {
        earlier = await _tavern.path(widget.chatId, beforeNodeId: shown.first.nodeId, limit: _page + 1);
      } on StateError {
        // A branch change can remove the cursor while this request is in flight.
      }
      if (!mounted || _window != window) return;
      _window = window + _page;
      expanded = true;
      if (earlier == null || _shownPath != _pathRevision || !identical(shown, _messages)) {
        await _reload(whole: true);
        return;
      }
      final extra = earlier.length > _page;
      final page = extra ? earlier.sublist(earlier.length - _page) : earlier;
      setState(() {
        _messages = [...page, ...shown];
        _hasOlder = extra;
      });
    } catch (_) {
      if (expanded && _window == window + _page) _window = window;
      if (mounted) ScaffoldMessenger.maybeOf(context)?.showBriefNotice(context.l10n.stateChatEarlierHistoryFailed);
    } finally {
      if (mounted) setState(() => _loadingOlder = false);
    }
  }

  void _run(Stream<TavernEvent> Function() start, {String? draft, bool rejoin = false, bool continuing = false}) {
    // A rejoin still listening for nothing must not end this turn when it closes.
    unawaited(_turn?.cancel());
    _waitingMvuDraft = null;
    _waitingMvuReply = false;
    _immersive.value = false;
    _rejoining = rejoin;
    _continuing = continuing;
    if (!rejoin) {
      setState(() {
        _vnFollowRequest++;
        _error = null;
        _action = null;
        _streamNode = null;
      });
    }
    _stream.value = _nothing;
    _live.reset();
    _stopThinking();
    _thinking.value = null;
    _turn = start().listen(
      (event) {
        if (!mounted) return;
        switch (event) {
          // A rejoined turn (resumeTurn) opens with what it has so far; this
          // page's own turns start with TavernTurnStarted.
          case TavernTurnSnapshot(generationType: 'impersonate'):
            // Someone else's box: not this page's to show.
            unawaited(_turn?.cancel());
            setState(() {
              _turn = null;
              _rejoining = false;
            });
          case TavernTurnSnapshot(:final message, :final startedAt):
            setState(() {
              _rejoining = false;
              _streamNode = message?.nodeId;
            });
            if (message != null) {
              _stream.value = (text: message.text, reasoning: message.reasoning ?? '');
              _live.text = message.text;
              // Still thinking: the count goes on from when the turn began.
              if (message.text.isEmpty && (message.reasoning ?? '').isNotEmpty) {
                _thinking.value = DateTime.now().difference(startedAt).inSeconds;
                _thinkingTick = Timer.periodic(
                  const Duration(seconds: 1),
                  (_) => _thinking.value = _thinking.value! + 1,
                );
              }
            }
          // A tool the model used was taken up: read what it did.
          case TavernToolActivity():
            _refreshTools();
          case TavernTurnStarted(:final message):
            _continuing = false;
            _streamed = message.nodeId;
            setState(() => _streamNode = message.nodeId);
            // Continuing a reply: it starts from what the reply already says.
            _stream.value = (text: message.text, reasoning: message.reasoning ?? '');
            _live.text = message.text;
            unawaited(_reload());
          case TavernTextDelta(:final nodeId, :final text):
            _adopt(nodeId);
            _stream.value = (text: _stream.value.text + text, reasoning: _stream.value.reasoning);
            _live.text = _stream.value.text;
            // The reply has begun: the thinking took what the count says.
            _stopThinking();
          case TavernReasoningDelta(:final nodeId, :final text):
            _adopt(nodeId);
            _stream.value = (text: _stream.value.text, reasoning: _stream.value.reasoning + text);
            if (_thinking.value == null && _stream.value.text.isEmpty) {
              _thinking.value = 0;
              _thinkingTick = Timer.periodic(const Duration(seconds: 1), (_) => _thinking.value = _thinking.value! + 1);
            }
          case TavernTurnDone(:final message, :final finishReason):
            _keepReply(message);
            _countTokens(message);
            // Cut short by the reply limit, or by the provider's filter: say
            // so over the composer, with the way on.
            final l10n = context.l10n;
            switch (finishReason) {
              case 'length':
                _finish(
                  error: l10n.tavernCutShort,
                  calm: true,
                  action: (
                    label: l10n.tavernContinueReply,
                    onPressed: () => _runReply(message.nodeId, continuing: true),
                  ),
                );
              case 'content_filter':
                _finish(
                  error: l10n.tavernFiltered,
                  calm: true,
                  action: (
                    label: l10n.tavernRegenerate,
                    onPressed: () => _runReply(message.nodeId),
                  ),
                );
              default:
                if (_overCost(message) case final over?) {
                  _finish(error: over.error, calm: true, action: over.action);
                } else {
                  _finish();
                }
            }
          case TavernTurnFailed(:final kind, :final detail, :final partial, :final toolFailureCode):
            _keepReply(partial);
            if (partial == null && draft != null && _input.text.isEmpty) _input.text = draft;
            if (kind == TavernFailure.cancelled) return _finish();
            final l10n = context.l10n;
            _finish(
              error: _failureText(kind, detail, toolFailureCode),
              action: switch (kind) {
                // Trying again cannot help until the key is there.
                TavernFailure.noKey => (label: l10n.commonSettings, onPressed: _openMissingKey),
                TavernFailure.badKey => (label: l10n.commonSettings, onPressed: _openKeySettings),
                // Nothing stored: the line is back in the composer, send it
                // again. Half a reply: write that reply again.
                _ => (
                  label: l10n.commonRetry,
                  onPressed: switch (partial) {
                    null when draft != null => _send,
                    final p? => () => _runReply(p.nodeId),
                    null => () => _run(start, continuing: continuing),
                  },
                ),
              },
            );
        }
      },
      onDone: () {
        if (!mounted || _turn == null) return;
        if (_rejoining) {
          // Nothing was running.
          setState(() {
            _turn = null;
            _rejoining = false;
          });
        } else {
          _finish();
        }
      },
    );
  }

  /// A reply or group batch left running when the page was last closed: picked
  /// up as it is now.
  Future<void> _rejoin() async {
    TavernGroupChat? group;
    try {
      group = await _tavern.groupChat(widget.chatId);
    } on Object {
      group = null;
    }
    if (!mounted || _turn != null) return;
    if (group != null) {
      setState(() => _group = group);
      _runGroup(() => _tavern.resumeGroupTurn(widget.chatId), rejoin: true);
    } else {
      _run(() => _tavern.resumeTurn(widget.chatId), rejoin: true);
    }
  }

  /// A group's batch: the outer events say who speaks and who follows; each
  /// member's own turn streams as a reply does, one after the other; the batch
  /// ends once, at its Finished.
  void _runGroup(Stream<TavernGroupEvent> Function() start, {String? draft, bool rejoin = false}) {
    unawaited(_turn?.cancel());
    _immersive.value = false;
    _rejoining = rejoin;
    if (!rejoin) {
      setState(() {
        _vnFollowRequest++;
        _error = null;
        _action = null;
        _streamNode = null;
        _groupProgress = null;
      });
    }
    _stream.value = _nothing;
    _live.reset();
    _stopThinking();
    _thinking.value = null;
    // The round's costliest reply: what 单回合费用提醒 speaks of once it ends.
    TavernMessage? costliest;
    var most = 0.0;
    void member(TavernEvent event) {
      switch (event) {
        case TavernTurnStarted(:final message):
          _stream.value = _nothing;
          _live.reset();
          _stopThinking();
          _thinking.value = null;
          setState(() => _streamNode = message.nodeId);
          unawaited(_reload());
        case TavernTextDelta(:final nodeId, :final text):
          _adopt(nodeId);
          _stream.value = (text: _stream.value.text + text, reasoning: _stream.value.reasoning);
          _live.text = _stream.value.text;
          _stopThinking();
        case TavernReasoningDelta(:final nodeId, :final text):
          _adopt(nodeId);
          _stream.value = (text: _stream.value.text, reasoning: _stream.value.reasoning + text);
          if (_thinking.value == null && _stream.value.text.isEmpty) {
            _thinking.value = 0;
            _thinkingTick = Timer.periodic(const Duration(seconds: 1), (_) => _thinking.value = _thinking.value! + 1);
          }
        case TavernTurnDone(:final message):
          _keepReply(message);
          _countTokens(message);
          if (_replyCost(message) case final cost? when cost > most) {
            costliest = message;
            most = cost;
          }
          // This one has said it; the next follows.
          _stream.value = _nothing;
          _live.reset();
          _stopThinking();
          setState(() => _streamNode = null);
          unawaited(_reload());
        case TavernToolActivity():
          _refreshTools();
        case TavernTurnFailed(:final partial):
          _keepReply(partial);
        default:
          break;
      }
    }

    _turn = start().listen(
      (event) {
        if (!mounted) return;
        switch (event) {
          case TavernGroupStarted(:final progress) || TavernGroupProgressChanged(:final progress):
            setState(() {
              _rejoining = false;
              _groupProgress = progress;
            });
          case TavernGroupSnapshot(:final progress, :final message):
            setState(() {
              _rejoining = false;
              _groupProgress = progress;
              _streamNode = message?.nodeId;
            });
            if (message != null) {
              _stream.value = (text: message.text, reasoning: message.reasoning ?? '');
              _live.text = message.text;
            }
          case TavernGroupMemberEvent(:final progress, :final event):
            _groupProgress = progress;
            member(event);
          case TavernGroupFinished(:final reason, :final failure, :final detail, :final progress, :final code):
            setState(() => _groupProgress = null);
            final l10n = context.l10n;
            switch (reason) {
              case TavernGroupEndReason.completed || TavernGroupEndReason.cancelled:
                final over = switch (costliest) {
                  final reply? => _overCost(reply),
                  null => null,
                };
                if (over != null) {
                  _finish(error: over.error, calm: true, action: over.action);
                } else {
                  _finish();
                }
              case TavernGroupEndReason.noSpeakers:
                _finish(error: l10n.tavernGroupNoSpeakers, calm: true);
              case TavernGroupEndReason.failed:
                // Your line was not kept: back in the box.
                final kept = progress?.userNodeId != null;
                if (!kept && draft != null && _input.text.isEmpty) _input.text = draft;
                final kind = failure ?? TavernFailure.server;
                _finish(
                  error: _failureText(kind, detail, code),
                  action: switch (kind) {
                    TavernFailure.noKey => (label: l10n.commonSettings, onPressed: _openMissingKey),
                    TavernFailure.badKey => (label: l10n.commonSettings, onPressed: _openKeySettings),
                    // Kept: the group goes on from it. Not kept: send it again.
                    _ => (
                      label: l10n.commonRetry,
                      onPressed: kept || draft == null
                          ? () => _runGroup(() => _tavern.sendGroup(widget.chatId, ''))
                          : _send,
                    ),
                  },
                );
            }
        }
      },
      onDone: () {
        if (!mounted || _turn == null) return;
        if (_rejoining) {
          setState(() {
            _turn = null;
            _rejoining = false;
          });
        } else {
          _finish();
        }
      },
    );
  }

  /// 点名 (a group): [characterId] replies next, to what is in the box or to
  /// nothing; muted or not.
  void _speak(String characterId) {
    if (_running) return;
    if (_tavern is! TavernPreview && ref.read(tavernNeedsKeyProvider)) {
      unawaited(_openModelSetup());
      return;
    }
    Feel.tick();
    final text = _input.text;
    _input.clear();
    _countMessage(said: text.trim().isNotEmpty);
    _runGroup(() => _tavern.sendGroup(widget.chatId, text, speakerCharacterId: characterId), draft: text);
  }

  /// One more message the person sent here: in the anonymous usage statistics
  /// (lib/usage/usage_stats.dart), and in today's square of 过去一年的对话 when
  /// they [said] something. Not in the preview.
  void _countMessage({required bool said}) {
    if (_tavern is TavernPreview) return;
    ref.read(usageStatsProvider.notifier).count(UsageCount.tavern);
    if (said) ref.read(talkDaysProvider.notifier).count();
  }

  /// The tokens [message]'s provider reported, when it did; never estimated.
  void _countTokens(TavernMessage message) {
    if (_tavern is TavernPreview || !mounted) return;
    if (message.reportedUsage case final usage?) {
      ref.read(usageStatsProvider.notifier).tokens(usage.promptTokens, usage.completionTokens);
    }
  }

  /// 小说: into the story by the reader's own hand hides the header and the
  /// box; back toward the newest lines, or near them, shows them again. Not
  /// while a reply is written or something is being typed.
  void _immerse(ScrollNotification n) {
    if (n.metrics.pixels <= 240 || _running || _focus.hasFocus) {
      _immersive.value = false;
    } else if (n is ScrollUpdateNotification && n.dragDetails != null) {
      // The list runs newest first: scrolling into the story adds pixels.
      final delta = n.scrollDelta ?? 0;
      if (delta > 4) _immersive.value = true;
      if (delta < -4) _immersive.value = false;
    }
  }

  /// 视觉小说: paging back through older pages hides the header and the box,
  /// as reading back does in 小说; the newest page shows them again. Not
  /// while a reply is written or something is being typed.
  void _vnReadingBack(bool back) {
    _immersive.value = back && !_running && !_focus.hasFocus;
  }

  /// [reply], when what it cost (at DeepSeek's list prices) is over 酒馆设置's
  /// 单回合费用提醒: what to say over the composer, and 看看发了什么 to see what went
  /// into that turn. Null when it is off, under the line, or not priced.
  ({String error, ({String label, VoidCallback onPressed}) action})? _overCost(TavernMessage reply) {
    final line = ref.read(tavernSettingsProvider).costAlert;
    final cost = _replyCost(reply);
    if (line <= 0 || cost == null || cost <= line) return null;
    final l10n = context.l10n;
    return (
      error: l10n.tavernCostAlertNotice(tavernCostLabel(l10n, cost), 'US\$${line.toStringAsFixed(2)}'),
      action: (
        label: l10n.tavernInspectMenu,
        onPressed: () =>
            unawaited(Navigator.of(context).push(TavernInspectorPage.route(widget.chatId, nodeId: reply.nodeId))),
      ),
    );
  }

  /// What [reply] cost at DeepSeek's list prices; null when not priced.
  static double? _replyCost(TavernMessage reply) {
    final usage = reply.reportedUsage;
    final price = tavernModelPrice(usage?.model);
    return usage == null || price == null ? null : tavernReplyCost(usage, price, reply.at);
  }

  /// The reply's node, once known: the page places the reply by it.
  void _adopt(String nodeId) {
    _streamed = nodeId;
    if (_streamNode == null) setState(() => _streamNode = nodeId);
  }

  /// What the chat's turns did with tools (the dice, what to remember), read
  /// again: a turn ended, a tool was taken up, a decision was made.
  void _refreshTools() => ref.invalidate(tavernChatToolTurnsProvider(widget.chatId));

  /// 记住 / 不用 on what a reply proposed to remember: as the proposal is
  /// now (its version, its context), under a new decision id, kept before it
  /// is sent.
  Future<void> _decide(TavernMemoryProposalSnapshot proposal, TavernMemoryDecision decision) async {
    if (proposal.workflow != 'pending_confirmation' || !proposal.eligible) return;
    // A second tap while the first is out would replace the kept decision.
    if (!_deciding.add(proposal.proposalId)) return;
    try {
      final intent = TavernMemoryIntent.of(proposal, decision, tavernNewId());
      await tavernKeepMemoryIntent(intent);
      // Left the page meanwhile: the kept decision is offered again (重试).
      if (!mounted) return;
      await _submitDecision(intent);
    } finally {
      _deciding.remove(proposal.proposalId);
    }
  }

  /// Proposals whose decision is being kept and sent.
  final _deciding = <String>{};

  /// Sends [intent] (again, unchanged, for 重试). Its record is what it is:
  /// not applied says why. Kept only while it may yet go through (the engine
  /// could not save or read back); a conflict or refusal lets it go.
  Future<void> _submitDecision(TavernMemoryIntent intent) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final l10n = context.l10n;
    try {
      final receipt = await intent.submit(_tavern);
      await tavernForgetMemoryIntent(intent.proposalId);
      if (receipt.record.outcome == 'not_applied') {
        messenger?.showBriefNotice(l10n.tavernToolMemoryNotApplied(tavernToolReason(l10n, receipt.record.reason)));
      }
    } on TavernToolException catch (e) {
      if (e.code != TavernToolErrorCode.storageFailure) await tavernForgetMemoryIntent(intent.proposalId);
      messenger?.showBriefNotice(l10n.tavernToolMemoryFailed(e.message));
    }
    if (!mounted) return;
    ref.invalidate(tavernMemoryIntentProvider(intent.proposalId));
    _refreshTools();
  }

  // The path can still hold the empty stub until the asynchronous reload.
  // Don't collapse the reply for a frame and lose the reader's offset.
  void _keepReply(TavernMessage? reply) {
    final path = _messages;
    if (reply == null || path == null || path.lastOrNull?.nodeId != reply.nodeId) return;
    _messages = [...path.take(path.length - 1), reply];
  }

  void _finish({String? error, bool calm = false, ({String label, VoidCallback onPressed})? action}) {
    _refreshTools();
    unawaited(_turn?.cancel());
    setState(() {
      _turn = null;
      _streamNode = null;
      _error = error;
      _calm = calm;
      _action = action;
    });
    _stream.value = _nothing;
    _live.reset();
    _stopThinking();
    unawaited(_reload());
  }

  /// What went wrong, as the player reads it. A tool's failure says which
  /// ([toolCode]); one not known here, or none, falls back to the raw detail.
  String _failureText(TavernFailure kind, String? detail, [String? toolCode]) {
    final l10n = context.l10n;
    return switch (kind) {
      TavernFailure.toolFailure => switch (toolCode) {
        'budget_exhausted' => l10n.tavernToolFailBudget,
        'batch_limit' => l10n.tavernToolFailBatch,
        'protocol_invalid' => l10n.tavernToolFailProtocol,
        'unsupported_response_snapshot' => l10n.tavernToolFailSnapshot,
        'receipt_failure' => l10n.tavernToolFailReceipt,
        'anchor_changed' => l10n.tavernToolFailAnchor,
        _ => detail == null ? l10n.tavernToolFail : l10n.tavernToolFailDetail(detail),
      },
      TavernFailure.noKey => l10n.tavernErrorNoKey,
      TavernFailure.badKey => l10n.tavernErrorBadKey,
      TavernFailure.busy => l10n.tavernErrorBusy,
      TavernFailure.network => l10n.tavernErrorNetwork,
      TavernFailure.contextTooLong => l10n.tavernErrorTooLong,
      TavernFailure.insufficientBalance => l10n.tavernErrorBalance,
      TavernFailure.invalidParameters =>
        detail == null ? l10n.tavernErrorParameters : l10n.tavernErrorParametersDetail(detail),
      _ => detail == null ? l10n.commonFailedTryAgain : l10n.tavernErrorDetail(detail),
    };
  }

  void _send() {
    if (_running || _helperBusy) return;
    _quietTavern();
    // A slash command (/sys, /send: no model, so no key needed).
    final slash = tavernSlashOf(_input.text);
    if (slash case (command: TavernSlash.narrate || TavernSlash.sendOnly, :final rest)) {
      unawaited(_sendAside(rest, narrate: slash.command == TavernSlash.narrate));
      return;
    }
    // No key yet: the line would only fail. Keep it, and go and add one.
    if (_tavern is! TavernPreview && ref.read(tavernNeedsKeyProvider)) {
      unawaited(_openModelSetup());
      return;
    }
    if (slash != null) {
      _slash(slash.command);
      return;
    }
    final text = _input.text;
    _input.clear();
    _sendDraft(text);
  }

  void _sendDraft(String text) {
    // A group: the line goes to all of them, who answer in turn.
    if (_groupChat) {
      _countMessage(said: text.trim().isNotEmpty);
      _runGroup(() => _tavern.sendGroup(widget.chatId, text), draft: text);
      return;
    }
    _run(() => _sendAfterMvu(text), draft: text);
  }

  /// /continue, /regen, /imp: as the message menu and 帮我写 do them, on the
  /// latest reply.
  void _slash(TavernSlash command) {
    if (command == TavernSlash.impersonate) {
      _impersonate();
      return;
    }
    final last = _messages?.where((m) => m.role == TavernRole.character).lastOrNull;
    if (last == null) {
      ScaffoldMessenger.maybeOf(context)?.showBriefNotice(context.l10n.tavernSlashNoReply);
      return;
    }
    _input.clear();
    switch (command) {
      case TavernSlash.continueReply:
        _runReply(last.nodeId, continuing: true);
      case TavernSlash.regenerate:
        _runReply(last.nodeId);
      case TavernSlash.narrate || TavernSlash.sendOnly || TavernSlash.impersonate:
        break;
    }
  }

  /// Stop, as ST's button: the reply, and the scripts' generations that are
  /// not silent (silent ones go on).
  void _stop() {
    if (_waitingMvuDraft case final draft?) {
      _waitingMvuDraft = null;
      if (_input.text.isEmpty) _input.text = draft;
      _finish();
    } else if (_waitingMvuReply) {
      _waitingMvuReply = false;
      _finish();
    }
    _tavern.stop(widget.chatId);
    if (_tavern.scripts case final TavernHelperGenerationControl helper) {
      unawaited(helper.stopNonSilentHelperGenerations());
    }
  }

  /// One of the director's suggestions, into the box to change and send (or
  /// not); never sent for you.
  void _suggest(String text) {
    _input.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    _scaffold.currentState?.closeEndDrawer();
    _focus.requestFocus();
  }

  /// A command picked from the row: in the box, ready for its words (or to send).
  void _pickSlash(TavernSlash c) {
    final text = c.takesText ? '/${c.word} ' : '/${c.word}';
    _input.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    _focus.requestFocus();
  }

  /// The line in the box, sent into the story with no reply, or as narration.
  Future<void> _sendOptions() async {
    final l10n = context.l10n;
    final narrate = await showAppSheet<bool>(
      context,
      builder: (sheet) => SafeArea(
        top: false,
        child: SheetGroup(
          margin: _sheetMargin,
          children: [
            SettingsTile(
              key: const ValueKey('tavern-send-only'),
              icon: AppIcons.send,
              tinted: false,
              chevron: false,
              title: l10n.tavernSendOnly,
              onTap: () => Navigator.of(sheet).pop(false),
            ),
            SettingsTile(
              key: const ValueKey('tavern-narrate'),
              icon: AppIcons.quote,
              tinted: false,
              chevron: false,
              title: l10n.tavernNarrate,
              onTap: () => Navigator.of(sheet).pop(true),
            ),
          ],
        ),
      ),
    );
    if (narrate == null || !mounted || _running) return;
    await _sendAside(_input.text, narrate: narrate);
  }

  /// [text] into the story with no reply: as narration, or as yours. On a
  /// failure it goes back in the box.
  Future<void> _sendAside(String text, {required bool narrate}) async {
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.of(context);
    // Yours with no reply still counts in 过去一年的对话, even if the page has
    // gone by the time it is kept; narration isn't a turn.
    final talk = narrate || _tavern is TavernPreview ? null : ref.read(talkDaysProvider.notifier);
    _input.clear();
    try {
      if (narrate) {
        await _tavern.narrate(widget.chatId, text);
      } else {
        await _tavern.sendOnly(widget.chatId, text);
      }
    } on Object {
      // Back in the box, to try again.
      if (_input.text.isEmpty) _input.text = text;
      messenger.showBriefNotice(l10n.tavernSendFailed);
      return;
    }
    talk?.count();
    if (!mounted) return;
    _vnFollowRequest++;
    unawaited(_reload());
  }

  /// A quick reply sends as it is; on failure it waits in the box.
  /// A card script's button: pressed in the page, where the script listens
  /// for it (eventOn(getButtonEvent(name))).
  void _pressScriptButton(String key, String name) {
    Feel.tick();
    final deliver = _canvasCalls.deliver;
    if (deliver == null) return;
    // One a script put in ST's places for buttons: clicked there.
    if (key.startsWith(tavernHostButtonPrefix)) {
      unawaited(deliver({'kind': 'press', 'id': key.substring(tavernHostButtonPrefix.length)}));
      return;
    }
    unawaited(deliver({'kind': 'button', 'key': key, 'name': name}));
  }

  void _sendQuick(String text) {
    if (_running) return;
    Feel.tick();
    _sendDraft(text);
  }

  /// Long-press: the quick reply goes into the box to change first.
  /// 全部: every quick reply whole, as the row can't show them; a tap sends
  /// one, the pencil puts it in the box, and the last row manages them.
  Future<void> _allQuick() async {
    final l10n = context.l10n;
    final navigator = Navigator.of(context);
    final replies = ref.read(tavernQuickRepliesProvider);
    final picked = await showAppSheet<(String, bool)>(
      context,
      isScrollControlled: true,
      builder: (sheet) => SafeArea(
        top: false,
        child: SingleChildScrollView(
          child: SheetGroup(
            title: l10n.tavernQuickReplies,
            margin: _sheetMargin,
            children: [
              for (final (i, reply) in replies.indexed)
                SettingsTile(
                  key: ValueKey('tavern-qr-all-$i'),
                  tinted: false,
                  title: reply.trim(),
                  chevron: false,
                  trailing: IconButton(
                    key: ValueKey('tavern-qr-all-edit-$i'),
                    tooltip: l10n.commonEdit,
                    icon: const Icon(AppIcons.edit, size: 18),
                    onPressed: () => Navigator.of(sheet).pop((reply, false)),
                  ),
                  onTap: () => Navigator.of(sheet).pop((reply, true)),
                ),
              SettingsTile(
                key: const ValueKey('tavern-qr-manage'),
                icon: AppIcons.configure,
                tinted: false,
                title: l10n.tavernQuickRepliesManage,
                onTap: () {
                  Navigator.of(sheet).pop();
                  unawaited(navigator.push(TavernQuickRepliesPage.route()));
                },
              ),
            ],
          ),
        ),
      ),
    );
    if (picked == null || !mounted) return;
    final (text, send) = picked;
    send ? _sendQuick(text) : _editQuick(text);
  }

  void _editQuick(String text) {
    _input.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    _focus.requestFocus();
  }

  void _runReply(String nodeId, {bool continuing = false}) {
    Stream<TavernEvent> start() => continuing
        ? _tavern.continueReply(widget.chatId, nodeId)
        : _tavern.regenerate(widget.chatId, nodeId);
    _run(() {
      if (_groupChat || _mvuOn == null || _mvuSettled) return start();
      _waitingMvuReply = true;
      return _afterMvu(() {
        _waitingMvuReply = false;
        return start();
      });
    }, continuing: continuing);
  }

  /// 接着写: the newest reply goes on from where it stopped.
  void _continueLast() {
    final last = _messages?.lastOrNull;
    if (_running || last == null || last.role != TavernRole.character) return;
    Feel.tick();
    _runReply(last.nodeId, continuing: true);
  }

  /// 掷骰: what came up joins whatever is in the box, on a line of its own.
  Future<void> _dice() async {
    final line = await showTavernDice(context, chatId: widget.chatId);
    if (line == null || !mounted) return;
    final before = _input.text.trimRight();
    final text = before.isEmpty ? line : '$before\n$line';
    _input.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    _focus.requestFocus();
  }

  /// 帮我写: the model writes your next line into the composer. Nothing is
  /// sent or stored; edit it, then send. Stop keeps what has arrived.
  void _impersonate() {
    if (_running) return;
    Feel.tick();
    _setDraft('');
    setState(() {
      _error = null;
      _action = null;
    });
    _drafting = true;
    _turn = _tavern
        .impersonate(widget.chatId)
        .listen(
          (event) {
            if (!mounted) return;
            switch (event) {
              case TavernTextDelta(:final text):
                _setDraft(_input.text + text);
              case TavernTurnDone(:final message):
                _countTokens(message);
                _setDraft(message.text);
                _endDraft();
              case TavernTurnFailed(:final kind, :final detail):
                if (kind == TavernFailure.cancelled) return _endDraft();
                _endDraft(failure: (kind, detail));
              case TavernTurnSnapshot() || TavernTurnStarted() || TavernReasoningDelta() || TavernToolActivity():
                break;
            }
          },
          onDone: () {
            if (mounted && _running) _endDraft();
          },
        );
    setState(() {});
  }

  void _setDraft(String text) => _input.value = TextEditingValue(
    text: text,
    selection: TextSelection.collapsed(offset: text.length),
  );

  void _endDraft({(TavernFailure, String?)? failure}) {
    unawaited(_turn?.cancel());
    _drafting = false;
    final l10n = context.l10n;
    setState(() {
      _turn = null;
      _calm = false;
      _error = switch (failure) {
        (final kind, final detail)? => _failureText(kind, detail),
        null => null,
      };
      _action = switch (failure?.$1) {
        null => null,
        TavernFailure.noKey => (label: l10n.commonSettings, onPressed: _openMissingKey),
        TavernFailure.badKey => (label: l10n.commonSettings, onPressed: _openKeySettings),
        _ => (label: l10n.commonRetry, onPressed: _impersonate),
      };
    });
    if (failure == null) _focus.requestFocus();
  }

  /// Where the DeepSeek key is set (as 酒馆设置 opens it); the line waits in
  /// the composer.
  /// Where the key in use is set: the app's DeepSeek key, or the channel's own.
  /// A key that isn't there: on DeepSeek's own channel, a key or a channel of one's own; on an
  /// added channel, that channel's page.
  void _openMissingKey() =>
      ref.read(tavernSettingsProvider).activeChannel == null ? unawaited(_openModelSetup()) : _openKeySettings();

  void _openKeySettings() => unawaited(
    Navigator.of(context).push(switch (ref.read(tavernSettingsProvider).activeChannel) {
      final channel? => TavernChannelEditPage.route(channel),
      null => MaterialPageRoute<void>(builder: (_) => const ApiKeyPage(onboarding: false)),
    }),
  );

  Future<void> _sibling(TavernMessage message, int delta) async {
    if (_running) return;
    final index = message.siblingIndex + delta;
    if (index >= message.siblingCount) {
      _runReply(message.nodeId);
      return;
    }
    Feel.tick();
    final messages = _messages ?? const <TavernMessage>[];
    final later = messages.indexWhere((m) => m.nodeId == message.nodeId) < messages.length - 1;
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.of(context);
    await _tavern.selectSibling(widget.chatId, message.nodeId, index);
    // An earlier message: everything after it is now another branch's.
    if (!later || !mounted) return;
    messenger.showUndoNotice(
      l10n.tavernSwitchedBranch,
      undoLabel: l10n.tavernUndo,
      window: tavernUndoWindow,
      onUndo: () => unawaited(_tavern.selectSibling(widget.chatId, message.nodeId, message.siblingIndex)),
    );
  }

  Future<void> _menu(TavernMessage message, {required bool last}) async {
    Feel.press();
    final l10n = context.l10n;
    final character = message.role == TavernRole.character;
    final marked = ref.read(tavernBookmarksProvider(widget.chatId).notifier).has(message.nodeId);
    final readId = 'tavern:${message.nodeId}';
    final reading = ref.read(readAloudProvider).id == readId;
    final action = await showAppSheet<_MessageAction>(
      context,
      // As tall as its rows: eight of them pass the default cap on a phone.
      isScrollControlled: true,
      builder: (sheet) {
        Widget row(_MessageAction action, IconData icon, String title, {bool danger = false}) => SettingsTile(
          key: ValueKey('tavern-menu-${action.name}'),
          icon: icon,
          tinted: false,
          danger: danger,
          chevron: false,
          title: title,
          onTap: () => Navigator.of(sheet).pop(action),
        );
        // Up to seven rows: scrolls on a short screen instead of overflowing.
        return SafeArea(
          top: false,
          child: SingleChildScrollView(
            child: SheetGroup(
              margin: _sheetMargin,
              children: [
                row(_MessageAction.copy, AppIcons.copy, l10n.commonCopy),
                if (character)
                  row(
                    _MessageAction.readAloud,
                    reading ? AppIcons.stop : AppIcons.readAloud,
                    reading ? l10n.speechReadAloudStop : l10n.speechReadAloud,
                  ),
                row(_MessageAction.edit, AppIcons.edit, l10n.commonEdit),
                if (marked)
                  row(_MessageAction.bookmark, AppIcons.bookmarkActive, l10n.tavernBookmarkRemove)
                else
                  row(_MessageAction.bookmark, AppIcons.bookmark, l10n.tavernBookmarkAdd),
                if (character) row(_MessageAction.regenerate, AppIcons.regenerate, l10n.tavernRegenerate),
                if (character && last)
                  row(_MessageAction.continueReply, AppIcons.continueReply, l10n.tavernContinueReply),
                if (character) row(_MessageAction.inspect, AppIcons.code, l10n.tavernInspectMenu),
                // Back to here, keeping later messages as a branch (selectNode).
                if (_messages?.lastOrNull?.nodeId != message.nodeId)
                  row(_MessageAction.branchHere, AppIcons.fork, l10n.tavernBranchHere),
                if (message.hidden)
                  row(_MessageAction.hide, AppIcons.showSecret, l10n.tavernUnhide)
                else
                  row(_MessageAction.hide, AppIcons.hideSecret, l10n.tavernHide),
                row(_MessageAction.deleteOne, AppIcons.remove, l10n.tavernDeleteOne, danger: true),
                row(_MessageAction.delete, AppIcons.delete, l10n.tavernDeleteFrom, danger: true),
              ],
            ),
          ),
        );
      },
    );
    if (!mounted || action == null) return;
    switch (action) {
      case _MessageAction.copy:
        await Clipboard.setData(ClipboardData(text: message.text));
      case _MessageAction.readAloud:
        if (reading) {
          // Honor the stop action that was shown, even if playback has moved.
          if (_readAsk?.id == readId) _readAsk = null;
          _readAloud.stopWhere((id) => id == readId);
          return;
        }
        // What the bubble shows (through the display regex), not what is stored.
        final ask = (id: readId, token: Object());
        _readAsk = ask;
        try {
          final shown = await _tavern.displayText(widget.chatId, nodeId: message.nodeId, text: message.text);
          if (!mounted || ask != _readAsk) return;
          readAloudReply(context, readId, tavernStripMarkers(shown.superseded ? message.text : shown.text));
        } finally {
          if (_readAsk == ask) _readAsk = null;
        }
      case _MessageAction.edit:
        await _edit(message);
      case _MessageAction.bookmark:
        final messenger = ScaffoldMessenger.maybeOf(context);
        final now = await ref.read(tavernBookmarksProvider(widget.chatId).notifier).toggle(message);
        messenger?.showBriefNotice(now ? l10n.tavernBookmarkAdded : l10n.tavernBookmarkRemoved);
      case _MessageAction.regenerate:
        if (!_running) _runReply(message.nodeId);
      case _MessageAction.continueReply:
        if (!_running) _runReply(message.nodeId, continuing: true);
      case _MessageAction.inspect:
        await Navigator.of(context).push(TavernInspectorPage.route(widget.chatId, nodeId: message.nodeId));
      case _MessageAction.branchHere:
        // The story goes on from here; what came after stays, a branch to
        // find in 分支. 撤销 picks the old end again.
        if (_running) return;
        final messenger = ScaffoldMessenger.of(context);
        final end = _messages?.lastOrNull?.nodeId;
        try {
          await _tavern.selectNode(widget.chatId, message.nodeId);
        } on Object {
          messenger.showBriefNotice(l10n.tavernBranchHereFailed);
          return;
        }
        if (!mounted || end == null) return;
        messenger.showUndoNotice(
          l10n.tavernBranchedHere,
          undoLabel: l10n.tavernUndo,
          window: tavernUndoWindow,
          onUndo: () => unawaited(_tavern.selectNode(widget.chatId, end).catchError((Object _) {})),
        );
      case _MessageAction.hide:
        if (!_running) await _tavern.setHidden(widget.chatId, message.nodeId, !message.hidden);
      case _MessageAction.deleteOne:
        // Only this one, for good: what came after it stays, joined to the
        // message before. No undo, so ask first.
        if (_running) return;
        final l10n = context.l10n;
        final ok = await confirmTavernDelete(
          context,
          title: l10n.tavernDeleteOneTitle,
          message: l10n.tavernDeleteOneMessage,
        );
        if (ok && mounted && !_running) {
          Feel.thud();
          await _tavern.deleteMessage(widget.chatId, message.nodeId);
        }
      case _MessageAction.delete:
        // Gone at once, with 撤销 for a while (hidden until the library is next
        // opened); [tavernDeleteAskFrom] or more ask first.
        if (_running) return;
        final at = _messages?.indexWhere((m) => m.nodeId == message.nodeId) ?? -1;
        final count = at < 0 ? 1 : _messages!.length - at;
        final l10n = context.l10n;
        final messenger = ScaffoldMessenger.of(context);
        if (count >= tavernDeleteAskFrom) {
          final ok = await confirmTavernDelete(
            context,
            title: l10n.tavernDeleteFromTitle(count),
            message: l10n.tavernDeleteFromUndoable,
          );
          if (!ok || !mounted || _running) return;
        }
        Feel.thud();
        final token = await _tavern.deleteFrom(widget.chatId, message.nodeId);
        messenger.showUndoNotice(
          l10n.tavernDeletedCount(count),
          undoLabel: l10n.tavernUndo,
          window: tavernUndoWindow,
          onUndo: () => unawaited(_undoDelete(token, messenger, l10n.tavernUndoFailed)),
        );
    }
  }

  Future<void> _undoDelete(String token, ScaffoldMessengerState messenger, String failed) async {
    // False: something since took its place, or the library was reopened.
    if (!await _tavern.undoDeleteFrom(widget.chatId, token)) messenger.showBriefNotice(failed);
  }

  /// The stage plays [page]: thinking while a reply starts, then the cues.
  void _cue(TavernPage page) {
    _staged = page;
    if (page.streaming) {
      _stage.command('mood', {'mood': 'thinking'});
      return;
    }
    for (final (type, args) in tavernStageCues(
      you: page.message.role == TavernRole.user,
      text: page.text,
      marker: page.marker,
    )) {
      _stage.command(type, args);
    }
  }

  late final _stageEvents = CompanionStageEvents(
    onReady: () {
      if (_staged case final page?) _cue(page);
    },
    onFailed: (why) {
      debugPrint('tavern: Live2D stage failed: $why');
      if (mounted) setState(() => _stageFailed = true);
    },
    onTouch: (_, _) {},
    onWake: () {},
    onMood: (_) {},
    onObject: (_) {},
    onActivity: (_) {},
  );

  /// A whole page for the message (long replies need room); saves only a change.
  Future<void> _edit(TavernMessage message) async {
    final speaker = message.role == TavernRole.user ? context.l10n.tavernYou : message.speaker;
    final text = await Navigator.of(context).push(TavernMessageEditPage.route(speaker: speaker, text: message.text));
    if (text == null || text == message.text || !mounted) return;
    await _tavern.edit(widget.chatId, message.nodeId, text);
    // While a reply is written the newest page alone is read back; this one may be older.
    if (mounted && _running) await _reload(whole: true);
  }

  @override
  Widget build(BuildContext context) {
    // A message to go to (舞台 › 在对话里搜索 › 到对话里这一条).
    ref.listen(tavernJumpProvider(widget.chatId), (_, nodeId) {
      if (nodeId != null) unawaited(_jumpTo(nodeId));
    });
    final l10n = context.l10n;
    // Only what this page needs from the chat list, so the page is not built
    // again each time any chat's summary changes (every reply, every chat).
    final (characterId, kind) = ref.watch(
      tavernChatsProvider(null).select((chats) {
        final summary = chats.value?.where((c) => c.id == widget.chatId).firstOrNull;
        return (summary?.characterId, summary?.kind);
      }),
    );
    // A group by its summary too, before its own details are in.
    _groupChat = _group != null || kind == TavernChatKind.group;
    final characters = ref.watch(tavernCharactersProvider).value;
    final character = characters?.where((c) => c.id == characterId).firstOrNull;
    // A group goes by its own title; its members by theirs.
    final group = _group;
    final names = {for (final c in characters ?? const <TavernCharacter>[]) c.id: c.name};
    final name = group?.title ?? character?.name ?? l10n.tavernTitle;
    // Who writes the reply now: in a group, the member speaking, not the
    // group's title; else the chat's character.
    final speaking = group == null ? null : _groupProgress?.speakerCharacterId;
    final writer = names[speaking] ?? name;
    final preview = _tavern is TavernPreview;
    // The card's own look (酒馆设置 can turn it off): a layout to start in,
    // a picture, an accent and name colours for the story.
    final cardTheme = ref.watch(tavernCardThemeProvider(characterId));
    final layout =
        ref.watch(tavernChatLayoutProvider(widget.chatId)) ??
        cardTheme?.layout ??
        ref.watch(tavernSettingsProvider.select((s) => s.layout));
    final novel = layout == TavernLayout.novel;
    final indent = novel && ref.watch(tavernSettingsProvider.select((s) => s.novelIndent));
    final showUsage = ref.watch(tavernSettingsProvider.select((s) => s.showUsage));
    // What each reply's turn did with tools, by reply (the engine's record).
    final toolTurns = ref.watch(tavernChatToolTurnsProvider(widget.chatId)).value ?? const {};
    // The story waits for the card's look: drawn before it, it would all be
    // drawn again (its islands loaded twice) when the accent came.
    final themePending =
        characterId != null &&
        ref.watch(tavernSettingsProvider.select((s) => s.cardTheme)) &&
        !ref.watch(tavernCharacterDetailProvider(characterId).select((d) => d.hasValue || d.hasError));
    ref.watch(tavernDisplayDepthsProvider(widget.chatId).notifier);
    final messages = themePending ? null : _messages;
    final (String status, StatusTone tone) = switch (()) {
      // A group: who speaks now, and who follows.
      _ when _running && _groupProgress?.speakerCharacterId != null => (
        [
          l10n.tavernGroupSpeaking(names[_groupProgress!.speakerCharacterId] ?? ''),
          if (_groupProgress!.remainingCharacterIds.isNotEmpty)
            l10n.tavernGroupThen([for (final id in _groupProgress!.remainingCharacterIds) names[id] ?? id].join('、')),
        ].join(' · '),
        StatusTone.busy,
      ),
      _ when _running => (l10n.tavernReplying, StatusTone.busy),
      _ when preview => (l10n.tavernPreviewStatus, StatusTone.warn),
      // What the card pins (好感 8 · 地点 旅店) in place of 「就绪」.
      _ when _pinned != null => (_pinned!, StatusTone.ok),
      _ => (l10n.tavernReady, StatusTone.ok),
    };
    final topInset = BotChatHeader.heightOf(context);
    final lastCharacter = messages?.lastWhere((m) => m.role == TavernRole.character, orElse: () => _none).nodeId;

    final shown = messages ?? const <TavernMessage>[];
    final marked = {for (final b in ref.watch(tavernBookmarksProvider(widget.chatId))) b.nodeId};
    // The character's own way to show the card (角色页 › 配置), else 酒馆设置's;
    // a group follows the settings.
    final render = characterId == null || _groupChat ? null : ref.watch(tavernCharacterRenderProvider(characterId));
    // 整页画布 (a trial, 酒馆设置): the story in one web page; not for 视觉小说.
    final canvas =
        layout != TavernLayout.visualNovel &&
        (render == null ? ref.watch(tavernSettingsProvider.select((s) => s.canvas)) : render == TavernRender.canvas);
    final nativeRows = !canvas && layout != TavernLayout.visualNovel;
    final rows = <Widget>[];
    // Every mode remembers the same transcript keys so switching back does
    // not animate old rows. Only the native transcript uses the row widgets.
    final rowKeys = <String>[];
    var streamInPath = false;
    for (final (i, m) in shown.indexed) {
      if (novel && i > 0 && m.at.difference(shown[i - 1].at) >= tavernChapterGap) {
        final chapter = 'tavern-chapter-${m.nodeId}';
        rowKeys.add(chapter);
        if (nativeRows) rows.add(TavernChapterBreak(key: ValueKey(chapter), at: m.at));
      }
      final streaming = m.nodeId == _streamNode;
      final key = streaming ? 'stream-${m.nodeId}' : m.nodeId;
      rowKeys.add(key);
      if (streaming) streamInPath = true;
      if (!nativeRows) continue;
      rows.add(
        streaming
            ? _StreamingReply(
                key: ValueKey(key),
                stream: _stream,
                live: _live,
                thinking: _thinking,
                indent: indent,
                speaker: group != null && !novel ? m.speaker : null,
                lead: name,
              )
            : _MessageRow(
                chatId: widget.chatId,
                key: ValueKey(key),
                message: m,
                last: m.nodeId == lastCharacter,
                busy: _running,
                onMenu: () => unawaited(_menu(m, last: m.nodeId == lastCharacter)),
                onSibling: (delta) => unawaited(_sibling(m, delta)),
                novel: novel,
                indent: indent,
                showUsage: showUsage,
                lead: name,
                bookmarked: marked.contains(m.nodeId),
                showName: group != null,
                tools: toolTurns[m.nodeId] ?? const [],
                onDecide: _decide,
                onRetryDecision: _submitDecision,
              ),
      );
    }
    if (_running && !streamInPath) {
      const pending = 'stream-pending';
      rowKeys.add(pending);
      if (nativeRows) {
        rows.add(
          _StreamingReply(
            key: const ValueKey(pending),
            stream: _stream,
            live: _live,
            thinking: _thinking,
            indent: indent,
            speaker: group != null && !novel ? writer : null,
            lead: name,
          ),
        );
      }
    }
    final arriving = messages == null ? const <String, bool>{} : _arrivals(rowKeys);
    final arrivalOrder = arriving.keys.toList();
    Widget arrive(Widget row, Widget shown) {
      final key = (row.key! as ValueKey<String>).value;
      final swapped = arriving[key];
      final swap = swapped ?? false;
      return TavernArrive(
        enabled: swapped != null,
        index: arrivalOrder.indexOf(key),
        duration: swap ? AppMotion.quick : AppMotion.standard,
        curve: swap ? AppMotion.std : AppMotion.enter,
        offset: swap ? 0 : AppMotion.rise,
        child: shown,
      );
    }

    // Read here, not in the 视觉小说 builder below, which reruns on every
    // piece of the reply.
    // A group's stage shows whoever speaks, in their own picture: no one
    // member's Live2D model stands for all of them.
    final live2d = layout != TavernLayout.visualNovel || characterId == null || _stageFailed || group != null
        ? null
        : ref.watch(tavernLive2dProvider(characterId)).value;
    final revealRate = ref.watch(tavernSettingsProvider.select((s) => s.textSpeed.charactersPerSecond));
    final islands = render == null
        ? ref.watch(tavernSettingsProvider.select((s) => s.islands))
        : render != TavernRender.text;
    // The path may have changed before this first non-canvas build.
    if (_canvasOn && !canvas) _pruneCanvasHtml();
    _canvasOn = canvas;
    _canvasSpeaker = name;
    _canvasNames = names;
    _canvasCharacter = _groupChat ? null : characterId;
    if (canvas || _canvasDraftSource != null) _feedCanvas();
    // A card that uses MVU: its variables kept by the engine in this chat,
    // whichever way the story is shown.
    if (!_mvuAsked && !_groupChat && characterId != null) {
      final card = ref.watch(tavernCardDataProvider(characterId));
      if (card.hasValue || card.hasError) {
        _mvuAsked = true;
        if (tavernUsesMvu(card.value)) _mvuOn = _turnOnMvu();
      }
    }
    // Script buttons belong to the canvas while its scripts run. The tray reads their current labels.
    final buttonScripts = canvas && !ref.watch(tavernSettingsProvider.select((s) => s.islandNoScripts))
        ? ref.watch(tavernChatScriptsProvider((widget.chatId, _canvasCharacter))).value?.scripts ??
              const <TavernRunnableScript>[]
        : null;
    // The card's own scripts, where they wait on 整页画布 being on (off, and
    // not 视觉小说, which has no canvas): said over the composer with the way
    // to turn it on, until put away for this card. Not where the player chose
    // 不运行卡的脚本, nor for a group, whose scripts do not run.
    final hintCharacter = !canvas && layout != TavernLayout.visualNovel && !_groupChat ? characterId : null;
    final scriptsWaiting =
        hintCharacter != null &&
            !ref.watch(tavernSettingsProvider.select((s) => s.islandNoScripts)) &&
            ref.watch(tavernScriptsHintOffProvider(hintCharacter)).value == false
        ? [
            for (final s
                in ref.watch(tavernChatScriptsProvider((widget.chatId, hintCharacter))).value?.scripts ??
                    const <TavernRunnableScript>[])
              if (s.owner.kind == TavernScriptOwnerKind.character) s,
          ].length
        : 0;
    // The pages and the canvas read each message as shown, through the
    // display regex; the bubble and novel rows ask for their own. Newest
    // first: the passes run in the order asked, and the newest are what the
    // page and the canvas show first.
    final shownText = layout == TavernLayout.visualNovel || canvas
        ? {for (final m in (messages ?? const <TavernMessage>[]).reversed) m.nodeId: _shownOf(m)}
        : const <String, String>{};
    final vnPages = layout == TavernLayout.visualNovel
        ? tavernLivePages(
            messages ?? const [],
            shown: (m) => shownText[m.nodeId] ?? m.text,
            streamNode: _streamNode,
            pending: _running
                ? TavernMessage(
                    nodeId: _streamNode ?? '',
                    role: TavernRole.character,
                    speaker: writer,
                    speakerCharacterId: speaking,
                    text: '',
                    at: DateTime(0),
                  )
                : null,
          )
        : null;
    // Each message's HTML made again only when its shown text changed.
    final canvasEntries = <TavernCanvasEntry>[];
    if (canvas) {
      final made = <String, _CanvasText>{};
      for (final (i, m) in (messages ?? const <TavernMessage>[]).indexed) {
        if (_running && m.nodeId == _streamNode) continue;
        final text = made[m.nodeId] = _canvasText(shownText[m.nodeId] ?? m.text, _canvasHtml[m.nodeId]);
        canvasEntries.add(
          TavernCanvasEntry(
            mesid: i,
            nodeId: m.nodeId,
            name: tavernSpeaker(context, m),
            isUser: m.role == TavernRole.user,
            isSystem: m.role == TavernRole.narrator || m.role == TavernRole.system,
            html: text.html,
          ),
        );
      }
      _canvasHtml = made;
    }

    final cardPicture = cardTheme?.background;
    final scene =
        ref.watch(tavernChatBackgroundProvider(widget.chatId)) ??
        (cardPicture == null ? null : ref.watch(tavernCardBackgroundProvider(cardPicture)).value);
    final beside = MediaQuery.sizeOf(context).width >= _stageBesideFrom;
    TavernStagePanel stage({double topInset = 0}) => TavernStagePanel(
      chatId: widget.chatId,
      turn: messages?.lastOrNull?.nodeId,
      topInset: topInset,
      characterId: characterId,
      scriptsCharacterId: _canvasCharacter,
      name: name,
      busy: _running,
      onSuggest: _suggest,
      onStateChanged: () => unawaited(_readPinned()),
    );
    return _IslandsScope(
      islands: islands,
      child: BotChatFrame(
        // The chat's picture, when it has one; the page's gradient otherwise.
        backdrop: (child) => WallpaperBackdrop.scene(picture: scene, child: child),
        scaffoldKey: _scaffold,
        endDrawer: beside
            ? null
            : Drawer(
                key: const ValueKey('tavern-stage-drawer'),
                width: (MediaQuery.sizeOf(context).width * 0.88).clamp(0, 380),
                backgroundColor: Colors.transparent,
                child: AppBackdrop(glow: false, child: SafeArea(child: stage())),
              ),
        header: _Chrome(
          key: const ValueKey('tavern-chrome-top'),
          hidden: _immersive,
          top: true,
          child: BotChatHeader(
            face: ClipOval(
              child: TavernPortrait(name: name, path: character?.avatarPath, radius: 0, initialSize: 16),
            ),
            title: name,
            status: status,
            tone: tone,
            scrolledUnder: canvas ? _shaded : _scrolled,
            // The title is the character's: its page; a group's, its settings.
            // The chat's own things are in 舞台 › 本局.
            onDetails: () {
              if (group != null) {
                unawaited(Navigator.of(context).push(TavernGroupPage.route(widget.chatId)));
              } else if (characterId != null) {
                unawaited(Navigator.of(context).push(TavernCharacterPage.route(characterId)));
              }
            },
            // 舞台 in place of ⓘ (the title opens the quick look); beside the story
            // on a wide screen, it needs no key.
            action: beside ? null : (AppIcons.sidebar, l10n.tavernStage, () => _scaffold.currentState?.openEndDrawer()),
          ),
        ),
        // The story under 酒馆设置's text size and spacing.
        body: _beside(
          beside ? stage(topInset: topInset) : null,
          TavernReading(
            accent: cardTheme?.accent,
            names: cardTheme?.names ?? const {},
            bodyFont: switch (cardTheme?.bodyFont) {
              final String path => ref.watch(tavernCardFontProvider(path)).value,
              null => null,
            },
            nameFont: switch (cardTheme?.nameFont) {
              final String path => ref.watch(tavernCardFontProvider(path)).value,
              null => null,
            },
            child: vnPages != null
                ? ListenableBuilder(
                    listenable: _live,
                    builder: (context, _) => TavernVisualNovelView(
                      pages: vnPages(_live.shown),
                      name: name,
                      avatarPath: character?.avatarPath,
                      sprites: tavernSprites(character?.assets),
                      castFor: group == null
                          ? null
                          : (id) => switch (characters?.where((c) => c.id == id).firstOrNull) {
                              final c? => (name: c.name, avatarPath: c.avatarPath, sprites: tavernSprites(c.assets)),
                              null => null,
                            },
                      stage: switch (live2d) {
                        final store? => CompanionStage(
                          key: ValueKey(store.root.path),
                          store: store,
                          controller: _stage,
                          events: _stageEvents,
                          bare: true,
                        ),
                        null => null,
                      },
                      onPage: _cue,
                      onReadingBack: _vnReadingBack,
                      followRequest: _vnFollowRequest,
                      revealRate: revealRate,
                      topInset: topInset,
                      onMenu: (m) => unawaited(_menu(m, last: m.nodeId == lastCharacter)),
                      footer: (m, lastPage) =>
                          lastPage &&
                              m.role == TavernRole.character &&
                              (m.nodeId == lastCharacter || m.siblingCount > 1)
                          ? _Alternatives(
                              message: m,
                              last: m.nodeId == lastCharacter,
                              busy: _running,
                              onSibling: (d) => unawaited(_sibling(m, d)),
                            )
                          : null,
                    ),
                  )
                : canvas
                ? ref.watch(tavernCanvasBuilderProvider)(
                    topInset: topInset,
                    entries: canvasEntries,
                    streaming: _canvasStream,
                    onOlder: _hasOlder ? _loadOlder : null,
                    onMenu: (node) {
                      final m = messages?.where((m) => m.nodeId == node).firstOrNull;
                      if (m != null) unawaited(_menu(m, last: m.nodeId == lastCharacter));
                    },
                    calls: _canvasCalls,
                  )
                // A reply growing (or older messages arriving) lengthens the
                // list without scrolling it: that is a metrics change, not a
                // scroll, and the header has to hear of it too, or the story
                // runs up under it unshaded.
                : NotificationListener<Notification>(
                    onNotification: (n) {
                      final metrics = switch (n) {
                        ScrollNotification(:final metrics, depth: 0) ||
                        ScrollMetricsNotification(:final metrics, depth: 0) => metrics,
                        _ => null,
                      };
                      if (metrics != null && metrics.axis == Axis.vertical) {
                        // A layout correction can start a ballistic scroll synchronously.
                        // Let the ensuing metrics notification update the chrome after layout.
                        if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) return false;
                        // Shaded whenever the story is longer than the screen, at either
                        // end too: the oldest message sits close under the header and an
                        // overscroll pulls the text under it.
                        _scrolled.value = (metrics.maxScrollExtent / 24).clamp(0.0, 1.0);
                        _readingBack.value = metrics.pixels > 240;
                        if (n is ScrollNotification) {
                          if (novel) _immerse(n);
                          // The list runs newest first: what is left above is
                          // older. Only a scroll back asks for more.
                          // A scroll can end before the newly prepended rows have
                          // been laid out. Its old extent belongs to the list drawn here.
                          if (metrics.extentAfter < 600 && identical(shown, _messages)) unawaited(_loadOlder());
                        }
                      }
                      return false;
                    },
                    child: GestureDetector(
                      // A tap on the story brings the header and the box back.
                      behavior: HitTestBehavior.translucent,
                      onTap: () => _immersive.value = false,
                      child: TavernIslandViewport(
                        child: TavernTranscript(
                          key: const ValueKey('tavern-transcript'),
                          controller: _transcript,
                          tail: rows.lastOrNull is _StreamingReply
                              ? (id: _streamNode, live: !_drafting)
                              : (id: shown.lastOrNull?.nodeId, live: false),
                          padding: EdgeInsets.fromLTRB(16, 12, 16, topInset + 8),
                          children: [
                            // Keyed by message: a new one below keeps each row's
                            // state with its message, not with its place.
                            for (final row in rows.reversed)
                              Padding(
                                key: row.key,
                                padding: const EdgeInsets.symmetric(vertical: 6),
                                // A line just sent, a reply just begun: fades in
                                // and rises a little, once. An alternative switched
                                // to only fades in where the other was.
                                child: arrive(
                                  row,
                                  // The message gone to, marked for a moment.
                                  _jumpTarget != null && row.key == ValueKey<String>(_jumpTarget!)
                                      ? _JumpMark(key: _jumpKey, child: row)
                                      : row,
                                ),
                              ),
                            if (_hasOlder)
                              const Padding(
                                key: ValueKey('tavern-older'),
                                padding: EdgeInsets.symmetric(vertical: 16),
                                child: Center(child: QuietSpinner()),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
          ),
        ),
        bottom: [
          _Chrome(
            key: const ValueKey('tavern-chrome-bottom'),
            hidden: _immersive,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // No key yet: say so before the first line, not after it fails.
                // Each word over the box opens and folds its room as it comes and goes.
                _Slot(
                  child: !preview && _error == null && ref.watch(tavernNeedsKeyProvider)
                      ? _KeyMissing(onAdd: () => unawaited(_openModelSetup()))
                      : null,
                ),
                // 视觉小说 and the canvas draw no message rows: the newest
                // reply's dice and what it asks to remember sit here instead.
                _Slot(
                  child: (layout == TavernLayout.visualNovel || canvas) && !_running
                      ? switch (_toolStrips(
                          lastCharacter ?? '',
                          toolTurns[lastCharacter] ?? const [],
                          onDecide: _decide,
                          onRetry: _submitDecision,
                        )) {
                          // At most a third of the screen: the composer stays in view.
                          final strips? => Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: ConstrainedBox(
                              constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height / 3),
                              child: SingleChildScrollView(child: strips),
                            ),
                          ),
                          null => null,
                        }
                      : null,
                ),
                _Slot(
                  child: _error != null || scriptsWaiting == 0 || hintCharacter == null
                      ? null
                      : Padding(
                          key: const ValueKey('tavern-scripts-hint'),
                          padding: const EdgeInsets.only(bottom: 8),
                          child: _Notice(
                            message: l10n.tavernCardScriptsHint(scriptsWaiting),
                            action: (
                              label: l10n.tavernCardScriptsHintAction,
                              // For this card: its chats on the canvas, the rest as they were.
                              onPressed: () => unawaited(
                                ref
                                    .read(tavernCharacterRenderProvider(hintCharacter).notifier)
                                    .set(TavernRender.canvas),
                              ),
                            ),
                            onDismiss: () => unawaited(
                              tavernPutScriptsHintAway(hintCharacter)
                                  .then((_) => ref.invalidate(tavernScriptsHintOffProvider(hintCharacter))),
                            ),
                          ),
                        ),
                ),
                _ErrorSlot(
                  error: _error,
                  calm: _calm,
                  action: _action,
                  onDismiss: () => setState(() {
                    _error = null;
                    _action = null;
                  }),
                ),
                ListenableBuilder(
                  listenable: Listenable.merge([_readingBack, _focus, _input]),
                  builder: (context, _) => Composer(
                    hardwareEnterSends: ref.watch(settingsProvider.select((s) => s.hardwareEnterSends)),
                    // Nothing written: the character speaks next (engine send with no line).
                    sendWhenEmpty: messages != null && messages.isNotEmpty,
                    emptySendLabel: group != null ? l10n.tavernGroupSpeakNext : l10n.tavernSpeakNext(name),
                    controller: _input,
                    focusNode: _focus,
                    connected: messages != null,
                    running: _running || _helperBusy,
                    onSend: _send,
                    // Long-pressing send, as the key beside it: the line another way.
                    onSendOptions: _input.text.isEmpty ? null : () => unawaited(_sendOptions()),
                    onStop: _stop,
                    voice: _voice,
                    placeholder: !preview && ref.watch(tavernNeedsKeyProvider)
                        ? l10n.tavernComposerNoKey
                        : l10n.tavernComposerHint(name),
                    leading: TavernPersonaKey(chatId: widget.chatId, enabled: !_running),
                    // The commands and the capsules cross-fade as one gives way to the other.
                    tray: _traySwap(
                      context,
                      !_running && messages != null && _input.text.trimLeft().startsWith('/')
                          // Typing a command: the commands there are.
                          ? _SlashRow(onPick: _pickSlash)
                          : !_running && messages != null && (!_readingBack.value || _focus.hasFocus)
                          ? _QuickReplyRow(
                              members: [
                                for (final m in group?.members ?? const <TavernGroupMember>[])
                                  if (names[m.characterId] case final n?) (m.characterId, n),
                              ],
                              onSpeak: _speak,
                              directed: _directed,
                              onDirected: _suggest,
                              onDirectedSend: _sendQuick,
                              replies: ref.watch(tavernQuickRepliesProvider),
                              onSend: _sendQuick,
                              onEdit: _editQuick,
                              scripts: buttonScripts ?? const [],
                              scriptCalls: buttonScripts == null ? null : _calls,
                              onScriptButton: _pressScriptButton,
                              onDice: () => unawaited(_dice()),
                              onAll: () => unawaited(_allQuick()),
                            )
                          : null,
                    ),
                    // While the box is empty: 帮我写 (an idea to start from) and, after
                    // a reply, 接着写 (it goes on).
                    accessory: ValueListenableBuilder<TextEditingValue>(
                      valueListenable: _input,
                      builder: (context, value, _) {
                        if (_running || messages == null) return const SizedBox.shrink();
                        // With a line written: other ways to send it.
                        if (value.text.isNotEmpty) {
                          return _ComposerKey(
                            key: const ValueKey('tavern-send-as'),
                            icon: AppIcons.more,
                            label: l10n.tavernSendOptions,
                            onPressed: () => unawaited(_sendOptions()),
                          );
                        }
                        return Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _ComposerKey(
                              key: const ValueKey('tavern-write-for-me'),
                              icon: AppIcons.write,
                              label: l10n.tavernWriteForMe,
                              onPressed: _impersonate,
                            ),
                            if (messages.lastOrNull?.role == TavernRole.character)
                              _ComposerKey(
                                key: const ValueKey('tavern-continue'),
                                icon: AppIcons.continueReply,
                                label: l10n.tavernContinueReply,
                                onPressed: _continueLast,
                              ),
                          ],
                        );
                      },
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// [row] over the composer, cross-fading ([AppMotion.quick]) with the one it
/// replaces; both are one capsule high.
Widget? _traySwap(BuildContext context, Widget? row) => row == null
    ? null
    : AnimatedSwitcher(
        duration: AppMotion.of(context, AppMotion.quick),
        switchInCurve: AppMotion.std,
        switchOutCurve: AppMotion.std,
        child: row,
      );

/// Whether this chat's messages put their HTML in islands: the character's
/// own choice or 酒馆设置's, decided once by the page for every message.
class _IslandsScope extends InheritedWidget {
  const _IslandsScope({required this.islands, required super.child});

  final bool islands;

  static bool? of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_IslandsScope>()?.islands;

  @override
  bool updateShouldNotify(_IslandsScope old) => old.islands != islands;
}

final _none = TavernMessage(nodeId: '', role: TavernRole.system, speaker: '', text: '', at: DateTime(0));

/// Around the group in this page's sheets (the message menu, sending another
/// way, every quick reply): the same air under the handle in each.
const _sheetMargin = EdgeInsets.fromLTRB(16, 8, 16, 16);

/// A quiet round key beside the composer's send key, the size of its others.
class _ComposerKey extends StatelessWidget {
  const _ComposerKey({super.key, required this.icon, required this.label, required this.onPressed});

  final IconData icon;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: label,
      child: Tooltip(
        message: label,
        child: InkResponse(
          onTap: onPressed,
          radius: 20,
          child: SizedBox.square(
            dimension: TavernPersonaKey.size,
            child: Icon(icon, size: 20, color: scheme.onSurface.withValues(alpha: 0.7)),
          ),
        ),
      ),
    );
  }
}

enum _MessageAction {
  copy,
  readAloud,
  edit,
  bookmark,
  regenerate,
  continueReply,
  inspect,
  branchHere,
  hide,
  deleteOne,
  delete,
}

/// A message on the path: the user's in a bubble, the character's as text;
/// the last character message carries its alternatives.
class _MessageRow extends StatelessWidget {
  const _MessageRow({
    super.key,
    required this.chatId,
    required this.message,
    required this.last,
    required this.busy,
    required this.onMenu,
    required this.onSibling,
    this.novel = false,
    this.indent = false,
    this.showUsage = false,
    this.lead = '',
    this.bookmarked = false,
    this.showName = false,
    this.tools = const [],
    this.onDecide,
    this.onRetryDecision,
  });

  /// What this reply's turns did with tools (a continuation is a turn of its
  /// own), oldest first; empty when there is nothing to show.
  final List<TavernToolTurnView> tools;
  final void Function(TavernMemoryProposalSnapshot proposal, TavernMemoryDecision decision)? onDecide;
  final void Function(TavernMemoryIntent intent)? onRetryDecision;

  /// The dice the model rolled and what it proposed to remember, under it.
  Widget? _tools() => message.role == TavernRole.character
      ? _toolStrips(message.nodeId, tools, onDecide: onDecide, onRetry: onRetryDecision)
      : null;

  final String chatId;
  final TavernMessage message;

  /// A group: each character's line says whose it is (bubbles too).
  final bool showName;

  /// Marked (书签): says so under it, as hidden does.
  final bool bookmarked;
  final bool last;
  final bool busy;
  final VoidCallback onMenu;
  final ValueChanged<int> onSibling;

  /// 小说 layout: every message full width under its speaker's name.
  final bool novel;

  /// 小说's paragraph indent (酒馆设置).
  final bool indent;

  /// A line of the tokens the reply took, under it.
  final bool showUsage;

  /// The tokens line, for a reply that has one to show.
  Widget? _usage() => switch (message.reportedUsage) {
    final usage? when showUsage && message.role == TavernRole.character => _UsageLine(
      key: ValueKey('tavern-usage-${message.nodeId}'),
      usage: usage,
      at: message.at,
    ),
    _ => null,
  };

  /// The chat's own character: their name in the accent, others' in their own colours.
  final String lead;

  @override
  Widget build(BuildContext context) {
    final drawn = novel ? _novel(context) : _bubble(context);
    // A reply with alternatives swipes sideways through them, like ‹ ›.
    // Always in it, turned off when it can't: a row that changed shape would
    // build its islands (web pages) afresh.
    final body = message.role == TavernRole.character
        ? _SwipeToSwitch(
            key: ValueKey('tavern-swipe-${message.nodeId}'),
            enabled: !busy && (last || message.siblingCount > 1),
            canPrevious: message.siblingIndex > 0,
            canNext: message.siblingIndex + 1 < message.siblingCount || last,
            onSwitch: onSibling,
            child: drawn,
          )
        : drawn;
    if (!message.hidden && !bookmarked) return body;
    // Hidden from the model: still here for you, faded, and says so. Marked:
    // a bookmark under it.
    final end = !novel && message.role == TavernRole.user;
    return Column(
      crossAxisAlignment: end ? CrossAxisAlignment.end : CrossAxisAlignment.start,
      children: [
        if (message.hidden) Opacity(opacity: 0.45, child: body) else body,
        const SizedBox(height: 4),
        Wrap(
          spacing: 12,
          children: [
            if (message.hidden) _HiddenTag(key: ValueKey('tavern-hidden-${message.nodeId}')),
            if (bookmarked) _BookmarkTag(key: ValueKey('tavern-bookmarked-${message.nodeId}')),
          ],
        ),
      ],
    );
  }

  Widget _bubble(BuildContext context) {
    if (message.role == TavernRole.user) {
      return GestureDetector(
        onLongPress: onMenu,
        child: _YourLine(
          child: _Shown(chatId: chatId, message: message),
        ),
      );
    }
    final alternatives = last || message.siblingCount > 1;
    // Only the newest reply carries ‹ ›; an older one with others shows how
    // many it has, and swipes like the newest.
    return GestureDetector(
      onLongPress: onMenu,
      behavior: HitTestBehavior.opaque,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (showName && message.role == TavernRole.character)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                tavernSpeaker(context, message),
                key: ValueKey('tavern-speaker-${message.nodeId}'),
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: tavernNameColor(context, tavernSpeaker(context, message), lead: lead),
                  fontWeight: FontWeight.w600,
                  fontFamily: tavernNameFont(context),
                ),
              ),
            ),
          // Narration says so: it is no one's line.
          if (message.role == TavernRole.narrator)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                tavernSpeaker(context, message),
                key: ValueKey('tavern-narrator-${message.nodeId}'),
                style: Theme.of(context).textTheme.labelSmall?.copyWith(color: DshColors.of(context).textTertiary),
              ),
            ),
          if (message.reasoning case final reasoning? when reasoning.isNotEmpty) ThinkingPill(reasoning: reasoning),
          _Shown(chatId: chatId, message: message),
          ?_usage(),
          ?_tools(),
          if (alternatives) ...[
            const SizedBox(height: 4),
            if (last)
              _Alternatives(message: message, last: last, busy: busy, onSibling: onSibling)
            else
              _AlternativesCount(message: message),
          ],
        ],
      ),
    );
  }

  Widget _novel(BuildContext context) {
    final theme = Theme.of(context);
    final user = message.role == TavernRole.user;
    final alternatives = !user && (last || message.siblingCount > 1);
    return GestureDetector(
      onLongPress: onMenu,
      behavior: HitTestBehavior.opaque,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            user ? context.l10n.tavernYou : tavernSpeaker(context, message),
            style: theme.textTheme.labelMedium?.copyWith(
              color: user
                  ? DshColors.of(context).textTertiary
                  : tavernNameColor(context, tavernSpeaker(context, message), lead: lead),
              fontWeight: FontWeight.w600,
              fontFamily: user ? null : tavernNameFont(context),
            ),
          ),
          const SizedBox(height: 4),
          if (message.reasoning case final reasoning? when reasoning.isNotEmpty) ThinkingPill(reasoning: reasoning),
          Opacity(
            opacity: user ? 0.78 : 1,
            child: _Shown(chatId: chatId, message: message, indent: indent),
          ),
          ?_usage(),
          ?_tools(),
          if (alternatives) ...[
            const SizedBox(height: 4),
            if (last)
              _Alternatives(message: message, last: last, busy: busy, onSibling: onSibling)
            else
              _AlternativesCount(message: message),
          ],
        ],
      ),
    );
  }
}

/// The tokens a reply took, as the provider reported them, and for a DeepSeek
/// model what that cost at its list prices when it was written
/// ([tavernReplyCost]); another model's is not guessed at.
class _UsageLine extends StatelessWidget {
  const _UsageLine({super.key, required this.usage, required this.at});

  final TavernUsage usage;
  final DateTime at;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final tokens = usage.cacheHitTokens > 0
        ? l10n.tavernUsageLineCached(usage.promptTokens, usage.cacheHitTokens, usage.completionTokens)
        : l10n.tavernUsageLine(usage.promptTokens, usage.completionTokens);
    final price = tavernModelPrice(usage.model);
    final cost = price == null ? null : tavernReplyCost(usage, price, at);
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Text(
        cost == null ? tokens : '$tokens · ${tavernCostLabel(l10n, cost)}',
        style: Theme.of(context).textTheme.labelSmall?.copyWith(color: DshColors.of(context).textTertiary),
      ),
    );
  }
}

/// A row of capsules in the composer's tray: its first capsule on the
/// persona key's edge, and as much air under the capsules as over them.
class _TrayRow extends StatelessWidget {
  const _TrayRow({required this.child});

  static const gap = 8.0;

  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 2),
    child: SizedBox(height: 36, child: child),
  );
}

/// While the box starts with a slash: the commands, each filling the box.
class _SlashRow extends StatelessWidget {
  const _SlashRow({required this.onPick});

  final ValueChanged<TavernSlash> onPick;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    String label(TavernSlash c) => switch (c) {
      TavernSlash.narrate => l10n.tavernNarrate,
      TavernSlash.sendOnly => l10n.tavernSendOnly,
      TavernSlash.continueReply => l10n.tavernContinueReply,
      TavernSlash.regenerate => l10n.tavernRegenerate,
      TavernSlash.impersonate => l10n.tavernWriteForMe,
    };
    return _TrayRow(
      child: HorizontalEdgeFade(
        child: ListView.separated(
          key: const ValueKey('tavern-slash-row'),
          scrollDirection: Axis.horizontal,
          itemCount: TavernSlash.values.length,
          separatorBuilder: (_, _) => const SizedBox(width: _TrayRow.gap),
          itemBuilder: (context, i) {
            final c = TavernSlash.values[i];
            return CapsuleChoiceChip(
              key: ValueKey('tavern-slash-${c.word}'),
              label: '/${c.word} ${label(c)}',
              selected: false,
              onSelected: () => onPick(c),
            );
          },
        ),
      ),
    );
  }
}

/// The capsules above the composer (§6): 快速回复 (tap sends, long-press puts
/// it in the box), the card's script buttons, then 掷骰.
class _QuickReplyRow extends StatelessWidget {
  const _QuickReplyRow({
    this.members = const [],
    this.onSpeak,
    this.directed = const [],
    this.onDirected,
    this.onDirectedSend,
    required this.replies,
    required this.onSend,
    required this.onEdit,
    this.scripts = const [],
    this.scriptCalls,
    this.onScriptButton,
    required this.onDice,
    required this.onAll,
  });

  final List<TavernRunnableScript> scripts;
  final TavernCanvasCalls? scriptCalls;
  final void Function(String scriptId, String name)? onScriptButton;

  /// A group's members, before all else: a tap has that one speak next.
  final List<(String, String)> members;
  final ValueChanged<String>? onSpeak;

  /// The director's suggestions, first: a tap puts one in the box; a long
  /// press sends it as it is (docs/design/roleplay.md).
  final List<String> directed;
  final ValueChanged<String>? onDirected;
  final ValueChanged<String>? onDirectedSend;

  final List<String> replies;
  final ValueChanged<String> onSend;
  final ValueChanged<String> onEdit;
  final VoidCallback onDice;

  /// 全部, last in the row while there are replies: every one, whole.
  final VoidCallback onAll;

  /// The first line, kept short enough for a capsule.
  static String _label(String reply) {
    final line = reply.trim().split('\n').first;
    return line.characters.length > 16 ? '${line.characters.take(16)}…' : line;
  }

  @override
  Widget build(BuildContext context) {
    final calls = scriptCalls;
    Widget row() {
      final live = calls?.liveButtons.value ?? const <String, List<String>>{};
      return _row([
        for (final s in scripts)
          if (s.buttonsEnabled)
            for (final b in live[tavernScriptKey(s.owner)] ?? tavernScriptButtons(s)) (tavernScriptKey(s.owner), b),
        for (final b in calls?.hostButtons.value ?? const <({String id, String label})>[])
          ('$tavernHostButtonPrefix${b.id}', b.label),
      ]);
    }

    if (calls == null) return row();
    return ListenableBuilder(
      listenable: Listenable.merge([calls.liveButtons, calls.hostButtons]),
      builder: (context, _) => row(),
    );
  }

  Widget _row(List<(String, String)> scriptButtons) => _TrayRow(
    child: HorizontalEdgeFade(
      child: ListView.separated(
        key: const ValueKey('tavern-quick-replies'),
        scrollDirection: Axis.horizontal,
        itemCount: members.length + directed.length + replies.length + scriptButtons.length + (replies.isEmpty ? 1 : 2),
        separatorBuilder: (_, _) => const SizedBox(width: _TrayRow.gap),
        // The director's suggestions arrive whenever it has them: each new
        // one fades in, a beat after the one before it.
        itemBuilder: (context, i) => i < members.length
            ? CapsuleChoiceChip(
                key: ValueKey('tavern-speak-${members[i].$1}'),
                icon: AppIcons.mention,
                label: members[i].$2,
                selected: false,
                onSelected: () => onSpeak?.call(members[i].$1),
              )
            : _directedOrReply(context, i - members.length, scriptButtons),
      ),
    ),
  );

  Widget _directedOrReply(BuildContext context, int at, List<(String, String)> scriptButtons) => at < directed.length
      ? TavernArrive(
          key: ValueKey(('tavern-directed-arrive', at, directed[at])),
          index: at,
          child: GestureDetector(
            onLongPress: onDirectedSend == null ? null : () => onDirectedSend!(directed[at]),
            child: CapsuleChoiceChip(
              key: ValueKey('tavern-directed-$at'),
              icon: AppIcons.askAi,
              label: _label(directed[at]),
              selected: false,
              onSelected: () => onDirected?.call(directed[at]),
            ),
          ),
        )
      : _item(context, at - directed.length, scriptButtons);

  Widget _item(BuildContext context, int i, List<(String, String)> scriptButtons) {
    if (i < replies.length) {
      return GestureDetector(
        key: ValueKey('tavern-qr-$i'),
        onLongPress: () => onEdit(replies[i]),
        child: CapsuleChoiceChip(label: _label(replies[i]), selected: false, onSelected: () => onSend(replies[i])),
      );
    }
    final at = i - replies.length;
    if (at < scriptButtons.length) {
      final (script, name) = scriptButtons[at];
      return CapsuleChoiceChip(
        key: ValueKey('tavern-script-button-$at'),
        icon: AppIcons.code,
        label: _label(name),
        selected: false,
        onSelected: () => onScriptButton?.call(script, name),
      );
    }
    return at == scriptButtons.length
        ? CapsuleChoiceChip(
            key: const ValueKey('tavern-dice'),
            label: context.l10n.tavernDice,
            selected: false,
            onSelected: onDice,
          )
        : CapsuleChoiceChip(
            key: const ValueKey('tavern-qr-all'),
            label: context.l10n.tavernQuickRepliesAll,
            selected: false,
            onSelected: onAll,
          );
  }
}

/// Swiping a reply sideways steps through its alternatives: left for the next
/// (past the last on the newest reply, a new one, as › does), right for the
/// previous. The reply follows the finger a little and springs back.
class _SwipeToSwitch extends StatefulWidget {
  const _SwipeToSwitch({
    super.key,
    required this.enabled,
    required this.canPrevious,
    required this.canNext,
    required this.onSwitch,
    required this.child,
  });

  final bool enabled;
  final bool canPrevious;
  final bool canNext;
  final ValueChanged<int> onSwitch;
  final Widget child;

  @override
  State<_SwipeToSwitch> createState() => _SwipeToSwitchState();
}

class _SwipeToSwitchState extends State<_SwipeToSwitch> {
  static const _distance = 64.0;
  static const _flick = 600.0;

  double _dx = 0;
  bool _dragging = false;

  void _update(DragUpdateDetails d) {
    final next = _dx + d.delta.dx;
    setState(() {
      _dragging = true;
      _dx = next.clamp(widget.canNext ? -160.0 : 0.0, widget.canPrevious ? 160.0 : 0.0);
    });
  }

  void _end(DragEndDetails d) {
    final v = d.primaryVelocity ?? 0;
    if (widget.canNext && (_dx <= -_distance || v <= -_flick)) {
      widget.onSwitch(1);
    } else if (widget.canPrevious && (_dx >= _distance || v >= _flick)) {
      widget.onSwitch(-1);
    }
    setState(() {
      _dragging = false;
      _dx = 0;
    });
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.translucent,
    onHorizontalDragUpdate: widget.enabled ? _update : null,
    onHorizontalDragEnd: widget.enabled ? _end : null,
    onHorizontalDragCancel: widget.enabled
        ? () => setState(() {
            _dragging = false;
            _dx = 0;
          })
        : null,
    child: AnimatedContainer(
      duration: _dragging ? Duration.zero : AppMotion.of(context, AppMotion.standard),
      curve: AppMotion.std,
      // Half the finger's travel: it gives, but stays readable.
      transform: Matrix4.translationValues(_dx / 2, 0, 0),
      child: widget.child,
    ),
  );
}

/// 「模型看不到这条」 under a hidden message.
class _HiddenTag extends StatelessWidget {
  const _HiddenTag({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = DshColors.of(context).textTertiary;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(AppIcons.hideSecret, size: 14, color: color),
        const SizedBox(width: 4),
        Text(context.l10n.tavernHiddenFromModel, style: theme.textTheme.labelSmall?.copyWith(color: color)),
      ],
    );
  }
}

/// Under a marked message: a bookmark and 书签.
class _BookmarkTag extends StatelessWidget {
  const _BookmarkTag({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = theme.colorScheme.primary.withValues(alpha: 0.8);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(AppIcons.bookmarkActive, size: 14, color: color),
        const SizedBox(width: 4),
        Text(context.l10n.tavernBookmarks, style: theme.textTheme.labelSmall?.copyWith(color: color)),
      ],
    );
  }
}

/// ‹ 2/5 ›: the previous and next alternative; past the last one (on the last
/// reply) › writes a new one.
/// The story, with 舞台 at its right when there is room for both.
Widget _beside(Widget? stage, Widget story) => stage == null
    ? story
    : Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: story),
          SizedBox(width: _TavernChatPageState._stageWidth, child: stage),
        ],
      );

/// Depth is relative to the newest visible non-system floor; older pages
/// prepended above the window do not shift any floor already shown.
final tavernDisplayDepthsProvider = NotifierProvider.autoDispose.family<TavernDisplayDepths, Map<String, int?>, String>(
  (chatId) => TavernDisplayDepths(),
);

class TavernDisplayDepths extends Notifier<Map<String, int?>> {
  @override
  Map<String, int?> build() => const {};

  void update(List<TavernMessage> messages) {
    final depths = <String, int?>{};
    var depth = 0;
    for (final m in messages.reversed) {
      depths[m.nodeId] = m.hidden || m.role == TavernRole.system ? null : depth++;
    }
    state = depths;
  }
}

/// The selected preset is shared by all the chat's mounted display passes.
/// Compare its actual data on catalog changes: the same id may be edited, and
/// binding another chat or editing an unused preset leaves this one alone.
final _displayPresetProvider = FutureProvider.autoDispose.family<String?, String>((ref, chatId) async {
  final tavern = ref.watch(tavernProvider);
  final selection = await ref.watch(tavernPresetSelectionProvider(chatId).future);
  if (selection.effectivePresetId case final id?) {
    final preset = await tavern.preset(id);
    return jsonEncode([id, preset?.raw]);
  }
  if (selection.source == PresetSelectionSource.chatInline || selection.source == PresetSelectionSource.globalInline) {
    return jsonEncode((await tavern.readSettings(chatId: chatId))['preset']);
  }
  return null;
});

/// A message as shown: its text through the display regex of the card, the
/// preset and the library, never stored. Falls back to stored text until ready.
final tavernShownTextProvider = FutureProvider.autoDispose.family<String, (String, String, String)>((ref, key) async {
  final (chatId, nodeId, text) = key;
  ref.watch(tavernDisplayRulesProvider);
  final tavern = ref.watch(tavernProvider);
  final queue = ref.watch(_displayQueueProvider);
  try {
    await ref.watch(_displayPresetProvider(chatId).selectAsync((preset) => preset));
  } on Object {
    // Display can still succeed if catalog metadata is temporarily unavailable.
  }
  if (!ref.mounted) return text;
  // Its row gone before its turn came: nothing to show it in, so no pass and
  // no frame waited for.
  return queue.run(alive: () => ref.mounted, orElse: text, () async {
    final positions = tavernDisplayDepthsProvider(chatId);
    while (ref.mounted) {
      final initial = ref.read(positions);
      final known = initial.containsKey(nodeId);
      final depth = initial[nodeId];
      final shown = await tavern.displayText(chatId, nodeId: nodeId, text: text, depth: depth);
      if (!ref.mounted || shown.superseded) return text;
      if (shown.depthLimits.isEmpty) return shown.text;
      // The path can move while the worker is formatting this floor. Publish
      // only a result whose rules still apply to the floor at its new depth.
      // With no entry, the engine inferred a depth from its own path.
      bool reusable(Map<String, int?> depths) =>
          !depths.containsKey(nodeId) || (known && shown.sameDepth(depth, depths[nodeId]));
      if (!reusable(ref.read(positions))) continue;
      ref.watch(positions.select(reusable));
      return shown.text;
    }
    return text;
  });
});

/// Display passes one at a time, a frame between: a page of messages asking
/// at once would run theirs back to back on this thread (the engine's), a
/// freeze of their sum.
final _displayQueueProvider = Provider<_DisplayQueue>((ref) => _DisplayQueue());

class _DisplayQueue {
  Future<void> _tail = Future<void>.value();
  int _queued = 0;

  /// No pass waiting or running.
  bool get idle => _queued == 0;

  Future<T> run<T>(Future<T> Function() job, {required bool Function() alive, required T orElse}) async {
    final behind = _queued > 0 ? _tail : null;
    _queued++;
    final done = Completer<void>();
    _tail = done.future;
    try {
      if (behind != null) {
        await behind;
        if (!alive()) return orElse;
        await SchedulerBinding.instance.endOfFrame;
      }
      if (!alive()) return orElse;
      return await job();
    } finally {
      _queued--;
      done.complete();
    }
  }
}

/// The message gone to: a soft wash of the accent for a moment.
class _JumpMark extends StatelessWidget {
  const _JumpMark({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.08),
      borderRadius: BorderRadius.circular(AppShape.lg),
    ),
    child: child,
  );
}

/// A reply's tool turns, oldest first: each its dice and what it asks to
/// remember. Null when there are none.
Widget? _toolStrips(
  String nodeId,
  List<TavernToolTurnView> tools, {
  void Function(TavernMemoryProposalSnapshot proposal, TavernMemoryDecision decision)? onDecide,
  void Function(TavernMemoryIntent intent)? onRetry,
}) {
  if (tools.isEmpty) return null;
  Widget strip(TavernToolTurnView view, Key key) => TavernToolStrip(
    key: key,
    view: view,
    onDecide: (proposal, decision) => onDecide?.call(proposal, decision),
    onRetry: (intent) => onRetry?.call(intent),
  );
  final key = ValueKey('tavern-tools-$nodeId');
  if (tools case [final only]) return strip(only, key);
  return Column(
    key: key,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [for (final view in tools) strip(view, ValueKey('tavern-tools-${view.turn.logicalTurnId}'))],
  );
}

/// [message]'s text as [tavernShownTextProvider] shows it.
class _Shown extends ConsumerWidget {
  const _Shown({required this.chatId, required this.message, this.indent = false});

  final String chatId;
  final TavernMessage message;

  /// 小说's paragraph indent.
  final bool indent;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Expression markers ([表情:x]) pick her picture; they are not words.
    // Only the text: a pass that changed nothing builds nothing again.
    final display = tavernShownTextProvider((chatId, message.nodeId, message.text));
    final shown = tavernStripMarkers(ref.watch(display.select((d) => d.value ?? message.text)));
    Widget text(String markdown) =>
        MarkdownBody(text: indent ? tavernIndentParagraphs(markdown) : markdown, selectable: false);
    // HTML in it: those parts in islands of their own (酒馆设置 › 显示);
    // component tags (<dsh-letter>…) as cards, either way.
    final parts = tavernParts(
      shown,
      islands: _IslandsScope.of(context) ?? ref.watch(tavernSettingsProvider.select((s) => s.islands)),
    );
    if (parts case [TavernTextPart()]) return text(shown);
    // Islands wait for the display pass: one built from the raw text would
    // be thrown away (a web page loaded twice) when it comes.
    final settled = ref.watch(display.select((d) => d.hasValue || d.hasError));
    final island = ref.watch(tavernIslandBuilderProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (index, part) in parts.indexed)
          switch (part) {
            TavernTextPart(:final markdown) => text(markdown),
            TavernIslandPart() when !settled => const SizedBox.shrink(),
            TavernIslandPart(:final html) => Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: TavernIslandMessage(part: index, chatId: chatId, message: message, child: island(html)),
            ),
            TavernComponentPart(:final component) => Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: TavernComponentView(component: component),
            ),
          },
      ],
    );
  }
}

/// Your line in the bubble layout: the app's bubble, with the story's
/// Markdown and colours inside (your *actions* in italics, as hers are).
class _YourLine extends StatelessWidget {
  const _YourLine({required this.child});

  /// The line, as shown.
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final surfaces = DshSurfaces.of(context);
    final theme = Theme.of(context);
    return Align(
      alignment: Alignment.centerRight,
      child: LayoutBuilder(
        builder: (context, constraints) => ConstrainedBox(
          constraints: BoxConstraints(maxWidth: constraints.maxWidth * 0.82),
          child: DecoratedBox(
            decoration: ShapeDecoration(color: surfaces.userBubble, shape: AppShape.bubble),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              // The bubble's own text colour for the narration.
              child: Theme(
                data: theme.copyWith(colorScheme: theme.colorScheme.copyWith(onSurface: surfaces.onUserBubble)),
                child: child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// An older reply's alternatives, as a count: switched by swiping.
class _AlternativesCount extends StatelessWidget {
  const _AlternativesCount({required this.message});

  final TavernMessage message;

  @override
  Widget build(BuildContext context) => Text(
    '${message.siblingIndex + 1}/${message.siblingCount}',
    key: ValueKey('tavern-alt-${message.nodeId}'),
    style: AppType.tabular(Theme.of(context).textTheme.labelSmall!.copyWith(color: DshColors.of(context).textTertiary)),
  );
}

class _Alternatives extends StatelessWidget {
  const _Alternatives({required this.message, required this.last, required this.busy, required this.onSibling});

  /// Each key's box and its glyph: as the VN box's own keys.
  static const _key = 32.0;
  static const _glyph = 18.0;

  final TavernMessage message;
  final bool last;
  final bool busy;
  final ValueChanged<int> onSibling;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final dsh = DshColors.of(context);
    final style = AppType.tabular(Theme.of(context).textTheme.labelSmall!.copyWith(color: dsh.textTertiary));
    final atEnd = message.siblingIndex >= message.siblingCount - 1;
    final canNext = !atEnd || last;
    Widget key(Key key, String tooltip, IconData icon, VoidCallback? onPressed) => IconButton(
      key: key,
      tooltip: tooltip,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: _key, height: _key),
      // The box is the key: no wider tap target around it to throw the row off.
      style: IconButton.styleFrom(tapTargetSize: MaterialTapTargetSize.shrinkWrap),
      iconSize: _glyph,
      color: dsh.textTertiary,
      onPressed: onPressed,
      icon: Icon(icon),
    );
    // The keys' own air would indent the row; line its ‹ up with the text.
    return Transform.translate(
      offset: const Offset(-(_key - _glyph) / 2, 0),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          // One version: nothing to page through, only ↻.
          if (message.siblingCount > 1) ...[
            key(
              const ValueKey('tavern-prev'),
              l10n.tavernPrevious,
              AppIcons.keyLeft,
              busy || message.siblingIndex == 0 ? null : () => onSibling(-1),
            ),
            Text('${message.siblingIndex + 1}/${message.siblingCount}', style: style),
          ],
          key(
            const ValueKey('tavern-next'),
            atEnd ? l10n.tavernRegenerate : l10n.tavernNext,
            atEnd ? AppIcons.regenerate : AppIcons.keyRight,
            busy || !canNext ? null : () => onSibling(1),
          ),
        ],
      ),
    );
  }
}

/// From this many messages on, deleting asks first; fewer go at once.
const tavernDeleteAskFrom = 10;

/// How long a deletion's 撤销 stays up.
const tavernUndoWindow = Duration(seconds: 6);

/// What has arrived of the reply being written.
typedef _Streamed = ({String text, String reasoning});

const _Streamed _nothing = (text: '', reasoning: '');

/// The reply being written, rebuilt alone as each piece arrives: its text
/// as [live] shows it, through the display regex.
class _StreamingReply extends StatefulWidget {
  const _StreamingReply({
    super.key,
    required this.stream,
    required this.live,
    required this.thinking,
    this.indent = false,
    this.speaker,
    this.lead = '',
  });

  /// A group: who is writing it, over it.
  final String? speaker;
  final String lead;

  /// 小说's paragraph indent, as the reply will have once written.
  final bool indent;

  final ValueListenable<_Streamed> stream;
  final TavernLiveDisplay live;

  /// How long the model has thought, beside the pill.
  final ValueListenable<int?> thinking;

  @override
  State<_StreamingReply> createState() => _StreamingReplyState();
}

class _StreamingReplyState extends State<_StreamingReply> {
  late final ValueNotifier<({String reasoning, bool active})> _reasoning;
  late final ValueNotifier<bool> _waiting;
  final _thinkingUrgent = ValueNotifier<int>(0);
  late _ThinkingClock _clock = _ThinkingClock(seconds: widget.thinking);

  @override
  void initState() {
    super.initState();
    final (:text, :reasoning) = widget.stream.value;
    _reasoning = ValueNotifier((reasoning: reasoning, active: text.isEmpty));
    _waiting = ValueNotifier(text.isEmpty && reasoning.isEmpty);
    widget.stream.addListener(_syncStream);
  }

  @override
  void didUpdateWidget(_StreamingReply old) {
    super.didUpdateWidget(old);
    if (old.stream != widget.stream) {
      old.stream.removeListener(_syncStream);
      widget.stream.addListener(_syncStream);
      _syncStream();
    }
    if (old.thinking != widget.thinking) {
      _clock = _ThinkingClock(seconds: widget.thinking);
      _thinkingUrgent.value++;
    }
  }

  void _syncStream() {
    final (:text, :reasoning) = widget.stream.value;
    final waiting = text.isEmpty && reasoning.isEmpty;
    if (_waiting.value != waiting) _waiting.value = waiting;
    final next = (reasoning: reasoning, active: text.isEmpty);
    final prev = _reasoning.value;
    if (prev != next) {
      // Flush immediately when the pill appears/disappears or thinking hands
      // off to body text; mid-reasoning deltas throttle through _EveryBeat.
      final urgent = prev.reasoning.isEmpty != next.reasoning.isEmpty || prev.active != next.active;
      _reasoning.value = next;
      if (urgent) _thinkingUrgent.value++;
    }
  }

  @override
  void dispose() {
    widget.stream.removeListener(_syncStream);
    _reasoning.dispose();
    _waiting.dispose();
    _thinkingUrgent.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Its words are laid out again at most every 50 ms, not with each piece
    // ([live] passes the text on as it comes while the display regex changes
    // nothing): a long reply is not parsed again a hundred times.
    final words = _EveryBeat(
      listenable: widget.live,
      builder: (context) {
        final shown = widget.live.shown;
        if (shown.isEmpty) return const SizedBox.shrink();
        // Component tags turn into cards once the reply is in; while it is
        // written, only their words.
        return MarkdownBody(
          text: widget.indent
              ? tavernIndentParagraphs(tavernComponentTagsOut(tavernStripMarkers(shown)))
              : tavernComponentTagsOut(tavernStripMarkers(shown)),
          streaming: true,
          selectable: false,
        );
      },
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (widget.speaker case final who? when who.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(
              who,
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: tavernNameColor(context, who, lead: widget.lead),
                fontWeight: FontWeight.w600,
                fontFamily: tavernNameFont(context),
              ),
            ),
          ),
        // Body tokens never mutate _reasoning once text.isNotEmpty, and the
        // cached _clock keeps ThinkingPill's header memoization intact.
        _EveryBeat(
          listenable: _reasoning,
          immediate: _thinkingUrgent,
          builder: (context) {
            final (:reasoning, :active) = _reasoning.value;
            if (reasoning.isEmpty) return const SizedBox.shrink();
            return ThinkingPill(
              reasoning: reasoning,
              active: active,
              streaming: true,
              meta: _clock,
            );
          },
        ),
        ValueListenableBuilder<bool>(
          valueListenable: _waiting,
          child: words,
          builder: (context, waiting, child) =>
              waiting ? const Align(alignment: Alignment.centerLeft, child: TypingIndicator()) : child!,
        ),
      ],
    );
  }
}

/// Builds again when [listenable] changes, at most once every [beat]; the
/// last change always gets its build. Changes on [immediate] bypass the beat.
class _EveryBeat extends StatefulWidget {
  const _EveryBeat({required this.listenable, this.immediate, required this.builder});

  static const beat = Duration(milliseconds: 50);

  final Listenable listenable;
  final Listenable? immediate;
  final WidgetBuilder builder;

  @override
  State<_EveryBeat> createState() => _EveryBeatState();
}

class _EveryBeatState extends State<_EveryBeat> {
  Timer? _resting;
  bool _missed = false;

  @override
  void initState() {
    super.initState();
    widget.listenable.addListener(_changed);
    widget.immediate?.addListener(_flushNow);
  }

  @override
  void didUpdateWidget(_EveryBeat old) {
    super.didUpdateWidget(old);
    if (old.listenable != widget.listenable) {
      old.listenable.removeListener(_changed);
      widget.listenable.addListener(_changed);
    }
    if (old.immediate != widget.immediate) {
      old.immediate?.removeListener(_flushNow);
      widget.immediate?.addListener(_flushNow);
    }
  }

  void _flushNow() {
    _resting?.cancel();
    _resting = null;
    _missed = false;
    setState(() {});
  }

  void _changed() {
    if (_resting != null) {
      _missed = true;
      return;
    }
    setState(() {});
    _resting = Timer(_EveryBeat.beat, () {
      _resting = null;
      if (_missed && mounted) {
        _missed = false;
        _changed();
      }
    });
  }

  @override
  void dispose() {
    widget.listenable.removeListener(_changed);
    widget.immediate?.removeListener(_flushNow);
    _resting?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context);
}

/// How long the model has thought: from the first second, after the label;
/// it stops counting when the reply starts and stays until the reply is in.
class _ThinkingClock extends StatelessWidget {
  const _ThinkingClock({required this.seconds});

  final ValueListenable<int?> seconds;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: seconds,
    builder: (context, seconds, _) => switch (seconds) {
      final s? when s > 0 => Row(
        key: const ValueKey('tavern-thinking-clock'),
        mainAxisSize: MainAxisSize.min,
        children: [
          const StreamDot(),
          Text(context.l10n.tavernThinkingSeconds(s), style: StreamRow.detail(context)),
        ],
      ),
      _ => const SizedBox.shrink(),
    },
  );
}

/// The header or the bottom of the chat, stepping aside while [hidden]: the
/// header slides up, the bottom folds away, so the story has the room.
class _Chrome extends StatelessWidget {
  const _Chrome({super.key, required this.hidden, required this.child, this.top = false});

  final ValueListenable<bool> hidden;
  final Widget child;
  final bool top;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: hidden,
    child: child,
    builder: (context, hidden, child) {
      final duration = AppMotion.of(context, AppMotion.standard);
      final shown = AnimatedOpacity(opacity: hidden ? 0 : 1, duration: duration, child: child);
      return IgnorePointer(
        ignoring: hidden,
        child: top
            ? AnimatedSlide(offset: hidden ? const Offset(0, -1.2) : Offset.zero, duration: duration, child: shown)
            : ClipRect(
                child: AnimatedAlign(
                  alignment: Alignment.topCenter,
                  heightFactor: hidden ? 0 : 1,
                  duration: duration,
                  curve: AppMotion.std,
                  child: shown,
                ),
              ),
      );
    },
  );
}

/// Over the composer while no DeepSeek key is set: what is missing, and where
/// it goes.
class _KeyMissing extends StatelessWidget {
  const _KeyMissing({required this.onAdd});

  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: GlassSurface(
        key: const ValueKey('tavern-key-missing'),
        tier: GlassTier.card,
        borderRadius: AppShape.radiusLg,
        padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
        child: Row(
          children: [
            Icon(AppIcons.noApiKey, size: 18, color: dsh.textTertiary),
            const SizedBox(width: 10),
            Expanded(child: Text(l10n.tavernKeyMissing, style: theme.textTheme.bodySmall)),
            TextButton(onPressed: onAdd, child: Text(l10n.tavernKeyMissingAction)),
          ],
        ),
      ),
    );
  }
}

/// A place over the composer for [child] when there is one: its room opens
/// and folds away again ([AppMotion.standard]) instead of the box jumping.
class _Slot extends StatelessWidget {
  const _Slot({required this.child});

  final Widget? child;

  @override
  Widget build(BuildContext context) => SmoothSize(
    duration: AppMotion.of(context, AppMotion.standard),
    curve: AppMotion.std,
    alignment: Alignment.bottomCenter,
    child: child ?? const SizedBox(width: double.infinity),
  );
}

/// The last turn's error over the composer, with 「重试」 when it can retry;
/// or, [calm], how it ended (cut short, filtered) with the way on.
class _ErrorSlot extends StatelessWidget {
  const _ErrorSlot({required this.error, this.calm = false, required this.action, required this.onDismiss});

  final String? error;
  final bool calm;
  final ({String label, VoidCallback onPressed})? action;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) => SmoothSize(
    duration: AppMotion.of(context, AppMotion.standard),
    curve: AppMotion.std,
    alignment: Alignment.bottomCenter,
    child: error == null
        ? const SizedBox(width: double.infinity)
        : Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: calm
                ? _Notice(message: error!, action: action, onDismiss: onDismiss)
                : ErrorBanner(
                    key: const ValueKey('tavern-error'),
                    message: error!,
                    onDismiss: onDismiss,
                    action: action,
                  ),
          ),
  );
}

/// A word over the composer that is not an error: quiet glass, as
/// [_KeyMissing], with its button and a way to put it away.
class _Notice extends StatelessWidget {
  const _Notice({required this.message, required this.action, required this.onDismiss});

  final String message;
  final ({String label, VoidCallback onPressed})? action;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final dsh = DshColors.of(context);
    final theme = Theme.of(context);
    final words = Text(message, style: theme.textTheme.bodySmall);
    return GlassSurface(
      key: const ValueKey('tavern-notice'),
      tier: GlassTier.card,
      borderRadius: AppShape.radiusLg,
      padding: const EdgeInsets.fromLTRB(14, 6, 2, 6),
      child: Row(
        children: [
          Icon(AppIcons.info, size: 18, color: dsh.textTertiary),
          const SizedBox(width: 10),
          Expanded(
            child: switch (action) {
              null => words,
              final action => LayoutBuilder(
                builder: (context, box) {
                  final button = TextButton(onPressed: action.onPressed, child: Text(action.label));
                  // Beside the words while they keep over half the row; under
                  // them when a long label on a narrow screen or in large text
                  // would squeeze them into a column of short lines.
                  final label = TextPainter(
                    text: TextSpan(text: action.label, style: theme.textTheme.labelLarge),
                    textDirection: Directionality.of(context),
                    textScaler: MediaQuery.textScalerOf(context),
                    maxLines: 1,
                  )..layout();
                  final beside = box.maxWidth - (label.width + 24) >= box.maxWidth * 0.55;
                  label.dispose();
                  if (beside) {
                    return Row(
                      children: [
                        Expanded(child: words),
                        button,
                      ],
                    );
                  }
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: SizedBox(width: double.infinity, child: words),
                      ),
                      button,
                    ],
                  );
                },
              ),
            },
          ),
          IconButton(
            onPressed: onDismiss,
            tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
            icon: Icon(AppIcons.close, size: 16, color: dsh.textTertiary),
          ),
        ],
      ),
    );
  }
}

/// How long a pause in 小说 starts a new chapter.
const tavernChapterGap = Duration(hours: 6);

/// A chapter's start in 小说: a hairline each side of when it picks up.
class TavernChapterBreak extends StatelessWidget {
  const TavernChapterBreak({super.key, required this.at});

  final DateTime at;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dsh = DshColors.of(context);
    final now = DateTime.now();
    final hm = '${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}';
    final day = at.year == now.year ? context.l10n.monthDay(at) : '${at.year}/${at.month}/${at.day}';
    final line = Expanded(child: Divider(color: dsh.textTertiary.withValues(alpha: 0.3), height: 1));
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 18),
      child: Row(
        children: [
          line,
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Text(
              '$day $hm',
              style: AppType.tabular(theme.textTheme.labelSmall!.copyWith(color: dsh.textTertiary)),
            ),
          ),
          line,
        ],
      ),
    );
  }
}
