"
I am the root of the errors of SQLite: `on: SQLiteError` catches every one of them.

- `code`: SQLite's primary result code (an extended code `bitAnd: 255`), or the plugin's negative status (`-7` a backup destination, `-10` a stale cursor...), or nil for an error of sqlite.st itself;
- `extendedCode`: SQLite's extended result code (every connection reports them);
- `messageText`: SQLite's message of the connection (`sqlite3_errmsg`), else the text of the code (`sqlite3_errstr`);
- `sql`: the SQL that failed, when there is one;
- `position`: the 1-based character of `sql` where SQLite saw the error (a syntax error at prepare), or nil;
- `transactionRolledBack`: whether SQLite rolled back the connection's transaction in the call that failed (autocommit went from 0 to 1): a timeout, a single-row write that ran out of memory or disk, and others. `transaction:` then stops at this error (`SQLiteTransactionLost`).

`classForCode:` picks the class of a primary code: `SQLiteBusy` 5, `SQLiteLocked` 6, `SQLiteNoMemory` 7, `SQLiteReadOnly` 8, `SQLiteInterrupted` 9, `SQLiteIOError` 10, `SQLiteCorrupt` 11 and 26, `SQLiteFull` 13, `SQLiteCantOpen` 14, `SQLiteTooBig` 18, `SQLiteConstraintViolation` 19, `SQLiteMisuse` 21, `SQLiteAuth` 23, `SQLiteRange` 25, else myself. `forStatus:` makes the error of a status of the plugin.

The stock `OutOfMemory` (the object memory is full) is a condition of the VM, not of SQLite, and escapes `on: SQLiteError`.
"
Class {
	#name : 'SQLiteError',
	#superclass : 'Error',
	#instVars : [
		'code',
		'extendedCode',
		'sql',
		'position',
		'transactionRolledBack'
	],
	#category : 'SQLite-Errors',
	#package : 'SQLite',
	#tag : 'Errors'
}

{ #category : 'accessing' }
SQLiteError class >> classForCode: anInteger [
	"The class of the error of SQLite's primary result code anInteger (see my comment)"

	#( 5 SQLiteBusy 6 SQLiteLocked 7 SQLiteNoMemory 8 SQLiteReadOnly 9 SQLiteInterrupted 10 SQLiteIOError 11 SQLiteCorrupt 13 SQLiteFull 14 SQLiteCantOpen 18 SQLiteTooBig 19 SQLiteConstraintViolation 21 SQLiteMisuse 23 SQLiteAuth 25 SQLiteRange 26 SQLiteCorrupt )
		pairsDo: [ :each :className | each = anInteger ifTrue: [ ^ self environment at: className ] ].
	^ SQLiteError
]

{ #category : 'instance creation' }
SQLiteError class >> extendedCode: anInteger [
	"A new error of the class of SQLite's (extended) result code anInteger"

	| primary |
	primary := anInteger bitAnd: 255.
	^ (self classForCode: primary) new
		  setCode: primary extendedCode: anInteger;
		  yourself
]

{ #category : 'instance creation' }
SQLiteError class >> extendedCode: anInteger message: aStringOrNil [
	"A new error of SQLite's result code anInteger with the message aStringOrNil (nil: the text of the code)"

	^ (self extendedCode: anInteger)
		  messageText: aStringOrNil;
		  yourself
]

{ #category : 'instance creation' }
SQLiteError class >> forStatus: anInteger [
	"A new error for the negative status anInteger of the plugin (-2 and -8 are handled by the cursor and never signalled)"

	anInteger = -1 ifTrue: [ ^ SQLiteTimeout new setCode: -1 extendedCode: -1 ].
	anInteger = -3 ifTrue: [
		^ (SQLiteError new setCode: -3 extendedCode: -3)
			  messageText: 'the handle table of the SQLitePlugin is full';
			  yourself ].
	anInteger = -4 ifTrue: [
		^ (SQLiteArgumentError new setCode: -4 extendedCode: -4)
			  messageText: 'a value SQLite cannot take';
			  yourself ].
	anInteger = -5 ifTrue: [
		^ (SQLiteTextError new setCode: -5 extendedCode: -5)
			  messageText: 'invalid UTF-8';
			  yourself ].
	anInteger = -7 ifTrue: [
		^ (SQLiteMisuse new setCode: -7 extendedCode: -7)
			  messageText: 'the connection is the destination of a live backup';
			  yourself ].
	anInteger = -9 ifTrue: [
		^ (SQLiteInterrupted new setCode: -9 extendedCode: -9)
			  reason: #user;
			  messageText: 'interrupted by the user';
			  yourself ].
	anInteger = -10 ifTrue: [
		^ (SQLiteMisuse new setCode: -10 extendedCode: -10)
			  messageText: 'the statement was reset under its cursor';
			  yourself ].
	^ (SQLiteInternalError new setCode: anInteger extendedCode: anInteger)
		  messageText: 'SQLitePlugin bug: status ' , anInteger printString;
		  yourself
]

{ #category : 'accessing' }
SQLiteError >> code [
	"SQLite's primary result code, the plugin's negative status, or nil"

	^ code
]

{ #category : 'accessing' }
SQLiteError >> defaultMessageText [
	"The text of my code (sqlite3_errstr), when the plugin is there"

	| text |
	(extendedCode isNil or: [ extendedCode < 0 ]) ifTrue: [ ^ self class name ].
	SQLitePrimitives isAvailable ifFalse: [ ^ 'SQLite error ' , extendedCode printString ].
	text := SQLitePrimitives primErrorString: extendedCode.
	^ text sqliteFailed
		  ifTrue: [ 'SQLite error ' , extendedCode printString ]
		  ifFalse: [ text ]
]

{ #category : 'accessing' }
SQLiteError >> extendedCode [
	"SQLite's extended result code, the plugin's negative status, or nil"

	^ extendedCode
]

{ #category : 'accessing' }
SQLiteError >> messageText [
	^ messageText ifNil: [ messageText := self defaultMessageText ]
]

{ #category : 'accessing' }
SQLiteError >> position [
	"The 1-based character of sql where SQLite saw the error, or nil"

	^ position
]

{ #category : 'accessing' }
SQLiteError >> position: anIntegerOrNil [
	position := anIntegerOrNil
]

{ #category : 'initialization' }
SQLiteError >> setCode: anInteger extendedCode: extended [
	code := anInteger.
	extendedCode := extended
]

{ #category : 'accessing' }
SQLiteError >> sql [
	"The SQL that failed, or nil"

	^ sql
]

{ #category : 'accessing' }
SQLiteError >> sql: aStringOrNil [
	sql := aStringOrNil
]

{ #category : 'accessing' }
SQLiteError >> transactionRolledBack [
	"Whether SQLite rolled back the transaction of the connection in the failing call"

	^ transactionRolledBack == true
]

{ #category : 'accessing' }
SQLiteError >> transactionRolledBack: aBoolean [
	transactionRolledBack := aBoolean
]
