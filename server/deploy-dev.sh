#!/usr/bin/env bash
#
# Refresh the dev site (todo-dev.sniggles.de) for a design round:
#
#   ./server/deploy-dev.sh          # from the redesign worktree
#
# 1. Copies the live database (read with sqlite's .backup, never touched)
#    into the dev server's, so the dev app shows Marco's real lists - and
#    is linked to nothing: what is written there stays there until the
#    next run throws it away.
# 2. In the copy, drops every real token and push subscription (the dev
#    server must not be signed into by the phone's token, nor notify the
#    phone about reminders in the copy) and adds one dev token for the
#    owner. That token is kept in $DEV_DIR/dev-token.txt and is the same on
#    every run, so it is typed once per installed dev app. It is not built
#    into the page: the page is public, and the token reads real data.
# 3. Builds the web app with TODO_SNAPSHOT set to this run's stamp. A dev
#    client seeing a new stamp drops its rows and pulls the new copy
#    (main(), LocalStore.forgetSyncedRows), keeping the address and token.

set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LIVE=/var/lib/todo-sync/sync.db
DEV_DIR=/var/lib/todo-sync-dev
TOKEN_FILE="$DEV_DIR/dev-token.txt"
WEB=/srv/todo-dev-web
stamp="$(date -u +%Y%m%dT%H%M%SZ)"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

echo "==> Copying the live database"
sudo sqlite3 "$LIVE" ".backup '$work/sync.db'"
sudo chown "$(id -u):$(id -g)" "$work/sync.db"

if [[ ! -s "$TOKEN_FILE" ]]; then
  (umask 077; head -c 10 /dev/urandom | od -An -tx1 | tr -d ' \n' > "$TOKEN_FILE")
fi
hash="$(tr -d '\n' < "$TOKEN_FILE" | sha256sum | cut -d' ' -f1)"
owner="$(sqlite3 "$work/sync.db" "SELECT id FROM users WHERE is_admin = 1 ORDER BY created_at LIMIT 1")"

sqlite3 "$work/sync.db" <<SQL
DELETE FROM tokens;
DELETE FROM push_subscriptions;
INSERT INTO tokens (id, hash, user_id, label, created_at)
  VALUES ('devsite', '$hash', '$owner', 'dev site',
          strftime('%Y-%m-%dT%H:%M:%fZ', 'now'));
SQL

echo "==> Swapping it in behind the dev server"
sudo systemctl stop todo-sync-dev
rm -f "$DEV_DIR/sync.db-wal" "$DEV_DIR/sync.db-shm"
install -m 600 "$work/sync.db" "$DEV_DIR/sync.db"
sudo systemctl start todo-sync-dev

echo "==> Building the web app (snapshot $stamp)"
"$here/build-web.sh" "$WEB" "--dart-define=TODO_SNAPSHOT=$stamp"

sleep 1
curl -fsS https://todo-dev.sniggles.de/api/health >/dev/null \
  && echo "Dev server up. Snapshot $stamp."
