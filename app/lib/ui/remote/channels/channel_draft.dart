// What the channel form holds while it is being filled: every field, the
// preset it was last filled from (a hint only: nothing is locked by it), and
// a signature to tell whether anything changed.

import 'dart:convert';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/widgets.dart';

import '../../../state/model_channels_state.dart';
import '../../../state/providers_state.dart' show normalizeProviderKey;
import '../../common/masked_text_controller.dart';

/// One address of the channel: a protocol and its base URL.
class EndpointDraft {
  EndpointDraft(this.protocol, String url) : url = TextEditingController(text: url);

  String protocol;
  final TextEditingController url;
  final key = UniqueKey();
}

/// One name = value pair (a header, an environment variable).
class PairDraft {
  PairDraft([String name = '', String value = ''])
    : name = TextEditingController(text: name),
      value = TextEditingController(text: value);

  final TextEditingController name;
  final TextEditingController value;
  final key = UniqueKey();

  void dispose() {
    name.dispose();
    value.dispose();
  }
}

class ChannelDraft extends ChangeNotifier {
  ChannelDraft(ModelChannel? channel) {
    if (channel == null) {
      fill(channelPresets.first);
    } else {
      preset = presetOf(channel);
      piProvider = channel.piProvider;
      _savedEndpoints = channel.endpoints;
      _savedPi = channel.piProvider;
      name.text = channel.name;
      note.text = channel.note;
      endpoints.addAll([for (final entry in channel.endpoints.entries) _endpoint(entry.key, entry.value)]);
      models = [...channel.models];
      for (final slot in channelModelSlots) {
        slots[slot]!.text = channel.modelSlots[slot] ?? '';
      }
      // A slot this form has no field for (a newer Host's) is saved back as it was.
      _otherSlots = {
        for (final entry in channel.modelSlots.entries)
          if (!channelModelSlots.contains(entry.key)) entry.key: entry.value,
      };
      authHeader = channel.authHeader;
      transport = channel.transport;
      fallbackIds.addAll(channel.fallbackIds);
      headers.addAll([for (final entry in channel.headers.entries) _pair(entry.key, entry.value)]);
      extraEnv.addAll([for (final entry in channel.extraEnv.entries) _pair(entry.key, entry.value)]);
    }
    for (final field in _fields) {
      field.addListener(notifyListeners);
    }
  }

  /// The preset the addresses match; null for an address of the person's own.
  ChannelPreset? preset;

  /// pi's own provider for the key: the matched preset's, or the saved
  /// channel's while its addresses are unchanged. Any other address is not it.
  String? piProvider;
  Map<String, String>? _savedEndpoints;
  String? _savedPi;
  var _otherSlots = const <String, String>{};
  final name = TextEditingController();
  final note = TextEditingController();
  final key = MaskedTextController();
  final endpoints = <EndpointDraft>[];
  var models = <String>[];
  final slots = {for (final slot in channelModelSlots) slot: TextEditingController()};
  var authHeader = 'auto';
  var transport = 'gateway';
  final fallbackIds = <String>{};
  final headers = <PairDraft>[];
  final extraEnv = <PairDraft>[];

  List<Listenable> get _fields => [name, note, key, ...slots.values];

  /// Fills the form from [preset] (null: an empty address of the person's own);
  /// what was typed for the name, key and note stays.
  void fill(ChannelPreset? preset) {
    final named = name.text.trim();
    if (named.isEmpty || named == this.preset?.name) name.text = preset?.name ?? '';
    this.preset = preset;
    piProvider = preset?.piProvider;
    _dropEndpoints();
    endpoints.addAll([
      if (preset == null)
        _endpoint('anthropic', '')
      else
        for (final entry in preset.endpoints.entries) _endpoint(entry.key, entry.value),
    ]);
    models = [...?preset?.models];
    notifyListeners();
  }

  EndpointDraft _endpoint(String protocol, String url) => EndpointDraft(protocol, url)..url.addListener(_addressEdited);

  void _addressEdited() {
    _rematch();
    notifyListeners();
  }

  /// Follows the addresses: an edited preset is an address of one's own, and
  /// one typed back to a preset's is that preset again.
  void _rematch() {
    final map = endpointMap;
    final match = presetOfEndpoints(map);
    if (_savedEndpoints case final saved? when mapEquals(map, saved)) {
      preset = match;
      piProvider = _savedPi;
    } else if (match != preset) {
      preset = match;
      piProvider = match?.piProvider;
    }
  }

  PairDraft _pair([String name = '', String value = '']) => PairDraft(name, value)
    ..name.addListener(notifyListeners)
    ..value.addListener(notifyListeners);

  void addEndpoint(String protocol) {
    endpoints.add(_endpoint(protocol, ''));
    _rematch();
    notifyListeners();
  }

  void removeEndpoint(EndpointDraft endpoint) {
    endpoints.remove(endpoint);
    endpoint.url.dispose();
    _rematch();
    notifyListeners();
  }

  void addPair(List<PairDraft> pairs) {
    pairs.add(_pair());
    notifyListeners();
  }

  void removePair(List<PairDraft> pairs, PairDraft pair) {
    pairs.remove(pair);
    pair.dispose();
    notifyListeners();
  }

  void edit(VoidCallback change) {
    change();
    _rematch();
    notifyListeners();
  }

  /// The protocols not yet given an address.
  List<String> get freeProtocols => [
    for (final protocol in channelProtocols)
      if (!endpoints.any((endpoint) => endpoint.protocol == protocol)) protocol,
  ];

  Map<String, String> get endpointMap => {for (final e in endpoints) e.protocol: e.url.text.trim()};

  String get typedKey => normalizeProviderKey(key.text);

  Map<String, String> get slotMap => {
    ..._otherSlots,
    for (final MapEntry(key: slot, value: field) in slots.entries)
      if (field.text.trim().isNotEmpty) slot: field.text.trim(),
  };

  static Map<String, String> pairsOf(List<PairDraft> pairs) => {
    for (final pair in pairs)
      if (pair.name.text.trim().isNotEmpty) pair.name.text.trim(): pair.value.text,
  };

  /// The name to save: what was typed, else the preset's, else the address's host.
  String get resolvedName {
    final typed = name.text.trim();
    if (typed.isNotEmpty) return typed;
    return preset?.name ?? channelHostOf(endpointMap) ?? endpointMap.values.firstOrNull ?? '';
  }

  /// The first address that is not well formed, by its protocol.
  String? get badEndpoint {
    for (final MapEntry(key: protocol, value: url) in endpointMap.entries) {
      if (url.isEmpty ? protocol != 'gemini' : Uri.tryParse(url)?.hasAuthority != true) return protocol;
    }
    return null;
  }

  String signature() => jsonEncode([
    name.text,
    note.text,
    key.text,
    [for (final e in endpoints) '${e.protocol}=${e.url.text}'],
    models,
    slotMap,
    authHeader,
    transport,
    fallbackIds.toList()..sort(),
    pairsOf(headers),
    pairsOf(extraEnv),
  ]);

  void _dropEndpoints() {
    for (final endpoint in endpoints) {
      endpoint.url.dispose();
    }
    endpoints.clear();
  }

  @override
  void dispose() {
    for (final field in _fields) {
      field.removeListener(notifyListeners);
    }
    name.dispose();
    note.dispose();
    key.dispose();
    for (final field in slots.values) {
      field.dispose();
    }
    _dropEndpoints();
    for (final pair in [...headers, ...extraEnv]) {
      pair.dispose();
    }
    super.dispose();
  }
}
