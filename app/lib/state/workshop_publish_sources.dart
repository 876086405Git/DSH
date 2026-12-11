import 'dart:async';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../companion/companion_float.dart' show companionFloatStoreProvider;
import '../companion/companion_pack.dart';
import '../pets/pet_library.dart';
import '../themes/theme_library.dart';
import '../themes/theme_pack.dart';
import '../workshop/workshop_models.dart';
import '../workshop/workshop_preview.dart';
import '../workshop/workshop_repository.dart';
import 'workshop_auth_state.dart';
import 'workshop_dependencies.dart';
import 'workshop_preferences.dart';
import 'workshop_publication.dart';

/// Recommended starter tags per Workshop kind (augmented by pack features for themes).
const workshopRecommendedTagsByKind = <String, List<String>>{
  'pet': ['像素', '萌宠', '动漫', '游戏', '原创', '桌面'],
  'companion': ['Live2D', '原创', '同人', '治愈', '赛博'],
  'theme': ['极简', '毛玻璃', '复古', '纸墨', '浅色', '深色'],
};

/// Infers a recommended controlled category and tag suggestions from a parsed
/// [ThemePack]'s surfaces, typography, palette, and text metadata.
({String category, List<String> tags}) inferThemeTaxonomy(ThemePack pack) {
  final text = [
    pack.name,
    pack.titleZh ?? '',
    pack.titleEn ?? '',
    pack.description,
    ...pack.tags,
  ].join(' ').toLowerCase();

  final isFandom = RegExp(r'同人|fandom|cosplay|二次元|死神|原神|崩坏|明日方舟|动漫|anime').hasMatch(text);
  final isRetro = RegExp(r'复古|终端|命令行|像素|怀旧|retro|terminal|crt|pixel|dos|matrix').hasMatch(text) ||
      pack.typography.uiFont == 'mono' ||
      pack.typography.readingFont == 'mono' ||
      pack.shapes.cornerStyle == ThemeCornerStyle.bevel;
  final isMinimal = pack.surfaces.preset == ThemeSurfacePreset.paper ||
      pack.surfaces.preset == ThemeSurfacePreset.flat ||
      pack.surfaces.preset == ThemeSurfacePreset.outlined ||
      RegExp(r'极简|纸墨|minimal|paper|ink').hasMatch(text);

  final String category;
  if (isFandom) {
    category = 'fandom';
  } else if (isRetro) {
    category = 'retro';
  } else if (isMinimal) {
    category = 'minimal';
  } else if (pack.surfaces.preset == ThemeSurfacePreset.glass) {
    category = 'glass';
  } else {
    category = 'other';
  }

  final tags = <String>[];
  void add(String value) {
    if (!tags.contains(value) && tags.length < 8) tags.add(value);
  }

  switch (pack.surfaces.preset) {
    case ThemeSurfacePreset.glass:
      add('毛玻璃');
    case ThemeSurfacePreset.paper:
      add('纸墨');
    case ThemeSurfacePreset.flat:
    case ThemeSurfacePreset.outlined:
      add('极简');
    case ThemeSurfacePreset.elevated:
      add('卡片');
  }
  if (isRetro) add('复古');
  if (pack.typography.readingFont == 'serif' || pack.typography.headingFont == 'serif') add('衬线');
  if (pack.typography.uiFont == 'mono' || pack.typography.readingFont == 'mono') add('等宽');
  if (pack.surfaces.backdropImage != null) add('壁纸');
  if (pack.surfaces.pattern != ThemeBackdropPattern.none) add('纹理');
  if (pack.referencedFonts.isNotEmpty) add('自定义字体');
  if (!pack.palette.light.isEmpty) add('浅色');
  if (!pack.palette.dark.isEmpty) add('深色');
  for (final fallback in workshopRecommendedTagsByKind['theme']!) {
    add(fallback);
  }
  return (category: category, tags: List.unmodifiable(tags));
}

class WorkshopPublishSource {
  const WorkshopPublishSource({required this.kind, required this.localId,
    this.name, this.titleZh, this.titleEn, this.description, this.tags = const [],
    this.suggestedCategory, this.suggestedTags = const [],
    this.author, this.license, this.source, this.preview, this.library, this.store, this.themeLibrary});

  factory WorkshopPublishSource.fromThemePack(ThemePack pack, {ThemeLibrary? themeLibrary}) {
    final inferred = inferThemeTaxonomy(pack);
    return WorkshopPublishSource(
      kind: 'theme',
      localId: pack.id,
      name: pack.name,
      titleZh: pack.titleZh,
      titleEn: pack.titleEn,
      description: pack.description,
      tags: List.unmodifiable(pack.tags),
      suggestedCategory: inferred.category,
      suggestedTags: inferred.tags,
      author: pack.author,
      license: pack.license,
      source: pack.source,
      themeLibrary: themeLibrary,
    );
  }

  final String kind, localId;
  final String? name, titleZh, titleEn, description, suggestedCategory, author, license, source;
  final List<String> tags;
  final List<String> suggestedTags;
  final WorkshopPreviewInput? preview;
  String? get previewSource => preview?.source;

  /// A picked file, unpacked on its own ([workshopFileStagerProvider]): the
  /// pet is packed from [library], the companion from [store], or the theme
  /// from [themeLibrary], instead of the person's own.
  final PetLibrary? library;
  final CompanionPackStore? store;
  final ThemeLibrary? themeLibrary;
  bool get fromFile => library != null || store != null || themeLibrary != null;

  List<String> get recommendedTags {
    final out = <String>[];
    for (final tag in [...suggestedTags, ...?workshopRecommendedTagsByKind[kind]]) {
      if (!out.contains(tag)) out.add(tag);
    }
    return List.unmodifiable(out);
  }

  WorkshopPublishSource withPreview(WorkshopPreviewInput? value) => WorkshopPublishSource(
    kind: kind, localId: localId, name: name, titleZh: titleZh, titleEn: titleEn,
    description: description, tags: tags, suggestedCategory: suggestedCategory,
    suggestedTags: suggestedTags, author: author, license: license, source: source, preview: value,
    library: library, store: store, themeLibrary: themeLibrary);

  WorkshopPublicationInput initialInput() {
    final candidate = switch (kind) {
      'pet' when localId.startsWith(userPetPrefix) => localId.substring(userPetPrefix.length),
      'theme' => publicThemeIdFor(localId),
      _ => '',
    };
    final prefillTitle = kind == 'pet' || kind == 'theme';
    final resolvedTitleZh = prefillTitle
        ? ((titleZh?.trim().isNotEmpty ?? false) ? titleZh!.trim() : (name ?? ''))
        : '';
    final resolvedTitleEn = prefillTitle
        ? ((titleEn?.trim().isNotEmpty ?? false) ? titleEn!.trim() : (name ?? ''))
        : '';
    final resolvedCategory = suggestedCategory != null && workshopCategoryValid(kind, suggestedCategory)
        ? suggestedCategory!
        : '';
    return WorkshopPublicationInput(
      id: workshopId(candidate) ? candidate : '',
      titleZh: resolvedTitleZh,
      titleEn: resolvedTitleEn,
      author: author ?? '',
      license: license ?? '',
      source: source ?? '',
      category: resolvedCategory,
      description: description?.trim() ?? '',
      tags: tags,
    );
  }
}

class WorkshopPublishSources {
  WorkshopPublishSources({List<WorkshopPublishSource> values = const [],
    Map<String, WorkshopException> issues = const {}, this.loading = false, this.generation = 0})
    : values = List.unmodifiable(values), issues = Map.unmodifiable(issues);
  final List<WorkshopPublishSource> values;
  final Map<String, WorkshopException> issues;
  final bool loading;
  final int generation;
}

final workshopSourcesLoaderProvider = Provider<Future<WorkshopPublishSources> Function()>((ref) {
  final pets = ref.watch(petLibraryProvider);
  final themes = ref.watch(themeLibraryProvider);
  final companion = ref.watch(companionFloatStoreProvider);
  return () async {
    final values = <WorkshopPublishSource>[], issues = <String, WorkshopException>{};
    try {
      for (final pet in await pets.list()) {
        values.add(WorkshopPublishSource(kind: 'pet', localId: pet.id, name: pet.name,
          author: pet.author, license: pet.license, source: pet.source));
      }
    } on Object catch (error) {
      issues['pet'] = workshopLocalError(error);
    }
    try {
      final store = await companion();
      if (await store.installed()) {
        final character = await store.character();
        values.add(WorkshopPublishSource(kind: 'companion', localId: 'companion',
          author: character.author, license: character.license, source: character.source));
      } else {
        issues['companion'] = const WorkshopException('workshop_companion_unavailable');
      }
    } on Object catch (error) {
      issues['companion'] = workshopLocalError(error);
    }
    try {
      for (final theme in await themes.list()) {
        values.add(WorkshopPublishSource.fromThemePack(theme));
      }
    } on Object catch (error) {
      issues['theme'] = workshopLocalError(error);
    }
    return WorkshopPublishSources(values: values, issues: issues);
  };
});

class WorkshopPublishSourcesController extends Notifier<WorkshopPublishSources> {
  int _generation = 0, _request = 0;
  late Future<WorkshopPublishSources> Function() _loader;

  @override
  WorkshopPublishSources build() {
    _loader = ref.watch(workshopSourcesLoaderProvider);
    final generation = ++_generation, request = ++_request;
    final loader = _loader;
    unawaited(Future<void>.microtask(() => _read(generation, request, loader)));
    return WorkshopPublishSources(loading: true, generation: generation);
  }

  Future<void> refresh() async {
    final current = state;
    state = WorkshopPublishSources(values: current.values, issues: current.issues,
      loading: true, generation: current.generation);
    await _read(current.generation, ++_request, _loader);
  }

  bool _current(int generation, int request) => ref.mounted &&
      state.generation == generation && _request == request;

  Future<void> _read(int generation, int request, Future<WorkshopPublishSources> Function() loader) async {
    try {
      final found = await loader();
      if (_current(generation, request)) {
        state = WorkshopPublishSources(values: found.values, issues: found.issues, generation: generation);
      }
    } on Object catch (error) {
      if (_current(generation, request)) {
        state = WorkshopPublishSources(values: state.values,
          issues: {'all': workshopLocalError(error)}, generation: generation);
      }
    }
  }
}

final workshopPublishSourcesProvider = NotifierProvider.autoDispose<WorkshopPublishSourcesController, WorkshopPublishSources>(
  WorkshopPublishSourcesController.new,
);

/// The cleanup callback owns only the private directory created for this draft.
/// A persisted pending request retains it across page/account/app replacement.
class WorkshopPreparedDraft {
  WorkshopPreparedDraft({required this.upload, required this.directoryName, required this.cleanup});
  final WorkshopPreparedUpload upload;
  final String directoryName;
  final Future<void> Function() cleanup;
  bool retained = false;
  bool _disposed = false;
  Future<void>? _disposal;
  Future<void> dispose() {
    final inProgress = _disposal;
    if (inProgress != null) return inProgress;
    if (_disposed || retained) return Future<void>.value();
    // Assign before a caller-supplied cleanup can synchronously fail. Its
    // finally must clear the assigned Future so a later retry can run.
    return _disposal = Future<void>.microtask(_clean);
  }
  Future<void> _clean() async {
    try {
      await cleanup();
      _disposed = true;
    } finally {
      _disposal = null;
    }
  }
}

/// Unpacks a picked ZIP through the normal pet, companion or theme importer
/// in an isolated directory, without changing any installed content.
typedef WorkshopFileStager = Future<WorkshopPublishSource> Function(File zip);

final workshopFileStagerProvider = Provider<WorkshopFileStager>((ref) {
  final companion = ref.watch(companionFloatStoreProvider);
  return (zip) async {
    final root = await (await getTemporaryDirectory()).createTemp('workshop-file-');
    try {
      if (await _hasLive2DModel(zip)) {
        final store = CompanionPackStore(Directory('${root.path}/companion'));
        final runtime = Directory('${(await companion()).pack.path}/runtime');
        if (await runtime.exists()) await _copyTree(runtime, Directory('${store.pack.path}/runtime'));
        await store.install(zip.path);
        final character = await store.character();
        return WorkshopPublishSource(kind: 'companion', localId: 'file', name: character.name,
          author: character.author, license: character.license, source: character.source, store: store);
      }
      if (await _hasThemeManifest(zip)) {
        final themeLib = ThemeLibrary(() async => Directory('${root.path}/themes'));
        final installed = await themeLib.install(zip);
        final pack = await themeLib.load(installed.id);
        return WorkshopPublishSource.fromThemePack(pack, themeLibrary: themeLib);
      }
      final library = PetLibrary(() async => Directory('${root.path}/pets'));
      final installed = await library.install(zip);
      final pack = await library.load(installed.id);
      return WorkshopPublishSource(kind: 'pet', localId: installed.id, name: pack.name,
        author: pack.author, license: pack.license, source: pack.source, library: library);
    } on Object {
      try { await root.delete(recursive: true); } on Object { /* The temporary folder goes with the cache. */ }
      rethrow;
    }
  };
});

Future<bool> _hasLive2DModel(File zip) async {
  final input = InputFileStream(zip.path);
  try {
    return ZipDecoder().decodeStream(input).files.any((f) => f.name.toLowerCase().endsWith('.model3.json'));
  } on Object {
    return false; // Not a zip: the pet import says so in its own words.
  } finally {
    await input.close();
  }
}

Future<bool> _hasThemeManifest(File zip) async {
  final input = InputFileStream(zip.path);
  try {
    return ZipDecoder().decodeStream(input).files.any(
      (f) => RegExp(r'^(?:[^/]+/)?theme\.json$').hasMatch(f.name),
    );
  } on Object {
    return false;
  } finally {
    await input.close();
  }
}

Future<void> _copyTree(Directory from, Directory to) async {
  await to.create(recursive: true);
  await for (final entity in from.list(followLinks: false)) {
    final name = entity.uri.pathSegments.where((part) => part.isNotEmpty).last;
    if (entity is Directory) {
      await _copyTree(entity, Directory('${to.path}/$name'));
    } else if (entity is File) {
      await entity.copy('${to.path}/$name');
    }
  }
}

typedef WorkshopPrepareDraft = Future<WorkshopPreparedDraft> Function(
  WorkshopPublishSource source, WorkshopPublication publication);
typedef WorkshopRestoreDraft = Future<WorkshopPreparedDraft> Function(WorkshopPendingSubmission pending);

final workshopPrepareDraftProvider = Provider<WorkshopPrepareDraft>((ref) {
  final repository = ref.watch(workshopRepositoryProvider.future);
  // The page can keep the prepare function before invoking it. Observe an
  // early factory failure now; invoking the function still reports that error.
  unawaited(repository.then<void>((_) {}, onError: (Object error, StackTrace stack) {}));
  final pets = ref.watch(petLibraryProvider);
  final themes = ref.watch(themeLibraryProvider);
  final companion = ref.watch(companionFloatStoreProvider);
  final directory = ref.watch(workshopDirectoryProvider);
  return (source, publication) async {
    Directory? owned;
    try {
      if (source.previewSource != publication.previewSource ||
          source.previewSource != null && source.previewSource != workshopPreviewSources[source.kind]) {
        workshopInvalid('workshop_bad_metadata');
      }
      final petIdleDownscale = source.previewSource == 'pet-idle' &&
          ref.read(workshopAccessProvider).capabilities?.preview?.petIdleDownscale == true;
      final repo = await repository;
      final root = Directory('${(await directory()).path}/exports');
      await root.create(recursive: true);
      final draft = await root.createTemp('draft-');
      owned = draft;
      final file = File('${draft.path}/archive.zip');
      final WorkshopPreparedUpload upload;
      if (source.kind == 'pet') {
        upload = await repo.preparePet(source.library ?? pets, source.localId, file, publication,
          petIdleDownscale: petIdleDownscale);
      } else if (source.kind == 'theme') {
        upload = await repo.prepareTheme(
          source.themeLibrary ?? themes,
          source.localId,
          file,
          publication,
          preview: source.preview,
        );
      } else if (source.kind == 'companion' && (source.localId == 'companion' || source.store != null)) {
        // No personal name, persona, runtime, or private preference is passed.
        upload = await repo.prepareCompanion(source.store ?? await companion(), file, publication, preview: source.preview);
      } else {
        throw const WorkshopException('workshop_unsupported_kind');
      }
      return WorkshopPreparedDraft(upload: upload,
        directoryName: draft.uri.pathSegments.where((part) => part.isNotEmpty).last,
        cleanup: () async { if (await draft.exists()) await draft.delete(recursive: true); });
    } on Object catch (error) {
      final failed = owned;
      if (failed != null) {
        try { if (await failed.exists()) await failed.delete(recursive: true); } on Object { /* Keep the preparation error. */ }
      }
      throw workshopLocalError(error);
    }
  };
});

final workshopRestoreDraftProvider = Provider<WorkshopRestoreDraft>((ref) {
  final directory = ref.watch(workshopDirectoryProvider);
  return (pending) async {
    // Revalidate before deriving a private path; no absolute path is persisted.
    final checked = WorkshopPendingSubmission.fromJson(pending.toJson());
    final root = await directory();
    final draft = Directory('${root.path}/exports/${checked.directoryName}');
    return WorkshopPreparedDraft(
      upload: WorkshopPreparedUpload(file: File('${draft.path}/archive.zip'),
        metadata: checked.metadata, files: checked.files),
      directoryName: checked.directoryName,
      cleanup: () async { if (await draft.exists()) await draft.delete(recursive: true); },
    )..retained = true;
  };
});
