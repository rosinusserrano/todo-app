// Talks to a self-hosted sync server (see server/index.js).
//
// The server address and token are entered by the user, so every failure here
// is a *likely* one: wrong IP, server not running, laptop asleep, phone off the
// VPN. Errors are therefore modelled explicitly and carry a message worth
// showing in the UI, rather than thrown as raw exceptions.

import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'feeds.dart' show FeedError;
import 'local_store.dart';
import 'protocol.dart';

sealed class SyncResult {
  const SyncResult();
}

class SyncOk extends SyncResult {
  final int cursor;
  final int applied;
  final int pushed;

  /// The server's history did not contain the cursor we sent it, so every local
  /// row was re-armed for upload. See [SyncClient.syncOnce]; the caller's only
  /// job is to sync again, since the rows this re-armed were not in the payload
  /// that just went out.
  final bool rearmed;

  const SyncOk(this.cursor, this.applied, this.pushed, {this.rearmed = false});
}

class SyncFailed extends SyncResult {
  final String message;

  /// True when retrying later might succeed on its own (server down, no
  /// network). False for problems the user has to fix, like a bad token.
  final bool transient;
  const SyncFailed(this.message, {this.transient = true});
}

/// Who the server says this token belongs to.
///
/// The account matters now that a server can hold several: the same address
/// with a different token is a different set of tasks, and [admin] is what
/// decides whether this device gets the user-management panel at all.
class ServerIdentity {
  const ServerIdentity({
    required this.user,
    required this.label,
    required this.admin,
    this.protocol = ServerProtocol.legacy,
  });

  final String user;
  final String label;
  final bool admin;

  /// What the server says about the wire. `/api/me` repeats the pair that
  /// `/api/health` carries, so the sync loop learns it on a request it was
  /// already making. A server that has never heard of it is [legacy], which is
  /// what an absent field means everywhere - see sync/protocol.dart.
  final ServerProtocol protocol;

  static ServerIdentity? parse(String body) {
    try {
      final map = jsonDecode(body) as Map<String, dynamic>;
      final id = map['user'];
      if (id is! String || id.isEmpty) return null;
      return ServerIdentity(
        user: id,
        label: (map['label'] as String?)?.trim().isNotEmpty == true
            ? map['label'] as String
            : id,
        // Absent on a server older than the admin panel, which is exactly the
        // case where the panel must stay hidden rather than call routes that
        // are not there.
        admin: map['admin'] == true,
        protocol: ServerProtocol.fromJson(map),
      );
    } catch (_) {
      return null;
    }
  }
}

/// What `/api/health` said: whether it answered at all, and what wire it speaks.
///
/// The protocol is only meaningful when [result] is a [SyncOk] - a server that
/// did not answer has not told us anything, and treating silence as "legacy"
/// would turn every network blip into an update prompt.
class ServerProbe {
  const ServerProbe(this.result, {this.protocol});

  final SyncResult result;
  final ServerProtocol? protocol;

  bool get reachable => result is SyncOk;
}

class SyncClient {
  SyncClient({
    required this.baseUrl,
    required this.token,
    this.deviceId,
    http.Client? client,
  }) : _http = client ?? http.Client();

  final String baseUrl;
  final String token;

  /// What this device calls itself, so a push does not come back to us as a
  /// change hint on our own event stream. Null simply means the server cannot
  /// tell us apart from a peer, which costs one redundant sync and nothing
  /// else - see server/events.js.
  final String? deviceId;

  final http.Client _http;

  static const _timeout = Duration(seconds: 15);

  /// Normalizes what a user actually types: "192.168.2.184:8787",
  /// "http://nas.local:8787/", trailing slashes, missing scheme.
  static Uri? parseBase(String input) {
    var s = input.trim();
    if (s.isEmpty) return null;
    if (!s.startsWith('http://') && !s.startsWith('https://')) {
      s = 'http://$s';
    }
    s = s.replaceAll(RegExp(r'/+$'), '');
    final uri = Uri.tryParse(s);
    if (uri == null || uri.host.isEmpty) return null;
    return uri;
  }

  Uri _endpoint(String path) => Uri.parse('$baseUrl$path');

  /// Unauthenticated reachability check, so the UI can tell "wrong address"
  /// apart from "wrong token" instead of showing one vague failure for both.
  Future<SyncResult> checkReachable() async {
    final probe = await probeServer();
    return probe.result;
  }

  /// The same probe, keeping what the server said about the wire.
  ///
  /// Unauthenticated, and that is the point: "this app is too old for this
  /// server" has to be sayable at setup, before there is a token to present.
  /// The sync loop reads the same pair off `/api/me` instead, on a request it
  /// was already making.
  Future<ServerProbe> probeServer() async {
    try {
      final res = await _http.get(_endpoint('/api/health')).timeout(_timeout);
      if (res.statusCode != 200) {
        return ServerProbe(SyncFailed('Server answered ${res.statusCode}'));
      }
      final body = jsonDecode(res.body);
      if (body is! Map || body['service'] != 'todo-widget-sync') {
        return const ServerProbe(
          SyncFailed(
            'That address is reachable but is not a todo sync server',
            transient: false,
          ),
        );
      }
      return ServerProbe(
        const SyncOk(0, 0, 0),
        protocol: ServerProtocol.fromJson(body),
      );
    } catch (e) {
      return ServerProbe(SyncFailed('Cannot reach server: ${_short(e)}'));
    }
  }

  /// Which account this token belongs to, or null if the question could not be
  /// answered (old server, offline, bad token).
  ///
  /// Null is not an error worth surfacing: identity is decoration on a sync
  /// that either worked or reported its own failure, so a null here means the
  /// panel stays hidden and nothing else changes.
  Future<ServerIdentity?> whoAmI() async {
    try {
      final res = await _http.get(
        _endpoint('/api/me'),
        headers: {'Authorization': 'Bearer $token'},
      ).timeout(_timeout);
      if (res.statusCode != 200) return null;
      return ServerIdentity.parse(res.body);
    } catch (_) {
      return null;
    }
  }

  /// One full reconcile: push local changes, apply what comes back.
  ///
  /// [server] is what the handshake learned. A table it does not know is left
  /// out of the push rather than sent: the server would reject the whole
  /// request over it. Those rows stay dirty, since [LocalStore.clearDirty]
  /// only clears what went out, and go up once the server is updated.
  Future<SyncResult> syncOnce(
    LocalStore store, {
    ServerProtocol server = ServerProtocol.legacy,
  }) async {
    final since = await store.cursor();
    final outgoing = await store.dirtyRows();
    if (server.speaks < kFeedsProtocol) outgoing.remove('calendar_feeds');
    if (server.speaks < kListsProtocol) {
      outgoing
        ..remove('lists')
        ..remove('list_items');
    }
    if (server.speaks < kCollectionsProtocol) {
      outgoing
        ..remove('collections')
        ..remove('collection_fields')
        ..remove('collection_entries');
    }
    if (server.speaks < kPingsProtocol) outgoing.remove('pings');
    if (server.speaks < kExceptionsProtocol) {
      outgoing['calendar_events']
          ?.removeWhere((row) => row['series_uuid'] != null);
      outgoing['list_items']?.removeWhere((row) => row['section'] == 1);
    }

    final http.Response res;
    try {
      res = await _http
          .post(
            _endpoint('/api/sync'),
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer $token',
              'X-Device-Id': ?deviceId,
            },
            body: jsonEncode({
              'since': since,
              'changes': outgoing,
              // What we can store. Without it the server sends only what a
              // protocol-1 build has columns for.
              'protocol': kSyncProtocol,
            }),
          )
          .timeout(_timeout);
    } catch (e) {
      return SyncFailed('Sync failed: ${_short(e)}');
    }

    if (res.statusCode == 401) {
      return const SyncFailed('Token rejected. Check the token from the server console.',
          transient: false);
    }
    if (res.statusCode == 400) {
      return SyncFailed('Server rejected the data: ${_errorOf(res.body)}',
          transient: false);
    }
    if (res.statusCode != 200) {
      return SyncFailed('Server answered ${res.statusCode}');
    }

    final Map<String, dynamic> body;
    try {
      body = jsonDecode(res.body) as Map<String, dynamic>;
    } catch (_) {
      return const SyncFailed('Server sent a malformed response');
    }

    final changes = <String, List<Map<String, Object?>>>{};
    final raw = body['changes'];
    if (raw is Map) {
      for (final entry in raw.entries) {
        changes[entry.key as String] = (entry.value as List)
            .cast<Map<String, dynamic>>()
            .map((m) => Map<String, Object?>.from(m))
            .toList();
      }
    }

    // Order matters. Apply the server's rows first, then clear dirty flags
    // scoped to exactly what was pushed - so an edit made during the request
    // survives instead of being marked clean without ever being sent.
    await store.applyRemote(changes);
    await store.clearDirty(outgoing);

    final cursor = (body['cursor'] as num?)?.toInt() ?? since;
    final applied = changes.values.fold<int>(0, (n, l) => n + l.length);
    final pushed = outgoing.values.fold<int>(0, (n, l) => n + l.length);

    // A cursor that went *backwards* is proof this is not the database that
    // issued the one we sent. On any given server a user's cursor only ever
    // grows: `seq` is monotonic and rows are tombstoned rather than deleted, so
    // MAX(seq) cannot fall. A lower answer means the database was rebuilt,
    // restored from an older backup, or the account was purged and remade.
    //
    // That matters because `dirty` is relative to a history this server no
    // longer has: our clean rows were accepted by the *old* database, so
    // nothing would ever push them here and the gap would never close on its
    // own. Re-arm everything and start the cursor over.
    if (cursor < since) {
      await store.markAllDirty();
      await store.setCursor(0);
      return SyncOk(0, applied, pushed, rearmed: true);
    }

    await store.setCursor(cursor);
    return SyncOk(cursor, applied, pushed);
  }

  /// A subscribed calendar's text, fetched by the server on our behalf.
  ///
  /// Only the web build asks: a browser is refused the response from a
  /// calendar service (no CORS headers), and the server is not. Throws a
  /// [FeedError] carrying the server's own explanation.
  Future<String> fetchFeed(Uri url) async {
    final http.Response res;
    try {
      res = await _http.get(
        _endpoint('/api/feed').replace(queryParameters: {'url': '$url'}),
        headers: {'Authorization': 'Bearer $token'},
      ).timeout(const Duration(seconds: 45));
    } catch (e) {
      throw FeedError('Cannot reach the sync server: ${_short(e)}');
    }
    if (res.statusCode == 404 && !res.body.trimLeft().startsWith('{')) {
      throw const FeedError('The sync server is too old to fetch calendars - '
          'update it.');
    }
    if (res.statusCode != 200) throw FeedError(_errorOf(res.body));
    return utf8.decode(res.bodyBytes, allowMalformed: true);
  }

  /// A page's title, looked up by the server - the web build's way round
  /// CORS, as with [fetchFeed]. Null when the page has none; throws when the
  /// server could not be asked or refused the address.
  Future<String?> fetchLinkTitle(Uri url) async {
    final res = await _http
        .get(
          _endpoint(
            '/api/link-title',
          ).replace(queryParameters: {'url': '$url'}),
          headers: {'Authorization': 'Bearer $token'},
        )
        .timeout(const Duration(seconds: 20));
    if (res.statusCode != 200) throw FeedError(_errorOf(res.body));
    final title = (jsonDecode(res.body) as Map)['title'];
    return title is String && title.isNotEmpty ? title : null;
  }

  /// Put a blob on the server (`server/blobs.js`). True once it is there;
  /// false when the server has no blob store yet (an older one answers 404),
  /// so the caller keeps it queued. Throws on anything else.
  Future<bool> putBlob(String sha256, String type, Uint8List data) async {
    final res = await _http
        .put(
          _endpoint('/api/blobs/$sha256'),
          headers: {'Authorization': 'Bearer $token', 'Content-Type': type},
          body: data,
        )
        .timeout(const Duration(minutes: 2));
    if (res.statusCode == 404) return false;
    if (res.statusCode >= 300) throw Exception(_errorOf(res.body));
    return true;
  }

  /// A blob from the server, or null when it has none by that name - not
  /// uploaded yet by the device that recorded it, or an older server.
  Future<({String type, Uint8List data})?> getBlob(String sha256) async {
    final res = await _http
        .get(
          _endpoint('/api/blobs/$sha256'),
          headers: {'Authorization': 'Bearer $token'},
        )
        .timeout(const Duration(minutes: 2));
    if (res.statusCode == 404) return null;
    if (res.statusCode != 200) throw Exception(_errorOf(res.body));
    return (
      type: res.headers['content-type'] ?? 'application/octet-stream',
      data: res.bodyBytes,
    );
  }

  void dispose() => _http.close();

  static String _short(Object e) {
    final s = e.toString();
    return s.length > 120 ? '${s.substring(0, 120)}...' : s;
  }

  static String _errorOf(String body) {
    try {
      return (jsonDecode(body) as Map)['error']?.toString() ?? body;
    } catch (_) {
      return body;
    }
  }
}
