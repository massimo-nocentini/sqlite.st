"
I am signalled by the use of a connection, statement, cursor, blob, backup or session that is closed. `reason`:

- `#closed`: it was closed or released by `close` or `release`;
- `#released`: the plugin no longer knows its handle (its connection was closed, or `SQLite releaseAll`);
- `#restart`: it belongs to a previous session of the image (a connection cannot survive a restart: `reopen` opens it again).
"
Class {
	#name : 'SQLiteClosed',
	#superclass : 'SQLiteError',
	#instVars : [
		'reason'
	],
	#category : 'SQLite-Errors',
	#package : 'SQLite',
	#tag : 'Errors'
}

{ #category : 'signalling' }
SQLiteClosed class >> signalReason: aSymbol [
	^ self new
		  reason: aSymbol;
		  signal
]

{ #category : 'accessing' }
SQLiteClosed >> defaultMessageText [
	self reason = #restart ifTrue: [ ^ 'the object belongs to a previous session of the image (reopen its connection)' ].
	self reason = #released ifTrue: [ ^ 'the object was released in the SQLitePlugin' ].
	^ 'the object is closed'
]

{ #category : 'accessing' }
SQLiteClosed >> reason [
	"#closed, #released or #restart"

	^ reason ifNil: [ #closed ]
]

{ #category : 'accessing' }
SQLiteClosed >> reason: aSymbol [
	reason := aSymbol
]
