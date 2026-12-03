"
I test the values: every mapping between Pharo and SQLite there and back (nil, Booleans, Integers to 64 bits, Floats, Strings Latin-1 and wide, text with NUL, ByteArrays, `SQLiteUtf8`, dates and times as ISO-8601 text through the typed accessors, converters), what is refused (`SQLiteArgumentError`), and the text modes for invalid UTF-8.
"
Class {
	#name : 'SQLiteValuesTest',
	#superclass : 'SQLiteTestCase',
	#instVars : [
		'db'
	],
	#category : 'SQLite-Tests-Tests',
	#package : 'SQLite-Tests',
	#tag : 'Tests'
}

{ #category : 'helpers' }
SQLiteValuesTest >> roundTrip: anObject [
	"The value read back after binding anObject"

	^ db valueOf: 'SELECT ?' with: { anObject }
]

{ #category : 'running' }
SQLiteValuesTest >> setUp [
	super setUp.
	self requirePlugin.
	db := self memory
]

{ #category : 'tests' }
SQLiteValuesTest >> testBlobsAndUtf8 [
	self assert: (self roundTrip: #[ 0 1 2 255 ]) equals: #[ 0 1 2 255 ].
	self assert: (db valueOf: 'SELECT typeof(?)' with: { #[ 1 ] }) equals: 'blob'.
	self assert: (self roundTrip: #[ 16rC3 16rA9 ] sqliteUtf8) equals: (String with: (Character value: 233)).
	self assert: (db valueOf: 'SELECT typeof(?)' with: { #[ 97 ] sqliteUtf8 }) equals: 'text'.
	self
		should: [ self roundTrip: #[ 16rC0 16r80 ] sqliteUtf8 ]
		raise: SQLiteTextError
		withExceptionDo: [ :error | self assert: error parameter equals: 1 ].
	self assert: (db valueOf: 'SELECT length(zeroblob(?))' with: #( 1000 )) equals: 1000
]

{ #category : 'tests' }
SQLiteValuesTest >> testConverters [
	self should: [ self roundTrip: 1 / 3 ] raise: SQLiteArgumentError.
	self should: [ self roundTrip: 1.5s2 ] raise: SQLiteArgumentError.
	self should: [ self roundTrip: Object new ] raise: SQLiteArgumentError.
	self should: [ self roundTrip: $a ] raise: SQLiteArgumentError.
	db bindConverter: [ :fraction | fraction asFloat ] forClass: Fraction.
	self assert: (self roundTrip: 1 / 4) equals: 0.25.
	self assert: (self roundTrip: 1.5s2) equals: 1.5.
	db bindConverter: [ :character | character asString ] forClass: Character.
	self assert: (self roundTrip: $a) equals: 'a'.
	db bindConverter: nil forClass: Character.
	self should: [ self roundTrip: $a ] raise: SQLiteArgumentError
]

{ #category : 'tests' }
SQLiteValuesTest >> testDatesAndTimes [
	| date time stamp row |
	date := Date year: 1815 month: 12 day: 10.
	time := Time hour: 13 minute: 14 second: 15 nanoSecond: 16000000.
	stamp := DateAndTime year: 2026 month: 12 day: 3 hour: 10 minute: 0 second: 1 nanoSecond: 2000000 offset: 1 hour.
	self assert: (self roundTrip: date) equals: '1815-12-10'.
	self assert: (self roundTrip: time) equals: '13:14:15.016'.
	self assert: (self roundTrip: stamp) equals: '2026-12-03 09:00:01.002'.
	row := (db rowsOf: 'SELECT ?, ?, ?, date(?), julianday(?) > 0' with: { date. time. stamp. stamp. stamp }) first.
	self assert: (row dateAt: 1) equals: date.
	self assert: (row timeAt: 2) equals: time.
	self assert: (row dateAndTimeAt: 3) equals: stamp.
	self assert: (row at: 4) equals: '2026-12-03'.
	self assert: (row booleanAt: 5).
	self assert: ((db rowsOf: 'SELECT datetime(''2026-12-03 10:20:30'')') first dateAndTimeAt: 1) equals: (DateAndTime year: 2026 month: 12 day: 3 hour: 10 minute: 20 second: 30 offset: Duration zero)
]

{ #category : 'tests' }
SQLiteValuesTest >> testFloats [
	self assert: (self roundTrip: 2.5) equals: 2.5.
	self assert: (self roundTrip: 1.0e300) equals: 1.0e300.
	self assert: (self roundTrip: Float infinity) equals: Float infinity.
	self assert: (self roundTrip: Float negativeInfinity) equals: Float negativeInfinity.
	self assert: (self roundTrip: Float pi) equals: Float pi.
	self assert: (self roundTrip: -0.0) signBit equals: 1.
	db execute: 'CREATE TABLE r(x REAL)'.
	db execute: 'INSERT INTO r VALUES (?)' with: #( -0.0 ).
	self assert: (db valueOf: 'SELECT x FROM r') equals: 0.0.
	self should: [ self roundTrip: Float nan ] raise: SQLiteArgumentError.
	self assert: (db valueOf: 'SELECT 0.0 / 0.0') isNil
]

{ #category : 'tests' }
SQLiteValuesTest >> testIntegers [
	| row |
	#( 0 1 -1 1152921504606846975 -1152921504606846976 1152921504606846976 9223372036854775807 -9223372036854775808 ) do: [ :each |
		self assert: (self roundTrip: each) equals: each ].
	self assert: (self roundTrip: true) equals: 1.
	self assert: (self roundTrip: false) equals: 0.
	self assert: (self roundTrip: nil) isNil.
	self
		should: [ self roundTrip: (2 raisedTo: 63) ]
		raise: SQLiteArgumentError
		withExceptionDo: [ :error | self assert: error index equals: 1 ].
	self should: [ self roundTrip: ((2 raisedTo: 63) + 1) negated ] raise: SQLiteArgumentError.
	"an INTEGER column always answers an Integer"
	db execute: 'CREATE TABLE i(x INTEGER)'.
	db execute: 'INSERT INTO i VALUES (?)' with: #( 5.0 ).
	self assert: (db valueOf: 'SELECT x FROM i') equals: 5.
	self assert: (db valueOf: 'SELECT x FROM i') isInteger.
	row := (db rowsOf: 'SELECT 9223372036854775807 + 1, 7, ''8'', NULL') first.
	self assert: (row at: 1) isFloat.
	self assert: (row integerAt: 2) equals: 7.
	self assert: (row floatAt: 2) equals: 7.0.
	self should: [ row integerAt: 3 ] raise: SQLiteArgumentError.
	self assert: (row isNullAt: 4).
	self assert: (row integerAt: 4) isNil
]

{ #category : 'tests' }
SQLiteValuesTest >> testInvalidUtf8 [
	"Invalid UTF-8 inserted through a cast of a blob: U+FFFD per byte, or SQLiteTextError in #strict, or the bytes in #utf8"

	| text statement |
	db execute: 'CREATE TABLE t(x); INSERT INTO t VALUES (CAST(x''61FFFE62C3'' AS TEXT))'.
	text := db valueOf: 'SELECT x FROM t'.
	self assert: text equals: 'a' , (String with: (Character value: 16rFFFD) with: (Character value: 16rFFFD)) , 'b' , (String with: (Character value: 16rFFFD)).
	statement := db prepare: 'SELECT x FROM t'.
	statement textMode: #utf8.
	self assert: statement cursor upToEnd first first equals: #[ 16r61 16rFF 16rFE 16r62 16rC3 ].
	statement textMode: #strict.
	self
		should: [ statement cursor upToEnd ]
		raise: SQLiteTextError
		withExceptionDo: [ :error | self assert: error column equals: 1 ].
	statement release.
	db limits: (db limits textMode: #utf8; yourself).
	self assert: ((db rowsOf: 'SELECT x FROM t') first utf8At: 1) equals: #[ 16r61 16rFF 16rFE 16r62 16rC3 ].
	self assert: ((db rowsOf: 'SELECT ''caf'' || char(233)') first stringAt: 1) equals: 'caf' , (String with: (Character value: 233))
]

{ #category : 'tests' }
SQLiteValuesTest >> testStrings [
	| latin wide cjk |
	latin := 'caf' , (String with: (Character value: 233)).
	wide := 'lambda ' , (String with: (Character value: 955)).
	cjk := String withAll: ((16r4E2D to: 16r4E2F) collect: [ :each | Character value: each ]).
	self assert: (self roundTrip: 'abc') equals: 'abc'.
	self assert: (self roundTrip: #abc) equals: 'abc'.
	self assert: (self roundTrip: latin) equals: latin.
	self assert: (self roundTrip: latin) isByteString.
	self assert: (self roundTrip: wide) equals: wide.
	self assert: (self roundTrip: wide) isWideString.
	self assert: (self roundTrip: cjk) equals: cjk.
	self assert: (self roundTrip: (self wide: 'ascii')) isByteString.
	self assert: (self roundTrip: 'a' , (String with: (Character value: 0)) , 'b') equals: 'a' , (String with: (Character value: 0)) , 'b'.
	self assert: (db valueOf: 'SELECT length(?)' with: { cjk }) equals: 3.
	self should: [ self roundTrip: (String with: (Character value: 16rD800)) ] raise: SQLiteArgumentError.
	self assert: (self roundTrip: '') equals: ''
]
