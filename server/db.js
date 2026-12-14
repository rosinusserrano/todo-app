// Sync server storage.
//
// The schema deliberately mirrors the client's local SQLite, with three
// additions that make rows syncable:
//
//   uuid       - client-generated primary key. Replaces the old AUTOINCREMENT
//                integer ids, which collided the moment two devices created a
//                row while offline.
//   updated_at - RFC 3339, set by whichever device last touched the row. This
//                is the *conflict* signal: merges are last-write-wins on it.
//   deleted_at - tombstone. Rows are never hard-deleted, because a peer cannot
//                tell "deleted elsewhere" from "not yet seen" if the row just
//                vanishes.
//
// `seq` is separate from `updated_at` on purpose. It is a server-assigned
// monotonic counter used only as the pull cursor. Using wall-clock time as a
// cursor loses writes whenever a device's clock is behind the server's, which
// is exactly the situation a phone roaming between timezones creates.

import Database from 'better-sqlite3';
import { mkdirSync } from 'node:fs';
import { dirname } from 'node:path';

import { PROTOCOL } from './protocol.js';
import { deletePushFor, initPush } from './push.js';
import { deleteBlobsFor, initBlobs } from './blobs.js';
import { deleteUserIdentity, initUsers } from './users.js';
import { deleteTrafficFor, initTraffic } from './traffic.js';

export function openDb(path) {
  mkdirSync(dirname(path), { recursive: true });
  const db = new Database(path);
  db.pragma('journal_mode = WAL');
  db.pragma('foreign_keys = ON');
  init(db);
  return db;
}

function init(db) {
  // Who the user_id on every row below refers to.
  initUsers(db);

  // Server-assigned cursor. A single row holding the last handed-out seq.
  //
  // Deliberately global rather than per user: it only ever has to be
  // *monotonic*, and one counter shared by everyone still is. A user's cursor
  // therefore skips numbers whenever someone else writes, which costs nothing -
  // no row of theirs can ever be assigned a seq below a cursor they have
  // already been handed.
  db.exec(`
    CREATE TABLE IF NOT EXISTS meta (
      key   TEXT PRIMARY KEY,
      value TEXT NOT NULL
    );
    INSERT OR IGNORE INTO meta (key, value) VALUES ('seq', '0');

    CREATE TABLE IF NOT EXISTS workspaces (
      uuid       TEXT NOT NULL,
      user_id    TEXT NOT NULL,
      name       TEXT NOT NULL,
      color      TEXT NOT NULL,
      sort_order INTEGER NOT NULL DEFAULT 0,
      shortcuts  TEXT,
      parent_uuid TEXT,
      archived_at TEXT,
      stale_days INTEGER,
      created_at TEXT NOT NULL,
      updated_at TEXT NOT NULL,
      deleted_at TEXT,
      seq        INTEGER NOT NULL,
      PRIMARY KEY (user_id, uuid)
    );

    CREATE TABLE IF NOT EXISTS tasks (
      uuid           TEXT NOT NULL,
      user_id        TEXT NOT NULL,
      workspace_uuid TEXT NOT NULL,
      text           TEXT NOT NULL,
      created_at     TEXT NOT NULL,
      completed_at   TEXT,
      sort_order     INTEGER NOT NULL DEFAULT 0,
      in_progress    INTEGER NOT NULL DEFAULT 0,
      remind_at      TEXT,
      group_uuid     TEXT,
      -- The calendar event this task is planned into, or null. Nullable and
      -- unconstrained: the merge writes whatever the push carried, and the
      -- event it names may legitimately arrive in a later push than the task.
      event_uuid     TEXT,
      -- The long form of the task, and how loudly it is asking. Both carry a
      -- default that is what every pre-v11 row means, so a client that has not
      -- been updated yet keeps pushing rows this table accepts.
      notes          TEXT NOT NULL DEFAULT '',
      priority       INTEGER NOT NULL DEFAULT 0,
      -- How the task repeats, null for a one-off. The period only: the time of
      -- day is remind_at's. Unconstrained here for the same reason event_uuid
      -- is - the server does not interpret the rule, it carries it.
      recur          TEXT,
      -- The rest of a repeat (client v15), and the server interprets none of
      -- it either. recur_from is 'schedule' or 'completion'; recur_lead is
      -- minutes before the due time at which the next occurrence is written,
      -- with null meaning "when the last one is ticked"; recur_text and
      -- recur_notes carry the unexpanded template, so $(month) is not eaten by
      -- the first occurrence that renders it.
      --
      -- recur_from is **nullable here and NOT NULL on the client**, for the
      -- same reason review_every_days is: the merge writes row[field] ?? null
      -- for every column in TABLES, so a client that predates this column
      -- pushes a task with no recur_from at all - and a NOT NULL would turn
      -- that into a constraint failure that rejects the whole push, for every
      -- task, from every device that has not been updated. Null reads back as
      -- 'schedule', which is what such a row means.
      recur_from     TEXT,
      recur_lead     INTEGER,
      recur_text     TEXT,
      recur_notes    TEXT,
      -- A voice note: the SHA-256 of its bytes (blobs.js) and its length.
      audio          TEXT,
      audio_ms       INTEGER,
      updated_at     TEXT NOT NULL,
      deleted_at     TEXT,
      seq            INTEGER NOT NULL,
      PRIMARY KEY (user_id, uuid)
    );

    CREATE TABLE IF NOT EXISTS parked_groups (
      uuid              TEXT NOT NULL,
      user_id           TEXT NOT NULL,
      workspace_uuid    TEXT NOT NULL,
      title             TEXT NOT NULL,
      -- Nullable, unlike the client's column: the merge writes whatever the
      -- push carried, and a NOT NULL here would turn one malformed row into a
      -- rejected sync for the whole device.
      review_every_days INTEGER,
      last_reviewed_at  TEXT,
      sort_order        INTEGER NOT NULL DEFAULT 0,
      created_at        TEXT NOT NULL,
      updated_at        TEXT NOT NULL,
      deleted_at        TEXT,
      seq               INTEGER NOT NULL,
      PRIMARY KEY (user_id, uuid)
    );

    -- Attachment *metadata* only. The bytes are not synced: this protocol is
    -- one JSON round trip of rows, and pushing documents through it would make
    -- every sync wait on the largest file anyone ever attached. The sha256 is
    -- the address a later blob endpoint would serve them from.
    CREATE TABLE IF NOT EXISTS attachments (
      uuid       TEXT NOT NULL,
      user_id    TEXT NOT NULL,
      task_uuid  TEXT NOT NULL,
      filename   TEXT NOT NULL,
      size       INTEGER,
      sha256     TEXT NOT NULL,
      created_at TEXT NOT NULL,
      updated_at TEXT NOT NULL,
      deleted_at TEXT,
      seq        INTEGER NOT NULL,
      PRIMARY KEY (user_id, uuid)
    );

    CREATE TABLE IF NOT EXISTS side_thoughts (
      uuid        TEXT NOT NULL,
      user_id     TEXT NOT NULL,
      text        TEXT NOT NULL,
      created_at  TEXT NOT NULL,
      resolved_at TEXT,
      audio       TEXT,
      audio_ms    INTEGER,
      remind_at   TEXT,
      updated_at  TEXT NOT NULL,
      deleted_at  TEXT,
      seq         INTEGER NOT NULL,
      PRIMARY KEY (user_id, uuid)
    );

    -- A per-workspace journal: timestamped notes. Unlike side_thoughts this
    -- carries a workspace_uuid, since the log belongs to one workspace rather
    -- than the whole account.
    -- The journal's title and text are ciphertext whenever encrypted is 1:
    -- encryption is optional on the client (on only when a password is set),
    -- and when it is on the server stores and relays AES-GCM blobs it cannot
    -- read. That is deliberate - the server stays zero-knowledge about any
    -- encrypted journal content.
    CREATE TABLE IF NOT EXISTS journal_entries (
      uuid           TEXT NOT NULL,
      user_id        TEXT NOT NULL,
      workspace_uuid TEXT NOT NULL,
      title          TEXT NOT NULL DEFAULT '',
      text           TEXT NOT NULL,
      encrypted      INTEGER NOT NULL DEFAULT 0,
      created_at     TEXT NOT NULL,
      updated_at     TEXT NOT NULL,
      deleted_at     TEXT,
      seq            INTEGER NOT NULL,
      PRIMARY KEY (user_id, uuid)
    );

    -- A calendar is a coloured container for events. workspace_uuid is set
    -- when the calendar belongs to a workspace, in which case its uuid is that
    -- workspace's uuid, and null for a standalone one ("Workout"). Nullable
    -- here for the same reason review_every_days is: the merge writes whatever
    -- the push carried, and a NOT NULL would turn one malformed row into a
    -- rejected sync for the whole device.
    CREATE TABLE IF NOT EXISTS calendars (
      uuid           TEXT NOT NULL,
      user_id        TEXT NOT NULL,
      workspace_uuid TEXT,
      name           TEXT,
      color          TEXT,
      notify_minutes INTEGER,
      sort_order     INTEGER NOT NULL DEFAULT 0,
      created_at     TEXT NOT NULL,
      updated_at     TEXT NOT NULL,
      deleted_at     TEXT,
      seq            INTEGER NOT NULL,
      PRIMARY KEY (user_id, uuid)
    );

    -- start_at/end_at are UTC instants, not wall-clock readings, so an event
    -- keeps its moment when a device crosses a timezone. notify_minutes is the
    -- per-event override of its calendar's rule: null inherits, -1 is silent.
    CREATE TABLE IF NOT EXISTS calendar_events (
      uuid           TEXT NOT NULL,
      user_id        TEXT NOT NULL,
      calendar_uuid  TEXT NOT NULL,
      title          TEXT NOT NULL,
      description    TEXT,
      start_at       TEXT NOT NULL,
      end_at         TEXT NOT NULL,
      notify_minutes INTEGER,
      recur          TEXT,
      all_day        INTEGER NOT NULL DEFAULT 0,
      feed_uuid      TEXT,
      series_uuid    TEXT,
      occurrence_at  TEXT,
      cancelled      INTEGER,
      created_at     TEXT NOT NULL,
      updated_at     TEXT NOT NULL,
      deleted_at     TEXT,
      seq            INTEGER NOT NULL,
      PRIMARY KEY (user_id, uuid)
    );

    -- A subscribed calendar (client v16): where to fetch and which calendar
    -- its events land in. The events are ordinary calendar_events rows carrying
    -- feed_uuid. Every payload column nullable, for the reason recur_from is:
    -- mergeRow writes row[field] ?? null, so NOT NULL is one malformed peer
    -- away from a constraint failure that aborts a whole push.
    CREATE TABLE IF NOT EXISTS calendar_feeds (
      uuid          TEXT NOT NULL,
      user_id       TEXT NOT NULL,
      calendar_uuid TEXT,
      name          TEXT,
      url           TEXT,
      alerts        INTEGER,
      created_at    TEXT,
      updated_at    TEXT NOT NULL,
      deleted_at    TEXT,
      seq           INTEGER NOT NULL,
      PRIMARY KEY (user_id, uuid)
    );

    -- The shopping list (client v17, protocol 3): one open list at a time,
    -- archived when finished, and its items. Nullable for the same reason.
    CREATE TABLE IF NOT EXISTS lists (
      uuid        TEXT NOT NULL,
      user_id     TEXT NOT NULL,
      name        TEXT,
      archived_at TEXT,
      created_at  TEXT,
      updated_at  TEXT NOT NULL,
      deleted_at  TEXT,
      seq         INTEGER NOT NULL,
      PRIMARY KEY (user_id, uuid)
    );

    CREATE TABLE IF NOT EXISTS list_items (
      uuid       TEXT NOT NULL,
      user_id    TEXT NOT NULL,
      list_uuid  TEXT,
      text       TEXT,
      checked_at TEXT,
      sort_order INTEGER,
      section    INTEGER,
      created_at TEXT,
      updated_at TEXT NOT NULL,
      deleted_at TEXT,
      seq        INTEGER NOT NULL,
      PRIMARY KEY (user_id, uuid)
    );

    -- Collections (client v18, protocol 4): a workspace's tables with fields
    -- defined first. Fields are rows of their own; an entry's data is a JSON
    -- object keyed by field uuid. Nullable for the same reason.
    CREATE TABLE IF NOT EXISTS collections (
      uuid           TEXT NOT NULL,
      user_id        TEXT NOT NULL,
      workspace_uuid TEXT,
      name           TEXT,
      sort_order     INTEGER,
      created_at     TEXT,
      updated_at     TEXT NOT NULL,
      deleted_at     TEXT,
      seq            INTEGER NOT NULL,
      PRIMARY KEY (user_id, uuid)
    );

    CREATE TABLE IF NOT EXISTS collection_fields (
      uuid            TEXT NOT NULL,
      user_id         TEXT NOT NULL,
      collection_uuid TEXT,
      name            TEXT,
      kind            TEXT,
      options         TEXT,
      sort_order      INTEGER,
      created_at      TEXT,
      updated_at      TEXT NOT NULL,
      deleted_at      TEXT,
      seq             INTEGER NOT NULL,
      PRIMARY KEY (user_id, uuid)
    );

    CREATE TABLE IF NOT EXISTS collection_entries (
      uuid            TEXT NOT NULL,
      user_id         TEXT NOT NULL,
      collection_uuid TEXT,
      data            TEXT,
      sort_order      INTEGER,
      created_at      TEXT,
      updated_at      TEXT NOT NULL,
      deleted_at      TEXT,
      seq             INTEGER NOT NULL,
      PRIMARY KEY (user_id, uuid)
    );

    -- Timed notifications (client v26, protocol 11): words, a first time and
    -- an optional repeat rule, expanded on the way out like a calendar
    -- event's. Nullable for the same reason.
    CREATE TABLE IF NOT EXISTS pings (
      uuid       TEXT NOT NULL,
      user_id    TEXT NOT NULL,
      text       TEXT,
      at         TEXT,
      recur      TEXT,
      created_at TEXT,
      updated_at TEXT NOT NULL,
      deleted_at TEXT,
      seq        INTEGER NOT NULL,
      PRIMARY KEY (user_id, uuid)
    );

    CREATE INDEX IF NOT EXISTS idx_workspaces_pull     ON workspaces      (user_id, seq);
    CREATE INDEX IF NOT EXISTS idx_tasks_pull           ON tasks           (user_id, seq);
    CREATE INDEX IF NOT EXISTS idx_side_thoughts_pull   ON side_thoughts   (user_id, seq);
    CREATE INDEX IF NOT EXISTS idx_parked_groups_pull   ON parked_groups   (user_id, seq);
    CREATE INDEX IF NOT EXISTS idx_attachments_pull     ON attachments     (user_id, seq);
    CREATE INDEX IF NOT EXISTS idx_journal_entries_pull ON journal_entries (user_id, seq);
    CREATE INDEX IF NOT EXISTS idx_calendars_pull       ON calendars       (user_id, seq);
    CREATE INDEX IF NOT EXISTS idx_calendar_events_pull ON calendar_events (user_id, seq);
    CREATE INDEX IF NOT EXISTS idx_calendar_feeds_pull  ON calendar_feeds  (user_id, seq);
    CREATE INDEX IF NOT EXISTS idx_lists_pull           ON lists           (user_id, seq);
    CREATE INDEX IF NOT EXISTS idx_list_items_pull      ON list_items      (user_id, seq);
    CREATE INDEX IF NOT EXISTS idx_collections_pull        ON collections        (user_id, seq);
    CREATE INDEX IF NOT EXISTS idx_collection_fields_pull  ON collection_fields  (user_id, seq);
    CREATE INDEX IF NOT EXISTS idx_collection_entries_pull ON collection_entries (user_id, seq);
    CREATE INDEX IF NOT EXISTS idx_pings_pull              ON pings              (user_id, seq);
  `);

  // `CREATE TABLE IF NOT EXISTS` above does nothing to a database that already
  // exists, so columns added later need adding explicitly. A server that has
  // been running since before reminders would otherwise reject every task push
  // with "no column named remind_at".
  addColumn(db, 'tasks', 'remind_at', 'TEXT');
  addColumn(db, 'tasks', 'group_uuid', 'TEXT');
  // Tasks gained a block of time they can be planned into. A server that
  // predates it has the table but not the column, and would reject every task
  // push without this.
  addColumn(db, 'tasks', 'event_uuid', 'TEXT');
  // Notes and the priority flag arrived together. A server that predates them
  // has the table but not the columns, and would reject every task push.
  addColumn(db, 'tasks', 'notes', "TEXT NOT NULL DEFAULT ''");
  addColumn(db, 'tasks', 'priority', 'INTEGER NOT NULL DEFAULT 0');
  // Recurrence. Nullable, and null is what every pre-v12 row means: a one-off.
  addColumn(db, 'tasks', 'recur', 'TEXT');
  // The other three quarters of a repeat (client v15). A server that predates
  // them has the table but not the columns, and would drop recur_from,
  // recur_lead and the template on the floor - which is exactly the 0.24.0
  // failure the protocol number exists to catch, and is silent without them.
  addColumn(db, 'tasks', 'recur_from', 'TEXT');
  addColumn(db, 'tasks', 'recur_lead', 'INTEGER');
  addColumn(db, 'tasks', 'recur_text', 'TEXT');
  addColumn(db, 'tasks', 'recur_notes', 'TEXT');
  // The same on a block of time (client v13). A repeating block stays one row -
  // the client expands its occurrences for display and never writes them - so
  // this column is the whole of the feature as far as the server is concerned.
  addColumn(db, 'calendar_events', 'recur', 'TEXT');
  // Whole days (client v14). 0 is what every existing row means: a span of
  // hours. The instants are unchanged - this only says how to draw it.
  addColumn(db, 'calendar_events', 'all_day', 'INTEGER NOT NULL DEFAULT 0');
  // The subscription that wrote an event (client v16), which is what makes it
  // read-only on every device. Without the column a server would drop it and
  // hand the event back editable.
  addColumn(db, 'calendar_events', 'feed_uuid', 'TEXT');
  // A server that first synced a journal before entries had titles has the
  // table but not these columns; without them a journal push would fail.
  addColumn(db, 'journal_entries', 'title', "TEXT NOT NULL DEFAULT ''");
  addColumn(db, 'journal_entries', 'encrypted', 'INTEGER NOT NULL DEFAULT 0');
  // Attachments gained a second possible owner when calendar events could
  // carry them. A server that predates the calendar has the table but not the
  // column, and would reject every attachment push without this.
  addColumn(db, 'attachments', 'event_uuid', 'TEXT');
  // A workspace's other names in a task title (protocol 5).
  addColumn(db, 'workspaces', 'shortcuts', 'TEXT');
  // Projects: a workspace inside a workspace, and its archive (protocol 7).
  addColumn(db, 'workspaces', 'parent_uuid', 'TEXT');
  addColumn(db, 'workspaces', 'archived_at', 'TEXT');
  // Automatic overdue, in days (protocol 10).
  addColumn(db, 'workspaces', 'stale_days', 'INTEGER');
  // A voice note on a thought, and on the task a thought became (protocol 6).
  // The bytes are not a column - see blobs.js.
  addColumn(db, 'side_thoughts', 'audio', 'TEXT');
  addColumn(db, 'side_thoughts', 'audio_ms', 'INTEGER');
  addColumn(db, 'tasks', 'audio', 'TEXT');
  addColumn(db, 'tasks', 'audio_ms', 'INTEGER');
  // A reminder on a thought (protocol 8): "keys, in 10 minutes".
  addColumn(db, 'side_thoughts', 'remind_at', 'TEXT');
  // One occurrence of a series changed or skipped on its own (protocol 9):
  // a row standing in for it. Nullable, cancelled included - an older
  // client's push carries none of the three.
  addColumn(db, 'calendar_events', 'series_uuid', 'TEXT');
  addColumn(db, 'calendar_events', 'occurrence_at', 'TEXT');
  addColumn(db, 'calendar_events', 'cancelled', 'INTEGER');
  // A list item that is a section's heading ("Rewe", "evening"), protocol 9.
  addColumn(db, 'list_items', 'section', 'INTEGER');

  // Web Push subscriptions and what has been sent - see push.js. Not in
  // TABLES: they are this server's own bookkeeping and never sync.
  initPush(db);
  // The bytes a row names by digest - see blobs.js. Not in TABLES either.
  initBlobs(db);
  initTraffic(db);
}

/**
 * Add a column if the table does not already have it. SQLite has no
 * `ADD COLUMN IF NOT EXISTS`, so the check is against the table info.
 */
function addColumn(db, table, column, type) {
  const has = db
    .prepare(`SELECT 1 FROM pragma_table_info(?) WHERE name = ?`)
    .get(table, column);
  if (!has) db.exec(`ALTER TABLE ${table} ADD COLUMN ${column} ${type}`);
}

// Column lists drive the generic merge below. `uuid` and the sync bookkeeping
// columns are handled separately, so these are the payload fields only.
export const TABLES = {
  workspaces: [
    'name',
    'color',
    'sort_order',
    'shortcuts',
    'parent_uuid',
    'archived_at',
    'stale_days',
    'created_at',
  ],
  parked_groups: [
    'workspace_uuid',
    'title',
    'review_every_days',
    'last_reviewed_at',
    'sort_order',
    'created_at',
  ],
  tasks: [
    'workspace_uuid',
    'text',
    'created_at',
    'completed_at',
    'sort_order',
    'in_progress',
    'remind_at',
    'group_uuid',
    'event_uuid',
    'notes',
    'priority',
    'recur',
    'recur_from',
    'recur_lead',
    'recur_text',
    'recur_notes',
    'audio',
    'audio_ms',
  ],
  attachments: [
    'task_uuid',
    'event_uuid',
    'filename',
    'size',
    'sha256',
    'created_at',
  ],
  side_thoughts: ['text', 'created_at', 'resolved_at', 'audio', 'audio_ms', 'remind_at'],
  journal_entries: ['workspace_uuid', 'title', 'text', 'encrypted', 'created_at'],
  calendars: [
    'workspace_uuid',
    'name',
    'color',
    'notify_minutes',
    'sort_order',
    'created_at',
  ],
  calendar_events: [
    'calendar_uuid',
    'title',
    'description',
    'start_at',
    'end_at',
    'notify_minutes',
    'recur',
    'all_day',
    'feed_uuid',
    'series_uuid',
    'occurrence_at',
    'cancelled',
    'created_at',
  ],
  calendar_feeds: ['calendar_uuid', 'name', 'url', 'alerts', 'created_at'],
  lists: ['name', 'archived_at', 'created_at'],
  list_items: ['list_uuid', 'text', 'checked_at', 'sort_order', 'created_at', 'section'],
  collections: ['workspace_uuid', 'name', 'sort_order', 'created_at'],
  collection_fields: [
    'collection_uuid',
    'name',
    'kind',
    'options',
    'sort_order',
    'created_at',
  ],
  collection_entries: ['collection_uuid', 'data', 'sort_order', 'created_at'],
  pings: ['text', 'at', 'recur', 'created_at'],
};

// What a client on an older protocol does not have, and so must not be sent.
//
// An older client inserts a pulled row verbatim, so a column it has no column
// for is not ignored - it fails the insert, which aborts its whole merge, and
// that device stops receiving anything at all. Every column added from
// protocol 2 on is listed here with the protocol that brought it; a table
// likewise. A client that does not say which protocol it speaks is 1.
const COLUMN_SINCE = {
  calendar_events: { feed_uuid: 2, series_uuid: 9, occurrence_at: 9, cancelled: 9 },
  workspaces: { shortcuts: 5, parent_uuid: 7, archived_at: 7, stale_days: 10 },
  side_thoughts: { audio: 6, audio_ms: 6, remind_at: 8 },
  tasks: { audio: 6, audio_ms: 6 },
  list_items: { section: 9 },
};
const TABLE_SINCE = {
  calendar_feeds: 2,
  lists: 3,
  list_items: 3,
  collections: 4,
  collection_fields: 4,
  collection_entries: 4,
  pings: 11,
};

function knows(table, field, protocol) {
  return (COLUMN_SINCE[table]?.[field] ?? 1) <= protocol;
}

// Rows an older client must not be sent at all, because without the columns
// that say what they are they read as something else. An exception to a
// series (protocol 9) stripped of series_uuid is a one-off: a skipped Tuesday
// would arrive as a second block on Tuesday. Such a client goes on drawing the
// series as it was, which is behind but not wrong. A list's section heading
// (protocol 9) stripped of `section` is an item to buy called "Rewe".
const ROW_SINCE = {
  calendar_events: [{ since: 9, holds: (row) => row.series_uuid != null }],
  list_items: [{ since: 9, holds: (row) => row.section === 1 }],
};

function withheld(table, row, protocol) {
  return (ROW_SINCE[table] ?? []).some((r) => r.since > protocol && r.holds(row));
}

function nextSeq(db) {
  db.prepare("UPDATE meta SET value = CAST(value AS INTEGER) + 1 WHERE key = 'seq'").run();
  return Number(db.prepare("SELECT value FROM meta WHERE key = 'seq'").get().value);
}

export function currentSeq(db) {
  return Number(db.prepare("SELECT value FROM meta WHERE key = 'seq'").get().value);
}

/**
 * The highest seq this user actually owns a row at - their cursor.
 *
 * Not `currentSeq`, now that a server can hold more than one user: the global
 * counter moves when *anyone* writes, so handing it back as a cursor would make
 * every client see "the cursor changed" every time a different user touched
 * anything, and sync on a poll that has nothing to fetch. It is still a valid
 * watermark (the counter is monotonic, so a later row of theirs is always
 * above it) and a tighter one.
 *
 * Each MAX is served by the (user_id, seq) pull index, so this is one index
 * probe per table, not a scan.
 */
export function userCursor(db, userId) {
  let max = 0;
  for (const table of Object.keys(TABLES)) {
    const row = db.prepare(`SELECT MAX(seq) AS m FROM ${table} WHERE user_id = ?`).get(userId);
    if (row?.m != null && row.m > max) max = Number(row.m);
  }
  return max;
}

/**
 * Remove an account: every row it owns, then the identity and its tokens.
 *
 * A hard DELETE, not a tombstone. Tombstones exist so a *peer* learns about a
 * removal, and the peers here are that user's own devices - which are being
 * cut off at the same moment, and whose local databases this server cannot
 * reach anyway. Keeping tombstones would only keep their contents on a server
 * they no longer have an account on.
 *
 * It lives here rather than in users.js because deleting a user means deleting
 * their rows, and TABLES is what says which those are.
 */
/**
 * What an account keeps on this server: live rows per table, and the bytes of
 * its recordings. For the admin's traffic overview.
 */
export function storedFor(db, userId) {
  let rows = 0;
  for (const table of Object.keys(TABLES)) {
    rows += db
      .prepare(`SELECT COUNT(*) AS n FROM ${table} WHERE user_id = ? AND deleted_at IS NULL`)
      .get(userId).n;
  }
  const blobBytes =
    db.prepare('SELECT COALESCE(SUM(size), 0) AS n FROM blobs WHERE user_id = ?').get(userId)
      .n;
  return { rows, blobBytes };
}

export function purgeUser(db, userId) {
  const run = db.transaction(() => {
    let rows = 0;
    for (const table of Object.keys(TABLES)) {
      rows += db.prepare(`DELETE FROM ${table} WHERE user_id = ?`).run(userId).changes;
    }
    deletePushFor(db, userId);
    deleteBlobsFor(db, userId);
    deleteTrafficFor(db, userId);
    deleteUserIdentity(db, userId);
    return rows;
  });
  return run();
}

/** Whether a stamp says which clock read it: a trailing `Z` or `±HH:MM`. */
function hasZone(s) {
  return /(?:Z|[+-]\d{2}:\d{2})$/.test(s);
}

/**
 * Order two RFC 3339 stamps, newest-positive - as *instants* when both of them
 * say what timezone they were written in, and as text when either does not.
 *
 * Text order is only the same as time order while every stamp carries the same
 * offset, and these do not: they are written as the local reading plus the
 * writing device's offset, so a phone that has flown somewhere starts pushing
 * `T09:30...-04:00` at a moment a desktop back home would call `T15:30+02:00`.
 * Compared as text the phone's newer edit sorts below the desktop's older one
 * and loses the merge - a silent lost update rather than a conflict anyone
 * sees. That is what comparing instants fixes.
 *
 * **Both** stamps have to carry a zone before that is allowed, and the reason
 * is the upgrade. Rows written before the client carried an offset hold a naive
 * wall-clock reading, and `Date.parse` resolves those in *this server's*
 * timezone - which is not the writer's. On a UTC server an old `T15:00` row
 * reads as 15:00Z, so the same client's next edit at `T15:05+02:00` (13:05Z)
 * looks two hours *older*, gets rejected, and is lost: the client clears
 * `dirty` on push whatever the merge decided, so it is never retried. Falling
 * back to text order there is exactly what this function did before it learned
 * to parse anything, and it is right for the same reason it always was - the
 * wall-clock part of a stamp did not change, so an old row and a new one still
 * order against each other correctly. Rows heal as they are rewritten: once
 * both sides carry a zone, the instant comparison takes over.
 */
function compareStamps(a, b) {
  if (hasZone(a) && hasZone(b)) {
    const pa = Date.parse(a);
    const pb = Date.parse(b);
    if (!Number.isNaN(pa) && !Number.isNaN(pb)) return pa - pb;
  }
  return a < b ? -1 : a > b ? 1 : 0;
}

/**
 * Merge one incoming row, last-write-wins on `updated_at`.
 * Returns true if the row was actually written.
 *
 * [protocol] is the client's: see COLUMN_SINCE.
 */
function mergeRow(db, table, userId, row, protocol = PROTOCOL) {
  const fields = TABLES[table];
  const existing = db
    .prepare(`SELECT * FROM ${table} WHERE user_id = ? AND uuid = ?`)
    .get(userId, row.uuid);

  // Ties go to the incumbent: a device replaying an unchanged row must not
  // churn the seq and re-broadcast itself to every other peer.
  if (existing && compareStamps(row.updated_at, existing.updated_at) <= 0) {
    return false;
  }

  const seq = nextSeq(db);
  const cols = ['uuid', 'user_id', ...fields, 'updated_at', 'deleted_at', 'seq'];
  const values = [
    row.uuid,
    userId,
    // A column the client has never heard of keeps what is stored: its
    // absence from the row says nothing about the value.
    ...fields.map((f) =>
      knows(table, f, protocol) ? row[f] ?? null : existing?.[f] ?? null
    ),
    row.updated_at,
    row.deleted_at ?? null,
    seq,
  ];

  db.prepare(
    `INSERT OR REPLACE INTO ${table} (${cols.join(', ')})
     VALUES (${cols.map(() => '?').join(', ')})`
  ).run(...values);
  return true;
}

/**
 * `in_progress` is globally exclusive - at most one task may carry it.
 *
 * Sync can break that invariant in a way single-device code never could: two
 * devices each focus a different task while offline, and both rows arrive with
 * in_progress = 1 on *different* uuids, so per-row LWW leaves both set. Resolve
 * it the same way the rest of the merge resolves conflicts - newest write wins,
 * everything older gets cleared.
 *
 * The ordering is done here rather than in SQL because SQLite would order these
 * stamps as text, and [compareStamps] is what makes two devices in different
 * timezones agree on which of them focused something more recently. `uuid` is
 * the tiebreak, so the survivor is deterministic when both stamps are the same
 * instant.
 */
function enforceSingleInProgress(db, userId) {
  const flagged = db
    .prepare(
      `SELECT uuid, updated_at FROM tasks
        WHERE user_id = ? AND in_progress = 1 AND deleted_at IS NULL`
    )
    .all(userId)
    .sort(
      (x, y) =>
        compareStamps(y.updated_at, x.updated_at) || (x.uuid < y.uuid ? 1 : -1)
    );

  if (flagged.length <= 1) return;

  for (const loser of flagged.slice(1)) {
    db.prepare(
      `UPDATE tasks SET in_progress = 0, seq = ? WHERE user_id = ? AND uuid = ?`
    ).run(nextSeq(db), userId, loser.uuid);
  }
}

/**
 * One row written by the server itself rather than pushed by a device - what
 * arrives from outside through the inbox routes (inbox.js). It goes through
 * the same merge as a push, so it gets a seq and devices pull it like any
 * other row. Returns the user's cursor, for the hint that wakes them.
 */
export function writeRow(db, userId, table, row) {
  return db.transaction(() => {
    mergeRow(db, table, userId, row);
    return userCursor(db, userId);
  })();
}

/**
 * The whole sync operation, in one transaction.
 *
 * Push and pull must share a transaction. If the pull read happened after the
 * write transaction closed, a concurrent write from another device could land
 * in between - it would get a seq below the cursor we return, and this client
 * would skip it forever.
 *
 * `merged` counts the rows this push actually wrote, which is what decides
 * whether the user's other devices are told anything (see events.js). It is
 * deliberately the count of *writes*, not of rows received: a device replaying
 * an unchanged row merges nothing, and waking every other device for that would
 * make the quietest client the noisiest. It is not part of the response - the
 * route strips it - because it describes what the server did, not what the
 * caller now has.
 *
 * `protocol` is the client's, and decides which columns and tables it is sent
 * and which of its own it is trusted with - see COLUMN_SINCE.
 */
export function sync(db, userId, since, incoming, protocol = PROTOCOL) {
  const run = db.transaction(() => {
    let merged = 0;
    for (const table of Object.keys(TABLES)) {
      for (const row of incoming[table] ?? []) {
        if (mergeRow(db, table, userId, row, protocol)) merged++;
      }
    }
    enforceSingleInProgress(db, userId);

    const changes = {};
    for (const table of Object.keys(TABLES)) {
      if ((TABLE_SINCE[table] ?? 1) > protocol) continue;
      changes[table] = db
        .prepare(`SELECT * FROM ${table} WHERE user_id = ? AND seq > ? ORDER BY seq`)
        .all(userId, since)
        .filter((row) => !withheld(table, row, protocol))
        .map(({ user_id, ...rest }) => {
          for (const f of Object.keys(COLUMN_SINCE[table] ?? {})) {
            if (!knows(table, f, protocol)) delete rest[f];
          }
          return rest;
        });
    }
    // Computed inside the transaction, from the same rows just read, for the
    // same reason the pull is: a cursor read outside it could sit above a write
    // that this response did not carry.
    return { cursor: userCursor(db, userId), changes, merged };
  });

  return run();
}
