"
I keep, on my class side, a weak set of the open connections of the image, so that quitting the image closes them (`SQLite class>>shutDown:`: a clean close checkpoints a WAL and removes its `-wal` and `-shm` files; the plugin itself is never told that the VM exits) and `SQLite releaseAll` marks them released. A connection that nothing else holds is collected, and its finalizer closes it.

My critical sections are short and never call a fetch of the plugin.
"
Class {
	#name : 'SQLiteRegistry',
	#superclass : 'Object',
	#classVars : [
		'Connections',
		'Lock'
	],
	#category : 'SQLite-Backends',
	#package : 'SQLite',
	#tag : 'Backends'
}

{ #category : 'registry' }
SQLiteRegistry class >> add: aConnection [
	self critical: [ self connectionSet add: aConnection ]
]

{ #category : 'registry' }
SQLiteRegistry class >> closeAll [
	"Close every open connection (at quit); errors are ignored, so that the image quits.  A connection whose block runs (stopped in a debugger) has its operations aborted first (SQLiteConnection>>#closeAtQuit)"

	self connections do: [ :each |
		[ each closeAtQuit ]
			on: Error
			do: [ :error | error return: nil ] ]
]

{ #category : 'private' }
SQLiteRegistry class >> connectionSet [
	^ Connections ifNil: [ Connections := WeakSet new ]
]

{ #category : 'registry' }
SQLiteRegistry class >> connections [
	"The open connections, as an Array"

	^ self critical: [ self connectionSet asArray reject: [ :each | each isNil ] ]
]

{ #category : 'private' }
SQLiteRegistry class >> critical: aBlock [
	^ (Lock ifNil: [ Lock := Semaphore forMutualExclusion ]) critical: aBlock
]

{ #category : 'registry' }
SQLiteRegistry class >> forgetAll: aSymbol [
	"Mark every connection closed with the reason aSymbol (after SQLite releaseAll: the plugin closed them) and forget them"

	| all |
	all := self critical: [
		       | each |
		       each := self connectionSet asArray reject: [ :one | one isNil ].
		       Connections := nil.
		       each ].
	all do: [ :each | each markClosed: aSymbol ]
]

{ #category : 'registry' }
SQLiteRegistry class >> remove: aConnection [
	self critical: [ self connectionSet remove: aConnection ifAbsent: [ nil ] ]
]
