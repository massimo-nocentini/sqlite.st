"
I am the entry of the progress block of the image in a `SQLiteCallbacks` registry. The plugin asks it while a statement of the connection runs, at most once per its period of SQLite's time (the time spent in the image's blocks is not counted): my block gets the time the execution of the statement has spent in SQLite (a Duration; it may take no argument) and answers false to stop the statement (`SQLiteInterrupted`, which resets it), anything else to let it go on.

The block may not use its connection (SQLite's rule: `SQLiteMisuse`).
"
Class {
	#name : 'SQLiteProgressCallback',
	#superclass : 'Object',
	#instVars : [
		'block',
		'callbacks'
	],
	#category : 'SQLite-Callbacks',
	#package : 'SQLite-Callbacks'
}

{ #category : 'instance creation' }
SQLiteProgressCallback class >> block: aBlock callbacks: aCallbacks [

	^ self new setBlock: aBlock callbacks: aCallbacks
]

{ #category : 'accessing' }
SQLiteProgressCallback >> block [

	^ block
]

{ #category : 'initialization' }
SQLiteProgressCallback >> setBlock: aBlock callbacks: aCallbacks [

	block := aBlock.
	callbacks := aCallbacks
]

{ #category : 'evaluating' }
SQLiteProgressCallback >> valueWithArguments: request [
	"SQLite's request {microseconds of SQLite's time in this call. progress callbacks}: false stops the statement"

	| microseconds |
	microseconds := request first + (callbacks currentStatement
		                 ifNil: [ 0 ]
		                 ifNotNil: [ :statement | statement callbackElapsedMicroseconds ]).
	^ (block cull: (Duration microSeconds: microseconds)) ~~ false
]
