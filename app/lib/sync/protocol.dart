// The version of what this app and a server say to each other.
//
// The mirror of `server/protocol.js`, and the rule for moving these numbers is
// written out there. In short: this is not the app's version and not the
// server's - both of those move on every release, and almost every release
// leaves the wire exactly as it was. A new optional column does not move it; a
// required field, a changed meaning or an endpoint the client cannot work
// without does.
//
// Why a number rather than a table of "app 0.24.x works with server 1.2-1.4":
// the table is a second thing to edit on every release, it goes stale in
// silence, and its failure mode is claiming a pair works when it does not.
//
// **An absent number is 1.** A server that predates the handshake sends
// neither field, and that is not an error - protocol 1 is what the wire was on
// the day the number was invented. Without that rule this would have been a
// flag day for every server already running, which is precisely the kind of
// upgrade this feature exists to avoid.

/// The wire this build speaks.
///
/// 2 added the `calendar_feeds` table. That is a wire change and not an
/// optional column, because a server rejects a push naming a table it does not
/// know - the *whole* push, so every other row would stop moving too. It is
/// handled without cutting anyone off: a server below [kFeedsProtocol] is
/// simply not sent the table (see `SyncClient.syncOnce`), and the rows wait,
/// dirty, until it is updated. The other direction is the server's: it sends
/// the table and the new `feed_uuid` column only to a client that says it
/// speaks 2, which is why the push carries this number.
///
/// 3 added the shopping list's two tables, `lists` and `list_items`, on the
/// same terms: not pushed to a server below [kListsProtocol], and not sent by
/// the server to a client that does not say 3.
///
/// 4 added collections - `collections`, `collection_fields` and
/// `collection_entries` - the same way again, held back from a server below
/// [kCollectionsProtocol].
///
/// 5 added one column, `workspaces.shortcuts`. Nothing is held back from an
/// older server - it keeps only the columns it knows, and `applyRemote` keeps
/// ours when a row comes back without it - so this is the server's number: it
/// does not send the column to a client below 5.
///
/// 6 added voice notes, `audio` and `audio_ms` on `side_thoughts` and
/// `tasks`, on 5's terms. Their bytes go to `/api/blobs`, which an older
/// server answers with 404; they stay queued in `blobs` until it is updated.
///
/// 7 added projects, `parent_uuid` and `archived_at` on `workspaces`, on 5's
/// terms: the server's number, nothing held back from an older one.
///
/// 8 added `side_thoughts.remind_at`, a reminder on a thought, on 5's terms.
///
/// 9 added one occurrence of a series changed on its own: `series_uuid`,
/// `occurrence_at` and `cancelled` on `calendar_events`. Those columns are
/// held back from an older *client* on 5's terms, and so are the rows that
/// carry them - to a build that cannot read them, a skipped Tuesday is one
/// more block on Tuesday. The rows are held back from an older *server*
/// too ([kExceptionsProtocol]), which would keep them without the columns
/// and hand them on as exactly that. 9 also added `list_items.section`, a
/// shopping list's section heading, on the same terms: to a build without
/// the column a heading is one more thing to buy.
///
/// 10 added `workspaces.stale_days`, a workspace's automatic overdue, on 5's
/// terms.
///
/// 11 added `pings`, timed notifications, a table of its own
/// ([kPingsProtocol]).
const kSyncProtocol = 11;

/// The first server wire that keeps an exception row as one - and a list's
/// section heading as a heading.
const kExceptionsProtocol = 9;

/// The first server wire that has the `calendar_feeds` table.
const kFeedsProtocol = 2;

/// The first server wire that has `lists` and `list_items`.
const kListsProtocol = 3;

/// The first server wire that has the three collection tables.
const kCollectionsProtocol = 4;

/// The first server wire that has `pings`.
const kPingsProtocol = 11;

/// The oldest server wire this build can still talk to correctly.
///
/// Separate from [kSyncProtocol] and raised far more rarely: raising it stops
/// this app talking to servers that are merely behind, so it is for the case
/// where carrying on would write something wrong.
const kMinServerProtocol = 1;

/// What a server said about itself.
class ServerProtocol {
  const ServerProtocol({required this.speaks, required this.minClient});

  /// The wire the server speaks.
  final int speaks;

  /// The oldest client wire it will accept.
  final int minClient;

  /// What a server that has never heard of the handshake is, by definition.
  static const legacy = ServerProtocol(speaks: 1, minClient: 1);

  /// Reads the pair out of any JSON body that might carry it (`/api/health`
  /// and `/api/me` both do). Anything missing or malformed falls back to
  /// [legacy]'s value for that field rather than failing: a server is allowed
  /// not to know about this, and a client that treated silence as a refusal
  /// would refuse every server deployed before today.
  factory ServerProtocol.fromJson(Object? body) {
    if (body is! Map) return legacy;
    return ServerProtocol(
      speaks: _int(body['protocol']) ?? legacy.speaks,
      minClient: _int(body['minClient']) ?? legacy.minClient,
    );
  }

  static int? _int(Object? v) => switch (v) {
    final int i => i,
    final num n => n.toInt(),
    final String s => int.tryParse(s),
    _ => null,
  };

  Compatibility get compatibility {
    // The app's side is checked first only because it is the one the user can
    // act on themselves; both are reported honestly either way.
    if (kSyncProtocol < minClient) return Compatibility.appTooOld;
    if (speaks < kMinServerProtocol) return Compatibility.serverTooOld;
    return Compatibility.ok;
  }

  @override
  String toString() => 'ServerProtocol(speaks: $speaks, minClient: $minClient)';
}

/// Which end is behind, because they are different sentences.
///
/// One message for both would send the user to the wrong machine half the time:
/// there is nothing to be done on a phone about a server that needs deploying,
/// and nothing to be done on the server about an app that needs updating.
enum Compatibility {
  ok,

  /// This app is older than the server will accept.
  appTooOld,

  /// The server is older than this app will talk to.
  serverTooOld;

  bool get isOk => this == Compatibility.ok;

  /// The headline for the alert, in the user's terms rather than the wire's.
  String get title => switch (this) {
    Compatibility.ok => 'Up to date',
    Compatibility.appTooOld => 'Update the app',
    Compatibility.serverTooOld => 'Update the server',
  };

  /// One line for the sync status, which has room for a sentence and no more.
  String summary(ServerProtocol server) => switch (this) {
    Compatibility.ok => 'Compatible.',
    Compatibility.appTooOld =>
      'This app is too old for this server. Syncing is off until you update '
          'it (this app speaks sync $kSyncProtocol, the server needs at least '
          '${server.minClient}).',
    Compatibility.serverTooOld =>
      'This server is too old for this app. Syncing is off until it is '
          'updated (the server speaks sync ${server.speaks}, this app needs at '
          'least $kMinServerProtocol).',
  };
}
