# sqlite.st

[SQLite](https://sqlite.org) 3.54.1 for Pharo 12, 13, 14 and 15 (64-bit), with an API of its own, run in C by the `SQLitePlugin` of the VM ([massimo-nocentini/pharo-vm](https://github.com/massimo-nocentini/pharo-vm), `plugins/SQLitePlugin`, `docs/SQLite.md`).

The plugin contains SQLite itself (the amalgamation, with FTS5, R*Tree, the math functions and the session extension; JSON is in the core), single-threaded: statements run on the VM thread in batches of rows, so that the image runs between the calls of the plugin, and a progress handler cuts a statement that runs out of its timeout. There is no FFI and no fallback: without the plugin every entry that needs SQLite signals `SQLiteUnavailable`.

## Requirements

- Pharo 12, 13, 14 or 15, 64-bit;
- a VM with the `SQLitePlugin` (the VMs of massimo-nocentini/pharo-vm, natively and on WebAssembly, where it is built in).

## Loading

```smalltalk
Metacello new
	baseline: 'SQLite';
	repository: 'github://massimo-nocentini/sqlite.st:master/src';
	load.
```

or `repository: 'tonel:///path/to/sqlite.st/src'` for a local clone. The groups are `Core` (the package `SQLite`), `Tests` (`SQLite-Tests`), `Benchmarks` (`SQLite-Benchmarks`, not loaded by default) and `default` (`Core` and `Tests`). There is no dependency.

## A first session

```smalltalk
| db |
db := SQLite open: FileLocator imageDirectory / 'app.db'.
db execute: 'CREATE TABLE IF NOT EXISTS person (id INTEGER PRIMARY KEY, name TEXT NOT NULL, born TEXT)'.
db execute: 'INSERT INTO person (name, born) VALUES (?, ?)' with: { 'Ada'. Date year: 1815 month: 12 day: 10 }.
db execute: 'INSERT INTO person (name) VALUES (:name)' with: { #name -> 'Grace' } asDictionary.
db lastInsertRowId.                                                   "2"
db query: 'SELECT id, name FROM person WHERE id > ?' with: #(0) do: [ :row |
	row first. (row at: 2). (row at: #name) ].
db valueOf: 'SELECT count(*) FROM person'.                            "2"
db transaction: [
	db execute: 'UPDATE person SET name = upper(name)'.
	db transaction: [ db execute: 'DELETE FROM person WHERE id = 1' ] ].   "the inner one is a SAVEPOINT"
(db rowsOf: 'SELECT name FROM person') collect: [ :r | r first ].
db execute: 'INSERT INTO person (name) VALUES (?)' withAll: #( #('Edsger') #('Barbara') ).
db immediateTransaction: [
	| n | n := db valueOf: 'SELECT count(*) FROM person'.
	db execute: 'INSERT INTO person (name) VALUES (?)' with: { 'person ', n printString } ].
db close
```

## Connections

- `SQLite open: path` (a file, created when missing; a String relative to the image's working directory, or a FileReference), `SQLite memory`, `SQLite open: path options: #(#readOnly #uri #noFollow #dotfileLocks)`, `SQLite open: path do: [ :db | ... ]` (closed at the end), `SQLite openUntrusted: path` (read-only, `SQLiteLimits strict`, a `quick_check` before use; for files from elsewhere). `':memory:'`, `''` and `file:` URIs are passed as they are.
- running: `execute:` (a script of any number of statements, rows discarded), `execute:with:` (one statement; a second one signals `SQLiteArgumentError`), `execute:withAll:` (one statement per collection of parameters, in one transaction), `insert:with:` (answers the rowid);
- querying: `query:` / `query:with:` (a `SQLiteCursor`), `query:do:`, `query:with:collect:`, `rowsOf:`, `valueOf:` (the first column of the first row, or nil). Every block form closes its cursor;
- statements: `prepare:` (a `SQLiteStatement`: `bind:`, `execute`, `executeWith:`, `executeMany:`, `cursor`, `cursorWith:`, `reset`, `release`), `prepare:do:`. The one-shot forms keep their prepared statements in a cache of 32 per connection (`statementCacheSize:`);
- transactions: `transaction:` (BEGIN, COMMIT at the end, ROLLBACK on an error or a non-local return; nested ones are savepoints), `immediateTransaction:` (the form for a read-modify-write: two deferred transactions that both read then write deadlock), `exclusiveTransaction:`;
- results: `lastInsertRowId`, `changes`, `totalChanges`, `isInTransaction`, `info`; schema: `tableNames`, `columnNamesOf:`;
- limits: `limits:`, `limitAt:put:`, `timeout:`, `timeSlice:`, `busyTimeout:`; switches: `foreignKeys:`, `allowAttach:`, `defensive:`, `trustedSchema:`, `floatDigits:`;
- lifecycle: `close`, `isOpen`, `reopen`.

The plugin hardens every connection: SQLite's defensive mode, untrusted schemas off, ATTACH and `VACUUM INTO` off until `allowAttach:`, the pragmas `hard_heap_limit`, `soft_heap_limit`, `mmap_size` and `writable_schema` refused (`SQLiteAuth`), and a `file:` URI may not choose an unlocked VFS.

SQLite ends a `--` comment at a line feed only: SQL written in a method whose source ends its lines with CR is best commented with `/* ... */`.

## Rows and values

A cursor reads a batch of rows per call of the plugin; a `SQLiteRow` answers `at:` an index or a column name (exactly, then in any case), `first`, `values`, `asDictionary`, and typed accessors (`integerAt:`, `floatAt:`, `stringAt:`, `utf8At:`, `booleanAt:`, `dateAt:`, `timeAt:`, `dateAndTimeAt:`, `isNullAt:`). The inspector shows a row's columns in a tab of its own.

Reading, the storage class decides: NULL is nil, INTEGER an Integer, REAL a Float, TEXT a ByteString (every character up to U+00FF) or a WideString, BLOB a ByteArray. Binding: nil, Booleans (1 and 0), Integers of 64 bits, Floats (not NaN), Strings and Symbols, ByteArrays (BLOB), `aByteArray sqliteUtf8` (TEXT as it is), and `Date`, `Time`, `DateAndTime` as ISO-8601 text (`SQLiteValues`; a `DateAndTime` in UTC). Anything else signals `SQLiteArgumentError` unless the connection has a converter for its class: `db bindConverter: [ :fraction | fraction asFloat ] forClass: Fraction`. Invalid UTF-8 in TEXT reads as U+FFFD per byte, or signals `SQLiteTextError` in the text mode `#strict`, or comes as bytes in `#utf8`.

## Blocking, time slices and timeouts

A statement runs on the VM thread: while SQLite steps it nothing else of the image runs. Rows come back in batches (256 rows, 1 MiB, or a time slice of 50 ms natively and 20 ms on WebAssembly), and a cursor yields to the other processes after a batch the slice ended. A timeout (`db timeout: 2 seconds`, or `statement timeout:`) cuts a statement inside SQLite after that much SQLite time in one execution: `SQLiteTimeout`, the statement restarts at its next execution, and a cut write inside a transaction rolls the whole transaction back.

## Busy databases and processes

The plugin never sleeps inside SQLite: a statement that finds the file locked by another connection is retried after a time slice, the image's other processes running meanwhile, until `busyTimeout` (5 s); only when a retry can succeed (in autocommit, or `BEGIN IMMEDIATE`/`EXCLUSIVE`, `COMMIT`, `END`, `RELEASE`, a prepare); otherwise `SQLiteBusy` with `mustRollback`, and `transaction:` rolls back. A connection is shared by the processes of the image through its Mutex: a cursor holds it for one batch, `transaction:` for its whole block; a process waits at most `busyTimeout` for it, then `SQLiteBusy` with the reason `#inUse` (for example a process stopped in a debugger inside `transaction:`).

## Lifecycle

`close` closes a connection and its statements at once; what nobody holds is closed by its finalizer; quitting the image closes every connection. A connection does not survive a restart of the image: its use then signals `SQLiteClosed` (`#restart`), and `reopen` opens it again from its path and options with its limits and switches. `SQLite releaseAll` closes every connection.

## The plugin

```smalltalk
SQLite isAvailable.        "true with the plugin"
SQLite version.            "'3.54.1'"
SQLite host.               "#native, #node (WebAssembly on node) or #web (WebAssembly in a browser)"
SQLite persistence.        "#durable, #noFsync (node) or #onImageSave (web)"
SQLite pluginInfo.         "a Dictionary: versions, platform, compile options, defaults, caps"
SQLite statistics.         "a Dictionary of the plugin's counters"
SQLite heapLimit.          "SQLite's process-wide hard heap limit: 1 GiB natively, 64 MiB on WebAssembly"
```

`SQLitePrimitives` is the binding of the 34 primitives of the plugin (its class comment lists them; `docs/SQLite.md` of pharo-vm is the contract). Its handles are SmallIntegers of at least 2^56; a stale handle fails with `#'not found'` and never reaches SQLite.

## Limits

`SQLiteLimits` is the value object a connection copies: rows per batch (256), byte cap per batch (1 MiB), time slice (the plugin's default: 50 ms natively, 20 ms on WebAssembly), timeout (none by default), text mode (`#string`, `#strict` or `#utf8`), busy timeout (5 s) and SQLite's SQL limits, which the plugin clamps to per-platform caps. `SQLiteLimits strict` has sqlite.org's small limits for untrusted SQL or files and a timeout of 1 s.

There is no default timeout. On the web VM a single step longer than about 3 s triggers the page's Stop watchdog, which replaces the worker and loses the unsaved changes: set a timeout there (for example `connection timeout: 2 seconds`) for long or untrusted queries. Natively a runaway statement (an endless recursive CTE) blocks the image until it ends or the process is killed.

## Errors

`SQLiteError` is the root (`code`, `extendedCode`, `messageText`, `sql`, `position`, `transactionRolledBack`); its subclasses are chosen by SQLite's primary result code (`SQLiteBusy`, `SQLiteLocked`, `SQLiteConstraintViolation` with its `kind`, `SQLiteCorrupt`, `SQLiteCantOpen`, `SQLiteAuth`, ...) or by the plugin's status (`SQLiteTimeout`, `SQLiteMisuse`, `SQLiteArgumentError`, `SQLiteTextError`), plus `SQLiteTransactionLost`, `SQLiteClosed`, `SQLiteUnavailable` and `SQLiteInternalError` (a bug). The stock `OutOfMemory` (the object memory is full) is not a `SQLiteError`.

When SQLite rolls back the transaction of a `transaction:` block by itself (a timeout of a write, a single-row write that ran out of memory or disk), the error says so (`transactionRolledBack`), the block's later statements signal `SQLiteTransactionLost` instead of running in autocommit, and `transaction:` neither commits nor rolls back.

## Tests

`SQLite-Tests`: the tests that need the plugin skip themselves without it. In pharo-vm, `plugins/SQLitePlugin/tests/run-st-tests.sh <vm-dir> <image>` loads the packages and runs them.

## Licence

MIT (`LICENSE`). SQLite itself is in the public domain and lives in the VM.
