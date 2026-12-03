"
I am the facade of sqlite.st, on my class side: SQLite 3.54.1, run in C by the `SQLitePlugin` of the VM.

- availability: `isAvailable`, `pluginInfo` (a Dictionary of the plugin's information, or nil), `version`, `host` (`#native`, `#node` or `#web`), `persistence` (`#durable`, `#noFsync` on the node VM, `#onImageSave` on the web VM);
- the plugin: `statistics` (a Dictionary of its counters), `heapLimit` and `heapLimit:` (SQLite's process-wide hard heap limit, at most 1 GiB natively and 64 MiB on WebAssembly), `releaseAll` (closes every connection of the plugin);
- `defaultLimits` and `defaultLimits:`: the `SQLiteLimits` a new connection copies;
- connections (`SQLiteConnection`): `memory` (a new in-memory database), `open:` (a file, created when missing: a String path, relative to the image's working directory, or a FileReference; `':memory:'`, `''` and `file:` URIs as they are), `open:options:` (`#readOnly`, `#uri`, `#noFollow`, `#dotfileLocks`), `open:do:` (closed at the end), `openUntrusted:` and `openUntrusted:do:` (read-only, `SQLiteLimits strict`, `PRAGMA cell_size_check` and a `quick_check` before use, for files from elsewhere).

Quitting the image closes every open connection (I am registered with the SessionManager); saving it without quitting closes nothing.

Without the plugin `isAvailable` is false, `pluginInfo` nil, and everything else signals `SQLiteUnavailable`.
"
Class {
	#name : 'SQLite',
	#superclass : 'Object',
	#classVars : [
		'DefaultLimits'
	],
	#category : 'SQLite-Core',
	#package : 'SQLite',
	#tag : 'Core'
}

{ #category : 'system startup' }
SQLite class >> initialize [
	"Close the open connections when the image quits"

	SessionManager default registerUserClassNamed: self name
]

{ #category : 'connections' }
SQLite class >> memory [
	"A new connection on a new in-memory database"

	^ self open: ':memory:'
]

{ #category : 'connections' }
SQLite class >> open: aPath [
	"A new connection on the database file aPath (a String or a FileReference), created when it is missing"

	^ self open: aPath options: #(  )
]

{ #category : 'connections' }
SQLite class >> open: aPath do: aBlock [
	"Evaluate aBlock with a new connection on aPath, closed at the end (also on an error or a non-local return)"

	| connection |
	connection := self open: aPath.
	^ [ aBlock value: connection ] ensure: [ connection close ]
]

{ #category : 'connections' }
SQLite class >> open: aPath options: anArray [
	"A new connection on aPath with the options of anArray: #readOnly (else read-write and created when missing), #uri (aPath is a file: URI; implied by a String that begins with file:), #noFollow (refuse a symbolic link), #dotfileLocks (lock with a <db>.lock directory, which works across processes on the node VM too; every lock is then exclusive; not on Windows)"

	^ SQLiteConnection open: aPath options: anArray limits: self defaultLimits
]

{ #category : 'connections' }
SQLite class >> openUntrusted: aPath [
	"A new read-only connection on a file from elsewhere: SQLiteLimits strict, PRAGMA cell_size_check=ON, and PRAGMA quick_check, whose any answer but ok closes it and signals SQLiteCorrupt"

	| connection answer |
	connection := SQLiteConnection open: aPath options: #( #readOnly ) limits: SQLiteLimits strict.
	[
	connection execute: 'PRAGMA cell_size_check=ON'.
	answer := [ connection valueOf: 'PRAGMA quick_check' ]
		          on: SQLiteError
		          do: [ :error | error return: error messageText ].
	answer = 'ok' ifFalse: [ (SQLiteCorrupt new setCode: 11 extendedCode: 11) signal: 'quick_check of an untrusted file: ' , answer asString ] ]
		ifCurtailed: [ connection close ].
	^ connection
]

{ #category : 'connections' }
SQLite class >> openUntrusted: aPath do: aBlock [
	"Evaluate aBlock with openUntrusted: aPath, closed at the end"

	| connection |
	connection := self openUntrusted: aPath.
	^ [ aBlock value: connection ] ensure: [ connection close ]
]

{ #category : 'system startup' }
SQLite class >> shutDown: quitting [
	"Close every open connection when the image quits: a clean close checkpoints a WAL and removes its -wal and -shm files"

	quitting ifTrue: [ SQLiteRegistry closeAll ]
]

{ #category : 'system startup' }
SQLite class >> unload [
	SessionManager default unregisterClassNamed: self name
]

{ #category : 'limits' }
SQLite class >> defaultLimits [
	"The limits a new connection copies: those set by defaultLimits:, else SQLiteLimits default"

	^ DefaultLimits ifNil: [ SQLiteLimits default ]
]

{ #category : 'limits' }
SQLite class >> defaultLimits: anSQLiteLimitsOrNil [
	"Set the limits a new connection copies (nil: SQLiteLimits default)"

	DefaultLimits := anSQLiteLimitsOrNil ifNotNil: [ :limits | limits copy ]
]

{ #category : 'plugin' }
SQLite class >> heapLimit [
	"SQLite's process-wide hard heap limit in bytes"

	SQLitePrimitives ensureAvailable.
	^ SQLitePrimitives primInfo at: 16
]

{ #category : 'plugin' }
SQLite class >> heapLimit: bytes [
	"Set SQLite's process-wide hard heap limit (0: the plugin's cap; above the cap: the cap); answer the previous limit"

	| answer |
	SQLitePrimitives ensureAvailable.
	(bytes isInteger and: [ bytes >= 0 ]) ifFalse: [ ^ SQLiteArgumentError signal: 'a heap limit is an Integer of at least 0' value: bytes ].
	answer := SQLitePrimitives primSetHeapLimit: (bytes min: SmallInteger maxVal).
	answer sqliteFailed ifTrue: [ ^ answer signal ].
	^ answer
]

{ #category : 'plugin' }
SQLite class >> host [
	"#native, #node (the node VM: no fsync, no locks between processes) or #web (the web VM: files in memory, stored with the image)"

	SQLitePrimitives ensureAvailable.
	^ SQLitePrimitives host
]

{ #category : 'plugin' }
SQLite class >> isAvailable [
	"Whether the VM has a SQLitePlugin of the protocol of SQLitePrimitives"

	^ SQLitePrimitives isAvailable
]

{ #category : 'plugin' }
SQLite class >> persistence [
	"#durable natively, #noFsync on the node VM (commits are not synced to the disk), #onImageSave on the web VM (files live in memory and are stored when the image is saved)"

	| host |
	host := self host.
	host = #web ifTrue: [ ^ #onImageSave ].
	host = #node ifTrue: [ ^ #noFsync ].
	^ #durable
]

{ #category : 'plugin' }
SQLite class >> pluginInfo [
	"A Dictionary of the information of the plugin (the keys of SQLitePrimitives infoKeys), or nil without the plugin"

	^ SQLitePrimitives pluginInfo ifNotNil: [ :info |
		  | dictionary |
		  dictionary := Dictionary new.
		  SQLitePrimitives infoKeys doWithIndex: [ :key :i | dictionary at: key put: (info at: i) ].
		  dictionary
			  at: #host put: SQLitePrimitives host;
			  yourself ]
]

{ #category : 'plugin' }
SQLite class >> releaseAll [
	"Close every connection of the plugin (each with its statements, blobs, backups and sessions): every object made before is closed (SQLiteClosed with the reason #released). Answer the number of connections closed"

	| answer |
	SQLitePrimitives ensureAvailable.
	SQLiteRegistry forgetAll: #released.
	answer := SQLitePrimitives primReleaseAll.
	answer sqliteFailed ifTrue: [ ^ answer signal ].
	^ answer
]

{ #category : 'plugin' }
SQLite class >> statistics [
	"A Dictionary of the counters of the plugin (the keys of SQLitePrimitives statisticsKeys)"

	| answer dictionary |
	SQLitePrimitives ensureAvailable.
	answer := SQLitePrimitives primStatistics.
	answer sqliteFailed ifTrue: [ ^ answer signal ].
	dictionary := Dictionary new.
	SQLitePrimitives statisticsKeys doWithIndex: [ :key :i | dictionary at: key put: (answer at: i) ].
	^ dictionary
]

{ #category : 'plugin' }
SQLite class >> version [
	"SQLite's version, '3.54.1'"

	SQLitePrimitives ensureAvailable.
	^ SQLitePrimitives pluginInfo at: 3
]
