"
I test busy databases with two connections on one file in one image: a holder process commits after a Delay and the waiting insert succeeds through the retry; `busyTimeout: 0` signals `SQLiteBusy` at once; two deferred transactions that both read and then write deadlock, and one of them signals `SQLiteBusy` with `mustRollback` at once while the other commits; the first read of a transaction, which holds no lock yet, is retried while a writer commits; an `apply:` as the first statement of `transaction:` is not retried (it holds its read lock when its write is busy), and in `immediateTransaction:` it waits and applies; a write on a stale WAL snapshot (517) is never retried; an `INSERT ... RETURNING` whose commit is busy delivers each row once.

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
SQLiteBusyTest >> testFirstReadInTransactionIsRetried [
	"smalltalk-4: the first read of transaction: holds no lock yet (transaction state NONE); when a writer's COMMIT holds PENDING (it waits for a reader's cursor), that read is retried like a read in autocommit and succeeds once the writer commits, instead of SQLiteBusy with mustRollback at once"

	| writer cursor done start count state |
	writer := self open: 'busy.db'.
	writer busyTimeout: 3000.
	second busyTimeout: 3000.
	first execute: 'INSERT INTO t VALUES (1), (2), (3)'.
	"second reads the schema now: the busy answer then comes from the step, not from a prepare (always retried)"
	self assert: (second valueOf: 'SELECT count(*) FROM t') equals: 3.
	first limits: (first limits rowsPerBatch: 1; yourself).
	cursor := first query: 'SELECT x FROM t'.
	cursor next.
	done := Semaphore new.
	[ [ writer immediateTransaction: [ writer execute: 'INSERT INTO t VALUES (4)' ] ] ensure: [ done signal ] ] fork.
	(Delay forMilliseconds: 100) wait.
	[
	(Delay forMilliseconds: 300) wait.
	cursor close ] fork.
	start := Time millisecondClockValue.
	count := second transaction: [
		         state := second info at: #transactionState.
		         second valueOf: 'SELECT count(*) FROM t' ].
	self assert: state equals: 0.
	self assert: count equals: 4.
	self assert: Time millisecondClockValue - start >= 150.
	self wait: done.
	self assert: (second valueOf: 'SELECT count(*) FROM t') equals: 4
]

{ #category : 'tests' }
SQLiteBusyTest >> testApplyInTransactionIsNotRetried [
	"An apply: that is the first statement of a deferred transaction reads the tables before it writes, and keeps that read lock when its write is busy: it is not retried (SQLiteBusy with mustRollback at once; in DELETE mode a retry would deadlock with the holder's COMMIT), although the transaction state was NONE before the call.  In immediateTransaction:, whose BEGIN is retried, it waits and applies"

	| changeset holding release done start |
	first execute: 'CREATE TABLE p(k PRIMARY KEY, v)'.
	changeset := first trackChangesDuring: [ first execute: 'INSERT INTO p VALUES (1, ''one'')' ].
	first execute: 'DELETE FROM p'.
	second busyTimeout: 3000.
	"second reads the schema now: the busy answer then comes from the apply, not from a prepare"
	self assert: (second valueOf: 'SELECT count(*) FROM p') equals: 0.
	#( #transaction: #immediateTransaction: ) do: [ :form |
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
		start := Time millisecondClockValue.
		form = #transaction:
			ifTrue: [
				[
				self
					should: [ second transaction: [ second apply: changeset ] ]
					raise: SQLiteBusy
					withExceptionDo: [ :error |
						self assert: error reason equals: #busy.
						self assert: error mustRollback ].
				self assert: Time millisecondClockValue - start < 1000.
				self deny: second isInTransaction ] ensure: [
					release signal.
					self wait: done ].
				self assert: (second valueOf: 'SELECT count(*) FROM p') equals: 0 ]
			ifFalse: [
				[ (Delay forMilliseconds: 200) wait. release signal ] fork.
				second immediateTransaction: [ second apply: changeset ].
				self assert: Time millisecondClockValue - start >= 150.
				self wait: done.
				self assert: (second valueOf: 'SELECT v FROM p WHERE k = 1') equals: 'one' ] ]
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
