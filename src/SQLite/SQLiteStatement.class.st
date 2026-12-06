"
I am a prepared statement of a `SQLiteConnection` (`connection prepare: sql`): reusable, owned by the one who prepared me, who `release`s me (or my finalizer does when I am collected). The one-shot forms of the connection (`execute:with:`, `query:with:`...) take statements like me from its cache.

- info: `sql` (a read-only copy), `expandedSql` (with the bound values), `columnNames`, `declaredTypes`, `parameterNames` (`'?1'`, `':name'`, `'@name'`, `'$name'`, or nil for an anonymous `?`), `parameterCount`, `isReadOnly`, `isExplain`;
- running: `bind:` (an Array of `parameterCount` values, or a Dictionary of names: `#name`, `'name'` or `':name'`), `execute` (to the end, rows discarded; answers the changes), `executeWith:`, `executeMany:` (in one transaction), `cursor`, `cursorWith:` (a `SQLiteCursor`; one at a time);
- state: `reset`, `clearBindings`, `textMode:`, `timeout:` (mine instead of my connection's);
- lifecycle: `release`.

My statement is stepped by the plugin in batches (`limits rowsPerBatch` rows, a byte cap, a time slice); the `timeout` counts the time one execution spends in SQLite, from its first fetch after a bind or reset to its end. SQLite prepares me again by itself after a schema change, possibly with other columns: the rows read after it have the new ones.

A statement with result columns that is not read-only (`INSERT ... RETURNING`) runs to its end at its first fetch, inside `immediateTransaction:` in autocommit, and its rows are served from memory: SQLite commits it at its end, and a busy commit after the rows would else deliver them twice.
"
Class {
	#name : 'SQLiteStatement',
	#superclass : 'Object',
	#instVars : [
		'connection',
		'handle',
		'session',
		'sql',
		'columnCount',
		'parameterCount',
		'isReadOnly',
		'isExplain',
		'isControl',
		'columns',
		'parameterNames',
		'parameterKeys',
		'limits',
		'elapsedUs',
		'isRunning',
		'cursor',
		'isRegistered',
		'closeReason',
		'returningWrite',
		'ownText',
		'accumulators'
	],
	#category : 'SQLite-Core',
	#package : 'SQLite',
	#tag : 'Core'
}

{ #category : 'instance creation' }
SQLiteStatement class >> connection: aConnection handle: anInteger sql: aString info: infoWords register: aBoolean [
	^ self
		  connection: aConnection
		  handle: anInteger
		  sql: aString
		  text: aString
		  info: infoWords
		  register: aBoolean
]

{ #category : 'instance creation' }
SQLiteStatement class >> connection: aConnection handle: anInteger sql: aString text: ownText info: infoWords register: aBoolean [
	"aString: the SQL that errors report (a whole script for the statements of execute:); ownText: the statement's own text (a String, or a ByteArray of UTF-8), which tells a transaction control or a write that answers rows"

	^ self new
		  setConnection: aConnection
		  handle: anInteger
		  sql: aString
		  text: ownText
		  info: infoWords
		  register: aBoolean
]

{ #category : 'private' }
SQLiteStatement class >> firstWordsOf: sql [
	"The first two words of sql (a String, or a ByteArray of UTF-8), in upper case, after the white space and the comments (-- to a line feed, /* to */) that lead it"

	| text i n words |
	text := sql isString
		        ifTrue: [ sql ]
		        ifFalse: [ sql asString ].
	n := text size.
	i := 1.
	[
	[ i <= n and: [ (text at: i) isSeparator ] ] whileTrue: [ i := i + 1 ].
	i < n and: [ ((text at: i) = $- and: [ (text at: i + 1) = $- ]) or: [ (text at: i) = $/ and: [ (text at: i + 1) = $* ] ] ] ] whileTrue: [
		| end |
		(text at: i) = $-
			ifTrue: [
				end := text indexOf: Character lf startingAt: i.
				i := end = 0
					     ifTrue: [ n + 1 ]
					     ifFalse: [ end + 1 ] ]
			ifFalse: [
				end := text indexOfSubCollection: '*/' startingAt: i + 2.
				i := end = 0
					     ifTrue: [ n + 1 ]
					     ifFalse: [ end + 2 ] ] ].
	words := (text copyFrom: i to: (n min: i + 63)) substrings: ' ;(' , String crlf , String tab.
	^ (words first: (words size min: 2)) collect: [ :each | each asUppercase ]
]

{ #category : 'private' }
SQLiteStatement class >> isTransactionControl: sql [
	"Whether sql is BEGIN IMMEDIATE, BEGIN EXCLUSIVE, COMMIT, END or RELEASE: statements that hold nothing another connection waits for, so that retrying them when busy can succeed"

	| words |
	words := self firstWordsOf: sql.
	words isEmpty ifTrue: [ ^ false ].
	(#( 'COMMIT' 'END' 'RELEASE' ) includes: words first) ifTrue: [ ^ true ].
	^ words first = 'BEGIN' and: [ words size > 1 and: [ #( 'IMMEDIATE' 'EXCLUSIVE' ) includes: words second ] ]
]

{ #category : 'private' }
SQLiteStatement class >> keyOf: aNameOrKey [
	"The key of a parameter name or of a key of a Dictionary of parameters: the name without its prefix :, @, $ or ?, as a String"

	| name |
	aNameOrKey ifNil: [ ^ nil ].
	name := aNameOrKey isInteger
		        ifTrue: [ aNameOrKey printString ]
		        ifFalse: [ aNameOrKey asString ].
	^ (name notEmpty and: [ ':@$?' includes: name first ])
		  ifTrue: [ name allButFirst ]
		  ifFalse: [ name ]
]

{ #category : 'private' }
SQLiteStatement >> add: count rowsOf: values to: rows [
	| names |
	count = 0 ifTrue: [ ^ self ].
	names := self columns.
	0 to: count - 1 do: [ :r | rows add: (SQLiteRow batch: values offset: r * columnCount columns: names) ]
]

{ #category : 'running' }
SQLiteStatement >> bind: values [
	"Bind every parameter: values is an Array of parameterCount values, or a Dictionary of parameter names"

	connection critical: [
		self checkUsable.
		connection checkTransaction.
		self primBind: values ]
]

{ #category : 'private' }
SQLiteStatement >> bindValues: values [
	"Inside critical: bind values, unless there is nothing to bind"

	(parameterCount = 0 and: [ values isNil or: [ values isEmpty ] ]) ifTrue: [
		isRunning ifTrue: [ self resetIfRunning ].
		^ self newExecution ].
	self primBind: values
]

{ #category : 'private' }
SQLiteStatement >> checkNoCursor [
	"Signal SQLiteMisuse when a cursor of mine is live: two cursors never share a statement. A cursor that is closed but still waits for the connection's Mutex to give me back (SQLiteCursor>>#giveBackStatement) is not live: the new cursor takes me, and the closed one leaves me alone"

	self hasCursor ifTrue: [ ^ (SQLiteMisuse new setCode: 21 extendedCode: 21) signal: 'the statement has a live cursor already' ]
]

{ #category : 'private' }
SQLiteStatement >> checkUsable [
	"Signal SQLiteUnavailable without the plugin, SQLiteClosed when I (or my connection) am closed or of a previous session"

	connection checkUsable.
	handle ifNil: [ ^ SQLiteClosed signalReason: (closeReason ifNil: [ #closed ]) ].
	session == SQLitePrimitives session ifFalse: [
		self markClosed: #restart.
		^ SQLiteClosed signalReason: #restart ]
]

{ #category : 'state' }
SQLiteStatement >> clearBindings [
	"Reset me and bind NULL to every parameter"

	connection critical: [
		self checkUsable.
		self primReset: true ]
]

{ #category : 'info' }
SQLiteStatement >> columnCount [
	^ columnCount
]

{ #category : 'info' }
SQLiteStatement >> columnNames [
	^ self columns names
]

{ #category : 'info' }
SQLiteStatement >> columns [
	"My SQLiteColumns (asked from the plugin once, and again when SQLite prepared me with other columns)"

	^ columns ifNil: [
		  self readInfo.
		  columns ]
]

{ #category : 'accessing' }
SQLiteStatement >> connection [
	^ connection
]

{ #category : 'running' }
SQLiteStatement >> cursor [
	"A new SQLiteCursor on my rows (with the bindings in effect); one at a time"

	^ connection critical: [
		  self checkUsable.
		  connection checkTransaction.
		  self checkNoCursor.
		  self resetIfRunning.
		  self newCursorReturningTo: #keep ]
]

{ #category : 'private' }
SQLiteStatement >> cursorClosed: aCursor [
	"aCursor gives me back: true when it was my cursor (then I have none), false when another cursor took me since aCursor closed"

	cursor == aCursor ifFalse: [ ^ false ].
	cursor := nil.
	^ true
]

{ #category : 'running' }
SQLiteStatement >> cursorWith: values [
	"Bind values and answer a new SQLiteCursor on my rows"

	^ connection critical: [
		  self checkUsable.
		  connection checkTransaction.
		  self checkNoCursor.
		  self primBind: values.
		  self newCursorReturningTo: #keep ]
]

{ #category : 'info' }
SQLiteStatement >> declaredTypes [
	^ self columns declaredTypes
]

{ #category : 'private' }
SQLiteStatement >> drainRows [
	"Inside critical: every row to the end, in memory; a failure is signalled before any row is delivered"

	| rows execution result |
	rows := OrderedCollection new.
	execution := 0.
	[
	result := self fetch: 4096 execution: execution collect: true.
	result size > 3 ifTrue: [ ^ (result at: 4) signal ].
	rows addAll: (result at: 2).
	execution := (result at: 3) at: 9.
	(result at: 1) = 101 ] whileFalse.
	^ rows asArray
]

{ #category : 'private' }
SQLiteStatement >> drainRowsInTransaction [
	"Inside critical: my rows to the end; in autocommit inside immediateTransaction:, so that my own end does not commit"

	| rows |
	connection isInTransaction ifTrue: [ ^ self drainRows ].
	connection immediateTransaction: [ rows := self drainRows ].
	^ rows
]

{ #category : 'accessing' }
SQLiteStatement >> elapsed [
	"The time my current execution has spent in SQLite (with blocks of the image, the group Callbacks: their time is left out when the statement has a timeout or the connection a progress block, else it is counted)"

	^ Duration milliSeconds: elapsedUs // 1000
]

{ #category : 'private' }
SQLiteStatement >> errorForAnswer: answer header: header [
	"Inside critical: the error of a fetch's failed answer (the plugin reset me, unless busy), not signalled; my state is the one after the failure"

	| error spent |
	spent := Duration milliSeconds: elapsedUs // 1000.
	isRunning := self isBusy: answer.
	isRunning ifFalse: [ elapsedUs := 0 ].
	error := (self isBusy: answer)
		         ifTrue: [
			         (connection errorForCode: answer sql: sql)
				         mustRollback: (self mustRollback: answer header: header);
				         yourself ]
		         ifFalse: [
			         answer = -1
				         ifTrue: [
					         SQLiteTimeout new
						         setCode: -1 extendedCode: -1;
						         elapsed: spent;
						         yourself ]
				         ifFalse: [
					         answer = -5
						         ifTrue: [
							         SQLiteTextError new
								         setCode: -5 extendedCode: -5;
								         column: (header at: 7);
								         messageText: 'invalid UTF-8 in the column ' , (header at: 7) printString;
								         yourself ]
						         ifFalse: [
							         answer < 0
								         ifTrue: [ SQLiteError forStatus: answer ]
								         ifFalse: [ connection errorForCode: answer sql: sql ] ] ] ].
	error
		sql: sql;
		transactionRolledBack: ((header at: 5) = 0 and: [ (header at: 6) = 1 ]).
	^ error
]

{ #category : 'running' }
SQLiteStatement >> execute [
	"Run me to the end with the bindings in effect, discarding rows; answer the changes"

	^ connection critical: [
		  self checkUsable.
		  connection checkTransaction.
		  self resetIfRunning.
		  self runToEnd.
		  connection changes ]
]

{ #category : 'running' }
SQLiteStatement >> executeMany: aCollection [
	"Bind and run me once for each collection of parameters of aCollection, in one transaction; answer the total changes"

	^ connection transaction: [
		  | before |
		  self checkUsable.
		  before := connection totalChanges.
		  aCollection do: [ :values |
			  self checkUsable.
			  self primBind: values.
			  self runToEnd ].
		  connection totalChanges - before ]
]

{ #category : 'running' }
SQLiteStatement >> executeWith: values [
	"Bind values, run me to the end; answer the changes"

	^ connection critical: [
		  self checkUsable.
		  connection checkTransaction.
		  self primBind: values.
		  self runToEnd.
		  connection changes ]
]

{ #category : 'info' }
SQLiteStatement >> expandedSql [
	"My SQL with the values bound in effect, or nil"

	^ connection critical: [
		  self checkUsable.
		  (self readInfo at: 2) ifNotNil: [ :text | connection textOf: text ] ]
]

{ #category : 'private' }
SQLiteStatement >> fetch: maxRows execution: startExecution collect: aBoolean [
	"Inside critical: one call of the plugin (again after a change of the columns before any row, and while a busy retry can succeed). Answer { the answer (100 row, 101 done, -2 more after a GC, -8 the columns changed after rows: the changed row comes at the next call). the rows (an OrderedCollection, or nil when not collected). the header }. A failure after rows (collected): { the answer. the rows. the header. the error }, the error not signalled yet (my connection noted it): the caller delivers the rows, then signals it. Signal every other answer"

	| rows answer header start error |
	rows := aBoolean ifTrue: [ OrderedCollection new ].
	[
	| words values |
	words := self limitsWordsExecution: startExecution.
	values := Array new: maxRows * columnCount.
	header := WordArray new: 10.
	answer := connection callbacks
		          ifNil: [
			          SQLitePrimitives
				          primStep: handle
				          into: values
				          max: maxRows
				          limits: words
				          header: header
				          wide: WideString new ]
		          ifNotNil: [ :blocks | blocks step: self into: values max: maxRows limits: words header: header ].
	answer sqliteFailed ifTrue: [ ^ answer signal ].
	elapsedUs := elapsedUs + (header at: 3).
	rows ifNotNil: [ self add: (header at: 1) rowsOf: values to: rows ].
	answer = -8
		ifTrue: [
			self readInfo.
			rows isNil or: [ rows isEmpty ] ]
		ifFalse: [ (self isRetriedBusy: answer) and: [ (self mustRollback: answer header: header) not and: [ connection waitBusySince: (start ifNil: [ start := Time millisecondClockValue ]) ] ] ] ]
		whileTrue.
	(answer = 100 or: [ answer = -2 or: [ answer = -8 ] ]) ifTrue: [
		isRunning := true.
		^ {
			  answer.
			  rows.
			  header } ].
	answer = 101 ifTrue: [
		self newExecution.
		^ {
			  answer.
			  rows.
			  header } ].
	(rows isNil or: [ rows isEmpty ]) ifTrue: [ ^ self signalAnswer: answer header: header ].
	error := self errorForAnswer: answer header: header.
	connection noteError: error.
	^ {
		  answer.
		  rows.
		  header.
		  error }
]

{ #category : 'initialization' }
SQLiteStatement >> handle [
	^ handle
]

{ #category : 'testing' }
SQLiteStatement >> hasCursor [
	"Whether a cursor of mine is live (a closed one that still waits to give me back is not)"

	^ cursor notNil and: [ cursor isClosed not ]
]

{ #category : 'private' }
SQLiteStatement >> isBusy: answer [
	"BUSY or LOCKED: the plugin did not reset me"

	^ answer > 0 and: [ (answer bitAnd: 255) = 5 or: [ (answer bitAnd: 255) = 6 ] ]
]

{ #category : 'private' }
SQLiteStatement >> isRetriedBusy: answer [
	"BUSY only: SQLITE_LOCKED (6) comes from another statement of my own connection (the plugin has no shared cache), which cannot advance while this process holds the connection's Mutex and waits, so a retry could never succeed"

	^ answer > 0 and: [ (answer bitAnd: 255) = 5 ]
]

{ #category : 'testing' }
SQLiteStatement >> isClosed [
	^ handle isNil
]

{ #category : 'testing' }
SQLiteStatement >> isOfThisSession [
	"Whether I was prepared in the current session of the image (a restart makes every handle of before stale)"

	^ session == SQLitePrimitives session
]

{ #category : 'private' }
SQLiteStatement >> forgetOwnLimits [
	"Use my connection's limits again (the cache does it before keeping me, so that a timeout: or textMode: given to me does not reach its later users)"

	limits := nil
]

{ #category : 'info' }
SQLiteStatement >> isExplain [
	^ isExplain
]

{ #category : 'info' }
SQLiteStatement >> isReadOnly [
	"Whether I make no direct change to the database"

	^ isReadOnly
]

{ #category : 'testing' }
SQLiteStatement >> isReturningWrite [
	"Whether I write and answer rows (INSERT, UPDATE, DELETE or REPLACE with RETURNING)"

	^ returningWrite ifNil: [
		  returningWrite := columnCount > 0 and: [
			                    isReadOnly not and: [
				                    #( 'INSERT' 'UPDATE' 'DELETE' 'REPLACE' 'WITH' ) includes: ((self class firstWordsOf: (ownText ifNil: [ sql ]))
						                     ifEmpty: [ '' ]
						                     ifNotEmpty: [ :words | words first ]) ] ] ]
]

{ #category : 'testing' }
SQLiteStatement >> isRunning [
	"Whether I stopped between rows (more rows may follow) or busy"

	^ isRunning
]

{ #category : 'accessing' }
SQLiteStatement >> limits [
	"My limits: mine when timeout: or textMode: set them, else my connection's"

	^ limits ifNil: [ connection currentLimits ]
]

{ #category : 'private' }
SQLiteStatement >> limitsWordsExecution: startExecution [
	"The limits words of a fetch; signal SQLiteTimeout, without calling the plugin, when the timeout is used up"

	| current words |
	current := self limits.
	words := WordArray new: 8.
	words
		at: 1 put: current byteCap;
		at: 2 put: current timeSliceWord;
		at: 4 put: current textModeCode - 1;
		at: 5 put: startExecution.
	current timeout ifNotNil: [ :ms |
		| remaining |
		remaining := ms - (elapsedUs // 1000).
		remaining <= 0 ifTrue: [ ^ self timedOutBetweenBatches ].
		words at: 3 put: remaining ].
	^ words
]

{ #category : 'private' }
SQLiteStatement >> markClosed: aSymbol [
	"I was released (or my connection closed, or I am of a previous session): forget my handle, and my live cursor, which signals SQLiteClosed at its next batch (its rows read already are delivered first)"

	cursor := nil.
	handle ifNil: [ ^ self ].
	handle := nil.
	closeReason := aSymbol.
	isRunning := false.
	accumulators := nil.
	isRegistered ifTrue: [ FinalizationRegistry default remove: self ifAbsent: [ nil ] ]
]

{ #category : 'private' }
SQLiteStatement >> mustRollback: answer header: header [
	"Inside critical: whether a busy answer can never succeed by a retry: 517 (a stale WAL snapshot), busy after rows of this execution, or a statement inside a transaction that holds a lock (it has read or written: two deferred transactions that read and then write deadlock).  The first statement of a deferred transaction, which holds nothing yet (transaction state NONE: its first read waits for a writer's commit), is retried like a statement in autocommit (smalltalk-4)"

	answer = 517 ifTrue: [ ^ true ].
	((header at: 2) bitAnd: 256) = 0 ifFalse: [ ^ true ].
	((header at: 5) = 0 and: [ isControl not ]) ifFalse: [ ^ false ].
	^ connection holdsTransactionLock
]

{ #category : 'private' }
SQLiteStatement >> newCursorReturningTo: aCacheOrSymbol [
	"Inside critical: my cursor, which gives me back to aCacheOrSymbol (a cache, #keep or #release) at its end"

	self checkNoCursor.
	cursor := SQLiteCursor on: self returningTo: aCacheOrSymbol.
	^ cursor
]

{ #category : 'private' }
SQLiteStatement >> newExecution [
	"A new execution starts: the time is counted again, and the accumulators of the aggregates in Smalltalk of the last one are dropped (the group Callbacks)"

	elapsedUs := 0.
	isRunning := false.
	accumulators := nil
]

{ #category : 'info' }
SQLiteStatement >> parameterCount [
	^ parameterCount
]

{ #category : 'private' }
SQLiteStatement >> parameterKeys [
	"The keys of my parameters for a Dictionary (names without their prefix; nil for anonymous ones)"

	^ parameterKeys ifNil: [ parameterKeys := self parameterNames collect: [ :each | self class keyOf: each ] ]
]

{ #category : 'info' }
SQLiteStatement >> parameterNames [
	^ parameterNames ifNil: [
		  self readInfo.
		  parameterNames ]
]

{ #category : 'private' }
SQLiteStatement >> parametersOf: values [
	"An Array of the values of my parameters, by position"

	values ifNil: [ ^ #(  ) ].
	values isDictionary ifTrue: [
		| byKey |
		byKey := Dictionary new.
		values keysAndValuesDo: [ :key :value | byKey at: (self class keyOf: key) put: value ].
		^ self parameterKeys collectWithIndex: [ :key :i |
			  key ifNil: [ ^ SQLiteArgumentError signal: 'the parameter ' , i printString , ' has no name' value: values index: i ].
			  byKey at: key ifAbsent: [ ^ SQLiteArgumentError signal: 'no value for the parameter ' , (self parameterNames at: i) value: values index: i ] ] ].
	(values isCollection and: [ values isString not and: [ values isSequenceable ] ]) ifFalse: [
		^ SQLiteArgumentError signal: 'parameters are an Array or a Dictionary' value: values ].
	^ values asArray
]

{ #category : 'private' }
SQLiteStatement >> primBind: values [
	"Inside critical: bind values (see bind:)"

	| array kinds converted info answer |
	array := self parametersOf: values.
	array size = parameterCount ifFalse: [
		^ SQLiteArgumentError signal: 'the statement takes ' , parameterCount printString , ' parameters, not ' , array size printString value: values ].
	kinds := nil.
	converted := array collectWithIndex: [ :each :i |
		             | value |
		             value := connection bindableValueOf: each index: i.
		             (value isKindOf: SQLiteUtf8)
			             ifTrue: [
				             kinds ifNil: [ kinds := ByteArray new: array size ].
				             kinds at: i put: 1.
				             value bytes ]
			             ifFalse: [ value ] ].
	info := WordArray new: 2.
	answer := SQLitePrimitives primBind: handle values: converted kinds: kinds info: info.
	answer sqliteFailed ifTrue: [ ^ answer signal ].
	self newExecution.
	answer = 0 ifTrue: [ ^ self ].
	answer = -4 ifTrue: [
		^ SQLiteArgumentError
			  signal: (#( 'a value of an unsupported class' 'an Integer outside 64 bits' 'SQLite cannot store a NaN' 'a String with a surrogate or a character above 16r10FFFF' )
					   at: (((info at: 2) between: 1 and: 4)
							    ifTrue: [ info at: 2 ]
							    ifFalse: [ 1 ]))
			  value: (array at: (info at: 1) ifAbsent: [ nil ])
			  index: (info at: 1) ].
	answer = -5 ifTrue: [
		^ SQLiteTextError new
			  parameter: (info at: 1);
			  sql: sql;
			  signal: 'invalid UTF-8 in the parameter ' , (info at: 1) printString ].
	^ connection signal: (answer < 0
			   ifTrue: [ (SQLiteError forStatus: answer) sql: sql; yourself ]
			   ifFalse: [ connection errorForCode: answer sql: sql ])
]

{ #category : 'private' }
SQLiteStatement >> primReset: clear [
	"Inside critical: reset me in the plugin"

	| answer |
	answer := SQLitePrimitives primReset: handle clear: clear.
	answer sqliteFailed ifTrue: [ ^ answer signal ].
	self newExecution.
	answer = -7 ifTrue: [ ^ (SQLiteError forStatus: -7) signal ].
	^ answer
]

{ #category : 'printing' }
SQLiteStatement >> printOn: aStream [
	super printOn: aStream.
	aStream
		nextPut: $(;
		print: sql;
		nextPutAll: (handle
				 ifNil: [ ' closed' ]
				 ifNotNil: [ '' ]);
		nextPut: $)
]

{ #category : 'private' }
SQLiteStatement >> readInfo [
	"Ask the plugin for my statement info; refresh my columns and parameters from it; answer it"

	| info |
	self checkUsable.
	info := SQLitePrimitives primStatementInfo: handle.
	info sqliteFailed ifTrue: [ ^ info signal ].
	columns := SQLiteColumns
		           names: ((info at: 3) collect: [ :each | connection textOf: each ])
		           declaredTypes: ((info at: 4) collect: [ :each | each ifNotNil: [ connection textOf: each ] ]).
	columnCount := columns size.
	parameterNames := (info at: 5) collect: [ :each | each ifNotNil: [ connection textOf: each ] ].
	parameterKeys := nil.
	^ info
]

{ #category : 'lifecycle' }
SQLiteStatement >> release [
	"Free me in the plugin now; releasing twice does nothing. When the plugin refuses (an authorizer or a progress block of my connection runs: SQLite's rule), signal SQLiteMisuse and change nothing: I stay open"

	| h answer |
	h := handle ifNil: [ ^ self ].
	connection callbacks ifNotNil: [ :blocks | blocks checkNotStepping: self ].
	(session == SQLitePrimitives session and: [ SQLitePrimitives isAvailable ]) ifTrue: [
		answer := SQLitePrimitives primRelease: h.
		(answer sqliteFailed and: [ answer isBusyWithBlock ]) ifTrue: [
			^ (SQLiteMisuse new setCode: 21 extendedCode: 21) signal: 'a block of the image runs inside SQLite on this connection (an authorizer or a progress block): the statement cannot be released from there' ] ].
	cursor ifNotNil: [ :live | live markClosed ].
	cursor := nil.
	self markClosed: #closed.
	connection removeChild: self
]

{ #category : 'state' }
SQLiteStatement >> reset [
	"Reset me to my first row, keeping the bindings; a live cursor of mine then signals SQLiteMisuse at its next batch"

	connection critical: [
		self checkUsable.
		self primReset: false ]
]

{ #category : 'private' }
SQLiteStatement >> resetIfRunning [
	"Inside critical: reset me when I stopped between rows or busy (it releases my locks); when I am of a previous session of the image, my handle is stale: I am only marked closed (#restart)"

	handle ifNil: [ ^ self ].
	self isOfThisSession ifFalse: [ ^ self markClosed: #restart ].
	isRunning ifTrue: [ self primReset: false ]
]

{ #category : 'private' }
SQLiteStatement >> runToEnd [
	"Inside critical: step me to the end, discarding rows (a RETURNING write in autocommit inside immediateTransaction:)"

	| execution result |
	(self isReturningWrite and: [ connection isInTransaction not ]) ifTrue: [ ^ connection immediateTransaction: [ self runToEnd ] ].
	execution := 0.
	[
	result := self fetch: self limits rowsPerBatch execution: execution collect: false.
	execution := (result at: 3) at: 9.
	(result at: 1) = 101 ] whileFalse
]

{ #category : 'private' }
SQLiteStatement >> setConnection: aConnection handle: anInteger sql: aString text: textOrNil info: infoWords register: aBoolean [
	connection := aConnection.
	handle := anInteger.
	session := SQLitePrimitives session.
	sql := aString.
	ownText := textOrNil == aString ifFalse: [ textOrNil ].
	columnCount := infoWords at: 3.
	parameterCount := infoWords at: 4.
	isReadOnly := (infoWords at: 5) = 1.
	isExplain := (infoWords at: 6) ~= 0.
	isControl := self class isTransactionControl: (ownText ifNil: [ sql ]).
	elapsedUs := 0.
	isRunning := false.
	isRegistered := aBoolean.
	aBoolean ifTrue: [
		FinalizationRegistry default add: self finalizer: (SQLiteHandleFinalizer handle: anInteger session: session).
		connection addChild: self ]
]

{ #category : 'private' }
SQLiteStatement >> signalAnswer: answer header: header [
	"Inside critical: signal the error of a fetch's failed answer (the plugin reset me, unless busy)"

	^ connection signal: (self errorForAnswer: answer header: header)
]

{ #category : 'info' }
SQLiteStatement >> sql [
	^ sql
]

{ #category : 'state' }
SQLiteStatement >> textMode: aSymbol [
	"#string, #strict or #utf8 for my TEXT values (instead of my connection's)"

	limits := self limits copy textMode: aSymbol; yourself
]

{ #category : 'state' }
SQLiteStatement >> timeout: aDurationOrNil [
	"My timeout (instead of my connection's; nil: none)"

	limits := self limits copy timeout: aDurationOrNil; yourself
]

{ #category : 'private' }
SQLiteStatement >> timedOutBetweenBatches [
	"Inside critical: the timeout was used up between two batches: reset me (it releases my locks) and signal SQLiteTimeout"

	| spent |
	spent := Duration milliSeconds: elapsedUs // 1000.
	self primReset: false.
	^ connection signal: (SQLiteTimeout new
			   setCode: -1 extendedCode: -1;
			   elapsed: spent;
			   sql: sql;
			   yourself)
]
