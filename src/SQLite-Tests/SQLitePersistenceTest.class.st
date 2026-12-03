"
I test what stays: a file database written, closed and opened again; WAL with two connections (a reader keeps its snapshot during a write transaction and sees the commit after it); and the persistence each host reports (the test hook `#host`).
"
Class {
	#name : 'SQLitePersistenceTest',
	#superclass : 'SQLiteTestCase',
	#category : 'SQLite-Tests-Tests',
	#package : 'SQLite-Tests',
	#tag : 'Tests'
}

{ #category : 'running' }
SQLitePersistenceTest >> setUp [
	super setUp.
	self requirePlugin
]

{ #category : 'tests' }
SQLitePersistenceTest >> testFileSurvivesClose [
	| db |
	db := self open: 'keep.db'.
	db execute: 'CREATE TABLE t(x TEXT)'.
	db execute: 'INSERT INTO t VALUES (?)' withAll: ((1 to: 100) collect: [ :i | { i printString } ]).
	db close.
	db := self open: 'keep.db'.
	self assert: (db valueOf: 'SELECT count(*) FROM t') equals: 100.
	self assert: (db valueOf: 'PRAGMA integrity_check') equals: 'ok'
]

{ #category : 'tests' }
SQLitePersistenceTest >> testHosts [
	self assert: SQLite persistence equals: (SQLite host = #native
			 ifTrue: [ #durable ]
			 ifFalse: [
				 SQLite host = #node
					 ifTrue: [ #noFsync ]
					 ifFalse: [ #onImageSave ] ]).
	SQLitePrimitives testHook: #host value: #node.
	self assert: SQLite persistence equals: #noFsync.
	SQLitePrimitives testHook: #host value: #web.
	self assert: SQLite persistence equals: #onImageSave.
	SQLitePrimitives testHook: #host value: #native.
	self assert: SQLite persistence equals: #durable
]

{ #category : 'tests' }
SQLitePersistenceTest >> testWal [
	| writer reader |
	writer := self open: 'wal.db'.
	self assert: (writer valueOf: 'PRAGMA journal_mode=WAL') equals: 'wal'.
	writer execute: 'CREATE TABLE t(x); INSERT INTO t VALUES (1)'.
	reader := self open: 'wal.db'.
	reader transaction: [
		self assert: (reader valueOf: 'SELECT count(*) FROM t') equals: 1.
		writer execute: 'INSERT INTO t VALUES (2)'.
		self assert: (reader valueOf: 'SELECT count(*) FROM t') equals: 1 ].
	self assert: (reader valueOf: 'SELECT count(*) FROM t') equals: 2.
	writer close.
	reader close.
	self deny: (self directory / 'wal.db-wal') exists
]
