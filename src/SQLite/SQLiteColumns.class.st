"
I am the columns of a statement, shared by the rows of its batches: `names` (Strings), `declaredTypes` (Strings or nil, as `CREATE TABLE` wrote them) and the index of a name. `indexOf:` looks a name up exactly, then without regard to case (SQL treats column names so); with duplicate names, as in `SELECT a.id, b.id`, the first wins. A statement prepared again by SQLite with other columns (after `ALTER TABLE`) gets new columns; the rows read before keep the old ones.
"
Class {
	#name : 'SQLiteColumns',
	#superclass : 'Object',
	#instVars : [
		'names',
		'declaredTypes',
		'exact',
		'folded'
	],
	#category : 'SQLite-Core',
	#package : 'SQLite',
	#tag : 'Core'
}

{ #category : 'instance creation' }
SQLiteColumns class >> names: anArray declaredTypes: typesArray [
	^ self new setNames: anArray declaredTypes: typesArray
]

{ #category : 'accessing' }
SQLiteColumns >> declaredTypes [
	^ declaredTypes
]

{ #category : 'accessing' }
SQLiteColumns >> indexOf: aStringOrSymbol [
	"The 1-based index of the column named aStringOrSymbol (exactly, else in any case), or 0"

	| name |
	name := aStringOrSymbol asString.
	^ exact at: name ifAbsent: [ folded at: name asLowercase ifAbsent: [ 0 ] ]
]

{ #category : 'accessing' }
SQLiteColumns >> names [
	^ names
]

{ #category : 'printing' }
SQLiteColumns >> printOn: aStream [
	super printOn: aStream.
	aStream print: names
]

{ #category : 'initialization' }
SQLiteColumns >> setNames: anArray declaredTypes: typesArray [
	names := anArray.
	declaredTypes := typesArray.
	exact := Dictionary new.
	folded := Dictionary new.
	names doWithIndex: [ :each :i |
		exact at: each ifAbsentPut: [ i ].
		folded at: each asLowercase ifAbsentPut: [ i ] ]
]

{ #category : 'accessing' }
SQLiteColumns >> size [
	^ names size
]
