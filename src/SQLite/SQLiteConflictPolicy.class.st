"
I tell how `SQLiteConnection>>apply:policy:` resolves the conflicts of a changeset. No Smalltalk runs inside an apply: the plugin answers each conflict from my table, in C, and logs it.

The five kinds of conflicts, each with its action (`#abort` by default for all, `SQLiteConflictPolicy default`):

- `onData:` a row to update or delete is there, but other columns differ from the changeset's old values (`#omit`, `#replace` or `#abort`);
- `onNotFound:` a row to update or delete is missing (`#omit` or `#abort`);
- `onConflict:` a row to insert is there already (`#omit`, `#replace` or `#abort`);
- `onConstraint:` a change breaks a UNIQUE, NOT NULL or CHECK constraint (`#omit` or `#abort`);
- `onForeignKey:` the target has foreign keys on, and the applied changes leave rows without their parents, checked at the end (`#omit`: commit anyway, or `#abort`).

`#omit` skips the change, `#replace` writes it over the row in the way, `#abort` rolls back the whole apply (nothing is applied: a `SQLiteError` with the code 4). `#replace` is accepted only for data and conflict, as SQLite requires (`SQLiteArgumentError` at once otherwise).

Also: `tables:` (an Array of the table names to apply, nil for all; an empty one applies none), `ignoreNoop:` (an update that changes nothing is not applied), `noSavepoint:` (no savepoint around the apply: an abort leaves the changes made before it), `fkNoAction:` (foreign key actions become NO ACTION).

After an apply: `log` (an Array of `SQLiteConflict`, at most `logSize`, 100 by default), `conflictCount` (all the conflicts seen) and `isLogComplete`. I work without the plugin too.
"
Class {
	#name : 'SQLiteConflictPolicy',
	#superclass : 'Object',
	#instVars : [
		'actions',
		'tables',
		'flags',
		'logSize',
		'log',
		'conflictCount',
		'logComplete'
	],
	#category : 'SQLite-Core',
	#package : 'SQLite',
	#tag : 'Core'
}

{ #category : 'instance creation' }
SQLiteConflictPolicy class >> default [
	"A new policy that aborts at every conflict"

	^ self new
]

{ #category : 'accessing' }
SQLiteConflictPolicy class >> typeNames [
	"The names of the conflict types 1 to 5 of SQLite"

	^ #( #data #notFound #conflict #constraint #foreignKey )
]

{ #category : 'accessing' }
SQLiteConflictPolicy >> actionAt: aType [
	"The action of the conflict type aType (#data #notFound #conflict #constraint #foreignKey)"

	^ actions at: (self indexOfType: aType)
]

{ #category : 'private' }
SQLiteConflictPolicy >> at: aType put: anAction [
	| index |
	index := self indexOfType: aType.
	(#( #omit #replace #abort ) includes: anAction) ifFalse: [
		^ SQLiteArgumentError signal: 'a conflict action is #omit, #replace or #abort' value: anAction ].
	(anAction = #replace and: [ (#( #data #conflict ) includes: aType) not ]) ifTrue: [
		^ SQLiteArgumentError signal: '#replace resolves only data and conflict conflicts' value: anAction ].
	actions at: index put: anAction
]

{ #category : 'accessing' }
SQLiteConflictPolicy >> conflictCount [
	"The conflicts seen by the last apply (nil before one)"

	^ conflictCount
]

{ #category : 'flags' }
SQLiteConflictPolicy >> fkNoAction: aBoolean [
	"Treat the foreign key actions (CASCADE, SET NULL...) of the target as NO ACTION during the apply"

	self flagBit: 8 put: aBoolean
]

{ #category : 'private' }
SQLiteConflictPolicy >> flagBit: aBit put: aBoolean [
	(aBoolean == true or: [ aBoolean == false ]) ifFalse: [ ^ SQLiteArgumentError signal: 'a flag takes a Boolean' value: aBoolean ].
	flags := aBoolean
		         ifTrue: [ flags bitOr: aBit ]
		         ifFalse: [ flags bitClear: aBit ]
]

{ #category : 'private' }
SQLiteConflictPolicy >> flagsWord [
	"The flags of the plugin: bit0 no savepoint, bit1 invert, bit2 ignore no-op updates, bit3 foreign key actions off"

	^ flags
]

{ #category : 'flags' }
SQLiteConflictPolicy >> ignoreNoop: aBoolean [
	"Do not apply an update that changes nothing (and do not report a conflict for it)"

	self flagBit: 4 put: aBoolean
]

{ #category : 'private' }
SQLiteConflictPolicy >> indexOfType: aType [
	| index |
	index := self class typeNames indexOf: aType.
	index = 0 ifTrue: [ ^ SQLiteArgumentError signal: 'no conflict type ' , aType printString value: aType ].
	^ index
]

{ #category : 'initialization' }
SQLiteConflictPolicy >> initialize [
	super initialize.
	actions := Array new: 5 withAll: #abort.
	flags := 0.
	logSize := 100.
	log := #(  ).
	logComplete := true
]

{ #category : 'accessing' }
SQLiteConflictPolicy >> isLogComplete [
	"Whether the log of the last apply holds every conflict it saw"

	^ logComplete
]

{ #category : 'accessing' }
SQLiteConflictPolicy >> log [
	"The conflicts of the last apply (SQLiteConflict), at most logSize"

	^ log
]

{ #category : 'accessing' }
SQLiteConflictPolicy >> logSize [
	^ logSize
]

{ #category : 'accessing' }
SQLiteConflictPolicy >> logSize: anInteger [
	"Log at most anInteger conflicts per apply (0: none)"

	(anInteger isInteger and: [ anInteger between: 0 and: 1000000 ]) ifFalse: [
		^ SQLiteArgumentError signal: 'a log size is an Integer from 0 to 1000000' value: anInteger ].
	logSize := anInteger
]

{ #category : 'flags' }
SQLiteConflictPolicy >> noSavepoint: aBoolean [
	"Apply without a savepoint of its own: faster, but an abort leaves the changes applied before it (inside a transaction: the caller rolls back)"

	self flagBit: 1 put: aBoolean
]

{ #category : 'private' }
SQLiteConflictPolicy >> noteLog: anArray header: headerWords [
	"Keep the conflicts of an apply: anArray of { type. operation or nil. table name } (its first entries), and the counts of headerWords"

	| logged |
	logged := (headerWords at: 2) min: anArray size.
	log := (anArray first: logged) collect: [ :each | SQLiteConflict fromArray: each ].
	conflictCount := headerWords at: 1.
	logComplete := ((headerWords at: 4) bitAnd: 3) = 0 and: [ logged = conflictCount ]
]

{ #category : 'actions' }
SQLiteConflictPolicy >> onConflict: anAction [
	"A row to insert is there already: #omit, #replace or #abort"

	self at: #conflict put: anAction
]

{ #category : 'actions' }
SQLiteConflictPolicy >> onConstraint: anAction [
	"A change breaks a constraint: #omit or #abort"

	self at: #constraint put: anAction
]

{ #category : 'actions' }
SQLiteConflictPolicy >> onData: anAction [
	"A row to update or delete differs from the old values: #omit, #replace or #abort"

	self at: #data put: anAction
]

{ #category : 'actions' }
SQLiteConflictPolicy >> onForeignKey: anAction [
	"Rows are left without their parents at the end: #omit (commit anyway) or #abort"

	self at: #foreignKey put: anAction
]

{ #category : 'actions' }
SQLiteConflictPolicy >> onNotFound: anAction [
	"A row to update or delete is missing: #omit or #abort"

	self at: #notFound put: anAction
]

{ #category : 'private' }
SQLiteConflictPolicy >> policyBytes [
	"The policy of the plugin: a ByteArray of 6, the byte t + 1 for the conflict type t: 0 omit, 1 replace, 2 abort"

	| bytes |
	bytes := ByteArray new: 6.
	actions doWithIndex: [ :each :i | bytes at: i + 1 put: (#( #omit #replace #abort ) indexOf: each) - 1 ].
	^ bytes
]

{ #category : 'copying' }
SQLiteConflictPolicy >> postCopy [
	super postCopy.
	actions := actions copy.
	tables := tables copy
]

{ #category : 'printing' }
SQLiteConflictPolicy >> printOn: aStream [
	super printOn: aStream.
	aStream nextPut: $(.
	self class typeNames doWithIndex: [ :each :i |
		i > 1 ifTrue: [ aStream space ].
		aStream
			nextPutAll: each;
			nextPut: $:;
			nextPutAll: (actions at: i) ].
	aStream nextPut: $)
]

{ #category : 'private' }
SQLiteConflictPolicy >> tableNames [
	"The names of the tables to apply as Strings, or nil for all"

	^ tables ifNotNil: [ :names | names asArray collect: [ :each | each asString ] ]
]

{ #category : 'accessing' }
SQLiteConflictPolicy >> tables [
	^ tables
]

{ #category : 'accessing' }
SQLiteConflictPolicy >> tables: aCollectionOrNil [
	"Apply only the changes of these tables (names), or of all (nil, the default)"

	(aCollectionOrNil isNil or: [ aCollectionOrNil isCollection and: [ aCollectionOrNil isString not and: [ aCollectionOrNil allSatisfy: [ :each | each isString ] ] ] ])
		ifFalse: [ ^ SQLiteArgumentError signal: 'tables: takes a collection of names, or nil' value: aCollectionOrNil ].
	tables := aCollectionOrNil ifNotNil: [ :names | names asArray ]
]
