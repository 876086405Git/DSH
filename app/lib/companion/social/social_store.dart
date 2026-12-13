import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../whale_island/whale_island_dna.dart';
import 'social_types.dart';
import 'social_visit.dart';

/// All state changes on either side of a network operation are synchronous
/// transactions. Only sealed frames enter the outbox.
class SocialStore {
  SocialStore(this._db) {
    _db.execute('''
      CREATE TABLE IF NOT EXISTS settings (
        id INTEGER PRIMARY KEY CHECK(id=1), pace TEXT NOT NULL DEFAULT 'manual',
        days INTEGER NOT NULL DEFAULT 2, cap INTEGER DEFAULT 1,
        pulse INTEGER NOT NULL DEFAULT 1, hidden INTEGER NOT NULL DEFAULT 0,
        card TEXT, wire TEXT, draft TEXT, revision INTEGER NOT NULL DEFAULT 0,
        hosting_revision INTEGER NOT NULL DEFAULT 0, hosting_dirty INTEGER NOT NULL DEFAULT 0
      );
      INSERT OR IGNORE INTO settings (id) VALUES (1);
      CREATE TABLE IF NOT EXISTS neighbors (
        fish TEXT PRIMARY KEY, card TEXT NOT NULL, wire TEXT NOT NULL,
        revision INTEGER NOT NULL, paired INTEGER NOT NULL
      );
      CREATE TABLE IF NOT EXISTS blocked (fish TEXT PRIMARY KEY);
      -- Neighbors the owner keeps at the top of the list, latest pin first.
      CREATE TABLE IF NOT EXISTS pinned (fish TEXT PRIMARY KEY, at INTEGER NOT NULL);
      CREATE TABLE IF NOT EXISTS invites (
        digest TEXT PRIMARY KEY, expires INTEGER NOT NULL, used INTEGER NOT NULL DEFAULT 0
      );
      -- Everyone a code paired: it takes several friends until it expires.
      CREATE TABLE IF NOT EXISTS invite_guests (digest TEXT NOT NULL, fish TEXT NOT NULL, PRIMARY KEY (digest, fish));
      CREATE TABLE IF NOT EXISTS scanned (digest TEXT PRIMARY KEY);
      CREATE TABLE IF NOT EXISTS pending_pairs (
        fish TEXT PRIMARY KEY, card TEXT NOT NULL, wire TEXT NOT NULL,
        sent_at INTEGER NOT NULL, token_digest TEXT NOT NULL, refused TEXT
      );
      CREATE TABLE IF NOT EXISTS roster (
        id INTEGER PRIMARY KEY CHECK(id=1), owner_fish TEXT, observed INTEGER NOT NULL DEFAULT 0,
        pack TEXT, generation INTEGER NOT NULL DEFAULT 0, needs_draft INTEGER NOT NULL DEFAULT 0,
        last_signed INTEGER
      );
      INSERT OR IGNORE INTO roster(id) VALUES (1);
      CREATE TABLE IF NOT EXISTS journal_home (id INTEGER PRIMARY KEY CHECK(id=1), card TEXT NOT NULL);
      INSERT OR IGNORE INTO journal_home SELECT 1,card FROM settings WHERE card IS NOT NULL;
      CREATE TABLE IF NOT EXISTS visit_clock (id INTEGER PRIMARY KEY CHECK(id=1), at INTEGER NOT NULL);
      CREATE TABLE IF NOT EXISTS pulse_clock (id INTEGER PRIMARY KEY CHECK(id=1), last_ms INTEGER NOT NULL);
      CREATE TABLE IF NOT EXISTS postcards (
        id TEXT PRIMARY KEY, at INTEGER NOT NULL, data TEXT NOT NULL,
        seen INTEGER NOT NULL, kept INTEGER NOT NULL
      );
      CREATE INDEX IF NOT EXISTS postcards_at ON postcards(at DESC);
      -- Receipts survive trimming a postcard, disconnection and re-pairing.
      CREATE TABLE IF NOT EXISTS receipts (
        id TEXT PRIMARY KEY, peer TEXT NOT NULL, sent_at INTEGER
      );
      CREATE INDEX IF NOT EXISTS visit_times ON receipts(peer, sent_at) WHERE sent_at IS NOT NULL;
      CREATE TABLE IF NOT EXISTS outbox (
        id INTEGER PRIMARY KEY AUTOINCREMENT, fish TEXT NOT NULL, frame BLOB NOT NULL,
        pair_card TEXT, pair_wire TEXT, paired INTEGER, token_digest TEXT
      );
      CREATE UNIQUE INDEX IF NOT EXISTS pending_pair ON outbox(fish) WHERE pair_card IS NOT NULL;
    ''');
    _transaction(() {
      if (_db.userVersion == 0) {
        _db.execute('ALTER TABLE settings ADD COLUMN draft_variant INTEGER NOT NULL DEFAULT 0');
        _db.execute('ALTER TABLE outbox ADD COLUMN card_update INTEGER NOT NULL DEFAULT 0');
        _db.userVersion = 1;
      }
      if (_db.userVersion == 1) {
        _db.execute('ALTER TABLE outbox ADD COLUMN pair_reply INTEGER NOT NULL DEFAULT 0');
        _db.userVersion = 2;
      }
      if (_db.userVersion == 2) {
        _db.execute('ALTER TABLE invites ADD COLUMN expired INTEGER NOT NULL DEFAULT 0');
        _db.execute('ALTER TABLE invites ADD COLUMN accepted_by TEXT');
        _db.execute('''
          INSERT INTO pending_pairs(fish,card,wire,sent_at,token_digest)
          SELECT fish,pair_card,pair_wire,paired,token_digest FROM outbox
          WHERE pair_card IS NOT NULL AND fish NOT IN (SELECT fish FROM neighbors)
        ''');
        // Legacy confirmations have no token in their sealed body. Completed
        // neighbors stay intact; unfinished scanners now await a token reply.
        _db.execute(
          'DELETE FROM outbox WHERE pair_reply=1 OR (pair_card IS NOT NULL AND fish IN (SELECT fish FROM neighbors))',
        );
        _db.userVersion = 3;
      }
      if (_db.userVersion == 3) {
        _db.execute('ALTER TABLE outbox ADD COLUMN pair_token TEXT');
        _db.userVersion = 4;
      }
      if (_db.userVersion == 4) {
        _db.execute('ALTER TABLE settings ADD COLUMN receive_guests INTEGER NOT NULL DEFAULT 1');
        _db.execute('ALTER TABLE settings ADD COLUMN share_visit_memories INTEGER NOT NULL DEFAULT 0');
        _db.execute('ALTER TABLE outbox ADD COLUMN visit_key TEXT');
        _db.execute('''
          CREATE TABLE visits (
            local_key TEXT PRIMARY KEY, peer TEXT NOT NULL, self_role TEXT NOT NULL,
            admitted_at INTEGER NOT NULL, generation INTEGER NOT NULL,
            revision INTEGER NOT NULL, phase TEXT NOT NULL, data TEXT NOT NULL,
            memory_pending INTEGER NOT NULL DEFAULT 0
          );
          CREATE INDEX visit_admissions ON visits(self_role,peer,admitted_at);
          CREATE INDEX pending_visits ON visits(phase,admitted_at)
            WHERE phase IN ('active','fallback','closed');
          CREATE INDEX visit_outbox ON outbox(visit_key) WHERE visit_key IS NOT NULL;
        ''');
        _db.userVersion = 5;
      }
      if (!_db.select('PRAGMA table_info(settings)').any((column) => column['name'] == 'host_daily_cap')) {
        _db.execute('ALTER TABLE settings ADD COLUMN host_daily_cap INTEGER DEFAULT 5');
      }
      // Codes once took a single friend, kept on the invite itself.
      _db.execute('INSERT OR IGNORE INTO invite_guests SELECT digest,accepted_by FROM invites WHERE accepted_by IS NOT NULL');
      _db.execute('UPDATE invites SET accepted_by=NULL WHERE accepted_by IS NOT NULL');
    });
    _db.execute('''
      CREATE TRIGGER IF NOT EXISTS changed_settings AFTER UPDATE OF card,wire,draft,pace,days,cap,pulse,hidden ON settings
      WHEN OLD.card IS NOT NEW.card OR OLD.wire IS NOT NEW.wire OR OLD.draft IS NOT NEW.draft OR
           OLD.pace IS NOT NEW.pace OR OLD.days IS NOT NEW.days OR OLD.cap IS NOT NEW.cap OR
           OLD.pulse IS NOT NEW.pulse OR OLD.hidden IS NOT NEW.hidden
      BEGIN UPDATE settings SET revision=revision+1; END;
      CREATE TRIGGER IF NOT EXISTS changed_host_daily_cap AFTER UPDATE OF host_daily_cap ON settings
      WHEN OLD.host_daily_cap IS NOT NEW.host_daily_cap
      BEGIN UPDATE settings SET revision=revision+1; END;
      CREATE TRIGGER IF NOT EXISTS changed_visit_settings
      AFTER UPDATE OF receive_guests,share_visit_memories ON settings
      WHEN OLD.receive_guests IS NOT NEW.receive_guests OR OLD.share_visit_memories IS NOT NEW.share_visit_memories
      BEGIN UPDATE settings SET revision=revision+1; END;
    ''');
    for (final table in ['neighbors', 'postcards', 'pending_pairs', 'pinned', 'visits']) {
      for (final operation in ['INSERT', 'UPDATE', 'DELETE']) {
        _db.execute('''
          CREATE TRIGGER IF NOT EXISTS changed_${table}_$operation AFTER $operation ON $table
          BEGIN UPDATE settings SET revision=revision+1; END;
        ''');
      }
    }
  }

  factory SocialStore.open(String companionDir) => _openFile('$companionDir/social.sqlite');

  /// Keep an old journal in place when secure storage was lost or restored
  /// separately. Restoring those keys can still reopen their original file.
  factory SocialStore.openForIdentity(String companionDir, String fishId) {
    if (!_fishIdPattern.hasMatch(fishId)) throw ArgumentError('Invalid social identity');
    final legacy = '$companionDir/social.sqlite';
    final separate = '$companionDir/social-$fishId.sqlite';
    if (File(separate).existsSync()) return _openFile(separate, fishId: fishId);
    final owner = _fileOwner(legacy);
    if (owner != null && owner != fishId) return _openFile(separate, fishId: fishId);
    try {
      return _openFile(legacy, fishId: fishId);
    } on _IdentityMismatch {
      // Another opener may have claimed an unbound file after the read above.
      return _openFile(separate, fishId: fishId);
    }
  }

  static String? _fileOwner(String path) {
    if (!File(path).existsSync()) return null;
    // Writable, so SQLite can roll back a write the app was killed in.
    final db = sqlite3.open(path, mode: OpenMode.readWrite);
    try {
      final tables = db.select("SELECT name FROM sqlite_master WHERE type='table'").map((r) => r['name']).toSet();
      if (tables.contains('roster')) {
        final rows = db.select('SELECT owner_fish FROM roster');
        final owner = rows.isEmpty ? null : rows.single['owner_fish'] as String?;
        if (owner != null) return _savedOwner(owner);
      }
      if (tables.contains('settings')) {
        final rows = db.select('SELECT wire FROM settings');
        final wire = rows.isEmpty ? null : rows.single['wire'] as String?;
        if (wire != null) return _savedOwner(_map(wire)['fishId']);
      }
      return null;
    } finally {
      db.close();
    }
  }

  static final _fishIdPattern = RegExp(r'^[0-9a-f]{20}$');

  static String _savedOwner(Object? value) {
    if (value is! String || !_fishIdPattern.hasMatch(value)) {
      throw const FormatException('Invalid saved social identity');
    }
    return value;
  }

  static SocialStore _openFile(String path, {String? fishId}) {
    final db = sqlite3.open(path);
    try {
      final store = SocialStore(db);
      if (fishId != null) store.bindIdentity(fishId);
      return store;
    } catch (_) {
      db.close();
      rethrow;
    }
  }

  static const recentPostcards = 100;
  static const inviteLifetime = Duration(minutes: 30);
  static const pendingPairLifetime = Duration(hours: 24);
  static const pulseInterval = Duration(seconds: 180);

  /// The same local date and current UTC offset can have different midnight
  /// instants after a time-zone change. These bounds also identify quota state.
  static (int, int) localDay(DateTime at) {
    final local = at.toLocal();
    return (
      DateTime(local.year, local.month, local.day).millisecondsSinceEpoch,
      DateTime(local.year, local.month, local.day + 1).millisecondsSinceEpoch,
    );
  }

  final Database _db;
  String? _draftJson;
  SocialCard? _draft;
  final _postcardBodies = <String, VisitPostcard>{};
  int? _postcardDataVersion;

  // The porch associates unconfirmed field edits with this snapshot object.
  SocialCard? _snapshotDraft(String? json) {
    if (_draftJson != json) {
      final card = _optionalCard(json);
      _draft = card?.copyWith(tags: List.unmodifiable(card.tags));
      _draftJson = json;
    }
    return _draft;
  }

  T _transaction<T>(T Function() work, {bool write = true}) {
    _db.execute(write ? 'BEGIN IMMEDIATE' : 'BEGIN');
    try {
      final result = work();
      _db.execute('COMMIT');
      return result;
    } catch (_) {
      if (!_db.autocommit) _db.execute('ROLLBACK');
      rethrow;
    }
  }

  void close() {
    _postcardBodies.clear();
    _db.close();
  }

  List<VisitPostcard> _snapshotPostcards() {
    // The settings read has already anchored this transaction's snapshot.
    // Other connections may replace bodies; this connection only inserts them.
    final version = _db.select('PRAGMA data_version').single.values.single as int;
    if (_postcardDataVersion != version) {
      _postcardBodies.clear();
      _postcardDataVersion = version;
    }
    final rows = _db.select('SELECT id,at,seen,kept FROM postcards ORDER BY at DESC, rowid DESC');
    final ids = {for (final row in rows) row['id'] as String};
    final missing = ids.where((id) => !_postcardBodies.containsKey(id)).toList();
    if (missing.isNotEmpty) {
      for (final row in _db.select(
        'SELECT * FROM postcards WHERE id IN (${List.filled(missing.length, '?').join(',')})',
        missing,
      )) {
        _postcardBodies[row['id'] as String] = _readPostcard(row);
      }
    }
    _postcardBodies.removeWhere((id, _) => !ids.contains(id));
    return [
      for (final row in rows)
        if (_postcardBodies[row['id']]! case final body)
          VisitPostcard(
            id: body.id,
            kind: body.kind,
            guest: body.guest,
            host: body.host,
            at: body.at,
            report: body.report,
            guestGift: body.guestGift,
            hostGift: body.hostGift,
            transcript: body.transcript,
            read: row['seen'] == 1,
            kept: row['kept'] == 1,
          ),
    ];
  }

  CompanionSocialState snapshot(DateTime now) => _transaction(() {
    final prefs = _db
        .select(
          'SELECT card,draft,pace,days,cap,hidden,pulse,receive_guests,'
          'host_daily_cap,share_visit_memories FROM settings',
        )
        .single;
    final (start, end) = localDay(now);
    final peers = _db.select(
      '''
      SELECT n.card, n.paired, p.at AS pinned,
        (SELECT MAX(sent_at) FROM receipts WHERE peer=n.fish AND sent_at IS NOT NULL) AS last_at,
        (SELECT COUNT(*) FROM receipts WHERE peer=n.fish AND sent_at>=? AND sent_at<?) +
        (SELECT COUNT(*) FROM visits WHERE peer=n.fish AND self_role='guest'
          AND phase IN ('active','fallback','closed') AND admitted_at>=? AND admitted_at<?) AS today
      FROM neighbors n LEFT JOIN pinned p ON p.fish=n.fish
      ORDER BY p.at IS NULL, p.at DESC, n.paired, n.fish
    ''',
      [start, end, start, end],
    );
    return CompanionSocialState(
      ready: true,
      card: _optionalCard(prefs['card'] as String?),
      draft: _snapshotDraft(prefs['draft'] as String?),
      neighbors: [
        for (final row in peers)
          SocialNeighbor(
            card: _readCard(_map(row['card'] as String)),
            pairedAt: _date(row['paired'] as int),
            lastVisitAt: row['last_at'] == null ? null : _date(row['last_at'] as int),
            visitsToday: row['today'] as int,
            pinned: row['pinned'] != null,
          ),
      ],
      pendingPairs: [
        for (final row in _db.select('SELECT card,sent_at,refused FROM pending_pairs ORDER BY sent_at DESC,fish'))
          SocialPendingPair(
            card: _readCard(_map(row['card'] as String)),
            sentAt: _date(row['sent_at'] as int),
            refused: row['refused'] == null ? null : SocialFailure.values.byName(row['refused'] as String),
          ),
      ],
      postcards: _snapshotPostcards(),
      pace: SocialPace(
        pace: VisitPace.values.byName(prefs['pace'] as String),
        customDays: prefs['days'] as int,
        perNeighborDailyCap: prefs['cap'] as int?,
      ),
      hidden: prefs['hidden'] == 1,
      sharePulse: prefs['pulse'] == 1,
      receiveGuests: prefs['receive_guests'] == 1,
      hostDailyCap: prefs['host_daily_cap'] as int?,
      shareVisitMemories: prefs['share_visit_memories'] == 1,
    );
  }, write: false);

  int get revision => _db.select('SELECT revision FROM settings').single['revision'] as int;

  SocialPace get pace {
    final row = _db.select('SELECT pace,days,cap FROM settings').single;
    return SocialPace(
      pace: VisitPace.values.byName(row['pace'] as String),
      customDays: row['days'] as int,
      perNeighborDailyCap: row['cap'] as int?,
    );
  }

  ({int revision, int? pendingHosting}) get snapshotMetadata {
    final row = _db
        .select('SELECT revision, CASE WHEN hosting_dirty=1 THEN hosting_revision END AS pending_hosting FROM settings')
        .single;
    return (revision: row['revision'] as int, pendingHosting: row['pending_hosting'] as int?);
  }

  int? get pendingHosting {
    final rows = _db.select('SELECT hosting_revision FROM settings WHERE hosting_dirty=1');
    return rows.isEmpty ? null : rows.single['hosting_revision'] as int;
  }

  bool get hidden => _db.select('SELECT hidden FROM settings').single['hidden'] == 1;
  bool get receiveGuests => _db.select('SELECT receive_guests FROM settings').single['receive_guests'] == 1;
  int? get hostDailyCap => _db.select('SELECT host_daily_cap FROM settings').single['host_daily_cap'] as int?;
  bool get shareVisitMemories =>
      _db.select('SELECT share_visit_memories FROM settings').single['share_visit_memories'] == 1;

  void hostingApplied(int revision) =>
      _db.execute('UPDATE settings SET hosting_dirty=0 WHERE hosting_revision=? AND hosting_dirty=1', [revision]);

  DateTime? get lastVisitAt {
    final at = _db.select('SELECT MAX(sent_at) AS at FROM receipts').single['at'] as int?;
    return at == null ? null : _date(at);
  }

  DateTime? get _visitAnchor {
    final rows = _db.select('SELECT at FROM visit_clock');
    return rows.isEmpty ? lastVisitAt : _date(rows.single['at'] as int);
  }

  /// An adjusted wall clock can move behind a completed visit. Re-anchor the
  /// schedule once without moving that visit into a different quota day.
  DateTime? autoVisitAnchor(DateTime now) {
    final last = _visitAnchor;
    if (last == null || !last.isAfter(now)) return last;
    return _transaction(() {
      // Another connection may have settled the clock before this write lock.
      final current = _visitAnchor;
      if (current == null || !current.isAfter(now)) return current;
      _db.execute('INSERT OR REPLACE INTO visit_clock VALUES (1,?)', [now.millisecondsSinceEpoch]);
      return now;
    });
  }

  /// Secure storage and app data may be restored separately. Never adopt a
  /// journal already bound to a different key, including after a pack switch.
  void bindIdentity(String fishId) => _transaction(() {
    final owner = _db.select('SELECT owner_fish FROM roster').single['owner_fish'] as String?;
    final existing = owner ?? ownWire?['fishId'];
    if (existing != null && existing != fishId) throw _IdentityMismatch();
    if (owner == null) _db.execute('UPDATE roster SET owner_fish=?', [fishId]);
  });

  int get rosterGeneration => _db.select('SELECT generation FROM roster').single['generation'] as int;
  bool get needsRosterDraft => _db.select('SELECT needs_draft FROM roster').single['needs_draft'] == 1;

  int? get lastPublishedAtMs {
    final stamp = _db.select('SELECT last_signed FROM roster').single['last_signed'] as int?;
    return stamp ?? ownWire?['updatedAtMs'] as int?;
  }

  /// A legacy confirmed card has no historical pack key. Keep it on the first
  /// observation; subsequent switches withdraw it until its owner confirms again.
  bool reconcileRoster(String? key) {
    final roster = _db.select('SELECT observed,pack FROM roster').single;
    if (roster['observed'] != 0 && roster['pack'] == key) return false;
    return _transaction(() {
      // Another connection may have reconciled the owner before this write lock.
      final roster = _db.select('SELECT observed,pack FROM roster').single;
      if (roster['observed'] == 0) {
        _db.execute('UPDATE roster SET observed=1,pack=?', [key]);
        return false;
      }
      if (roster['pack'] == key) return false;
      _cancelVisitsWhere('1=1');
      final current = _db.select('SELECT card,draft FROM settings').single;
      final published = current['card'] != null;
      final needsDraft = published || current['draft'] != null || needsRosterDraft;
      _db.execute('UPDATE roster SET pack=?,generation=generation+1,needs_draft=?,last_signed=?', [
        key,
        needsDraft ? 1 : 0,
        lastPublishedAtMs,
      ]);
      _db.execute(
        'UPDATE settings SET card=NULL,wire=NULL,draft=NULL, '
        'hosting_dirty=CASE WHEN ?=1 THEN 1 ELSE hosting_dirty END, hosting_revision=hosting_revision+?',
        [published ? 1 : 0, published ? 1 : 0],
      );
      _db.execute('DELETE FROM invites');
      _db.execute('DELETE FROM invite_guests');
      _db.execute('DELETE FROM pending_pairs');
      _db.execute(
        'DELETE FROM outbox WHERE card_update=1 OR pair_card IS NOT NULL OR (pair_reply=1 AND pair_token IS NULL)',
      );
      return true;
    });
  }

  /// Local projection for inbound journal entries during a pack switch. It
  /// carries no signed envelope and is never a source for outbound mail.
  SocialCard? get journalHost {
    final rows = _db.select('SELECT card FROM journal_home');
    return rows.isEmpty ? null : _readCard(_map(rows.single['card'] as String));
  }

  Map<String, dynamic>? get ownWire {
    final raw = _db.select('SELECT wire FROM settings').single['wire'] as String?;
    return raw == null ? null : _map(raw);
  }

  bool hasNeighbor(String fishId) => _db.select('SELECT 1 FROM neighbors WHERE fish=?', [fishId]).isNotEmpty;

  Map<String, dynamic>? neighborWire(String fishId) {
    final rows = _db.select('SELECT wire FROM neighbors WHERE fish=?', [fishId]);
    return rows.isEmpty ? null : _map(rows.single['wire'] as String);
  }

  int nextDraftVariant() => _transaction(() {
    _db.execute('UPDATE settings SET draft_variant=draft_variant+1');
    return _db.select('SELECT draft_variant FROM settings').single['draft_variant'] as int;
  });

  void saveDraft(SocialCard card) => _transaction(() {
    final draft = _cardJson(card)
      ..['draftGeneration'] = card.localDraftGeneration ?? rosterGeneration
      // Equal model output is still a new draft for the owner's editor.
      ..['draftVersion'] = revision + 1;
    _db.execute('UPDATE settings SET draft=?', [jsonEncode(draft)]);
    _db.execute('UPDATE roster SET needs_draft=0');
  });

  void savePublished(SocialCard card, Map<String, dynamic> wire, {Map<String, Uint8List> updates = const {}}) =>
      _transaction(() {
        final localCard = _cardJson(card)..['draftGeneration'] = rosterGeneration;
        _db.execute(
          'UPDATE settings SET card=?,wire=?,draft=NULL, hosting_dirty=1, hosting_revision=hosting_revision+1',
          [jsonEncode(localCard), jsonEncode(wire)],
        );
        _db.execute('INSERT OR REPLACE INTO journal_home VALUES (1,?)', [jsonEncode(_cardJson(card))]);
        final stamp = wire['updatedAtMs'];
        _db.execute('UPDATE roster SET needs_draft=0,last_signed=MAX(COALESCE(last_signed,?),?)', [stamp, stamp]);
        // A late POST completion may still refer to the previous row, so give
        // its replacement a fresh ID. Never send an update to a removed peer.
        _db.execute('DELETE FROM outbox WHERE card_update=1');
        if (_db.select('SELECT hidden FROM settings').single['hidden'] == 1) return;
        for (final entry in updates.entries) {
          _db.execute('INSERT INTO outbox(fish,frame,card_update) SELECT fish,?,1 FROM neighbors WHERE fish=?', [
            entry.value,
            entry.key,
          ]);
        }
      });

  void setPace(SocialPace pace) => _db.execute('UPDATE settings SET pace=?,days=?,cap=?', [
    pace.pace.name,
    pace.customDays,
    pace.perNeighborDailyCap,
  ]);

  void setSharePulse(bool on) => _db.execute('UPDATE settings SET pulse=?', [on ? 1 : 0]);
  void setReceiveGuests(bool on) => _transaction(() {
    _db.execute('UPDATE settings SET receive_guests=?', [on ? 1 : 0]);
    if (!on) _pauseGuests();
  });
  void setHostDailyCap(int? cap) => _db.execute('UPDATE settings SET host_daily_cap=?', [cap]);
  void setShareVisitMemories(bool on) => _db.execute('UPDATE settings SET share_visit_memories=?', [on ? 1 : 0]);
  void setHidden(bool on) => _transaction(() {
    _db.execute('UPDATE settings SET hidden=?, hosting_dirty=1, hosting_revision=hosting_revision+1 WHERE hidden!=?', [
      on ? 1 : 0,
      on ? 1 : 0,
    ]);
    if (on) {
      _db.execute('DELETE FROM outbox WHERE card_update=1');
      _pauseGuests();
    }
  });

  /// Zero reserves this slot before POST. A failed POST still counts, since
  /// the server may have received it. On rollback, wait a full new interval.
  Duration reservePulse(DateTime now, {Duration minimumWaitIfReserved = Duration.zero}) => _transaction(() {
    final settings = _db.select('SELECT hidden,pulse FROM settings').single;
    if (settings['hidden'] == 1 || settings['pulse'] == 0) return pulseInterval;
    final at = now.millisecondsSinceEpoch;
    final rows = _db.select('SELECT last_ms FROM pulse_clock');
    if (rows.isNotEmpty) {
      final last = rows.single['last_ms'] as int;
      if (at < last) {
        _db.execute('UPDATE pulse_clock SET last_ms=?', [at]);
        return pulseInterval;
      }
      final remainingMs = last + pulseInterval.inMilliseconds - at;
      final remaining = remainingMs > 0 ? Duration(milliseconds: remainingMs) : Duration.zero;
      // A new process cannot infer the prior reservation's age from its wall
      // clock. Check history and allow the first reservation in one transaction.
      final wait = remaining > minimumWaitIfReserved ? remaining : minimumWaitIfReserved;
      if (wait > Duration.zero) return wait;
    }
    _db.execute('INSERT OR REPLACE INTO pulse_clock VALUES (1,?)', [at]);
    return Duration.zero;
  });

  bool isBlocked(String fishId) => _db.select('SELECT 1 FROM blocked WHERE fish=?', [fishId]).isNotEmpty;

  void issueInvite(String token, DateTime expiresAt) => _transaction(() {
    _db.execute('UPDATE invites SET expired=1 WHERE expired=0 AND expires<=?', [
      expiresAt.subtract(inviteLifetime).millisecondsSinceEpoch,
    ]);
    _db.execute('INSERT INTO invites(digest,expires) VALUES (?,?)', [_digest(token), expiresAt.millisecondsSinceEpoch]);
  });

  bool redeemInvite(
    String token,
    SocialCard card,
    Map<String, dynamic> wire,
    DateTime now,
    Uint8List confirmation, {
    required Uint8List Function(SocialFailure) rejection,
  }) => _transaction(() {
    if (isBlocked(card.fishId)) return false;
    final at = now.millisecondsSinceEpoch;
    final digest = _digest(token);
    if (_db.select('SELECT 1 FROM outbox WHERE fish=? AND token_digest=? AND pair_token IS NOT NULL', [
      card.fishId,
      digest,
    ]).isNotEmpty) {
      // Keep its place before later visit frames, even if a handoff removed the invite.
      return true;
    }
    final rows = _db.select('SELECT expires,expired FROM invites WHERE digest=?', [digest]);
    final invite = rows.isEmpty ? null : rows.single;
    final guest = _db.select('SELECT 1 FROM invite_guests WHERE digest=? AND fish=?', [digest, card.fishId]).isNotEmpty;
    SocialFailure? failure;
    if (guest) {
      // A duplicate of an accepted request converges on the same answer, even
      // after a clock correction dropped the code.
    } else if (invite == null) {
      failure = SocialFailure.inviteInvalid;
    } else if (invite['expired'] == 1 || (invite['expires'] as int) <= at) {
      _db.execute('UPDATE invites SET expired=1 WHERE digest=? AND expired=0', [digest]);
      failure = SocialFailure.inviteExpired;
    } else if ((invite['expires'] as int) > at + inviteLifetime.inMilliseconds) {
      // A clock correction must not turn a terminal refusal into a later
      // acceptance of another delivery of this same request.
      _db.execute('DELETE FROM invites WHERE digest=?', [digest]);
      failure = SocialFailure.inviteInvalid;
    }
    if (failure != null) {
      _queuePairReply(card.fishId, digest, rejection(failure));
      return false;
    }
    if (!guest) {
      _db.execute('INSERT INTO invite_guests VALUES (?,?)', [digest, card.fishId]);
      _insertNeighbor(card, wire, now);
    }
    _queuePairReply(card.fishId, digest, confirmation, token: token);
    return true;
  });

  void _queuePairReply(String fishId, String digest, Uint8List frame, {String? token}) {
    _db.execute('DELETE FROM outbox WHERE fish=? AND pair_reply=1 AND token_digest=?', [fishId, digest]);
    _db.execute('INSERT INTO outbox(fish,frame,pair_reply,token_digest,pair_token) VALUES (?,?,1,?,?)', [
      fishId,
      frame,
      digest,
      token,
    ]);
  }

  void _insertNeighbor(SocialCard card, Map<String, dynamic> wire, DateTime paired) {
    _db.execute(
      '''
      INSERT INTO neighbors(fish,card,wire,revision,paired) VALUES (?,?,?,?,?)
      ON CONFLICT(fish) DO UPDATE SET card=excluded.card, wire=excluded.wire, revision=excluded.revision
      WHERE excluded.revision > neighbors.revision
    ''',
      [card.fishId, jsonEncode(_cardJson(card)), jsonEncode(wire), wire['updatedAtMs'], paired.millisecondsSinceEpoch],
    );
  }

  bool updateNeighbor(SocialCard card, Map<String, dynamic> wire) {
    final revision = wire['updatedAtMs'];
    _db.execute('UPDATE neighbors SET card=?,wire=?,revision=? WHERE fish=? AND revision<?', [
      jsonEncode(_cardJson(card)),
      jsonEncode(wire),
      revision,
      card.fishId,
      revision,
    ]);
    return _db.updatedRows != 0;
  }

  void addNeighbor(SocialCard card, Map<String, dynamic> wire, DateTime now) => _transaction(() {
    if (isBlocked(card.fishId)) throw const SocialException(SocialFailure.neighborGone);
    _insertNeighbor(card, wire, now);
  });

  /// Save the verified peer and sealed request together before posting. A
  /// delivered request keeps its original deadline while awaiting confirmation.
  /// A fresh code can repair the peer's lost local state while this phone keeps
  /// its confirmed relationship. Both saved public keys must still match.
  int? stagePair(SocialCard card, Map<String, dynamic> wire, DateTime now, Uint8List frame, {required String token}) =>
      _transaction(() {
        _expirePendingPairs(now);
        if (isBlocked(card.fishId)) throw const SocialException(SocialFailure.neighborGone);
        if (scannedInviteUsed(card.fishId, token)) throw const SocialException(SocialFailure.inviteUsed);
        final confirmed = neighborWire(card.fishId);
        if (confirmed != null &&
            (confirmed['signingKey'] != wire['signingKey'] || confirmed['publicKey'] != wire['publicKey'])) {
          throw const SocialException(SocialFailure.inviteInvalid);
        }
        final digest = _digest('${card.fishId}\n$token');
        final pending = _db.select('SELECT token_digest FROM pending_pairs WHERE fish=?', [card.fishId]);
        if (pending.isNotEmpty && pending.single['token_digest'] == digest) {
          final queued = _db.select('SELECT id FROM outbox WHERE fish=? AND pair_card IS NOT NULL', [card.fishId]);
          return queued.isEmpty ? null : queued.single['id'] as int;
        }
        _db.execute('DELETE FROM outbox WHERE fish=? AND pair_card IS NOT NULL', [card.fishId]);
        _db.execute('INSERT OR REPLACE INTO pending_pairs(fish,card,wire,sent_at,token_digest) VALUES (?,?,?,?,?)', [
          card.fishId,
          jsonEncode(_cardJson(card)),
          jsonEncode(wire),
          now.millisecondsSinceEpoch,
          digest,
        ]);
        _db.execute('INSERT INTO outbox(fish,frame,pair_card,pair_wire,paired,token_digest) VALUES (?,?,?,?,?,?)', [
          card.fishId,
          frame,
          jsonEncode(_cardJson(card)),
          jsonEncode(wire),
          now.millisecondsSinceEpoch,
          digest,
        ]);
        return _db.lastInsertRowId;
      });

  bool scannedInviteUsed(String fishId, String token) =>
      _db.select('SELECT 1 FROM scanned WHERE digest=?', [_digest('$fishId\n$token')]).isNotEmpty;

  List<({int id, String fishId, Uint8List frame, String? pairToken, String? visitKey})> pendingMail() => [
    for (final row in _db.select('SELECT id,fish,frame,pair_token,visit_key FROM outbox WHERE $_sendableMail ORDER BY id'))
      (
        id: row['id'] as int,
        fishId: row['fish'] as String,
        frame: row['frame'] as Uint8List,
        pairToken: row['pair_token'] as String?,
        visitKey: row['visit_key'] as String?,
      ),
  ];

  ({String fishId, Uint8List frame})? pendingMailById(int id) {
    final row = _db.select('SELECT fish,frame FROM outbox WHERE id=? AND $_sendableMail', [id]).firstOrNull;
    return row == null ? null : (fishId: row['fish'] as String, frame: row['frame'] as Uint8List);
  }

  bool hasPendingMail(int id) => _db.select('SELECT 1 FROM outbox WHERE id=? AND $_sendableMail', [id]).isNotEmpty;

  bool confirmStagedPair(
    SocialCard card,
    Map<String, dynamic> wire, {
    required String token,
    required DateTime now,
    Uint8List Function()? cardUpdate,
  }) => _transaction(() {
    _expirePendingPairs(now);
    final rows = _db.select('SELECT * FROM pending_pairs WHERE fish=? AND token_digest=? AND refused IS NULL', [
      card.fishId,
      _digest('${card.fishId}\n$token'),
    ]);
    if (rows.isEmpty) return false;
    final row = rows.single;
    final expected = _map(row['wire'] as String);
    if (expected['signingKey'] != wire['signingKey'] || expected['publicKey'] != wire['publicKey']) return false;
    _db.execute('INSERT OR IGNORE INTO scanned VALUES (?)', [row['token_digest']]);
    final newer = (wire['updatedAtMs'] as int) > (expected['updatedAtMs'] as int);
    _insertNeighbor(
      newer ? card : _readCard(_map(row['card'] as String)),
      newer ? wire : expected,
      _date(row['sent_at'] as int),
    );
    _dismissPendingPair(card.fishId);
    if (cardUpdate != null && !hidden) {
      // The scanner may have published while this peer was still pending.
      final frame = cardUpdate();
      _db.execute('DELETE FROM outbox WHERE fish=? AND card_update=1', [card.fishId]);
      _db.execute('INSERT INTO outbox(fish,frame,card_update) VALUES (?,?,1)', [card.fishId, frame]);
    }
    return true;
  });

  bool refuseStagedPair(
    SocialCard card,
    Map<String, dynamic> wire, {
    required String token,
    required SocialFailure reason,
    required DateTime now,
  }) => _transaction(() {
    _expirePendingPairs(now);
    final rows = _db.select('SELECT wire FROM pending_pairs WHERE fish=? AND token_digest=? AND refused IS NULL', [
      card.fishId,
      _digest('${card.fishId}\n$token'),
    ]);
    if (rows.isEmpty) return false;
    final expected = _map(rows.single['wire'] as String);
    if (expected['signingKey'] != wire['signingKey'] || expected['publicKey'] != wire['publicKey']) return false;
    _db.execute('UPDATE pending_pairs SET refused=? WHERE fish=?', [reason.name, card.fishId]);
    _db.execute('DELETE FROM outbox WHERE fish=? AND pair_card IS NOT NULL', [card.fishId]);
    return true;
  });

  void dismissPendingPair(String fishId) => _transaction(() => _dismissPendingPair(fishId));

  void _dismissPendingPair(String fishId) {
    _db.execute('DELETE FROM pending_pairs WHERE fish=?', [fishId]);
    _db.execute('DELETE FROM outbox WHERE fish=? AND pair_card IS NOT NULL', [fishId]);
  }

  void expirePendingPairs(DateTime now) => _transaction(() => _expirePendingPairs(now));

  void _expirePendingPairs(DateTime now) {
    final cutoff = now.subtract(pendingPairLifetime).millisecondsSinceEpoch;
    _db.execute(
      '''
      DELETE FROM outbox WHERE pair_card IS NOT NULL AND EXISTS (
        SELECT 1 FROM pending_pairs p WHERE p.fish=outbox.fish
        AND p.token_digest=outbox.token_digest AND p.refused IS NULL AND p.sent_at<=?
      )
    ''',
      [cutoff],
    );
    _db.execute('DELETE FROM pending_pairs WHERE refused IS NULL AND sent_at<=?', [cutoff]);
  }

  void mailSent(int id) => _db.execute('DELETE FROM outbox WHERE id=?', [id]);

  void setPinned(String fishId, {required bool pinned, required DateTime now}) => pinned
      ? _db.execute('INSERT OR REPLACE INTO pinned SELECT fish,? FROM neighbors WHERE fish=?', [
          now.millisecondsSinceEpoch,
          fishId,
        ])
      : _db.execute('DELETE FROM pinned WHERE fish=?', [fishId]);

  void removeNeighbor(String fishId, {bool block = false}) => _transaction(() {
    _cancelVisitsWhere('peer=?', [fishId]);
    _db.execute('DELETE FROM neighbors WHERE fish=?', [fishId]);
    _db.execute('DELETE FROM pinned WHERE fish=?', [fishId]);
    _db.execute('DELETE FROM pending_pairs WHERE fish=?', [fishId]);
    _db.execute('DELETE FROM outbox WHERE fish=?', [fishId]);
    if (block) _db.execute('INSERT OR IGNORE INTO blocked VALUES (?)', [fishId]);
  });

  SocialVisit? visit(String localKey) {
    final rows = _db.select('SELECT * FROM visits WHERE local_key=?', [localKey]);
    return rows.isEmpty ? null : _readVisit(rows.single);
  }

  bool hasVisitReceipt(String localKey) => _db.select('SELECT 1 FROM receipts WHERE id=?', [localKey]).isNotEmpty;

  List<SocialVisit> pendingVisits() => [
    for (final row in _db.select(
      "SELECT * FROM visits WHERE phase IN ('active','fallback','closed') ORDER BY admitted_at,local_key",
    ))
      _readVisit(row),
  ];

  List<SocialVisit> pendingVisitMemories() => [
    for (final row in _db.select(
      "SELECT * FROM visits WHERE phase='done' AND memory_pending=1 ORDER BY admitted_at,local_key",
    ))
      _readVisit(row),
  ];

  int _guestVisitsToday(String peer, DateTime at) {
    final (start, end) = localDay(at);
    return _db
            .select(
              '''
      SELECT (SELECT COUNT(*) FROM receipts WHERE peer=? AND sent_at>=? AND sent_at<?) +
        (SELECT COUNT(*) FROM visits WHERE peer=? AND self_role='guest'
          AND phase IN ('active','fallback','closed') AND admitted_at>=? AND admitted_at<?) AS n
    ''',
              [peer, start, end, peer, start, end],
            )
            .single['n']
        as int;
  }

  bool hostDailyCapReached(DateTime at) {
    final cap = hostDailyCap;
    if (cap == null) return false;
    final (start, end) = localDay(at);
    final used = _db.select(
      "SELECT COUNT(*) AS n FROM visits WHERE self_role='host' AND admitted_at>=? AND admitted_at<?",
      [start, end],
    ).single['n'] as int;
    return used >= cap;
  }

  /// Reserve this phone's quota before a model call or network write.
  bool startVisit(SocialVisit value, {Uint8List? frame}) => _transaction(() {
    if (visit(value.localKey) != null ||
        hasVisitReceipt(value.localKey) ||
        value.rosterGeneration != rosterGeneration ||
        !hasNeighbor(value.peerFishId)) {
      return false;
    }
    final guest = value.selfRole == VisitSpeaker.guest;
    if (!guest && (hidden || !receiveGuests)) return false;
    if (guest &&
        _db
            .select("SELECT 1 FROM visits WHERE self_role='guest' AND phase IN ('active','fallback','closed') LIMIT 1")
            .isNotEmpty) {
      throw const SocialException(SocialFailure.outingUnderway);
    }
    final cap = pace.perNeighborDailyCap;
    if (cap != null) {
      final (start, end) = localDay(value.admittedAt);
      final used = guest
          ? _guestVisitsToday(value.peerFishId, value.admittedAt)
          : _db.select(
                  "SELECT COUNT(*) AS n FROM visits WHERE self_role='host' AND peer=? AND phase!='cancelled' "
                  'AND admitted_at>=? AND admitted_at<?',
                  [value.peerFishId, start, end],
                ).single['n']
                as int;
      if (used >= cap) {
        if (guest) throw const SocialException(SocialFailure.dailyCapReached);
        return false;
      }
    }
    _db.execute(
      '''
      INSERT INTO visits(local_key,peer,self_role,admitted_at,generation,revision,phase,data,memory_pending)
      VALUES (?,?,?,?,?,?,?,?,?)
    ''',
      [
        value.localKey,
        value.peerFishId,
        value.selfRole.name,
        value.admittedAt.millisecondsSinceEpoch,
        value.rosterGeneration,
        value.revision,
        value.phase.name,
        jsonEncode(_visitJson(value)),
        value.memoryPending ? 1 : 0,
      ],
    );
    if (frame != null) _queueVisitMail(value, frame);
    return true;
  });

  /// Commit an accepted turn and its outbound envelope together. Text has
  /// already been checked at the model or authenticated mail boundary.
  /// [next] is a copy of the visit as read: any write since, a pause, cancel
  /// or companion change included, moved the revision on and turns it away.
  bool updateVisit(SocialVisit next, {Uint8List? frame}) => _transaction(() {
    final previous = visit(next.localKey);
    if (previous == null || previous.revision != next.revision - 1 || !_visitTransition(previous, next)) {
      return false;
    }
    if (next.phase == SocialVisitPhase.fallback || next.phase == SocialVisitPhase.closed) {
      _db.execute('DELETE FROM outbox WHERE visit_key=?', [next.localKey]);
    }
    _writeVisit(next);
    if (frame != null) _queueVisitMail(next, frame);
    return true;
  });

  /// Reporting is local. Once it succeeds, its receipt, optional memory and
  /// terminal envelopes all survive a lost POST response or process restart.
  bool completeVisit(
    SocialVisit value, {
    required VisitPostcard postcard,
    required bool memoryPending,
    String? memoryText,
    List<Uint8List> frames = const [],
  }) => _transaction(() {
    final current = visit(value.localKey);
    if (current == null || current.revision != value.revision || current.phase != SocialVisitPhase.closed) {
      return false;
    }
    final sent = current.selfRole == VisitSpeaker.guest;
    _db.execute('INSERT OR IGNORE INTO receipts(id,peer,sent_at) VALUES (?,?,?)', [
      current.localKey,
      current.peerFishId,
      sent ? current.admittedAt.millisecondsSinceEpoch : null,
    ]);
    if (_db.updatedRows != 0) _savePostcard(postcard, current.localKey);
    if (sent) {
      _db.execute('INSERT OR REPLACE INTO visit_clock VALUES (1,?)', [current.finishedAt!.millisecondsSinceEpoch]);
    }
    _writeVisit(
      current.copyWith(
        phase: SocialVisitPhase.done,
        report: postcard.report,
        memoryPending: memoryPending,
        memoryText: memoryText,
      ),
    );
    for (final frame in frames) {
      _queueVisitMail(current, frame);
    }
    return true;
  });

  void markVisitRemembered(String localKey) => _transaction(() {
    final value = visit(localKey);
    if (value == null || (!value.memoryPending && value.memoryText == null)) return;
    final data = _visitJson(value)..remove('memoryText');
    _db.execute('UPDATE visits SET memory_pending=0,revision=revision+1,data=? WHERE local_key=?', [
      jsonEncode(data),
      localKey,
    ]);
  });

  void cancelVisit(String localKey) => _transaction(() => _cancelVisitsWhere('local_key=?', [localKey]));

  void _cancelVisitsWhere(String where, [List<Object?> parameters = const []]) {
    final condition = "phase IN ('active','fallback','closed') AND ($where)";
    _db.execute('DELETE FROM outbox WHERE visit_key IN (SELECT local_key FROM visits WHERE $condition)', parameters);
    _db.execute(
      "UPDATE visits SET phase='cancelled',revision=revision+1,memory_pending=0 WHERE $condition",
      parameters,
    );
  }

  void _pauseGuests() {
    const condition = "self_role='host' AND phase IN ('active','fallback','closed')";
    _db.execute('UPDATE visits SET revision=revision+1 WHERE $condition');
  }

  void _writeVisit(SocialVisit value) => _db.execute(
    'UPDATE visits SET revision=?,phase=?,data=?,memory_pending=? WHERE local_key=?',
    [value.revision, value.phase.name, jsonEncode(_visitJson(value)), value.memoryPending ? 1 : 0, value.localKey],
  );

  void _queueVisitMail(SocialVisit value, Uint8List frame) =>
      _db.execute('INSERT INTO outbox(fish,frame,visit_key) VALUES (?,?,?)', [value.peerFishId, frame, value.localKey]);

  bool receivePostcard(VisitPostcard postcard) => _transaction(() {
    final peer = postcard.guest.fishId;
    if (!hasNeighbor(peer)) return false;
    final id = 'received.$peer.${postcard.id}';
    _db.execute('INSERT OR IGNORE INTO receipts(id,peer) VALUES (?,?)', [id, peer]);
    if (_db.updatedRows == 0) return false;
    _savePostcard(postcard, id);
    return true;
  });

  void finishVisit(VisitPostcard postcard, Uint8List frame) => _transaction(() {
    final peer = postcard.host.fishId;
    if (!hasNeighbor(peer)) throw const SocialException(SocialFailure.neighborGone);
    if (_db.select('SELECT 1 FROM receipts WHERE id=?', [postcard.id]).isNotEmpty) return;
    final cap = _db.select('SELECT cap FROM settings').single['cap'] as int?;
    if (cap != null) {
      final visits = _guestVisitsToday(peer, postcard.at);
      if (visits >= cap) throw const SocialException(SocialFailure.dailyCapReached);
    }
    _db.execute('INSERT INTO receipts(id,peer,sent_at) VALUES (?,?,?)', [
      postcard.id,
      peer,
      postcard.at.millisecondsSinceEpoch,
    ]);
    _db.execute('INSERT OR REPLACE INTO visit_clock VALUES (1,?)', [postcard.at.millisecondsSinceEpoch]);
    _savePostcard(postcard, postcard.id);
    _db.execute('INSERT INTO outbox(fish,frame) VALUES (?,?)', [peer, frame]);
  });

  void _savePostcard(VisitPostcard card, String localId) {
    final data = {
      'kind': card.kind.name,
      'guest': _cardJson(card.guest),
      'host': _cardJson(card.host),
      'report': card.report,
      'guestGift': card.guestGift,
      'hostGift': card.hostGift,
      'transcript': [
        for (final line in card.transcript) [line.speaker.name, line.text],
      ],
    };
    _db.execute('INSERT INTO postcards(id,at,data,seen,kept) VALUES (?,?,?,?,?)', [
      localId,
      card.at.millisecondsSinceEpoch,
      jsonEncode(data),
      card.read ? 1 : 0,
      card.kept ? 1 : 0,
    ]);
    // Retain by arrival so a remote device's incorrect clock can't evict later arrivals.
    _db.execute(
      'DELETE FROM postcards WHERE rowid IN '
      '(SELECT rowid FROM postcards WHERE kept=0 ORDER BY rowid DESC LIMIT -1 OFFSET ?)',
      [recentPostcards],
    );
  }

  void markRead(String id) => _db.execute('UPDATE postcards SET seen=1 WHERE id=? AND seen=0', [id]);
  void keepPostcard(String id) => _db.execute('UPDATE postcards SET kept=1 WHERE id=? AND kept=0', [id]);
}

class _IdentityMismatch extends StateError {
  _IdentityMismatch() : super('The social database belongs to another identity.');
}

const _sendableMail = '''
  (visit_key IS NULL OR EXISTS (
    SELECT 1 FROM visits v,settings s WHERE v.local_key=outbox.visit_key
    AND (v.self_role='guest' OR (s.hidden=0 AND s.receive_guests=1))
  ))
''';

bool _visitTransition(SocialVisit before, SocialVisit after) {
  final count = after.prefix.length;
  if (count > 4 || after.realCount < 0 || after.realCount > count) return false;
  if (after.phase == SocialVisitPhase.closed && after.finishedAt == null) return false;
  final guest = before.selfRole == VisitSpeaker.guest;
  var protected = before.prefix.length;
  switch ((before.phase, after.phase)) {
    case (SocialVisitPhase.active, SocialVisitPhase.active):
      if (count != before.prefix.length + 1) return false;
      final real = !guest && count.isEven ? count - 1 : count;
      if (after.realCount != real || (guest && count == 4)) return false;
      break;
    case (SocialVisitPhase.active, SocialVisitPhase.fallback):
      if (!guest || count != before.prefix.length || after.realCount != before.realCount) return false;
      break;
    case (SocialVisitPhase.active, SocialVisitPhase.closed):
      if (count != 4) return false;
      if (guest) {
        if (before.prefix.length != 3 || after.realCount != 4) return false;
      } else {
        // An end may authenticate the guest's following line, but cannot
        // invent a real host reply that this phone never generated.
        final mostReal = before.prefix.length == 2 ? 3 : before.prefix.length;
        if (after.realCount < before.realCount || after.realCount > mostReal) return false;
        protected = after.realCount < before.prefix.length ? after.realCount : before.prefix.length;
      }
      break;
    case (SocialVisitPhase.fallback, SocialVisitPhase.closed):
      if (!guest || count != 4 || after.realCount != before.realCount) return false;
      break;
    default:
      return false;
  }
  for (var i = 0; i < count; i++) {
    if (after.prefix[i].speaker != (i.isEven ? VisitSpeaker.guest : VisitSpeaker.host)) return false;
    if (i < protected &&
        (after.prefix[i].speaker != before.prefix[i].speaker || after.prefix[i].text != before.prefix[i].text)) {
      return false;
    }
  }
  if (count >= 1 && after.guestGift == null || count >= 2 && after.hostGift == null) return false;
  if (before.guestGift != null && after.guestGift != before.guestGift) return false;
  final lockedHostGift =
      guest || before.realCount >= 2 || after.realCount >= 2 || after.phase == SocialVisitPhase.active;
  if (lockedHostGift && before.hostGift != null && after.hostGift != before.hostGift) return false;
  return true;
}

Map<String, Object?> _visitJson(SocialVisit value) => {
  'id': value.id,
  'guest': _cardJson(value.guest),
  'host': _cardJson(value.host),
  'guestWire': value.guestWire,
  'hostWire': value.hostWire,
  'startedAt': value.startedAt.millisecondsSinceEpoch,
  'deadline': value.deadline.millisecondsSinceEpoch,
  'finishedAt': value.finishedAt?.millisecondsSinceEpoch,
  'gift': value.gift.name,
  'note': value.note,
  'prefix': [
    for (final line in value.prefix) [line.speaker.name, line.text],
  ],
  'guestGift': value.guestGift,
  'hostGift': value.hostGift,
  'realCount': value.realCount,
  'memoryScope': value.memoryScope,
  'memoryText': value.memoryText,
  'report': value.report,
};

SocialVisit _readVisit(Row row) {
  final data = _map(row['data'] as String);
  return SocialVisit(
    id: data['id'] as String,
    localKey: row['local_key'] as String,
    selfRole: VisitSpeaker.values.byName(row['self_role'] as String),
    guest: _readCard(data['guest'] as Map<String, dynamic>),
    host: _readCard(data['host'] as Map<String, dynamic>),
    guestWire: data['guestWire'] as String,
    hostWire: data['hostWire'] as String,
    rosterGeneration: row['generation'] as int,
    admittedAt: _date(row['admitted_at'] as int),
    startedAt: _date(data['startedAt'] as int),
    deadline: _date(data['deadline'] as int),
    finishedAt: data['finishedAt'] == null ? null : _date(data['finishedAt'] as int),
    gift: VisitGift.values.byName(data['gift'] as String),
    note: data['note'] as String?,
    prefix: [
      for (final line in data['prefix'] as List)
        VisitLine(VisitSpeaker.values.byName(line[0] as String), line[1] as String),
    ],
    guestGift: data['guestGift'] as String?,
    hostGift: data['hostGift'] as String?,
    revision: row['revision'] as int,
    phase: SocialVisitPhase.values.byName(row['phase'] as String),
    realCount: data['realCount'] as int,
    memoryScope: data['memoryScope'] as String?,
    memoryPending: row['memory_pending'] == 1,
    memoryText: data['memoryText'] as String?,
    report: data['report'] as String?,
  );
}

String _digest(String token) => sha256.convert(utf8.encode(token)).toString();
Map<String, dynamic> _map(String raw) => jsonDecode(raw) as Map<String, dynamic>;
DateTime _date(int ms) => DateTime.fromMillisecondsSinceEpoch(ms);
Map<String, Object?> _cardJson(SocialCard card) {
  final island = card.island;
  return {
    'fishId': card.fishId,
    'fishName': card.fishName,
    'ownerAlias': card.ownerAlias,
    'publicPersona': card.publicPersona,
    'tags': card.tags,
    'greetingLine': card.greetingLine,
    'githubLogin': card.githubLogin,
    if (island != null)
      'island': {
        'attestationVersion': 2,
        'serialNo': island.serialNo,
        'dna': island.dna.toJson(),
        'handle': island.handle,
      },
  };
}

SocialCard? _optionalCard(String? encoded) => encoded == null ? null : _readCard(_map(encoded));

SocialCard _readCard(Map<String, dynamic> value) {
  final island = value['island'] as Map<String, dynamic>?;
  return SocialCard(
    fishId: value['fishId'] as String,
    fishName: value['fishName'] as String,
    ownerAlias: value['ownerAlias'] as String,
    publicPersona: value['publicPersona'] as String,
    tags: (value['tags'] as List).cast<String>(),
    greetingLine: value['greetingLine'] as String,
    githubLogin: value['githubLogin'] as String?,
    localDraftGeneration: value['draftGeneration'] as int?,
    // Older projections predate verification against the card's fish ID.
    island: island == null || island['attestationVersion'] != 2
        ? null
        : SocialIsland(
            serialNo: island['serialNo'] as int,
            handle: island['handle'] as String?,
            dna: WhaleIslandDna.fromJson(island['dna'])!,
          ),
  );
}

VisitPostcard _readPostcard(Row row) {
  final data = _map(row['data'] as String);
  return VisitPostcard(
    id: row['id'] as String,
    kind: PostcardKind.values.byName(data['kind'] as String),
    guest: _readCard(data['guest'] as Map<String, dynamic>),
    host: _readCard(data['host'] as Map<String, dynamic>),
    at: _date(row['at'] as int),
    report: data['report'] as String,
    read: row['seen'] == 1,
    kept: row['kept'] == 1,
    guestGift: data['guestGift'] as String,
    hostGift: data['hostGift'] as String,
    transcript: [
      for (final line in data['transcript'] as List)
        VisitLine(VisitSpeaker.values.byName(line[0] as String), line[1] as String),
    ],
  );
}
