"
I am signalled for the plugin's status `-5`: invalid UTF-8 in a column read in the text mode `#strict` (`column`: its 1-based index; the cursor ends there, it cannot be resumed), or in a `SQLiteUtf8` bound as text (`parameter`: its 1-based index).
"
Class {
	#name : 'SQLiteTextError',
	#superclass : 'SQLiteError',
	#instVars : [
		'column',
		'parameter'
	],
	#category : 'SQLite-Errors',
	#package : 'SQLite',
	#tag : 'Errors'
}

{ #category : 'accessing' }
SQLiteTextError >> column [
	"The 1-based column whose text is invalid UTF-8, or nil"

	^ column
]

{ #category : 'accessing' }
SQLiteTextError >> column: anInteger [
	column := anInteger
]

{ #category : 'accessing' }
SQLiteTextError >> parameter [
	"The 1-based parameter whose bytes are invalid UTF-8, or nil"

	^ parameter
]

{ #category : 'accessing' }
SQLiteTextError >> parameter: anInteger [
	parameter := anInteger
]
