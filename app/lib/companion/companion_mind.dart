// What she thinks with on the phone: one model behind one address. Her persona,
// memory and tools stay on this phone whichever it is; only the model round
// goes there. Loaded, saved and given its key by SettingsController.

import 'dart:math';

import 'package:dsh_client/dsh_client.dart' show ProviderApi;

export 'package:dsh_client/dsh_client.dart' show ProviderApi;
import 'package:flutter/foundation.dart' show immutable, mapEquals;

import '../phone/operator/phone_operator_config.dart' show phoneOperatorEndpoint;

/// The DeepSeek models she can talk with, cheapest first.
const companionLightModels = ['deepseek-flash', 'deepseek-v4-pro'];

/// The two formats her model round can go out in.
bool companionSpeaks(ProviderApi? api) => api == ProviderApi.anthropicMessages || api == ProviderApi.openaiCompletions;

@immutable
class CompanionMind {
  const CompanionMind({
    required this.provider,
    required this.service,
    required this.label,
    required this.api,
    required this.baseUrl,
    required this.model,
    this.readsImages = false,
    this.headers = const {},
    this.keyRef,
    this.apiKey = '',
  });

  /// DeepSeek's own, with the key from 设置: what she has until the person picks another.
  const CompanionMind.deepseek({this.apiKey = '', this.model = 'deepseek-flash'})
    : provider = 'deepseek',
      service = 'DeepSeek',
      label = model,
      api = ProviderApi.anthropicMessages,
      baseUrl = 'https://api.deepseek.com/anthropic',
      readsImages = false,
      headers = const {},
      keyRef = null;

  /// How receipts name the service: `deepseek`, the engine provider's route, or the address's host.
  final String provider;

  /// The service and the model as the person reads them.
  final String service, label;

  /// One she speaks ([companionSpeaks]).
  final ProviderApi api;
  final String baseUrl, model;

  /// She may look at the person's photos with it. DeepSeek's own models look
  /// through the picture model chosen for 陪你看屏幕 instead.
  final bool readsImages;
  final Map<String, String> headers;

  /// The provider of this phone's engine whose key this is (`ProviderKeyVault`);
  /// null when the key is DeepSeek's or was typed for her.
  final String? keyRef;
  final String apiKey;

  /// DeepSeek's own service, in either format: it thinks unless told not to.
  bool get deepSeek => Uri.parse(baseUrl).host == 'api.deepseek.com';

  /// A typed address may need no key (a model on the person's own computer).
  bool get configured => apiKey.trim().isNotEmpty || (keyRef == null && !deepSeek);

  Uri get endpoint => phoneOperatorEndpoint(api, baseUrl)!;

  /// What to allow for a reply of [tokens]: another service's model may think
  /// out of the same allowance before it speaks.
  int allowance(int tokens) => deepSeek ? tokens : max(tokens, 4096);

  CompanionMind copyWith({ProviderApi? api, String? baseUrl, Map<String, String>? headers, String? apiKey}) =>
      CompanionMind(
        provider: provider,
        service: service,
        label: label,
        api: api ?? this.api,
        baseUrl: baseUrl ?? this.baseUrl,
        model: model,
        readsImages: readsImages,
        headers: headers ?? this.headers,
        keyRef: keyRef,
        apiKey: apiKey ?? this.apiKey,
      );

  /// For the secure storage, which may hold the key and headers: a borrowed
  /// key stays with its provider.
  Map<String, Object?> toJson() => {
    'provider': provider,
    'service': service,
    'label': label,
    'api': api.wire,
    'baseUrl': baseUrl,
    'model': model,
    'readsImages': readsImages,
    'headers': headers,
    if (keyRef != null) 'keyRef': keyRef else 'apiKey': apiKey,
  };

  /// [providerKeys]: the keys of this phone's own engine, by provider.
  factory CompanionMind.fromJson(Map<String, Object?> json, Map<String, String> providerKeys) {
    final keyRef = json['keyRef'] as String?;
    return CompanionMind(
      provider: json['provider']! as String,
      service: json['service']! as String,
      label: json['label']! as String,
      api: ProviderApi.fromWire(json['api']! as String)!,
      baseUrl: json['baseUrl']! as String,
      model: json['model']! as String,
      readsImages: json['readsImages']! as bool,
      headers: (json['headers']! as Map).cast<String, String>(),
      keyRef: keyRef,
      apiKey: keyRef == null ? json['apiKey']! as String : providerKeys[keyRef] ?? '',
    );
  }

  Object get _fields => (provider, service, label, api, baseUrl, model, readsImages, keyRef, apiKey);

  @override
  bool operator ==(Object other) =>
      other is CompanionMind && other._fields == _fields && mapEquals(other.headers, headers);

  @override
  int get hashCode => _fields.hashCode;
}
