-- Written by CompanionMemoryStore at b4b3a600de04b0bd6b1be74836542642bbb462e2.
-- The owner saved “蓝色 信封。”, received the five other messages, then deleted that card.
-- This is every nonempty table after closing that store. char() preserves the original line separators.
BEGIN;
DELETE FROM memory_archive;
INSERT INTO memory_archive (singleton, id, next_seq, cursor_seq, control_revision, history_after_seq, memory_revision, maintenance_revision, widget_clear_pending, light_session_id, followup_after_seq)
VALUES (1, '00000000-0000-4000-9000-000000000001', 8, 1, 2, 7, 2, 0, 1, 'light:00000000-0000-4000-9000-000000000002', 0);
INSERT INTO memory_messages (id, session_id, first_seq, source_rev, event_seq, role, scope, text, said_at_utc, offset_minutes, edited_at_utc, zone_id, offset_seconds, character_id, screen_saw, screen_app_label)
VALUES ('fact', 'folder', 1, 1, 1, 'user', 'real', '蓝色 信封。', 1000, 480, NULL, NULL, NULL, NULL, NULL, NULL);
INSERT INTO memory_messages (id, session_id, first_seq, source_rev, event_seq, role, scope, text, said_at_utc, offset_minutes, edited_at_utc, zone_id, offset_seconds, character_id, screen_saw, screen_app_label)
VALUES ('ls', 'folder', 2, 1, 2, 'user', 'real', '地图上有艘船。蓝色' || char(8232) || '信封！底层放黑色铅笔。', 1200, 480, NULL, NULL, NULL, NULL, NULL, NULL);
INSERT INTO memory_messages (id, session_id, first_seq, source_rev, event_seq, role, scope, text, said_at_utc, offset_minutes, edited_at_utc, zone_id, offset_seconds, character_id, screen_saw, screen_app_label)
VALUES ('ps', 'folder', 3, 1, 3, 'user', 'real', '地图上有艘船。蓝色' || char(8233) || '信封？底层放黑色铅笔。', 1200, 480, NULL, NULL, NULL, NULL, NULL, NULL);
INSERT INTO memory_messages (id, session_id, first_seq, source_rev, event_seq, role, scope, text, said_at_utc, offset_minutes, edited_at_utc, zone_id, offset_seconds, character_id, screen_saw, screen_app_label)
VALUES ('vt', 'folder', 4, 1, 4, 'user', 'real', '地图上有艘船。蓝色' || char(11) || '信封!底层放黑色铅笔。', 1200, 480, NULL, NULL, NULL, NULL, NULL, NULL);
INSERT INTO memory_messages (id, session_id, first_seq, source_rev, event_seq, role, scope, text, said_at_utc, offset_minutes, edited_at_utc, zone_id, offset_seconds, character_id, screen_saw, screen_app_label)
VALUES ('ff', 'folder', 5, 1, 5, 'user', 'real', '地图上有艘船。蓝色' || char(12) || '信封?底层放黑色铅笔。', 1200, 480, NULL, NULL, NULL, NULL, NULL, NULL);
INSERT INTO memory_messages (id, session_id, first_seq, source_rev, event_seq, role, scope, text, said_at_utc, offset_minutes, edited_at_utc, zone_id, offset_seconds, character_id, screen_saw, screen_app_label)
VALUES ('title', 'folder', 6, 1, 6, 'user', 'real', '书名是《序。蓝色' || char(8232) || '信封！后记》。', 1300, 480, NULL, NULL, NULL, NULL, NULL, NULL);
INSERT INTO memory_events (seq, message_id, source_rev, state, reason, batch_id, format_failures, queued_at_ms, excluded_facts, applied_extraction_turn)
VALUES (1, 'fact', 1, 'skipped', 'history_cutoff', NULL, 0, 1795260000123, '[{"text":"蓝色 信封。","after_seq":7}]', NULL);
INSERT INTO memory_events (seq, message_id, source_rev, state, reason, batch_id, format_failures, queued_at_ms, excluded_facts, applied_extraction_turn)
VALUES (2, 'ls', 1, 'pending', NULL, NULL, 0, 1795260000123, '[{"text":"蓝色 信封。","after_seq":7}]', NULL);
INSERT INTO memory_events (seq, message_id, source_rev, state, reason, batch_id, format_failures, queued_at_ms, excluded_facts, applied_extraction_turn)
VALUES (3, 'ps', 1, 'pending', NULL, NULL, 0, 1795260000123, '[{"text":"蓝色 信封。","after_seq":7}]', NULL);
INSERT INTO memory_events (seq, message_id, source_rev, state, reason, batch_id, format_failures, queued_at_ms, excluded_facts, applied_extraction_turn)
VALUES (4, 'vt', 1, 'pending', NULL, NULL, 0, 1795260000123, '[{"text":"蓝色 信封。","after_seq":7}]', NULL);
INSERT INTO memory_events (seq, message_id, source_rev, state, reason, batch_id, format_failures, queued_at_ms, excluded_facts, applied_extraction_turn)
VALUES (5, 'ff', 1, 'pending', NULL, NULL, 0, 1795260000123, '[{"text":"蓝色 信封。","after_seq":7}]', NULL);
INSERT INTO memory_events (seq, message_id, source_rev, state, reason, batch_id, format_failures, queued_at_ms, excluded_facts, applied_extraction_turn)
VALUES (6, 'title', 1, 'pending', NULL, NULL, 0, 1795260000123, '[]', NULL);
INSERT INTO memory_agent_turns (id, origin_kind, source_message_id, source_rev, claim_id, character_id, archive_id, memory_revision, control_revision, shown_cards, changed_cards, closed)
VALUES ('00000000-0000-4000-9000-000000000003', 'chat', 'fact', 1, NULL, NULL, '00000000-0000-4000-9000-000000000001', 1, 1, '{"00000000-0000-4000-9000-000000000004":1}', '["00000000-0000-4000-9000-000000000004"]', 1);
INSERT INTO memory_agent_calls (turn_id, call_id, tool_name, input_sha256, item_no, state, code, target_id, changed_cards, before_control_revision, after_control_revision, task_id, task_rev)
VALUES ('00000000-0000-4000-9000-000000000003', 'put-away-original', 'remember', 'c48d16d15c593a3c5e365173d9977c4c9cd59f9b1ab2eedbe538d22ea2466cd7', 0, 'applied', NULL, '00000000-0000-4000-9000-000000000004', '["00000000-0000-4000-9000-000000000004"]', 0, 1, NULL, NULL);
COMMIT;
