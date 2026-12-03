"
The package SQLite-Tests: the tests of sqlite.st. Those that need the `SQLitePlugin` skip themselves without it (`SQLiteTestCase>>requirePlugin`, in `setUp`); `SQLiteUnavailableTest` hides the plugin with a test hook and runs everywhere, and `SQLitePackageTest` needs no plugin.

- `SQLitePrimitiveContractTest`: the layouts and argument checks of the 34 primitives, and the statuses `-7`, `-8` and `-10`;
- `SQLiteUnavailableTest`: every entry without the plugin;
- `SQLitePackageTest`: the packages themselves (comments, names, extensions, the selectors of Pharo's regular expressions, the protocols of Pharo they rely on);
- `SQLiteOpenTest`, `SQLiteValuesTest`, `SQLiteStatementTest`, `SQLiteCursorTest`, `SQLiteTransactionTest`, `SQLiteTimeoutTest`, `SQLiteBusyTest`, `SQLiteConcurrencyTest`, `SQLiteLifecycleTest`, `SQLitePersistenceTest`: connections, values, statements and scripts, cursors and rows, transactions, timeouts and time slices, busy databases, processes, the lifecycle and image restarts, files and WAL;
- `SQLiteBackupTest`, `SQLiteBlobTest`, `SQLiteSerializeTest`, `SQLiteSessionTest`: backups, blobs, database images (`serialize`, `exportBytes`, `SQLite fromBytes:`), sessions, changesets and conflict policies;
- `SQLiteExtensionsTest`: FTS5, R*Tree, the math functions and JSON;
- `SQLiteChecklistTest`: the behaviours that the tests of Pharo-SQLite3 check, rewritten for this API.

Every statement of the tests has an explicit timeout, every wait is bounded and every retry loop has a deadline, so that no test can run unbounded (the test watchdog of Pharo cannot stop a test inside a primitive).
"
Class {
	#name : 'ManifestSQLiteTests',
	#superclass : 'PackageManifest',
	#category : 'SQLite-Tests-Manifest',
	#package : 'SQLite-Tests',
	#tag : 'Manifest'
}
