"
I test transactions: commit, rollback on an error and on a non-local return, nested savepoints, `immediateTransaction:`, and the transactions SQLite rolls back by itself (a timeout of a write, a single-row write that runs out of memory or of pages): the error says `transactionRolledBack`, no 'cannot rollback' error follows, the block's next statement signals `SQLiteTransactionLost`, and `transaction:` does not commit.
"
Class {
	#name : 'SQLiteTransactionTest',
	#superclass : 'SQLiteTestCase',
	#instVars : [
		'db'
	],
	#category : 'SQLite-Tests-Tests',
	#package : 'SQLite-Tests',
	#tag : 'Tests'
}

{ #category : 'helpers' }
SQLiteTransactionTest >> count [
	^ db valueOf: 'SELECT count(*) FROM t'
]

{ #category : 'helpers' }
SQLiteTransactionTest >> assertLostBy: aBlock [
	"Run aBlock (a write SQLite rolls back by itself) inside transaction:, catching its error: the error says so, the next statement signals SQLiteTransactionLost, and transaction: signals it too instead of committing"

	| original lost |
	self
		should: [
			db transaction: [
				db execute: 'INSERT INTO t VALUES (''before'')'.
				original := [
				            aBlock value.
				            nil ]
					            on: SQLiteError
					            do: [ :error | error return: error ].
				lost := [
				        db execute: 'INSERT INTO t VALUES (''after'')'.
				        nil ]
					        on: SQLiteTransactionLost
					        do: [ :error | error return: error ] ] ]
		raise: SQLiteTransactionLost.
	self assert: original notNil description: 'the write did not fail'.
	self assert: original transactionRolledBack.
	self assert: lost notNil.
	self assert: lost originalError equals: original.
	self deny: db isInTransaction.
	self assert: self count equals: 0.
	"the connection works afterwards"
	db transaction: [ db execute: 'INSERT INTO t VALUES (''again'')' ].
	self assert: self count equals: 1
]

{ #category : 'running' }
SQLiteTransactionTest >> setUp [
	super setUp.
	self requirePlugin.
	db := self open: 'tx.db'.
	db execute: 'CREATE TABLE t(x)'
]

{ #category : 'tests' }
SQLiteTransactionTest >> testCommitAndRollback [
	self assert: (db transaction: [ db execute: 'INSERT INTO t VALUES (1)'. #done ]) equals: #done.
	self assert: self count equals: 1.
	self should: [ db transaction: [ db execute: 'INSERT INTO t VALUES (2)'. 1 / 0 ] ] raise: ZeroDivide.
	self assert: self count equals: 1.
	self deny: db isInTransaction.
	self assert: (db transaction: [ :connection | connection == db ])
]

{ #category : 'tests' }
SQLiteTransactionTest >> testImmediateAndExclusive [
	db immediateTransaction: [
		self assert: db isInTransaction.
		self assert: (db info at: #transactionState) equals: 2.
		db execute: 'INSERT INTO t VALUES (1)' ].
	db exclusiveTransaction: [ db execute: 'INSERT INTO t VALUES (2)' ].
	self assert: self count equals: 2
]

{ #category : 'tests' }
SQLiteTransactionTest >> testLostByFull [
	"A single-row write past max_page_count fails with SQLITE_FULL and rolls the transaction back"

	db execute: 'PRAGMA max_page_count = ' , ((db valueOf: 'PRAGMA page_count') + 2) printString.
	self assertLostBy: [ db execute: 'INSERT INTO t VALUES (zeroblob(1000000))' ]
]

{ #category : 'tests' }
SQLiteTransactionTest >> testLostByNoMemory [
	"A single-row write that runs out of SQLite's heap rolls the transaction back"

	| limit |
	limit := SQLite heapLimit.
	[
	self assertLostBy: [
		SQLite heapLimit: (SQLite statistics at: #memoryUsed) + 4000000.
		[ db execute: 'INSERT INTO t VALUES (randomblob(20000000))' ] ensure: [ SQLite heapLimit: limit ] ] ] ensure: [
		SQLite heapLimit: limit ]
]

{ #category : 'tests' }
SQLiteTransactionTest >> testLostByTimeout [
	db timeout: 50 milliSeconds.
	self assertLostBy: [
		db execute: 'INSERT INTO t SELECT x FROM (WITH RECURSIVE c(x) AS (SELECT 1 UNION ALL SELECT x + 1 FROM c) SELECT x FROM c)' ]
]

{ #category : 'tests' }
SQLiteTransactionTest >> testNonLocalReturn [
	self nonLocalReturn.
	self assert: self count equals: 0.
	self deny: db isInTransaction
]

{ #category : 'helpers' }
SQLiteTransactionTest >> nonLocalReturn [
	db transaction: [
		db execute: 'INSERT INTO t VALUES (1)'.
		^ self ]
]

{ #category : 'tests' }
SQLiteTransactionTest >> testSavepoints [
	db transaction: [
		db execute: 'INSERT INTO t VALUES (1)'.
		[ db transaction: [ db execute: 'INSERT INTO t VALUES (2)'. 1 / 0 ] ]
			on: ZeroDivide
			do: [ :error | error return: nil ].
		db transaction: [
			db execute: 'INSERT INTO t VALUES (3)'.
			db transaction: [ db execute: 'INSERT INTO t VALUES (4)' ] ] ].
	self assert: ((db rowsOf: 'SELECT x FROM t ORDER BY x') collect: [ :each | each first ]) equals: #( 1 3 4 ).
	self deny: db isInTransaction
]

{ #category : 'tests' }
SQLiteTransactionTest >> testTimeoutOfAReadKeepsTheTransaction [
	db execute: 'INSERT INTO t VALUES (1)'.
	db transaction: [
		db execute: 'INSERT INTO t VALUES (2)'.
		db timeout: 50 milliSeconds.
		self
			should: [ db valueOf: 'WITH RECURSIVE c(x) AS (SELECT 1 UNION ALL SELECT x + 1 FROM c) SELECT count(*) FROM c' ]
			raise: SQLiteTimeout
			withExceptionDo: [ :error | self deny: error transactionRolledBack ].
		db timeout: nil.
		self assert: db isInTransaction.
		db execute: 'INSERT INTO t VALUES (3)' ].
	self assert: self count equals: 3
]
