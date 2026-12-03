"
I release a handle of the `SQLitePlugin` when its object (a `SQLiteConnection`, `SQLiteStatement`, `SQLiteBlob`, `SQLiteBackup` or `SQLiteSession`) is collected (`FinalizationRegistry default` sends me `finalize`). I hold only the SmallInteger `handle` and the session of the image it belongs to (`SQLitePrimitives session`), never the object.

I release nothing after an image restart (the plugin was loaded again: the handle names nothing), nor without the plugin, and at most once. The order in which finalizers run does not matter: releasing a connection releases its children in the plugin, and releasing a child afterwards is a no-op. An explicit `close` or `release` frees the handle at once and removes my entry from the registry, so that I never free a slot the plugin has reused.
"
Class {
	#name : 'SQLiteHandleFinalizer',
	#superclass : 'Object',
	#instVars : [
		'handle',
		'session'
	],
	#category : 'SQLite-Backends',
	#package : 'SQLite',
	#tag : 'Backends'
}

{ #category : 'instance creation' }
SQLiteHandleFinalizer class >> handle: anInteger session: aSession [
	^ self new setHandle: anInteger session: aSession
]

{ #category : 'finalization' }
SQLiteHandleFinalizer >> finalize [
	"Release the handle, once, when it belongs to this session and the plugin is there"

	| h |
	h := handle.
	handle := nil.
	h ifNil: [ ^ self ].
	(session == SQLitePrimitives session and: [ SQLitePrimitives isAvailable ]) ifTrue: [ SQLitePrimitives primRelease: h ]
]

{ #category : 'accessing' }
SQLiteHandleFinalizer >> handle [
	^ handle
]

{ #category : 'initialization' }
SQLiteHandleFinalizer >> setHandle: anInteger session: aSession [
	handle := anInteger.
	session := aSession
]
