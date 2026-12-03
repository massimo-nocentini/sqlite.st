"
The package SQLite: SQLite 3.54.1 for Pharo 12 to 15, run in C by the `SQLitePlugin` of the VM, with an API of its own. Statements run on the VM thread in batches of rows, so that the image runs between the calls of the plugin; a timeout cuts a statement inside SQLite.

```
db := SQLite open: FileLocator imageDirectory / 'app.db'.
db execute: 'CREATE TABLE IF NOT EXISTS person (id INTEGER PRIMARY KEY, name TEXT NOT NULL)'.
db execute: 'INSERT INTO person (name) VALUES (?)' with: #( 'Ada' ).
db query: 'SELECT id, name FROM person' do: [ :row | row at: #name ].
db valueOf: 'SELECT count(*) FROM person'.
db transaction: [ db execute: 'UPDATE person SET name = upper(name)' ].
db close
```

## Core

- `SQLite`: the facade (connections, database images, availability, plugin information, statistics, heap limit, default limits, the quit handler);
- `SQLiteConnection`: a connection, its one-shot forms, transactions, limits and switches, images, backups, blobs and sessions;
- `SQLiteStatement`: a prepared statement; `SQLiteCursor`: its rows, a batch at a time; `SQLiteRow` and `SQLiteColumns`: one row and the columns of a statement;
- `SQLiteBackup`: a backup of one connection into another, stepped by the caller (`backupTo:` drives one by itself);
- `SQLiteBlob`: incremental I/O on one value;
- `SQLiteSession`: records changes; `SQLiteChangeset` (with `SQLiteChange`): a changeset or patchset, decoded, inverted, combined and applied; `SQLiteConflictPolicy` (with `SQLiteConflict`): how an apply resolves conflicts, and its log;
- `SQLiteLimits`: the limits of a connection (rows per batch, byte cap, time slice, timeout, text mode, busy timeout, SQL limits);
- `SQLiteValues`: dates and times as ISO-8601 text; `SQLiteUtf8`: a ByteArray bound as UTF-8 text.

## Backends

- `SQLitePrimitives`: the 34 primitives of the plugin, its availability per session, the test hooks;
- `SQLiteFailure`: the answer of a failed primitive;
- `SQLiteStatementCache`: the prepared statements of a connection's one-shot forms;
- `SQLiteHandleFinalizer`: frees a handle when its object is collected; `SQLiteRegistry`: the open connections, closed when the image quits.

## Errors

`SQLiteError` and its subclasses: `SQLiteBusy` (`SQLiteLocked`), `SQLiteTransactionLost`, `SQLiteConstraintViolation`, `SQLiteInterrupted` (`SQLiteTimeout`), `SQLiteReadOnly`, `SQLiteCantOpen`, `SQLiteCorrupt`, `SQLiteFull`, `SQLiteIOError`, `SQLiteTooBig`, `SQLiteNoMemory`, `SQLiteMisuse`, `SQLiteRange`, `SQLiteAuth`, `SQLiteTextError`, `SQLiteArgumentError`, `SQLiteClosed`, `SQLiteUnavailable`, `SQLiteInternalError`.

## Extensions

`sqliteFailed` on ProtoObject, `sqliteUtf8` on ByteArray. Every method this package adds to a class of Pharo begins with `sqlite`: nothing of Pharo is changed.

SQLite itself is in the public domain and lives in the VM; this package is under the MIT licence.
"
Class {
	#name : 'ManifestSQLite',
	#superclass : 'PackageManifest',
	#category : 'SQLite-Manifest',
	#package : 'SQLite',
	#tag : 'Manifest'
}
