"
I am one change of a `SQLiteChangeset` (`changes`): a row inserted, updated or deleted.

- `table`: the name of its table;
- `operation`: `#insert`, `#update` or `#delete`;
- `isIndirect`: whether a session marked it indirect (`SQLiteSession>>indirect:`; a trigger's or a foreign key action's changes are indirect too);
- `oldValues`: the values before (nil for an insert), `newValues`: after (nil for a delete), Arrays with one element per column of the table;
- `hasOldValueAt: i`, `hasNewValueAt: i`: whether the changeset holds the value of the column i. An update holds the new values of the changed columns only, and the old values of the primary key and of the changed columns (a patchset: of the primary key only); an absent value is nil in the Arrays, like an SQL NULL, so these tell them apart.
"
Class {
	#name : 'SQLiteChange',
	#superclass : 'Object',
	#instVars : [
		'table',
		'operation',
		'indirect',
		'oldValues',
		'newValues',
		'present'
	],
	#category : 'SQLite-Core',
	#package : 'SQLite',
	#tag : 'Core'
}

{ #category : 'instance creation' }
SQLiteChange class >> fromArray: anArray [
	"A change of one element of the answer of primChangesetDecode:wide: { table. 'insert', 'update' or 'delete'. indirect. old values or nil. new values or nil. presence bytes }"

	^ self new setFromArray: anArray
]

{ #category : 'accessing' }
SQLiteChange >> columnCount [
	^ present size
]

{ #category : 'testing' }
SQLiteChange >> hasNewValueAt: anIndex [
	"Whether the changeset holds the new value of the column anIndex"

	^ ((present at: anIndex) bitAnd: 2) ~= 0
]

{ #category : 'testing' }
SQLiteChange >> hasOldValueAt: anIndex [
	"Whether the changeset holds the old value of the column anIndex"

	^ ((present at: anIndex) bitAnd: 1) ~= 0
]

{ #category : 'testing' }
SQLiteChange >> isIndirect [
	^ indirect
]

{ #category : 'accessing' }
SQLiteChange >> newValues [
	"The values after the change (nil for a delete)"

	^ newValues
]

{ #category : 'accessing' }
SQLiteChange >> oldValues [
	"The values before the change (nil for an insert)"

	^ oldValues
]

{ #category : 'accessing' }
SQLiteChange >> operation [
	"#insert, #update or #delete"

	^ operation
]

{ #category : 'printing' }
SQLiteChange >> printOn: aStream [
	super printOn: aStream.
	aStream
		nextPut: $(;
		nextPutAll: operation;
		space;
		nextPutAll: table;
		space;
		print: oldValues;
		nextPutAll: ' -> ';
		print: newValues;
		nextPut: $)
]

{ #category : 'initialization' }
SQLiteChange >> setFromArray: anArray [
	table := (anArray at: 1) isString
		         ifTrue: [ anArray at: 1 ]
		         ifFalse: [ (anArray at: 1) utf8Decoded ].
	operation := (anArray at: 2) asSymbol.
	indirect := anArray at: 3.
	oldValues := anArray at: 4.
	newValues := anArray at: 5.
	present := anArray at: 6
]

{ #category : 'accessing' }
SQLiteChange >> table [
	^ table
]
