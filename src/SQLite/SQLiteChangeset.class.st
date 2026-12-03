"
I am a changeset or a patchset of SQLite's session extension: the bytes that `SQLiteSession>>changeset` or `patchset` answered, or bytes from elsewhere (`SQLiteChangeset bytes: aByteArray`). I am a value: I hold no handle, and every operation runs in C in one call.

- `bytes`, `size`, `isEmpty`, `isPatchset` (from the first byte: P for a patchset, T for a changeset);
- `changes`: an Array of `SQLiteChange` (table, operation, old and new values), decoded in one call;
- `inverted`: the changeset that undoes me (a patchset cannot be inverted);
- `, aChangeset`: the two combined into one (SQLite's changegroup): both changesets or both patchsets;
- `applyTo: aConnection`, `applyTo: aConnection policy: aSQLiteConflictPolicy` (see `SQLiteConnection>>apply:policy:`).

Changesets from untrusted sources are an attack surface (the session extension had a heap overflow in `sqlite3changeset_apply`, fixed in 3.54.0): apply them with a timeout, to a connection opened for them.
"
Class {
	#name : 'SQLiteChangeset',
	#superclass : 'Object',
	#instVars : [
		'bytes'
	],
	#category : 'SQLite-Core',
	#package : 'SQLite',
	#tag : 'Core'
}

{ #category : 'instance creation' }
SQLiteChangeset class >> bytes: aByteArray [
	"A changeset (or patchset) of the bytes aByteArray"

	aByteArray class == ByteArray ifFalse: [ ^ SQLiteArgumentError signal: 'a changeset is a ByteArray' value: aByteArray ].
	^ self new setBytes: aByteArray
]

{ #category : 'combining' }
SQLiteChangeset >> , aChangeset [
	"A new changeset combining me and aChangeset (both changesets, or both patchsets): a change of a row in both becomes one change"

	| answer |
	(aChangeset isKindOf: SQLiteChangeset) ifFalse: [ ^ SQLiteArgumentError signal: 'a changeset combines with a SQLiteChangeset' value: aChangeset ].
	SQLitePrimitives ensureAvailable.
	answer := SQLitePrimitives
		          primChangesetCombine: {
				          bytes.
				          aChangeset bytes }
		          patchset: (self isPatchset or: [ aChangeset isPatchset ]).
	^ self answerOf: answer
]

{ #category : 'comparing' }
SQLiteChangeset >> = anObject [
	^ self class == anObject class and: [ bytes = anObject bytes ]
]

{ #category : 'private' }
SQLiteChangeset >> answerOf: answer [
	"A new changeset of the answer of a primitive (a ByteArray), or the error of SQLite's code"

	answer sqliteFailed ifTrue: [ ^ answer signal ].
	answer class == ByteArray ifTrue: [ ^ self class bytes: answer ].
	^ answer < 0
		  ifTrue: [ (SQLiteError forStatus: answer) signal ]
		  ifFalse: [ (SQLiteError extendedCode: answer message: nil) signal ]
]

{ #category : 'applying' }
SQLiteChangeset >> applyTo: aConnection [
	"Apply me to aConnection, aborting at the first conflict; answer the conflicts seen"

	^ aConnection apply: self
]

{ #category : 'applying' }
SQLiteChangeset >> applyTo: aConnection policy: aPolicy [
	"Apply me to aConnection with the SQLiteConflictPolicy aPolicy; answer the conflicts seen"

	^ aConnection apply: self policy: aPolicy
]

{ #category : 'accessing' }
SQLiteChangeset >> bytes [
	^ bytes
]

{ #category : 'decoding' }
SQLiteChangeset >> changes [
	"An Array of SQLiteChange, one per changed row, in my order"

	| answer |
	SQLitePrimitives ensureAvailable.
	answer := SQLitePrimitives primChangesetDecode: bytes wide: WideString new.
	answer sqliteFailed ifTrue: [ ^ answer signal ].
	answer isArray ifFalse: [ ^ self answerOf: answer ].
	^ answer collect: [ :each | SQLiteChange fromArray: each ]
]

{ #category : 'comparing' }
SQLiteChangeset >> hash [
	^ bytes hash
]

{ #category : 'inverting' }
SQLiteChangeset >> inverted [
	"The changeset that undoes me: inserts become deletes, deletes inserts, and updates swap their values.  A patchset cannot be inverted (SQLiteCorrupt)"

	SQLitePrimitives ensureAvailable.
	^ self answerOf: (SQLitePrimitives primChangesetInvert: bytes)
]

{ #category : 'testing' }
SQLiteChangeset >> isEmpty [
	^ bytes isEmpty
]

{ #category : 'testing' }
SQLiteChangeset >> isPatchset [
	"Whether I am a patchset (my first table header is P, not T)"

	^ bytes notEmpty and: [ bytes first = $P asInteger ]
]

{ #category : 'printing' }
SQLiteChangeset >> printOn: aStream [
	super printOn: aStream.
	aStream
		nextPut: $(;
		nextPutAll: (self isPatchset
				 ifTrue: [ 'patchset, ' ]
				 ifFalse: [ '' ]);
		print: bytes size;
		nextPutAll: ' bytes)'
]

{ #category : 'initialization' }
SQLiteChangeset >> setBytes: aByteArray [
	bytes := aByteArray
]

{ #category : 'accessing' }
SQLiteChangeset >> size [
	"My bytes"

	^ bytes size
]
