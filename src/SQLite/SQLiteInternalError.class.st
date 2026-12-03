"
I am a bug: a primitive of the `SQLitePlugin` failed for another reason than a stale handle or a full object memory (sqlite.st passed it something the contract refuses: `'sqlite.st bug: ...'`), or the plugin answered its status `-99` or a status sqlite.st does not know (`'SQLitePlugin bug: ...'`). Please report it.
"
Class {
	#name : 'SQLiteInternalError',
	#superclass : 'SQLiteError',
	#category : 'SQLite-Errors',
	#package : 'SQLite',
	#tag : 'Errors'
}

{ #category : 'signalling' }
SQLiteInternalError class >> signalFailure: errorCode [
	"Signal that a primitive failed with errorCode"

	^ self new signal: 'sqlite.st bug: a primitive of the SQLitePlugin failed with ' , errorCode printString
]
