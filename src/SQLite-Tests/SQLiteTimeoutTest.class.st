"
I test the time limits: a timeout cuts a long statement inside SQLite (`SQLiteTimeout`), a cut write inside a transaction rolls it back, a long cursor with the time slice lets other processes run between its batches, the timeout counts the time spent in SQLite summed over the batches of one execution, a budget used up between batches is signalled without calling the plugin, and no connection has a default timeout on any host.
"
Class {
	#name : 'SQLiteTimeoutTest',
	#superclass : 'SQLiteTestCase',
	#instVars : [
		'db'
	],
	#category : 'SQLite-Tests-Tests',
	#package : 'SQLite-Tests',
	#tag : 'Tests'
}

{ #category : 'helpers' }
SQLiteTimeoutTest >> endless [
	^ 'WITH RECURSIVE c(x) AS (SELECT 1 UNION ALL SELECT x + 1 FROM c) SELECT count(*) FROM c'
]

{ #category : 'helpers' }
SQLiteTimeoutTest >> slowRows: n [
	"A query of n rows, each of which costs SQLite a few milliseconds"

	"(the subquery refers to x, so that SQLite runs it again for each row)"

	^ 'WITH RECURSIVE c(x) AS (SELECT 1 UNION ALL SELECT x + 1 FROM c WHERE x < ' , n printString
	  , ') SELECT x, (WITH RECURSIVE d(y) AS (SELECT 1 UNION ALL SELECT y + 1 FROM d WHERE y < ' , (self size: 20000) printString
	  , ' + x % 2) SELECT count(*) FROM d) FROM c'
]

{ #category : 'running' }
SQLiteTimeoutTest >> setUp [
	super setUp.
	self requirePlugin.
	db := self memory
]

{ #category : 'tests' }
SQLiteTimeoutTest >> testBudgetUsedUpBetweenBatches [
	"When the timeout is used up between two batches, SQLiteTimeout is signalled without a call of the plugin"

	| cursor fetches |
	db limits: (db limits rowsPerBatch: 1; yourself).
	cursor := db query: (self slowRows: 100).
	cursor next.
	cursor statement timeout: 50.
	cursor statement instVarNamed: 'elapsedUs' put: 60000.
	fetches := SQLite statistics at: #fetchCalls.
	self should: [ cursor next ] raise: SQLiteTimeout.
	self assert: (SQLite statistics at: #fetchCalls) equals: fetches.
	self assert: cursor isClosed
]

{ #category : 'tests' }
SQLiteTimeoutTest >> testNoDefaultTimeout [
	#( #native #node #web ) do: [ :host |
		SQLitePrimitives testHook: #host value: host.
		self assert: SQLiteLimits default timeout isNil.
		self assert: SQLite defaultLimits timeout isNil.
		self assert: (SQLite memory in: [ :each | [ each limits timeout ] ensure: [ each close ] ]) isNil ]
]

{ #category : 'tests' }
SQLiteTimeoutTest >> testSliceLetsOtherProcessesRun [
	| counter done worker rows |
	counter := 0.
	done := false.
	worker := [ [ done ] whileFalse: [ counter := counter + 1. (Delay forMilliseconds: 1) wait ] ] forkAt: Processor activePriority.
	[
	"100 rows on every host: a tenth of them, on WebAssembly, can all fit in one slice of 5 ms, which then never yields"
	db limits: (db limits timeSlice: 5; yourself).
	rows := (db query: (self slowRows: 100)) inject: 0 into: [ :n :row | n + 1 ] ] ensure: [ done := true ].
	self assert: rows equals: 100.
	self assert: counter > 0 description: 'no other process ran between the batches'
]

{ #category : 'tests' }
SQLiteTimeoutTest >> testTimeoutCountsSQLiteTimeOverBatches [
	"Batches of one row, each a few milliseconds of SQLite: the timeout fires after several batches, counted over all of them"

	| cursor statement |
	db limits: (db limits rowsPerBatch: 1; yourself).
	cursor := db query: (self slowRows: 100000).
	statement := cursor statement.
	statement timeout: 60.
	self should: [ [ cursor next notNil ] whileTrue ] raise: SQLiteTimeout.
	self assert: cursor rowCount > 1 description: 'the timeout fired in the first batch'.
	self assert: cursor rowCount < 100000
]

{ #category : 'tests' }
SQLiteTimeoutTest >> testTimeoutOfALongAggregate [
	| start elapsed |
	db timeout: 50 milliSeconds.
	start := Time millisecondClockValue.
	self
		should: [ db valueOf: self endless ]
		raise: SQLiteTimeout
		withExceptionDo: [ :error |
			self assert: error code equals: -1.
			self assert: error reason equals: #timeout.
			self assert: error elapsed >= 50 milliSeconds.
			self deny: error transactionRolledBack ].
	elapsed := Time millisecondClockValue - start.
	self assert: elapsed < 5000.
	"the connection works afterwards"
	db timeout: nil.
	self assert: (db valueOf: 'SELECT 1') equals: 1
]

{ #category : 'tests' }
SQLiteTimeoutTest >> testTimeoutOfAWriteRollsBack [
	db execute: 'CREATE TABLE t(x); INSERT INTO t VALUES (0)'.
	db timeout: 50.
	[
	db execute: 'BEGIN'.
	db execute: 'INSERT INTO t VALUES (1)'.
	self
		should: [ db execute: 'INSERT INTO t SELECT x FROM (WITH RECURSIVE c(x) AS (SELECT 1 UNION ALL SELECT x + 1 FROM c) SELECT x FROM c)' ]
		raise: SQLiteTimeout
		withExceptionDo: [ :error | self assert: error transactionRolledBack ] ] ensure: [ db timeout: nil ].
	self deny: db isInTransaction.
	self assert: (db valueOf: 'SELECT count(*) FROM t') equals: 1
]
