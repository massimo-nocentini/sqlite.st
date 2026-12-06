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

or `repository: 'tonel:///path/to/sqlite.st/src'` for a local clone. The groups are `Core` (the package `SQLite`), `Tests` (`SQLite-Tests`), `Benchmarks` (`SQLite-Benchmarks`, not loaded by default), `Callbacks` (`SQLite-Callbacks`: functions, aggregates, collations, an authorizer and a progress block in Smalltalk, below; not loaded by default), `CallbacksTests` (`SQLite-Callbacks-Tests`), `CallbacksBenchmarks` (`SQLite-Callbacks-Benchmarks`) and `default` (`Core` and `Tests`). There is no dependency, but for `Callbacks`, which needs the image's half of the VM's callback kit already in the image: the group `Callbacks` of [vm-plugins-primitives.st](https://github.com/massimo-nocentini/vm-plugins-primitives.st) (the package `CallbackKit`, in the batteries image), loaded first:

```smalltalk
Metacello new
	baseline: 'VMPluginsPrimitives';
	repository: 'github://massimo-nocentini/vm-plugins-primitives.st:master/src';
	load: #( 'Callbacks' ).
Metacello new
	baseline: 'SQLite';
	repository: 'github://massimo-nocentini/sqlite.st:master/src';
	load: #( 'Core' 'Callbacks' ).
```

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

- `SQLite open: path` (a file, created when missing; a String, a relative one resolved against the working directory at the first open and kept, so that `reopen` after a restart from another directory opens the same file; or a FileReference or FileLocator of the disk), `SQLite memory`, `SQLite open: path options: #(#readOnly #uri #noFollow #dotfileLocks)`, `SQLite open: path do: [ :db | ... ]` (closed at the end), `SQLite openUntrusted: path` (read-only, `SQLiteLimits strict`, a `quick_check` before use, bounded by 10 s; for files from elsewhere; `openUntrusted:limits:checkTimeout:` takes other limits and another bound: the check's time is in proportion to the file, about 1 s for 700 MB natively, and a check that times out signals `SQLiteTimeout`, not `SQLiteCorrupt`). `':memory:'`, `''` and `file:` URIs are passed as they are.
- running: `execute:` (a script of any number of statements, rows discarded), `execute:with:` (one statement; a second one signals `SQLiteArgumentError`), `execute:withAll:` (one statement per collection of parameters, in one transaction), `insert:with:` (answers the rowid);
- querying: `query:` / `query:with:` (a `SQLiteCursor`), `query:do:`, `query:with:collect:`, `rowsOf:`, `valueOf:` (the first column of the first row, or nil). Every block form closes its cursor;
- statements: `prepare:` (a `SQLiteStatement`: `bind:`, `execute`, `executeWith:`, `executeMany:`, `cursor`, `cursorWith:`, `reset`, `release`), `prepare:do:`. The one-shot forms keep their prepared statements in a cache of 32 per connection (`statementCacheSize:`);
- transactions: `transaction:` (BEGIN, COMMIT at the end, ROLLBACK on an error or a non-local return; nested ones are savepoints), `immediateTransaction:` (the form for a read-modify-write: two deferred transactions that both read then write deadlock), `exclusiveTransaction:`;
- results: `lastInsertRowId`, `changes`, `totalChanges`, `isInTransaction`, `info`; schema: `tableNames`, `columnNamesOf:`;
- limits: `limits` / `limits:`, `limitAt:` / `limitAt:put:`, `timeout` / `timeout:`, `timeSlice` / `timeSlice:`, `busyTimeout` / `busyTimeout:`; switches: `foreignKeys:`, `allowAttach:`, `defensive:`, `trustedSchema:`, `floatDigits:`;
- images, backups, blobs and sessions: see below;
- lifecycle: `close`, `isOpen`, `reopen`.

The plugin hardens every connection: SQLite's defensive mode, untrusted schemas off, ATTACH and `VACUUM INTO` off until `allowAttach:` (`allowAttach: 0` refuses new ones, but a database attached before stays attached and writable until `DETACH`; the only switch: the `#attached` limit stays under what it granted, `SQLiteLimits` holds no `#attached`, and `limits:` neither turns ATTACH on nor off), the pragmas `hard_heap_limit`, `soft_heap_limit`, `mmap_size` and `writable_schema` refused (`SQLiteAuth`), and a `file:` URI may not choose an unlocked VFS.

SQLite ends a `--` comment at a line feed only: SQL written in a method whose source ends its lines with CR is best commented with `/* ... */`.

## Rows and values

A cursor reads a batch of rows per call of the plugin; a `SQLiteRow` answers `at:` an index or a column name (exactly, then in any case), `first`, `values`, `asDictionary`, and typed accessors (`integerAt:`, `floatAt:`, `stringAt:`, `utf8At:`, `booleanAt:`, `dateAt:`, `timeAt:`, `dateAndTimeAt:`, `isNullAt:`). The inspector shows a row's columns in a tab of its own.

A failure after rows of a batch (a timeout, invalid UTF-8 in `#strict`, a SQLite error at a row) loses no row: the cursor delivers every row before it, then signals the failure at the next pull (`next`, `atEnd`, `do:` ...) and closes. A failure at the first row of a batch is signalled at once; `rowsOf:`, `execute:` and a write that answers rows (`RETURNING`, read whole at the first pull) signal it as before.

`nextBatch` reads a cursor a batch at a time: the rest of its current batch, else the rows of the next call of the plugin, as a non-empty Array of rows, and nil at the end and once the cursor is closed; it mixes with `next`, and a failure after rows comes at the `nextBatch` after them. With `close`, `isClosed` and `canSkipFailed` (false: a failure resets the statement) it is the batch source protocol of lazy sequences (`LazySequence opening:` of lazy.st). A cursor whose first pull is `nextBatch` (as lazy sequences read it) fetches `firstBatchRows` rows (16) at its first call of the plugin, each later call twice as many, up to `rowsPerBatch` (256), on every platform: 16, 32, 64, 128, then 256 rows, whatever pulls the later rows; `valueOf:` reads its one row from a first batch of 16 too. Reading only the first rows (a lazy `take: 10`) costs about half as much on WebAssembly and a fifth natively, and reading them all up to four more calls (`firstBatchRows: 256` turns the growth off). A cursor first read by `next`, `atEnd`, `do:` or the enumerations built on it (`collect:`, `select:`, `detect:ifNone:`, `inject:into:`, `upToEnd`, so `rowsOf:` and `query:do:`), `execute:` and the writes fetch full batches from the start, as before: a small result read to its end costs one call.

Reading, the storage class decides: NULL is nil, INTEGER an Integer, REAL a Float, TEXT a ByteString (every character up to U+00FF) or a WideString, BLOB a ByteArray. Binding: nil, Booleans (1 and 0), Integers of 64 bits, Floats (not NaN), Strings and Symbols, ByteArrays (BLOB), `aByteArray sqliteUtf8` (TEXT as it is), and `Date`, `Time`, `DateAndTime` as ISO-8601 text (`SQLiteValues`; a `DateAndTime` in UTC). Anything else signals `SQLiteArgumentError` unless the connection has a converter for its class: `db bindConverter: [ :fraction | fraction asFloat ] forClass: Fraction`. Invalid UTF-8 in TEXT reads as U+FFFD per byte, or signals `SQLiteTextError` in the text mode `#strict`, or comes as bytes in `#utf8`.

## Backups and database images

```smalltalk
| db copy bytes |
db := SQLite open: 'app.db'.
copy := SQLite open: 'copy.db'.
db backupTo: copy.                                           "the whole of main, 100 pages a step"
db backupTo: copy progress: [ :remaining :total | Transcript show: remaining printString; cr ].
db backupTo: copy schema: 'main' from: 'temp'.              "another schema"
bytes := db serialize.                                       "a ByteArray: the bytes of the file"
(SQLite deserialize: bytes) valueOf: 'SELECT count(*) FROM person'.   "an in-memory copy"
bytes := db exportBytes.                                     "through a temporary file"
(SQLite fromBytes: bytes) close                              "a temporary file, deleted at close"
```

- `backupTo:` holds both connections' Mutexes for the whole copy (taken in the order of their handles), so the image's other processes that use either connection wait for its end; it yields between steps and retries a busy step until `busyTimeout`. `newBackupTo:` (or `newBackupTo:do:`) answers a `SQLiteBackup` that the caller steps (`step: pages`, 1 to 1024; `remaining`, `pageCount`, `finish`); until it is finished the plugin refuses every statement on the destination (`SQLiteMisuse`, status `-7`).
- `serialize` / `serialize: schema` answer a ByteArray of a database image; `deserialize:` / `deserialize:readOnly:` replace `main` by a copy of one (in SQLite's heap); `SQLite deserialize:` opens a new in-memory connection on one. SQLite refuses to replace `main` while a cursor reads it (`SQLiteBusy`); a corrupt image is taken, and its first query signals `SQLiteCorrupt`.
- `exportBytes` (a backup into a temporary file, read and deleted) and `SQLite fromBytes:` / `fromBytes:readOnly:` (the bytes written to a temporary file that is deleted when the connection is closed) are the export and import that scale on WebAssembly, where SQLite's heap is at most 64 MiB: `SQLite memory` databases hold at most about 60 MiB there, about 30 MiB if they must be serialized.
- Never copy a database file that a connection has open (with `FileReference` streams or another copy of SQLite in the process): POSIX locks are per process, and closing such a file drops SQLite's locks. Use `backupTo:` or `VACUUM INTO` (after `allowAttach:`).

## Blobs

```smalltalk
db execute: 'CREATE TABLE files(id INTEGER PRIMARY KEY, data BLOB)'.
db execute: 'INSERT INTO files(data) VALUES (zeroblob(?))' with: #(1048576).
db blobOn: 'files' column: 'data' row: 1 writable: true do: [ :blob |
	blob write: #[1 2 3] at: 0.
	blob readFrom: 0 count: 3.                                   "#[1 2 3]"
	blob size ]                                                  "1048576"
```

A `SQLiteBlob` reads and writes one value in place (SQLite's incremental I/O): `size`, `readFrom:count:`, `contents`, `write:at:` (offsets are 0-based bytes; a value cannot grow: a write past its end signals a `SQLiteError` with the code 1), `reopenAt:` another row, `close`. When its row changes, the blob expires (`isExpired`; the next read or write signals the code 4) and can only be closed. `blobOn:column:row:` is read-only.

## Sessions, changesets and conflicts

```smalltalk
| changeset policy |
changeset := db trackChangesDuring: [
	db execute: 'UPDATE person SET name = upper(name) WHERE id = 1' ].
changeset changes.                       "an Array of SQLiteChange: table, operation, old and new values"
changeset applyTo: replica.               "the same change on another database"
db apply: changeset inverted.             "undo it"
policy := SQLiteConflictPolicy default onData: #replace; onNotFound: #omit; yourself.
replica apply: changeset policy: policy.  "answers the conflicts seen; policy log lists them"
```

A `SQLiteSession` (`newSession`, `newSessionOn:`, `newSessionDo:`) records what its connection changes in the tables it is attached to (`attach:`, `attachAll`; a table needs a PRIMARY KEY), with `enabled:`, `indirect:`, `isEmpty`, `memoryUsed`, `changesetSize`, and answers a `SQLiteChangeset` (`changeset`, or the smaller `patchset`, which cannot be inverted). A changeset is a value (`bytes`): `changes` decodes it, `inverted` undoes it, `,` combines two, `applyTo:` applies it.

An apply runs in C, bounded by the connection's timeout (a cut apply leaves nothing: inside a transaction its own changes are undone, and when the cut lands in one of its writes SQLite rolls the whole transaction back, as for any cut write: `transactionRolledBack` says which), with a `SQLiteConflictPolicy` for each kind of conflict: `onData:`, `onNotFound:`, `onConflict:`, `onConstraint:`, `onForeignKey:` with `#omit`, `#replace` (data and conflict only) or `#abort` (the default: nothing is applied, a `SQLiteError` with the code 4); `tables:` filters the tables, `ignoreNoop:`, `noSavepoint:` and `fkNoAction:` set SQLite's flags; after the apply, `log` holds its conflicts (`SQLiteConflict`: type, operation, table; at most `logSize`), `conflictCount` and `isLogComplete`. Changesets from untrusted sources are an attack surface: apply them with a timeout.

## Extensions

The plugin's SQLite has FTS5 (with the `porter`, `unicode61`, `ascii` and `trigram` tokenizers, `bm25`, `highlight`, `snippet`), R*Tree, the math functions (`sqrt`, `pow`, `log10`, `pi`, ...) and JSON (`json_extract`, `->`, `->>`, `json_each`, JSONB). Functions, aggregates, window functions, collations, an authorizer and a progress block can be written in Smalltalk (the group `Callbacks`, next section); tokenizers, virtual tables and hooks cannot.

## Blocks inside SQLite (the group `Callbacks`)

```smalltalk
db createFunction: 'twice' arguments: 1 do: [ :x | x * 2 ].
db valueOf: 'SELECT twice(21)'.                                             "42"
db createFunction: 'slug' arguments: 1 flags: #( #deterministic #innocuous ) do: [ :s | s asLowercase copyReplaceAll: ' ' with: '-' ].
db createAggregate: 'product' arguments: 1 init: 1 step: [ :p :x | p * x ] final: [ :p | p ].
db createAggregate: 'wsum' arguments: 1 init: 0 step: [ :s :x | s + x ] inverse: [ :s :x | s - x ] value: [ :s | s ] final: [ :s | s ].
db rowsOf: 'SELECT x, wsum(x) OVER (ORDER BY x ROWS 2 PRECEDING) FROM t'.
db createCollation: 'reversed' do: [ :a :b | (a reversed compare: b reversed) - 2 ].
db authorizer: [ :action :table :column | (action = #read and: [ column = 'password' ]) ifTrue: [ #ignore ] ifFalse: [ #ok ] ].
db progressEvery: 100 milliSeconds do: [ :spent | spent < 5 seconds ].   "false stops the statement: SQLiteInterrupted"
db removeFunction: 'twice' arguments: 1.
```

SQLite runs the blocks through the callback kit of the VM (pharo-vm, `docs/CallbackKit.md`): once a connection has a block, each prepare and each batch of its statements runs on a C stack of its own, and when SQLite calls a block the plugin returns to the image, which evaluates the block **in the process that runs the statement** and sends the answer back. So a block's exception reaches the caller as it is (its handlers, the debugger on the real stack, Proceed returning into the block); when the caller unwinds (an error handled outside, a non-local return, `terminate`) the statement is abandoned and reset. A block may run statements on the same connection (its Mutex, which the batch holds, is re-entrant), nested up to 64 live operations (`CallbackKitTooDeep`); another process waits for the connection (`busyTimeout`, then `SQLiteBusy` `#inUse`). The authorizer and the progress block may not use their connection (`SQLiteMisuse`, SQLite's rule), and no block may close its connection or release, reset or run the statement it runs in.

- **Values**: the arguments are nil, Integers, Floats, Strings (as the rows, in the connection's text mode) and ByteArrays; an answer is taken as a parameter is bound (dates and times as ISO text, `SQLiteUtf8`, the connection's converters; Booleans as 1 and 0).
- **Untrusted schemas**: a function is `SQLITE_DIRECTONLY` (views, triggers, CHECK constraints and indexes cannot call it) unless it is `#innocuous`; `#deterministic` lets SQLite use it in an index.
- **Aggregates**: `init:` is a value or a block evaluated once per group (for a mutable accumulator); `step:` and `inverse:` answer the new accumulator; the accumulators live with the statement's execution, so a window's accumulator spans batches.
- **When**: functions, collations, the authorizer and the progress block run when a batch is fetched, up to a batch of rows ahead of the rows read: when a block's error unwinds past a cursor, the rows of that batch are dropped with it, and a handler inside the per-row block cannot see a function's error for a later row. Use `db currentLimits rowsPerBatch: 1` for row-exact effects.
- **Time**: a timeout counts SQLite's time only (the blocks' time is left out); the time slice that ends a batch counts wall time. The progress block runs at most once per its period of SQLite's time.
- **Collations** cannot fail in SQLite: when the block fails, its error reaches the caller, the comparisons left answer 0 and the statement is stopped (inside the sorter of an `ORDER BY` by `sqlite3_interrupt`, which stops every running statement of the connection), and a transaction in which it wrote cannot commit. Sorting the rows of a plain `ORDER BY` in the image (TimSort) is faster than a collation; collations are for where SQL needs them (indexes, `GROUP BY`, `DISTINCT`, joins, comparisons).
- **The debugger**: the Restart of `CallbackKitOperation>>#answerPendingRequest` evaluates the block again for the same request. The Restart of `run:` (or of a frame below it) closes the batch's operation and runs the batch again only for the first batch of a cursor, from the first row; in a later batch the close has reset the statement under its cursor, so the restarted batch signals `SQLiteMisuse` ("the statement was reset under its cursor") and no row is delivered twice.
- **Quit and restart**: quitting the image aborts the pending operations of a connection whose process is stopped in a block (in a debugger) and closes it, so a WAL is checkpointed; `reopen` registers the blocks again.
- **Where**: natively (Linux, macOS, Windows; x86-64 and AArch64). The WebAssembly VMs, hosts with shadow stacks (CET, GCS) and a VM whose plugin has no kit have no backend: every registration signals `CallbackKitUnavailable`, and the connection works as without the group.

## Blocking, time slices and timeouts

A statement runs on the VM thread: while SQLite steps it nothing else of the image runs. Rows come back in batches (256 rows, the first ones of a cursor first read by `nextBatch` 16, 32, 64 and 128 rows; 1 MiB, or a time slice of 50 ms natively and 20 ms on WebAssembly), and a cursor yields to the other processes after a batch the slice ended. A timeout (`db timeout: 2 seconds`, or `statement timeout:`, which a statement of the connection's cache drops when it goes back to the cache) cuts a statement inside SQLite after that much SQLite time in one execution: `SQLiteTimeout`, the statement restarts at its next execution, and a cut write inside a transaction rolls the whole transaction back.

## Busy databases and processes

The plugin never sleeps inside SQLite: a statement that finds the file locked by another connection is retried after a time slice, the image's other processes running meanwhile, until `busyTimeout` (5 s); only when a retry can succeed (in autocommit, in a transaction that holds no lock after the busy answer, such as the first read of `transaction:` while another connection commits, or `BEGIN IMMEDIATE`/`EXCLUSIVE`, `COMMIT`, `END`, `RELEASE`, a prepare; each statement of a script is classified by its own text, after its leading comments); otherwise (a transaction that has read or written, a stale WAL snapshot, a statement busy after it delivered rows, and two first statements of a transaction that hold a lock after their busy answer: an `apply:` busy on its write, since it read the tables first, and a statement that locked one schema and then was busy on an attached one) `SQLiteBusy` with `mustRollback`, and `transaction:` rolls back. Use `immediateTransaction:` around an `apply:` in a transaction. `SQLiteLocked` (a conflict with another statement of the same connection, such as `DROP TABLE` inside `query:do:`) comes at once: that statement cannot advance while the caller waits. A connection is shared by the processes of the image through its Mutex: a cursor holds it for one batch, `transaction:` for its whole block; a process waits at most `busyTimeout` for it, then `SQLiteBusy` with the reason `#inUse` (for example a process stopped in a debugger inside `transaction:`).

## Lifecycle

`close` closes a connection and its statements, blobs, backups and sessions at once; what nobody holds is closed by its finalizer; quitting the image closes every connection. A connection does not survive a restart of the image: its use then signals `SQLiteClosed` (`#restart`) (a cursor that was open then still closes without an error: its statement is only marked closed, no stale handle reaches the plugin), and `reopen` opens it again from its path and options with its limits (the last `limits:` and every `limitAt:put:` after it) and switches, and an empty statement cache. A connection of `SQLite fromBytes:` cannot be reopened once closed (its temporary file was deleted): `reopen` signals `SQLiteClosed`. `SQLite releaseAll` closes every connection.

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

`SQLiteLimits` is the value object a connection copies: rows per batch (256), rows of the first batch of a cursor first read by `nextBatch`, and of `valueOf:` (16, doubling at each call up to the rows per batch), byte cap per batch (1 MiB), time slice (the plugin's default: 50 ms natively, 20 ms on WebAssembly), timeout (none by default), text mode (`#string`, `#strict` or `#utf8`), busy timeout (5 s) and SQLite's SQL limits, which the plugin clamps to per-platform caps. `SQLiteLimits strict` has sqlite.org's small limits for untrusted SQL or files and a timeout of 1 s.

There is no default timeout. On the web VM a step blocks the worker, and a Stop pressed during a step that does not end within about 3 s replaces the worker and loses the unsaved changes: set a timeout there (for example `connection timeout: 2 seconds`) for long or untrusted queries. Natively a runaway statement (an endless recursive CTE) blocks the image until it ends or the process is killed.

## Errors

`SQLiteError` is the root (`code`, `extendedCode`, `messageText`, `sql`, `position`, `transactionRolledBack`); its subclasses are chosen by SQLite's primary result code (`SQLiteBusy`, `SQLiteLocked`, `SQLiteConstraintViolation` with its `kind`, `SQLiteCorrupt`, `SQLiteCantOpen`, `SQLiteAuth`, ...) or by the plugin's status (`SQLiteTimeout`, `SQLiteMisuse`, `SQLiteArgumentError`, `SQLiteTextError`), plus `SQLiteTransactionLost`, `SQLiteClosed`, `SQLiteUnavailable` and `SQLiteInternalError` (a bug). The stock `OutOfMemory` (the object memory is full) is not a `SQLiteError`.

When SQLite rolls back the transaction of a `transaction:` block by itself (a timeout of a write, a single-row write that ran out of memory or disk), the error says so (`transactionRolledBack`), the block's later statements signal `SQLiteTransactionLost` instead of running in autocommit, and `transaction:` neither commits nor rolls back.

## WebAssembly

The plugin is built into the WebAssembly VMs. On the node VM files are the host's (no fsync, no locks between processes: one process per database file, or `SQLite open: path options: #(#dotfileLocks)`). On the web VM files live in memory and are stored with the image: a COMMIT is durable only at the next image save (`SQLite persistence` is `#onImageSave`), so keep the default journal and export with `exportBytes`. There is no default timeout anywhere: on the web VM a Stop pressed during a step that does not end within about 3 s replaces the worker and loses the unsaved changes, so set one there (`db timeout: 2 seconds`) for long or untrusted queries.

## Tests

`SQLite-Callbacks-Tests`: `SQLiteCallbackTest`, 46 tests of the blocks inside SQLite (values both ways, flags, errors, aggregates with batch ends and time slices, a window over batches, collations and their failure, the authorizer, the progress block, nested statements, two processes, terminate, quit with a held operation, reopen, the depth of 64 operations); where the plugin cannot call back only `testUnavailable` runs.

`SQLite-Tests`: 215 tests in 20 classes (open, values, statements, cursors, the failures after rows of a cursor, transactions, timeouts, busy databases, processes, the lifecycle, persistence, backups, blobs, images, sessions and changesets, the extensions, a checklist of the behaviours Pharo-SQLite3's tests check, the contract of the 34 primitives, the packages themselves, and the unavailable plugin). With the plugin all 215 pass on Pharo 12, 13, 14 and 15 (about 9 s); without it 18 pass and 197 skip themselves ("SQLitePlugin not available"). Every statement of the tests has a timeout, every wait is bounded. In pharo-vm, `plugins/SQLitePlugin/tests/run-st-tests.sh <vm-dir> <image>` loads the packages and runs them (`SQLITE_EXPECT_PLUGIN=no` for a VM without the plugin).

## Benchmarks

`SQLiteBenchmark run` (package `SQLite-Benchmarks`, group `Benchmarks`, not loaded by default) prints a table. On 2026-12-03, Pharo 15, the native VM of pharo-vm (pharo-12-sqlite, SQLite 3.54.1 at `-O2`), Linux x86_64, Intel Xeon Gold 6238R at 2.20 GHz:

- read 200,000 rows of 6 columns (small and 62-bit integers, a REAL, ASCII and Greek text, 16-byte blobs or NULL): 1,470 ns per row one row per call, 547 ns in batches of 16, 480 ns in batches of 256 (the default), 489 ns in batches of 4096;
- insert 100,000 rows of 3 columns in one transaction with a reused statement: 2.2 us per row;
- 100,000 primary key lookups through `valueOf:with:` (the statement cache): 11.2 us per lookup;
- an FTS5 query (`alpha AND beta NOT gamma`) over 20,000 documents of 12 words: 1.0 ms per query.

Most of the time per row is the image's: building the rows and the calls; the plugin answers a whole batch in one call.

## Licence

MIT (`LICENSE`). SQLite itself is in the public domain and lives in the VM.
