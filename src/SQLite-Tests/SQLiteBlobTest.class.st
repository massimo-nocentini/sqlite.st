"
I test `SQLiteBlob`: reads and writes in place at 0-based offsets, a value that cannot grow, a read-only blob, `reopenAt:` another row, a blob that expires when its row changes, the errors of a missing column or row, the argument checks and the `...do:` form.
"
Class {
	#name : 'SQLiteBlobTest',
	#superclass : 'SQLiteTestCase',
	#instVars : [
		'db'
	],
	#category : 'SQLite-Tests-Tests',
	#package : 'SQLite-Tests',
	#tag : 'Tests'
}

{ #category : 'running' }
SQLiteBlobTest >> setUp [
	super setUp.
	self requirePlugin.
	db := self memory.
	db execute: 'CREATE TABLE t(id INTEGER PRIMARY KEY, b BLOB, n INTEGER)'.
	db execute: 'INSERT INTO t(id, b, n) VALUES (1, zeroblob(?), 0)' with: #( 100 ).
	db execute: 'INSERT INTO t(id, b, n) VALUES (2, ?, 0)' with: { #[ 1 2 3 4 5 ] }
]

{ #category : 'tests' }
SQLiteBlobTest >> testArguments [
	| blob |
	blob := db blobOn: 't' column: 'b' row: 1 writable: true.
	self should: [ blob readFrom: -1 count: 1 ] raise: SQLiteArgumentError.
	self should: [ blob readFrom: 0 count: -1 ] raise: SQLiteArgumentError.
	self should: [ blob write: 'abc' at: 0 ] raise: SQLiteArgumentError.
	self should: [ blob reopenAt: (2 raisedTo: 70) ] raise: SQLiteArgumentError.
	self should: [ db blobOn: #t column: 3 row: 1 ] raise: SQLiteArgumentError.
	self should: [ db blobOn: 't' column: 'b' row: 1 writable: 1 ] raise: SQLiteArgumentError.
	blob close.
	blob close.
	self assert: blob isClosed.
	self should: [ blob contents ] raise: SQLiteClosed
]

{ #category : 'tests' }
SQLiteBlobTest >> testCannotGrow [
	db blobOn: 't' column: 'b' row: 2 writable: true do: [ :blob |
		self should: [ blob write: #[ 9 9 ] at: 4 ] raise: SQLiteError withExceptionDo: [ :error | self assert: error code equals: 1 ].
		self should: [ blob readFrom: 3 count: 3 ] raise: SQLiteError withExceptionDo: [ :error | self assert: error code equals: 1 ].
		self assert: blob contents equals: #[ 1 2 3 4 5 ] ]
]

{ #category : 'tests' }
SQLiteBlobTest >> testDoClosesTheBlob [
	| kept |
	self assert: (db blobOn: 't' column: 'b' row: 2 do: [ :blob |
			 kept := blob.
			 blob contents ]) equals: #[ 1 2 3 4 5 ].
	self assert: kept isClosed.
	self assert: (db info at: #blobs) equals: 0
]

{ #category : 'tests' }
SQLiteBlobTest >> testExpiresWhenTheRowChanges [
	| blob |
	blob := db blobOn: 't' column: 'b' row: 2.
	self assert: (blob readFrom: 0 count: 2) equals: #[ 1 2 ].
	db execute: 'UPDATE t SET n = n + 1 WHERE id = 2'.
	self should: [ blob contents ] raise: SQLiteError withExceptionDo: [ :error | self assert: error code equals: 4 ].
	self assert: blob isExpired.
	blob close
]

{ #category : 'tests' }
SQLiteBlobTest >> testMissingColumnOrRow [
	self should: [ db blobOn: 't' column: 'nosuch' row: 1 ] raise: SQLiteError withExceptionDo: [ :error |
		self assert: error code equals: 1.
		self assert: (error messageText includesSubstring: 'nosuch') ].
	self should: [ db blobOn: 't' column: 'b' row: 99 ] raise: SQLiteError withExceptionDo: [ :error | self assert: error code equals: 1 ].
	self should: [ db blobOn: 'nosuch' column: 'b' row: 1 ] raise: SQLiteError.
	self assert: (db info at: #blobs) equals: 0
]

{ #category : 'tests' }
SQLiteBlobTest >> testReadOnly [
	db blobOn: 't' column: 'b' row: 1 do: [ :blob |
		self deny: blob isWritable.
		self should: [ blob write: #[ 1 ] at: 0 ] raise: SQLiteReadOnly ]
]

{ #category : 'tests' }
SQLiteBlobTest >> testReadWrite [
	| blob |
	blob := db blobOn: 't' column: 'b' row: 1 writable: true.
	self assert: blob size equals: 100.
	self assert: blob contents equals: (ByteArray new: 100).
	blob write: #[ 7 8 9 ] at: 10.
	self assert: (blob readFrom: 9 count: 5) equals: #[ 0 7 8 9 0 ].
	blob write: (ByteArray new: 100 withAll: 255) at: 0.
	self assert: (blob readFrom: 99 count: 1) equals: #[ 255 ].
	self assert: (blob readFrom: 100 count: 0) equals: #[  ].
	blob close.
	self assert: (db valueOf: 'SELECT b FROM t WHERE id = 1') equals: (ByteArray new: 100 withAll: 255)
]

{ #category : 'tests' }
SQLiteBlobTest >> testReopen [
	| blob |
	blob := db blobOn: 't' column: 'b' row: 1.
	self assert: blob size equals: 100.
	self assert: (blob reopenAt: 2) identicalTo: blob.
	self assert: blob row equals: 2.
	self assert: blob size equals: 5.
	self assert: blob contents equals: #[ 1 2 3 4 5 ].
	self should: [ blob reopenAt: 99 ] raise: SQLiteError.
	self assert: blob isExpired.
	blob close
]

{ #category : 'tests' }
SQLiteBlobTest >> testTextValue [
	"A TEXT value reads as its UTF-8 bytes"

	db execute: 'INSERT INTO t(id, b) VALUES (3, ?)' with: #( 'caffè' ).
	self assert: (db blobOn: 't' column: 'b' row: 3 do: [ :blob | blob contents ]) equals: 'caffè' utf8Encoded
]
