"
I am a connection to an SQLite database: a file, or memory (`SQLite open:`, `SQLite memory`, `SQLite openUntrusted:`). My statements run on the VM thread, in batches of rows: the image runs between the calls of the plugin, and the `timeout` of my `limits` (none by default) cuts a statement inside SQLite.

- running: `execute:` (a script: every statement run to its end, rows discarded, each classified by its own text; answers the changes of the last), `execute:with:` (one statement with its parameters, an Array or a Dictionary of names), `execute:withAll:` (one statement for each collection of parameters, in one transaction; answers the total changes), `insert:with:` (answers the rowid of the row inserted);
- querying: `query:` and `query:with:` (a `SQLiteCursor`), `query:do:`, `query:with:do:`, `query:with:collect:`, `rowsOf:`, `rowsOf:with:` (an Array of `SQLiteRow`), `valueOf:`, `valueOf:with:` (the first column of the first row, or nil); every block form closes its cursor;
- statements: `prepare:` (a `SQLiteStatement` that the caller releases), `prepare:do:`; the one-shot forms take their statements from my `statementCache` (32 by default, `statementCacheSize:`);
- results: `lastInsertRowId`, `changes`, `totalChanges`, `isInTransaction`, `info`;
- transactions: `transaction:` (BEGIN, COMMIT at the end, ROLLBACK on an error or a non-local return; nested ones are savepoints), `immediateTransaction:` (BEGIN IMMEDIATE: the form for a read-modify-write, since two deferred transactions that both read and then write deadlock), `exclusiveTransaction:`;
- limits: `limits`, `limits:`, `limitAt:`, `limitAt:put:`, `timeout`, `timeout:`, `timeSlice`, `timeSlice:`, `busyTimeout`, `busyTimeout:`; switches: `foreignKeys:`, `allowAttach:`, `defensive:`, `trustedSchema:`, `floatDigits:`; values: `bindConverter:forClass:`;
- schema: `tableNames`, `columnNamesOf:`;
- images: `serialize`, `serialize:` (a ByteArray of a schema), `deserialize:`, `deserialize:readOnly:` (replace `main` by a database image), `exportBytes` (a ByteArray of `main` through a backup into a temporary file: the export that scales on WebAssembly), `backupTo:`, `backupTo:progress:`, `backupTo:schema:from:` (a whole backup into another connection, holding both connections), `newBackupTo:`, `newBackupTo:do:` (a `SQLiteBackup` stepped by the caller);
- blobs: `blobOn:column:row:`, `blobOn:column:row:writable:`, `blobOn:column:row:do:`, `blobOn:column:row:writable:do:` (a `SQLiteBlob`, SQLite's incremental I/O on one value);
- sessions: `newSession`, `newSessionOn:`, `newSessionDo:` (a `SQLiteSession` recording changes), `trackChangesDuring:` (the `SQLiteChangeset` of what a block did), `apply:`, `apply:policy:` (apply a changeset with a `SQLiteConflictPolicy`);
- lifecycle: `close`, `isOpen`, `reopen`, `critical:`;
- the image's blocks inside SQLite (the group `Callbacks`, package `SQLite-Callbacks`, which needs the callback kit of vm-plugins-primitives.st): `createFunction:arguments:do:`, `createAggregate:arguments:init:step:final:`, `createCollation:do:`, `authorizer:`, `progressEvery:do:` and the others of `SQLiteCallbacks`. Without them (`callbacks` is nil) my statements run as they always did.

A path is a String (relative to the working directory, resolved at the first open and kept), a FileReference or a FileLocator of the disk, or `':memory:'`, `''` or a `file:` URI.

Every value is bound by its class: nil, Booleans (1 and 0), Integers (64 bits), Floats (not NaN), Strings and Symbols (UTF-8 TEXT), ByteArrays (BLOB), `SQLiteUtf8` (TEXT), Dates, Times and DateAndTimes (ISO-8601 text, `SQLiteValues`), and objects of a class I have a converter for; anything else signals `SQLiteArgumentError` before the statement runs.

## Backups

`backupTo:` holds my Mutex and the destination's for the whole copy, taken in the order of our handles, and steps 100 pages at a time with a yield between steps: the image's other processes that use either connection wait (at most `busyTimeout`) for the end, and never find the destination refused (the plugin refuses every statement on the destination of a live backup: `SQLiteMisuse`, status `-7`, which a `SQLiteBackup` stepped by hand shows). A busy step is retried until `busyTimeout`.

## Hardening

The plugin opens every connection with SQLite's defensive mode on, untrusted schemas off, ATTACH and `VACUUM INTO` off (`allowAttach:` opts in, and is the only switch: the `#attached` limit stays under what it granted, and `limits:` never changes it), a C authorizer that denies the pragmas `hard_heap_limit`, `soft_heap_limit`, `mmap_size` and `writable_schema`, and limits clamped to its caps.

## Processes

A transaction belongs to the connection, not to a process. Every batch, every call whose answer is read afterwards, `close`, `reopen` and the whole of a `transaction:` block run in `critical:`, my Mutex, which a cursor holds for one batch at a time. A process waits at most `busyTimeout` for it, then `SQLiteBusy` (`reason` `#inUse`) is signalled: a process stopped in a debugger inside `transaction:` holds it until the debugger is closed.

## Busy

The plugin never sleeps inside SQLite. A statement that finds the database locked by another connection is retried after a time slice, the other processes running meanwhile, until `busyTimeout`; only when a retry can succeed (`SQLiteBusy`). `SQLiteLocked` (a conflict with another statement of the same connection, such as `DROP TABLE` inside `query:do:`) is signalled at once: that statement cannot advance while the caller waits.

## Lost transactions

When SQLite rolls back the transaction of a `transaction:` block by itself (a timeout of a write, a single-row write that ran out of memory or disk), the error says so (`transactionRolledBack`), the block's later statements signal `SQLiteTransactionLost` instead of running in autocommit, and `transaction:` neither commits nor rolls back.

## Image restart

A connection does not survive a restart of the image (its transaction, temporary tables, memory database and pragmas are gone): after one every use signals `SQLiteClosed` (`#restart`); `reopen` opens it again from its path and options and applies its limits and switches again (my `limits`: the last `limits:` and every `limitAt:put:` after it), with an empty statement cache. Quitting the image closes every connection. A connection of `SQLite fromBytes:` cannot be reopened once closed: its temporary file was deleted.
"
Class {
	#name : 'SQLiteConnection',
	#superclass : 'Object',
	#instVars : [
		'handle',
		'session',
		'path',
		'options',
		'limits',
		'mutex',
		'owner',
		'settings',
		'transactionDepth',
		'lostTransaction',
		'cache',
		'converters',
		'children',
		'closeReason',
		'temporaryFile',
		'temporaryDeleted',
		'resolvedPath',
		'callbacks'
	],
	#category : 'SQLite-Core',
	#package : 'SQLite',
	#tag : 'Core'
}

{ #category : 'instance creation' }
SQLiteConnection class >> open: aPath options: anArray limits: aLimits [
	"A new open connection (see SQLite class>>open:options:)"

	^ self new
		  setPath: aPath options: anArray limits: aLimits;
		  open;
		  yourself
]

{ #category : 'private' }
SQLiteConnection class >> optionFlags [
	^ #( #readOnly #uri #noFollow #dotfileLocks )
]

{ #category : 'children' }
SQLiteConnection >> addChild: anObject [
	"Remember a statement (or another child) of mine, so that close marks it closed"

	children add: anObject
]

{ #category : 'switches' }
SQLiteConnection >> allowAttach: anInteger [
	"Allow ATTACH and VACUUM INTO of up to anInteger databases (at most 10), and the creation and writing of attached files.  0 refuses every new ATTACH of a file and VACUUM INTO again (a statement prepared before is prepared again at its next step, and refused), but the databases already attached stay attached, readable and writable, until DETACH, close or reopen: DETACH them first to restore the hardening completely.  The only switch of ATTACH: the plugin keeps the #attached limit at most anInteger, and limits: never changes it"

	(anInteger isInteger and: [ anInteger between: 0 and: 10 ]) ifFalse: [
		^ SQLiteArgumentError signal: 'allowAttach: takes 0 to 10' value: anInteger ].
	self critical: [
		self checkUsable.
		self config: #allowAttach value: anInteger.
		settings removeKey: #attached ifAbsent: [ nil ] ]
]

{ #category : 'private' }
SQLiteConnection >> applySettings [
	"Apply my limits' SQL limits (the one record of the limits in effect: limits: and limitAt:put: both write it; never #attached), then the switches set since open (allowAttach: among them), then the #attached limit set under allowAttach:'s grant (inside critical:)"

	limits sqlLimits doWithIndex: [ :value :i |
		"#attached is allowAttach:'s, whatever the limits hold"
		((SQLitePrimitives limitNames at: i) ~= #attached and: [ value notNil ]) ifTrue: [
			self primSetLimit: i - 1 value: (value min: SmallInteger maxVal) ] ].
	settings keysAndValuesDo: [ :key :setting | setting first = #config ifTrue: [ self primDbConfig: setting second value: setting third ] ].
	settings at: #attached ifPresent: [ :setting | self primSetLimit: setting second value: setting third ].
	"the image's blocks, at a reopen (the group Callbacks)"
	callbacks ifNotNil: [ :blocks | blocks registerAgain ]
]

{ #category : 'values' }
SQLiteConnection >> bindConverter: aBlock forClass: aClass [
	"Bind the objects of aClass (and its subclasses) as the value aBlock answers for them: a value that binds by its class (an Integer, a String...). nil removes the converter"

	aBlock
		ifNil: [ converters removeKey: aClass ifAbsent: [ nil ] ]
		ifNotNil: [ converters at: aClass put: aBlock ]
]

{ #category : 'values' }
SQLiteConnection >> bindableValueOf: anObject index: anInteger [
	"The object the plugin binds for anObject, the anInteger-th parameter: nil, a Boolean, an Integer, a Float, a String, a ByteArray, a SQLiteUtf8"

	(anObject isNil or: [ anObject isInteger or: [ anObject == true or: [ anObject == false ] ] ]) ifTrue: [ ^ anObject ].
	anObject isFloat ifTrue: [
		anObject isNaN ifTrue: [ ^ SQLiteArgumentError signal: 'SQLite cannot store a NaN' value: anObject index: anInteger ].
		^ anObject ].
	(#( #ByteString #ByteSymbol #WideString #WideSymbol #ByteArray #SQLiteUtf8 ) includes: anObject class name) ifTrue: [ ^ anObject ].
	(self converterFor: anObject) ifNotNil: [ :converter |
		| value |
		value := converter value: anObject.
		(value isNil or: [ value isInteger or: [ value isFloat or: [ value isString or: [ value class == ByteArray or: [ value isKindOf: SQLiteUtf8 ] ] ] ] ])
			ifFalse: [ ^ SQLiteArgumentError signal: 'the converter of ' , anObject class name , ' answered ' , value printString value: anObject index: anInteger ].
		^ self bindableValueOf: value index: anInteger ].
	anObject isString ifTrue: [ ^ anObject asString ].
	^ SQLiteValues bindableValueOf: anObject ifNone: [
		  SQLiteArgumentError signal: 'cannot bind ' , anObject printString , ' (no converter for ' , anObject class name , ')' value: anObject index: anInteger ]
]

{ #category : 'limits' }
SQLiteConnection >> busyTimeout [
	"How long a busy statement is retried, and how long a process waits for me, in milliseconds"

	^ limits busyTimeout
]

{ #category : 'limits' }
SQLiteConnection >> busyTimeout: aDurationOrInteger [
	limits busyTimeout: aDurationOrInteger
]

{ #category : 'results' }
SQLiteConnection >> changes [
	"The rows changed by the last INSERT, UPDATE or DELETE"

	^ self infoAt: 1
]

{ #category : 'private' }
SQLiteConnection >> characterPosition: anOffset in: text [
	"The 1-based character of the 0-based offset (bytes for a ByteArray, characters for a String)"

	| count |
	text isString ifTrue: [ ^ anOffset + 1 ].
	count := SQLitePrimitives primUtf8Count: text from: 0 to: (anOffset min: text size).
	^ count sqliteFailed
		  ifTrue: [ anOffset + 1 ]
		  ifFalse: [ count + 1 ]
]

{ #category : 'private' }
SQLiteConnection >> checkTransaction [
	"Signal SQLiteTransactionLost when SQLite rolled back the transaction of the transaction: block this process runs"

	lostTransaction ifNil: [ ^ self ].
	(transactionDepth > 0 and: [ lostTransaction first == Processor activeProcess ]) ifFalse: [ ^ self ].
	^ SQLiteTransactionLost signalFor: lostTransaction second
]

{ #category : 'private' }
SQLiteConnection >> checkUsable [
	"Signal SQLiteUnavailable without the plugin, SQLiteClosed when I am closed or of a previous session"

	SQLitePrimitives ensureAvailable.
	handle ifNil: [ ^ SQLiteClosed signalReason: (closeReason ifNil: [ #closed ]) ].
	session == SQLitePrimitives session ifFalse: [
		self markClosed: #restart.
		^ SQLiteClosed signalReason: #restart ]
]

{ #category : 'callbacks' }
SQLiteConnection >> callbacks [
	"The blocks of the image that SQLite calls on me (a SQLiteCallbacks of the group Callbacks), or nil: then my statements run as if the callback kit did not exist"

	^ callbacks
]

{ #category : 'lifecycle' }
SQLiteConnection >> close [
	"Close me now, with my statements, blobs, backups and sessions in the plugin (and delete my file when SQLite fromBytes: made it); closing twice does nothing.  A block of mine that SQLite runs cannot close me (SQLiteMisuse)"

	handle ifNotNil: [
		self critical: [
			callbacks ifNotNil: [ :blocks | blocks checkNotRunning: 'close the connection' ].
			self closeHandle ].
		SQLiteRegistry remove: self ].
	self deleteTemporaryFile
]

{ #category : 'lifecycle' }
SQLiteConnection >> closeAtQuit [
	"Close me as the image quits (SQLiteRegistry closeAll).  When an operation of my blocks was started (the group Callbacks: its process may be stopped in a debugger and hold my Mutex, inside a block or before its first request, as in the OutOfMemory of CallbackKitOperation>>#makeRoom:), abort the live ones first and do not wait for my Mutex, whose owner will not run again: the plugin can then close me, and a clean close checkpoints a WAL"

	(callbacks notNil and: [ callbacks hasOperations ]) ifFalse: [ ^ self close ].
	callbacks closeOperations.
	handle ifNotNil: [
		self closeHandle.
		SQLiteRegistry remove: self ].
	self deleteTemporaryFile
]

{ #category : 'private' }
SQLiteConnection >> closeHandle [
	"Inside critical: release my handle in the plugin (when it belongs to this session) and mark me and my children closed. When the plugin refuses (a block of the image runs inside SQLite on me: the group Callbacks), signal SQLiteMisuse and change nothing: my handle stays open"

	| h answer |
	h := handle ifNil: [ ^ self ].
	(session == SQLitePrimitives session and: [ SQLitePrimitives isAvailable ]) ifTrue: [
		answer := SQLitePrimitives primRelease: h.
		(answer sqliteFailed and: [ answer isBusyWithBlock ]) ifTrue: [
			^ (SQLiteMisuse new setCode: 21 extendedCode: 21) signal:
				  'a block of the image runs inside SQLite on this connection: it cannot be closed or reopened from there' ] ].
	cache forget.
	children asArray do: [ :each | each ifNotNil: [ each markClosed: #closed ] ].
	children := WeakSet new.
	FinalizationRegistry default remove: self ifAbsent: [ nil ].
	handle := nil.
	closeReason := #closed
]

{ #category : 'schema' }
SQLiteConnection >> columnNamesOf: aTableName [
	"The names of the columns of the table aTableName, in their order"

	^ (self rowsOf: 'SELECT name FROM pragma_table_info(?) ORDER BY cid' with: { aTableName }) collect: [ :each | each first ]
]

{ #category : 'private' }
SQLiteConnection >> config: aSymbol value: anInteger [
	"Inside critical: set the switch aSymbol and remember it for reopen; answer the value in effect"

	| index |
	index := (SQLitePrimitives dbConfigNames indexOf: aSymbol) - 1.
	settings at: aSymbol put: {
			#config.
			index.
			anInteger }.
	^ self primDbConfig: index value: anInteger
]

{ #category : 'private' }
SQLiteConnection >> converterFor: anObject [
	"The converter of the class of anObject or of its nearest superclass, or nil"

	| class |
	converters isEmpty ifTrue: [ ^ nil ].
	class := anObject class.
	[ class notNil ] whileTrue: [
		converters at: class ifPresent: [ :converter | ^ converter ].
		class := class superclass ].
	^ nil
]

{ #category : 'limits' }
SQLiteConnection >> currentLimits [
	"My limits themselves (not a copy), for my statements"

	^ limits
]

{ #category : 'lifecycle' }
SQLiteConnection >> critical: aBlock [
	"Evaluate aBlock holding my Mutex (re-entrant for its owner); wait at most busyTimeout for it, then signal SQLiteBusy with the reason #inUse"

	| deadline entered result |
	SQLitePrimitives ensureAvailable.
	[
	entered := false.
	result := mutex tryEnterCritical: [
		          | previous |
		          entered := true.
		          previous := owner.
		          owner := Processor activeProcess.
		          [ aBlock value ] ensure: [ owner := previous ] ] ifLocked: [ nil ].
	entered ] whileFalse: [
		| now |
		now := Time millisecondClockValue.
		deadline ifNil: [ deadline := now + limits busyTimeout ].
		now >= deadline ifTrue: [ ^ SQLiteBusy signalInUseBy: owner ].
		(Delay forMilliseconds: ((limits timeSliceMilliseconds max: 1) min: deadline - now)) wait ].
	^ result
]

{ #category : 'switches' }
SQLiteConnection >> defensive: aBoolean [
	"SQLite's defensive mode (on at open): no writes to the schema tables, no journal_mode=OFF..."

	self critical: [ self config: #defensive value: (aBoolean ifTrue: [ 1 ] ifFalse: [ 0 ]) ]
]

{ #category : 'private' }
SQLiteConnection >> errorForCode: anInteger sql: aString [
	"Inside critical: the error of SQLite's result code anInteger, with my message when it is for that code"

	| last message |
	last := SQLitePrimitives primLastError: handle.
	message := (last sqliteFailed not and: [ (last at: 2) = anInteger ]) ifTrue: [ self textOf: (last at: 3) ].
	^ (SQLiteError extendedCode: anInteger message: message)
		  sql: aString;
		  yourself
]

{ #category : 'running' }
SQLiteConnection >> execute: sql [
	"Run the script sql (any number of statements) to its end, discarding rows; answer the changes of the last INSERT, UPDATE or DELETE.  The script is encoded once and walked statement by statement"

	^ self critical: [
		  | text offset |
		  self checkUsable.
		  self checkTransaction.
		  text := self utf8Of: sql.
		  offset := 0.
		  [ offset < text size ] whileTrue: [
			  | info answer tail |
			  info := WordArray new: 8.
			  answer := self prepare: text from: offset info: info sql: sql.
			  tail := info at: 1.
			  answer = 0
				  ifTrue: [
					  offset := (tail = offset or: [ tail >= text size ])
						            ifTrue: [ text size ]
						            ifFalse: [ tail ] ]
				  ifFalse: [
					  | statement |
					  statement := SQLiteStatement
						               connection: self
						               handle: answer
						               sql: sql
						               text: (text copyFrom: offset + 1 to: tail)
						               info: info
						               register: false.
					  [ statement runToEnd ] ensure: [ statement release ].
					  tail > offset ifFalse: [ ^ SQLiteInternalError new signal: 'sqlite.st bug: the script walk did not advance at ' , offset printString ].
					  offset := tail ] ].
		  self changes ]
]

{ #category : 'running' }
SQLiteConnection >> execute: sql with: values [
	"Run the single statement sql with the parameters values (an Array, or a Dictionary of names) to its end; answer its changes"

	^ self withStatement: sql do: [ :statement |
		  statement bindValues: values.
		  statement runToEnd.
		  self changes ]
]

{ #category : 'running' }
SQLiteConnection >> execute: sql withAll: aCollection [
	"Run the single statement sql once for each collection of parameters of aCollection, in one transaction; answer the total changes"

	^ self transaction: [
		  | before |
		  before := self totalChanges.
		  self withStatement: sql do: [ :statement |
			  aCollection do: [ :values |
				  statement bindValues: values.
				  statement runToEnd ] ].
		  self totalChanges - before ]
]

{ #category : 'transactions' }
SQLiteConnection >> exclusiveTransaction: aBlock [
	"transaction: with BEGIN EXCLUSIVE"

	^ self transaction: aBlock begin: 'BEGIN EXCLUSIVE'
]

{ #category : 'switches' }
SQLiteConnection >> floatDigits: anInteger [
	"The significant digits of a REAL turned into text (4 to 23; 17 by default, which round-trips every Float)"

	(anInteger isInteger and: [ anInteger between: 4 and: 23 ]) ifFalse: [
		^ SQLiteArgumentError signal: 'floatDigits: takes 4 to 23' value: anInteger ].
	self critical: [ self config: #floatDigits value: anInteger ]
]

{ #category : 'switches' }
SQLiteConnection >> foreignKeys: aBoolean [
	"Enforce foreign keys (off by default, as in SQLite)"

	self critical: [ self config: #foreignKeys value: (aBoolean ifTrue: [ 1 ] ifFalse: [ 0 ]) ]
]

{ #category : 'accessing' }
SQLiteConnection >> handle [
	"My handle in the plugin, or nil when I am closed"

	^ handle
]

{ #category : 'transactions' }
SQLiteConnection >> immediateTransaction: aBlock [
	"transaction: with BEGIN IMMEDIATE: the write lock is taken at the start, so that a read followed by a write cannot deadlock with another connection doing the same; the form for a read-modify-write"

	^ self transaction: aBlock begin: 'BEGIN IMMEDIATE'
]

{ #category : 'results' }
SQLiteConnection >> info [
	"A Dictionary: #changes #totalChanges #lastInsertRowId #autocommit #transactionState (0 none, 1 read, 2 write) #readOnly (of main: -1, 0, 1) #filename ('' for memory) #cacheUsed (bytes) #statements #blobs #backups #sessions (live in the plugin)"

	^ self critical: [
		  | answer dictionary |
		  self checkUsable.
		  answer := SQLitePrimitives primConnectionInfo: handle.
		  answer sqliteFailed ifTrue: [ ^ answer signal ].
		  dictionary := Dictionary new.
		  #( #changes #totalChanges #lastInsertRowId #autocommit #transactionState #readOnly #filename #cacheUsed #statements #blobs #backups #sessions )
			  doWithIndex: [ :key :i | dictionary at: key put: (answer at: i) ].
		  dictionary at: #filename put: (self textOf: (answer at: 7)).
		  dictionary ]
]

{ #category : 'initialization' }
SQLiteConnection >> initialize [
	super initialize.
	mutex := Mutex new.
	settings := OrderedDictionary new.
	transactionDepth := 0.
	cache := SQLiteStatementCache on: self.
	converters := Dictionary new.
	children := WeakSet new.
	limits := SQLite defaultLimits copy.
	options := #(  )
]

{ #category : 'running' }
SQLiteConnection >> insert: sql with: values [
	"Run the single INSERT sql with the parameters values; answer the rowid of the row it inserted (read in the same critical section)"

	^ self withStatement: sql do: [ :statement |
		  statement bindValues: values.
		  statement runToEnd.
		  self lastInsertRowId ]
]

{ #category : 'testing' }
SQLiteConnection >> isInTransaction [
	"Whether a transaction is open (SQLite is not in autocommit)"

	^ (self infoAt: 4) not
]

{ #category : 'testing' }
SQLiteConnection >> isOpen [
	^ handle notNil and: [ session == SQLitePrimitives session ]
]

{ #category : 'results' }
SQLiteConnection >> lastInsertRowId [
	"The rowid of the last row inserted by this connection"

	^ self infoAt: 3
]

{ #category : 'limits' }
SQLiteConnection >> limitAt: aSymbol [
	"The SQL limit aSymbol in effect (SQLitePrimitives limitNames)"

	^ self critical: [
		  self checkUsable.
		  self primSetLimit: (self limitIndexOf: aSymbol) value: -1 ]
]

{ #category : 'limits' }
SQLiteConnection >> limitAt: aSymbol put: anInteger [
	"Set the SQL limit aSymbol (the plugin clamps it to its cap); answer the previous value.  #attached only moves under what allowAttach: granted (above it: SQLiteArgumentError): allowAttach: is the only switch of ATTACH"

	(anInteger isInteger and: [ anInteger >= 0 ]) ifFalse: [ ^ SQLiteArgumentError signal: 'a limit is an Integer of at least 0' value: anInteger ].
	aSymbol = #attached ifTrue: [ ^ self critical: [ self setAttachedLimit: anInteger ] ].
	^ self critical: [ self limitIndex: (self limitIndexOf: aSymbol) put: anInteger ]
]

{ #category : 'private' }
SQLiteConnection >> limitIndex: anIndex put: anInteger [
	"Inside critical: set the limit of the 0-based index and record it in my limits, which reopen applies again"

	| previous |
	self checkUsable.
	previous := self primSetLimit: anIndex value: (anInteger min: SmallInteger maxVal).
	limits limitAt: (SQLitePrimitives limitNames at: anIndex + 1) put: anInteger.
	^ previous
]

{ #category : 'private' }
SQLiteConnection >> limitIndexOf: aSymbol [
	| index |
	index := SQLitePrimitives limitNames indexOf: aSymbol.
	index = 0 ifTrue: [ ^ SQLiteArgumentError signal: 'no limit ' , aSymbol printString value: aSymbol ].
	^ index - 1
]

{ #category : 'limits' }
SQLiteConnection >> limits [
	"A copy of my limits"

	^ limits copy
]

{ #category : 'limits' }
SQLiteConnection >> limits: anSQLiteLimits [
	"Take a copy of anSQLiteLimits and apply its SQL limits: a nil one goes back to the plugin's value at open.  It replaces every limit set before (limitAt:put: included), now and at reopen, except #attached, which only allowAttach: and limitAt: #attached put: set"

	| new |
	new := anSQLiteLimits copy.
	self critical: [
		handle ifNotNil: [
			| atOpen |
			self checkUsable.
			atOpen := SQLitePrimitives pluginInfo ifNotNil: [ :info | info at: 18 ].
			new sqlLimits doWithIndex: [ :value :i |
				"#attached is allowAttach:'s: limits: neither turns ATTACH on nor off"
				(SQLitePrimitives limitNames at: i) = #attached ifFalse: [
					(value ifNil: [ atOpen ifNotNil: [ atOpen at: i ] ]) ifNotNil: [ :effective |
						self primSetLimit: i - 1 value: (effective min: SmallInteger maxVal) ] ] ] ].
		limits := new ]
]

{ #category : 'private' }
SQLiteConnection >> markClosed: aSymbol [
	"I was closed elsewhere (SQLite releaseAll, a restart): forget my handle and my children"

	handle ifNil: [ ^ self ].
	handle := nil.
	closeReason := aSymbol.
	cache forget.
	children asArray do: [ :each | each ifNotNil: [ each markClosed: aSymbol ] ].
	children := WeakSet new.
	FinalizationRegistry default remove: self ifAbsent: [ nil ].
	SQLiteRegistry remove: self
]

{ #category : 'statements' }
SQLiteConnection >> newStatement: sql [
	"Inside critical: a new statement of the single statement sql (a second statement after it signals SQLiteArgumentError)"

	| info answer rest |
	self checkUsable.
	(sql isString or: [ sql class == ByteArray ]) ifFalse: [ ^ SQLiteArgumentError signal: 'SQL is a String' value: sql ].
	(sql includes: (sql isString
			  ifTrue: [ Character value: 0 ]
			  ifFalse: [ 0 ])) ifTrue: [ ^ SQLiteArgumentError signal: 'SQL with a NUL character' value: sql ].
	info := WordArray new: 8.
	answer := self prepare: sql from: 0 info: info sql: sql.
	answer = 0 ifTrue: [ ^ SQLiteArgumentError signal: 'no statement in ' , sql printString value: sql ].
	(info at: 1) < sql size ifTrue: [
		rest := sql copyFrom: (info at: 1) + 1 to: sql size.
		"(a block of the image, an authorizer, may fail while the rest is prepared: the first statement is released then too)"
		[
		(self prepare: rest from: 0 info: (WordArray new: 8) sql: rest ifError: [ -1 ]) in: [ :more |
			more = 0 ifFalse: [
				(SQLitePrimitives isHandle: more) ifTrue: [ SQLitePrimitives primRelease: more ].
				SQLitePrimitives primRelease: answer.
				^ SQLiteArgumentError signal: 'more than one statement in ' , sql printString value: sql ] ] ] ifCurtailed: [
			SQLitePrimitives primRelease: answer ] ].
	^ SQLiteStatement
		  connection: self
		  handle: answer
		  sql: (self readOnlyCopyOf: sql)
		  info: info
		  register: true
]

{ #category : 'private' }
SQLiteConnection >> noteError: anError [
	"A transaction: block of this process lost its transaction when anError rolled it back"

	(anError transactionRolledBack and: [ transactionDepth > 0 and: [ lostTransaction isNil ] ]) ifTrue: [
		lostTransaction := {
			                   Processor activeProcess.
			                   anError } ]
]

{ #category : 'private' }
SQLiteConnection >> open [
	"Open my handle in the plugin from my path and options, register me and apply my limits and settings"

	| target flags vfs answer |
	SQLitePrimitives ensureAvailable.
	target := self openPath.
	flags := (options includes: #readOnly)
		         ifTrue: [ 1 ]
		         ifFalse: [ 2 ].
	((options includes: #uri) or: [ target beginsWith: 'file:' ]) ifTrue: [ flags := flags + 4 ].
	(options includes: #noFollow) ifTrue: [ flags := flags + 16 ].
	vfs := nil.
	(options includes: #dotfileLocks) ifTrue: [
		OSPlatform current isWindows ifTrue: [ ^ SQLiteArgumentError signal: '#dotfileLocks is not available on Windows' value: options ].
		vfs := 'unix-dotfile' ].
	(OSPlatform current isWindows and: [ target beginsWith: '\\?\' ]) ifTrue: [ vfs := 'win32-longpath' ].
	(target includes: (Character value: 0)) ifTrue: [ ^ SQLiteArgumentError signal: 'a path with a NUL character' value: path ].
	answer := SQLitePrimitives primOpen: target flags: flags vfs: vfs.
	answer sqliteFailed ifTrue: [ ^ answer signal ].
	(SQLitePrimitives isHandle: answer) ifFalse: [
		answer = -4 ifTrue: [
			^ SQLiteArgumentError signal: 'the URI chooses a VFS the plugin refuses, or nolock=1, or the path holds a surrogate: ' , target value: path ].
		^ answer < 0
			  ifTrue: [ (SQLiteError forStatus: answer) signal ]
			  ifFalse: [ (SQLiteError extendedCode: answer message: nil) signal ] ].
	handle := answer.
	session := SQLitePrimitives session.
	closeReason := nil.
	FinalizationRegistry default add: self finalizer: (SQLiteHandleFinalizer handle: handle session: session).
	SQLiteRegistry add: self.
	[ self critical: [ self applySettings ] ] ifCurtailed: [ self close ]
]

{ #category : 'private' }
SQLiteConnection >> openPath [
	"The path the plugin opens: ':memory:', '' and file: URIs as they are; another String as an absolute path, resolved against the working directory at the first open and kept (so that reopen opens the same file after a restart from another directory); a FileReference or a FileLocator (resolved at each open) of the disk as its absolute path; on Windows with the \\?\ prefix"

	| name |
	(path isString and: [ path = ':memory:' or: [ path isEmpty or: [ path beginsWith: 'file:' ] ] ]) ifTrue: [ ^ path ].
	path isString
		ifTrue: [ name := resolvedPath ifNil: [ resolvedPath := path asFileReference fullName ] ]
		ifFalse: [
			| reference |
			(path isKindOf: AbstractFileReference) ifFalse: [
				^ SQLiteArgumentError signal: 'a path is a String, a FileReference or a FileLocator' value: path ].
			reference := path asFileReference.
			reference fileSystem isDiskFileSystem ifFalse: [
				^ SQLiteArgumentError signal: 'SQLite opens files of the disk only, not of ' , reference fileSystem printString value: path ].
			name := reference fullName ].
	OSPlatform current isWindows ifFalse: [ ^ name ].
	(name beginsWith: '\\?\') ifTrue: [ ^ name ].
	(name beginsWith: '\\') ifTrue: [ ^ '\\?\UNC\' , (name allButFirst: 2) ].
	^ '\\?\' , name
]

{ #category : 'accessing' }
SQLiteConnection >> options [
	^ options
]

{ #category : 'accessing' }
SQLiteConnection >> path [
	^ path
]

{ #category : 'private' }
SQLiteConnection >> prepare: text from: offset info: info sql: sql [
	"Inside critical: a statement handle of text from offset, or 0 (no statement); retried while busy; any other answer is signalled"

	^ self prepare: text from: offset info: info sql: sql ifError: [ :error | self signal: error ]
]

{ #category : 'private' }
SQLiteConnection >> prepare: text from: offset info: info sql: sql ifError: aBlock [
	"Inside critical: a statement handle of text from offset, or 0 (no statement); retried while busy (not while locked: SQLITE_LOCKED comes from a statement of this connection, which cannot advance meanwhile); the error of any other answer is passed to aBlock"

	| answer start error |
	[
	answer := callbacks
		          ifNil: [
			          SQLitePrimitives
				          primPrepare: handle
				          sql: text
				          from: offset
				          flags: 0
				          timeout: (limits timeout ifNil: [ 0 ])
				          info: info ]
		          ifNotNil: [ :blocks | blocks prepare: text from: offset timeout: (limits timeout ifNil: [ 0 ]) info: info ].
	answer sqliteFailed ifTrue: [ ^ answer signal ].
	(answer between: 1 and: 16rFFFFFFFF) and: [
		(answer bitAnd: 255) = 5 and: [ self waitBusySince: (start ifNil: [ start := Time millisecondClockValue ]) ] ] ]
		whileTrue.
	(answer = 0 or: [ SQLitePrimitives isHandle: answer ]) ifTrue: [ ^ answer ].
	error := answer < 0
		         ifTrue: [ SQLiteError forStatus: answer ]
		         ifFalse: [ self errorForCode: answer sql: sql ].
	error sql: sql.
	(info at: 2) = 16rFFFFFFFF ifFalse: [ error position: (self characterPosition: (info at: 2) in: text) ].
	^ aBlock cull: error
]

{ #category : 'statements' }
SQLiteConnection >> prepare: sql [
	"A new SQLiteStatement of the single statement sql, which the caller releases (or its finalizer does)"

	^ self critical: [
		  self checkTransaction.
		  self newStatement: sql ]
]

{ #category : 'statements' }
SQLiteConnection >> prepare: sql do: aBlock [
	"Evaluate aBlock with a new statement of sql, released at the end"

	| statement |
	statement := self prepare: sql.
	^ [ aBlock value: statement ] ensure: [ statement release ]
]

{ #category : 'private' }
SQLiteConnection >> primAutocommit [
	"Inside critical: whether SQLite is in autocommit (no transaction is open)"

	| answer |
	handle ifNil: [ ^ true ].
	answer := SQLitePrimitives primConnectionInfo: handle.
	answer sqliteFailed ifTrue: [ ^ true ].
	^ answer at: 4
]

{ #category : 'private' }
SQLiteConnection >> primDbConfig: anIndex value: anInteger [
	| answer |
	answer := SQLitePrimitives primDbConfig: handle option: anIndex value: anInteger.
	answer sqliteFailed ifTrue: [ ^ answer signal ].
	^ answer
]

{ #category : 'private' }
SQLiteConnection >> primSetLimit: anIndex value: anInteger [
	| answer |
	answer := SQLitePrimitives primSetLimit: handle index: anIndex value: anInteger.
	answer sqliteFailed ifTrue: [ ^ answer signal ].
	^ answer
]

{ #category : 'printing' }
SQLiteConnection >> printOn: aStream [
	super printOn: aStream.
	aStream
		nextPut: $(;
		print: path;
		nextPutAll: (self isOpen
				 ifTrue: [ '' ]
				 ifFalse: [ ' closed' ]);
		nextPut: $)
]

{ #category : 'querying' }
SQLiteConnection >> query: sql [
	"A SQLiteCursor on the rows of the single statement sql"

	^ self query: sql with: #(  )
]

{ #category : 'querying' }
SQLiteConnection >> query: sql do: aBlock [
	"Evaluate aBlock with each row of sql"

	^ (self query: sql) do: aBlock
]

{ #category : 'querying' }
SQLiteConnection >> query: sql with: values [
	"A SQLiteCursor on the rows of the single statement sql with the parameters values; its statement goes back to the cache when it ends or is closed"

	^ self critical: [
		  | statement |
		  self checkUsable.
		  self checkTransaction.
		  statement := cache checkOut: sql.
		  [
		  statement bindValues: values.
		  statement newCursorReturningTo: cache ] ifCurtailed: [ cache checkIn: statement ] ]
]

{ #category : 'querying' }
SQLiteConnection >> query: sql with: values collect: aBlock [
	"The values of aBlock for each row of sql, as an Array (no Array of the rows is made)"

	^ (self query: sql with: values) collect: aBlock
]

{ #category : 'querying' }
SQLiteConnection >> query: sql with: values do: aBlock [
	^ (self query: sql with: values) do: aBlock
]

{ #category : 'private' }
SQLiteConnection >> readOnlyCopyOf: sql [
	| copy |
	copy := sql copy.
	copy beReadOnlyObject.
	^ copy
]

{ #category : 'children' }
SQLiteConnection >> removeChild: anObject [
	children remove: anObject ifAbsent: [ nil ]
]

{ #category : 'lifecycle' }
SQLiteConnection >> reopen [
	"Open me again from my path and options (after a restart of the image, or to start afresh), and apply my limits and switches again; my old statements stay closed, and my statement cache is emptied.  A connection of SQLite fromBytes: cannot be reopened once closed: its file was deleted"

	self critical: [
		temporaryDeleted == true ifTrue: [
			^ SQLiteClosed new
				  reason: #closed;
				  signal: 'the temporary file of SQLite fromBytes: was deleted when the connection was closed: it cannot be reopened' ].
		callbacks ifNotNil: [ :blocks | blocks checkNotRunning: 'reopen the connection' ].
		self isOpen
			ifTrue: [ self closeHandle ]
			ifFalse: [ self markClosed: #restart ].
		cache forget.
		handle := nil.
		self open ]
]

{ #category : 'private' }
SQLiteConnection >> rollbackQuietly [
	"Inside critical: roll back when a transaction is still open; errors are ignored (the original error matters).  It runs while a transaction: block unwinds, possibly in the process that terminates the block's process: so it does not take the Mutex again"

	[ self primAutocommit ifFalse: [ self runControl: 'ROLLBACK' ] ]
		on: SQLiteError
		do: [ :error | error return: nil ]
]

{ #category : 'querying' }
SQLiteConnection >> rowsOf: sql [
	"An Array of the rows of sql"

	^ self rowsOf: sql with: #(  )
]

{ #category : 'querying' }
SQLiteConnection >> rowsOf: sql with: values [
	^ (self query: sql with: values) upToEnd
]

{ #category : 'private' }
SQLiteConnection >> runControl: sql [
	"Inside critical: run a statement of transaction control (BEGIN, COMMIT, SAVEPOINT...), from the cache"

	| statement |
	self checkUsable.
	statement := cache checkOut: sql.
	[ statement runToEnd ] ensure: [ cache checkIn: statement ]
]

{ #category : 'private' }
SQLiteConnection >> savepoint: aBlock [
	"Inside critical, inside a transaction: aBlock in a SAVEPOINT, released at the end, rolled back to on an error or a non-local return"

	| depth name result |
	depth := transactionDepth + 1.
	name := 'sqlite_st_' , depth printString.
	self runControl: 'SAVEPOINT ' , name.
	transactionDepth := depth.
	[
	result := [ aBlock cull: self ] ifCurtailed: [
		          lostTransaction ifNil: [
			          [
			          self runControl: 'ROLLBACK TO ' , name.
			          self runControl: 'RELEASE ' , name ]
				          on: SQLiteError
				          do: [ :error | error return: nil ] ] ].
	lostTransaction ifNil: [ self runControl: 'RELEASE ' , name ] ] ensure: [ transactionDepth := depth - 1 ].
	^ result
]

{ #category : 'private' }
SQLiteConnection >> setPath: aPath options: anArray limits: aLimits [
	| unknown |
	unknown := anArray reject: [ :each | self class optionFlags includes: each ].
	unknown ifNotEmpty: [ ^ SQLiteArgumentError signal: 'unknown options ' , unknown printString value: anArray ].
	options := anArray asArray.
	path := aPath.
	limits := aLimits copy
]

{ #category : 'private' }
SQLiteConnection >> setAttachedLimit: anInteger [
	"Inside critical: set the #attached limit under the grant of allowAttach: (the plugin's switch #allowAttach), and remember it for reopen; answer the previous value"

	| grant previous |
	self checkUsable.
	grant := self primDbConfig: (SQLitePrimitives dbConfigNames indexOf: #allowAttach) - 1 value: -1.
	anInteger > grant ifTrue: [
		^ SQLiteArgumentError signal: 'the attached limit is at most what allowAttach: granted (' , grant printString , ')' value: anInteger ].
	previous := self primSetLimit: (self limitIndexOf: #attached) value: anInteger.
	settings at: #attached put: {
			#limit.
			self limitIndexOf: #attached.
			anInteger }.
	^ previous
]

{ #category : 'private' }
SQLiteConnection >> signal: anError [
	"Signal anError of a call that ran SQL, noting a transaction SQLite rolled back"

	self noteError: anError.
	^ anError signal
]

{ #category : 'statements' }
SQLiteConnection >> statementCache [
	^ cache
]

{ #category : 'statements' }
SQLiteConnection >> statementCacheSize: anInteger [
	"Keep at most anInteger prepared statements for the one-shot forms (0: none)"

	self critical: [ cache capacity: anInteger ]
]

{ #category : 'schema' }
SQLiteConnection >> tableNames [
	"The names of the tables of the main schema (not SQLite's own), sorted"

	^ (self rowsOf: 'SELECT name FROM sqlite_schema WHERE type = ''table'' AND name NOT LIKE ''sqlite\_%'' ESCAPE ''\'' ORDER BY name') collect: [ :each |
		  each first ]
]

{ #category : 'private' }
SQLiteConnection >> textOf: aStringOrByteArray [
	"A name or message of the plugin: a String, or a ByteArray of UTF-8 when it is not Latin-1"

	^ aStringOrByteArray isString
		  ifTrue: [ aStringOrByteArray ]
		  ifFalse: [ aStringOrByteArray utf8Decoded ]
]

{ #category : 'limits' }
SQLiteConnection >> timeSlice: aDurationOrInteger [
	"End a batch between two rows after this time (nil: the plugin's default; 0: never)"

	limits timeSlice: aDurationOrInteger
]

{ #category : 'limits' }
SQLiteConnection >> timeSlice [
	"The time slice of a batch in milliseconds (nil: the plugin's default; 0: none)"

	^ limits timeSlice
]

{ #category : 'limits' }
SQLiteConnection >> timeout [
	"The time one execution of a statement may spend in SQLite, in milliseconds, or nil (none)"

	^ limits timeout
]

{ #category : 'limits' }
SQLiteConnection >> timeout: aDurationOrNil [
	"The time one execution of a statement may spend in SQLite (nil: none, the default)"

	limits timeout: aDurationOrNil
]

{ #category : 'results' }
SQLiteConnection >> totalChanges [
	"The rows changed by every INSERT, UPDATE and DELETE since I was opened"

	^ self infoAt: 2
]

{ #category : 'transactions' }
SQLiteConnection >> transaction: aBlock [
	"Evaluate aBlock (optionally with me) in a transaction: BEGIN (deferred), COMMIT when it returns, ROLLBACK on an error or a non-local return; inside another transaction it is a SAVEPOINT.  The whole block holds my Mutex"

	^ self transaction: aBlock begin: 'BEGIN'
]

{ #category : 'private' }
SQLiteConnection >> transaction: aBlock begin: beginSql [
	^ self critical: [
		  self checkUsable.
		  self checkTransaction.
		  transactionDepth = 0
			  ifTrue: [ self transactionOf: aBlock begin: beginSql ]
			  ifFalse: [ self savepoint: aBlock ] ]
]

{ #category : 'private' }
SQLiteConnection >> transactionOf: aBlock begin: beginSql [
	"Inside critical: the outermost transaction"

	| result |
	self runControl: beginSql.
	transactionDepth := 1.
	lostTransaction := nil.
	[
	result := [ aBlock cull: self ] ifCurtailed: [ lostTransaction ifNil: [ self rollbackQuietly ] ].
	lostTransaction ifNotNil: [ :lost | ^ SQLiteTransactionLost signalFor: lost second ].
	[ self runControl: 'COMMIT' ] ifCurtailed: [ self rollbackQuietly ] ] ensure: [
		transactionDepth := 0.
		lostTransaction := nil ].
	^ result
]

{ #category : 'switches' }
SQLiteConnection >> trustedSchema: aBoolean [
	"Let the schema (views, triggers) call any function (off at open)"

	self critical: [ self config: #trustedSchema value: (aBoolean ifTrue: [ 1 ] ifFalse: [ 0 ]) ]
]

{ #category : 'private' }
SQLiteConnection >> utf8Of: sql [
	"The UTF-8 bytes of the SQL text sql (a String, or a ByteArray of UTF-8), encoded once in C"

	| bytes |
	sql class == ByteArray ifTrue: [ ^ sql ].
	sql isString ifFalse: [ ^ SQLiteArgumentError signal: 'SQL is a String' value: sql ].
	(sql includes: (Character value: 0)) ifTrue: [ ^ SQLiteArgumentError signal: 'SQL with a NUL character' value: sql ].
	bytes := SQLitePrimitives primUtf8Encode: sql.
	bytes sqliteFailed ifTrue: [ ^ bytes signal ].
	bytes = -4 ifTrue: [ ^ SQLiteArgumentError signal: 'SQL with a surrogate or a character above 16r10FFFF' value: sql ].
	^ bytes
]

{ #category : 'querying' }
SQLiteConnection >> valueOf: sql [
	"The first column of the first row of sql, or nil"

	^ self valueOf: sql with: #(  )
]

{ #category : 'querying' }
SQLiteConnection >> valueOf: sql with: values [
	"The first column of the first row of sql bound to values, or nil; its cursor starts with a small batch (my limits' firstBatchRows rows), since only one row is read"

	| cursor |
	cursor := self query: sql with: values.
	cursor startSmall.
	^ [ cursor next ifNotNil: [ :row | row first ] ] ensure: [ cursor close ]
]

{ #category : 'private' }
SQLiteConnection >> waitBusySince: startMilliseconds [
	"Wait one time slice and answer true, unless busyTimeout has passed since startMilliseconds"

	| elapsed |
	elapsed := Time millisecondClockValue - startMilliseconds.
	elapsed >= limits busyTimeout ifTrue: [ ^ false ].
	(Delay forMilliseconds: ((limits timeSliceMilliseconds max: 1) min: limits busyTimeout - elapsed)) wait.
	^ true
]

{ #category : 'private' }
SQLiteConnection >> withStatement: sql do: aBlock [
	"Evaluate aBlock with a statement of sql from the cache, inside critical, and check it in again"

	^ self critical: [
		  | statement |
		  self checkUsable.
		  self checkTransaction.
		  statement := cache checkOut: sql.
		  [ aBlock value: statement ] ensure: [ cache checkIn: statement ] ]
]

{ #category : 'sessions' }
SQLiteConnection >> apply: aChangeset [
	"Apply aChangeset (a SQLiteChangeset, or the ByteArray of one) to my database, aborting at the first conflict (SQLiteConflictPolicy default): nothing is applied then.  Answer the conflicts seen"

	^ self apply: aChangeset policy: SQLiteConflictPolicy default
]

{ #category : 'sessions' }
SQLiteConnection >> apply: aChangeset policy: aPolicy [
	"Apply aChangeset (a SQLiteChangeset, or the ByteArray of one) with the conflict policy aPolicy, in C: no Smalltalk runs inside the apply (with blocks of the image, the group Callbacks: an authorizer answers deny there, SQLiteAuth, a table whose key uses a collation of the image is not applied, SQLiteError 'query aborted', and a progress block does not run), and my timeout bounds it (a cut apply leaves nothing; inside a transaction, a cut that lands in one of its writes rolls the whole transaction back, as for any cut write: see the transactionRolledBack of the error).  aPolicy logs the conflicts (its log).  Answer the number of conflicts seen; a policy that aborts signals a SQLiteError with the code 4 (ABORT), and nothing is applied"

	| bytes |
	bytes := (aChangeset isKindOf: SQLiteChangeset)
		         ifTrue: [ aChangeset bytes ]
		         ifFalse: [ aChangeset ].
	bytes class == ByteArray ifFalse: [ ^ SQLiteArgumentError signal: 'a changeset is a SQLiteChangeset or a ByteArray' value: aChangeset ].
	(aPolicy isKindOf: SQLiteConflictPolicy) ifFalse: [ ^ SQLiteArgumentError signal: 'a conflict policy is a SQLiteConflictPolicy' value: aPolicy ].
	^ self critical: [
		  | answer header start error |
		  self checkUsable.
		  self checkTransaction.
		  [
		  | log words |
		  log := Array new: aPolicy logSize.
		  header := WordArray new: 6.
		  words := WordArray new: 8.
		  limits timeout ifNotNil: [ :ms | words at: 3 put: ms ].
		  answer := SQLitePrimitives
			            primChangesetApply: handle
			            changeset: bytes
			            tables: aPolicy tableNames
			            policy: aPolicy policyBytes
			            flags: aPolicy flagsWord
			            limits: words
			            log: log
			            header: header.
		  answer sqliteFailed ifTrue: [ ^ answer signal ].
		  aPolicy noteLog: log header: header.
		  (answer > 0 and: [ (answer bitAnd: 255) = 5 and: [ (header at: 5) = 1 or: [ answer ~= 517 and: [ self holdsTransactionLock not ] ] ] ]) and: [
			  self waitBusySince: (start ifNil: [ start := Time millisecondClockValue ]) ] ] whileTrue.
		  answer = 0 ifTrue: [ ^ header at: 1 ].
		  error := answer = -1
			           ifTrue: [
				           SQLiteTimeout new
					           setCode: -1 extendedCode: -1;
					           elapsed: (Duration milliSeconds: (header at: 3) // 1000);
					           yourself ]
			           ifFalse: [ self errorOutsideOperations: (self errorOfAnswer: answer) ].
		  ((error isKindOf: SQLiteBusy) and: [ (header at: 5) = 0 and: [ answer = 517 or: [ self holdsTransactionLock ] ] ]) ifTrue: [
			  error mustRollback: true ].
		  error transactionRolledBack: ((header at: 5) = 0 and: [ (header at: 6) = 1 ]).
		  self signal: error ]
]

{ #category : 'images' }
SQLiteConnection >> backupTo: aConnection [
	"Copy my main database into the main database of aConnection (replacing it), holding both connections for the whole copy; answer aConnection"

	^ self backupTo: aConnection schema: 'main' from: 'main' progress: nil
]

{ #category : 'images' }
SQLiteConnection >> backupTo: aConnection progress: aBlock [
	"backupTo: aConnection, evaluating aBlock with the pages remaining and the page count after each step of 100 pages"

	^ self backupTo: aConnection schema: 'main' from: 'main' progress: aBlock
]

{ #category : 'images' }
SQLiteConnection >> backupTo: aConnection schema: destinationSchema from: sourceSchema [
	"Copy my schema sourceSchema into the schema destinationSchema of aConnection; answer aConnection"

	^ self backupTo: aConnection schema: destinationSchema from: sourceSchema progress: nil
]

{ #category : 'images' }
SQLiteConnection >> backupTo: aConnection schema: destinationSchema from: sourceSchema progress: aBlockOrNil [
	"Copy my schema sourceSchema into the schema destinationSchema of aConnection, 100 pages a step with a yield between steps; busy steps are retried until busyTimeout.  Both connections' Mutexes are held for the whole backup (taken in the order of the handles), so the other processes of the image that use either connection wait for its end instead of finding the destination refused.  aBlockOrNil gets the pages remaining and the page count after each step.  Answer aConnection"

	^ self with: aConnection critical: [
		  | backup |
		  backup := SQLiteBackup from: self schema: sourceSchema to: aConnection schema: destinationSchema.
		  [
		  [ backup basicStep: 100 ] whileFalse: [
			  aBlockOrNil ifNotNil: [ aBlockOrNil value: backup remaining value: backup pageCount ].
			  Processor yield ].
		  aBlockOrNil ifNotNil: [ aBlockOrNil value: backup remaining value: backup pageCount ] ] ensure: [ backup finish ].
		  aConnection ]
]

{ #category : 'blobs' }
SQLiteConnection >> blobOn: aTable column: aColumn row: rowid [
	"A read-only SQLiteBlob on the value of the column aColumn of the row rowid of the table aTable (of main)"

	^ self blobOn: aTable column: aColumn row: rowid writable: false
]

{ #category : 'blobs' }
SQLiteConnection >> blobOn: aTable column: aColumn row: rowid do: aBlock [
	"Evaluate aBlock with a read-only SQLiteBlob, closed at the end"

	^ self blobOn: aTable column: aColumn row: rowid writable: false do: aBlock
]

{ #category : 'blobs' }
SQLiteConnection >> blobOn: aTable column: aColumn row: rowid writable: aBoolean [
	"A SQLiteBlob on the value of the column aColumn of the row rowid of the table aTable (of main), for reading and writing when aBoolean is true; the caller closes it (or its finalizer does)"

	^ self critical: [
		  self checkUsable.
		  self checkTransaction.
		  SQLiteBlob
			  connection: self
			  schema: 'main'
			  table: aTable
			  column: aColumn
			  row: rowid
			  writable: aBoolean ]
]

{ #category : 'blobs' }
SQLiteConnection >> blobOn: aTable column: aColumn row: rowid writable: aBoolean do: aBlock [
	"Evaluate aBlock with a SQLiteBlob, closed at the end"

	| blob |
	blob := self blobOn: aTable column: aColumn row: rowid writable: aBoolean.
	^ [ aBlock value: blob ] ensure: [ blob close ]
]

{ #category : 'private' }
SQLiteConnection >> deleteOnClose: aFileReference [
	"Delete the database file aFileReference (and its journal) when I am closed (SQLite fromBytes:)"

	temporaryFile := aFileReference
]

{ #category : 'private' }
SQLiteConnection >> deleteTemporaryFile [
	"Delete the file that SQLite fromBytes: made for me, with its journal, WAL and shared-memory files"

	| file |
	file := temporaryFile ifNil: [ ^ self ].
	temporaryFile := nil.
	temporaryDeleted := true.
	SQLite deleteDatabaseFile: file
]

{ #category : 'images' }
SQLiteConnection >> deserialize: aByteArray [
	"Replace my main database by a copy of the database image aByteArray, in memory (in SQLite's heap, so at most about 30 MiB on WebAssembly); my file is no longer used"

	^ self deserialize: aByteArray readOnly: false
]

{ #category : 'images' }
SQLiteConnection >> deserialize: aByteArray readOnly: aBoolean [
	"Replace my main database by a copy of the database image aByteArray in memory, read-only when aBoolean is true.  A corrupt image is taken: its first query signals SQLiteCorrupt"

	aByteArray class == ByteArray ifFalse: [ ^ SQLiteArgumentError signal: 'a database image is a ByteArray' value: aByteArray ].
	(aBoolean == true or: [ aBoolean == false ]) ifFalse: [ ^ SQLiteArgumentError signal: 'readOnly: takes a Boolean' value: aBoolean ].
	^ self critical: [
		  | answer |
		  self checkUsable.
		  self checkTransaction.
		  answer := SQLitePrimitives primDeserialize: handle schema: 'main' from: aByteArray readOnly: aBoolean.
		  answer sqliteFailed ifTrue: [ ^ answer signal ].
		  answer = 0 ifFalse: [ ^ self signal: (self errorOfAnswer: answer) ].
		  self ]
]

{ #category : 'private' }
SQLiteConnection >> errorOutsideOperations: anError [
	"anError of a call that runs SQLite without the callback kit (a session's attach and changeset, an apply), whose queries cannot ask the image: with my authorizer of the image (the group Callbacks), SQLite's SQLiteAuth means that it could not be asked, which its text says; with my collations of the image, SQLite's 'query aborted' (4) means that a collation could not be asked: the plugin stopped the call and undid it, which its text says too"

	callbacks ifNil: [ ^ anError ].
	((anError isKindOf: SQLiteAuth) and: [ callbacks hasAuthorizer ]) ifTrue: [
		anError messageText: anError messageText asString
			, ' (the authorizer of the image cannot be asked inside a session''s attach or changeset or a changeset apply, which run without the callback kit: SQLite takes it as a denial; remove the authorizer around the call)' ].
	((anError isKindOf: SQLiteError) and: [ anError code = 4 and: [ callbacks hasCollations ] ]) ifTrue: [
		anError messageText: anError messageText asString
			, ' (a collation of the image cannot be asked inside a session''s changeset or a changeset apply, which run without the callback kit: the call was stopped and nothing of it was kept; an enclosing transaction may still commit)' ].
	^ anError
]

{ #category : 'private' }
SQLiteConnection >> errorOfAnswer: anInteger [
	"Inside critical: the error of an answer of the plugin that is not a success: a status (negative) or SQLite's code, with my message"

	^ anInteger < 0
		  ifTrue: [ SQLiteError forStatus: anInteger ]
		  ifFalse: [ self errorForCode: anInteger sql: nil ]
]

{ #category : 'images' }
SQLiteConnection >> exportBytes [
	"A ByteArray of my main database, made by a backup into a temporary file that is read and deleted: the export that scales on WebAssembly (serialize needs SQLite's heap twice there)"

	| file copy |
	SQLitePrimitives ensureAvailable.
	self checkUsable.
	file := SQLite temporaryDatabaseFile.
	^ [
	  copy := SQLiteConnection open: file options: #(  ) limits: limits.
	  [ self backupTo: copy ] ensure: [ copy close ].
	  file binaryReadStreamDo: [ :stream | stream upToEnd ] ] ensure: [ SQLite deleteDatabaseFile: file ]
]

{ #category : 'images' }
SQLiteConnection >> newBackupTo: aConnection [
	"A SQLiteBackup of my main database into the main database of aConnection, which the caller steps (step:) and finishes.  Until it is finished, the plugin refuses every statement on aConnection (SQLiteMisuse, status -7)"

	^ self newBackupTo: aConnection schema: 'main' from: 'main'
]

{ #category : 'images' }
SQLiteConnection >> newBackupTo: aConnection do: aBlock [
	"Evaluate aBlock with newBackupTo: aConnection, finished at the end"

	| backup |
	backup := self newBackupTo: aConnection.
	^ [ aBlock value: backup ] ensure: [ backup finish ]
]

{ #category : 'images' }
SQLiteConnection >> newBackupTo: aConnection schema: destinationSchema from: sourceSchema [
	"A SQLiteBackup of my schema sourceSchema into the schema destinationSchema of aConnection"

	^ self with: aConnection critical: [ SQLiteBackup from: self schema: sourceSchema to: aConnection schema: destinationSchema ]
]

{ #category : 'sessions' }
SQLiteConnection >> newSession [
	"A SQLiteSession recording the changes of the tables of main that it is attached to"

	^ self newSessionOn: 'main'
]

{ #category : 'sessions' }
SQLiteConnection >> newSessionDo: aBlock [
	"Evaluate aBlock with a new SQLiteSession on main, closed at the end"

	| session |
	session := self newSession.
	^ [ aBlock value: session ] ensure: [ session close ]
]

{ #category : 'sessions' }
SQLiteConnection >> newSessionOn: aSchema [
	"A SQLiteSession recording the changes of the tables of the schema aSchema that it is attached to; the caller closes it (or its finalizer does)"

	^ self critical: [
		  self checkUsable.
		  self checkTransaction.
		  SQLiteSession connection: self schema: aSchema ]
]

{ #category : 'images' }
SQLiteConnection >> serialize [
	"A ByteArray with the database image of main (the bytes its file would hold)"

	^ self serialize: 'main'
]

{ #category : 'images' }
SQLiteConnection >> serialize: aSchema [
	"A ByteArray with the database image of the schema aSchema ('main', 'temp' or an attached one).  On WebAssembly the copy needs SQLite's heap twice: exportBytes scales"

	aSchema isString ifFalse: [ ^ SQLiteArgumentError signal: 'a schema name is a String' value: aSchema ].
	^ self critical: [
		  | answer |
		  self checkUsable.
		  self checkTransaction.
		  answer := SQLitePrimitives primSerialize: handle schema: aSchema.
		  answer sqliteFailed ifTrue: [ ^ answer signal ].
		  answer class == ByteArray ifFalse: [ ^ self signal: (self errorOfAnswer: answer) ].
		  answer ]
]

{ #category : 'sessions' }
SQLiteConnection >> trackChangesDuring: aBlock [
	"Evaluate aBlock with a session attached to every table of main; answer the SQLiteChangeset of what it changed"

	^ self newSessionDo: [ :session |
		  session attachAll.
		  aBlock cull: self.
		  session changeset ]
]

{ #category : 'private' }
SQLiteConnection >> with: aConnection critical: aBlock [
	"Evaluate aBlock holding my Mutex and the one of aConnection (a distinct open connection), taken in the order of our handles, so that two processes taking the same two never deadlock"

	| first second |
	SQLitePrimitives ensureAvailable.
	(aConnection isKindOf: SQLiteConnection) ifFalse: [ ^ SQLiteArgumentError signal: 'not a SQLiteConnection' value: aConnection ].
	aConnection == self ifTrue: [ ^ SQLiteArgumentError signal: 'a backup needs two connections' value: aConnection ].
	self checkUsable.
	aConnection checkUsable.
	handle < aConnection handle
		ifTrue: [
			first := self.
			second := aConnection ]
		ifFalse: [
			first := aConnection.
			second := self ].
	^ first critical: [
		  second critical: [
			  self checkUsable.
			  aConnection checkUsable.
			  self checkTransaction.
			  aConnection checkTransaction.
			  aBlock value ] ]
]

{ #category : 'private' }
SQLiteConnection >> holdsTransactionLock [
	"Inside critical, after a busy answer inside a transaction: whether my transaction holds a lock (sqlite3_txn_state READ or WRITE: it has read or written).  SQLite gives back a lock that a busy statement failed to complete (unlockBtreeIfUnused), so for a statement on one schema NONE here is the state before the call: the transaction holds nothing another connection waits for, and a retry can succeed.  Two first statements hold a lock here although the state was NONE before the call, and are not retried: a statement that locked one schema and then was busy on another (an attached database), and a changeset apply busy on its write (it read the tables first; in DELETE mode a retry would deadlock with the other connection's COMMIT, which waits for that read lock).  When the state cannot be read, true"

	| answer |
	answer := SQLitePrimitives primConnectionInfo: handle.
	answer sqliteFailed ifTrue: [ ^ true ].
	^ (answer at: 5) ~= 0
]

{ #category : 'private' }
SQLiteConnection >> infoAt: anIndex [
	"The slot anIndex of primConnectionInfo: (see info), without building the Dictionary of info"

	^ self critical: [
		  | answer |
		  self checkUsable.
		  answer := SQLitePrimitives primConnectionInfo: handle.
		  answer sqliteFailed ifTrue: [ ^ answer signal ].
		  answer at: anIndex ]
]
