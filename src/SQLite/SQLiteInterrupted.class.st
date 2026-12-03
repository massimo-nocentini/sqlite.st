"
I am signalled for SQLite's result code 9 `SQLITE_INTERRUPT` that the plugin's deadline did not cause (`reason` `#other`). There is no user interrupt of a running step (the plugin's status `-9` is reserved; only a timeout stops a step). A statement that was interrupted was reset: it does not resume. My subclass `SQLiteTimeout` is the timeout of the connection or the statement.
"
Class {
	#name : 'SQLiteInterrupted',
	#superclass : 'SQLiteError',
	#instVars : [
		'reason'
	],
	#category : 'SQLite-Errors',
	#package : 'SQLite',
	#tag : 'Errors'
}

{ #category : 'accessing' }
SQLiteInterrupted >> reason [
	"#timeout or #other"

	^ reason ifNil: [ #other ]
]

{ #category : 'accessing' }
SQLiteInterrupted >> reason: aSymbol [
	reason := aSymbol
]
