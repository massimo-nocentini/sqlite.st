"
I am the facade of sqlite.st, on my class side: SQLite 3.54.1, run in C by the `SQLitePlugin` of the VM.

- availability: `isAvailable`, `pluginInfo` (a Dictionary of the plugin's information, or nil), `version`, `host` (`#native`, `#node` or `#web`), `persistence` (`#durable`, `#noFsync` on the node VM, `#onImageSave` on the web VM);
- the plugin: `statistics` (a Dictionary of its counters), `heapLimit` and `heapLimit:` (SQLite's process-wide hard heap limit, at most 1 GiB natively and 64 MiB on WebAssembly), `releaseAll` (closes every connection of the plugin);
- `defaultLimits` and `defaultLimits:`: the `SQLiteLimits` a new connection copies.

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
