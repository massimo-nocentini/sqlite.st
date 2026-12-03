"
I am a connection to an SQLite database: a file, or memory (`SQLite open:`, `SQLite memory`, `SQLite openUntrusted:`). My statements run on the VM thread, in batches of rows: the image runs between the calls of the plugin, and the `timeout` of my `limits` (none by default) cuts a statement inside SQLite.

- running: `execute:` (a script: every statement run to its end, rows discarded; answers the changes of the last), `execute:with:` (one statement with its parameters, an Array or a Dictionary of names), `execute:withAll:` (one statement for each collection of parameters, in one transaction; answers the total changes), `insert:with:` (answers the rowid of the row inserted);
- querying: `query:` and `query:with:` (a `SQLiteCursor`), `query:do:`, `query:with:do:`, `query:with:collect:`, `rowsOf:`, `rowsOf:with:` (an Array of `SQLiteRow`), `valueOf:`, `valueOf:with:` (the first column of the first row, or nil); every block form closes its cursor;
- statements: `prepare:` (a `SQLiteStatement` that the caller releases), `prepare:do:`; the one-shot forms take their statements from my `statementCache` (32 by default, `statementCacheSize:`);
- results: `lastInsertRowId`, `changes`, `totalChanges`, `isInTransaction`, `info`;
- transactions: `transaction:` (BEGIN, COMMIT at the end, ROLLBACK on an error or a non-local return; nested ones are savepoints), `immediateTransaction:` (BEGIN IMMEDIATE: the form for a read-modify-write, since two deferred transactions that both read and then write deadlock), `exclusiveTransaction:`;
- limits: `limits`, `limits:`, `limitAt:`, `limitAt:put:`, `timeout:`, `timeSlice:`, `busyTimeout`, `busyTimeout:`; switches: `foreignKeys:`, `allowAttach:`, `defensive:`, `trustedSchema:`, `floatDigits:`; values: `bindConverter:forClass:`;
- schema: `tableNames`, `columnNamesOf:`;
- lifecycle: `close`, `isOpen`, `reopen`, `critical:`.

Every value is bound by its class: nil, Booleans (1 and 0), Integers (64 bits), Floats (not NaN), Strings and Symbols (UTF-8 TEXT), ByteArrays (BLOB), `SQLiteUtf8` (TEXT), Dates, Times and DateAndTimes (ISO-8601 text, `SQLiteValues`), and objects of a class I have a converter for; anything else signals `SQLiteArgumentError` before the statement runs.

## Hardening

The plugin opens every connection with SQLite's defensive mode on, untrusted schemas off, ATTACH and `VACUUM INTO` off (`allowAttach:` opts in), a C authorizer that denies the pragmas `hard_heap_limit`, `soft_heap_limit`, `mmap_size` and `writable_schema`, and limits clamped to its caps.

## Processes

A transaction belongs to the connection, not to a process. Every batch, every call whose answer is read afterwards, `close`, `reopen` and the whole of a `transaction:` block run in `critical:`, my Mutex, which a cursor holds for one batch at a time. A process waits at most `busyTimeout` for it, then `SQLiteBusy` (`reason` `#inUse`) is signalled: a process stopped in a debugger inside `transaction:` holds it until the debugger is closed.

## Busy

The plugin never sleeps inside SQLite. A statement that finds the database locked by another connection is retried after a time slice, the other processes running meanwhile, until `busyTimeout`; only when a retry can succeed (`SQLiteBusy`).

## Lost transactions

When SQLite rolls back the transaction of a `transaction:` block by itself (a timeout of a write, a single-row write that ran out of memory or disk), the error says so (`transactionRolledBack`), the block's later statements signal `SQLiteTransactionLost` instead of running in autocommit, and `transaction:` neither commits nor rolls back.

## Image restart

A connection does not survive a restart of the image (its transaction, temporary tables, memory database and pragmas are gone): after one every use signals `SQLiteClosed` (`#restart`); `reopen` opens it again from its path and options and applies its limits and switches again. Quitting the image closes every connection.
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
		'closeReason'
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
	"Allow ATTACH and VACUUM INTO of up to anInteger databases (at most 10), and the creation and writing of attached files; 0 restores the hardening"

	| on |
	(anInteger isInteger and: [ anInteger between: 0 and: 10 ]) ifFalse: [
		^ SQLiteArgumentError signal: 'allowAttach: takes 0 to 10' value: anInteger ].
	on := anInteger > 0
		      ifTrue: [ 1 ]
		      ifFalse: [ 0 ].
	self critical: [
		self limitIndex: 7 put: anInteger.
		self config: #attachCreate value: on.
		self config: #attachWrite value: on ]
]

{ #category : 'private' }
SQLiteConnection >> applySettings [
	"Apply my limits' SQL limits, then the settings made since open (inside critical:)"

	limits sqlLimits doWithIndex: [ :value :i | value ifNotNil: [ self primSetLimit: i - 1 value: value ] ].
	settings keysAndValuesDo: [ :key :setting |
		setting first = #limit
			ifTrue: [ self primSetLimit: setting second value: setting third ]
			ifFalse: [ self primDbConfig: setting second value: setting third ] ]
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

	^ self info at: #changes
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

{ #category : 'lifecycle' }
SQLiteConnection >> close [
	"Close me now, with my statements (and every other child) in the plugin; closing twice does nothing"

	handle ifNil: [ ^ self ].
	self critical: [ self closeHandle ].
	SQLiteRegistry remove: self
]

{ #category : 'private' }
SQLiteConnection >> closeHandle [
	"Inside critical: release my handle in the plugin (when it belongs to this session) and mark me and my children closed"

	| h |
	h := handle ifNil: [ ^ self ].
	cache forget.
	children asArray do: [ :each | each ifNotNil: [ each markClosed: #closed ] ].
	children := WeakSet new.
	FinalizationRegistry default remove: self ifAbsent: [ nil ].
	handle := nil.
	closeReason := #closed.
	(session == SQLitePrimitives session and: [ SQLitePrimitives isAvailable ]) ifTrue: [ SQLitePrimitives primRelease: h ]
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
					  statement := SQLiteStatement connection: self handle: answer sql: sql info: info register: false.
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

	^ (self info at: #autocommit) not
]

{ #category : 'testing' }
SQLiteConnection >> isOpen [
	^ handle notNil and: [ session == SQLitePrimitives session ]
]

{ #category : 'results' }
SQLiteConnection >> lastInsertRowId [
	"The rowid of the last row inserted by this connection"

	^ self info at: #lastInsertRowId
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
	"Set the SQL limit aSymbol (the plugin clamps it to its cap); answer the previous value"

	(anInteger isInteger and: [ anInteger >= 0 ]) ifFalse: [ ^ SQLiteArgumentError signal: 'a limit is an Integer of at least 0' value: anInteger ].
	^ self critical: [ self limitIndex: (self limitIndexOf: aSymbol) put: anInteger ]
]

{ #category : 'private' }
SQLiteConnection >> limitIndex: anIndex put: anInteger [
	"Inside critical: set the limit of the 0-based index and remember it for reopen"

	self checkUsable.
	settings at: (SQLitePrimitives limitNames at: anIndex + 1) put: {
			#limit.
			anIndex.
			anInteger }.
	^ self primSetLimit: anIndex value: (anInteger min: SmallInteger maxVal)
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
	"Take a copy of anSQLiteLimits and apply its SQL limits"

	self critical: [
		limits := anSQLiteLimits copy.
		handle ifNotNil: [
			self checkUsable.
			limits sqlLimits doWithIndex: [ :value :i | value ifNotNil: [ self primSetLimit: i - 1 value: value ] ] ] ]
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
		(self prepare: rest from: 0 info: (WordArray new: 8) sql: rest ifError: [ -1 ]) in: [ :more |
			more = 0 ifFalse: [
				(SQLitePrimitives isHandle: more) ifTrue: [ SQLitePrimitives primRelease: more ].
				SQLitePrimitives primRelease: answer.
				^ SQLiteArgumentError signal: 'more than one statement in ' , sql printString value: sql ] ] ].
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
	"The path the plugin opens: ':memory:', '' and file: URIs as they are; a FileReference or another String as an absolute path (on Windows with the \\?\ prefix)"

	| name |
	(path isString and: [ path = ':memory:' or: [ path isEmpty or: [ path beginsWith: 'file:' ] ] ]) ifTrue: [ ^ path ].
	name := (path isString or: [ path isKindOf: FileReference ])
		        ifTrue: [ path asFileReference fullName ]
		        ifFalse: [ ^ SQLiteArgumentError signal: 'a path is a String or a FileReference' value: path ].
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
	"Inside critical: a statement handle of text from offset, or 0 (no statement); retried while busy; the error of any other answer is passed to aBlock"

	| answer start error |
	[
	answer := SQLitePrimitives
		          primPrepare: handle
		          sql: text
		          from: offset
		          flags: 0
		          timeout: (limits timeout ifNil: [ 0 ])
		          info: info.
	answer sqliteFailed ifTrue: [ ^ answer signal ].
	(answer between: 1 and: 16rFFFFFFFF) and: [
		((answer bitAnd: 255) = 5 or: [ (answer bitAnd: 255) = 6 ]) and: [ self waitBusySince: (start ifNil: [ start := Time millisecondClockValue ]) ] ] ]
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
	"Open me again from my path and options (after a restart of the image, or to start afresh), and apply my limits and switches again; my old statements stay closed"

	self critical: [
		self isOpen ifTrue: [ self closeHandle ].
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
SQLiteConnection >> timeout: aDurationOrNil [
	"The time one execution of a statement may spend in SQLite (nil: none, the default)"

	limits timeout: aDurationOrNil
]

{ #category : 'results' }
SQLiteConnection >> totalChanges [
	"The rows changed by every INSERT, UPDATE and DELETE since I was opened"

	^ self info at: #totalChanges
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
	| cursor |
	cursor := self query: sql with: values.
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
