"
I test the lifecycle of connections and statements: `close` closes the statements too (`SQLiteClosed`), finalization frees what nobody holds, `release` frees at once, an object of a previous session of the image is closed (`#restart`, through the test hook `#session`) and `reopen` brings a file database back with its limits and switches, `SQLite releaseAll` closes everything (`#released`), and the quit handler is registered.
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
	| db before deadline |
	db := self memory.
	before := self liveStatements.
	1 to: 20 do: [ :i | db prepare: 'SELECT ' , i printString ].
	self assert: self liveStatements equals: before + 20.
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
