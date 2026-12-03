"
I am signalled by a statement run inside a `transaction:` block after SQLite rolled the block's transaction back (a timeout, a single-row write that ran out of memory or disk...): its statements would otherwise run in autocommit, one by one. `originalError` is the error that rolled the transaction back. Leaving the outermost `transaction:` clears the mark; `transaction:` itself then signals the original error again instead of committing.
"
Class {
	#name : 'SQLiteTransactionLost',
	#superclass : 'SQLiteError',
	#instVars : [
		'originalError'
	],
	#category : 'SQLite-Errors',
	#package : 'SQLite',
	#tag : 'Errors'
}

{ #category : 'signalling' }
SQLiteTransactionLost class >> signalFor: anError [
	^ self new
		  originalError: anError;
		  transactionRolledBack: true;
		  signal: 'SQLite rolled the transaction back: ' , anError messageText asString
]

{ #category : 'accessing' }
SQLiteTransactionLost >> originalError [
	"The error that rolled the transaction back"

	^ originalError
]

{ #category : 'accessing' }
SQLiteTransactionLost >> originalError: anError [
	originalError := anError
]
