"
The package SQLite: SQLite 3.54.1 for Pharo 12 to 15, run in C by the `SQLitePlugin` of the VM, with an API of its own. Statements run on the VM thread in batches of rows, so that the image runs between the calls of the plugin; a timeout cuts a statement inside SQLite.

## Core

- `SQLite`: the facade (availability, plugin information, statistics, heap limit, default limits);
- `SQLiteLimits`: the limits of a connection (rows per batch, byte cap, time slice, timeout, text mode, busy timeout, SQL limits);
- `SQLiteValues`: dates and times as ISO-8601 text.

## Backends

- `SQLitePrimitives`: the 34 primitives of the plugin, its availability per session, the test hooks;
- `SQLiteFailure`: the answer of a failed primitive.

## Errors

`SQLiteError` and its subclasses: `SQLiteBusy` (`SQLiteLocked`), `SQLiteTransactionLost`, `SQLiteConstraintViolation`, `SQLiteInterrupted` (`SQLiteTimeout`), `SQLiteReadOnly`, `SQLiteCantOpen`, `SQLiteCorrupt`, `SQLiteFull`, `SQLiteIOError`, `SQLiteTooBig`, `SQLiteNoMemory`, `SQLiteMisuse`, `SQLiteRange`, `SQLiteAuth`, `SQLiteTextError`, `SQLiteArgumentError`, `SQLiteClosed`, `SQLiteUnavailable`, `SQLiteInternalError`.

## Extensions

`sqliteFailed` on ProtoObject. Every method this package adds to a class of Pharo begins with `sqlite`: nothing of Pharo is changed.

SQLite itself is in the public domain and lives in the VM; this package is under the MIT licence.
"
Class {
	#name : 'ManifestSQLite',
	#superclass : 'PackageManifest',
	#category : 'SQLite-Manifest',
	#package : 'SQLite',
	#tag : 'Manifest'
}
