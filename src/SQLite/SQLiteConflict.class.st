"
I am one conflict of an apply, in the `log` of its `SQLiteConflictPolicy`.

- `type`: `#data`, `#notFound`, `#conflict`, `#constraint` or `#foreignKey`;
- `operation`: the operation of the change, `#insert`, `#update` or `#delete` (nil for `#foreignKey`, which is checked once at the end of the apply);
- `table`: the name of its table (empty for `#foreignKey`).
"
Class {
	#name : 'SQLiteConflict',
	#superclass : 'Object',
	#instVars : [
		'type',
		'operation',
		'table'
	],
	#category : 'SQLite-Core',
	#package : 'SQLite',
	#tag : 'Core'
}

{ #category : 'instance creation' }
SQLiteConflict class >> fromArray: anArray [
	"A conflict of an entry of the log of primChangesetApply: { type 1 to 5. 'insert', 'update', 'delete' or nil. table name (a String, or a ByteArray of UTF-8) }"

	^ self new setFromArray: anArray
]

{ #category : 'accessing' }
SQLiteConflict >> operation [
	"#insert, #update, #delete, or nil"

	^ operation
]

{ #category : 'printing' }
SQLiteConflict >> printOn: aStream [
	super printOn: aStream.
	aStream
		nextPut: $(;
		nextPutAll: type;
		space;
		print: operation;
		space;
		nextPutAll: table;
		nextPut: $)
]

{ #category : 'initialization' }
SQLiteConflict >> setFromArray: anArray [
	| name |
	type := SQLiteConflictPolicy typeNames at: (anArray at: 1) ifAbsent: [ (anArray at: 1) printString asSymbol ].
	operation := (anArray at: 2) ifNotNil: [ :each | each asSymbol ].
	name := anArray at: 3.
	table := name isString
		         ifTrue: [ name ]
		         ifFalse: [ name utf8Decoded ]
]

{ #category : 'accessing' }
SQLiteConflict >> table [
	^ table
]

{ #category : 'accessing' }
SQLiteConflict >> type [
	"#data, #notFound, #conflict, #constraint or #foreignKey"

	^ type
]
