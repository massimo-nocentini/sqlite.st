"
I am signalled when a database must be opened or used and the VM has no usable `SQLitePlugin`: the module is missing, or it speaks another protocol than the one of `SQLitePrimitives`. Nothing has been touched when I am signalled, and there is no fallback.

`SQLiteLimits`, `SQLiteValues` and `SQLiteConflictPolicy` need no plugin.
"
Class {
	#name : 'SQLiteUnavailable',
	#superclass : 'SQLiteError',
	#category : 'SQLite-Errors',
	#package : 'SQLite',
	#tag : 'Errors'
}

{ #category : 'signalling' }
SQLiteUnavailable class >> signalProtocol: anInteger expected: expectedInteger [
	"Signal that the plugin answers anInteger as its protocol, not expectedInteger"

	^ self new signal: 'SQLitePlugin speaks protocol ' , anInteger printString , ', not ' , expectedInteger printString
]

{ #category : 'accessing' }
SQLiteUnavailable >> defaultMessageText [
	^ 'SQLitePlugin not available'
]
