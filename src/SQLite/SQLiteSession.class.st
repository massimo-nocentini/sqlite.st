"
I record the changes made through my connection to the tables I am attached to (SQLite's session extension, `sqlite3session`), and answer them as a `SQLiteChangeset`. `SQLiteConnection>>newSession`, `newSessionOn: aSchema` and `newSessionDo:` (closed at the end) make me; `trackChangesDuring: aBlock` attaches one to every table, runs the block and answers its changeset.

- `attach: aTableName`, `attachAll` (every table of my schema, also those created later);
- `enabled:` (false: changes are not recorded meanwhile), `indirect:` (true: the changes are marked indirect), `isEnabled`, `isIndirect`;
- `isEmpty`, `memoryUsed`, `changesetSize` (bytes);
- `changeset` (old and new values of every changed row), `patchset` (smaller: no old values of an UPDATE's other columns, no old values of a DELETE; it cannot be inverted);
- `close`.

A table needs a PRIMARY KEY to be recorded. A session records what my connection changes, not what other connections do. Closing my connection closes me.

On a connection with blocks of the image (the group Callbacks), `attach:` and `changeset` run without the callback kit: SQLite's queries inside them cannot ask the image, so an authorizer of the image answers deny there (`SQLiteAuth`, whose text says so: remove the authorizer around the call) and a progress block does not run.
"
Class {
	#name : 'SQLiteSession',
	#superclass : 'Object',
	#instVars : [
		'connection',
		'handle',
		'session',
		'closeReason',
		'schema'
	],
	#category : 'SQLite-Core',
	#package : 'SQLite',
	#tag : 'Core'
}

{ #category : 'instance creation' }
SQLiteSession class >> connection: aConnection schema: aSchema [
	"Inside the critical section of aConnection: a new session in the plugin"

	^ self new setConnection: aConnection schema: aSchema
]

{ #category : 'attaching' }
SQLiteSession >> attach: aTableName [
	"Record the changes of the table aTableName"

	aTableName isString ifFalse: [ ^ SQLiteArgumentError signal: 'a table name is a String' value: aTableName ].
	self attachTable: aTableName asString
]

{ #category : 'attaching' }
SQLiteSession >> attachAll [
	"Record the changes of every table of my schema, those created later included"

	self attachTable: nil
]

{ #category : 'private' }
SQLiteSession >> attachTable: aStringOrNil [
	connection critical: [
		| answer |
		self checkUsable.
		answer := SQLitePrimitives primSessionAttach: handle table: aStringOrNil.
		answer sqliteFailed ifTrue: [ ^ answer signal ].
		answer = 0 ifFalse: [ ^ connection signal: (connection errorOutsideOperations: (connection errorOfAnswer: answer)) ] ]
]

{ #category : 'changesets' }
SQLiteSession >> changeset [
	"A SQLiteChangeset of the changes recorded so far"

	^ self changesetPatchset: false
]

{ #category : 'private' }
SQLiteSession >> changesetPatchset: aBoolean [
	^ connection critical: [
		  | answer |
		  self checkUsable.
		  answer := SQLitePrimitives primSessionChangeset: handle patchset: aBoolean.
		  answer sqliteFailed ifTrue: [ ^ answer signal ].
		  answer class == ByteArray ifFalse: [ ^ connection signal: (connection errorOutsideOperations: (connection errorOfAnswer: answer)) ].
		  SQLiteChangeset bytes: answer ]
]

{ #category : 'accessing' }
SQLiteSession >> changesetSize [
	"The bytes of the changeset of the changes recorded so far"

	^ (self configEnable: -1 indirect: -1) at: 5
]

{ #category : 'private' }
SQLiteSession >> checkUsable [
	"Signal SQLiteUnavailable without the plugin, SQLiteClosed when I (or my connection) am closed or of a previous session"

	connection checkUsable.
	handle ifNil: [ ^ SQLiteClosed signalReason: (closeReason ifNil: [ #closed ]) ].
	session == SQLitePrimitives session ifFalse: [
		self markClosed: #restart.
		^ SQLiteClosed signalReason: #restart ]
]

{ #category : 'lifecycle' }
SQLiteSession >> close [
	"Release me in the plugin now; closing twice does nothing. When the plugin refuses (an authorizer or a progress block of my connection runs: SQLite's rule), signal SQLiteMisuse and change nothing: I stay open"

	| h answer |
	h := handle ifNil: [ ^ self ].
	(session == SQLitePrimitives session and: [ SQLitePrimitives isAvailable ]) ifTrue: [
		answer := SQLitePrimitives primRelease: h.
		(answer sqliteFailed and: [ answer isBusyWithBlock ]) ifTrue: [
			^ (SQLiteMisuse new setCode: 21 extendedCode: 21) signal: 'a block of the image runs inside SQLite on this connection (an authorizer or a progress block): the session cannot be closed from there' ] ].
	self markClosed: #closed
]

{ #category : 'private' }
SQLiteSession >> configEnable: e indirect: i [
	"{ enabled. indirect. empty. memory used. changeset size } after setting e and i (-1 leaves them)"

	^ connection critical: [
		  | answer |
		  self checkUsable.
		  answer := SQLitePrimitives primSessionConfig: handle enable: e indirect: i.
		  answer sqliteFailed ifTrue: [ ^ answer signal ].
		  answer ]
]

{ #category : 'accessing' }
SQLiteSession >> connection [
	^ connection
]

{ #category : 'configuring' }
SQLiteSession >> enabled: aBoolean [
	"Record changes (true, the default) or not"

	self configEnable: (self switchValue: aBoolean) indirect: -1
]

{ #category : 'private' }
SQLiteSession >> switchValue: aBoolean [
	(aBoolean == true or: [ aBoolean == false ]) ifFalse: [ ^ SQLiteArgumentError signal: 'a session switch takes a Boolean' value: aBoolean ].
	^ aBoolean
		  ifTrue: [ 1 ]
		  ifFalse: [ 0 ]
]

{ #category : 'configuring' }
SQLiteSession >> indirect: aBoolean [
	"Mark the changes recorded from now on indirect (true) or direct (false, the default)"

	self configEnable: -1 indirect: (self switchValue: aBoolean)
]

{ #category : 'testing' }
SQLiteSession >> isClosed [
	^ handle isNil
]

{ #category : 'testing' }
SQLiteSession >> isEmpty [
	"Whether no change was recorded"

	^ (self configEnable: -1 indirect: -1) at: 3
]

{ #category : 'testing' }
SQLiteSession >> isEnabled [
	^ (self configEnable: -1 indirect: -1) at: 1
]

{ #category : 'testing' }
SQLiteSession >> isIndirect [
	^ (self configEnable: -1 indirect: -1) at: 2
]

{ #category : 'private' }
SQLiteSession >> markClosed: aSymbol [
	"I was closed, or my connection was: forget my handle"

	handle ifNil: [ ^ self ].
	handle := nil.
	closeReason := aSymbol.
	FinalizationRegistry default remove: self ifAbsent: [ nil ].
	connection removeChild: self
]

{ #category : 'accessing' }
SQLiteSession >> memoryUsed [
	"The bytes of SQLite's heap that I use"

	^ (self configEnable: -1 indirect: -1) at: 4
]

{ #category : 'changesets' }
SQLiteSession >> patchset [
	"A SQLiteChangeset in the patchset form of the changes recorded so far"

	^ self changesetPatchset: true
]

{ #category : 'printing' }
SQLiteSession >> printOn: aStream [
	super printOn: aStream.
	aStream
		nextPut: $(;
		nextPutAll: schema asString.
	handle ifNil: [ aStream nextPutAll: ' closed' ].
	aStream nextPut: $)
]

{ #category : 'accessing' }
SQLiteSession >> schema [
	^ schema
]

{ #category : 'initialization' }
SQLiteSession >> setConnection: aConnection schema: aSchema [
	| answer |
	aSchema isString ifFalse: [ ^ SQLiteArgumentError signal: 'a schema name is a String' value: aSchema ].
	connection := aConnection.
	schema := aSchema asString.
	answer := SQLitePrimitives primSessionCreate: aConnection handle schema: schema.
	answer sqliteFailed ifTrue: [ ^ answer signal ].
	(SQLitePrimitives isHandle: answer) ifFalse: [ ^ aConnection signal: (aConnection errorOfAnswer: answer) ].
	handle := answer.
	session := SQLitePrimitives session.
	FinalizationRegistry default add: self finalizer: (SQLiteHandleFinalizer handle: handle session: session).
	connection addChild: self
]
