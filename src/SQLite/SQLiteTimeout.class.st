"
I am signalled when a statement ran out of its timeout: the plugin's status `-1` (its progress handler cut the statement inside SQLite), or the check of sqlite.st between two batches (the budget was used up: the plugin is not called). The timeout counts the time spent in SQLite for one execution of the statement, from its first fetch to its end, summed over its calls; the time the image spends between batches does not count.

A statement that timed out was reset (it restarts at its next execution). A cut write inside an explicit transaction rolls back the whole transaction (`transactionRolledBack`); a cut read inside one leaves it open. `elapsed` is the time the statement spent in SQLite (a Duration).
"
Class {
	#name : 'SQLiteTimeout',
	#superclass : 'SQLiteInterrupted',
	#instVars : [
		'elapsed'
	],
	#category : 'SQLite-Errors',
	#package : 'SQLite',
	#tag : 'Errors'
}

{ #category : 'accessing' }
SQLiteTimeout >> defaultMessageText [
	^ 'the statement ran out of its timeout'
]

{ #category : 'accessing' }
SQLiteTimeout >> elapsed [
	"The time the statement spent in SQLite in this execution (a Duration), or nil"

	^ elapsed
]

{ #category : 'accessing' }
SQLiteTimeout >> elapsed: aDuration [
	elapsed := aDuration
]

{ #category : 'accessing' }
SQLiteTimeout >> reason [
	^ #timeout
]
