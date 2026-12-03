"
I am signalled for SQLite's result code 5 `SQLITE_BUSY` (another connection holds a lock on the database file) when the busy retry of sqlite.st gave up or when no retry can succeed, and when a process waited `busyTimeout` for a connection that another process is using (`reason` `#inUse`).

The plugin never sleeps inside SQLite: a busy statement answers at once, and sqlite.st retries it after a time slice (`Delay`), so that the other processes of the image run, until the connection's `busyTimeout` (5 s by default) has passed. It retries only what can succeed: a statement or a changeset apply in autocommit, the first statement of a deferred transaction whose transaction state, read after the busy answer, is NONE (nothing read or written, for example the first read of `transaction:` while a writer commits), `BEGIN IMMEDIATE`, `BEGIN EXCLUSIVE`, `COMMIT`, `END`, `RELEASE`, a prepare and a backup step. Two first statements of a deferred transaction hold a lock after their busy answer although the state was NONE before the call, and are not retried (`mustRollback` at once): a changeset apply busy on its write (it read the tables first, and that read lock stays held inside the transaction; in DELETE mode a retry would deadlock with the other connection's COMMIT), and a statement that locked one schema and then was busy on another (an attached database). Use `immediateTransaction:` around an `apply:` in a transaction.

- `mustRollback`: true when only a new transaction can succeed: the extended code 517 `SQLITE_BUSY_SNAPSHOT` (a write on a stale WAL snapshot), a statement inside a deferred transaction that has read or written (its transaction state after the busy answer is READ or WRITE: two transactions that read and then write deadlock, roll one back), or a statement that was busy after it had delivered rows (stepping it again would deliver them twice). `transaction:` rolls back when I pass through it;
- `reason`: `#busy`, `#snapshot` (517), `#locked` (`SQLiteLocked`) or `#inUse` (the connection is in use by another process, for example one stopped in a debugger inside `transaction:`).

`SQLiteLocked` is my subclass.
"
Class {
	#name : 'SQLiteBusy',
	#superclass : 'SQLiteError',
	#instVars : [
		'mustRollback',
		'reason'
	],
	#category : 'SQLite-Errors',
	#package : 'SQLite',
	#tag : 'Errors'
}

{ #category : 'signalling' }
SQLiteBusy class >> signalInUseBy: aProcessOrNil [
	"Signal that a connection is in use by aProcessOrNil and could not be had within its busyTimeout"

	^ self new
		  reason: #inUse;
		  signal: 'the connection is in use by another process (' , (aProcessOrNil ifNil: [ 'unknown' ] ifNotNil: [ :process | process name printString ])
			  , '), for example one stopped in a debugger inside transaction:'
]

{ #category : 'accessing' }
SQLiteBusy >> mustRollback [
	"Whether only a new transaction can succeed: roll back the current one"

	^ mustRollback == true
]

{ #category : 'accessing' }
SQLiteBusy >> mustRollback: aBoolean [
	mustRollback := aBoolean
]

{ #category : 'accessing' }
SQLiteBusy >> reason [
	"#busy, #snapshot, #locked or #inUse"

	^ reason ifNil: [
		  extendedCode = 517
			  ifTrue: [ #snapshot ]
			  ifFalse: [ #busy ] ]
]

{ #category : 'accessing' }
SQLiteBusy >> reason: aSymbol [
	reason := aSymbol
]
