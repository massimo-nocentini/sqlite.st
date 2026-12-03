"
I test cursors and rows: access by index and name, `upToEnd`, `rowCount`, an early `close`, rows that stay valid after the cursor moved on, batches of 1 and 4096 rows, a byte cap of 1, the enumerations closing the cursor (so that another connection can commit), a column added between two batches, duplicate column names, the end of a `#strict` cursor, a second cursor on a statement, a statement reset under its cursor, and the inspector tab of a row.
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
