"
I am the abstract test of sqlite.st.

- `requirePlugin` skips a test that needs the `SQLitePlugin` when the VM has none (or the test hook `#pluginMissing` hides it); every subclass that needs the plugin calls it in `setUp`, so that no test body runs without it;
- `setUp` and `tearDown` remove every test hook; `tearDown` closes the connections a test opened through `memory`, `open:` or `track:`, releases the handles it opened through `handle:` and deletes its temporary directory (`directory`);
- every connection made by `memory`, `open:` or `track:` has a timeout of 10 s and a busy timeout of 1 s unless the test sets its own;
- `isSmall` (WebAssembly) makes large inputs smaller (`size:`);
- `defaultTimeLimit` is 60 seconds at most: the test watchdog of Pharo cannot stop a test while the VM is inside a primitive, so every statement of the tests has an explicit timeout of its own, every wait is bounded, and every retry loop has a deadline.
"
Class {
	#name : 'SQLiteTestCase',
	#superclass : 'TestCase',
	#instVars : [
		'handles',
		'directory',
		'connections'
	],
	#category : 'SQLite-Tests-Support',
	#package : 'SQLite-Tests',
	#tag : 'Support'
}

{ #category : 'accessing' }
SQLiteTestCase class >> defaultTimeLimit [
	^ 60 seconds
]

{ #category : 'testing' }
SQLiteTestCase class >> isAbstract [
	^ self == SQLiteTestCase
]

{ #category : 'testing' }
SQLiteTestCase class >> isSmall [
	"Whether the inputs are the small ones: on WebAssembly, which the plugin tells"

	^ SQLitePrimitives platform = 'emscripten'
]

{ #category : 'helpers' }
SQLiteTestCase >> assertFailure: anAnswer is: aSymbol [
	"anAnswer is a SQLiteFailure with the error code aSymbol"

	self assert: anAnswer sqliteFailed description: [ 'the primitive answered ' , anAnswer printString , ', not ' , aSymbol ].
	self assert: anAnswer ec equals: aSymbol
]

{ #category : 'helpers' }
SQLiteTestCase >> directory [
	"A new directory of my own for database files, deleted by tearDown"

	^ directory ifNil: [
		  directory := (FileReference newTempFilePrefix: 'sqlite-st-' suffix: '') ensureCreateDirectory.
		  directory ]
]

{ #category : 'helpers' }
SQLiteTestCase >> handle: anInteger [
	"Remember a handle of the plugin, released by tearDown; answer it"

	self assert: (SQLitePrimitives isHandle: anInteger) description: [ 'not a handle: ' , anInteger printString ].
	handles add: anInteger.
	^ anInteger
]

{ #category : 'helpers' }
SQLiteTestCase >> memory [
	"A new in-memory connection, closed by tearDown"

	^ self track: SQLite memory
]

{ #category : 'helpers' }
SQLiteTestCase >> open: aName [
	"A new connection on the file aName of my directory, closed by tearDown"

	^ self track: (SQLite open: self directory / aName)
]

{ #category : 'helpers' }
SQLiteTestCase >> primMemory [
	"A handle of a new in-memory database, opened through the primitive"

	^ self handle: (SQLitePrimitives primOpen: ':memory:' flags: 2 vfs: nil)
]

{ #category : 'helpers' }
SQLiteTestCase >> random [
	"A Random with a fixed seed, so that a failure can be replayed"

	^ Random seed: 20261203
]

{ #category : 'helpers' }
SQLiteTestCase >> requirePlugin [
	"Skip the test unless the VM has a SQLitePlugin of the protocol of SQLitePrimitives"

	SQLite isAvailable ifFalse: [ self skip: 'SQLitePlugin not available' ]
]

{ #category : 'running' }
SQLiteTestCase >> setUp [
	super setUp.
	SQLitePrimitives clearTestHooks.
	handles := OrderedCollection new.
	connections := OrderedCollection new
]

{ #category : 'helpers' }
SQLiteTestCase >> size: anInteger [
	"The size of a large input: a tenth on WebAssembly"

	^ self class isSmall
		  ifTrue: [ anInteger // 10 ]
		  ifFalse: [ anInteger ]
]

{ #category : 'running' }
SQLiteTestCase >> tearDown [
	SQLitePrimitives clearTestHooks.
	connections ifNotNil: [
		SQLitePrimitives isAvailable ifTrue: [
			connections reverseDo: [ :each |
				[ each close ]
					on: Error
					do: [ :error | error return: nil ] ] ].
		connections := nil ].
	handles ifNotNil: [
		SQLitePrimitives isAvailable ifTrue: [ handles reverseDo: [ :each | SQLitePrimitives primRelease: each ] ].
		handles := nil ].
	directory ifNotNil: [
		[ directory deleteAll ]
			on: Error
			do: [ :error | error return: nil ].
		directory := nil ].
	super tearDown
]

{ #category : 'helpers' }
SQLiteTestCase >> track: aConnection [
	"Remember aConnection, closed by tearDown, with a timeout of 10 s and a busy timeout of 1 s; answer it"

	aConnection
		timeout: 10 seconds;
		busyTimeout: 1 second.
	connections add: aConnection.
	^ aConnection
]

{ #category : 'helpers' }
SQLiteTestCase >> wait: aSemaphore [
	"Wait at most 5 seconds for aSemaphore; fail when it is not signalled"

	self deny: (aSemaphore waitTimeoutMilliseconds: 5000) description: 'a process did not signal in time'
]

{ #category : 'helpers' }
SQLiteTestCase >> wide: aString [
	"aString as a WideString, even when it is Latin-1"

	| s |
	s := WideString new: aString size.
	aString doWithIndex: [ :each :i | s at: i put: each ].
	^ s
]
