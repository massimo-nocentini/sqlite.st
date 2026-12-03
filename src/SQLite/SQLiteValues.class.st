"
I convert, on my class side, the dates and times of Pharo to SQLite's ISO-8601 text and back (SQLite has no date type; its functions `date()`, `time()`, `datetime()` and `julianday()` read this text, and it sorts in time order):

- a `Date` binds as `'YYYY-MM-DD'`, a `Time` as `'HH:MM:SS.SSS'`, a `DateAndTime` as `'YYYY-MM-DD HH:MM:SS.SSS'` in UTC (`bindableValueOf:ifNone:`);
- `dateFrom:`, `timeFrom:` and `dateAndTimeFrom:` read such text (also with a `T` between the date and the time, without seconds or their fraction, and with a `Z` or a `+HH:MM` offset), as the typed accessors of a row do; text of another shape signals `SQLiteArgumentError`;
- `booleanFrom:` reads 0 and 1 and the text `'true'` and `'false'`.

I need no plugin.
"
Class {
	#name : 'SQLiteValues',
	#superclass : 'Object',
	#category : 'SQLite-Core',
	#package : 'SQLite',
	#tag : 'Core'
}

{ #category : 'converting' }
SQLiteValues class >> bindableValueOf: anObject ifNone: aBlock [
	"The ISO text of a DateAndTime, Date or Time, else the value of aBlock"

	(anObject isKindOf: DateAndTime) ifTrue: [ ^ self isoDateAndTime: anObject ].
	(anObject isKindOf: Date) ifTrue: [ ^ self isoDate: anObject ].
	(anObject isKindOf: Time) ifTrue: [ ^ self isoTime: anObject ].
	^ aBlock value
]

{ #category : 'reading' }
SQLiteValues class >> booleanFrom: anObject [
	"true or false from 0 and 1 or the text 'true' and 'false' (any case); nil for nil"

	anObject ifNil: [ ^ nil ].
	anObject = 1 ifTrue: [ ^ true ].
	anObject = 0 ifTrue: [ ^ false ].
	anObject isString ifTrue: [
		anObject asLowercase = 'true' ifTrue: [ ^ true ].
		anObject asLowercase = 'false' ifTrue: [ ^ false ] ].
	^ SQLiteArgumentError signal: 'not a boolean: ' , anObject printString value: anObject
]

{ #category : 'reading' }
SQLiteValues class >> dateAndTimeFrom: aString [
	"The DateAndTime of ISO text: a date, a date and a time (UTC unless it has an offset)"

	| fields |
	fields := self fieldsOf: aString.
	^ DateAndTime
		  year: (fields at: 1)
		  month: (fields at: 2)
		  day: (fields at: 3)
		  hour: (fields at: 4)
		  minute: (fields at: 5)
		  second: (fields at: 6)
		  nanoSecond: (fields at: 7)
		  offset: (Duration seconds: (fields at: 8))
]

{ #category : 'reading' }
SQLiteValues class >> dateFrom: aString [
	"The Date of ISO text that begins with a date"

	| fields |
	fields := self fieldsOf: aString.
	^ Date year: (fields at: 1) month: (fields at: 2) day: (fields at: 3)
]

{ #category : 'private' }
SQLiteValues class >> fieldsOf: aString [
	"{ year. month. day. hour. minute. second. nanosecond. offset seconds } of ISO text with a date (the time is optional), or a time alone (the date is then 2000-01-01)"

	| text in fields digits number fail |
	fail := [ ^ SQLiteArgumentError signal: 'not an ISO-8601 date or time: ' , aString printString value: aString ].
	aString isString ifFalse: fail.
	text := aString trimBoth.
	in := ReadStream on: text.
	number := [ :count |
	          | n |
	          n := 0.
	          count timesRepeat: [
		          (in atEnd not and: [ in peek isDigit ]) ifFalse: fail.
		          n := n * 10 + in next digitValue ].
	          n ].
	fields := Array new: 8 withAll: 0.
	(text size >= 5 and: [ (text at: 3) = $: ])
		ifTrue: [
			fields
				at: 1 put: 2000;
				at: 2 put: 1;
				at: 3 put: 1 ]
		ifFalse: [
			fields at: 1 put: (number value: 4).
			in next = $- ifFalse: fail.
			fields at: 2 put: (number value: 2).
			in next = $- ifFalse: fail.
			fields at: 3 put: (number value: 2).
			in atEnd ifTrue: [ ^ self validFields: fields ifNot: fail ].
			(' T' includes: in next) ifFalse: fail ].
	fields at: 4 put: (number value: 2).
	in next = $: ifFalse: fail.
	fields at: 5 put: (number value: 2).
	(in atEnd not and: [ in peek = $: ]) ifTrue: [
		in next.
		fields at: 6 put: (number value: 2).
		(in atEnd not and: [ in peek = $. ]) ifTrue: [
			| scale nanos |
			in next.
			(in atEnd not and: [ in peek isDigit ]) ifFalse: fail.
			nanos := 0.
			scale := 100000000.
			[ in atEnd not and: [ in peek isDigit ] ] whileTrue: [
				nanos := nanos + (in next digitValue * scale).
				scale := scale // 10 ].
			fields at: 7 put: nanos ] ].
	in atEnd ifFalse: [
		| sign |
		(in peek = $Z or: [ in peek = $z ])
			ifTrue: [ in next ]
			ifFalse: [
				sign := in next.
				('+-' includes: sign) ifFalse: fail.
				digits := (number value: 2) * 3600.
				in next = $: ifFalse: fail.
				digits := digits + ((number value: 2) * 60).
				fields at: 8 put: (sign = $-
						 ifTrue: [ digits negated ]
						 ifFalse: [ digits ]) ].
		in atEnd ifFalse: fail ].
	^ self validFields: fields ifNot: fail
]

{ #category : 'writing' }
SQLiteValues class >> isoDate: aDate [
	"'YYYY-MM-DD'"

	^ String streamContents: [ :out | self putDateYear: aDate year month: aDate monthIndex day: aDate dayOfMonth on: out ]
]

{ #category : 'writing' }
SQLiteValues class >> isoDateAndTime: aDateAndTime [
	"'YYYY-MM-DD HH:MM:SS.SSS' in UTC"

	| utc |
	utc := aDateAndTime asUTC.
	^ String streamContents: [ :out |
		  self putDateYear: utc year month: utc month day: utc dayOfMonth on: out.
		  out space.
		  self putHour: utc hour minute: utc minute second: utc second nanoSecond: utc nanoSecond on: out ]
]

{ #category : 'writing' }
SQLiteValues class >> isoTime: aTime [
	"'HH:MM:SS.SSS'"

	^ String streamContents: [ :out | self putHour: aTime hour minute: aTime minute second: aTime second nanoSecond: aTime nanoSecond on: out ]
]

{ #category : 'private' }
SQLiteValues class >> putDateYear: y month: m day: d on: aStream [
	aStream
		nextPutAll: (y printPaddedWith: $0 to: 4);
		nextPut: $-;
		nextPutAll: (m printPaddedWith: $0 to: 2);
		nextPut: $-;
		nextPutAll: (d printPaddedWith: $0 to: 2)
]

{ #category : 'private' }
SQLiteValues class >> putHour: h minute: m second: s nanoSecond: ns on: aStream [
	aStream
		nextPutAll: (h printPaddedWith: $0 to: 2);
		nextPut: $:;
		nextPutAll: (m printPaddedWith: $0 to: 2);
		nextPut: $:;
		nextPutAll: (s printPaddedWith: $0 to: 2);
		nextPut: $.;
		nextPutAll: (ns // 1000000 printPaddedWith: $0 to: 3)
]

{ #category : 'reading' }
SQLiteValues class >> timeFrom: aString [
	"The Time of ISO text: a time, or a date and a time (its time of day, the offset ignored)"

	| fields |
	fields := self fieldsOf: aString.
	^ Time
		  hour: (fields at: 4)
		  minute: (fields at: 5)
		  second: (fields at: 6)
		  nanoSecond: (fields at: 7)
]

{ #category : 'private' }
SQLiteValues class >> validFields: fields ifNot: failBlock [
	((fields at: 2) between: 1 and: 12) ifFalse: failBlock.
	((fields at: 3) between: 1 and: 31) ifFalse: failBlock.
	((fields at: 4) between: 0 and: 23) ifFalse: failBlock.
	((fields at: 5) between: 0 and: 59) ifFalse: failBlock.
	((fields at: 6) between: 0 and: 60) ifFalse: failBlock.
	^ fields
]
