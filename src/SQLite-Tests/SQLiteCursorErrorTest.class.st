"
I test the failures that come after rows: a cursor delivers every row before the failure, at every batch size, then signals it at the next pull (`do:`, `next`, `atEnd`, `nextBatch`, and `next` mixed with `nextBatch`) and is closed, its statement back in the cache; the same for a timeout inside a batch (every row the plugin wrote before it) and for invalid UTF-8 in `#strict`. A failure at the first row of a batch is signalled at once, and the forms that read every row (`rowsOf:`, `execute:`, a write that answers rows) still signal it.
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

	^ self overflowAt: k rows: 5000
]

{ #category : 'helpers' }
SQLiteCursorErrorTest >> overflowAt: k rows: n [
	"A query of n rows { x. x } whose row k fails with an integer overflow (SQLITE_ERROR)"

	^ 'WITH RECURSIVE c(x) AS (SELECT 1 UNION ALL SELECT x + 1 FROM c WHERE x < ' , n printString , ') SELECT x, CASE WHEN x = '
	  , k printString , ' THEN abs(-9223372036854775807 - 1) ELSE x END FROM c'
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
	"The error is at row k: the k - 1 rows before it are delivered, in order, then the error (code 1); the cursor is closed with rowCount k - 1 and its statement goes back to the cache. Batch sizes 1, 2, 7, 16, 255, 256, 257 and 4096, with k at the first rows, on both sides of the first and second boundaries of full batches, of the first three batches growing from 16 rows (16, 32, 64 up to the batch size) and at row 1000; under the default limits, with no time slice, with a byte cap of 64 (a few rows per batch) and with every batch full (firstBatchRows the batch size); pulled by do:, next, atEnd (full batches), nextBatch (never an empty batch; the first batch of 16 rows growing, except with every batch full), next and nextBatch in turn (full batches) and nextBatch and next in turn (growing)"

	| pulls limits |
	pulls := {
		         [ :cursor :seen | cursor do: [ :row | seen add: (row at: 1) ] ].
		         [ :cursor :seen | [ cursor next ifNil: [ false ] ifNotNil: [ :row | seen add: (row at: 1). true ] ] whileTrue ].
		         [ :cursor :seen | [ cursor atEnd ] whileFalse: [ seen add: (cursor next at: 1) ] ].
		         [ :cursor :seen |
		         [
		         cursor nextBatch
			         ifNil: [ false ]
			         ifNotNil: [ :batch |
				         self assert: batch notEmpty.
				         batch do: [ :row | seen add: (row at: 1) ].
				         true ] ] whileTrue ].
		         [ :cursor :seen |
		         [
		         (cursor next ifNotNil: [ :row |
			          seen add: (row at: 1).
			          cursor nextBatch ])
			         ifNil: [ false ]
			         ifNotNil: [ :batch |
				         batch do: [ :row | seen add: (row at: 1) ].
				         true ] ] whileTrue ].
		         [ :cursor :seen |
		         [
		         (cursor nextBatch ifNotNil: [ :batch |
			          self assert: batch notEmpty.
			          batch do: [ :row | seen add: (row at: 1) ].
			          cursor next ])
			         ifNil: [ false ]
			         ifNotNil: [ :row |
				         seen add: (row at: 1).
				         true ] ] whileTrue ] }.
	limits := {
		          [ :l :batch | l rowsPerBatch: batch; yourself ].
		          [ :l :batch | l rowsPerBatch: batch; timeSlice: 0; yourself ].
		          [ :l :batch | l rowsPerBatch: batch; byteCap: 64; yourself ].
		          [ :l :batch | l rowsPerBatch: batch; firstBatchRows: batch; yourself ] }.
	#( 1 2 7 16 255 256 257 4096 ) do: [ :batch |
		| one two three |
		one := 16 min: batch.
		two := one + (32 min: batch).
		three := two + (64 min: batch).
		(#( 1 2 3 1000 ) asSet
			 addAll: { batch. batch + 1. batch + 2. 2 * batch. 2 * batch + 1 };
			 addAll: { one. one + 1. two. two + 1. three + 1 };
			 yourself) asSortedCollection do: [ :k |
			limits withIndexDo: [ :limit :l |
				pulls withIndexDo: [ :pull :p |
					| base cursor statement seen again what |
					what := 'rows per batch ' , batch printString , ', failure at row ' , k printString , ', limits ' , l printString , ', pull '
					        , p printString.
					base := db limits.
					db limits: (limit value: base copy value: batch).
					cursor := db query: (self overflowAt: k rows: k + 3).
					statement := cursor statement.
					seen := OrderedCollection new.
					self
						should: [ pull value: cursor value: seen ]
						raise: SQLiteError
						withExceptionDo: [ :error |
							self assert: error class identicalTo: SQLiteError.
							self assert: error code equals: 1 ].
					self assert: seen asArray = (1 to: k - 1) asArray description: [ what , ': ' , seen size printString , ' rows delivered' ].
					self assert: cursor rowCount = (k - 1) description: what.
					self assert: cursor isClosed description: what.
					again := db query: (self overflowAt: k rows: k + 3).
					self assert: again statement == statement description: what.
					again close.
					db limits: base ] ] ] ]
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
