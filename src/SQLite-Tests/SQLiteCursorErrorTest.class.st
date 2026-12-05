"
I test the failures that come after rows: a cursor delivers every row before the failure, at every batch size, then signals it at the next pull (`do:`, `next`, `atEnd`) and is closed, its statement back in the cache; the same for a timeout inside a batch (every row the plugin wrote before it) and for invalid UTF-8 in `#strict`. A failure at the first row of a batch is signalled at once, and the forms that read every row (`rowsOf:`, `execute:`, a write that answers rows) still signal it.
"
Class {
	#name : 'SQLiteCursorErrorTest',
	#superclass : 'SQLiteTestCase',
	#instVars : [
		'db'
	],
	#category : 'SQLite-Tests-Tests',
	#package : 'SQLite-Tests',
	#tag : 'Tests'
}

{ #category : 'helpers' }
SQLiteCursorErrorTest >> overflowAt: k [
	"A query of 5000 rows { x. x } whose row k fails with an integer overflow (SQLITE_ERROR)"

	^ 'WITH RECURSIVE c(x) AS (SELECT 1 UNION ALL SELECT x + 1 FROM c WHERE x < 5000) SELECT x, CASE WHEN x = ' , k printString
	  , ' THEN abs(-9223372036854775807 - 1) ELSE x END FROM c'
]

{ #category : 'running' }
SQLiteCursorErrorTest >> setUp [
	super setUp.
	self requirePlugin.
	db := self memory
]

{ #category : 'tests' }
SQLiteCursorErrorTest >> testAtEndSignalsAfterTheLastRow [
	| cursor |
	cursor := db query: (self overflowAt: 1000).
	999 timesRepeat: [ self deny: cursor atEnd. cursor next ].
	self should: [ cursor atEnd ] raise: SQLiteError.
	self assert: cursor isClosed.
	self assert: cursor atEnd.
	self assert: cursor rowCount equals: 999
]

{ #category : 'tests' }
SQLiteCursorErrorTest >> testEagerFormsStillSignal [
	"rowsOf: and execute: read every row: they signal the failure, as before"

	db limits: (db limits rowsPerBatch: 4096; yourself).
	self should: [ db rowsOf: (self overflowAt: 1000) ] raise: SQLiteError.
	self should: [ db execute: (self overflowAt: 1000) ] raise: SQLiteError.
	self assert: (db rowsOf: (self overflowAt: 6000)) size equals: 5000
]

{ #category : 'tests' }
SQLiteCursorErrorTest >> testFailureAtTheFirstRowOfABatch [
	"No row before the failure in its batch: signalled at once"

	| cursor |
	cursor := db query: (self overflowAt: 1).
	self should: [ cursor next ] raise: SQLiteError.
	self assert: cursor isClosed.
	self assert: cursor rowCount equals: 0.
	db limits: (db limits rowsPerBatch: 7; yourself).
	cursor := db query: (self overflowAt: 8).
	7 timesRepeat: [ self assert: cursor next notNil ].
	self should: [ cursor next ] raise: SQLiteError.
	self assert: cursor rowCount equals: 7
]

{ #category : 'tests' }
SQLiteCursorErrorTest >> testNextSignalsAfterTheLastRow [
	| cursor |
	db limits: (db limits rowsPerBatch: 4096; yourself).
	cursor := db query: (self overflowAt: 1000).
	1 to: 999 do: [ :x | self assert: (cursor next at: 1) equals: x ].
	self should: [ cursor next ] raise: SQLiteError.
	self assert: cursor isClosed.
	self assert: cursor next isNil.
	self assert: cursor rowCount equals: 999
]

{ #category : 'tests' }
SQLiteCursorErrorTest >> testRowsBeforeAFailureAtEveryBatchSize [
	"The error is at row 1000: the 999 rows before it are delivered, in order, at every batch size, then the error; the statement goes back to the cache"

	#( 1 7 256 4096 ) do: [ :batch |
		| cursor statement seen again |
		db limits: (db limits rowsPerBatch: batch; yourself).
		cursor := db query: (self overflowAt: 1000).
		statement := cursor statement.
		seen := OrderedCollection new.
		self
			should: [ cursor do: [ :row | seen add: (row at: 1) ] ]
			raise: SQLiteError
			withExceptionDo: [ :error |
				self assert: error class identicalTo: SQLiteError.
				self assert: error code equals: 1.
				self assert: (error messageText includesSubstring: 'overflow') ].
		self assert: seen size = 999 description: [ 'rows per batch ' , batch printString , ': ' , seen size printString , ' rows delivered' ].
		self assert: seen asArray equals: (1 to: 999) asArray.
		self assert: cursor rowCount equals: 999.
		self assert: cursor isClosed.
		again := db query: (self overflowAt: 1000).
		self assert: again statement identicalTo: statement.
		again close ]
]

{ #category : 'tests' }
SQLiteCursorErrorTest >> testStrictTextAfterRows [
	| seen |
	db limits: (db limits textMode: #strict; yourself).
	seen := 0.
	self
		should: [
			(db query: 'WITH RECURSIVE c(x) AS (SELECT 1 UNION ALL SELECT x + 1 FROM c WHERE x < 100) SELECT CASE WHEN x = 10 THEN CAST(x''C080'' AS TEXT) ELSE ''ok'' END FROM c')
				do: [ :row | seen := seen + 1 ] ]
		raise: SQLiteTextError.
	self assert: seen equals: 9
]

{ #category : 'tests' }
SQLiteCursorErrorTest >> testTimeoutInsideABatch [
	"One batch (no time slice) cut by the timeout after rows: every row the plugin wrote before the timeout is delivered, then SQLiteTimeout"

	| cursor before seen |
	db limits: (db limits rowsPerBatch: 4096; timeSlice: 0; yourself).
	cursor := db query: 'WITH RECURSIVE c(x) AS (SELECT 1 UNION ALL SELECT x + 1 FROM c WHERE x < 1000000) SELECT x, (WITH RECURSIVE d(y) AS (SELECT 1 UNION ALL SELECT y + 1 FROM d WHERE y < '
		          , (self size: 20000) printString , ' + x % 2) SELECT count(*) FROM d) FROM c'.
	cursor statement timeout: 100.
	before := SQLite statistics at: #rowsDelivered.
	seen := OrderedCollection new.
	self should: [ cursor do: [ :row | seen add: (row at: 1) ] ] raise: SQLiteTimeout.
	self assert: seen notEmpty description: 'no row came before the timeout'.
	self assert: seen size < 4096 description: 'the batch was not cut by the timeout'.
	self assert: seen size equals: (SQLite statistics at: #rowsDelivered) - before.
	self assert: seen asArray equals: (1 to: seen size) asArray.
	self assert: cursor isClosed
]

{ #category : 'tests' }
SQLiteCursorErrorTest >> testWriteThatAnswersRows [
	"A write with RETURNING reads all its rows at the first pull, in a transaction of its own: a failure in a later batch is signalled before any row, and nothing is written"

	| cursor |
	db execute: 'CREATE TABLE t(x)'.
	db limits: (db limits textMode: #strict; yourself).
	cursor := db query: 'INSERT INTO t WITH RECURSIVE c(x) AS (SELECT 1 UNION ALL SELECT x + 1 FROM c WHERE x < 6000) SELECT x FROM c RETURNING CASE WHEN x = 5000 THEN CAST(x''C080'' AS TEXT) ELSE ''ok'' END'.
	self should: [ cursor next ] raise: SQLiteTextError.
	self assert: cursor rowCount equals: 0.
	self assert: cursor isClosed.
	self assert: (db valueOf: 'SELECT count(*) FROM t') equals: 0
]
