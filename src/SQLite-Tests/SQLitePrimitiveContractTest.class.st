"
I test the contract of the 34 primitives of the `SQLitePlugin` as `SQLitePrimitives` sees them (each test needs the plugin): the layouts of `primInfo`, `primStatistics`, the prepare info and the step header; the known answers of the contract's examples; the argument checks in their order (the argument count, the handle, the kinds of the objects and their distinctness, the numbers and offsets, then whether the destinations are mutable and large enough), a failing call writing nothing; and the statuses `-7` (a backup destination), `-8` (the columns changed) and `-10` (a stale cursor).

The methods of the category `wrong arity` call each primitive with one argument too many or too few. Every statement has a timeout of 10 s.
"
Class {
	#name : 'SQLitePrimitiveContractTest',
	#superclass : 'SQLiteTestCase',
	#category : 'SQLite-Tests-Tests',
	#package : 'SQLite-Tests',
	#tag : 'Tests'
}

{ #category : 'helpers' }
SQLitePrimitiveContractTest >> header [
	^ (WordArray new: 10) atAllPut: 16r5A5A5A5A; yourself
]

{ #category : 'helpers' }
SQLitePrimitiveContractTest >> limits [
	"The limits words of a step: the default slice, a timeout of 10 s"

	^ (WordArray new: 8)
		  at: 2 put: 16rFFFFFFFF;
		  at: 3 put: 10000;
		  yourself
]

{ #category : 'helpers' }
SQLitePrimitiveContractTest >> prepare: sql on: db [
	"A statement handle, released by tearDown"

	^ self handle: (SQLitePrimitives primPrepare: db sql: sql from: 0 flags: 0 timeout: 10000 info: (WordArray new: 8))
]

{ #category : 'helpers' }
SQLitePrimitiveContractTest >> readOnly: anObject [
	"anObject, made read-only (beReadOnlyObject answers the previous state on Pharo 12)"

	anObject beReadOnlyObject.
	^ anObject
]

{ #category : 'helpers' }
SQLitePrimitiveContractTest >> run: sql on: db [
	"Run sql to its end; answer its rows (Arrays)"

	| stmt info rows answer header values |
	info := WordArray new: 8.
	stmt := self handle: (SQLitePrimitives primPrepare: db sql: sql from: 0 flags: 0 timeout: 10000 info: info).
	rows := OrderedCollection new.
	header := self header.
	[
	values := Array new: 64 * (info at: 3).
	answer := SQLitePrimitives primStep: stmt into: values max: 64 limits: self limits header: header wide: WideString new.
	self assert: (answer = 100 or: [ answer = 101 ]) description: [ sql , ' answered ' , answer printString ].
	1 to: (header at: 1) do: [ :r | rows add: (values copyFrom: r - 1 * (info at: 3) + 1 to: r * (info at: 3)) ].
	answer = 100 ] whileTrue.
	SQLitePrimitives primRelease: stmt.
	^ rows asArray
]

{ #category : 'running' }
SQLitePrimitiveContractTest >> setUp [
	super setUp.
	self requirePlugin
]

{ #category : 'tests' }
SQLitePrimitiveContractTest >> testBackupDestinationStatus [
	"-7: nothing runs on the destination of a live backup until it ends"

	| src dst backup header stmt info |
	src := self primMemory.
	dst := self primMemory.
	self run: 'CREATE TABLE t(x)' on: src.
	self run: 'WITH RECURSIVE c(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM c WHERE i < 2000) INSERT INTO t SELECT randomblob(500) FROM c' on: src.
	self run: 'CREATE TABLE d(x)' on: dst.
	stmt := self prepare: 'SELECT count(*) FROM d' on: dst.
	backup := self handle: (SQLitePrimitives primBackupInit: dst schema: 'main' from: src schema: 'main').
	header := WordArray new: 4.
	self assert: (SQLitePrimitives primBackupStep: backup pages: 10 header: header) equals: 0.
	self assert: (header at: 2) > 10.
	info := WordArray new: 8.
	self assert: (SQLitePrimitives primPrepare: dst sql: 'SELECT 1' from: 0 flags: 0 timeout: 10000 info: info) equals: -7.
	self
		assert: (SQLitePrimitives primStep: stmt into: (Array new: 1) max: 1 limits: self limits header: self header wide: WideString new)
		equals: -7.
	self assert: (SQLitePrimitives primReset: stmt clear: false) equals: -7.
	self assert: (SQLitePrimitives primSerialize: dst schema: 'main') equals: -7.
	self assert: (SQLitePrimitives primSessionCreate: dst schema: 'main') equals: -7.
	self assert: (SQLitePrimitives primBackupInit: src schema: 'main' from: dst schema: 'main') equals: -7.
	"the backup ends, and the destination works again"
	[ (SQLitePrimitives primBackupStep: backup pages: 1024 header: header) = 0 ] whileTrue.
	self assert: (SQLitePrimitives primBackupStep: backup pages: 1 header: header) equals: 101.
	self assert: (SQLitePrimitives primRelease: backup).
	self assert: (self run: 'SELECT count(*) FROM t' on: dst) equals: #( #( 2000 ) )
]

{ #category : 'tests' }
SQLitePrimitiveContractTest >> testBackupBlobAndSessionChecks [
	| db other backup blob session header |
	db := self primMemory.
	other := self primMemory.
	self run: 'CREATE TABLE t(id INTEGER PRIMARY KEY, b BLOB)' on: db.
	self run: 'INSERT INTO t VALUES (1, x''00112233'')' on: db.
	"backups: two distinct connections, 1 to 1024 pages, a header of 4 words"
	self assertFailure: (SQLitePrimitives primBackupInit: db schema: 'main' from: db schema: 'main') is: #'bad argument'.
	backup := self handle: (SQLitePrimitives primBackupInit: other schema: 'main' from: db schema: 'main').
	header := WordArray new: 4.
	#( 0 1025 -1 nil ) do: [ :each |
		self assertFailure: (SQLitePrimitives primBackupStep: backup pages: each header: header) is: #'bad argument' ].
	self assertFailure: (SQLitePrimitives primBackupStep: backup pages: 1 header: (WordArray new: 3)) is: #'bad argument'.
	self assertFailure: (SQLitePrimitives primBackupStep: backup pages: 1 header: (ByteArray new: 16)) is: #'bad argument'.
	self assertFailure: (SQLitePrimitives primBackupStep: db pages: 1 header: header) is: #'bad argument'.
	self assert: (SQLitePrimitives primRelease: backup).
	"blobs: offsets and counts in range, an exact mutable ByteArray"
	blob := self handle: (SQLitePrimitives primBlobOpen: db schema: 'main' table: 't' column: 'b' row: 1 writable: true).
	self assert: (SQLitePrimitives primBlobInfo: blob reopen: nil) equals: #( 0 4 ).
	self assertFailure: (SQLitePrimitives primBlobRead: blob at: 0 into: (ByteArray new: 3) at: 0 count: 4) is: #'bad index'.
	self assertFailure: (SQLitePrimitives primBlobRead: blob at: -1 into: (ByteArray new: 4) at: 0 count: 4) is: #'bad index'.
	self assertFailure: (SQLitePrimitives primBlobRead: blob at: 0 into: (WordArray new: 4) at: 0 count: 4) is: #'bad argument'.
	self assertFailure: (SQLitePrimitives primBlobRead: blob at: 0 into: (self readOnly: (ByteArray new: 4)) at: 0 count: 4) is: #'no modification'.
	self assert: (SQLitePrimitives primBlobWrite: blob at: 2 from: #[ 1 2 3 ] at: 0 count: 3) equals: 1.
	self assertFailure: (SQLitePrimitives primBlobOpen: db schema: 'main' table: 't' column: 'b' row: 1 writable: 1) is: #'bad argument'.
	"sessions"
	session := self handle: (SQLitePrimitives primSessionCreate: db schema: 'main').
	self assertFailure: (SQLitePrimitives primSessionConfig: session enable: 2 indirect: -1) is: #'bad argument'.
	self assert: ((SQLitePrimitives primSessionConfig: session enable: -1 indirect: -1) first: 3) equals: #( true false true ).
	self assertFailure: (SQLitePrimitives primSessionAttach: db table: nil) is: #'bad argument'.
	"changesets"
	self assertFailure: (SQLitePrimitives primChangesetInvert: 'abc') is: #'bad argument'.
	self assertFailure: (SQLitePrimitives primChangesetCombine: { ByteArray new. 'abc' } patchset: false) is: #'bad argument'.
	self assertFailure: (SQLitePrimitives primChangesetCombine: (OrderedCollection with: ByteArray new) patchset: false) is: #'bad argument'.
	self assertFailure: (SQLitePrimitives primChangesetDecode: ByteArray new wide: 'x') is: #'bad argument'.
	self assert: (SQLitePrimitives primChangesetDecode: ByteArray new wide: WideString new) equals: #(  )
]

{ #category : 'tests' }
SQLitePrimitiveContractTest >> testBadNumberOfArguments [
	{
		[ self primInfo: 1 ].
		[ self primStatistics: 1 ].
		[ self primOpen: 1 flags: 1 ].
		[ self primRelease ].
		[ self primReleaseAll: 1 ].
		[ self primLastError ].
		[ self primErrorString ].
		[ self primConnectionInfo ].
		[ self primSetLimit: 1 index: 1 ].
		[ self primDbConfig: 1 option: 1 ].
		[ self primSetHeapLimit ].
		[ self primPrepare: 1 sql: 1 from: 1 flags: 1 timeout: 1 ].
		[ self primStatementInfo ].
		[ self primBind: 1 values: 1 kinds: 1 ].
		[ self primStep: 1 into: 1 max: 1 limits: 1 header: 1 ].
		[ self primReset: 1 ].
		[ self primBackupInit: 1 schema: 1 from: 1 ].
		[ self primBackupStep: 1 pages: 1 ].
		[ self primBlobOpen: 1 schema: 1 table: 1 column: 1 row: 1 ].
		[ self primBlobRead: 1 at: 1 into: 1 at: 1 ].
		[ self primBlobWrite: 1 at: 1 from: 1 at: 1 ].
		[ self primBlobInfo: 1 ].
		[ self primSerialize: 1 ].
		[ self primDeserialize: 1 schema: 1 from: 1 ].
		[ self primSessionCreate: 1 ].
		[ self primSessionAttach: 1 ].
		[ self primSessionConfig: 1 enable: 1 ].
		[ self primSessionChangeset: 1 ].
		[ self primChangesetInvert ].
		[ self primChangesetCombine: 1 ].
		[ self primChangesetDecode: 1 ].
		[ self primChangesetApply: 1 changeset: 1 tables: 1 policy: 1 flags: 1 limits: 1 log: 1 ].
		[ self primUtf8Encode ].
		[ self primUtf8Count: 1 from: 1 ] } do: [ :each |
		self assertFailure: each value is: #'bad number of arguments' ]
]

{ #category : 'tests' }
SQLitePrimitiveContractTest >> testBindChecks [
	| db stmt info |
	db := self primMemory.
	stmt := self prepare: 'SELECT ?, ?' on: db.
	info := WordArray new: 2.
	"the values: an Array (exactly) of the parameter count, of bindable objects"
	self assertFailure: (SQLitePrimitives primBind: stmt values: (OrderedCollection with: 1 with: 2) kinds: nil info: info) is: #'bad argument'.
	self assertFailure: (SQLitePrimitives primBind: stmt values: #( 1 ) kinds: nil info: info) is: #'bad argument'.
	{ Object new. 1 / 3. $a. #( 1 ) } do: [ :each |
		self assertFailure: (SQLitePrimitives primBind: stmt values: { 1. each } kinds: nil info: info) is: #'bad argument' ].
	"the kinds: nil, or a ByteArray of the same size of 0 and 1 (1 only for a ByteArray)"
	self assertFailure: (SQLitePrimitives primBind: stmt values: #( 1 2 ) kinds: #( 0 0 ) info: info) is: #'bad argument'.
	self assertFailure: (SQLitePrimitives primBind: stmt values: #( 1 2 ) kinds: #[ 0 ] info: info) is: #'bad argument'.
	self assertFailure: (SQLitePrimitives primBind: stmt values: #( 1 2 ) kinds: #[ 0 2 ] info: info) is: #'bad argument'.
	self assertFailure: (SQLitePrimitives primBind: stmt values: #( 1 2 ) kinds: #[ 0 1 ] info: info) is: #'bad argument'.
	"the info: mutable words of 2"
	self assertFailure: (SQLitePrimitives primBind: stmt values: #( 1 2 ) kinds: nil info: (ByteArray new: 8)) is: #'bad argument'.
	self assertFailure: (SQLitePrimitives primBind: stmt values: #( 1 2 ) kinds: nil info: (WordArray new: 1)) is: #'bad argument'.
	self assertFailure: (SQLitePrimitives primBind: stmt values: #( 1 2 ) kinds: nil info: (self readOnly: (WordArray new: 2))) is: #'no modification'.
	"answers"
	self assert: (SQLitePrimitives primBind: stmt values: { 1. 'a' } kinds: nil info: info) equals: 0.
	self assert: (SQLitePrimitives primBind: stmt values: { 1. Float nan } kinds: nil info: info) equals: -4.
	self assert: info asArray equals: #( 2 3 ).
	self assert: (SQLitePrimitives primBind: stmt values: { 1 bitShift: 64. 1 } kinds: nil info: info) equals: -4.
	self assert: info asArray equals: #( 1 2 ).
	self assert: (SQLitePrimitives primBind: stmt values: { 1. String with: (Character value: 16rD800) } kinds: nil info: info) equals: -4.
	self assert: info asArray equals: #( 2 4 ).
	self assert: (SQLitePrimitives primBind: stmt values: { 1. #[ 16rC0 16r80 ] } kinds: #[ 0 1 ] info: info) equals: -5.
	self assert: info asArray equals: #( 2 5 ).
	self assert: (SQLitePrimitives primBind: stmt values: { 1. #[ 16rC3 16rA9 ] } kinds: #[ 0 1 ] info: info) equals: 0
]

{ #category : 'tests' }
SQLitePrimitiveContractTest >> testBindTextClasses [
	"glue-3: TEXT only from a ByteString, ByteSymbol, WideString or WideSymbol, exactly; another bytes or words object (a WordArray, a Bitmap, a UUID, which is a ByteArray subclass) is a bad argument"

	| db stmt info values header |
	db := self primMemory.
	stmt := self prepare: 'SELECT typeof(?1) || ?1' on: db.
	info := WordArray new: 2.
	{ WordArray with: 65 with: 66. Bitmap with: 65 with: 66. UUID new } do: [ :each |
		self assertFailure: (SQLitePrimitives primBind: stmt values: { each } kinds: nil info: info) is: #'bad argument' ].
	{ 'ab'. #ab. self wide: 'ab'. ('a' , (String with: (Character value: 955))) asSymbol } do: [ :each |
		self assert: (SQLitePrimitives primBind: stmt values: { each } kinds: nil info: info) equals: 0.
		values := Array new: 1.
		header := self header.
		self assert: (SQLitePrimitives primStep: stmt into: values max: 1 limits: self limits header: header wide: WideString new) equals: 100.
		self assert: values first equals: 'text' , each asString.
		self assert: (SQLitePrimitives primReset: stmt clear: true) equals: 0 ]
]

{ #category : 'tests' }
SQLitePrimitiveContractTest >> testColumnsChangedStatus [
	"-8: the statement was prepared again with other columns; the row is pending, nothing of it is written"

	| db stmt values header answer info |
	db := self primMemory.
	self run: 'CREATE TABLE t(a, b)' on: db.
	self run: 'INSERT INTO t VALUES (1, 2), (3, 4)' on: db.
	stmt := self prepare: 'SELECT * FROM t' on: db.
	self run: 'ALTER TABLE t ADD COLUMN c DEFAULT 9' on: db.
	values := Array new: 8.
	header := self header.
	answer := SQLitePrimitives primStep: stmt into: values max: 4 limits: self limits header: header wide: WideString new.
	self assert: answer equals: -8.
	self assert: (header at: 1) equals: 0.
	self assert: (values allSatisfy: [ :each | each isNil ]).
	info := SQLitePrimitives primStatementInfo: stmt.
	self assert: (info at: 3) equals: #( 'a' 'b' 'c' ).
	"an Array sized for the old columns is refused"
	self assertFailure: (SQLitePrimitives primStep: stmt into: (Array new: 8) max: 4 limits: self limits header: header wide: WideString new) is: #'bad argument'.
	values := Array new: 12.
	answer := SQLitePrimitives primStep: stmt into: values max: 4 limits: self limits header: header wide: WideString new.
	self assert: answer equals: 101.
	self assert: (header at: 1) equals: 2.
	self assert: (values first: 6) equals: #( 1 2 9 3 4 9 )
]

{ #category : 'tests' }
SQLitePrimitiveContractTest >> testConnectionInfoAndErrors [
	| db info error name |
	db := self primMemory.
	info := SQLitePrimitives primConnectionInfo: db.
	self assert: info size equals: 12.
	self assert: (info first: 7) equals: #( 0 0 0 true 0 0 '' ).
	self assert: ((info last: 4) allSatisfy: [ :each | each = 0 ]).
	self assert: (SQLitePrimitives primErrorString: 5) equals: 'database is locked'.
	self assertFailure: (SQLitePrimitives primErrorString: (1 bitShift: 40)) is: #'bad argument'.
	self assertFailure: (SQLitePrimitives primErrorString: 'x') is: #'bad argument'.
	"a message that is not Latin-1 is a ByteArray of UTF-8"
	name := String with: (Character value: 955).
	self assert: (SQLitePrimitives primPrepare: db sql: 'SELECT * FROM ' , name from: 0 flags: 0 timeout: 10000 info: (WordArray new: 8)) equals: 1.
	error := SQLitePrimitives primLastError: db.
	self assert: (error first: 2) equals: #( 1 1 ).
	self assert: (error at: 3) class equals: ByteArray.
	self assert: (error at: 3) utf8Decoded equals: 'no such table: ' , name.
	self assert: (error at: 4) equals: -1.
	self assert: (SQLitePrimitives primPrepare: db sql: 'SELECT 1 FROM ' , name , ' WHERE = 2' from: 0 flags: 0 timeout: 10000 info: (WordArray new: 8)) equals: 1.
	self assert: ((SQLitePrimitives primLastError: db) at: 4) equals: 23.
	self assertFailure: (SQLitePrimitives primConnectionInfo: 42) is: #'bad argument'
]

{ #category : 'tests' }
SQLitePrimitiveContractTest >> testHandles [
	| db stmt |
	db := self primMemory.
	stmt := self prepare: 'SELECT 1' on: db.
	"a handle of another kind is a bad argument; one that is not a SmallInteger too"
	self assertFailure: (SQLitePrimitives primConnectionInfo: stmt) is: #'bad argument'.
	self assertFailure: (SQLitePrimitives primStatementInfo: db) is: #'bad argument'.
	self assertFailure: (SQLitePrimitives primStatementInfo: nil) is: #'bad argument'.
	self assertFailure: (SQLitePrimitives primStatementInfo: (1 bitShift: 70)) is: #'bad argument'.
	self assertFailure: (SQLitePrimitives primRelease: 'x') is: #'bad argument'.
	"a forged one is not found; release answers false for it"
	self assertFailure: (SQLitePrimitives primStatementInfo: stmt + 1) is: #'not found'.
	self deny: (SQLitePrimitives primRelease: 12345).
	"releasing the connection releases its statement"
	self assert: (SQLitePrimitives primRelease: db).
	self deny: (SQLitePrimitives primRelease: db).
	self assertFailure: (SQLitePrimitives primStatementInfo: stmt) is: #'not found'.
	self deny: (SQLitePrimitives primRelease: stmt)
]

{ #category : 'tests' }
SQLitePrimitiveContractTest >> testInfoLayout [
	| info |
	info := SQLitePrimitives primInfo.
	self assert: info size equals: 20.
	self assert: info size equals: SQLitePrimitives infoKeys size.
	self assert: info first equals: 1.
	self assert: (info at: 2) equals: 'SQLitePlugin 1.0'.
	self assert: (info at: 3) equals: '3.54.1'.
	self assert: ((info at: 4) beginsWith: '2026-').
	self assert: (#( 'native' 'emscripten' ) includes: (info at: 5)).
	self assert: (#( 'native' 'node' 'web' ) includes: (info at: 6)).
	self assert: (#( 'durable' 'noFsync' 'onImageSave' ) includes: (info at: 7)).
	self assert: (info at: 8) equals: 0.
	self assert: ((info at: 9) allSatisfy: [ :each | each isString ]).
	#( 'THREADSAFE=0' 'ENABLE_FTS5' 'ENABLE_RTREE' 'ENABLE_MATH_FUNCTIONS' 'ENABLE_SESSION' 'MAX_MMAP_SIZE=0' ) do: [ :each |
		self assert: ((info at: 9) includes: each) description: each ].
	self assert: (info copyFrom: 10 to: 13) equals: #( 1000 256 4096 1048576 ).
	self assert: ((info at: 5) = 'native'
			 ifTrue: [ #( 50 1073741824 ) ]
			 ifFalse: [ #( 20 67108864 ) ]) equals: { info at: 14. info at: 15 }.
	self assert: (info at: 16) <= (info at: 15).
	self assert: (info at: 17) size equals: 14.
	self assert: (info at: 18) size equals: 14.
	self assert: ((info at: 18) at: 8) equals: 0.
	self assert: ((info at: 17) at: 9) equals: ((info at: 5) = 'native'
			 ifTrue: [ 200 ]
			 ifFalse: [ 100 ]).
	self assert: (info at: 19) equals: (1 bitShift: 20).
	self assert: (#( 'unix' 'win32' ) includes: (info at: 20))
]

{ #category : 'tests' }
SQLitePrimitiveContractTest >> testLimitsAndSwitches [
	| db caps |
	db := self primMemory.
	caps := SQLitePrimitives primInfo at: 17.
	"indices 0 to 13; v < 0 queries; above the cap clamped in 64 bits"
	self assertFailure: (SQLitePrimitives primSetLimit: db index: 14 value: 1) is: #'bad argument'.
	self assertFailure: (SQLitePrimitives primSetLimit: db index: -1 value: 1) is: #'bad argument'.
	self assertFailure: (SQLitePrimitives primSetLimit: db index: 0 value: nil) is: #'bad argument'.
	self assert: (SQLitePrimitives primSetLimit: db index: 0 value: -1) equals: caps first.
	self assert: (SQLitePrimitives primSetLimit: db index: 0 value: (1 bitShift: 32) + 5) equals: caps first.
	self assert: (SQLitePrimitives primSetLimit: db index: 0 value: -1) equals: caps first.
	self assert: (SQLitePrimitives primSetLimit: db index: 13 value: 100) equals: 2500.
	self assert: (SQLitePrimitives primSetLimit: db index: 13 value: -1) equals: 100.
	self assert: (SQLitePrimitives primSetLimit: db index: 7 value: -1) equals: 0.
	"switches 0 to 8 take 0 or 1; FP_DIGITS 4 to 23; 9 ALLOW_ATTACH 0 to 10"
	self assertFailure: (SQLitePrimitives primDbConfig: db option: 10 value: 1) is: #'bad argument'.
	self assertFailure: (SQLitePrimitives primDbConfig: db option: 9 value: 11) is: #'bad argument'.
	"docs-api-6: the attached limit (7) stays under the ATTACH grant (9), which sets it and both ATTACH switches"
	self assert: (SQLitePrimitives primSetLimit: db index: 7 value: 5) equals: 0.
	self assert: (SQLitePrimitives primSetLimit: db index: 7 value: -1) equals: 0.
	self assert: (SQLitePrimitives primDbConfig: db option: 9 value: 2) equals: 2.
	self assert: (SQLitePrimitives primSetLimit: db index: 7 value: -1) equals: 2.
	self assert: (SQLitePrimitives primDbConfig: db option: 5 value: -1) equals: 1.
	self assert: (SQLitePrimitives primDbConfig: db option: 6 value: -1) equals: 1.
	self assert: (SQLitePrimitives primSetLimit: db index: 7 value: 5) equals: 2.
	self assert: (SQLitePrimitives primSetLimit: db index: 7 value: -1) equals: 2.
	self assert: (SQLitePrimitives primSetLimit: db index: 7 value: 1) equals: 2.
	self assert: (SQLitePrimitives primDbConfig: db option: 9 value: 0) equals: 0.
	self assert: (SQLitePrimitives primSetLimit: db index: 7 value: -1) equals: 0.
	self assert: (SQLitePrimitives primDbConfig: db option: 6 value: -1) equals: 0.
	self assertFailure: (SQLitePrimitives primDbConfig: db option: 0 value: 2) is: #'bad argument'.
	self assertFailure: (SQLitePrimitives primDbConfig: db option: 7 value: 3) is: #'bad argument'.
	self assertFailure: (SQLitePrimitives primDbConfig: db option: 7 value: 24) is: #'bad argument'.
	self assert: (SQLitePrimitives primDbConfig: db option: 7 value: -1) equals: 17.
	self assert: (SQLitePrimitives primDbConfig: db option: 3 value: -1) equals: 1.
	self assert: (SQLitePrimitives primDbConfig: db option: 4 value: -1) equals: 0.
	self assert: (SQLitePrimitives primDbConfig: db option: 0 value: 1) equals: 1.
	"the heap limit: at least 0"
	self assertFailure: (SQLitePrimitives primSetHeapLimit: -1) is: #'bad argument'.
	self assertFailure: (SQLitePrimitives primSetHeapLimit: nil) is: #'bad argument'
]

{ #category : 'tests' }
SQLitePrimitiveContractTest >> testOpenChecks [
	| answer |
	{ nil. 42. Object new. #( 1 ). 1.5e300 } do: [ :each |
		self assertFailure: (SQLitePrimitives primOpen: each flags: 2 vfs: nil) is: #'bad argument' ].
	self assertFailure: (SQLitePrimitives primOpen: 'a' , (String with: (Character value: 0)) flags: 2 vfs: nil) is: #'bad argument'.
	{ -1. 32. 3. nil } do: [ :each |
		self assertFailure: (SQLitePrimitives primOpen: ':memory:' flags: each vfs: nil) is: #'bad argument' ].
	{ 'unix-none'. 'nosuch'. 42 } do: [ :each |
		self assertFailure: (SQLitePrimitives primOpen: ':memory:' flags: 2 vfs: each) is: #'bad argument' ].
	"a URI may not choose a refused VFS or switch the locks off"
	self assert: (SQLitePrimitives primOpen: 'file:' , (self directory / 'u.db') fullName , '?vfs=unix-none' flags: 6 vfs: nil) equals: -4.
	self assert: (SQLitePrimitives primOpen: 'file:' , (self directory / 'u.db') fullName , '?nolock=1' flags: 6 vfs: nil) equals: -4.
	"a missing directory: SQLite's code 14"
	self assert: (SQLitePrimitives primOpen: (self directory / 'no' / 'such.db') fullName flags: 2 vfs: nil) equals: 14.
	"read-only without create: a missing file is 14 too"
	self assert: (SQLitePrimitives primOpen: (self directory / 'none.db') fullName flags: 1 vfs: nil) equals: 14.
	answer := self handle: (SQLitePrimitives primOpen: (self directory / 'w.db') fullName flags: 2 vfs: nil).
	self assert: (SQLitePrimitives isHandle: answer)
]

{ #category : 'tests' }
SQLitePrimitiveContractTest >> testPrepareChecks [
	| db info stmt words |
	db := self primMemory.
	info := WordArray new: 8.
	{ nil. 42. Object new. #( 1 ). 1.5e300. (1 bitShift: 70) } do: [ :each |
		self assertFailure: (SQLitePrimitives primPrepare: db sql: each from: 0 flags: 0 timeout: 0 info: info) is: #'bad argument' ].
	"no 0 unit, in a String or a WideString"
	self assertFailure: (SQLitePrimitives primPrepare: db sql: 'SELECT 1;' , (String with: (Character value: 0)) from: 0 flags: 0 timeout: 0 info: info) is: #'bad argument'.
	self
		assertFailure: (SQLitePrimitives primPrepare: db sql: (self wide: 'SELECT 1;') , (String with: (Character value: 0) with: (Character value: 955)) from: 0 flags: 0 timeout: 0 info: info)
		is: #'bad argument'.
	"from: > 0 for a ByteArray only, at most its size"
	self assertFailure: (SQLitePrimitives primPrepare: db sql: 'SELECT 1' from: 1 flags: 0 timeout: 0 info: info) is: #'bad argument'.
	self assertFailure: (SQLitePrimitives primPrepare: db sql: 'SELECT 1' asByteArray from: 9 flags: 0 timeout: 0 info: info) is: #'bad index'.
	self assertFailure: (SQLitePrimitives primPrepare: db sql: 'SELECT 1' asByteArray from: -1 flags: 0 timeout: 0 info: info) is: #'bad index'.
	self assertFailure: (SQLitePrimitives primPrepare: db sql: 'SELECT 1' from: 0 flags: 8 timeout: 0 info: info) is: #'bad argument'.
	self assertFailure: (SQLitePrimitives primPrepare: db sql: 'SELECT 1' from: 0 flags: 0 timeout: -1 info: info) is: #'bad argument'.
	"the info: mutable words of 8, not the SQL"
	self assertFailure: (SQLitePrimitives primPrepare: db sql: 'SELECT 1' from: 0 flags: 0 timeout: 0 info: (ByteArray new: 32)) is: #'bad argument'.
	self assertFailure: (SQLitePrimitives primPrepare: db sql: 'SELECT 1' from: 0 flags: 0 timeout: 0 info: (WordArray new: 7)) is: #'bad argument'.
	words := WordArray new: 8.
	self assertFailure: (SQLitePrimitives primPrepare: db sql: words from: 0 flags: 0 timeout: 0 info: words) is: #'bad argument'.
	self assertFailure: (SQLitePrimitives primPrepare: db sql: 'SELECT 1' from: 0 flags: 0 timeout: 0 info: (self readOnly: (WordArray new: 8))) is: #'no modification'.
	"answers: a statement and its info"
	stmt := self handle: (SQLitePrimitives primPrepare: db sql: 'SELECT 1, ?; SELECT 2' from: 0 flags: 0 timeout: 0 info: info).
	self assert: info asArray equals: #( 12 16rFFFFFFFF 2 1 1 0 0 0 ).
	"the tail of a ByteArray in bytes, of a String in characters"
	self assert: (SQLitePrimitives primPrepare: db sql: ' ;; ' from: 0 flags: 0 timeout: 0 info: info) equals: 0.
	self assert: info first equals: 4.
	self assert: (SQLitePrimitives primPrepare: db sql: '-- nothing' asByteArray from: 0 flags: 0 timeout: 0 info: info) equals: 0.
	self assert: info first equals: 10.
	stmt := self handle: (SQLitePrimitives primPrepare: db sql: ' ;; SELECT 1' asByteArray from: 4 flags: 0 timeout: 0 info: info).
	self assert: info first equals: 12.
	stmt := self handle: (SQLitePrimitives primPrepare: db sql: (self wide: 'SELECT ''') , (String with: (Character value: 955)) , '''; SELECT 3' from: 0 flags: 0 timeout: 0 info: info).
	self assert: info first equals: 11.
	stmt := self handle: (SQLitePrimitives primPrepare: db sql: ('SELECT ''' , (String with: (Character value: 955)) , '''; SELECT 3') utf8Encoded from: 0 flags: 0 timeout: 0 info: info).
	self assert: info first equals: 12.
	"an error and its offset"
	self assert: (SQLitePrimitives primPrepare: db sql: 'SELECT nocol' from: 0 flags: 0 timeout: 0 info: info) equals: 1.
	self assert: (info at: 2) equals: 7.
	"a surrogate in a WideString"
	self assert: (SQLitePrimitives primPrepare: db sql: (self wide: 'SELECT ''') , (String with: (Character value: 16rDC00)) , '''' from: 0 flags: 0 timeout: 0 info: info) equals: -4
]

{ #category : 'tests' }
SQLitePrimitiveContractTest >> testReleaseAll [
	| a b |
	a := self primMemory.
	b := self primMemory.
	self assert: SQLitePrimitives primReleaseAll >= 2.
	self assertFailure: (SQLitePrimitives primConnectionInfo: a) is: #'not found'.
	self assertFailure: (SQLitePrimitives primConnectionInfo: b) is: #'not found'
]

{ #category : 'tests' }
SQLitePrimitiveContractTest >> testStaleCursorStatus [
	"-10: the statement was reset since the cursor's first fetch"

	| db stmt header values execution |
	db := self primMemory.
	stmt := self prepare: 'WITH RECURSIVE c(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM c WHERE i < 10) SELECT i FROM c' on: db.
	header := self header.
	values := Array new: 2.
	self assert: (SQLitePrimitives primStep: stmt into: values max: 2 limits: self limits header: header wide: WideString new) equals: 100.
	execution := header at: 9.
	self assert: execution > 0.
	self
		assert: (SQLitePrimitives primStep: stmt into: (Array new: 2) max: 2 limits: (self limits at: 5 put: execution; yourself) header: header wide: WideString new)
		equals: 100.
	self assert: (SQLitePrimitives primReset: stmt clear: false) equals: 0.
	self
		assert: (SQLitePrimitives primStep: stmt into: (Array new: 2) max: 2 limits: (self limits at: 5 put: execution; yourself) header: header wide: WideString new)
		equals: -10.
	self assertFailure: (SQLitePrimitives primReset: stmt clear: nil) is: #'bad argument'
]

{ #category : 'tests' }
SQLitePrimitiveContractTest >> testStatementInfo [
	| db stmt info |
	db := self primMemory.
	self run: 'CREATE TABLE t(a INTEGER, b TEXT)' on: db.
	stmt := self prepare: 'SELECT a, b AS bee, 1 FROM t WHERE a = ?1 OR b = :r OR b = @s OR b = $b OR a = ?' on: db.
	info := SQLitePrimitives primStatementInfo: stmt.
	self assert: info size equals: 7.
	self assert: (info at: 1) equals: 'SELECT a, b AS bee, 1 FROM t WHERE a = ?1 OR b = :r OR b = @s OR b = $b OR a = ?'.
	self assert: (info at: 3) equals: #( 'a' 'bee' '1' ).
	self assert: (info at: 4) equals: #( 'INTEGER' 'TEXT' nil ).
	self assert: (info at: 5) equals: #( '?1' ':r' '@s' '$b' nil ).
	self deny: (info at: 6).
	self assert: (info at: 7)
]

{ #category : 'tests' }
SQLitePrimitiveContractTest >> testStatisticsLayout [
	| stats |
	stats := SQLitePrimitives primStatistics.
	self assert: stats size equals: 22.
	self assert: stats size equals: SQLitePrimitives statisticsKeys size.
	self assert: (stats allSatisfy: [ :each | each isInteger and: [ each >= 0 ] ])
]

{ #category : 'tests' }
SQLitePrimitiveContractTest >> testStepChecks [
	| db stmt header limits |
	db := self primMemory.
	stmt := self prepare: 'SELECT 1, 2' on: db.
	header := self header.
	limits := self limits.
	"the values: an Array (exactly) of at least max x columns; max 1 to 4096"
	self assertFailure: (SQLitePrimitives primStep: stmt into: (OrderedCollection new: 4) max: 1 limits: limits header: header wide: WideString new) is: #'bad argument'.
	self assertFailure: (SQLitePrimitives primStep: stmt into: (Array new: 3) max: 2 limits: limits header: header wide: WideString new) is: #'bad argument'.
	#( 0 4097 nil ) do: [ :each |
		self assertFailure: (SQLitePrimitives primStep: stmt into: (Array new: 8194) max: each limits: limits header: header wide: WideString new) is: #'bad argument' ].
	"the limits: words of 8, [3] 0 to 2, [5..7] 0"
	self assertFailure: (SQLitePrimitives primStep: stmt into: (Array new: 2) max: 1 limits: (WordArray new: 7) header: header wide: WideString new) is: #'bad argument'.
	self assertFailure: (SQLitePrimitives primStep: stmt into: (Array new: 2) max: 1 limits: (self limits at: 4 put: 3; yourself) header: header wide: WideString new) is: #'bad argument'.
	6 to: 8 do: [ :i |
		self assertFailure: (SQLitePrimitives primStep: stmt into: (Array new: 2) max: 1 limits: (self limits at: i put: 1; yourself) header: header wide: WideString new) is: #'bad argument' ].
	"the header: mutable words of 10, distinct from the limits"
	self assertFailure: (SQLitePrimitives primStep: stmt into: (Array new: 2) max: 1 limits: limits header: (WordArray new: 9) wide: WideString new) is: #'bad argument'.
	self assertFailure: (SQLitePrimitives primStep: stmt into: (Array new: 2) max: 1 limits: limits header: limits wide: WideString new) is: #'bad argument'.
	self assertFailure: (SQLitePrimitives primStep: stmt into: (Array new: 2) max: 1 limits: limits header: (self readOnly: self header) wide: WideString new) is: #'no modification'.
	self assertFailure: (SQLitePrimitives primStep: stmt into: (self readOnly: (Array new: 2)) max: 1 limits: limits header: header wide: WideString new) is: #'no modification'.
	"the wide prototype: an empty words object, not a Float, a String or a Symbol"
	{ 1.5e300. (String with: (Character value: 955)) asSymbol. self wide: 'a'. String new. nil } do: [ :each |
		self assertFailure: (SQLitePrimitives primStep: stmt into: (Array new: 2) max: 1 limits: limits header: header wide: each) is: #'bad argument' ].
	"nothing was written by a failing call"
	self assert: (header allSatisfy: [ :each | each = 16r5A5A5A5A ]).
	"the example of the contract"
	stmt := self prepare: 'SELECT 1, ''a''' on: db.
	self assert: (SQLitePrimitives primStep: stmt into: (Array new: 512) max: 256 limits: limits header: header wide: WideString new) equals: 101.
	self assert: header first equals: 1
]

{ #category : 'tests' }
SQLitePrimitiveContractTest >> testStepValues [
	| db stmt values header |
	db := self primMemory.
	stmt := self prepare: 'SELECT 1, ''a'', ''caf'' || char(233), char(955), 2.5, 1.0e300, x''0102'', NULL, 9223372036854775807, -9223372036854775808, 1152921504606846975, 1152921504606846976' on: db.
	values := Array new: 12.
	header := self header.
	self assert: (SQLitePrimitives primStep: stmt into: values max: 1 limits: self limits header: header wide: WideString new) equals: 100.
	self assert: values equals: {
			1.
			'a'.
			'caf' , (String with: (Character value: 233)).
			String with: (Character value: 955).
			2.5.
			1.0e300.
			#[ 1 2 ].
			nil.
			9223372036854775807.
			-9223372036854775808.
			1152921504606846975.
			1152921504606846976 }.
	self assert: (values at: 3) isByteString.
	self assert: (values at: 4) isWideString.
	self assert: (values at: 11) class equals: SmallInteger.
	self assert: (values at: 12) class equals: LargePositiveInteger.
	self assert: (header at: 5) equals: 1.
	self assert: (header at: 6) equals: 1
]

{ #category : 'tests' }
SQLitePrimitiveContractTest >> testUtf8Helpers [
	| bytes |
	bytes := SQLitePrimitives primUtf8Encode: 'a' , (String with: (Character value: 233) with: (Character value: 955) with: (Character value: 16r1F600)).
	self assert: bytes equals: #[ 97 195 169 206 187 240 159 152 128 ].
	self assert: (SQLitePrimitives primUtf8Encode: 'abc') equals: #[ 97 98 99 ].
	self assert: (SQLitePrimitives primUtf8Encode: (String with: (Character value: 16rD800))) equals: -4.
	self assertFailure: (SQLitePrimitives primUtf8Encode: 42) is: #'bad argument'.
	self assert: (SQLitePrimitives primUtf8Count: bytes from: 0 to: bytes size) equals: 4.
	self assert: (SQLitePrimitives primUtf8Count: bytes from: 1 to: 5) equals: 2.
	self assert: (SQLitePrimitives primUtf8Count: #[ 16rC0 16r80 16rED 16rA0 16r80 ] from: 0 to: 5) equals: 5.
	self assertFailure: (SQLitePrimitives primUtf8Count: bytes from: 3 to: 2) is: #'bad index'.
	self assertFailure: (SQLitePrimitives primUtf8Count: bytes from: 0 to: 10) is: #'bad index'.
	self assertFailure: (SQLitePrimitives primUtf8Count: 'abc' from: 0 to: 1) is: #'bad argument'
]

{ #category : 'tests' }
SQLitePrimitiveContractTest >> testWordArraysAreWordArrays [
	"glue-2: every word array (the prepare and bind info, the step's limits and header, the backup and apply headers) is a WordArray exactly; a Float, a WideSymbol, a Bitmap or a WideString is refused before anything is written, so neither the Float nor the symbol table changes"

	| db other stmt backup float value name symbol policy |
	db := self primMemory.
	other := self primMemory.
	self run: 'CREATE TABLE t(x)' on: db.
	stmt := self prepare: 'SELECT ?' on: db.
	backup := self handle: (SQLitePrimitives primBackupInit: other schema: 'main' from: db schema: 'main').
	policy := #[ 0 0 0 0 0 0 ].
	float := 1.0e300 * 1.0e5 / 1.0e10.
	value := float * 1.
	name := 'abcdefghijkl' , (String with: (Character value: 955)).
	symbol := name asSymbol.
	{ float. symbol. Bitmap new: 12. WideString new: 12 } do: [ :each |
		self assertFailure: (SQLitePrimitives primPrepare: db sql: 'SELECT 1' from: 0 flags: 0 timeout: 0 info: each) is: #'bad argument'.
		self assertFailure: (SQLitePrimitives primBind: stmt values: { Float nan } kinds: nil info: each) is: #'bad argument'.
		self assertFailure: (SQLitePrimitives primStep: stmt into: (Array new: 1) max: 1 limits: self limits header: each wide: WideString new) is: #'bad argument'.
		self assertFailure: (SQLitePrimitives primStep: stmt into: (Array new: 1) max: 1 limits: each header: self header wide: WideString new) is: #'bad argument'.
		self assertFailure: (SQLitePrimitives primBackupStep: backup pages: 1 header: each) is: #'bad argument'.
		self
			assertFailure: (SQLitePrimitives primChangesetApply: other changeset: #[  ] tables: nil policy: policy flags: 0 limits: (WordArray new: 8) log: Array new header: each)
			is: #'bad argument'.
		self
			assertFailure: (SQLitePrimitives primChangesetApply: other changeset: #[  ] tables: nil policy: policy flags: 0 limits: each log: Array new header: (WordArray new: 6))
			is: #'bad argument' ].
	self assert: float equals: value.
	self assert: name asSymbol identicalTo: symbol.
	self assert: symbol asString equals: name.
	"the same calls with WordArrays answer"
	self assert: (SQLitePrimitives primBind: stmt values: { Float nan } kinds: nil info: (WordArray new: 2)) equals: -4.
	self assert: (SQLitePrimitives primBackupStep: backup pages: 1024 header: (WordArray new: 4)) equals: 101.
	self assert: (SQLitePrimitives primRelease: backup).
	self
		assert: (SQLitePrimitives primChangesetApply: other changeset: #[  ] tables: nil policy: policy flags: 0 limits: (WordArray new: 8) log: Array new header: (WordArray new: 6))
		equals: 0
]

{ #category : 'wrong arity' }
SQLitePrimitiveContractTest >> primInfo: x [
	<primitive: 'primitiveInfo' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : 'wrong arity' }
SQLitePrimitiveContractTest >> primStatistics: x [
	<primitive: 'primitiveStatistics' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : 'wrong arity' }
SQLitePrimitiveContractTest >> primOpen: a0 flags: a1 [
	<primitive: 'primitiveOpen' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : 'wrong arity' }
SQLitePrimitiveContractTest >> primRelease [
	<primitive: 'primitiveRelease' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : 'wrong arity' }
SQLitePrimitiveContractTest >> primReleaseAll: x [
	<primitive: 'primitiveReleaseAll' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : 'wrong arity' }
SQLitePrimitiveContractTest >> primLastError [
	<primitive: 'primitiveLastError' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : 'wrong arity' }
SQLitePrimitiveContractTest >> primErrorString [
	<primitive: 'primitiveErrorString' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : 'wrong arity' }
SQLitePrimitiveContractTest >> primConnectionInfo [
	<primitive: 'primitiveConnectionInfo' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : 'wrong arity' }
SQLitePrimitiveContractTest >> primSetLimit: a0 index: a1 [
	<primitive: 'primitiveSetLimit' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : 'wrong arity' }
SQLitePrimitiveContractTest >> primDbConfig: a0 option: a1 [
	<primitive: 'primitiveDbConfig' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : 'wrong arity' }
SQLitePrimitiveContractTest >> primSetHeapLimit [
	<primitive: 'primitiveSetHeapLimit' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : 'wrong arity' }
SQLitePrimitiveContractTest >> primPrepare: a0 sql: a1 from: a2 flags: a3 timeout: a4 [
	<primitive: 'primitivePrepare' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : 'wrong arity' }
SQLitePrimitiveContractTest >> primStatementInfo [
	<primitive: 'primitiveStatementInfo' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : 'wrong arity' }
SQLitePrimitiveContractTest >> primBind: a0 values: a1 kinds: a2 [
	<primitive: 'primitiveBind' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : 'wrong arity' }
SQLitePrimitiveContractTest >> primStep: a0 into: a1 max: a2 limits: a3 header: a4 [
	<primitive: 'primitiveStep' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : 'wrong arity' }
SQLitePrimitiveContractTest >> primReset: a0 [
	<primitive: 'primitiveReset' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : 'wrong arity' }
SQLitePrimitiveContractTest >> primBackupInit: a0 schema: a1 from: a2 [
	<primitive: 'primitiveBackupInit' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : 'wrong arity' }
SQLitePrimitiveContractTest >> primBackupStep: a0 pages: a1 [
	<primitive: 'primitiveBackupStep' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : 'wrong arity' }
SQLitePrimitiveContractTest >> primBlobOpen: a0 schema: a1 table: a2 column: a3 row: a4 [
	<primitive: 'primitiveBlobOpen' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : 'wrong arity' }
SQLitePrimitiveContractTest >> primBlobRead: a0 at: a1 into: a2 at: a3 [
	<primitive: 'primitiveBlobRead' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : 'wrong arity' }
SQLitePrimitiveContractTest >> primBlobWrite: a0 at: a1 from: a2 at: a3 [
	<primitive: 'primitiveBlobWrite' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : 'wrong arity' }
SQLitePrimitiveContractTest >> primBlobInfo: a0 [
	<primitive: 'primitiveBlobInfo' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : 'wrong arity' }
SQLitePrimitiveContractTest >> primSerialize: a0 [
	<primitive: 'primitiveSerialize' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : 'wrong arity' }
SQLitePrimitiveContractTest >> primDeserialize: a0 schema: a1 from: a2 [
	<primitive: 'primitiveDeserialize' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : 'wrong arity' }
SQLitePrimitiveContractTest >> primSessionCreate: a0 [
	<primitive: 'primitiveSessionCreate' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : 'wrong arity' }
SQLitePrimitiveContractTest >> primSessionAttach: a0 [
	<primitive: 'primitiveSessionAttach' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : 'wrong arity' }
SQLitePrimitiveContractTest >> primSessionConfig: a0 enable: a1 [
	<primitive: 'primitiveSessionConfig' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : 'wrong arity' }
SQLitePrimitiveContractTest >> primSessionChangeset: a0 [
	<primitive: 'primitiveSessionChangeset' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : 'wrong arity' }
SQLitePrimitiveContractTest >> primChangesetInvert [
	<primitive: 'primitiveChangesetInvert' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : 'wrong arity' }
SQLitePrimitiveContractTest >> primChangesetCombine: a0 [
	<primitive: 'primitiveChangesetCombine' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : 'wrong arity' }
SQLitePrimitiveContractTest >> primChangesetDecode: a0 [
	<primitive: 'primitiveChangesetDecode' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : 'wrong arity' }
SQLitePrimitiveContractTest >> primChangesetApply: a0 changeset: a1 tables: a2 policy: a3 flags: a4 limits: a5 log: a6 [
	<primitive: 'primitiveChangesetApply' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : 'wrong arity' }
SQLitePrimitiveContractTest >> primUtf8Encode [
	<primitive: 'primitiveUtf8Encode' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]

{ #category : 'wrong arity' }
SQLitePrimitiveContractTest >> primUtf8Count: a0 from: a1 [
	<primitive: 'primitiveUtf8Count' module: 'SQLitePlugin' error: ec>
	^ SQLiteFailure on: ec
]
