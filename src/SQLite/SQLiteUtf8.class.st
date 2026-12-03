"
I am a ByteArray of UTF-8 bound as TEXT (`ByteArray>>sqliteUtf8`, or `SQLiteUtf8 on: aByteArray`): the plugin validates the bytes (invalid UTF-8 signals `SQLiteTextError` with its parameter) and binds them as they are, with no conversion. A plain ByteArray binds as a BLOB.
"
Class {
	#name : 'SQLiteUtf8',
	#superclass : 'Object',
	#instVars : [
		'bytes'
	],
	#category : 'SQLite-Core',
	#package : 'SQLite',
	#tag : 'Core'
}

{ #category : 'instance creation' }
SQLiteUtf8 class >> on: aByteArray [
	aByteArray class == ByteArray ifFalse: [ ^ SQLiteArgumentError signal: 'SQLiteUtf8 takes a ByteArray' value: aByteArray ].
	^ self new setBytes: aByteArray
]

{ #category : 'accessing' }
SQLiteUtf8 >> bytes [
	^ bytes
]

{ #category : 'printing' }
SQLiteUtf8 >> printOn: aStream [
	super printOn: aStream.
	aStream
		nextPut: $(;
		print: bytes size;
		nextPutAll: ' bytes)'
]

{ #category : 'initialization' }
SQLiteUtf8 >> setBytes: aByteArray [
	bytes := aByteArray
]
