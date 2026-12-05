"
I am the limits of a connection, a value object that every connection copies (`SQLite defaultLimits` for a new one; `connection limits:` to change them):

- `rowsPerBatch` (1 to 4096, 256 by default): the rows one call of the plugin fetches at most;
- `firstBatchRows` (1 to 4096, 16 by default): the rows of the first call of the plugin of a cursor whose first pull is `nextBatch` (as lazy sequences read it), and of `valueOf:`; each later call of such a cursor fetches twice as many as the one before, up to `rowsPerBatch` (16, 32, 64, 128, 256, 256, ...), so that a lazy `take: 10` does not pay for a whole batch, while reading every row makes only a few more calls. `firstBatchRows: limits rowsPerBatch` gives every call the full batch. A cursor first read by `next`, `atEnd`, `do:` or the enumerations built on it (`rowsOf:`), `execute:` and the writes fetch `rowsPerBatch` rows at every call, as before;
- `byteCap` (bytes, 1 MiB by default): a batch ends after a row that reaches it (a larger row comes alone);
- `timeSlice` (milliseconds; nil: the plugin's default, 50 natively and 20 on WebAssembly; 0: none): a batch ends between two rows after it, so that the image runs between the calls (a cursor yields then); it is also the period of the busy retry;
- `timeout` (milliseconds, or nil: none, the default): the time one execution of a statement may spend in SQLite, summed over its calls; past it the statement is cut and `SQLiteTimeout` is signalled. There is no default timeout: on the web VM a step blocks the worker, and a Stop pressed during a step that does not end within about 3 s replaces the worker and loses the unsaved changes, so set one there (for example `connection timeout: 2 seconds`) for long or untrusted queries; natively a runaway statement (an endless recursive CTE) blocks the image until it ends or the process is killed;
- `textMode` (`#string` by default: TEXT as a ByteString or WideString with U+FFFD for each invalid UTF-8 byte; `#strict`: invalid UTF-8 signals `SQLiteTextError`; `#utf8`: TEXT as the ByteArray of its UTF-8 bytes);
- `busyTimeout` (milliseconds, 5000 by default): how long a busy statement is retried, and how long a process waits for a connection that another process is using;
- the SQL limits of SQLite (`limitAt:` / `limitAt:put:` with the names of `SQLitePrimitives limitNames`: `#length #sqlLength #column #exprDepth #compoundSelect #vdbeOp #functionArg #attached #likePatternLength #variableNumber #triggerDepth #schema #triggerSteps #parserDepth`; nil keeps the plugin's value at open, which is its cap for the platform). The plugin clamps every value to its caps. `#attached` is always nil here: ATTACH and `VACUUM INTO` are turned on only by a connection's `allowAttach:`, so neither `limits:` nor `SQLite defaultLimits:` can turn them on or off.

The setters of times take milliseconds or a Duration. `SQLiteLimits strict` has sqlite.org's small limits for untrusted SQL or files (`SQLite openUntrusted:`) and a timeout of 1 s.
"
Class {
	#name : 'SQLiteLimits',
	#superclass : 'Object',
	#instVars : [
		'rowsPerBatch',
		'firstBatchRows',
		'byteCap',
		'timeSlice',
		'timeout',
		'textMode',
		'busyTimeout',
		'sqlLimits'
	],
	#category : 'SQLite-Core',
	#package : 'SQLite',
	#tag : 'Core'
}

{ #category : 'instance creation' }
SQLiteLimits class >> default [
	"The limits of a new connection: the plugin's defaults (when it is there), no timeout, busy retry for 5 s"

	^ self new
]

{ #category : 'converting' }
SQLiteLimits class >> milliseconds: aDurationOrInteger [
	"The milliseconds of a Duration or an Integer; nil stays nil"

	aDurationOrInteger ifNil: [ ^ nil ].
	aDurationOrInteger isInteger ifTrue: [ ^ aDurationOrInteger ].
	(aDurationOrInteger isKindOf: Duration) ifTrue: [ ^ aDurationOrInteger asMilliSeconds ].
	^ SQLiteArgumentError signal: 'not a time: ' , aDurationOrInteger printString value: aDurationOrInteger
]

{ #category : 'instance creation' }
SQLiteLimits class >> strict [
	"sqlite.org's limits for untrusted SQL or files (sqlite.org/security.html), and a timeout of 1 s"

	^ self new
		  limitAt: #length put: 100000;
		  limitAt: #sqlLength put: 100000;
		  limitAt: #column put: 100;
		  limitAt: #exprDepth put: 10;
		  limitAt: #compoundSelect put: 3;
		  limitAt: #vdbeOp put: 25000;
		  limitAt: #functionArg put: 8;
		  limitAt: #likePatternLength put: 50;
		  limitAt: #variableNumber put: 10;
		  limitAt: #triggerDepth put: 10;
		  limitAt: #schema put: 100;
		  limitAt: #parserDepth put: 100;
		  timeout: 1000;
		  yourself
]

{ #category : 'comparing' }
SQLiteLimits >> = anObject [
	^ self class = anObject class and: [
		  rowsPerBatch = anObject rowsPerBatch and: [
			  self firstBatchRows = anObject firstBatchRows and: [
				  byteCap = anObject byteCap and: [
					  timeSlice = anObject timeSlice and: [
						  timeout = anObject timeout and: [
							  textMode = anObject textMode and: [ busyTimeout = anObject busyTimeout and: [ sqlLimits = anObject sqlLimits ] ] ] ] ] ] ] ]
]

{ #category : 'accessing' }
SQLiteLimits >> busyTimeout [
	"Milliseconds"

	^ busyTimeout
]

{ #category : 'accessing' }
SQLiteLimits >> busyTimeout: aDurationOrInteger [
	| ms |
	ms := self class milliseconds: aDurationOrInteger.
	(ms isNil or: [ ms < 0 ]) ifTrue: [ ^ SQLiteArgumentError signal: 'busyTimeout must be a time of at least 0' value: aDurationOrInteger ].
	busyTimeout := ms
]

{ #category : 'accessing' }
SQLiteLimits >> byteCap [
	"Bytes"

	^ byteCap
]

{ #category : 'accessing' }
SQLiteLimits >> byteCap: anInteger [
	(anInteger isInteger and: [ anInteger between: 1 and: 16rFFFFFFFF ]) ifFalse: [
		^ SQLiteArgumentError signal: 'byteCap must be an Integer from 1 to 16rFFFFFFFF' value: anInteger ].
	byteCap := anInteger
]

{ #category : 'accessing' }
SQLiteLimits >> firstBatchRows [
	"The rows of the first call of the plugin (at most rowsPerBatch) of a cursor first read by nextBatch, and of valueOf:; each later call of that cursor fetches twice as many, up to rowsPerBatch. (Nil in limits made before I had it, as by an older sqlite.st loaded in the image: the default.)"

	^ firstBatchRows ifNil: [ 16 ]
]

{ #category : 'accessing' }
SQLiteLimits >> firstBatchRows: anInteger [
	(anInteger isInteger and: [ anInteger between: 1 and: 4096 ]) ifFalse: [
		^ SQLiteArgumentError signal: 'firstBatchRows must be an Integer from 1 to 4096' value: anInteger ].
	firstBatchRows := anInteger
]

{ #category : 'comparing' }
SQLiteLimits >> hash [
	^ (((rowsPerBatch hash bitXor: self firstBatchRows hash) bitXor: byteCap hash) bitXor: (timeout hash bitXor: textMode hash)) bitXor: sqlLimits hash
]

{ #category : 'initialization' }
SQLiteLimits >> initialize [
	super initialize.
	rowsPerBatch := 256.
	byteCap := 1048576.
	SQLitePrimitives pluginInfo ifNotNil: [ :info |
		rowsPerBatch := info at: 11.
		byteCap := info at: 13 ].
	firstBatchRows := 16.
	timeSlice := nil.
	timeout := nil.
	textMode := #string.
	busyTimeout := 5000.
	sqlLimits := Array new: SQLitePrimitives limitNames size
]

{ #category : 'accessing' }
SQLiteLimits >> limitAt: aSymbol [
	"The SQL limit named aSymbol, or nil (the plugin's value at open)"

	^ sqlLimits at: (self limitIndexOf: aSymbol)
]

{ #category : 'accessing' }
SQLiteLimits >> limitAt: aSymbol put: anIntegerOrNil [
	(anIntegerOrNil isNil or: [ anIntegerOrNil isInteger and: [ anIntegerOrNil >= 0 ] ]) ifFalse: [
		^ SQLiteArgumentError signal: 'a limit is an Integer of at least 0, or nil' value: anIntegerOrNil ].
	(aSymbol = #attached and: [ anIntegerOrNil notNil ]) ifTrue: [
		^ SQLiteArgumentError signal: 'ATTACH is the connection''s allowAttach:, not a limit' value: anIntegerOrNil ].
	^ sqlLimits at: (self limitIndexOf: aSymbol) put: anIntegerOrNil
]

{ #category : 'private' }
SQLiteLimits >> limitIndexOf: aSymbol [
	"The 1-based index of the limit aSymbol"

	| index |
	index := SQLitePrimitives limitNames indexOf: aSymbol.
	index = 0 ifTrue: [ ^ SQLiteArgumentError signal: 'no limit ' , aSymbol printString value: aSymbol ].
	^ index
]

{ #category : 'copying' }
SQLiteLimits >> postCopy [
	super postCopy.
	sqlLimits := sqlLimits copy
]

{ #category : 'printing' }
SQLiteLimits >> printOn: aStream [
	super printOn: aStream.
	aStream
		nextPutAll: '(rows '; print: rowsPerBatch;
		nextPutAll: ' first '; print: self firstBatchRows;
		nextPutAll: ' bytes '; print: byteCap;
		nextPutAll: ' slice '; print: timeSlice;
		nextPutAll: ' timeout '; print: timeout;
		nextPutAll: ' '; print: textMode;
		nextPutAll: ' busy '; print: busyTimeout.
	SQLitePrimitives limitNames doWithIndex: [ :name :i |
		(sqlLimits at: i) ifNotNil: [ :value |
			aStream
				space;
				nextPutAll: name;
				space;
				print: value ] ].
	aStream nextPut: $)
]

{ #category : 'accessing' }
SQLiteLimits >> rowsPerBatch [
	^ rowsPerBatch
]

{ #category : 'accessing' }
SQLiteLimits >> rowsPerBatch: anInteger [
	(anInteger isInteger and: [ anInteger between: 1 and: 4096 ]) ifFalse: [
		^ SQLiteArgumentError signal: 'rowsPerBatch must be an Integer from 1 to 4096' value: anInteger ].
	rowsPerBatch := anInteger
]

{ #category : 'accessing' }
SQLiteLimits >> sqlLimits [
	"A copy of the SQL limits by the index of SQLitePrimitives limitNames (nil: the plugin's value at open); limitAt:put: changes them, and #attached stays nil"

	^ sqlLimits copy
]

{ #category : 'accessing' }
SQLiteLimits >> textMode [
	"#string, #strict or #utf8"

	^ textMode
]

{ #category : 'accessing' }
SQLiteLimits >> textMode: aSymbol [
	(#( #string #strict #utf8 ) includes: aSymbol) ifFalse: [
		^ SQLiteArgumentError signal: 'the text mode is #string, #strict or #utf8' value: aSymbol ].
	textMode := aSymbol
]

{ #category : 'accessing' }
SQLiteLimits >> textModeCode [
	"The text mode of the plugin: 0 replace, 1 strict, 2 raw UTF-8"

	^ #( #string #strict #utf8 ) indexOf: textMode
]

{ #category : 'accessing' }
SQLiteLimits >> timeSlice [
	"Milliseconds, nil (the plugin's default) or 0 (none)"

	^ timeSlice
]

{ #category : 'accessing' }
SQLiteLimits >> timeSlice: aDurationOrInteger [
	| ms |
	ms := self class milliseconds: aDurationOrInteger.
	(ms isNil or: [ ms between: 0 and: 16rFFFFFFFE ]) ifFalse: [
		^ SQLiteArgumentError signal: 'timeSlice must be nil or a time of at least 0' value: aDurationOrInteger ].
	timeSlice := ms
]

{ #category : 'accessing' }
SQLiteLimits >> timeSliceMilliseconds [
	"The time slice in milliseconds: mine, or the plugin's default (50 without the plugin)"

	timeSlice ifNotNil: [ :ms | ^ ms ].
	^ SQLitePrimitives pluginInfo
		  ifNil: [ 50 ]
		  ifNotNil: [ :info | info at: 14 ]
]

{ #category : 'accessing' }
SQLiteLimits >> timeSliceWord [
	"The time slice as the plugin takes it: 16rFFFFFFFF for its default"

	^ timeSlice ifNil: [ 16rFFFFFFFF ]
]

{ #category : 'accessing' }
SQLiteLimits >> timeout [
	"Milliseconds, or nil: none"

	^ timeout
]

{ #category : 'accessing' }
SQLiteLimits >> timeout: aDurationOrIntegerOrNil [
	"Milliseconds or a Duration; nil or 0: no timeout"

	| ms |
	ms := self class milliseconds: aDurationOrIntegerOrNil.
	(ms isNil or: [ ms = 0 ]) ifTrue: [ ^ timeout := nil ].
	(ms between: 1 and: 16rFFFFFFFE) ifFalse: [
		^ SQLiteArgumentError signal: 'timeout must be nil or a time of at least 0' value: aDurationOrIntegerOrNil ].
	timeout := ms
]
