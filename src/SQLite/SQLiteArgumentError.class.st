"
I am signalled before anything runs for an argument sqlite.st or SQLite cannot take: a value of a class that cannot be bound (unless the connection has a converter for it), an Integer outside 64 bits, a NaN, a String with a surrogate or a value above 16r10FFFF (the plugin's status `-4`), a missing named parameter, an unknown option or limit name, SQL with a NUL character, a second statement after the one of `execute:with:`, a refused VFS or `file:` URI. `value` is the argument, `index` its 1-based parameter when there is one.
"
Class {
	#name : 'SQLiteArgumentError',
	#superclass : 'SQLiteError',
	#instVars : [
		'value',
		'index'
	],
	#category : 'SQLite-Errors',
	#package : 'SQLite',
	#tag : 'Errors'
}

{ #category : 'signalling' }
SQLiteArgumentError class >> signal: aString value: anObject [
	^ self new
		  value: anObject;
		  signal: aString
]

{ #category : 'signalling' }
SQLiteArgumentError class >> signal: aString value: anObject index: anInteger [
	^ self new
		  value: anObject;
		  index: anInteger;
		  signal: aString
]

{ #category : 'accessing' }
SQLiteArgumentError >> index [
	"The 1-based parameter of value, or nil"

	^ index
]

{ #category : 'accessing' }
SQLiteArgumentError >> index: anInteger [
	index := anInteger
]

{ #category : 'accessing' }
SQLiteArgumentError >> value [
	"The argument that could not be taken"

	^ value
]

{ #category : 'accessing' }
SQLiteArgumentError >> value: anObject [
	value := anObject
]
