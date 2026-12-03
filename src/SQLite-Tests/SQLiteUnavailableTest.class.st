"
I test sqlite.st without the `SQLitePlugin`: the test hook `#pluginMissing` hides it, so I run with and without the plugin. Every entry that needs SQLite signals `SQLiteUnavailable` before it touches anything; `SQLiteLimits` and `SQLiteValues` work. The protocol test needs the plugin (it pretends another protocol).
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
	self assert: limits byteCap equals: 1048576.
	self assert: limits timeout isNil.
	self assert: limits timeSliceMilliseconds equals: 50.
	self assert: limits timeSliceWord equals: 16rFFFFFFFF.
	limits timeout: 2 seconds.
	self assert: limits timeout equals: 2000.
	strict := SQLiteLimits strict.
	self assert: (strict limitAt: #length) equals: 100000.
	self assert: (strict limitAt: #attached) equals: 0.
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
