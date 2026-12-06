"
I am the error code of a failed primitive of the `SQLitePlugin` (`ec`: a Symbol such as `#'bad argument'`, `#'bad index'`, `#'not found'`, `#'no modification'`, `#'bad number of arguments'` or `#'insufficient object memory'`). A missing module also fails with `#'not found'` (or no error code): `isUnavailable` tells it apart from a stale handle with `SQLitePrimitives isAvailable`.

A primitive of the plugin fails only on misuse (wrong argument kinds or counts, numbers out of range, a stale handle, a read-only or aliased destination); SQLite's outcomes and the plugin's statuses are answers. So a failure is a bug of sqlite.st, which `signal` turns into a `SQLiteInternalError`, except:

- `#'not found'`: the handle is stale (its connection was closed, `SQLite releaseAll`, or a handle of a previous session): `SQLiteClosed` with the reason `#released`;
- `#'insufficient object memory'`: the stock `OutOfMemory` (the VM has already run the primitive again after a scavenge and after a full GC);
- `#'inappropriate operation'`: a statement that a block of the image runs inside (the group `Callbacks`) is stepped, reset, bound or released from that block, or its connection is used from an authorizer or progress block, or released: `SQLiteMisuse`;
- no module: `SQLiteUnavailable`.
"
Class {
	#name : 'SQLiteFailure',
	#superclass : 'Object',
	#instVars : [
		'ec'
	],
	#category : 'SQLite-Backends',
	#package : 'SQLite',
	#tag : 'Backends'
}

{ #category : 'instance creation' }
SQLiteFailure class >> on: errorCode [
	"The error code of a failed primitive of the plugin (nil when the module is missing)"

	^ self new
		  ec: errorCode;
		  yourself
]

{ #category : 'accessing' }
SQLiteFailure >> ec [
	^ ec
]

{ #category : 'accessing' }
SQLiteFailure >> ec: errorCode [
	ec := errorCode
]

{ #category : 'testing' }
SQLiteFailure >> isBusyWithBlock [
	"Whether the handle is busy with an operation of the callback kit (PrimErrInappropriate, 6): a block of the image runs inside SQLite on it"

	^ ec = #'inappropriate operation' or: [ ec = 6 ]
]

{ #category : 'testing' }
SQLiteFailure >> isNoMemory [
	"Whether an object allocation of the primitive failed (PrimErrNoMemory, 9)"

	^ ec = #'insufficient object memory' or: [ ec = 9 ]
]

{ #category : 'testing' }
SQLiteFailure >> isNotFound [
	"Whether the handle was stale, released or forged (PrimErrNotFound, 11)"

	^ ec = #'not found' or: [ ec = 11 ]
]

{ #category : 'testing' }
SQLiteFailure >> isUnavailable [
	"Whether the module could not be loaded: the VM answers #'not found' (or no error code) for a missing module, which pluginInfo tells apart from a stale handle"

	^ ec isNil or: [ self isNotFound and: [ SQLitePrimitives isAvailable not ] ]
]

{ #category : 'printing' }
SQLiteFailure >> printOn: aStream [
	super printOn: aStream.
	aStream
		nextPut: $(;
		print: ec;
		nextPut: $)
]

{ #category : 'signalling' }
SQLiteFailure >> signal [
	"Signal the error of this failure: SQLiteUnavailable without the module, OutOfMemory, SQLiteClosed for a stale handle, else SQLiteInternalError (a bug of sqlite.st)"

	self isUnavailable ifTrue: [ ^ SQLitePrimitives signalUnavailable ].
	self isNoMemory ifTrue: [ ^ OutOfMemory signal ].
	self isNotFound ifTrue: [ ^ SQLiteClosed signalReason: #released ].
	self isBusyWithBlock ifTrue: [
		^ (SQLiteMisuse new setCode: 21 extendedCode: 21) signal:
			  'the statement or the connection is busy: a block of the image that SQLite calls runs on it (it cannot be released, reset, bound or stepped from there, and an authorizer or progress block cannot use its connection)' ].
	^ SQLiteInternalError signalFailure: ec
]

{ #category : 'testing' }
SQLiteFailure >> sqliteFailed [
	"Whether a primitive call failed: I am a failure"

	^ true
]
