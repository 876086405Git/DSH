part of 'companion_memory_store.dart';

/// Derived, disposable vectors. They never grant model references or advance
/// the memory/control revision. The caller filters eligible candidates first;
/// these methods repeat the captured domain, exact row and dependency checks.
extension CompanionMemoryEmbeddingStore on CompanionMemoryStore {
  Map<String, List<double>> memoryEmbeddings({
    required String? characterId,
    required List<MemoryRow> candidates,
    required String modelKey,
    required int dimensions,
  }) {
    _embeddingShape(modelKey, dimensions);
    _checkMemoryCharacter(characterId);
    final revsById = <String, Set<int>>{};
    for (final candidate in candidates) {
      final id = candidate['id'];
      final revision = candidate['row_rev'];
      if (id is! String || revision is! int) continue;
      (revsById[id] ??= <int>{}).add(revision);
    }
    if (revsById.isEmpty) return const <String, List<double>>{};

    final uniqueIds = revsById.keys.toList(growable: false);
    final vectorsById = <String, List<double>>{};
    const batchSize = 500;
    for (var start = 0; start < uniqueIds.length; start += batchSize) {
      final end = start + batchSize < uniqueIds.length ? start + batchSize : uniqueIds.length;
      final chunk = uniqueIds.sublist(start, end);
      final placeholders = List<String>.filled(chunk.length, '?').join(',');
      final rows = _db.select(
        '''
        SELECT c.id, c.row_rev, c.collection, e.vector
        FROM memory_cards c
        JOIN memory_embeddings e
          ON e.card_id = c.id AND e.card_row_rev = c.row_rev
        WHERE c.id IN ($placeholders)
          AND c.status != 'withdrawn'
          AND (c.character_id IS NULL OR c.character_id = ?)
          AND e.model_key = ?
          AND e.dimensions = ?
      ''',
        [...chunk, characterId, modelKey, dimensions],
      );
      for (final row in rows) {
        final id = row['id'] as String;
        final revision = row['row_rev'] as int;
        if (!revsById[id]!.contains(revision)) continue;
        if (_memoryLayer(row['collection'] as String) != 'card') continue;
        final raw = row['vector'];
        if (raw is! List<int> || raw.length != dimensions * 4) continue;
        final bytes = ByteData.sublistView(raw is Uint8List ? raw : Uint8List.fromList(raw));
        final vector = List<double>.generate(dimensions, (i) => bytes.getFloat32(i * 4, Endian.little), growable: false);
        var norm = 0.0;
        for (final value in vector) {
          norm += value * value;
        }
        // A damaged cache is a miss, never a NaN that can reorder the candidate
        // list or a reason to bypass the original memory eligibility rules.
        if (!norm.isFinite || (norm - 1).abs() > 0.001) continue;
        vectorsById[id] = List<double>.unmodifiable(vector);
      }
    }
    if (vectorsById.isEmpty) return const <String, List<double>>{};

    final stale = _staleReferenceRoots(vectorsById.keys.toList(growable: false));
    final found = <String, List<double>>{};
    for (final id in uniqueIds) {
      final vector = vectorsById[id];
      if (vector != null && !stale.contains(id)) {
        found[id] = vector;
      }
    }
    return Map<String, List<double>>.unmodifiable(found);
  }

  /// An inference completed outside SQLite. A revision/domain change while it
  /// ran loses this compare-and-store; it cannot resurrect a forgotten card.
  bool saveMemoryEmbedding({
    required String? characterId,
    required String cardId,
    required int rowRevision,
    required String modelKey,
    required List<double> vector,
  }) {
    _embeddingShape(modelKey, vector.length);
    _checkMemoryCharacter(characterId);
    var squared = 0.0;
    for (final value in vector) {
      if (!value.isFinite) throw ArgumentError.value(vector, 'vector', 'Non-finite embedding');
      squared += value * value;
    }
    if (!squared.isFinite || squared <= 0) {
      throw ArgumentError.value(vector, 'vector', 'Empty or non-finite norm');
    }
    final length = math.sqrt(squared);
    final bytes = ByteData(vector.length * 4);
    for (var i = 0; i < vector.length; i++) {
      bytes.setFloat32(i * 4, vector[i] / length, Endian.little);
    }
    return _transaction(() {
      if (!_embeddingCardCurrent(cardId, rowRevision, characterId)) return false;
      _db.execute(
        '''
        INSERT INTO memory_embeddings(card_id,card_row_rev,model_key,dimensions,vector,created_at_ms)
        VALUES(?,?,?,?,?,?)
        ON CONFLICT(card_id,model_key) DO UPDATE SET
          card_row_rev=excluded.card_row_rev,dimensions=excluded.dimensions,
          vector=excluded.vector,created_at_ms=excluded.created_at_ms
      ''',
        [cardId, rowRevision, modelKey, vector.length, bytes.buffer.asUint8List(), _checkedNow()],
      );
      return true;
    });
  }

  /// Removing the optional on-device model may also remove its derived cache.
  /// Neither operation deletes or changes the user's memory text.
  void clearMemoryEmbeddings({required String modelKey}) {
    _db.execute('DELETE FROM memory_embeddings WHERE model_key=?', [modelKey]);
  }

  bool _embeddingCardCurrent(String id, int revision, String? characterId) {
    final rows = _db.select(
      '''
      SELECT collection FROM memory_cards
      WHERE id=? AND row_rev=? AND status!='withdrawn'
        AND (character_id IS NULL OR character_id=?)
    ''',
      [id, revision, characterId],
    );
    return rows.isNotEmpty &&
        _memoryLayer(rows.single['collection'] as String) == 'card' &&
        _memoryReferencesCurrent(id);
  }
}

void _embeddingShape(String modelKey, int dimensions) {
  if (modelKey.isEmpty || modelKey.length > 512 || modelKey.contains('\u0000') || dimensions < 1 || dimensions > 4096) {
    throw ArgumentError('Invalid embedding model identity or dimensions');
  }
}

const _memoryEmbeddingSchema16 = '''
CREATE TABLE memory_embeddings (
  card_id TEXT NOT NULL REFERENCES memory_cards(id) ON DELETE CASCADE,
  card_row_rev INTEGER NOT NULL CHECK(card_row_rev>=1),
  model_key TEXT NOT NULL,
  dimensions INTEGER NOT NULL CHECK(dimensions BETWEEN 1 AND 4096),
  vector BLOB NOT NULL CHECK(length(vector)=dimensions*4),
  created_at_ms INTEGER NOT NULL,
  PRIMARY KEY(card_id,model_key)
);
CREATE TRIGGER memory_embeddings_revision AFTER UPDATE OF row_rev ON memory_cards
WHEN OLD.row_rev!=NEW.row_rev BEGIN
  DELETE FROM memory_embeddings WHERE card_id=NEW.id;
END;
''';
