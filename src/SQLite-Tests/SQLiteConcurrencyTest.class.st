"
I test the processes of one image on one connection: two processes reading two cursors in turns, each getting its own complete rows; a `transaction:` of one process holding off the statements of another until it ends; a process suspended inside `transaction:` making the connection's use from another process signal `SQLiteBusy` (`#inUse`) within `busyTimeout`; a second cursor on a statement refused, and two cursors of `query:` on equal SQL using two statements; `backupTo:` holding the destination, so that another process's statement on it waits for the end of the backup instead of finding it refused.

Every wait is bounded, and the processes I fork end in `ensure:` blocks or are terminated.
"
Class {
	#name : 'SQLiteConcurrencyTest',
	#superclass : 'SQLiteTestCase',
	#instVars : [
		'db'
	],
	#category : 'SQLite-Tests-Tests',
	#package : 'SQLite-Tests',
	#tag : 'Tests'
}

{ #category : 'running' }
SQLiteConcurrencyTest >> setUp [
	super setUp.
	self requirePlugin.
	db := self memory.
	db execute: 'CREATE TABLE t(x INTEGER)'.
	db execute: 'INSERT INTO t SELECT value FROM (WITH RECURSIVE c(value) AS (SELECT 1 UNION ALL SELECT value + 1 FROM c WHERE value < 500) SELECT value FROM c)'
]

{ #category : 'tests' }
SQLiteConcurrencyTest >> testCursorClosedWhileAnotherOpensTheStatement [
	"Process A closes a cursor of a prepared statement while a third process holds the connection's Mutex; process B, of higher priority, opens a new cursor on that statement once the Mutex is free, and reads its rows in batches, yielding between them. A's close must not reset the statement under B's cursor when it gets the Mutex: B reads every row once, in order, and the statement is usable afterwards"

	| db statement first second rows doneA doneB failure |
	db := self memory.
	db execute: 'CREATE TABLE t(x INTEGER)'.
	db transaction: [ 1 to: 1000 do: [ :i | db execute: 'INSERT INTO t VALUES (?)' with: { i } ] ].
	statement := db prepare: 'SELECT x FROM t ORDER BY x'.
	first := statement cursorWith: #(  ).
	first next.
	rows := OrderedCollection new.
	doneA := Semaphore new.
	doneB := Semaphore new.
	db critical: [
		[
		[
		db critical: [
			second := statement cursorWith: #(  ).
			rows add: second next first ].
		second do: [ :row |
			rows add: row first.
			rows size \\ 100 = 0 ifTrue: [ (Delay forMilliseconds: 2) wait ] ] ]
			on: Error
			do: [ :error | failure := error ].
		doneB signal ] forkAt: Processor activePriority + 2.
		[
		first close.
		doneA signal ] forkAt: Processor activePriority + 1 ].
	self deny: (doneA waitTimeoutSeconds: 10).
	self deny: (doneB waitTimeoutSeconds: 10).
	self assert: failure isNil description: [ failure messageText ].
	self assert: rows asArray equals: (1 to: 1000) asArray.
	self deny: statement hasCursor.
	self assert: ((statement cursorWith: #(  )) next) first equals: 1
]

{ #category : 'tests' }
SQLiteConcurrencyTest >> testInterleavedCursors [
	| results done |
	db limits: (db limits rowsPerBatch: 7; yourself).
	results := Array new: 2.
	done := Semaphore new.
	1 to: 2 do: [ :i |
		[
		[
		| rows |
		rows := OrderedCollection new.
		(db query: 'SELECT x FROM t ORDER BY x') do: [ :row |
			rows add: row first.
			Processor yield ].
		results at: i put: rows asArray ] ensure: [ done signal ] ] fork ].
	self wait: done.
	self wait: done.
	self assert: (results at: 1) equals: (1 to: 500) asArray.
	self assert: (results at: 2) equals: (1 to: 500) asArray
]

{ #category : 'tests' }
SQLiteConcurrencyTest >> testSuspendedTransactionHolder [
	"A process stopped inside transaction: holds the connection: another process gets SQLiteBusy #inUse after busyTimeout, not a hang"

	| inside holder start |
	inside := Semaphore new.
	holder := [ db transaction: [ inside signal. Processor activeProcess suspend ] ] newProcess.
	holder name: 'sqlite-st holder'.
	holder resume.
	[
	self wait: inside.
	db busyTimeout: 300.
	start := Time millisecondClockValue.
	self
		should: [ db valueOf: 'SELECT count(*) FROM t' ]
		raise: SQLiteBusy
		withExceptionDo: [ :error |
			self assert: error reason equals: #inUse.
			self assert: (error messageText includesSubstring: 'sqlite-st holder') ].
	self assert: Time millisecondClockValue - start >= 250.
	self assert: Time millisecondClockValue - start < 3000 ] ensure: [ holder terminate ].
	"terminating the holder rolled its transaction back and freed the connection"
	db busyTimeout: 1000.
	self deny: db isInTransaction.
	self assert: (db valueOf: 'SELECT count(*) FROM t') equals: 500
]

{ #category : 'tests' }
SQLiteConcurrencyTest >> testTransactionExcludesOtherProcesses [
	| inside order done |
	inside := Semaphore new.
	done := Semaphore new.
	order := OrderedCollection new.
	[
	[
	db transaction: [
		db execute: 'INSERT INTO t VALUES (1000)'.
		inside signal.
		(Delay forMilliseconds: 100) wait.
		order add: #transaction ] ] ensure: [ done signal ] ] fork.
	self wait: inside.
	self assert: (db valueOf: 'SELECT count(*) FROM t') equals: 501.
	order add: #query.
	self wait: done.
	self assert: order asArray equals: #( #transaction #query )
]

{ #category : 'tests' }
SQLiteConcurrencyTest >> testTwoCursorsTwoStatements [
	| a b statement |
	a := db query: 'SELECT x FROM t ORDER BY x'.
	b := db query: 'SELECT x FROM t ORDER BY x'.
	self deny: a statement == b statement.
	self assert: a next first equals: 1.
	self assert: b next first equals: 1.
	a close.
	b close.
	statement := db prepare: 'SELECT x FROM t'.
	statement cursor.
	self should: [ statement cursor ] raise: SQLiteMisuse.
	statement release
]

{ #category : 'tests' }
SQLiteConcurrencyTest >> testBackupMakesTheDestinationWait [
	"backupTo: holds both connections: another process's statement on the destination waits for the end of the backup, and never finds the destination refused (-7)"

	| source answer done |
	source := self memory.
	source execute: 'CREATE TABLE b(x BLOB)'.
	source execute: 'WITH RECURSIVE c(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM c WHERE i < 3000) INSERT INTO b SELECT randomblob(1000) FROM c'.
	done := Semaphore new.
	source backupTo: db progress: [ :remaining :total |
		answer ifNil: [
			answer := #waiting.
			[
			[ answer := [ db valueOf: 'SELECT count(*) FROM b' ] on: SQLiteError do: [ :error | error ] ] ensure: [ done signal ] ] fork ] ].
	self wait: done.
	self assert: answer equals: 3000.
	"the other process could not run its statement before the backup ended: the table b came with the backup"
	self assert: (db tableNames includes: 't') not
]
