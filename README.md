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

## Values

`SQLiteValues` converts dates and times to SQLite's ISO-8601 text and back: a `Date` is `'YYYY-MM-DD'`, a `Time` `'HH:MM:SS.SSS'`, a `DateAndTime` `'YYYY-MM-DD HH:MM:SS.SSS'` in UTC.

## Errors

`SQLiteError` is the root (`code`, `extendedCode`, `messageText`, `sql`, `position`, `transactionRolledBack`); its subclasses are chosen by SQLite's primary result code (`SQLiteBusy`, `SQLiteLocked`, `SQLiteConstraintViolation` with its `kind`, `SQLiteCorrupt`, `SQLiteCantOpen`, ...) or by the plugin's status (`SQLiteTimeout`, `SQLiteMisuse`, `SQLiteArgumentError`, `SQLiteTextError`), plus `SQLiteClosed`, `SQLiteUnavailable` and `SQLiteInternalError` (a bug). The stock `OutOfMemory` (the object memory is full) is not a `SQLiteError`.

## Tests

`SQLite-Tests`: the tests that need the plugin skip themselves without it. In pharo-vm, `plugins/SQLitePlugin/tests/run-st-tests.sh <vm-dir> <image>` loads the packages and runs them.

## Licence

MIT (`LICENSE`). SQLite itself is in the public domain and lives in the VM.
