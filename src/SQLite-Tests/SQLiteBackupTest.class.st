"
I test backups: `backupTo:` of a memory and of a file database (with its progress), `backupTo:schema:from:` of another schema, a `SQLiteBackup` stepped by hand (the destination refused meanwhile with `SQLiteMisuse`, status `-7`), a busy destination retried until its holder commits, the argument checks, and `finish` twice.
"
Class {
	#name : 'SQLiteBackupTest',
	#superclass : 'SQLiteTestCase',
	#category : 'SQLite-Tests-Tests',
	#package : 'SQLite-Tests',
	#tag : 'Tests'
}

{ #category : 'helpers' }
SQLiteBackupTest >> fill: db rows: anInteger [
	"A table t of anInteger rows of 500 random bytes (about anInteger / 7 pages of 4 KiB)"

	db execute: 'CREATE TABLE t(id INTEGER PRIMARY KEY, b BLOB)'.
	db
		execute: 'WITH RECURSIVE c(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM c WHERE i < ?) INSERT INTO t(b) SELECT randomblob(500) FROM c'
		with: { anInteger }
]

{ #category : 'running' }
SQLiteBackupTest >> setUp [
	super setUp.
	self requirePlugin
]

{ #category : 'tests' }
SQLiteBackupTest >> testArguments [
	| db other backup |
	db := self memory.
	other := self memory.
	self should: [ db backupTo: db ] raise: SQLiteArgumentError.
	self should: [ db backupTo: 'other.db' ] raise: SQLiteArgumentError.
	self should: [ db backupTo: other schema: 42 from: 'main' ] raise: SQLiteArgumentError.
	self should: [ db backupTo: other schema: 'main' from: 'nosuch' ] raise: SQLiteError.
	backup := db newBackupTo: other.
	self should: [ backup step: 0 ] raise: SQLiteArgumentError.
	self should: [ backup step: 1025 ] raise: SQLiteArgumentError.
	backup finish.
	backup finish.
	self assert: backup isClosed.
	self should: [ backup step: 1 ] raise: SQLiteClosed.
	other close.
	self should: [ db backupTo: other ] raise: SQLiteClosed
]

{ #category : 'tests' }
SQLiteBackupTest >> testBackupOfAnotherSchema [
	| db other |
	db := self memory.
	db execute: 'CREATE TEMP TABLE scratch(x); INSERT INTO scratch VALUES (7), (8)'.
	other := self memory.
	db backupTo: other schema: 'main' from: 'temp'.
	self assert: (other valueOf: 'SELECT sum(x) FROM scratch') equals: 15
]

{ #category : 'tests' }
SQLiteBackupTest >> testBackupOfAFile [
	| db copy restored |
	db := self open: 'source.db'.
	self fill: db rows: 1000.
	copy := self open: 'copy.db'.
	self assert: (db backupTo: copy) identicalTo: copy.
	self assert: (copy valueOf: 'SELECT count(*) FROM t') equals: 1000.
	self assert: (copy valueOf: 'PRAGMA integrity_check') equals: 'ok'.
	self assert: (copy valueOf: 'SELECT sum(length(b)) FROM t') equals: 500000.
	"and back into memory"
	restored := self memory.
	copy backupTo: restored.
	self assert: (restored valueOf: 'SELECT count(*) FROM t') equals: 1000
]

{ #category : 'tests' }
SQLiteBackupTest >> testBackupProgress [
	| db other calls |
	db := self memory.
	self fill: db rows: 2000.
	other := self memory.
	calls := OrderedCollection new.
	db backupTo: other progress: [ :remaining :total | calls add: remaining -> total ].
	self assert: calls size >= 3.
	self assert: calls last key equals: 0.
	self assert: (calls collect: [ :each | each value ]) asSet size equals: 1.
	self assert: (calls first key) < calls first value.
	self assert: (calls collect: [ :each | each key ]) asArray equals: ((calls collect: [ :each | each key ]) asSortedCollection: [ :a :b | a >= b ]) asArray.
	self assert: (other valueOf: 'SELECT count(*) FROM t') equals: 2000
]

{ #category : 'tests' }
SQLiteBackupTest >> testBusyDestinationIsRetried [
	"A destination file locked by another connection: the steps are retried until its holder commits"

	| db holder destination done |
	db := self memory.
	self fill: db rows: 100.
	holder := self open: 'busy.db'.
	holder execute: 'CREATE TABLE u(x)'.
	destination := self open: 'busy.db'.
	holder execute: 'BEGIN IMMEDIATE'.
	holder execute: 'INSERT INTO u VALUES (1)'.
	done := Semaphore new.
	[
	[
	(Delay forMilliseconds: 200) wait.
	holder execute: 'COMMIT' ] ensure: [ done signal ] ] fork.
	db backupTo: destination.
	self wait: done.
	self assert: (destination valueOf: 'SELECT count(*) FROM t') equals: 100.
	"with a holder that never commits, SQLiteBusy after busyTimeout"
	holder execute: 'BEGIN IMMEDIATE'.
	db busyTimeout: 200.
	self should: [ db backupTo: destination ] raise: SQLiteBusy.
	holder execute: 'ROLLBACK'
]

{ #category : 'tests' }
SQLiteBackupTest >> testSteppedByHand [
	| db other backup steps |
	db := self memory.
	self fill: db rows: 2000.
	other := self memory.
	other execute: 'CREATE TABLE old(x)'.
	backup := db newBackupTo: other.
	self deny: backup isDone.
	self deny: (backup step: 10).
	self assert: backup pageCount > 100.
	self assert: backup remaining equals: backup pageCount - 10.
	"the plugin refuses the destination until the backup is finished"
	self
		should: [ other valueOf: 'SELECT 1' ]
		raise: SQLiteMisuse
		withExceptionDo: [ :error | self assert: error code equals: -7 ].
	self should: [ other newBackupTo: db ] raise: SQLiteMisuse.
	steps := 1.
	[ backup step: 50 ] whileFalse: [ steps := steps + 1 ].
	self assert: backup isDone.
	self assert: backup remaining equals: 0.
	self assert: steps > 2.
	self assert: (backup step: 1).
	backup finish.
	self assert: (other valueOf: 'SELECT count(*) FROM t') equals: 2000.
	self assert: (other tableNames includes: 'old') not
]

{ #category : 'tests' }
SQLiteBackupTest >> testWithBlock [
	| db other backup |
	db := self memory.
	self fill: db rows: 10.
	other := self memory.
	db newBackupTo: other do: [ :each |
		backup := each.
		[ each step: 1024 ] whileFalse ].
	self assert: backup isClosed.
	self assert: (other valueOf: 'SELECT count(*) FROM t') equals: 10
]
