"
I test database images: `serialize` and `SQLite deserialize:` round trips (a copy, independent of the original), `deserialize:` replacing main, read-only images, other schemas, a corrupt image, a deserialize under an open cursor, and `exportBytes` with `SQLite fromBytes:` (a temporary file, deleted at close), also for a database larger than the serialize limit of WebAssembly (natively only).
"
Class {
	#name : 'SQLiteSerializeTest',
	#superclass : 'SQLiteTestCase',
	#instVars : [
		'db'
	],
	#category : 'SQLite-Tests-Tests',
	#package : 'SQLite-Tests',
	#tag : 'Tests'
}

{ #category : 'running' }
SQLiteSerializeTest >> setUp [
	super setUp.
	self requirePlugin.
	db := self memory.
	db execute: 'CREATE TABLE t(id INTEGER PRIMARY KEY, name TEXT)'.
	db execute: 'INSERT INTO t(name) VALUES (?)' withAll: #( #( 'uno' ) #( 'due' ) #( 'tre' ) )
]

{ #category : 'tests' }
SQLiteSerializeTest >> testCorruptImage [
	| copy |
	copy := self track: (SQLite deserialize: (ByteArray new: 4096 withAll: 7)).
	self should: [ copy valueOf: 'SELECT count(*) FROM sqlite_schema' ] raise: SQLiteCorrupt.
	self should: [ SQLite deserialize: 'not bytes' ] raise: SQLiteArgumentError.
	self should: [ db deserialize: #[ 1 2 3 ] readOnly: 1 ] raise: SQLiteArgumentError
]

{ #category : 'tests' }
SQLiteSerializeTest >> testDeserializeReplacesMain [
	| other |
	other := self memory.
	other execute: 'CREATE TABLE gone(x)'.
	self assert: (other deserialize: db serialize) identicalTo: other.
	self assert: other tableNames equals: #( 't' ).
	self assert: (other valueOf: 'SELECT name FROM t WHERE id = 2') equals: 'due'
]

{ #category : 'tests' }
SQLiteSerializeTest >> testDeserializeUnderACursor [
	"SQLite refuses to replace main while a statement reads it (SQLiteBusy); the cursor goes on"

	| cursor |
	db limits: (db limits rowsPerBatch: 1; yourself).
	cursor := db query: 'SELECT name FROM t ORDER BY id'.
	self assert: cursor next first equals: 'uno'.
	self should: [ db deserialize: db serialize ] raise: SQLiteBusy.
	self assert: cursor next first equals: 'due'.
	cursor close
]

{ #category : 'tests' }
SQLiteSerializeTest >> testExportBytesAndFromBytes [
	| file bytes copy path |
	file := self open: 'export.db'.
	db backupTo: file.
	bytes := file exportBytes.
	self assert: (bytes first: 16) equals: ('SQLite format 3' asByteArray copyWith: 0).
	copy := SQLite fromBytes: bytes.
	path := (copy info at: #filename) asFileReference.
	self assert: path exists.
	self assert: (copy valueOf: 'SELECT group_concat(name) FROM (SELECT name FROM t ORDER BY id)') equals: 'uno,due,tre'.
	copy execute: 'INSERT INTO t(name) VALUES (''quattro'')'.
	self assert: (copy valueOf: 'SELECT count(*) FROM t') equals: 4.
	copy close.
	self deny: path exists.
	"read-only"
	copy := SQLite fromBytes: db exportBytes readOnly: true.
	[ self should: [ copy execute: 'DELETE FROM t' ] raise: SQLiteReadOnly ] ensure: [ copy close ].
	self should: [ SQLite fromBytes: 'abc' ] raise: SQLiteArgumentError
]

{ #category : 'tests' }
SQLiteSerializeTest >> testLargeExport [
	"A database larger than what serialize can copy on WebAssembly (about 36 MiB) goes through exportBytes and fromBytes:"

	| big bytes copy |
	self class isSmall ifTrue: [ ^ self skip: 'a 40 MiB database: natively only' ].
	big := self open: 'big.db'.
	big execute: 'CREATE TABLE t(b BLOB)'.
	big execute: 'WITH RECURSIVE c(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM c WHERE i < 640) INSERT INTO t SELECT randomblob(65536) FROM c'.
	bytes := big exportBytes.
	self assert: bytes size > (40 * 1024 * 1024).
	copy := SQLite fromBytes: bytes.
	[
	self assert: (copy valueOf: 'SELECT count(*) FROM t') equals: 640.
	self assert: (copy valueOf: 'SELECT sum(length(b)) FROM t') equals: 640 * 65536 ] ensure: [ copy close ]
]

{ #category : 'tests' }
SQLiteSerializeTest >> testReadOnlyImage [
	| copy |
	copy := self track: (SQLite deserialize: db serialize readOnly: true).
	self assert: (copy valueOf: 'SELECT count(*) FROM t') equals: 3.
	self should: [ copy execute: 'DELETE FROM t' ] raise: SQLiteReadOnly
]

{ #category : 'tests' }
SQLiteSerializeTest >> testRoundTrip [
	| bytes copy |
	bytes := db serialize.
	self assert: (bytes first: 16) equals: ('SQLite format 3' asByteArray copyWith: 0).
	copy := self track: (SQLite deserialize: bytes).
	self assert: (copy valueOf: 'SELECT group_concat(name) FROM (SELECT name FROM t ORDER BY id)') equals: 'uno,due,tre'.
	copy execute: 'DELETE FROM t'.
	self assert: (db valueOf: 'SELECT count(*) FROM t') equals: 3.
	"a deserialized database grows, and serializes again"
	copy execute: 'INSERT INTO t(name) SELECT printf(''%.100c'', ''x'') FROM (WITH RECURSIVE c(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM c WHERE i < 1000) SELECT i FROM c)'.
	self assert: ((SQLite deserialize: copy serialize) in: [ :again | [ again valueOf: 'SELECT count(*) FROM t' ] ensure: [ again close ] ]) equals: 1000
]

{ #category : 'tests' }
SQLiteSerializeTest >> testSchemas [
	| bytes |
	db execute: 'CREATE TEMP TABLE scratch(x); INSERT INTO scratch VALUES (1)'.
	bytes := db serialize: 'temp'.
	self assert: ((SQLite deserialize: bytes) in: [ :copy | [ copy valueOf: 'SELECT x FROM scratch' ] ensure: [ copy close ] ]) equals: 1.
	self should: [ db serialize: 'nosuch' ] raise: SQLiteError.
	self should: [ db serialize: #( 1 ) ] raise: SQLiteArgumentError
]

{ #category : 'tests' }
SQLiteSerializeTest >> testFromBytesCannotBeReopened [
	"its temporary file was deleted at close: reopen must not create an empty database there"

	| copy file |
	copy := self track: (SQLite fromBytes: db exportBytes).
	file := (copy info at: #filename) asFileReference.
	self assert: (copy valueOf: 'SELECT count(*) FROM t') equals: 3.
	copy close.
	self deny: file exists.
	self should: [ copy reopen ] raise: SQLiteClosed.
	self deny: copy isOpen.
	self deny: file exists
]
