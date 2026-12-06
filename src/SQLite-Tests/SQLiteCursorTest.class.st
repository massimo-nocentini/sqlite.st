"
I test cursors and rows: access by index and name, `upToEnd`, `rowCount`, an early `close`, rows that stay valid after the cursor moved on, batches of 1 and 4096 rows, a byte cap of 1, the first batch of `firstBatchRows` rows doubling to `rowsPerBatch` when `nextBatch` or `valueOf:` reads first (`next`, `do:`, `rowsOf:`, `execute:` in full batches), the enumerations closing the cursor (so that another connection can commit), a column added between two batches, duplicate column names, the end of a `#strict` cursor, a second cursor on a statement, a statement reset under its cursor, the inspector tab of a row, and `nextBatch` (the batch source protocol of lazy sequences: batches of the plugin, mixed with `next`, nil at the end and once closed, a write that answers rows, an image restart).
"
Class {
	#name : 'SQLiteCursorTest',
	#superclass : 'SQLiteTestCase',
	#instVars : [
		'db'
	],
	#category : 'SQLite-Tests-Tests',
	#package : 'SQLite-Tests',
	#tag : 'Tests'
}

{ #category : 'helpers' }
SQLiteCursorTest >> numbers: n [
	"A query of the numbers 1 to n and their squares"

	^ 'WITH RECURSIVE c(x) AS (SELECT 1 UNION ALL SELECT x + 1 FROM c WHERE x < ' , n printString , ') SELECT x, x * x AS square FROM c'
]

{ #category : 'running' }
SQLiteCursorTest >> setUp [
	super setUp.
	self requirePlugin.
	db := self memory
]

{ #category : 'tests' }
SQLiteCursorTest >> testBatchSizes [
	| expected one many fetches |
	expected := (1 to: 1000) collect: [ :x | { x. x * x } ].
	db limits: (db limits rowsPerBatch: 1; yourself).
	one := (db rowsOf: (self numbers: 1000)) collect: [ :each | each values ].
	db limits: (db limits rowsPerBatch: 4096; yourself).
	many := (db rowsOf: (self numbers: 1000)) collect: [ :each | each values ].
	self assert: one equals: expected asArray.
	self assert: many equals: expected asArray.
	"a byte cap of 1: one row per call"
	db limits: (db limits rowsPerBatch: 256; byteCap: 1; yourself).
	fetches := SQLite statistics at: #fetchCalls.
	self assert: (db rowsOf: (self numbers: 50)) size equals: 50.
	self assert: (SQLite statistics at: #fetchCalls) - fetches >= 50
]

{ #category : 'tests' }
SQLiteCursorTest >> testColumnsChanged [
	"SQLite prepares a statement again after a schema change, with the new columns: a cached statement (and a statement prepared before the change) gives rows of the new columns.  A statement in the middle of its rows keeps its columns to its end"

	| statement cursor first rest |
	db execute: 'CREATE TABLE t(a)'.
	db execute: 'INSERT INTO t SELECT value FROM (WITH RECURSIVE c(value) AS (SELECT 1 UNION ALL SELECT value + 1 FROM c WHERE value < 10) SELECT value FROM c)'.
	self assert: (db rowsOf: 'SELECT * FROM t') first values equals: #( 1 ).
	statement := db prepare: 'SELECT * FROM t'.
	self assert: statement columnNames equals: #( 'a' ).
	db execute: 'ALTER TABLE t ADD COLUMN b DEFAULT 7'.
	self assert: (db rowsOf: 'SELECT * FROM t') first values equals: #( 1 7 ).
	self assert: (db rowsOf: 'SELECT * FROM t') first columnNames equals: #( 'a' 'b' ).
	self assert: (statement cursor upToEnd collect: [ :each | each values ]) first equals: #( 1 7 ).
	self assert: statement columnNames equals: #( 'a' 'b' ).
	statement release.
	"in the middle of its rows"
	db limits: (db limits rowsPerBatch: 2; yourself).
	cursor := db query: 'SELECT * FROM t'.
	first := cursor next.
	db execute: 'ALTER TABLE t ADD COLUMN c DEFAULT 8'.
	rest := cursor upToEnd.
	self assert: first columnNames equals: #( 'a' 'b' ).
	self assert: rest size equals: 9.
	self assert: (db rowsOf: 'SELECT * FROM t') first values equals: #( 1 7 8 )
]

{ #category : 'tests' }
SQLiteCursorTest >> testDuplicateNamesAndAccess [
	| row |
	row := (db rowsOf: 'SELECT 1 AS id, 2 AS id, ''x'' AS Name') first.
	self assert: (row at: #id) equals: 1.
	self assert: (row at: 2) equals: 2.
	self assert: (row at: 'name') equals: 'x'.
	self assert: (row at: #NAME) equals: 'x'.
	self assert: row first equals: 1.
	self assert: row last equals: 'x'.
	self assert: row size equals: 3.
	self assert: (row at: #nosuch ifAbsent: [ 0 ]) equals: 0.
	self should: [ row at: #nosuch ] raise: SQLiteArgumentError.
	self should: [ row at: 4 ] raise: Error.
	self assert: row asDictionary keys asArray equals: #( 'id' 'Name' ).
	self assert: (row printString includesSubstring: 'Name: ''x''')
]

{ #category : 'tests' }
SQLiteCursorTest >> testEarlyCloseLetsAnotherConnectionCommit [
	"detect:ifNone: stops early and closes its cursor: the read lock goes away"

	| reader writer found cursor |
	reader := self open: 'lock.db'.
	reader execute: 'CREATE TABLE t(x); INSERT INTO t VALUES (1), (2), (3)'.
	writer := self open: 'lock.db'.
	writer busyTimeout: 0.
	found := (reader query: 'SELECT x FROM t') detect: [ :row | row first = 2 ] ifNone: [ nil ].
	self assert: found first equals: 2.
	self assert: (writer execute: 'INSERT INTO t VALUES (4)') equals: 1.
	"a cursor left open keeps the lock (held in a temporary: a collected cursor releases it)"
	reader limits: (reader limits rowsPerBatch: 1; yourself).
	cursor := reader query: 'SELECT x FROM t'.
	cursor next.
	[ self should: [ writer execute: 'INSERT INTO t VALUES (5)' ] raise: SQLiteBusy ] ensure: [ cursor close ]
]

{ #category : 'tests' }
SQLiteCursorTest >> testEnumerations [
	| cursor rows |
	self assert: ((db query: (self numbers: 10)) collect: [ :row | row first ]) equals: (1 to: 10) asArray.
	self assert: ((db query: (self numbers: 10)) select: [ :row | row first even ]) size equals: 5.
	self assert: ((db query: (self numbers: 10)) reject: [ :row | row first even ]) size equals: 5.
	self assert: ((db query: (self numbers: 10)) inject: 0 into: [ :sum :row | sum + row first ]) equals: 55.
	self assert: ((db query: (self numbers: 10)) detect: [ :row | row first > 20 ] ifNone: [ #none ]) equals: #none.
	self assert: (db query: (self numbers: 3) with: #(  ) collect: [ :row | row at: #square ]) equals: #( 1 4 9 ).
	rows := OrderedCollection new.
	db query: (self numbers: 3) do: [ :row | rows add: row ].
	"rows stay valid after the cursor moved on"
	self assert: (rows collect: [ :each | each values ]) asArray equals: #( #( 1 1 ) #( 2 4 ) #( 3 9 ) ).
	cursor := db query: (self numbers: 5).
	self deny: cursor atEnd.
	self assert: cursor next values equals: #( 1 1 ).
	self assert: cursor rowCount equals: 1.
	self assert: cursor columnNames equals: #( 'x' 'square' ).
	cursor close.
	self assert: cursor isClosed.
	self assert: cursor next isNil.
	cursor := db query: (self numbers: 2).
	self assert: cursor upToEnd size equals: 2.
	self assert: cursor atEnd.
	self assert: cursor rowCount equals: 2
]

{ #category : 'tests' }
SQLiteCursorTest >> testFirstBatchGrows [
"A cursor whose first pull is nextBatch: its first call of the plugin fetches firstBatchRows rows (at most rowsPerBatch), each later call twice as many as the one before, up to rowsPerBatch, whatever pulls the later rows; next and nextBatch share the batches. valueOf: reads its row from a first batch of firstBatchRows rows. A cursor first read by next, atEnd, do: and the enumerations on it (rowsOf:, upToEnd, collect:, detect:ifNone:), and execute:, step in full batches, as before the growth"

	| sizesOf calls cursor seen |
	sizesOf := [ :n |
	           | c sizes |
	           c := db query: (self numbers: n).
	           sizes := OrderedCollection new.
	           [ c nextBatch ifNil: [ false ] ifNotNil: [ :batch | sizes add: batch size. true ] ] whileTrue.
	           sizes asArray ].
	db limits: (db limits rowsPerBatch: 20; firstBatchRows: 3; yourself).
	self assert: (sizesOf value: 100) equals: #( 3 6 12 20 20 20 19 ).
	self assert: (sizesOf value: 2) equals: #( 2 ).
	db limits: (db limits rowsPerBatch: 5; firstBatchRows: 16; yourself).
	self assert: (sizesOf value: 12) equals: #( 5 5 2 ).
	db limits: (db limits rowsPerBatch: 4096; firstBatchRows: 1; yourself).
	self assert: (sizesOf value: 100) equals: #( 1 2 4 8 16 32 37 ).
	"nextBatch first: next takes from the batch, nextBatch answers its rest; the growth goes on by call"
	db limits: (db limits rowsPerBatch: 256; firstBatchRows: 4; yourself).
	cursor := db query: (self numbers: 30).
	seen := OrderedCollection new.
	self assert: (cursor nextBatch collect: [ :row | row first ]) equals: #( 1 2 3 4 ).
	seen addAll: #( 1 2 3 4 ).
	seen add: cursor next first.
	self assert: (cursor nextBatch collect: [ :row | row first ]) equals: (6 to: 12) asArray.
	seen addAll: (6 to: 12).
	seen add: cursor next first.
	self assert: (cursor nextBatch collect: [ :row | row first ]) equals: (14 to: 28) asArray.
	seen addAll: (14 to: 28).
	[ cursor next ifNil: [ false ] ifNotNil: [ :row | seen add: row first. true ] ] whileTrue.
	self assert: seen asArray equals: (1 to: 30) asArray.
	self assert: cursor rowCount equals: 30.
	"next first: full batches, nextBatch answers the rest of the first one"
	cursor := db query: (self numbers: 30).
	self assert: cursor next first equals: 1.
	self assert: (cursor nextBatch collect: [ :row | row first ]) equals: (2 to: 30) asArray.
	self assert: cursor nextBatch isNil.
	"limits of an older sqlite.st (nil firstBatchRows) on a connection: the default growth"
	db limits: (SQLiteLimits default instVarNamed: 'firstBatchRows' put: nil; yourself).
	self assert: (sizesOf value: 1000) equals: #( 16 32 64 128 256 256 248 ).
	"the calls of the plugin, by its statistics, under the default limits: nextBatch reads 1000 rows in 7 calls (16 32 64 128 256 256 248); next, atEnd, do: and what is built on it, and execute:, in 4 (256 256 256 232)"
	db limits: SQLiteLimits default.
	calls := [ :aBlock |
	         | before |
	         before := SQLite statistics at: #fetchCalls.
	         aBlock value.
	         (SQLite statistics at: #fetchCalls) - before ].
	self assert: (calls value: [ | c | c := db query: (self numbers: 1000). [ c nextBatch notNil ] whileTrue ]) equals: 7.
	self assert: (calls value: [ | c | c := db query: (self numbers: 1000). [ c next notNil ] whileTrue ]) equals: 4.
	self assert: (calls value: [ | c | c := db query: (self numbers: 1000). [ c atEnd ] whileFalse: [ c next ] ]) equals: 4.
	self assert: (calls value: [ | c | c := db query: (self numbers: 100). [ c next notNil ] whileTrue ]) equals: 1.
	self assert: (calls value: [ (db query: (self numbers: 1000)) next; close ]) equals: 1.
	self assert: (calls value: [ (db query: (self numbers: 1000)) nextBatch; close ]) equals: 1.
	self assert: (calls value: [ (db query: (self numbers: 1000)) do: [ :row | row ] ]) equals: 4.
	self assert: (calls value: [ (db query: (self numbers: 1000)) upToEnd ]) equals: 4.
	self assert: (calls value: [ (db query: (self numbers: 1000)) collect: [ :row | row first ] ]) equals: 4.
	self assert: (calls value: [ db rowsOf: (self numbers: 1000) ]) equals: 4.
	self assert: (calls value: [ db query: (self numbers: 1000) do: [ :row | row ] ]) equals: 4.
	self assert: (calls value: [ (db query: (self numbers: 1000)) detect: [ :row | row first = 300 ] ifNone: [ nil ] ]) equals: 2.
	self assert: (calls value: [ db execute: (self numbers: 1000) ]) equals: 4.
	"after a first nextBatch, next and do: go on growing; after a first next, nextBatch reads full batches"
	self assert: (calls value: [ | c | c := db query: (self numbers: 1000). c nextBatch. [ c next notNil ] whileTrue ]) equals: 7.
	self assert: (calls value: [ | c | c := db query: (self numbers: 1000). c nextBatch. c do: [ :row | row ] ]) equals: 7.
	self assert: (calls value: [ | c | c := db query: (self numbers: 1000). c next. c do: [ :row | row ] ]) equals: 4.
	self assert: (calls value: [ | c | c := db query: (self numbers: 1000). c next. [ c nextBatch notNil ] whileTrue ]) equals: 4.
	"valueOf: reads one call of firstBatchRows rows (the rows delivered by the plugin)"
	self assert: (calls value: [ self assert: (db valueOf: (self numbers: 1000)) equals: 1 ]) equals: 1.
	self assert: ([ :aBlock |
		 | before |
		 before := SQLite statistics at: #rowsDelivered.
		 aBlock value.
		 (SQLite statistics at: #rowsDelivered) - before ] value: [ db valueOf: (self numbers: 1000) ]) equals: 16.
	self assert: (db valueOf: 'SELECT 1 WHERE 0') isNil.
	"every call full"
	db limits: (db limits firstBatchRows: 256; yourself).
	self assert: (calls value: [ | c | c := db query: (self numbers: 1000). [ c nextBatch notNil ] whileTrue ]) equals: 4.
	"a closed cursor enumerates nothing"
	cursor := db query: (self numbers: 10).
	cursor close.
	self assert: (cursor collect: [ :row | row ]) equals: #(  )
]

{ #category : 'tests' }
SQLiteCursorTest >> testInspectorTab [
	| row context presenter |
	row := (db rowsOf: 'SELECT 1 AS a, ''b'' AS b') first.
	context := (StInspectionCollector new
		            inspectedObject: row;
		            collectInspectionContexts)
		           detect: [ :each | each title = 'Row' ]
		           ifNone: [ self fail: 'no Row tab' ].
	self assert: context methodSelectorNeedsBuilder.
	presenter := row perform: context methodSelector with: context newPresenterBuilder.
	self assert: presenter items size equals: 2.
	self assert: presenter items first equals: 'a' -> 1
]

{ #category : 'tests' }
SQLiteCursorTest >> testNextBatch [
	"Each nextBatch answers the rows of one call of the plugin, as a non-empty Array of rows, then nil at the end (again and again); the statement goes back to the cache at the end"

	| cursor statement batches again |
	cursor := db query: (self numbers: 1).
	self deny: cursor canSkipFailed.
	cursor close.
	"the default limits: a first batch of 16 rows, doubling to 256"
	cursor := db query: (self numbers: 1000).
	batches := OrderedCollection new.
	[ cursor nextBatch ifNil: [ false ] ifNotNil: [ :batch | batches add: batch. true ] ] whileTrue.
	self assert: (batches collect: [ :each | each size ]) asArray equals: #( 16 32 64 128 256 256 248 ).
	self assert: (batches inject: #(  ) into: [ :all :each | all , (each collect: [ :row | row first ]) ]) equals: (1 to: 1000) asArray.
	"every batch full"
	db limits: (db limits rowsPerBatch: 256; firstBatchRows: 256; yourself).
	cursor := db query: (self numbers: 1000).
	statement := cursor statement.
	batches := OrderedCollection new.
	[ cursor nextBatch ifNil: [ false ] ifNotNil: [ :batch | batches add: batch. true ] ] whileTrue.
	self assert: (batches collect: [ :each | each size ]) asArray equals: #( 256 256 256 232 ).
	self assert: (batches allSatisfy: [ :each | each class == Array ]).
	self assert: (batches inject: #(  ) into: [ :all :each | all , (each collect: [ :row | row values ]) ]) equals: ((1 to: 1000) collect: [ :x | { x. x * x } ]) asArray.
	self assert: batches first first columnNames equals: #( 'x' 'square' ).
	self assert: cursor rowCount equals: 1000.
	self assert: cursor nextBatch isNil.
	self assert: cursor next isNil.
	self assert: cursor atEnd.
	cursor close.
	self assert: cursor isClosed.
	self assert: cursor nextBatch isNil.
	again := db query: (self numbers: 1000).
	self assert: again statement identicalTo: statement.
	again close.
	"no row at all; a byte cap of 1 (a row per call); a closed cursor"
	self assert: (db query: 'SELECT 1 WHERE 0') nextBatch isNil.
	db limits: (db limits byteCap: 1; yourself).
	cursor := db query: (self numbers: 3).
	self assert: (cursor nextBatch collect: [ :row | row first ]) equals: #( 1 ).
	self assert: (cursor nextBatch collect: [ :row | row first ]) equals: #( 2 ).
	cursor close.
	self assert: cursor nextBatch isNil.
	self assert: cursor rowCount equals: 2
]

{ #category : 'tests' }
SQLiteCursorTest >> testNextBatchAfterARestart [
	"A cursor of a previous session of the image: its next batch signals SQLiteClosed (#restart) and it is closed (a real restart is tested by script, see the commit that added nextBatch)"

	| cursor |
	db limits: (db limits rowsPerBatch: 10; yourself).
	cursor := db query: (self numbers: 100).
	self assert: cursor nextBatch size equals: 10.
	self handle: db handle.
	SQLitePrimitives testHook: #session value: Object new.
	self should: [ cursor nextBatch ] raise: SQLiteClosed withExceptionDo: [ :error | self assert: error reason equals: #restart ].
	self assert: cursor isClosed.
	self assert: cursor nextBatch isNil.
	self assert: cursor rowCount equals: 10
]

{ #category : 'helpers' }
SQLiteCursorTest >> restartUnder: aConnection [
	"As after a save and a restart of the image: a new session, and the plugin knows none of the handles of before (each is stale)"

	SQLitePrimitives testHook: #session value: Object new.
	SQLitePrimitives primRelease: aConnection handle
]

{ #category : 'tests' }
SQLiteCursorTest >> testCloseAfterARestart [
	"A cursor of a previous session of the image, with rows read ahead, closes without an error, whatever its statement goes back to (the cache, #keep, #release); the statement is marked closed (#restart), the cache does not keep it, and no stale handle reaches the plugin (a real save and restart: agy-verify u3 a3.st R1-R4)"

	| cursors prepared released |
	db limits: (db limits rowsPerBatch: 10; yourself).
	cursors := OrderedCollection new.
	cursors add: (db query: (self numbers: 100)).
	cursors add: ((db query: (self numbers: 90)) nextBatch; yourself).
	prepared := db prepare: (self numbers: 80).
	cursors add: prepared cursor.
	released := db prepare: (self numbers: 70).
	cursors add: (db critical: [ released newCursorReturningTo: #release ]).
	cursors do: [ :each | self assert: each next notNil ].
	self restartUnder: db.
	cursors do: [ :each |
		each close.
		self assert: each isClosed.
		self assert: each next isNil.
		self assert: each nextBatch isNil ].
	self assert: prepared isClosed.
	self deny: prepared hasCursor.
	self assert: released isClosed.
	self should: [ prepared cursor ] raise: SQLiteClosed withExceptionDo: [ :error | self assert: error reason equals: #restart ]
]

{ #category : 'tests' }
SQLiteCursorTest >> testCheckInAfterARestart [
	"A statement of the cache that is given back after a restart (withStatement:do: unwinding, as execute: does) is marked closed, not reset with its stale handle"

	| statement |
	db withStatement: (self numbers: 100) do: [ :s |
		statement := s.
		(s cursorWith: #()) next.
		self restartUnder: db ].
	self assert: statement isClosed.
	"the same when an error unwinds the block, on another connection (the plugin released the first one)"
	SQLitePrimitives clearTestHooks.
	db := self memory.
	statement := nil.
	self
		should: [ db withStatement: (self numbers: 100) do: [ :s | statement := s. self restartUnder: db. Error signal: 'unwind' ] ]
		raise: Error
		withExceptionDo: [ :error | self assert: error messageText equals: 'unwind' ].
	self assert: statement isClosed
]

{ #category : 'tests' }
SQLiteCursorTest >> testStatementForgetsItsCursorWhenClosed [
	"A prepared statement whose connection was closed under its live cursor has no cursor any more (a new one signals SQLiteClosed, not SQLiteMisuse); the cursor delivers the rows it read ahead, then signals SQLiteClosed"

	| prepared cursor rows |
	db limits: (db limits rowsPerBatch: 10; yourself).
	prepared := db prepare: (self numbers: 100).
	cursor := prepared cursor.
	self assert: cursor next first equals: 1.
	self assert: prepared hasCursor.
	db close.
	self deny: prepared hasCursor.
	self should: [ prepared cursorWith: #() ] raise: SQLiteClosed.
	rows := OrderedCollection new.
	self should: [ [ cursor next ifNotNil: [ :row | rows add: row first ] ] doWhileTrue: [ true ] ] raise: SQLiteClosed.
	self assert: rows asArray equals: (2 to: 10) asArray.
	self assert: cursor isClosed
]

{ #category : 'tests' }
SQLiteCursorTest >> testNextBatchAfterARestartWhileGrowing [
	"A restart in the middle of the growth of the first batches (default limits: 16, then 32 rows): the rows already fetched are delivered, then the next call of the plugin signals SQLiteClosed (#restart) and the cursor is closed"

	| cursor |
	db limits: SQLiteLimits default.
	cursor := db query: (self numbers: 1000).
	self assert: (cursor nextBatch collect: [ :row | row first ]) equals: (1 to: 16) asArray.
	self assert: cursor next first equals: 17.
	self handle: db handle.
	SQLitePrimitives testHook: #session value: Object new.
	self assert: (cursor nextBatch collect: [ :row | row first ]) equals: (18 to: 48) asArray.
	self should: [ cursor next ] raise: SQLiteClosed withExceptionDo: [ :error | self assert: error reason equals: #restart ].
	self assert: cursor isClosed.
	self assert: cursor nextBatch isNil.
	self assert: cursor next isNil.
	self assert: cursor rowCount equals: 48
]

{ #category : 'tests' }
SQLiteCursorTest >> testNextBatchAndNextInterleaved [
	"next and nextBatch share the batch: nextBatch answers the rest of the current one, next takes the first row of the next one"

	| cursor seen sizes |
	db limits: (db limits rowsPerBatch: 7; yourself).
	cursor := db query: (self numbers: 30).
	seen := OrderedCollection new.
	sizes := OrderedCollection new.
	seen add: cursor next first.
	sizes add: (cursor nextBatch
			 do: [ :row | seen add: row first ];
			 size).
	sizes add: (cursor nextBatch
			 do: [ :row | seen add: row first ];
			 size).
	seen add: cursor next first.
	seen add: cursor next first.
	self deny: cursor atEnd.
	sizes add: (cursor nextBatch
			 do: [ :row | seen add: row first ];
			 size).
	[ cursor next ifNil: [ false ] ifNotNil: [ :row | seen add: row first. true ] ] whileTrue.
	self assert: sizes asArray equals: #( 6 7 5 ).
	self assert: seen asArray equals: (1 to: 30) asArray.
	self assert: cursor rowCount equals: 30.
	self assert: cursor nextBatch isNil.
	"a write that answers rows reads them all at its first pull: one batch"
	db execute: 'CREATE TABLE t(x)'.
	cursor := db query: 'INSERT INTO t WITH RECURSIVE c(x) AS (SELECT 1 UNION ALL SELECT x + 1 FROM c WHERE x < 20) SELECT x FROM c RETURNING x'.
	self assert: (cursor nextBatch collect: [ :row | row first ]) equals: (1 to: 20) asArray.
	self assert: cursor nextBatch isNil.
	self assert: (db valueOf: 'SELECT count(*) FROM t') equals: 20
]

{ #category : 'tests' }
SQLiteCursorTest >> testSecondCursorAndReset [
	| statement cursor a b |
	statement := db prepare: (self numbers: 10).
	cursor := statement cursor.
	self should: [ statement cursor ] raise: SQLiteMisuse.
	cursor close.
	db limits: (db limits rowsPerBatch: 2; yourself).
	cursor := statement cursor.
	cursor next.
	statement reset.
	self should: [ cursor next. cursor next. cursor next ] raise: SQLiteMisuse.
	statement release.
	"two cursors of query: on equal SQL use different statements"
	a := db query: (self numbers: 4).
	b := db query: (self numbers: 4).
	self deny: a statement == b statement.
	self assert: (a next values) equals: #( 1 1 ).
	self assert: (b upToEnd collect: [ :each | each first ]) equals: #( 1 2 3 4 ).
	self assert: (a upToEnd collect: [ :each | each first ]) equals: #( 2 3 4 )
]

{ #category : 'tests' }
SQLiteCursorTest >> testStrictCursorEnds [
	| cursor |
	db execute: 'CREATE TABLE t(x); INSERT INTO t VALUES (''ok''), (CAST(x''C080'' AS TEXT)), (''after'')'.
	db limits: (db limits textMode: #strict; rowsPerBatch: 1; yourself).
	cursor := db query: 'SELECT x FROM t ORDER BY rowid'.
	self assert: cursor next first equals: 'ok'.
	self should: [ cursor next ] raise: SQLiteTextError.
	self assert: cursor isClosed
]
