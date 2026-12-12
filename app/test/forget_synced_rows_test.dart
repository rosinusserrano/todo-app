// The dev site's reset: a new snapshot behind it drops every synced row and
// the cursor, and keeps the settings that say where and who to sync as.

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:todo_widget/sync/local_store.dart';
import 'package:todo_widget/sync/sync_service.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('forgetSyncedRows empties the synced tables, keeps settings', () async {
    final store =
        await LocalStore.open(path: inMemoryDatabasePath, singleInstance: false);
    expect(await store.raw.query('workspaces'), isNotEmpty);
    await store.setSetting(kServerToken, 'secret');
    await store.setCursor(42);

    await store.forgetSyncedRows();

    expect(await store.raw.query('workspaces'), isEmpty);
    expect(await store.raw.query('tasks'), isEmpty);
    expect(await store.cursor(), 0);
    expect(await store.setting(kServerToken), 'secret');
  });
}
