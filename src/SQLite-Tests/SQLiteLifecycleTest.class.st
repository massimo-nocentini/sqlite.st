"
I test the lifecycle of connections, statements, blobs, backups and sessions: `close` closes the statements, blobs, backups and sessions too (`SQLiteClosed`; closing the destination of a backup ends it), finalization frees what nobody holds, `release` frees at once, an object of a previous session of the image is closed (`#restart`, through the test hook `#session`) and `reopen` brings a file database back with its limits and switches, `SQLite releaseAll` closes everything (`#released`), and the quit handler is registered.
"
Class {
	#name : 'SQLiteLifecycleTest',
	#superclass : 'SQLiteTestCase',
	#category : 'SQLite-Tests-Tests',
	#package : 'SQLite-Tests',
	#tag : 'Tests'
}

{ #category : 'helpers' }
SQLiteLifecycleTest >> liveStatements [
	^ SQLite statistics at: #liveStatements
]

{ #category : 'running' }
SQLiteLifecycleTest >> setUp [
	super setUp.
	self requirePlugin
]

{ #category : 'tests' }
SQLiteLifecycleTest >> testCloseCascades [
	| db statement cursor |
	db := self memory.
	statement := db prepare: 'SELECT 1'.
	db limits: (db limits rowsPerBatch: 1; yourself).
	cursor := db query: 'WITH RECURSIVE c(x) AS (SELECT 1 UNION ALL SELECT x + 1 FROM c WHERE x < 10) SELECT x FROM c'.
	cursor next.
	db close.
	self deny: db isOpen.
	self assert: statement isClosed.
	self should: [ statement execute ] raise: SQLiteClosed.
	self should: [ cursor next. cursor next ] raise: SQLiteClosed.
	self should: [ db valueOf: 'SELECT 1' ] raise: SQLiteClosed withExceptionDo: [ :error | self assert: error reason equals: #closed ].
	db close
]

{ #category : 'tests' }
SQLiteLifecycleTest >> testFinalization [
	| db before deadline kept |
	db := self memory.
	before := self liveStatements.
	"kept until counted: a garbage collection in the loop would else finalize some already"
	kept := (1 to: 20) collect: [ :i | db prepare: 'SELECT ' , i printString ].
	self assert: self liveStatements equals: before + 20.
	kept := nil.
	deadline := Time millisecondClockValue + 5000.
	[ self liveStatements > before and: [ Time millisecondClockValue < deadline ] ] whileTrue: [
		Smalltalk garbageCollect.
		(Delay forMilliseconds: 20) wait ].
	self assert: self liveStatements equals: before.
	"a connection nobody holds is closed by its finalizer"
	before := SQLite statistics at: #liveConnections.
	SQLite memory.
	self assert: (SQLite statistics at: #liveConnections) equals: before + 1.
	deadline := Time millisecondClockValue + 5000.
	[ (SQLite statistics at: #liveConnections) > before and: [ Time millisecondClockValue < deadline ] ] whileTrue: [
		Smalltalk garbageCollect.
		(Delay forMilliseconds: 20) wait ].
	self assert: (SQLite statistics at: #liveConnections) equals: before
]

{ #category : 'tests' }
SQLiteLifecycleTest >> testQuitHandler [
	self assert: (SessionManager default hasRegistered: SQLite name)
]

{ #category : 'tests' }
SQLiteLifecycleTest >> testRelease [
	| db statement before |
	db := self memory.
	before := self liveStatements.
	statement := db prepare: 'SELECT 1'.
	self assert: self liveStatements equals: before + 1.
	statement release.
	self assert: self liveStatements equals: before.
	self assert: statement isClosed.
	statement release.
	self should: [ statement execute ] raise: SQLiteClosed
]

{ #category : 'tests' }
SQLiteLifecycleTest >> testReleaseAll [
	| a b |
	a := self memory.
	b := self memory.
	self assert: SQLite releaseAll >= 2.
	self deny: a isOpen.
	self should: [ a valueOf: 'SELECT 1' ] raise: SQLiteClosed withExceptionDo: [ :error | self assert: error reason equals: #released ].
	self should: [ b execute: 'SELECT 1' ] raise: SQLiteClosed
]

{ #category : 'tests' }
SQLiteLifecycleTest >> testRestartAndReopen [
	| db statement |
	db := self open: 'restart.db'.
	db execute: 'CREATE TABLE t(x); INSERT INTO t VALUES (42)'.
	db limitAt: #length put: 5000.
	db foreignKeys: true.
	statement := db prepare: 'SELECT x FROM t'.
	"the plugin of a real restart has forgotten the handle; here it is released by tearDown"
	self handle: db handle.
	SQLitePrimitives testHook: #session value: Object new.
	self deny: db isOpen.
	self should: [ db valueOf: 'SELECT 1' ] raise: SQLiteClosed withExceptionDo: [ :error | self assert: error reason equals: #restart ].
	self should: [ statement execute ] raise: SQLiteClosed.
	SQLitePrimitives testHook: #session value: nil.
	db reopen.
	self assert: db isOpen.
	self assert: (db valueOf: 'SELECT x FROM t') equals: 42.
	self assert: (db limitAt: #length) equals: 5000.
	self assert: (db valueOf: 'PRAGMA foreign_keys') equals: 1.
	self should: [ statement execute ] raise: SQLiteClosed
]

{ #category : 'tests' }
SQLiteLifecycleTest >> testCloseCascadesToBlobsBackupsAndSessions [
	| db other blob backup session statistics |
	db := self memory.
	db execute: 'CREATE TABLE t(id INTEGER PRIMARY KEY, b BLOB); INSERT INTO t VALUES (1, x''0102'')'.
	other := self memory.
	blob := db blobOn: 't' column: 'b' row: 1.
	session := db newSession.
	backup := db newBackupTo: other.
	statistics := SQLite statistics.
	self assert: (statistics at: #liveBlobs) >= 1.
	self assert: (statistics at: #liveSessions) >= 1.
	self assert: (statistics at: #liveBackups) >= 1.
	db close.
	self assert: blob isClosed.
	self assert: session isClosed.
	self assert: backup isClosed.
	self should: [ blob contents ] raise: SQLiteClosed.
	self should: [ session changeset ] raise: SQLiteClosed.
	self should: [ backup step: 1 ] raise: SQLiteClosed.
	"the destination of the backup is free again"
	self assert: (other valueOf: 'SELECT 1') equals: 1.
	blob close.
	session close.
	backup finish
]

{ #category : 'tests' }
SQLiteLifecycleTest >> testDestinationCloseEndsTheBackup [
	| db other backup |
	db := self memory.
	db execute: 'CREATE TABLE t(x); INSERT INTO t VALUES (1)'.
	other := self memory.
	backup := db newBackupTo: other.
	other close.
	self assert: backup isClosed.
	self should: [ backup step: 1 ] raise: SQLiteClosed.
	self assert: (db valueOf: 'SELECT x FROM t') equals: 1
]

{ #category : 'tests' }
SQLiteLifecycleTest >> testFinalizationOfBlobsAndSessions [
	| db before deadline live kept |
	db := self memory.
	db execute: 'CREATE TABLE t(id INTEGER PRIMARY KEY, b BLOB); INSERT INTO t VALUES (1, x''01'')'.
	live := [ (SQLite statistics at: #liveBlobs) + (SQLite statistics at: #liveSessions) ].
	before := live value.
	kept := (1 to: 5) collect: [ :i | {
			        (db blobOn: 't' column: 'b' row: 1).
			        db newSession } ].
	self assert: live value equals: before + 10.
	kept := nil.
	deadline := Time millisecondClockValue + 5000.
	[ live value > before and: [ Time millisecondClockValue < deadline ] ] whileTrue: [
		Smalltalk garbageCollect.
		(Delay forMilliseconds: 20) wait ].
	self assert: live value equals: before
]

{ #category : 'tests' }
SQLiteLifecycleTest >> testRestartClosesBlobsAndSessions [
	| db blob session |
	db := self memory.
	db execute: 'CREATE TABLE t(id INTEGER PRIMARY KEY, b BLOB); INSERT INTO t VALUES (1, x''01'')'.
	blob := db blobOn: 't' column: 'b' row: 1.
	session := db newSession.
	self handle: db handle.
	SQLitePrimitives testHook: #session value: Object new.
	self should: [ blob contents ] raise: SQLiteClosed withExceptionDo: [ :error | self assert: error reason equals: #restart ].
	self should: [ session isEmpty ] raise: SQLiteClosed withExceptionDo: [ :error | self assert: error reason equals: #restart ]
]

{ #category : 'tests' }
SQLiteLifecycleTest >> testReopenAfterARealRestart [
	"reopen right after a restart (nothing used before it) empties the statement cache: the statements of before are unknown to the plugin of a real restart"

	| db old |
	db := self open: 'restart2.db'.
	db execute: 'CREATE TABLE t(x)'.
	db execute: 'INSERT INTO t VALUES (?)' with: #( 1 ).
	db transaction: [ db execute: 'INSERT INTO t VALUES (?)' with: #( 2 ) ].
	self assert: db statementCache size > 0.
	old := db handle.
	SQLitePrimitives testHook: #session value: Object new.
	"what a real restart does: the plugin knows no handle of before"
	SQLitePrimitives primRelease: old.
	db reopen.
	self handle: db handle.
	self assert: db statementCache size equals: 0.
	db execute: 'INSERT INTO t VALUES (?)' with: #( 3 ).
	db transaction: [ db execute: 'INSERT INTO t VALUES (?)' with: #( 4 ) ].
	self assert: (db valueOf: 'SELECT count(*) FROM t') equals: 4
]

{ #category : 'tests' }
SQLiteLifecycleTest >> testReopenKeepsTheLimitsInEffect [
	| db atOpen |
	db := self open: 'limits.db'.
	db limitAt: #column put: 50.
	db limits: (db limits limitAt: #column put: 200; yourself).
	self assert: (db limitAt: #column) equals: 200.
	db reopen.
	self assert: (db limitAt: #column) equals: 200.
	self assert: (db limits limitAt: #column) equals: 200.
	"a nil limit goes back to the plugin's value at open, now and at reopen"
	atOpen := (SQLite pluginInfo at: #limitsAtOpen) at: 4.
	db limits: (db limits limitAt: #exprDepth put: 10; yourself).
	self assert: (db limitAt: #exprDepth) equals: 10.
	db limits: (db limits limitAt: #exprDepth put: nil; yourself).
	self assert: (db limitAt: #exprDepth) equals: atOpen.
	db limitAt: #exprDepth put: 20.
	db reopen.
	self assert: (db limitAt: #exprDepth) equals: 20.
	self assert: (db limitAt: #column) equals: 200
]
