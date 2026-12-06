"
I am a backup of a schema of one connection (the source) into a schema of another (the destination), copied by SQLite page by page (`sqlite3_backup`). `SQLiteConnection>>backupTo:` makes and drives one by itself; `newBackupTo:` (or `newBackupTo:do:`) gives me to the caller, who steps me:

- `step: pages` copies up to `pages` pages (1 to 1024) and answers true when the backup is done; a busy or locked step is retried until the source's `busyTimeout`;
- `remaining` and `pageCount`: the pages left and the pages of the source, after the last step;
- `isDone`, `isClosed`; `finish` releases me (also when I am not done: the destination keeps what was copied so far, in SQLite's terms an incomplete copy is rolled back).

Each step holds both connections' Mutexes, taken in the order of their handles. Between two steps, and until I am finished, the plugin refuses every statement on the destination (`SQLiteMisuse`, status `-7`) and another backup into or from it. A write to the source through the source connection is carried into the copy; a write through another connection makes the next step start again.

A step that fails ends me (the later steps answer the same error); I must still be finished. Closing either connection closes me.
"
Class {
	#name : 'SQLiteBackup',
	#superclass : 'Object',
	#instVars : [
		'source',
		'destination',
		'handle',
		'session',
		'closeReason',
		'remaining',
		'pageCount',
		'done'
	],
	#category : 'SQLite-Core',
	#package : 'SQLite',
	#tag : 'Core'
}

{ #category : 'instance creation' }
SQLiteBackup class >> from: aSource schema: sourceSchema to: aDestination schema: destinationSchema [
	"Inside both connections' critical sections: a new backup in the plugin"

	^ self new setFrom: aSource schema: sourceSchema to: aDestination schema: destinationSchema
]

{ #category : 'private' }
SQLiteBackup >> basicStep: pages [
	"Inside both critical sections: one step of up to pages pages, retried while busy; answer true when done"

	| answer start error |
	self checkUsable.
	done ifTrue: [ ^ true ].
	[
	| header |
	header := WordArray new: 4.
	answer := SQLitePrimitives primBackupStep: handle pages: pages header: header.
	answer sqliteFailed ifTrue: [ ^ answer signal ].
	remaining := header at: 1.
	pageCount := header at: 2.
	(answer > 0 and: [ (answer bitAnd: 255) = 5 or: [ (answer bitAnd: 255) = 6 ] ]) and: [
		source waitBusySince: (start ifNil: [ start := Time millisecondClockValue ]) ] ] whileTrue.
	answer = 0 ifTrue: [ ^ false ].
	answer = 101 ifTrue: [
		done := true.
		^ true ].
	error := destination errorOfAnswer: answer.
	^ destination signal: error
]

{ #category : 'private' }
SQLiteBackup >> checkUsable [
	"Signal SQLiteUnavailable without the plugin, SQLiteClosed when I (or a connection of mine) am closed or of a previous session"

	source checkUsable.
	destination checkUsable.
	handle ifNil: [ ^ SQLiteClosed signalReason: (closeReason ifNil: [ #closed ]) ].
	session == SQLitePrimitives session ifFalse: [
		self markClosed: #restart.
		^ SQLiteClosed signalReason: #restart ]
]

{ #category : 'accessing' }
SQLiteBackup >> destination [
	^ destination
]

{ #category : 'lifecycle' }
SQLiteBackup >> finish [
	"Release me in the plugin now (done or not); the destination takes statements again.  Finishing twice does nothing. When the plugin refuses (an authorizer or a progress block of my source runs: SQLite's rule), signal SQLiteMisuse and change nothing: I stay live"

	| h answer |
	h := handle ifNil: [ ^ self ].
	(session == SQLitePrimitives session and: [ SQLitePrimitives isAvailable ]) ifTrue: [
		answer := SQLitePrimitives primRelease: h.
		(answer sqliteFailed and: [ answer isBusyWithBlock ]) ifTrue: [
			^ (SQLiteMisuse new setCode: 21 extendedCode: 21) signal: 'a block of the image runs inside SQLite on this connection (an authorizer or a progress block): the backup cannot be finished from there' ] ].
	self markClosed: #closed
]

{ #category : 'testing' }
SQLiteBackup >> isClosed [
	^ handle isNil
]

{ #category : 'testing' }
SQLiteBackup >> isDone [
	"Whether the last step copied the last page"

	^ done
]

{ #category : 'private' }
SQLiteBackup >> markClosed: aSymbol [
	"I was finished, or a connection of mine was closed: forget my handle"

	handle ifNil: [ ^ self ].
	handle := nil.
	closeReason := aSymbol.
	FinalizationRegistry default remove: self ifAbsent: [ nil ].
	source removeChild: self.
	destination removeChild: self
]

{ #category : 'accessing' }
SQLiteBackup >> pageCount [
	"The pages of the source schema, as of the last step (nil before the first)"

	^ pageCount
]

{ #category : 'printing' }
SQLiteBackup >> printOn: aStream [
	super printOn: aStream.
	aStream nextPut: $(.
	remaining ifNotNil: [
		aStream
			print: pageCount - remaining;
			nextPut: $/;
			print: pageCount;
			nextPutAll: ' pages' ].
	handle ifNil: [ aStream nextPutAll: ' finished' ].
	aStream nextPut: $)
]

{ #category : 'accessing' }
SQLiteBackup >> remaining [
	"The pages still to copy, as of the last step (nil before the first)"

	^ remaining
]

{ #category : 'initialization' }
SQLiteBackup >> setFrom: aSource schema: sourceSchema to: aDestination schema: destinationSchema [
	| answer |
	(sourceSchema isString and: [ destinationSchema isString ]) ifFalse: [
		^ SQLiteArgumentError signal: 'a schema name is a String' value: {
				  sourceSchema.
				  destinationSchema } ].
	source := aSource.
	destination := aDestination.
	done := false.
	answer := SQLitePrimitives
		          primBackupInit: aDestination handle
		          schema: destinationSchema
		          from: aSource handle
		          schema: sourceSchema.
	answer sqliteFailed ifTrue: [ ^ answer signal ].
	(SQLitePrimitives isHandle: answer) ifFalse: [ ^ aDestination signal: (aDestination errorOfAnswer: answer) ].
	handle := answer.
	session := SQLitePrimitives session.
	FinalizationRegistry default add: self finalizer: (SQLiteHandleFinalizer handle: handle session: session).
	source addChild: self.
	destination addChild: self
]

{ #category : 'accessing' }
SQLiteBackup >> source [
	^ source
]

{ #category : 'running' }
SQLiteBackup >> step: pages [
	"Copy up to pages pages (1 to 1024; a step cannot be interrupted, so it is bounded); answer true when the backup is done.  A busy or locked step is retried until busyTimeout"

	(pages isInteger and: [ pages between: 1 and: 1024 ]) ifFalse: [
		^ SQLiteArgumentError signal: 'a backup step copies 1 to 1024 pages' value: pages ].
	^ source with: destination critical: [ self basicStep: pages ]
]
