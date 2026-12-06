Extension { #name : 'SQLiteStatement' }

{ #category : '*SQLite-Callbacks' }
SQLiteStatement >> callbackAccumulators [
	"The accumulators of the aggregates in Smalltalk of my current execution, by group id (dropped at its end, at a reset and at a release)"

	^ accumulators ifNil: [ accumulators := Dictionary new ]
]

{ #category : '*SQLite-Callbacks' }
SQLiteStatement >> callbackElapsedMicroseconds [
	"The time my current execution has spent in SQLite before the batch that runs now, in microseconds"

	^ elapsedUs
]

{ #category : '*SQLite-Callbacks' }
SQLiteStatement >> callbackExecutionAbandoned [
	"The caller unwound out of a block that SQLite called in one of my batches (an error, terminate): its operation was closed and my execution aborted; reset me at my next use, and drop my accumulators"

	handle ifNotNil: [ isRunning := true ].
	accumulators := nil
]
