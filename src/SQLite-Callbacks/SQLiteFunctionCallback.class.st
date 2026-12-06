"
I am the entry of a scalar SQL function of the image in a `SQLiteCallbacks` registry: SQLite's request carries the function's arguments, which I pass to my block (as one Array when the function takes any number of arguments), and I answer the block's answer converted as a parameter is bound (`SQLiteCallbacks>>#resultOf:`).
"
Class {
	#name : 'SQLiteFunctionCallback',
	#superclass : 'Object',
	#instVars : [
		'block',
		'variadic',
		'callbacks'
	],
	#category : 'SQLite-Callbacks',
	#package : 'SQLite-Callbacks'
}

{ #category : 'instance creation' }
SQLiteFunctionCallback class >> block: aBlock arguments: anInteger callbacks: aCallbacks [

	^ self new setBlock: aBlock variadic: anInteger = -1 callbacks: aCallbacks
]

{ #category : 'accessing' }
SQLiteFunctionCallback >> block [

	^ block
]

{ #category : 'initialization' }
SQLiteFunctionCallback >> setBlock: aBlock variadic: aBoolean callbacks: aCallbacks [

	block := aBlock.
	variadic := aBoolean.
	callbacks := aCallbacks
]

{ #category : 'evaluating' }
SQLiteFunctionCallback >> valueWithArguments: anArray [
	"The value of the function for the arguments of SQLite's request"

	| answer |
	answer := variadic
		          ifTrue: [ block value: anArray ]
		          ifFalse: [ block valueWithArguments: anArray ].
	"the common answers as they are (resultOf:'s first test)"
	(answer isInteger or: [ answer isNil ]) ifTrue: [ ^ answer ].
	^ callbacks resultOf: answer
]
