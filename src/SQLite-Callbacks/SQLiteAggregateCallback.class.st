"
I am the entry of an aggregate (or window) SQL function of the image in a `SQLiteCallbacks` registry. SQLite's requests are `{kind. group id. the arguments}`: 1 step, 2 final, 3 value (window), 4 inverse (window). The group id (an Integer of at least 1, 0 for a group that saw no row) names the accumulator of one group; the accumulators of a statement live with its execution (`SQLiteCallbacks>>#currentAccumulators`), so that a group spans batches.

- `init`: the first accumulator of a group: a block without argument, evaluated once per group (the form for a mutable accumulator), or a value used as it is;
- `step` and `inverse`: blocks of the accumulator then the arguments (one Array when the function takes any number of them), answering the new accumulator;
- `final` and `value`: blocks of the accumulator, answering the result (converted as a parameter is bound); `final` ends the group.
"
Class {
	#name : 'SQLiteAggregateCallback',
	#superclass : 'Object',
	#instVars : [
		'init',
		'step',
		'inverse',
		'valueBlock',
		'final',
		'arity',
		'callbacks'
	],
	#category : 'SQLite-Callbacks',
	#package : 'SQLite-Callbacks'
}

{ #category : 'instance creation' }
SQLiteAggregateCallback class >> arguments: anInteger init: anObject step: stepBlock inverse: inverseBlockOrNil value: valueBlockOrNil final: finalBlock callbacks: aCallbacks [

	^ self new
		  setArguments: anInteger
		  init: anObject
		  step: stepBlock
		  inverse: inverseBlockOrNil
		  value: valueBlockOrNil
		  final: finalBlock
		  callbacks: aCallbacks
]

{ #category : 'private' }
SQLiteAggregateCallback >> apply: aBlock to: accumulator with: request [
	"The new accumulator: aBlock of accumulator and the arguments of request (from its third element)"

	arity = 1 ifTrue: [ ^ aBlock value: accumulator value: (request at: 3) ].
	arity = 0 ifTrue: [ ^ aBlock value: accumulator ].
	arity = 2 ifTrue: [ ^ aBlock value: accumulator value: (request at: 3) value: (request at: 4) ].
	arity = -1 ifTrue: [ ^ aBlock value: accumulator value: (request allButFirst: 2) ].
	^ aBlock valueWithArguments: { accumulator } , (request allButFirst: 2)
]

{ #category : 'private' }
SQLiteAggregateCallback >> initialAccumulator [
	"init evaluated when it is a block, else as it is (an Association is a value too)"

	^ init isBlock
		  ifTrue: [ init value ]
		  ifFalse: [ init ]
]

{ #category : 'testing' }
SQLiteAggregateCallback >> isWindow [

	^ inverse notNil
]

{ #category : 'initialization' }
SQLiteAggregateCallback >> setArguments: anInteger init: anObject step: stepBlock inverse: inverseBlockOrNil value: valueBlockOrNil final: finalBlock callbacks: aCallbacks [

	arity := anInteger.
	init := anObject.
	step := stepBlock.
	inverse := inverseBlockOrNil.
	valueBlock := valueBlockOrNil.
	final := finalBlock.
	callbacks := aCallbacks
]

{ #category : 'evaluating' }
SQLiteAggregateCallback >> valueWithArguments: request [
	"Answer SQLite's request {kind. group id. arguments}: nil for a step and an inverse, the result for a final and a value"

	| kind id accumulators |
	kind := request at: 1.
	id := request at: 2.
	accumulators := callbacks currentAccumulators.
	kind = 1 ifTrue: [
		accumulators at: id put: (self apply: step to: (accumulators at: id ifAbsent: [ self initialAccumulator ]) with: request).
		^ nil ].
	kind = 2 ifTrue: [
		"(the accumulator goes once final answered: a Restart of the request in the debugger finds it again)"
		| result |
		result := callbacks resultOf: (final value: (accumulators at: id ifAbsent: [ self initialAccumulator ])).
		accumulators removeKey: id ifAbsent: [ nil ].
		^ result ].
	kind = 3 ifTrue: [ ^ callbacks resultOf: (valueBlock value: (accumulators at: id ifAbsent: [ self initialAccumulator ])) ].
	accumulators at: id put: (self apply: inverse to: (accumulators at: id ifAbsent: [ self initialAccumulator ]) with: request).
	^ nil
]
