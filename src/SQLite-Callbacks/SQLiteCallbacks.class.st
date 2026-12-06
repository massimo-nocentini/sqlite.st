"
I hold the blocks of the image that SQLite runs on one `SQLiteConnection` (its `callbacks`, made at its first registration: `createFunction:arguments:do:` and the others of the group `Callbacks`), and I run its statements through the callback kit (vm-plugins-primitives.st, group `Callbacks`; pharo-vm `docs/CallbackKit.md` and `docs/SQLite.md`).

- `registry`: a `CallbackKitRegistry` of the blocks; the plugin keeps only their indices (tags);
- what was registered, so that a `reopen` registers it again (`registerAgain`): the functions by name and arity, the collations by name (the names in lower case for ASCII letters only, as SQLite compares them: `keyOf:`), the authorizer and the progress block;
- `running`: the operations of the kit that run now on my connection, innermost last, each with the statement it steps (nil for a prepare).

Once a connection has blocks, each prepare and each batch of a statement is one operation of the kit (`prepare:from:timeout:info:`, `step:into:max:limits:header:`): SQLite runs on a C stack of its own, and when it calls a block the primitive answers the operation, `CallbackKitOperation>>#run:` evaluates the block in the calling process, and sends the primitive again with its answer. My connection's `critical:` is held for the whole of it (the statement's batch, or its prepare), so that another process waits for it (`busyTimeout`, then `SQLiteBusy` `#inUse`) while the block of the owner may run statements on the same connection (its Mutex is re-entrant): the statements nest, and so does the plugin's deadline state.

The Restart of `CallbackKitOperation>>#run:` in the debugger (or of a frame below it) closes the batch's operation and sends the batch again: this runs the statement afresh only in the first batch of a cursor; in a later one the close reset the statement under its cursor, so the batch signals `SQLiteMisuse` ('the statement was reset under its cursor') and no row is delivered twice. The Restart of `answerPendingRequest` evaluates the block again for the same request, in any batch.

A session's `attach:` and `changeset` and an `apply:` run without the kit (no operation: SQLite's queries inside them cannot ask the image): the authorizer answers deny there (`SQLiteAuth`, explained by `SQLiteConnection>>#errorOutsideOperations:`), a function of the image fails, a collation of the image stops the call ('query aborted', explained the same way: a changeset is not given, an apply is rolled back to its savepoint and leaves no transaction open, and neither keeps an enclosing transaction from committing; an apply with `SQLiteConflictPolicy>>#noSavepoint:` true leaves its writes, so that transaction then rolls back at its COMMIT), the progress block does not run. Remove the authorizer around such a call. `attach:` itself reads nothing of the table (the session reads its schema at the table's first change, inside that statement's operation), so it works under the authorizer.

The accumulators of the aggregates live with the execution of the statement that steps them (`SQLiteStatement>>#callbackAccumulators`, keyed by the group id the plugin keeps in `sqlite3_aggregate_context`): a group's steps span several batches (each batch is an operation), and the accumulators go at the end of the execution, at a reset and at a release.
"
Class {
	#name : 'SQLiteCallbacks',
	#superclass : 'Object',
	#instVars : [
		'connection',
		'registry',
		'functions',
		'collations',
		'authorizer',
		'progress',
		'running',
		'spare'
	],
	#category : 'SQLite-Callbacks',
	#package : 'SQLite-Callbacks'
}

{ #category : 'instance creation' }
SQLiteCallbacks class >> on: aConnection [

	^ self new setConnection: aConnection
]

{ #category : 'registering' }
SQLiteCallbacks >> authorizer: aBlockOrNil [
	"Inside critical: make aBlockOrNil the authorizer (nil removes it)"

	| tag answer old |
	old := authorizer.
	aBlockOrNil ifNil: [
		old ifNil: [ ^ self ].
		answer := SQLitePrimitives primSetAuthorizer: connection handle tag: 0.
		self check: answer name: nil.
		authorizer := nil.
		registry removeAt: old.
		^ self ].
	self checkAvailable.
	tag := registry add: (SQLiteAuthorizerCallback block: aBlockOrNil).
	answer := SQLitePrimitives primSetAuthorizer: connection handle tag: tag.
	self check: answer tag: tag name: nil.
	authorizer := tag.
	old ifNotNil: [ registry removeAt: old ]
]

{ #category : 'private' }
SQLiteCallbacks >> check: answer name: aName [
	"Signal the error of the answer of a registration primitive unless it is 0"

	answer = 0 ifTrue: [ ^ self ].
	answer sqliteFailed ifTrue: [
		answer ec = #'bad argument' ifTrue: [
			^ SQLiteArgumentError
				  signal: 'the plugin refused the name or the arity (its own instr, replace, trim, ltrim, rtrim and unhex of 2 or 3 arguments cannot be replaced)'
				  value: aName ].
		^ answer signal ].
	answer = -4 ifTrue: [ ^ SQLiteArgumentError signal: 'a name with a surrogate or a character above 16r10FFFF' value: aName ].
	^ connection signal: (connection errorForCode: answer sql: nil)
]

{ #category : 'private' }
SQLiteCallbacks >> check: answer tag: tag name: aName [
	"As check:name:, removing the block registered at tag when the plugin did not take it"

	answer = 0 ifTrue: [ ^ self ].
	registry removeAt: tag.
	^ self check: answer name: aName
]

{ #category : 'private' }
SQLiteCallbacks >> checkAvailable [
	"Signal CallbackKitUnavailable when the plugin cannot call back on this VM (WebAssembly, a shadow-stack host, a plugin without the kit)"

	CallbackKit checkAvailableFor: SQLitePrimitives
]

{ #category : 'checking' }
SQLiteCallbacks >> checkNotRunning: aString [
	"Signal SQLiteMisuse when a block of my connection runs (an operation is live): from that block, aString cannot be done"

	self hasRunningOperations ifTrue: [
		^ (SQLiteMisuse new setCode: 21 extendedCode: 21) signal: 'a block of the image runs inside SQLite on this connection: cannot ' , aString ]
]

{ #category : 'checking' }
SQLiteCallbacks >> checkNotStepping: aStatement [
	"Signal SQLiteMisuse when a block runs inside a batch of aStatement"

	(running anySatisfy: [ :each | each value == aStatement and: [ each key isLive ] ]) ifTrue: [
		^ (SQLiteMisuse new setCode: 21 extendedCode: 21) signal: 'a block of the image runs inside SQLite on this statement: it cannot be released from there' ]
]

{ #category : 'operations' }
SQLiteCallbacks >> closeOperations [
	"Abort every operation that runs on my connection, the innermost first (at quit: their processes, stopped in a block, will not run again): the plugin answers SQLite's callbacks with aborts until each call returns"

	running reverseDo: [ :each | each key close ]
]

{ #category : 'registering' }
SQLiteCallbacks >> collation: aName block: aBlock [
	"Inside critical: make aBlock the collation aName"

	| name key tag answer old |
	self checkAvailable.
	name := self nameOf: aName.
	key := self keyOf: name.
	tag := registry add: aBlock.
	answer := SQLitePrimitives primCreateCollation: connection handle name: name tag: tag.
	self check: answer tag: tag name: aName.
	old := collations at: key ifAbsent: [ nil ].
	collations at: key put: {
			name.
			tag }.
	old ifNotNil: [ registry removeAt: old last ]
]

{ #category : 'accessing' }
SQLiteCallbacks >> connection [

	^ connection
]

{ #category : 'operations' }
SQLiteCallbacks >> currentAccumulators [
	"The accumulators of the aggregates of the statement whose batch runs now (innermost)"

	^ self currentStatement
		  ifNil: [ spare ifNil: [ spare := Dictionary new ] ]
		  ifNotNil: [ :statement | statement callbackAccumulators ]
]

{ #category : 'operations' }
SQLiteCallbacks >> currentStatement [
	"The statement whose batch runs now (the innermost operation), or nil"

	^ running isEmpty
		  ifTrue: [ nil ]
		  ifFalse: [ running last value ]
]

{ #category : 'private' }
SQLiteCallbacks >> flagBitsOf: flagSymbols [
	"The plugin's flags of a function: bit0 #deterministic, bit1 #innocuous"

	| bits |
	bits := 0.
	flagSymbols do: [ :each |
		each = #deterministic
			ifTrue: [ bits := bits bitOr: 1 ]
			ifFalse: [
				each = #innocuous
					ifTrue: [ bits := bits bitOr: 2 ]
					ifFalse: [ ^ SQLiteArgumentError signal: 'the flags of a function are #deterministic and #innocuous' value: each ] ] ].
	^ bits
]

{ #category : 'registering' }
SQLiteCallbacks >> function: aName arguments: anInteger flags: flagSymbols kind: kind callback: aCallback [
	"Inside critical: make aCallback the function aName of anInteger arguments, of the kind 0 scalar, 1 aggregate, 2 window"

	| name key bits tag answer old |
	self checkAvailable.
	name := self nameOf: aName.
	bits := self flagBitsOf: flagSymbols.
	key := {
		       (self keyOf: name).
		       anInteger }.
	tag := registry add: aCallback.
	answer := SQLitePrimitives
		          primCreateFunction: connection handle
		          name: name
		          arguments: anInteger
		          flags: bits
		          kind: kind
		          tag: tag.
	self check: answer tag: tag name: aName.
	old := functions at: key ifAbsent: [ nil ].
	functions at: key put: {
			name.
			anInteger.
			bits.
			kind.
			tag }.
	old ifNotNil: [ registry removeAt: old last ]
]

{ #category : 'testing' }
SQLiteCallbacks >> hasAuthorizer [

	^ authorizer notNil
]

{ #category : 'testing' }
SQLiteCallbacks >> hasCollations [

	^ collations notEmpty
]

{ #category : 'testing' }
SQLiteCallbacks >> hasOperations [
	"Whether an operation of the kit was started on my connection and has not returned (live, or not sent yet: its process holds the connection's Mutex)"

	^ running notEmpty
]

{ #category : 'testing' }
SQLiteCallbacks >> hasRunningOperations [
	"Whether an operation of the kit runs on my connection now (in this session, not closed)"

	^ running anySatisfy: [ :each | each key isLive ]
]

{ #category : 'testing' }
SQLiteCallbacks >> includesFunction: aName arguments: anInteger [

	^ functions includesKey: {
			  (self keyOf: (self nameOf: aName)).
			  anInteger }
]

{ #category : 'initialization' }
SQLiteCallbacks >> initialize [

	super initialize.
	registry := CallbackKitRegistry new.
	functions := Dictionary new.
	collations := Dictionary new.
	running := OrderedCollection new
]

{ #category : 'testing' }
SQLiteCallbacks >> isEmpty [
	"Whether no block is registered"

	^ registry size = 0
]

{ #category : 'private' }
SQLiteCallbacks >> keyOf: aName [
	"The key of a function or a collation name: SQLite compares names ignoring the case of ASCII letters only (sqlite3StrICmp), so 'É' and 'é' are two names, 'A' and 'a' one"

	^ aName collect: [ :each |
		  (each between: $A and: $Z)
			  ifTrue: [ each asLowercase ]
			  ifFalse: [ each ] ]
]

{ #category : 'private' }
SQLiteCallbacks >> nameOf: aName [
	"The name of a function or a collation as the plugin takes it (a String)"

	(aName isString and: [ aName notEmpty ]) ifFalse: [ ^ SQLiteArgumentError signal: 'a name is a non-empty String' value: aName ].
	^ aName isSymbol
		  ifTrue: [ aName asString ]
		  ifFalse: [ aName ]
]

{ #category : 'operations' }
SQLiteCallbacks >> newOperation [
	"A fresh operation of the kit for one prepare or one batch"

	^ CallbackKitOperation primitives: SQLitePrimitives registry: registry
]

{ #category : 'operations' }
SQLiteCallbacks >> prepare: text from: offset timeout: ms info: info [
	"Inside critical: primPrepare as one operation of the kit (the authorizer asks the image): a statement handle, 0 or a code as SQLitePrimitives class>>#primPrepare:sql:from:flags:timeout:info:, or a SQLiteFailure"

	| op entry |
	op := self newOperation.
	entry := running addLast: op -> nil.
	^ [
	  op run: [
		  SQLitePrimitives
			  primPrepare: connection handle
			  sql: text
			  from: offset
			  flags: 0
			  timeout: ms
			  info: info
			  op: op ] ] ensure: [
		  running remove: entry ifAbsent: [ nil ].
		  SQLiteHandleFinalizer releaseDeferred ]
]

{ #category : 'registering' }
SQLiteCallbacks >> progressEvery: milliseconds do: aBlockOrNil [
	"Inside critical: make aBlockOrNil the progress block, asked at most once per milliseconds of SQLite's time (nil removes it)"

	| tag answer old |
	old := progress.
	aBlockOrNil ifNil: [
		old ifNil: [ ^ self ].
		answer := SQLitePrimitives primSetProgress: connection handle period: 0 tag: 0.
		self check: answer name: nil.
		progress := nil.
		registry removeAt: old last.
		^ self ].
	self checkAvailable.
	tag := registry add: (SQLiteProgressCallback block: aBlockOrNil callbacks: self).
	answer := SQLitePrimitives primSetProgress: connection handle period: milliseconds tag: tag.
	self check: answer tag: tag name: nil.
	progress := {
		            milliseconds.
		            tag }.
	old ifNotNil: [ registry removeAt: old last ]
]

{ #category : 'registering' }
SQLiteCallbacks >> registerAgain [
	"Inside critical, at a (re)open of my connection: the plugin knows none of my blocks (a new handle): register them again, with their tags. The operations of before are gone. Where the plugin cannot call back (a VM without the kit's backend: WebAssembly, PHARO_CBK_BACKEND=none), signal CallbackKitUnavailable when blocks are registered: the open is abandoned and my connection stays closed, rather than open without its authorizer, its progress block or its functions (SQLiteConnection>>#open closes it when this fails)"

	running := OrderedCollection new.
	(CallbackKit isAvailableFor: SQLitePrimitives) ifFalse: [
		self isEmpty ifTrue: [ ^ self ].
		^ CallbackKitUnavailable signal: 'SQLitePrimitives: the plugin cannot call back on this VM (' , (CallbackKit describeBackendOf: SQLitePrimitives)
			  , '), so the blocks registered on this connection (its authorizer, progress block, functions or collations) cannot be registered again: it stays closed' ].
	functions do: [ :each |
		self
			check: (SQLitePrimitives
					 primCreateFunction: connection handle
					 name: (each at: 1)
					 arguments: (each at: 2)
					 flags: (each at: 3)
					 kind: (each at: 4)
					 tag: (each at: 5))
			name: (each at: 1) ].
	collations do: [ :each | self check: (SQLitePrimitives primCreateCollation: connection handle name: each first tag: each last) name: each first ].
	authorizer ifNotNil: [ :tag | self check: (SQLitePrimitives primSetAuthorizer: connection handle tag: tag) name: nil ].
	progress ifNotNil: [ :pair | self check: (SQLitePrimitives primSetProgress: connection handle period: pair first tag: pair last) name: nil ]
]

{ #category : 'accessing' }
SQLiteCallbacks >> registry [

	^ registry
]

{ #category : 'registering' }
SQLiteCallbacks >> removeCollation: aName [
	"Inside critical: remove the collation aName registered here; answer whether there was one"

	| key old answer |
	key := self keyOf: (self nameOf: aName).
	old := collations at: key ifAbsent: [ ^ false ].
	answer := SQLitePrimitives primCreateCollation: connection handle name: old first tag: 0.
	self check: answer name: aName.
	collations removeKey: key.
	registry removeAt: old last.
	^ true
]

{ #category : 'registering' }
SQLiteCallbacks >> removeFunction: aName arguments: anInteger [
	"Inside critical: remove the function aName of anInteger arguments registered here (of any kind); answer whether there was one"

	| key old answer |
	key := {
		       (self keyOf: (self nameOf: aName)).
		       anInteger }.
	old := functions at: key ifAbsent: [ ^ false ].
	answer := SQLitePrimitives
		          primCreateFunction: connection handle
		          name: old first
		          arguments: anInteger
		          flags: 0
		          kind: 0
		          tag: 0.
	self check: answer name: aName.
	functions removeKey: key.
	registry removeAt: old last.
	^ true
]

{ #category : 'converting' }
SQLiteCallbacks >> resultOf: anObject [
	"The value SQLite takes for the answer of a block: nil, an Integer, a Float, a String, a ByteArray or a Boolean (1 or 0), converted as a parameter is bound (Dates, Times and DateAndTimes as ISO text, SQLiteUtf8 as text, my connection's converters); anything else signals SQLiteArgumentError, an Integer outside 64 bits CallbackKitBadAnswer"

	| value |
	(anObject isNil or: [ anObject isInteger or: [ anObject isFloat and: [ anObject isNaN not ] ] ]) ifTrue: [ ^ anObject ].
	value := connection bindableValueOf: anObject index: nil.
	(value isKindOf: SQLiteUtf8) ifTrue: [ ^ value bytes utf8Decoded ].
	^ value
]

{ #category : 'accessing' }
SQLiteCallbacks >> runningOperations [
	"The operations that run now on my connection, innermost last"

	^ (running collect: [ :each | each key ]) asArray
]

{ #category : 'initialization' }
SQLiteCallbacks >> setConnection: aConnection [

	connection := aConnection
]

{ #category : 'operations' }
SQLiteCallbacks >> step: aStatement into: values max: maxRows limits: words header: header [
	"Inside critical: one batch of aStatement (primStep) as one operation of the kit: its answer as SQLitePrimitives class>>#primStep:into:max:limits:header:wide:, or a SQLiteFailure. When the caller unwinds out of a block (an error, terminate), the operation is closed and aStatement is reset at its next use"

	| op entry statementHandle wide |
	op := self newOperation.
	"(the handle cannot change while the operation runs: its statement cannot be released from a block)"
	statementHandle := aStatement handle.
	wide := op wideProto.
	entry := running addLast: op -> aStatement.
	^ [
	  [
	  op run: [
		  SQLitePrimitives
			  primStep: statementHandle
			  into: values
			  max: maxRows
			  limits: words
			  header: header
			  wide: wide
			  op: op ] ] ifCurtailed: [ aStatement callbackExecutionAbandoned ] ] ensure: [
		  running remove: entry ifAbsent: [ nil ].
		  SQLiteHandleFinalizer releaseDeferred ]
]
