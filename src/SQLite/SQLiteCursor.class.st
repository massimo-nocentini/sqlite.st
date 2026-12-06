"
I read the rows of a statement, a batch at a time: each batch is one call of the plugin, with a new Array of values, turned into `SQLiteRow`s before any block of the user runs. Each call fetches my limits' `rowsPerBatch` rows (256 by default), except when my first pull is `nextBatch` (as lazy sequences read me) or I answer the connection's `valueOf:`: then my first call fetches `firstBatchRows` rows (16 by default) and each later one twice as many, up to `rowsPerBatch` (16, 32, 64, 128, 256, 256, ...), whatever pulls the later rows (`next`, `atEnd`, `do:`...). Reading only the first rows then costs a small batch, reading them all a few more calls. `next`, `atEnd`, `do:` and the enumerations built on it (`collect:`, `select:`, `reject:`, `detect:ifNone:`, `inject:into:`, `upToEnd`, and so the connection's `rowsOf:` and `query:do:`), when they come first, read full batches from the start, as before the growth. Between two batches the image runs; after a batch that the time slice ended I yield to the other processes. My connection's Mutex is held for one batch at a time, not across the user's blocks: another process may use the connection between two batches.

- `next` (a row, or nil at the end), `atEnd`, `do:`, `collect:`, `select:`, `reject:`, `detect:ifNone:`, `inject:into:` (each closes me at the end, also on an error or an early exit), `upToEnd` (an Array), `rowCount` (the rows delivered so far), `columnNames`, `close`, `isClosed`.
- `nextBatch`: the rows that follow, a batch at a time (the rest of my current batch, else the next call of the plugin: 16, 32, 64, 128, then 256 rows under the default limits when it is my first pull): a non-empty Array of `SQLiteRow`s, or nil at the end and once I am closed. It mixes with `next`, and a failure after rows comes at the `nextBatch` after them, as at the next `next`. With `close`, `isClosed` and `canSkipFailed` (false: a failure resets my statement, no row after it can be read) it is the batch source protocol of lazy sequences (lazy.st's `LazySequence opening:`).

At the end of the rows, or at `close`, my statement goes back to the connection's cache (or is reset, or released, when I own it). A cursor left open keeps its statement in the middle of its rows, and so the connection's read transaction: another connection's COMMIT is then busy until I am closed or collected.

A failure that comes after rows of a batch (a timeout, invalid UTF-8 in `#strict`, a statement reset under me, a SQLite error such as an integer overflow at a row) does not lose them: I deliver every row before it, then signal the failure at the next pull (`next`, `atEnd`, `do:`...) and close myself, my statement going back as at the end; `rowCount` counts the rows delivered. A failure before any row of a batch is signalled at once, as is the failure of a write that answers rows (`RETURNING`), which reads all its rows at the first pull.

The time slice lets the image run between batches; the statement's timeout (none by default) cuts it inside SQLite (`SQLiteTimeout`). A statement reset or bound again under me (from another process) makes my next batch signal `SQLiteMisuse`; SQLite preparing the statement again with other columns gives the later rows the new ones. In the text mode `#strict` invalid UTF-8 ends me with `SQLiteTextError`.
"
Class {
	#name : 'SQLiteCursor',
	#superclass : 'Object',
	#instVars : [
		'statement',
		'connection',
		'returnTo',
		'rows',
		'position',
		'atEnd',
		'closed',
		'rowCount',
		'execution',
		'started',
		'sliced',
		'columns',
		'failure',
		'batchRows'
	],
	#category : 'SQLite-Core',
	#package : 'SQLite',
	#tag : 'Core'
}

{ #category : 'instance creation' }
SQLiteCursor class >> on: aStatement returningTo: aCacheOrSymbol [
	"A cursor on the rows of aStatement, which goes back to aCacheOrSymbol at the end: a SQLiteStatementCache, #keep (reset) or #release"

	^ self new setStatement: aStatement returningTo: aCacheOrSymbol
]

{ #category : 'testing' }
SQLiteCursor >> atEnd [
	"Whether no row follows (fetching the next batch when needed)"

	[ position < rows size ] whileFalse: [
		atEnd ifTrue: [ ^ true ].
		self fetchBatch ].
	^ false
]

{ #category : 'testing' }
SQLiteCursor >> canSkipFailed [
	"No: a failure resets my statement, so no row after it can be read (the batch source protocol of lazy sequences)"

	^ false
]

{ #category : 'lifecycle' }
SQLiteCursor >> close [
	"Stop reading: my statement goes back (reset) to the cache, or is reset or released"

	closed ifTrue: [ ^ self ].
	closed := true.
	atEnd := true.
	rows := #(  ).
	position := 0.
	failure := nil.
	self giveBackStatement
]

{ #category : 'enumerating' }
SQLiteCursor >> collect: aBlock [
	"An Array of the values of aBlock for each row"

	| results |
	results := OrderedCollection new.
	self do: [ :row | results add: (aBlock value: row) ].
	^ results asArray
]

{ #category : 'accessing' }
SQLiteCursor >> columnNames [
	"The names of the columns of my rows"

	columns ifNil: [ statement ifNotNil: [ :s | columns := s columns ] ].
	^ columns
		  ifNil: [ #(  ) ]
		  ifNotNil: [ :known | known names ]
]

{ #category : 'enumerating' }
SQLiteCursor >> detect: aBlock ifNone: noneBlock [
	"The first row for which aBlock is true (I am closed at once), else the value of noneBlock"

	self do: [ :row | (aBlock value: row) ifTrue: [ ^ row ] ].
	^ noneBlock value
]

{ #category : 'enumerating' }
SQLiteCursor >> do: aBlock [
	"Evaluate aBlock with each row; close me at the end, also on an error or a non-local return"

	[ [ self next ifNil: [ false ] ifNotNil: [ :row | aBlock value: row. true ] ] whileTrue ] ensure: [ self close ]
]

{ #category : 'private' }
SQLiteCursor >> fetchBatch [
	"The next batch of rows (inside my connection's Mutex for this batch only); yield after one the time slice ended. The failure that came after the rows of the last batch is signalled here, after I closed"

	closed ifTrue: [ ^ SQLiteClosed signalReason: #closed ].
	failure ifNotNil: [ :error |
		self close.
		^ error signal ].
	sliced := false.
	[
	connection critical: [
		statement checkUsable.
		connection checkTransaction.
		started
			ifTrue: [ self fetchFromPlugin ]
			ifFalse: [
				started := true.
				statement isReturningWrite
					ifTrue: [
						rows := statement drainRowsInTransaction.
						position := 0.
						atEnd := true ]
					ifFalse: [ self fetchFromPlugin ] ] ] ] ifCurtailed: [ self close ].
	atEnd ifTrue: [ self giveBackStatement ].
	sliced ifTrue: [ Processor yield ]
]

{ #category : 'private' }
SQLiteCursor >> fetchFromPlugin [
	"Inside critical: one batch from the plugin: rowsPerBatch rows; after startSmall, firstBatchRows rows the first time and twice as many each later time, up to rowsPerBatch"

	| result limits wanted |
	limits := statement limits.
	wanted := batchRows
		          ifNil: [ limits rowsPerBatch ]
		          ifNotNil: [ :last |
			          batchRows := last = 0
				                       ifTrue: [ limits firstBatchRows min: limits rowsPerBatch ]
				                       ifFalse: [ last * 2 min: limits rowsPerBatch ] ].
	result := statement fetch: wanted execution: execution collect: true.
	execution := (result at: 3) at: 9.
	rows := (result at: 2) asArray.
	position := 0.
	(result at: 1) = 101 ifTrue: [ atEnd := true ].
	result size > 3 ifTrue: [ failure := result at: 4 ].
	sliced := (((result at: 3) at: 2) bitAnd: 1) = 1.
	^ result
]

{ #category : 'private' }
SQLiteCursor >> giveBackStatement [
	"My statement goes back where it came from (once); a statement of a previous session of the image is only marked closed (its handle is stale). It leaves me under my connection's Mutex, where it is reset: while I wait for the Mutex, another process may open a cursor on a prepared statement (#keep) of mine, which counts me as gone once I am closed (SQLiteStatement>>#checkNoCursor), and then the statement is that cursor's: I neither reset it under that cursor nor give it back"

	| s |
	s := statement ifNil: [ ^ self ].
	statement := nil.
	(s isClosed or: [ SQLitePrimitives isAvailable not ]) ifTrue: [
		s cursorClosed: self.
		^ self ].
	s isOfThisSession ifFalse: [
		s cursorClosed: self.
		s markClosed: #restart.
		^ self ].
	columns ifNil: [ columns := s columns ].
	[
	connection critical: [
		(s cursorClosed: self) ifTrue: [
			returnTo = #release
				ifTrue: [ s release ]
				ifFalse: [
					returnTo = #keep
						ifTrue: [ s resetIfRunning ]
						ifFalse: [ returnTo checkIn: s ] ] ] ] ] ifCurtailed: [
		"the Mutex not had (SQLiteBusy #inUse after busyTimeout), or the process terminated while it waited: the statement is free, not reset"
		s cursorClosed: self ]
]

{ #category : 'enumerating' }
SQLiteCursor >> inject: anObject into: aBlock [
	| value |
	value := anObject.
	self do: [ :row | value := aBlock value: value value: row ].
	^ value
]

{ #category : 'testing' }
SQLiteCursor >> isClosed [
	^ closed
]

{ #category : 'private' }
SQLiteCursor >> markClosed [
	"My statement was released under me"

	closed := true.
	atEnd := true.
	failure := nil.
	statement := nil
]

{ #category : 'accessing' }
SQLiteCursor >> next [
	"The next row, or nil at the end"

	[ position < rows size ] whileFalse: [
		atEnd ifTrue: [ ^ nil ].
		self fetchBatch ].
	position := position + 1.
	rowCount := rowCount + 1.
	^ rows at: position
]

{ #category : 'accessing' }
SQLiteCursor >> nextBatch [
	"The rows that follow, as a non-empty Array: the rest of my current batch, else the next batch of the plugin (one call, the time slice, byte cap and busy retries as for next; as my first pull, the small first batch of startSmall). Nil at the end, and once I am closed. A failure that came after the rows of the last batch is signalled here, after I closed, as by next"

	| batch |
	started ifFalse: [ self startSmall ].
	[ position < rows size ] whileFalse: [
		atEnd ifTrue: [ ^ nil ].
		self fetchBatch ].
	batch := position = 0
		         ifTrue: [ rows ]
		         ifFalse: [ rows copyFrom: position + 1 to: rows size ].
	position := rows size.
	rowCount := rowCount + batch size.
	^ batch
]

{ #category : 'enumerating' }
SQLiteCursor >> reject: aBlock [
	"An Array of the rows for which aBlock is false"

	^ self select: [ :row | (aBlock value: row) not ]
]

{ #category : 'accessing' }
SQLiteCursor >> rowCount [
	"The rows delivered so far"

	^ rowCount
]

{ #category : 'enumerating' }
SQLiteCursor >> select: aBlock [
	"An Array of the rows for which aBlock is true"

	| results |
	results := OrderedCollection new.
	self do: [ :row | (aBlock value: row) ifTrue: [ results add: row ] ].
	^ results asArray
]

{ #category : 'initialization' }
SQLiteCursor >> setStatement: aStatement returningTo: aCacheOrSymbol [
	statement := aStatement.
	connection := aStatement connection.
	returnTo := aCacheOrSymbol.
	rows := #(  ).
	position := 0.
	atEnd := false.
	closed := false.
	rowCount := 0.
	execution := 0.
	started := false
]

{ #category : 'private' }
SQLiteCursor >> startSmall [
	"Before my first call of the plugin (else nothing): fetch firstBatchRows rows first, then twice as many at each call, up to rowsPerBatch, instead of rowsPerBatch rows at every call. For nextBatch and valueOf:, which may read only the first rows; next, atEnd and do: as first pulls keep full batches, so that reading a small result to its end costs one call as before"

	started ifTrue: [ ^ self ].
	batchRows ifNil: [ batchRows := 0 ]
]

{ #category : 'accessing' }
SQLiteCursor >> statement [
	^ statement
]

{ #category : 'enumerating' }
SQLiteCursor >> upToEnd [
	"An Array of the rows that follow; close me"

	| results |
	results := OrderedCollection new.
	self do: [ :row | results add: row ].
	^ results asArray
]
