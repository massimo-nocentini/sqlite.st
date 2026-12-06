"
I am the binding of the `SQLitePlugin` of the VM, on my class side only (`docs/SQLite.md` of `massimo-nocentini/pharo-vm`, section Primitive contract, is the contract; `plugins/SQLitePlugin/README.md` is its summary).

The 34 primitives:

- the plugin: `primInfo`, `primStatistics`, `primSetHeapLimit:`;
- connections: `primOpen:flags:vfs:`, `primRelease:`, `primReleaseAll`, `primLastError:`, `primErrorString:`, `primConnectionInfo:`, `primSetLimit:index:value:`, `primDbConfig:option:value:`;
- statements: `primPrepare:sql:from:flags:timeout:info:`, `primStatementInfo:`, `primBind:values:kinds:info:`, `primStep:into:max:limits:header:wide:`, `primReset:clear:`;
- backups, blobs and images: `primBackupInit:schema:from:schema:`, `primBackupStep:pages:header:`, `primBlobOpen:schema:table:column:row:writable:`, `primBlobRead:at:into:at:count:`, `primBlobWrite:at:from:at:count:`, `primBlobInfo:reopen:`, `primSerialize:schema:`, `primDeserialize:schema:from:readOnly:`;
- sessions and changesets: `primSessionCreate:schema:`, `primSessionAttach:table:`, `primSessionConfig:enable:indirect:`, `primSessionChangeset:patchset:`, `primChangesetInvert:`, `primChangesetCombine:patchset:`, `primChangesetDecode:wide:`, `primChangesetApply:changeset:tables:policy:flags:limits:log:header:`;
- text: `primUtf8Encode:`, `primUtf8Count:from:to:`.

The group `Callbacks` (package `SQLite-Callbacks`) adds the seven of the image's blocks: `primCreateFunction:name:arguments:flags:kind:tag:`, `primCreateCollation:name:tag:`, `primSetAuthorizer:tag:`, `primSetProgress:period:tag:` and the callback kit's `primCallbackClose:`, `primCallbackInfo` and `primCallbackResume:answer:` (the lighter resume of an operation), and the sends of `primitivePrepare` and `primitiveStep` with an operation of the kit (`primPrepare:sql:from:flags:timeout:info:op:`, `primStep:into:max:limits:header:wide:op:`).

A failed primitive answers a `SQLiteFailure` (its error code); without the module `primInfo` answers nil. SQLite's result codes and the plugin's statuses (negative SmallIntegers: `-1` timeout, `-2` need a GC, `-3` table full, `-4` bad value, `-5` bad UTF-8, `-7` backup destination, `-8` columns changed, `-9` reserved (there is no user interrupt: only a timeout stops a step), `-10` stale cursor, `-99` a bug of the plugin) are answers, never failures: a failure is a bug of the caller, or a stale handle (`#'not found'`).

Connections, statements, blobs, backups and sessions are handles: SmallIntegers of at least 2 raisedTo: 56 (`isHandle:`).

The plugin is used only when it speaks my protocol (`pluginInfo`, asked once per session); `ensureAvailable` signals `SQLiteUnavailable` otherwise.

## Test hooks

`testHook:value:` (nil removes one), `clearTestHooks` removes all; each forgets `pluginInfo`:

- `#pluginMissing` (true: behave as if the module were absent);
- `#protocol` (an Integer: pretend the plugin answered this protocol);
- `#session` (any object: pretend that it is the session, so that every object made before belongs to a previous session);
- `#host` (`#native`, `#node` or `#web`: pretend the plugin answered this host).
"
Class {
	#name : 'SQLitePrimitives',
	#superclass : 'Object',
	#classVars : [
		'PluginInfo',
		'SessionToken',
		'TestHooks'
	],
	#category : 'SQLite-Backends',
	#package : 'SQLite',
	#tag : 'Backends'
}

{ #category : 'testing' }
SQLitePrimitives class >> clearTestHooks [
	"Remove every test hook"

	TestHooks := nil.
	SessionToken := nil
]

{ #category : 'plugin' }
SQLitePrimitives class >> dbConfigNames [
	"The names of the plugin's switches of primDbConfig:option:value:, in the order of their indices 0 to 9; #allowAttach (0 to 10) is the plugin's own: the only switch of ATTACH, which also sets the attached limit and both ATTACH switches"

	^ #( #foreignKeys #triggers #views #defensive #trustedSchema #attachCreate #attachWrite #floatDigits #comments #allowAttach )
]

{ #category : 'plugin' }
SQLitePrimitives class >> ensureAvailable [
	"Signal SQLiteUnavailable unless the VM has a SQLitePlugin of my protocol"

	self pluginInfo ifNil: [ ^ self signalUnavailable ]
]

{ #category : 'plugin' }
SQLitePrimitives class >> host [
	"The file system of the VM: #native, #node (WebAssembly on node: NODERAWFS) or #web (WebAssembly in a browser: MEMFS, stored with the image), or nil without the plugin; the test hook #host overrides it"

	| info |
	info := self pluginInfo ifNil: [ ^ nil ].
	^ (self testHook: #host) ifNil: [ (info at: 6) asSymbol ]
]

{ #category : 'plugin' }
SQLitePrimitives class >> infoKeys [
	"The names of the 20 slots of primInfo, in their order"

	^ #( #protocol #pluginVersion #version #sourceId #platform #host #persistence #threadsafe #compileOptions #progressPeriod #defaultRowsPerBatch #maxRowsPerBatch #defaultByteCap #defaultTimeSlice #heapLimitCap #heapLimit #limitCaps #limitsAtOpen #maxHandles #defaultVfs )
]

{ #category : 'plugin' }
SQLitePrimitives class >> isAvailable [
	"Whether the VM has a SQLitePlugin of my protocol"

	^ self pluginInfo notNil
]

{ #category : 'plugin' }
SQLitePrimitives class >> isHandle: anObject [
	"Whether anObject is a handle of the plugin (a connection, statement, blob, backup or session), not a status"

	^ anObject isInteger and: [ anObject >= (1 bitShift: 56) ]
]

{ #category : 'plugin' }
SQLitePrimitives class >> limitNames [
	"The names of the plugin's limits of primSetLimit:index:value:, in the order of their indices 0 to 13"

	^ #( #length #sqlLength #column #exprDepth #compoundSelect #vdbeOp #functionArg #attached #likePatternLength #variableNumber #triggerDepth #schema #triggerSteps #parserDepth )
]

{ #category : 'plugin' }
SQLitePrimitives class >> platform [
	"'native' or 'emscripten', or nil without the plugin"

	^ self pluginInfo ifNotNil: [ :info | info at: 5 ]
]

{ #category : 'plugin' }
SQLitePrimitives class >> pluginInfo [
	"The answer of primitiveInfo (20 slots, infoKeys) as it was when first asked in this session, or nil when the module is missing or speaks another protocol"

	^ self sessionMemo first
]

{ #category : 'primitives' }
SQLitePrimitives class >> primBackupInit: dst schema: dName from: src schema: sName [
	"A backup handle copying the schema sName of the connection src into the schema dName of the connection dst, SQLite's code (primLastError: dst has its message), -3 table full, -4 or -7 (either connection is already a backup destination); or a SQLiteFailure"

	<primitive: 'primitiveBackupInit' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : 'primitives' }
SQLitePrimitives class >> primBackupStep: backup pages: n header: headerWords [
	"Copy up to n pages (1 to 1024): 0 more to copy, 101 done, 5 or 6 busy or locked (step again later), or another code; headerWords (4 words) receives the remaining pages, the page count and the elapsed microseconds.  Or a SQLiteFailure"

	<primitive: 'primitiveBackupStep' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : 'primitives' }
SQLitePrimitives class >> primBind: stmt values: anArray kinds: kindsOrNil info: infoWords [
	"Reset stmt and bind every parameter from anArray (its size is the parameter count): 0, SQLite's code (25 range, 18 too big, 7 no memory), -4 bad value or -5 bad UTF-8 with infoWords holding the 1-based parameter and the reason, or -7; or a SQLiteFailure"

	<primitive: 'primitiveBind' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : 'primitives' }
SQLitePrimitives class >> primBlobInfo: blob reopen: rowidOrNil [
	"{ the code of sqlite3_blob_reopen (0 for nil). the size of the blob }, or -7; or a SQLiteFailure"

	<primitive: 'primitiveBlobInfo' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : 'primitives' }
SQLitePrimitives class >> primBlobOpen: db schema: s table: t column: c row: rowid writable: aBoolean [
	"A blob handle, SQLite's code, -3, -4 or -7; or a SQLiteFailure"

	<primitive: 'primitiveBlobOpen' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : 'primitives' }
SQLitePrimitives class >> primBlobRead: blob at: offset into: aByteArray at: index count: n [
	"Read n bytes of the blob from offset into aByteArray from index (0-based): sqlite3_blob_read's code (4: the row changed, release the blob), or -7; or a SQLiteFailure"

	<primitive: 'primitiveBlobRead' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : 'primitives' }
SQLitePrimitives class >> primBlobWrite: blob at: offset from: aByteArray at: index count: n [
	"Write n bytes of aByteArray from index (0-based) into the blob at offset: sqlite3_blob_write's code (1 past the end: blobs cannot grow), or -7; or a SQLiteFailure"

	<primitive: 'primitiveBlobWrite' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : 'primitives' }
SQLitePrimitives class >> primChangesetApply: db changeset: aByteArray tables: namesOrNil policy: policyBytes flags: flags limits: limitsWords log: logArray header: headerWords [
	"Apply the changeset to db with the conflict policy policyBytes (6 bytes, by conflict type 1 to 5: 0 omit, 1 replace, 2 abort): sqlite3changeset_apply_v2's code (4 when the policy aborted), -1 timeout, -4, -7; logArray receives the conflicts, headerWords (6 words) the counts, elapsed microseconds, flags and autocommit before and after.  Or a SQLiteFailure"

	<primitive: 'primitiveChangesetApply' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : 'primitives' }
SQLitePrimitives class >> primChangesetCombine: anArray patchset: aBoolean [
	"A new ByteArray combining the changesets (or patchsets) of anArray, or SQLite's code; or a SQLiteFailure"

	<primitive: 'primitiveChangesetCombine' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : 'primitives' }
SQLitePrimitives class >> primChangesetDecode: aByteArray wide: wideProto [
	"An Array of the changes of the changeset, each { table. 'insert', 'update' or 'delete'. indirect. old values or nil. new values or nil. presence bytes }, or SQLite's code; or a SQLiteFailure"

	<primitive: 'primitiveChangesetDecode' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : 'primitives' }
SQLitePrimitives class >> primChangesetInvert: aByteArray [
	"A new ByteArray with the inverse of the changeset, or SQLite's code; or a SQLiteFailure"

	<primitive: 'primitiveChangesetInvert' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : 'primitives' }
SQLitePrimitives class >> primConnectionInfo: db [
	"{ changes. total changes. last insert rowid. autocommit. transaction state 0 to 2. read-only of main (-1, 0, 1). file name of main ('' for memory). page cache bytes. live statements. blobs. backups. sessions }, or a SQLiteFailure"

	<primitive: 'primitiveConnectionInfo' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : 'primitives' }
SQLitePrimitives class >> primDbConfig: db option: i value: v [
	"Set the switch i (dbConfigNames, 0-based) to v (v < 0 only queries): the value in effect, or a SQLiteFailure"

	<primitive: 'primitiveDbConfig' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : 'primitives' }
SQLitePrimitives class >> primDeserialize: db schema: name from: aByteArray readOnly: aBoolean [
	"Replace the schema of db by a copy of aByteArray in memory: sqlite3_deserialize's code, -4 or -7; or a SQLiteFailure"

	<primitive: 'primitiveDeserialize' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : 'primitives' }
SQLitePrimitives class >> primErrorString: code [
	"SQLite's English text of the result code (sqlite3_errstr), or a SQLiteFailure"

	<primitive: 'primitiveErrorString' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : 'primitives' }
SQLitePrimitives class >> primInfo [
	"The 20 slots of infoKeys, or nil without the plugin"

	<primitive: 'primitiveInfo' module: 'SQLitePlugin' error: ec>
	^ nil
]

{ #category : 'primitives' }
SQLitePrimitives class >> primLastError: db [
	"{ sqlite3_errcode. sqlite3_extended_errcode. sqlite3_errmsg (a String, or a ByteArray of UTF-8). the error offset in bytes or -1 }, or a SQLiteFailure"

	<primitive: 'primitiveLastError' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : 'primitives' }
SQLitePrimitives class >> primOpen: path flags: flags vfs: vfsOrNil [
	"A connection handle, SQLite's code of a failed open, -3 table full or -4 (a URI chose a refused VFS or nolock=1); flags: bit0 read-only, bit1 create, bit2 URI, bit3 memory, bit4 no-follow.  Or a SQLiteFailure"

	<primitive: 'primitiveOpen' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : 'primitives' }
SQLitePrimitives class >> primPrepare: db sql: sql from: offset flags: flags timeout: ms info: infoWords [
	"A statement handle, 0 when the rest of sql holds no statement, SQLite's code, -1 timeout, -3 table full, -4 or -7; infoWords (8 words) receives the tail offset, the error offset (16rFFFFFFFF none), the column and parameter counts, read-only and isexplain.  Or a SQLiteFailure"

	<primitive: 'primitivePrepare' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : 'primitives' }
SQLitePrimitives class >> primRelease: handle [
	"Release a handle of any kind (a connection with all it holds): true when a live object was released, false otherwise; or a SQLiteFailure"

	<primitive: 'primitiveRelease' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : 'primitives' }
SQLitePrimitives class >> primReleaseAll [
	"Close every connection of the plugin: the number closed; every handle becomes stale.  Or a SQLiteFailure"

	<primitive: 'primitiveReleaseAll' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : 'primitives' }
SQLitePrimitives class >> primReset: stmt clear: aBoolean [
	"Reset stmt (and clear its bindings with true): sqlite3_reset's code, or -7; or a SQLiteFailure"

	<primitive: 'primitiveReset' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : 'primitives' }
SQLitePrimitives class >> primSerialize: db schema: name [
	"A new ByteArray with the image of the schema, SQLite's code, -4 or -7; or a SQLiteFailure"

	<primitive: 'primitiveSerialize' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : 'primitives' }
SQLitePrimitives class >> primSessionAttach: session table: nameOrNil [
	"sqlite3session_attach's code (nil: every table), or -4; or a SQLiteFailure"

	<primitive: 'primitiveSessionAttach' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : 'primitives' }
SQLitePrimitives class >> primSessionChangeset: session patchset: aBoolean [
	"A new ByteArray with the changeset (or the patchset) of the session, SQLite's code, or -7; or a SQLiteFailure"

	<primitive: 'primitiveSessionChangeset' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : 'primitives' }
SQLitePrimitives class >> primSessionConfig: session enable: e indirect: i [
	"{ enabled. indirect. empty. memory used. changeset size } after setting e and i (-1 query, 0, 1), or a SQLiteFailure"

	<primitive: 'primitiveSessionConfig' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : 'primitives' }
SQLitePrimitives class >> primSessionCreate: db schema: name [
	"A session handle on the schema of db, SQLite's code, -3, -4 or -7; or a SQLiteFailure"

	<primitive: 'primitiveSessionCreate' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : 'primitives' }
SQLitePrimitives class >> primSetHeapLimit: bytes [
	"Set the process-wide hard heap limit of SQLite (0 the cap; clamped to it): the previous limit, or a SQLiteFailure"

	<primitive: 'primitiveSetHeapLimit' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : 'primitives' }
SQLitePrimitives class >> primSetLimit: db index: i value: v [
	"Set the limit i (limitNames, 0-based) of db to v, clamped to the plugin's cap (v < 0 only queries): the previous value, or a SQLiteFailure"

	<primitive: 'primitiveSetLimit' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : 'primitives' }
SQLitePrimitives class >> primStatementInfo: stmt [
	"{ sql. expanded sql or nil. column names. declared types. parameter names. busy. read-only }, or a SQLiteFailure"

	<primitive: 'primitiveStatementInfo' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : 'primitives' }
SQLitePrimitives class >> primStatistics [
	"The 22 counters of the plugin (statisticsKeys), or a SQLiteFailure"

	<primitive: 'primitiveStatistics' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : 'primitives' }
SQLitePrimitives class >> primStep: stmt into: values max: maxRows limits: limitsWords header: headerWords wide: wideProto [
	"Fetch up to maxRows rows of stmt into values: 100 row (more may follow), 101 done, -1 timeout, -2 need a GC, -5 bad UTF-8, -7, -8 columns changed, -10 stale cursor, 5 or 6 busy or locked, or another SQLite code; headerWords (10 words) receives the rows written, the flags, the elapsed microseconds, the bytes, autocommit before and after, the column of a UTF-8 error, the progress callbacks and the execution counter.  Or a SQLiteFailure"

	<primitive: 'primitiveStep' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : 'primitives' }
SQLitePrimitives class >> primUtf8Count: aByteArray from: a to: b [
	"The characters of the bytes a to b (0-based, b excluded) of aByteArray as the plugin decodes them (a valid sequence, or one invalid byte, is one character), or a SQLiteFailure"

	<primitive: 'primitiveUtf8Count' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : 'primitives' }
SQLitePrimitives class >> primUtf8Encode: aString [
	"A new ByteArray with the UTF-8 of aString, -4 for a WideString with a surrogate or a value above 16r10FFFF, or a SQLiteFailure"

	<primitive: 'primitiveUtf8Encode' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : 'plugin' }
SQLitePrimitives class >> protocol [
	"The protocol of the plugin I speak (slot 1 of primitiveInfo)"

	^ 1
]

{ #category : 'sessions' }
SQLitePrimitives class >> session [
	"The session the handles of the plugin belong to: Smalltalk session, or the object of the test hook #session"

	^ (self testHook: #session) ifNil: [ Smalltalk session ]
]

{ #category : 'plugin' }
SQLitePrimitives class >> sessionMemo [
	"{ pluginInfo or nil. the protocol the plugin answered, or nil without the module }, asked once per session; a new session or a test hook forgets it"

	SessionToken == Smalltalk session ifFalse: [
		| info protocol |
		info := (self testHook: #pluginMissing) == true
			        ifTrue: [ nil ]
			        ifFalse: [ self primInfo ].
		protocol := (info isArray and: [ info notEmpty ])
			            ifTrue: [ (self testHook: #protocol) ifNil: [ info first ] ]
			            ifFalse: [ nil ].
		PluginInfo := {
			              (protocol = self protocol
				               ifTrue: [ info ]
				               ifFalse: [ nil ]).
			              protocol }.
		SessionToken := Smalltalk session ].
	^ PluginInfo
]

{ #category : 'errors' }
SQLitePrimitives class >> signalUnavailable [
	"Signal that the VM has no usable SQLitePlugin: none, or one of another protocol"

	| protocol |
	protocol := self sessionMemo at: 2.
	(protocol notNil and: [ protocol ~= self protocol ]) ifTrue: [
		^ SQLiteUnavailable signalProtocol: protocol expected: self protocol ].
	^ SQLiteUnavailable new signal
]

{ #category : 'plugin' }
SQLitePrimitives class >> statisticsKeys [
	"The names of the 22 counters of primStatistics, in their order"

	^ #( #liveConnections #liveStatements #liveBlobs #liveBackups #liveSessions #opens #openFailures #prepares #fetchCalls #rowsDelivered #slicedBatches #timeouts #busyAnswers #needGcAnswers #noMemoryFailures #invalidUtf8Replaced #staleLookups #cascadeCloses #closeFallbacks #pluginBugs #memoryUsed #memoryHighwater )
]

{ #category : 'testing' }
SQLitePrimitives class >> testHook: aSymbol [
	"The value of the test hook aSymbol, or nil"

	^ TestHooks ifNotNil: [ :hooks | hooks at: aSymbol ifAbsent: [ nil ] ]
]

{ #category : 'testing' }
SQLitePrimitives class >> testHook: aSymbol value: anObject [
	"Set the test hook aSymbol (nil removes it): #pluginMissing, #protocol, #session or #host (see my comment); pluginInfo is asked again"

	(#( #pluginMissing #protocol #session #host ) includes: aSymbol) ifFalse: [
		^ SQLiteArgumentError signal: 'no test hook ' , aSymbol printString ].
	TestHooks ifNil: [ TestHooks := Dictionary new ].
	anObject
		ifNil: [ TestHooks removeKey: aSymbol ifAbsent: [ nil ] ]
		ifNotNil: [ TestHooks at: aSymbol put: anObject ].
	TestHooks isEmpty ifTrue: [ TestHooks := nil ].
	SessionToken := nil
]
