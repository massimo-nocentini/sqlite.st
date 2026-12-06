Extension { #name : 'SQLitePrimitives' }

{ #category : '*SQLite-Callbacks' }
SQLitePrimitives class >> failed: errorCode operation: anOperation [
	"The answer of a primitive sent with anOperation of the callback kit that failed. The kit's own failures (the block answered a value of a kind SQLite cannot take, too many live operations, no backend, an operation closed, aborted or of an earlier session, destinations of the batch changed while a block ran, made read-only among them: the resend's check of its arguments answers #'no modification') are signalled by the operation, closed first (CallbackKitOperation>>#failed:); the others, the statement's or the connection's (as without an operation), close it and answer a SQLiteFailure"

	((#( #'callback error' #'resource limit exceeded' #'unsupported operation' ) includes: errorCode) or: [
		 anOperation id ~= 0 and: [ #( #'not found' #'inappropriate operation' #'bad argument' #'no modification' ) includes: errorCode ] ]) ifTrue: [
		anOperation failed: errorCode.
		^ self resumedKitFailure: errorCode operation: anOperation ].
	anOperation close.
	^ SQLiteFailure on: errorCode
]

{ #category : '*SQLite-Callbacks' }
SQLitePrimitives class >> resumedKitFailure: errorCode operation: anOperation [
	"The error of the callback kit that anOperation signalled was resumed (the debugger's Proceed): the operation was closed before the signal, so the library call of the batch was aborted or never ran, and the statement cannot go on with it: signal CallbackKitAborted, which says so (the kit's own error answers the resumption value, which SQLite cannot take as a status)"

	^ (CallbackKitAborted new operation: anOperation) signal:
		  'the operation of the batch was closed by an error of the callback kit (' , errorCode printString
		  , ') that was resumed: the statement cannot go on with it'
]

{ #category : '*SQLite-Callbacks' }
SQLitePrimitives class >> primCallbackClose: anOperation [
	"The callback kit's: abort the live operation anOperation (SQLite's callbacks are answered with aborts until its call returns) and free it: the answer of that call (an Integer), or nil when it is not live (or without the plugin). The plugin refuses (CallbackKitError, anOperation stays live) while an operation of the same connection started inside one of its blocks is live: SQLite's nested statements end innermost first (an outer statement aborted under a running inner one could not roll its writes back)"

	<primitive: 'primitiveCallbackClose' module: 'SQLitePlugin' error: ec>
	(ec isNil or: [ ec == #'not found' ]) ifTrue: [ ^ nil ].
	ec == #'inappropriate operation' ifTrue: [
		^ (CallbackKitError new operation: anOperation) signal:
			  'a statement of the same connection run by a block of this operation is still running: it must end first (SQLite''s nested statements end innermost first)' ].
	^ CallbackKitError signal: 'primitiveCallbackClose of the SQLitePlugin failed: ' , ec printString
]

{ #category : '*SQLite-Callbacks' }
SQLitePrimitives class >> primCallbackInfo [
	"The callback kit's: {backend ('coroutine' or 'none'). live operations. 64. callbacks answered. operations aborted. {{'SQLite step' stack bytes} {'SQLite prepare' stack bytes}}. operation layout version. switch}, or nil without a plugin that has the kit"

	<primitive: 'primitiveCallbackInfo' module: 'SQLitePlugin' error: ec>
	^ nil
]

{ #category : '*SQLite-Callbacks' }
SQLitePrimitives class >> primCallbackResume: anOperation answer: anObject [
	"The callback kit's lighter resume (CallbackKitOperation>>#run: sends it after a block answered): anObject is the answer of the pending request of anOperation, a live operation of primStep:...op: or primPrepare:...op:, which goes on without the resend of its 7 arguments (its destinations are kept in anOperation). Answers anOperation at the next request, else what that primitive answers at its end; fails as it would"

	<primitive: 'primitiveCallbackResume' module: 'SQLitePlugin' error: ec>
	(anOperation isKindOf: CallbackKitOperation) ifFalse: [
		^ CallbackKitError signal: 'not a CallbackKitOperation: ' , anOperation printString ].
	^ self failed: ec operation: anOperation
]

{ #category : '*SQLite-Callbacks' }
SQLitePrimitives class >> primCreateCollation: db name: name tag: tag [
	"Make the block at tag of the connection's registry the collation name (tag 0 removes it): SQLite's code, -4 (a surrogate in the name); or a SQLiteFailure"

	<primitive: 'primitiveCreateCollation' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : '*SQLite-Callbacks' }
SQLitePrimitives class >> primCreateFunction: db name: name arguments: n flags: flags kind: kind tag: tag [
	"Make the entry at tag of the connection's registry the function name of n arguments (-1 any; tag 0 removes it): kind 0 scalar, 1 aggregate, 2 window; flags bit0 deterministic, bit1 innocuous (else SQLITE_DIRECTONLY). SQLite's code, -4; or a SQLiteFailure (#'bad argument' for the plugin's own instr, replace, trim, ltrim, rtrim and unhex)"

	<primitive: 'primitiveCreateFunction' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : '*SQLite-Callbacks' }
SQLitePrimitives class >> primPrepare: db sql: sql from: offset flags: flags timeout: ms info: infoWords op: anOperation [
	"primPrepare:sql:from:flags:timeout:info: as an operation of the callback kit (on a connection that calls back): while the authorizer of the image is asked it answers anOperation, which CallbackKitOperation>>#run: answers and sends again"

	<primitive: 'primitivePrepare' module: 'SQLitePlugin' error: ec>
	^ self failed: ec operation: anOperation
]

{ #category : '*SQLite-Callbacks' }
SQLitePrimitives class >> primSetAuthorizer: db tag: tag [
	"Make the entry at tag of the connection's registry its authorizer, after the plugin's own (tag 0 removes it): 0, or a SQLiteFailure"

	<primitive: 'primitiveSetAuthorizer' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : '*SQLite-Callbacks' }
SQLitePrimitives class >> primSetProgress: db period: ms tag: tag [
	"Make the entry at tag of the connection's registry its progress block, asked at most once per ms of SQLite's time (tag 0 removes it): 0, or a SQLiteFailure"

	<primitive: 'primitiveSetProgress' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : '*SQLite-Callbacks' }
SQLitePrimitives class >> primStep: stmt into: values max: maxRows limits: limitsWords header: headerWords wide: wideProto op: anOperation [
	"primStep:into:max:limits:header:wide: as an operation of the callback kit (on a connection that calls back): while a block of the image is asked it answers anOperation, which CallbackKitOperation>>#run: answers and sends again; the destinations are those of the first send"

	<primitive: 'primitiveStep' module: 'SQLitePlugin' error: ec>
	^ self failed: ec operation: anOperation
]
