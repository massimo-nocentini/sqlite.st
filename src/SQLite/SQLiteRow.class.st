"
I am one row of a statement's result: a view on the batch Array the plugin filled, at an offset, with the statement's `SQLiteColumns`. A row keeps its whole batch alive; `values` copies its own values out.

- `at:` takes a 1-based index or a column name (a String or a Symbol, looked up exactly, then in any case; with duplicate names the first wins); `at:ifAbsent:`, `first`, `last`, `size`, `values`, `columnNames`, `asDictionary`, `do:`;
- typed accessors, by index or name: `integerAt:`, `floatAt:` (an Integer too), `stringAt:`, `utf8At:` (the stored bytes in the text mode `#utf8`, else the UTF-8 of the String, which is lossy for text that had invalid UTF-8), `booleanAt:` (0 and 1, or the text `'true'` and `'false'`), `dateAt:`, `timeAt:`, `dateAndTimeAt:` (ISO-8601 text, `SQLiteValues`), `isNullAt:`; each answers nil for NULL;
- the inspector shows my columns and values in a tab of their own.

Values: NULL is nil, INTEGER an Integer, REAL a Float, TEXT a ByteString (every character at most U+00FF) or a WideString, BLOB a ByteArray.
"
Class {
	#name : 'SQLiteRow',
	#superclass : 'Object',
	#instVars : [
		'batch',
		'offset',
		'columns'
	],
	#category : 'SQLite-Core',
	#package : 'SQLite',
	#tag : 'Core'
}

{ #category : 'instance creation' }
SQLiteRow class >> batch: anArray offset: anInteger columns: aColumns [
	^ self new setBatch: anArray offset: anInteger columns: aColumns
]

{ #category : 'comparing' }
SQLiteRow >> = anObject [
	^ self class = anObject class and: [ self values = anObject values and: [ self columnNames = anObject columnNames ] ]
]

{ #category : 'converting' }
SQLiteRow >> asDictionary [
	"The column names and values (the first of duplicate names wins)"

	| dictionary |
	dictionary := OrderedDictionary new.
	columns names doWithIndex: [ :name :i | dictionary at: name ifAbsentPut: [ self at: i ] ].
	^ dictionary
]

{ #category : 'accessing' }
SQLiteRow >> at: anIndexOrName [
	^ self at: anIndexOrName ifAbsent: [
		  anIndexOrName isInteger
			  ifTrue: [ self errorSubscriptBounds: anIndexOrName ]
			  ifFalse: [ SQLiteArgumentError signal: 'no column ' , anIndexOrName printString value: anIndexOrName ] ]
]

{ #category : 'accessing' }
SQLiteRow >> at: anIndexOrName ifAbsent: aBlock [
	| index |
	index := self indexOf: anIndexOrName.
	(index between: 1 and: columns size) ifFalse: [ ^ aBlock value ].
	^ batch at: offset + index
]

{ #category : 'typed accessors' }
SQLiteRow >> booleanAt: anIndexOrName [
	^ SQLiteValues booleanFrom: (self at: anIndexOrName)
]

{ #category : 'accessing' }
SQLiteRow >> columnNames [
	^ columns names
]

{ #category : 'accessing' }
SQLiteRow >> columns [
	^ columns
]

{ #category : 'typed accessors' }
SQLiteRow >> dateAndTimeAt: anIndexOrName [
	^ (self at: anIndexOrName) ifNotNil: [ :value | SQLiteValues dateAndTimeFrom: value ]
]

{ #category : 'typed accessors' }
SQLiteRow >> dateAt: anIndexOrName [
	^ (self at: anIndexOrName) ifNotNil: [ :value | SQLiteValues dateFrom: value ]
]

{ #category : 'enumerating' }
SQLiteRow >> do: aBlock [
	"Evaluate aBlock with each value"

	1 to: columns size do: [ :i | aBlock value: (batch at: offset + i) ]
]

{ #category : 'accessing' }
SQLiteRow >> first [
	^ self at: 1
]

{ #category : 'typed accessors' }
SQLiteRow >> floatAt: anIndexOrName [
	^ (self at: anIndexOrName) ifNotNil: [ :value |
		  value isNumber
			  ifTrue: [ value asFloat ]
			  ifFalse: [ SQLiteArgumentError signal: 'not a number: ' , value printString value: value ] ]
]

{ #category : 'comparing' }
SQLiteRow >> hash [
	^ self values hash
]

{ #category : 'private' }
SQLiteRow >> indexOf: anIndexOrName [
	anIndexOrName isInteger ifTrue: [ ^ anIndexOrName ].
	(anIndexOrName isString or: [ anIndexOrName isSymbol ]) ifFalse: [ ^ 0 ].
	^ columns indexOf: anIndexOrName
]

{ #category : 'inspector' }
SQLiteRow >> inspectionSQLiteRow: aBuilder [
	"A tab of my columns and their values"

	<inspectorPresentationOrder: 0 title: 'Row'>
	^ aBuilder newTable
		  addColumn: (SpStringTableColumn title: 'Column' evaluated: [ :each | each key ]);
		  addColumn: (SpStringTableColumn title: 'Value' evaluated: [ :each | each value printString ]);
		  items: (columns names collectWithIndex: [ :name :i | name -> (self at: i) ]);
		  yourself
]

{ #category : 'typed accessors' }
SQLiteRow >> integerAt: anIndexOrName [
	^ (self at: anIndexOrName) ifNotNil: [ :value |
		  value isInteger
			  ifTrue: [ value ]
			  ifFalse: [ SQLiteArgumentError signal: 'not an Integer: ' , value printString value: value ] ]
]

{ #category : 'typed accessors' }
SQLiteRow >> isNullAt: anIndexOrName [
	^ (self at: anIndexOrName) isNil
]

{ #category : 'accessing' }
SQLiteRow >> last [
	^ self at: columns size
]

{ #category : 'printing' }
SQLiteRow >> printOn: aStream [
	aStream nextPutAll: 'a SQLiteRow('.
	columns names doWithIndex: [ :name :i |
		i > 1 ifTrue: [ aStream space ].
		aStream
			nextPutAll: name;
			nextPutAll: ': ';
			print: (self at: i) ].
	aStream nextPut: $)
]

{ #category : 'initialization' }
SQLiteRow >> setBatch: anArray offset: anInteger columns: aColumns [
	batch := anArray.
	offset := anInteger.
	columns := aColumns
]

{ #category : 'accessing' }
SQLiteRow >> size [
	^ columns size
]

{ #category : 'typed accessors' }
SQLiteRow >> stringAt: anIndexOrName [
	"The value as a String: TEXT as it is, a ByteArray (the text mode #utf8, or a BLOB) decoded from UTF-8, a number printed"

	^ (self at: anIndexOrName) ifNotNil: [ :value |
		  value isString
			  ifTrue: [ value ]
			  ifFalse: [
				  value class == ByteArray
					  ifTrue: [ value utf8Decoded ]
					  ifFalse: [ value printString ] ] ]
]

{ #category : 'typed accessors' }
SQLiteRow >> timeAt: anIndexOrName [
	^ (self at: anIndexOrName) ifNotNil: [ :value | SQLiteValues timeFrom: value ]
]

{ #category : 'typed accessors' }
SQLiteRow >> utf8At: anIndexOrName [
	"The UTF-8 bytes of a TEXT: as stored in the text mode #utf8, else encoded from the String (lossy for text that had invalid UTF-8)"

	^ (self at: anIndexOrName) ifNotNil: [ :value |
		  value isString
			  ifTrue: [ value utf8Encoded ]
			  ifFalse: [ value ] ]
]

{ #category : 'accessing' }
SQLiteRow >> values [
	"A copy of my values"

	^ batch copyFrom: offset + 1 to: offset + columns size
]
