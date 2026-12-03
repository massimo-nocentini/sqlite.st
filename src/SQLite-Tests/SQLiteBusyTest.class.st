"
I test busy databases with two connections on one file in one image: a holder process commits after a Delay and the waiting insert succeeds through the retry; `busyTimeout: 0` signals `SQLiteBusy` at once; two deferred transactions that both read and then write deadlock, and one of them signals `SQLiteBusy` with `mustRollback` at once while the other commits; a write on a stale WAL snapshot (517) is never retried; an `INSERT ... RETURNING` whose commit is busy delivers each row once.

Every wait is bounded (`wait:`), and the processes I fork end in `ensure:` blocks.
"
Class {
	#name : 'SQLiteBusyTest',
	#superclass : 'SQLiteTestCase',
	#instVars : [
		'first',
		'second'
	],
	#category : 'SQLite-Tests-Tests',
	#package : 'SQLite-Tests',
	#tag : 'Tests'
}

{ #category : 'running' }
SQLiteBusyTest >> setUp [
	super setUp.
	self requirePlugin.
	first := self open: 'busy.db'.
	first execute: 'CREATE TABLE t(x)'.
	second := self open: 'busy.db'
]

{ #category : 'tests' }
SQLiteBusyTest >> testBusyTimeoutZero [
	| holding release done |
	holding := Semaphore new.
	release := Semaphore new.
	done := Semaphore new.
	[
	[
	first immediateTransaction: [
		first execute: 'INSERT INTO t VALUES (1)'.
		holding signal.
		release waitTimeoutMilliseconds: 5000 ] ] ensure: [ done signal ] ] fork.
	self wait: holding.
	second busyTimeout: 0.
	[
	self
		should: [ second execute: 'INSERT INTO t VALUES (2)' ]
		raise: SQLiteBusy
		withExceptionDo: [ :error |
			self assert: error code equals: 5.
			self deny: error mustRollback ] ] ensure: [
		release signal.
		self wait: done ].
	self assert: (second valueOf: 'SELECT count(*) FROM t') equals: 1
]

{ #category : 'tests' }
SQLiteBusyTest >> testDeferredDeadlock [
	"Two deferred transactions that both read, then write: one signals SQLiteBusy with mustRollback at once (no wait for busyTimeout), the other commits"

	| aRead bRead aWrote done errorOfB start |
	first busyTimeout: 3000.
	second busyTimeout: 3000.
	aRead := Semaphore new.
	bRead := Semaphore new.
	aWrote := Semaphore new.
	done := Semaphore new.
	[
	[
	first transaction: [
		first valueOf: 'SELECT count(*) FROM t'.
		aRead signal.
		bRead waitTimeoutMilliseconds: 5000.
		first execute: 'INSERT INTO t VALUES (1)'.
		aWrote signal ] ] ensure: [ done signal ] ] fork.
	self wait: aRead.
	start := Time millisecondClockValue.
	errorOfB := [
	            second transaction: [
		            second valueOf: 'SELECT count(*) FROM t'.
		            bRead signal.
		            aWrote waitTimeoutMilliseconds: 5000.
		            second execute: 'INSERT INTO t VALUES (2)' ].
	            nil ]
		            on: SQLiteBusy
		            do: [ :error | error return: error ].
	self wait: done.
	self assert: errorOfB notNil.
	self assert: errorOfB mustRollback.
	self assert: Time millisecondClockValue - start < 2500.
	self assert: ((first rowsOf: 'SELECT x FROM t') collect: [ :each | each first ]) equals: #( 1 )
]

{ #category : 'tests' }
SQLiteBusyTest >> testReturningWithABusyCommit [
	"INSERT ... RETURNING runs inside immediateTransaction:, so that a busy COMMIT is retried without delivering the rows again"

	| reading release done rows |
	reading := Semaphore new.
	release := Semaphore new.
	done := Semaphore new.
	second busyTimeout: 3000.
	[
	[
	first transaction: [
		first valueOf: 'SELECT count(*) FROM t'.
		reading signal.
		release waitTimeoutMilliseconds: 5000 ] ] ensure: [ done signal ] ] fork.
	self wait: reading.
	[ (Delay forMilliseconds: 200) wait. release signal ] fork.
	rows := second rowsOf: 'INSERT INTO t VALUES (1), (2), (3) RETURNING x'.
	self wait: done.
	self assert: (rows collect: [ :each | each first ]) equals: #( 1 2 3 ).
	self assert: (second valueOf: 'SELECT count(*) FROM t') equals: 3
]

{ #category : 'tests' }
SQLiteBusyTest >> testRetrySucceeds [
	"A holder process commits after a Delay: the waiting insert succeeds through the retry"

	| holding done start |
	holding := Semaphore new.
	done := Semaphore new.
	second busyTimeout: 3000.
	[
	[
	first immediateTransaction: [
		first execute: 'INSERT INTO t VALUES (1)'.
		holding signal.
		(Delay forMilliseconds: 200) wait ] ] ensure: [ done signal ] ] fork.
	self wait: holding.
	start := Time millisecondClockValue.
	self assert: (second execute: 'INSERT INTO t VALUES (2)') equals: 1.
	self assert: Time millisecondClockValue - start >= 100.
	self wait: done.
	self assert: (second valueOf: 'SELECT count(*) FROM t') equals: 2
]

{ #category : 'tests' }
SQLiteBusyTest >> testStaleSnapshot [
	"A write on a stale WAL snapshot answers 517: never retried"

	| start |
	first execute: 'PRAGMA journal_mode=WAL'.
	second busyTimeout: 3000.
	second transaction: [
		second valueOf: 'SELECT count(*) FROM t'.
		first execute: 'INSERT INTO t VALUES (1)'.
		start := Time millisecondClockValue.
		self
			should: [ second execute: 'INSERT INTO t VALUES (2)' ]
			raise: SQLiteBusy
			withExceptionDo: [ :error |
				self assert: error extendedCode equals: 517.
				self assert: error reason equals: #snapshot.
				self assert: error mustRollback ].
		self assert: Time millisecondClockValue - start < 1000 ].
	self assert: (second valueOf: 'SELECT count(*) FROM t') equals: 1
]

{ #category : 'tests' }
SQLiteBusyTest >> testLockedIsNotRetried [
	"SQLITE_LOCKED from the caller's own cursor cannot clear while it waits: signalled at once, not after busyTimeout"

	| start |
	first busyTimeout: 3000.
	first execute: 'INSERT INTO t VALUES (1), (2); CREATE TABLE u(y)'.
	first limits: (first limits rowsPerBatch: 1; yourself).
	start := Time millisecondClockValue.
	self should: [ first query: 'SELECT x FROM t' do: [ :row | first execute: 'DROP TABLE u' ] ] raise: SQLiteLocked.
	self assert: Time millisecondClockValue - start < 1500
]
