"
I am the statement cache of a connection: the prepared statements of its one-shot forms (`execute:with:`, `query:with:`, `valueOf:with:`, `rowsOf:with:`, `insert:with:`, and the transaction control of `transaction:`), at most `capacity` (32 by default; 0 disables me), kept by their SQL String and evicted least recently used first.

A statement is checked out while it runs or while a cursor reads it, so that two users never share one: a second user of the same SQL meanwhile gets a fresh statement, and the spare one is released when both are checked in. Checking a statement in resets it when it is still running and drops the limits given to it (`timeout:`, `textMode:`), so that its later users get the connection's; a statement of a previous session of the image is never handed out. Evicted statements are released; `close` and `reopen` of the connection empty me. Preparing a statement once instead of at every call saves most of the work of a short statement.

I am used inside the critical section of my connection only.
"
Class {
	#name : 'SQLiteStatementCache',
	#superclass : 'Object',
	#instVars : [
		'connection',
		'capacity',
		'idle',
		'order'
	],
	#category : 'SQLite-Backends',
	#package : 'SQLite',
	#tag : 'Backends'
}

{ #category : 'instance creation' }
SQLiteStatementCache class >> on: aConnection [
	^ self new setConnection: aConnection
]

{ #category : 'accessing' }
SQLiteStatementCache >> capacity [
	^ capacity
]

{ #category : 'accessing' }
SQLiteStatementCache >> capacity: anInteger [
	(anInteger isInteger and: [ anInteger >= 0 ]) ifFalse: [
		^ SQLiteArgumentError signal: 'the statement cache size is an Integer of at least 0' value: anInteger ].
	capacity := anInteger.
	self trim
]

{ #category : 'using' }
SQLiteStatementCache >> checkIn: aStatement [
	"Take aStatement back: keep it (reset when it is still running) or release it; a statement of a previous session of the image is only marked closed (its handle is stale)"

	aStatement isClosed ifTrue: [ ^ self ].
	aStatement isOfThisSession ifFalse: [
		aStatement markClosed: #restart.
		^ self ].
	(capacity = 0 or: [ idle includesKey: aStatement sql ]) ifTrue: [ ^ aStatement release ].
	aStatement resetIfRunning.
	aStatement forgetOwnLimits.
	idle at: aStatement sql put: aStatement.
	order addLast: aStatement sql.
	self trim
]

{ #category : 'using' }
SQLiteStatementCache >> checkOut: sql [
	"A statement of sql for one user: an idle one, else a new one"

	| statement |
	statement := idle removeKey: sql ifAbsent: [ nil ].
	statement ifNil: [ ^ connection newStatement: sql ].
	order remove: sql ifAbsent: [ nil ].
	(statement isClosed or: [ statement isOfThisSession not ]) ifTrue: [
		statement markClosed: #restart.
		^ connection newStatement: sql ].
	^ statement
]

{ #category : 'using' }
SQLiteStatementCache >> forget [
	"Forget every statement (their connection was closed: the plugin released them)"

	idle := Dictionary new.
	order := OrderedCollection new
]

{ #category : 'initialization' }
SQLiteStatementCache >> initialize [
	super initialize.
	capacity := 32.
	self forget
]

{ #category : 'using' }
SQLiteStatementCache >> releaseAll [
	"Release every statement I keep"

	| statements |
	statements := idle values.
	self forget.
	statements do: [ :each | each release ]
]

{ #category : 'initialization' }
SQLiteStatementCache >> setConnection: aConnection [
	connection := aConnection
]

{ #category : 'accessing' }
SQLiteStatementCache >> size [
	"The statements I keep"

	^ idle size
]

{ #category : 'private' }
SQLiteStatementCache >> trim [
	[ order size > capacity ] whileTrue: [ (idle removeKey: order removeFirst ifAbsent: [ nil ]) ifNotNil: [ :statement | statement release ] ]
]
