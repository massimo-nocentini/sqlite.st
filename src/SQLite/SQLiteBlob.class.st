"
I am SQLite's incremental I/O on one BLOB (or TEXT) value: the column of a row of a table (`sqlite3_blob_open`), read and written in pieces without loading the whole value. `SQLiteConnection>>blobOn:column:row:` (read-only), `blobOn:column:row:writable:` and their `...do:` forms (closed at the end) make me; the arguments come in SQLite's order: table, column, rowid.

- `size` (bytes), `readFrom: offset count: n` (a new ByteArray of n bytes from the 0-based byte offset), `contents` (the whole value), `write: aByteArray at: offset` (in place: a value cannot grow, so a write past its end signals a `SQLiteError` with the code 1), `reopenAt: rowid` (the same column of another row), `isExpired`, `close`.

Offsets are 0-based bytes, as in SQLite. A write needs a blob opened writable (else `SQLiteReadOnly`). When the row is changed or deleted by anything but me, I expire: the next read or write signals a `SQLiteError` with the code 4 (ABORT) and `isExpired` is true; an expired blob can only be closed. Closing my connection closes me.

Each call holds my connection's Mutex and runs one SQLite call; a read or write of n bytes cannot be interrupted, so a large value is best read in pieces.
"
Class {
	#name : 'SQLiteBlob',
	#superclass : 'Object',
	#instVars : [
		'connection',
		'handle',
		'session',
		'closeReason',
		'size',
		'writable',
		'expired',
		'table',
		'column',
		'row'
	],
	#category : 'SQLite-Core',
	#package : 'SQLite',
	#tag : 'Core'
}

{ #category : 'instance creation' }
SQLiteBlob class >> connection: aConnection schema: aSchema table: aTable column: aColumn row: rowid writable: aBoolean [
	"Inside the critical section of aConnection: a new blob in the plugin"

	^ self new
		  setConnection: aConnection
		  schema: aSchema
		  table: aTable
		  column: aColumn
		  row: rowid
		  writable: aBoolean
]

{ #category : 'private' }
SQLiteBlob >> checkRange: offset count: n [
	(offset isInteger and: [ offset between: 0 and: 16r7FFFFFFF ]) ifFalse: [
		^ SQLiteArgumentError signal: 'a blob offset is an Integer from 0' value: offset ].
	(n isInteger and: [ n between: 0 and: 16r7FFFFFFF - offset ]) ifFalse: [
		^ SQLiteArgumentError signal: 'a blob count is an Integer from 0' value: n ]
]

{ #category : 'private' }
SQLiteBlob >> checkUsable [
	"Signal SQLiteUnavailable without the plugin, SQLiteClosed when I (or my connection) am closed or of a previous session"

	connection checkUsable.
	handle ifNil: [ ^ SQLiteClosed signalReason: (closeReason ifNil: [ #closed ]) ].
	session == SQLitePrimitives session ifFalse: [
		self markClosed: #restart.
		^ SQLiteClosed signalReason: #restart ]
]

{ #category : 'lifecycle' }
SQLiteBlob >> close [
	"Release me in the plugin now; closing twice does nothing. When the plugin refuses (an authorizer or a progress block of my connection runs: SQLite's rule), signal SQLiteMisuse and change nothing: I stay open"

	| h answer |
	h := handle ifNil: [ ^ self ].
	(session == SQLitePrimitives session and: [ SQLitePrimitives isAvailable ]) ifTrue: [
		answer := SQLitePrimitives primRelease: h.
		(answer sqliteFailed and: [ answer isBusyWithBlock ]) ifTrue: [
			^ (SQLiteMisuse new setCode: 21 extendedCode: 21) signal: 'a block of the image runs inside SQLite on this connection (an authorizer or a progress block): the blob cannot be closed from there' ] ].
	self markClosed: #closed
]

{ #category : 'accessing' }
SQLiteBlob >> column [
	^ column
]

{ #category : 'accessing' }
SQLiteBlob >> connection [
	^ connection
]

{ #category : 'reading' }
SQLiteBlob >> contents [
	"The whole value, a ByteArray"

	^ self readFrom: 0 count: size
]

{ #category : 'private' }
SQLiteBlob >> errorOf: answer [
	"Inside critical: the error of an answer; 4 (ABORT) means that the row changed: I am expired"

	| error |
	answer = 4 ifTrue: [ expired := true ].
	error := connection errorOfAnswer: answer.
	answer = 4 ifTrue: [ error messageText: 'the row of the blob changed or was deleted: the blob expired (close it)' ].
	^ connection signal: error
]

{ #category : 'testing' }
SQLiteBlob >> isClosed [
	^ handle isNil
]

{ #category : 'testing' }
SQLiteBlob >> isExpired [
	"Whether the row changed under me: I can only be closed"

	^ expired
]

{ #category : 'testing' }
SQLiteBlob >> isWritable [
	^ writable
]

{ #category : 'private' }
SQLiteBlob >> markClosed: aSymbol [
	"I was closed, or my connection was: forget my handle"

	handle ifNil: [ ^ self ].
	handle := nil.
	closeReason := aSymbol.
	FinalizationRegistry default remove: self ifAbsent: [ nil ].
	connection removeChild: self
]

{ #category : 'printing' }
SQLiteBlob >> printOn: aStream [
	super printOn: aStream.
	aStream
		nextPut: $(;
		nextPutAll: table asString;
		nextPut: $.;
		nextPutAll: column asString;
		nextPutAll: ' row ';
		print: row;
		nextPutAll: ', ';
		print: size;
		nextPutAll: ' bytes'.
	expired ifTrue: [ aStream nextPutAll: ', expired' ].
	handle ifNil: [ aStream nextPutAll: ', closed' ].
	aStream nextPut: $)
]

{ #category : 'reading' }
SQLiteBlob >> readFrom: offset count: n [
	"A new ByteArray of the n bytes of the value from the 0-based offset; past the end SQLite answers 1 (a SQLiteError)"

	self checkRange: offset count: n.
	^ connection critical: [
		  | bytes answer |
		  self checkUsable.
		  bytes := ByteArray new: n.
		  answer := SQLitePrimitives primBlobRead: handle at: offset into: bytes at: 0 count: n.
		  answer sqliteFailed ifTrue: [ ^ answer signal ].
		  answer = 0 ifFalse: [ ^ self errorOf: answer ].
		  bytes ]
]

{ #category : 'positioning' }
SQLiteBlob >> reopenAt: rowid [
	"Move me to the same column of the row rowid (cheaper than a new blob); a failure (no such row, a NULL...) leaves me expired"

	(rowid isInteger and: [ rowid between: -16r8000000000000000 and: 16r7FFFFFFFFFFFFFFF ]) ifFalse: [
		^ SQLiteArgumentError signal: 'a rowid is an Integer of 64 bits' value: rowid ].
	^ connection critical: [
		  | answer |
		  self checkUsable.
		  answer := SQLitePrimitives primBlobInfo: handle reopen: rowid.
		  answer sqliteFailed ifTrue: [ ^ answer signal ].
		  answer isArray ifFalse: [ ^ self errorOf: answer ].
		  answer first = 0 ifFalse: [
			  expired := true.
			  ^ self errorOf: answer first ].
		  row := rowid.
		  size := answer second.
		  expired := false.
		  self ]
]

{ #category : 'accessing' }
SQLiteBlob >> row [
	"The rowid of my row"

	^ row
]

{ #category : 'initialization' }
SQLiteBlob >> setConnection: aConnection schema: aSchema table: aTable column: aColumn row: rowid writable: aBoolean [
	| answer info |
	((aSchema isString and: [ aTable isString ]) and: [ aColumn isString ]) ifFalse: [
		^ SQLiteArgumentError signal: 'a schema, table and column name is a String' value: {
				  aTable.
				  aColumn } ].
	(rowid isInteger and: [ rowid between: -16r8000000000000000 and: 16r7FFFFFFFFFFFFFFF ]) ifFalse: [
		^ SQLiteArgumentError signal: 'a rowid is an Integer of 64 bits' value: rowid ].
	(aBoolean == true or: [ aBoolean == false ]) ifFalse: [ ^ SQLiteArgumentError signal: 'writable: takes a Boolean' value: aBoolean ].
	connection := aConnection.
	table := aTable.
	column := aColumn.
	row := rowid.
	writable := aBoolean.
	expired := false.
	answer := SQLitePrimitives
		          primBlobOpen: aConnection handle
		          schema: aSchema asString
		          table: aTable asString
		          column: aColumn asString
		          row: rowid
		          writable: aBoolean.
	answer sqliteFailed ifTrue: [ ^ answer signal ].
	(SQLitePrimitives isHandle: answer) ifFalse: [ ^ aConnection signal: (aConnection errorOfAnswer: answer) ].
	handle := answer.
	session := SQLitePrimitives session.
	FinalizationRegistry default add: self finalizer: (SQLiteHandleFinalizer handle: handle session: session).
	connection addChild: self.
	info := SQLitePrimitives primBlobInfo: handle reopen: nil.
	info sqliteFailed ifTrue: [ ^ info signal ].
	size := info second
]

{ #category : 'accessing' }
SQLiteBlob >> size [
	"The bytes of the value"

	^ size
]

{ #category : 'accessing' }
SQLiteBlob >> table [
	^ table
]

{ #category : 'writing' }
SQLiteBlob >> write: aByteArray at: offset [
	"Write aByteArray over the bytes of the value from the 0-based offset; the value cannot grow (past its end: a SQLiteError with the code 1)"

	aByteArray class == ByteArray ifFalse: [ ^ SQLiteArgumentError signal: 'a blob takes a ByteArray' value: aByteArray ].
	self checkRange: offset count: aByteArray size.
	^ connection critical: [
		  | answer |
		  self checkUsable.
		  answer := SQLitePrimitives primBlobWrite: handle at: offset from: aByteArray at: 0 count: aByteArray size.
		  answer sqliteFailed ifTrue: [ ^ answer signal ].
		  answer = 0 ifFalse: [ ^ self errorOf: answer ].
		  self ]
]
