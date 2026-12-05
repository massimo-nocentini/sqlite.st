"
I test sqlite.st without the `SQLitePlugin`: the test hook `#pluginMissing` hides it, so I run with and without the plugin. Every entry that needs SQLite signals `SQLiteUnavailable` before it touches anything (images, blobs, backups, sessions and changesets included), the looping ones (transactions, `execute:withAll:`, `executeMany:`, cursors, `backupTo:` and backup steps, the busy retry, the bounded wait for a connection) at once, within my time limit of 2 seconds; `SQLiteLimits`, `SQLiteValues` and `SQLiteConflictPolicy` work. The protocol test needs the plugin (it pretends another protocol), and so does the test of a connection held by another process.
"
Class {
	#name : 'SQLiteUnavailableTest',
	#superclass : 'SQLiteTestCase',
	#category : 'SQLite-Tests-Tests',
	#package : 'SQLite-Tests',
	#tag : 'Tests'
}

{ #category : 'accessing' }
SQLiteUnavailableTest class >> defaultTimeLimit [
	"Every entry must give up at once, loops included"

	^ 2 seconds
]

{ #category : 'helpers' }
SQLiteUnavailableTest >> assertUnavailable: aBlock [
	self should: aBlock raise: SQLiteUnavailable
]

{ #category : 'running' }
SQLiteUnavailableTest >> setUp [
	super setUp.
	SQLitePrimitives testHook: #pluginMissing value: true
]

{ #category : 'tests' }
SQLiteUnavailableTest >> testAvailability [
	self deny: SQLite isAvailable.
	self assert: SQLite pluginInfo isNil.
	self assert: SQLitePrimitives pluginInfo isNil.
	self assert: SQLitePrimitives host isNil.
	self assert: SQLitePrimitives platform isNil
]

{ #category : 'tests' }
SQLiteUnavailableTest >> testFacade [
	self assertUnavailable: [ SQLite version ].
	self assertUnavailable: [ SQLite statistics ].
	self assertUnavailable: [ SQLite heapLimit ].
	self assertUnavailable: [ SQLite heapLimit: 1000000 ].
	self assertUnavailable: [ SQLite releaseAll ].
	self assertUnavailable: [ SQLite persistence ].
	self assertUnavailable: [ SQLite host ].
	self assertUnavailable: [ SQLitePrimitives ensureAvailable ]
]

{ #category : 'tests' }
SQLiteUnavailableTest >> testConnections [
	| connection |
	self assertUnavailable: [ SQLite memory ].
	self assertUnavailable: [ SQLite open: 'x.db' ].
	self assertUnavailable: [ SQLite open: 'x.db' options: #( #readOnly ) ].
	self assertUnavailable: [ SQLite open: 'x.db' do: [ :db | self fail ] ].
	self assertUnavailable: [ SQLite openUntrusted: 'x.db' ].
	self assertUnavailable: [ SQLite openUntrusted: 'x.db' do: [ :db | self fail ] ].
	"an object of the API made without the plugin"
	connection := SQLiteConnection new.
	self assertUnavailable: [ connection execute: 'SELECT 1' ].
	self assertUnavailable: [ connection execute: 'SELECT ?' with: #( 1 ) ].
	self assertUnavailable: [ connection valueOf: 'SELECT 1' ].
	self assertUnavailable: [ connection query: 'SELECT 1' ].
	self assertUnavailable: [ connection rowsOf: 'SELECT 1' ].
	self assertUnavailable: [ connection prepare: 'SELECT 1' ].
	self assertUnavailable: [ connection info ].
	self assertUnavailable: [ connection limitAt: #length put: 10 ].
	self assertUnavailable: [ connection reopen ].
	"looping entries give up at once"
	self assertUnavailable: [ connection transaction: [ self fail ] ].
	self assertUnavailable: [ connection immediateTransaction: [ self fail ] ].
	self assertUnavailable: [ connection execute: 'INSERT INTO t VALUES (?)' withAll: #( #( 1 ) #( 2 ) ) ].
	self assertUnavailable: [ connection query: 'SELECT 1' do: [ :row | self fail ] ].
	self assertUnavailable: [ connection critical: [ self fail ] ]
]

{ #category : 'tests' }
SQLiteUnavailableTest >> testConnectionsOfThePlugin [
	"A connection opened with the plugin, then hidden: every use, loops and the wait for the connection included, gives up at once"

	| db statement cursor holder inside |
	SQLitePrimitives clearTestHooks.
	self requirePlugin.
	db := SQLite memory.
	[
	db busyTimeout: 5000.
	db execute: 'CREATE TABLE t(x); INSERT INTO t VALUES (1), (2)'.
	statement := db prepare: 'INSERT INTO t VALUES (?)'.
	db limits: (db limits rowsPerBatch: 1; yourself).
	cursor := db query: 'SELECT x FROM t'.
	cursor next.
	inside := Semaphore new.
	holder := [ db transaction: [ inside signal. Processor activeProcess suspend ] ] newProcess.
	holder resume.
	self deny: (inside waitTimeoutMilliseconds: 1000).
	SQLitePrimitives testHook: #pluginMissing value: true.
	self assertUnavailable: [ db valueOf: 'SELECT 1' ].
	self assertUnavailable: [ db transaction: [ self fail ] ].
	self assertUnavailable: [ statement executeMany: #( #( 1 ) #( 2 ) ) ].
	self assertUnavailable: [ statement execute ].
	self assertUnavailable: [ cursor do: [ :row | ] ].
	self assertUnavailable: [ db critical: [ self fail ] ] ] ensure: [
		SQLitePrimitives clearTestHooks.
		holder ifNotNil: [ holder terminate ].
		db close ]
]

{ #category : 'tests' }
SQLiteUnavailableTest >> testFailureOfAMissingModule [
	"A missing module fails with #'not found' too: with no plugin it means unavailable, not a stale handle"

	self assert: (SQLiteFailure on: #'not found') isUnavailable.
	self assert: (SQLiteFailure on: nil) isUnavailable.
	self should: [ (SQLiteFailure on: #'not found') signal ] raise: SQLiteUnavailable.
	self deny: (SQLiteFailure on: #'bad argument') isUnavailable
]

{ #category : 'tests' }
SQLiteUnavailableTest >> testLimitsWork [
	| limits strict |
	limits := SQLiteLimits default.
	self assert: limits rowsPerBatch equals: 256.
	self assert: limits firstBatchRows equals: 16.
	self assert: limits byteCap equals: 1048576.
	self assert: limits copy equals: limits.
	self deny: (limits copy firstBatchRows: 256; yourself) equals: limits.
	self assert: ((limits copy firstBatchRows: 4096; yourself) printString includesSubstring: 'first 4096').
	#( 0 4097 nil 1.5 ) do: [ :bad | self should: [ limits copy firstBatchRows: bad ] raise: SQLiteArgumentError ].
	"limits of an older sqlite.st, made before firstBatchRows: the default"
	self assert: (limits copy instVarNamed: 'firstBatchRows' put: nil; yourself) firstBatchRows equals: 16.
	self assert: limits timeout isNil.
	self assert: limits timeSliceMilliseconds equals: 50.
	self assert: limits timeSliceWord equals: 16rFFFFFFFF.
	limits timeout: 2 seconds.
	self assert: limits timeout equals: 2000.
	strict := SQLiteLimits strict.
	self assert: (strict limitAt: #length) equals: 100000.
	self assert: (strict limitAt: #attached) isNil.
	"ATTACH is a connection's allowAttach:, never a limit (docs-api-6)"
	self should: [ limits limitAt: #attached put: 2 ] raise: SQLiteArgumentError.
	limits limitAt: #attached put: nil.
	"sqlLimits answers a copy: changing it cannot put an #attached into the limits"
	limits sqlLimits at: (SQLitePrimitives limitNames indexOf: #attached) put: 5.
	self assert: (limits limitAt: #attached) isNil.
	self assert: (strict limitAt: #parserDepth) equals: 100.
	self assert: strict timeout equals: 1000.
	self assert: SQLite defaultLimits equals: SQLiteLimits default
]

{ #category : 'tests' }
SQLiteUnavailableTest >> testProtocolMismatch [
	"A plugin of another protocol is unavailable, and says why"

	SQLitePrimitives clearTestHooks.
	self requirePlugin.
	SQLitePrimitives testHook: #protocol value: 2.
	self deny: SQLite isAvailable.
	self
		should: [ SQLite version ]
		raise: SQLiteUnavailable
		withExceptionDo: [ :error | self assert: error messageText equals: 'SQLitePlugin speaks protocol 2, not 1' ]
]

{ #category : 'tests' }
SQLiteUnavailableTest >> testUnavailableMessage [
	self should: [ SQLite version ] raise: SQLiteUnavailable withExceptionDo: [ :error |
		self assert: error messageText equals: 'SQLitePlugin not available'.
		self assert: (error isKindOf: SQLiteError) ]
]

{ #category : 'tests' }
SQLiteUnavailableTest >> testValuesWork [
	| date time stamp |
	date := Date year: 2026 month: 12 day: 3.
	self assert: (SQLiteValues isoDate: date) equals: '2026-12-03'.
	self assert: (SQLiteValues dateFrom: '2026-12-03') equals: date.
	time := Time hour: 4 minute: 5 second: 6 nanoSecond: 7000000.
	self assert: (SQLiteValues isoTime: time) equals: '04:05:06.007'.
	self assert: (SQLiteValues timeFrom: '04:05:06.007') equals: time.
	stamp := DateAndTime year: 2026 month: 12 day: 3 hour: 4 minute: 5 second: 6 nanoSecond: 7000000 offset: 2 hours.
	self assert: (SQLiteValues isoDateAndTime: stamp) equals: '2026-12-03 02:05:06.007'.
	self assert: (SQLiteValues dateAndTimeFrom: '2026-12-03 02:05:06.007') equals: stamp.
	self assert: (SQLiteValues dateAndTimeFrom: '2026-12-03T04:05:06.007+02:00') equals: stamp.
	self assert: (SQLiteValues booleanFrom: 1).
	self deny: (SQLiteValues booleanFrom: 'FALSE').
	self should: [ SQLiteValues dateFrom: '2026-13-03' ] raise: SQLiteArgumentError.
	self should: [ SQLiteValues booleanFrom: 2 ] raise: SQLiteArgumentError
]

{ #category : 'tests' }
SQLiteUnavailableTest >> testConflictPolicyWorks [
	| policy |
	policy := SQLiteConflictPolicy default
		          onData: #replace;
		          onNotFound: #omit;
		          tables: #( 't' );
		          yourself.
	self assert: policy policyBytes equals: #[ 0 1 0 2 2 2 ].
	self assert: policy tables equals: #( 't' ).
	self should: [ policy onConstraint: #replace ] raise: SQLiteArgumentError
]

{ #category : 'tests' }
SQLiteUnavailableTest >> testImagesBlobsBackupsAndSessions [
	| connection other changeset |
	connection := SQLiteConnection new.
	other := SQLiteConnection new.
	self assertUnavailable: [ SQLite deserialize: #[ 1 2 3 ] ].
	self assertUnavailable: [ SQLite fromBytes: #[ 1 2 3 ] ].
	self assertUnavailable: [ SQLite fromBytes: #[ 1 2 3 ] readOnly: true ].
	self assertUnavailable: [ connection serialize ].
	self assertUnavailable: [ connection serialize: 'temp' ].
	self assertUnavailable: [ connection deserialize: #[ 1 2 3 ] ].
	self assertUnavailable: [ connection exportBytes ].
	"backups loop: they give up at once"
	self assertUnavailable: [ connection backupTo: other ].
	self assertUnavailable: [ connection backupTo: other progress: [ :remaining :total | self fail ] ].
	self assertUnavailable: [ connection backupTo: other schema: 'main' from: 'main' ].
	self assertUnavailable: [ connection newBackupTo: other ].
	self assertUnavailable: [ connection newBackupTo: other do: [ :backup | self fail ] ].
	self assertUnavailable: [ connection blobOn: 't' column: 'b' row: 1 ].
	self assertUnavailable: [ connection blobOn: 't' column: 'b' row: 1 do: [ :blob | self fail ] ].
	self assertUnavailable: [ connection newSession ].
	self assertUnavailable: [ connection newSessionDo: [ :session | self fail ] ].
	self assertUnavailable: [ connection trackChangesDuring: [ self fail ] ].
	self assertUnavailable: [ connection apply: #[ 84 ] ].
	changeset := SQLiteChangeset bytes: #[ 84 1 2 ].
	self assertUnavailable: [ changeset changes ].
	self assertUnavailable: [ changeset inverted ].
	self assertUnavailable: [ changeset , changeset ].
	self assertUnavailable: [ changeset applyTo: connection ].
	self deny: changeset isPatchset.
	self assert: changeset size equals: 3
]

{ #category : 'tests' }
SQLiteUnavailableTest >> testBackupOfThePlugin [
	"A backup made with the plugin, then hidden: its steps and backupTo: give up at once"

	| db other backup |
	SQLitePrimitives clearTestHooks.
	self requirePlugin.
	db := SQLite memory.
	other := SQLite memory.
	[
	db execute: 'CREATE TABLE t(x); INSERT INTO t VALUES (1)'.
	backup := db newBackupTo: other.
	SQLitePrimitives testHook: #pluginMissing value: true.
	self assertUnavailable: [ backup step: 1 ].
	self assertUnavailable: [ db backupTo: other ] ] ensure: [
		SQLitePrimitives clearTestHooks.
		backup ifNotNil: [ backup finish ].
		db close.
		other close ]
]
