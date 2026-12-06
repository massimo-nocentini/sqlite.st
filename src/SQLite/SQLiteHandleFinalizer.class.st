"
I release a handle of the `SQLitePlugin` when its object (a `SQLiteConnection`, `SQLiteStatement`, `SQLiteBlob`, `SQLiteBackup` or `SQLiteSession`) is collected (`FinalizationRegistry default` sends me `finalize`). I hold only the SmallInteger `handle` and the session of the image it belongs to (`SQLitePrimitives session`), never the object.

I release nothing after an image restart (the plugin was loaded again: the handle names nothing), nor without the plugin, and at most once. The order in which finalizers run does not matter: releasing a connection releases its children in the plugin, and releasing a child afterwards is a no-op. An explicit `close` or `release` frees the handle at once and removes my entry from the registry, so that I never free a slot the plugin has reused.

The plugin refuses a release while a block of the image runs inside SQLite on the handle's connection (the group `Callbacks`: an authorizer or a progress block of the connection, or an operation that steps the statement). Such a handle is kept on my class side (`deferred`) and released again by `releaseDeferred`, which the group `Callbacks` sends when an operation ends and which every later finalization sends too; a handle is never kept past its connection's close, which releases it in the plugin (its release then answers false). A kept handle cannot name another object: the plugin's handles carry a generation.
"
Class {
	#name : 'SQLiteHandleFinalizer',
	#superclass : 'Object',
	#instVars : [
		'handle',
		'session'
	],
	#classVars : [
		'Deferred',
		'DeferredLock'
	],
	#category : 'SQLite-Backends',
	#package : 'SQLite',
	#tag : 'Backends'
}

{ #category : 'instance creation' }
SQLiteHandleFinalizer class >> handle: anInteger session: aSession [
	^ self new setHandle: anInteger session: aSession
]

{ #category : 'deferred releases' }
SQLiteHandleFinalizer class >> deferred [
	"The handles whose release the plugin refused (a block of the image ran on their connection), each with its session, as an Array"

	^ self deferredCritical: [ Deferred ifNil: [ #(  ) ] ifNotNil: [ :all | all asArray ] ]
]

{ #category : 'private' }
SQLiteHandleFinalizer class >> deferredCritical: aBlock [

	^ (DeferredLock ifNil: [ DeferredLock := Semaphore forMutualExclusion ]) critical: aBlock
]

{ #category : 'deferred releases' }
SQLiteHandleFinalizer class >> release: aHandle session: aSession [
	"Release aHandle when it belongs to this session and the plugin is there; when the plugin refuses because a block of the image runs inside SQLite on its connection, keep it for releaseDeferred"

	| answer |
	(aSession == SQLitePrimitives session and: [ SQLitePrimitives isAvailable ]) ifFalse: [ ^ self ].
	answer := SQLitePrimitives primRelease: aHandle.
	(answer sqliteFailed and: [ answer isBusyWithBlock ]) ifTrue: [
		self deferredCritical: [ (Deferred ifNil: [ Deferred := OrderedCollection new ]) add: aHandle -> aSession ] ]
]

{ #category : 'deferred releases' }
SQLiteHandleFinalizer class >> releaseDeferred [
	"Release again the handles whose release was refused; those still refused are kept"

	| all |
	Deferred isEmptyOrNil ifTrue: [ ^ self ].
	all := self deferredCritical: [
		       | taken |
		       taken := Deferred.
		       Deferred := nil.
		       taken ].
	all ifNotNil: [ all do: [ :each | self release: each key session: each value ] ]
]

{ #category : 'finalization' }
SQLiteHandleFinalizer >> finalize [
	"Release the handle, once, when it belongs to this session and the plugin is there (later, when a block of the image runs on its connection: see the class comment); then the handles kept before"

	| h |
	h := handle.
	handle := nil.
	h ifNil: [ ^ self ].
	self class release: h session: session.
	self class releaseDeferred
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
