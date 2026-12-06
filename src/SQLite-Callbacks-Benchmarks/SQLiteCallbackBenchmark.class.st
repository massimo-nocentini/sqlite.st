"
I measure the image's blocks inside SQLite (the group `Callbacks`) on the VM that runs me, as gate G-C of pharo-vm's Phase 2 specification (section 4.8) asks, and print a table: `SQLiteCallbackBenchmark run`, or `SQLiteCallbackBenchmark new rows: 100000; report`.

- M2, a scalar function: `SELECT f(x) FROM t` over `rows` rows (1,000,000; `t(x INTEGER, y INTEGER, s TEXT)`), `f` = `[ :x | x * 2 ]`, against `SELECT x * 2 FROM t` on a connection without blocks and on the same connection (whose statements all take the kit's path, about 30 ns per row more): T2 is the function's cost per row over the C expression on the connection without blocks, at most 500 ns (the cost over the same connection's `x * 2` is printed too);
- M3, a collation: `SELECT s FROM t2 ORDER BY s COLLATE c` over `sortRows` rows (100,000 random texts of 8 letters; about 1.5 million comparisons, counted), `c` = `[ :a :b | (a compare: b) - 2 ]`, against `ORDER BY s` (BINARY, in C) and against reading the rows and sorting them in the image (`sort:`): T3 is the time of the collation, at most 0.6 s;
- M4, an aggregate: `SELECT x % groups, mysum(x) FROM t GROUP BY 1` over `rows` rows in `groups` (1,000) groups, `mysum` = init 0, step `[ :sum :x | sum + x ]`, against `sum(x)`.

Each statement runs to its end with `execute:` (rows discarded, so that the time is SQLite's and the blocks'), best of `repeats` (5) runs, after a warm-up run, each run after `Smalltalk garbageCollectMost`. The databases are in memory, without a timeout (SQLite's default; M2 is also run once with one, which makes the plugin time every callback), closed at the end. `results` keeps the rows ({name. value. unit}), `verdicts` the gate's ({name. value. limit. passed}). Without a backend of the callback kit (WebAssembly, or no plugin) the report says so and measures nothing. I am not run by any test.
"
Class {
	#name : 'SQLiteCallbackBenchmark',
	#superclass : 'Object',
	#instVars : [
		'rows',
		'sortRows',
		'groups',
		'repeats',
		'results',
		'verdicts'
	],
	#category : 'SQLite-Callbacks-Benchmarks',
	#package : 'SQLite-Callbacks-Benchmarks'
}

{ #category : 'running' }
SQLiteCallbackBenchmark class >> run [
	"Run me with my default sizes and answer the report (a String)"

	^ self new report
]

{ #category : 'private' }
SQLiteCallbackBenchmark >> add: aName value: aNumber unit: aString [

	results add: {
			aName.
			aNumber.
			aString }
]

{ #category : 'running' }
SQLiteCallbackBenchmark >> benchAggregate: db [
	"M4"

	| sql function builtin |
	db createAggregate: 'mysum' arguments: 1 init: 0 step: [ :sum :x | sum + x ] final: [ :sum | sum ].
	sql := 'SELECT x % ' , groups printString , ', {1}(x) FROM t GROUP BY 1'.
	((db rowsOf: (sql format: { 'mysum' })) collect: [ :row | row values asArray ]) = ((db rowsOf: (sql format: { 'sum' })) collect: [ :row | row values asArray ])
		ifFalse: [ ^ self error: 'mysum and sum differ' ].
	function := self microsecondsToRun: [ db execute: (sql format: { 'mysum' }) ].
	builtin := self microsecondsToRun: [ db execute: (sql format: { 'sum' }) ].
	self add: 'M4 aggregate mysum(x), ' , rows printString , ' rows in ' , groups printString , ' groups (ms)' value: function / 1000 unit: 'ms'.
	self add: 'M4 sum(x), the same (ms)' value: builtin / 1000 unit: 'ms'.
	self add: 'M4 aggregate cost over sum (ns per row)' value: function - builtin * 1000 / rows unit: 'ns'
]

{ #category : 'running' }
SQLiteCallbackBenchmark >> benchCollation: db [
	"M3"

	| comparisons collated binary image |
	comparisons := 0.
	db createCollation: 'counted' do: [ :a :b |
		comparisons := comparisons + 1.
		(a compare: b) - 2 ].
	db execute: 'SELECT s FROM t2 ORDER BY s COLLATE counted'.
	db createCollation: 'c' do: [ :a :b | (a compare: b) - 2 ].
	(db rowsOf: 'SELECT s FROM t2 ORDER BY s COLLATE c') = (db rowsOf: 'SELECT s FROM t2 ORDER BY s') ifFalse: [
		^ self error: 'the collation and BINARY sort differently' ].
	collated := self microsecondsToRun: [ db execute: 'SELECT s FROM t2 ORDER BY s COLLATE c' ].
	binary := self microsecondsToRun: [ db execute: 'SELECT s FROM t2 ORDER BY s' ].
	image := self microsecondsToRun: [ ((db rowsOf: 'SELECT s FROM t2') collect: [ :row | row at: 1 ]) sort: [ :a :b | a <= b ] ].
	self add: 'M3 collation, ORDER BY s COLLATE c of ' , sortRows printString , ' rows, ' , comparisons printString , ' comparisons (ms; T3 <= 600)' value: collated / 1000 unit: 'ms'.
	self add: 'M3 ORDER BY s, BINARY (ms)' value: binary / 1000 unit: 'ms'.
	self add: 'M3 the rows read, then sort: in the image (ms)' value: image / 1000 unit: 'ms'.
	self add: 'M3 collation cost per comparison (ns)' value: collated - binary * 1000 / comparisons unit: 'ns'.
	self verdict: 'T3 collation (ms)' value: collated / 1000 limit: 600
]

{ #category : 'running' }
SQLiteCallbackBenchmark >> benchFunction: db plain: plain [
	"M2"

	| function samePath plainPath timed |
	db createFunction: 'f' arguments: 1 do: [ :x | x * 2 ].
	(db valueOf: 'SELECT sum(f(x)) - sum(x * 2) FROM t') = 0 ifFalse: [ ^ self error: 'f(x) is not x * 2' ].
	function := self microsecondsToRun: [ db execute: 'SELECT f(x) FROM t' ].
	samePath := self microsecondsToRun: [ db execute: 'SELECT x * 2 FROM t' ].
	plainPath := self microsecondsToRun: [ plain execute: 'SELECT x * 2 FROM t' ].
	db timeout: 10 minutes.
	timed := self microsecondsToRun: [ db execute: 'SELECT f(x) FROM t' ].
	db timeout: nil.
	self add: 'M2 SELECT f(x) FROM t, ' , rows printString , ' rows (ms)' value: function / 1000 unit: 'ms'.
	self add: 'M2 SELECT x * 2, the same connection (ms)' value: samePath / 1000 unit: 'ms'.
	self add: 'M2 SELECT x * 2, a connection without blocks (ms)' value: plainPath / 1000 unit: 'ms'.
	self add: 'M2 function cost over the C expression without blocks (ns per row; T2 <= 500)' value: function - plainPath * 1000 / rows unit: 'ns'.
	self add: 'M2 function cost over the same connection''s x * 2 (ns per row)' value: function - samePath * 1000 / rows unit: 'ns'.
	self add: 'M2 SELECT f(x) with a timeout (every callback timed: the two clocks) (ms)' value: timed / 1000 unit: 'ms'.
	self verdict: 'T2 function cost per row (ns)' value: function - plainPath * 1000 / rows limit: 500
]

{ #category : 'private' }
SQLiteCallbackBenchmark >> fill: db [
	"The tables t (rows rows) and t2 (sortRows random texts of 8 letters)"

	db execute: 'CREATE TABLE t(x INTEGER, y INTEGER, s TEXT)'.
	db execute: 'INSERT INTO t WITH RECURSIVE c(x) AS (SELECT 1 UNION ALL SELECT x + 1 FROM c WHERE x < ' , rows printString
		, ') SELECT x, x * 3, ''name'' || x FROM c'.
	db execute: 'CREATE TABLE t2(s TEXT)'.
	db execute: 'INSERT INTO t2 WITH RECURSIVE c(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM c WHERE i < ' , sortRows printString
		, ') SELECT char(97 + abs(random() % 26), 97 + abs(random() % 26), 97 + abs(random() % 26), 97 + abs(random() % 26), 97 + abs(random() % 26), 97 + abs(random() % 26), 97 + abs(random() % 26), 97 + abs(random() % 26)) FROM c'
]

{ #category : 'accessing' }
SQLiteCallbackBenchmark >> groups: anInteger [

	groups := anInteger
]

{ #category : 'initialization' }
SQLiteCallbackBenchmark >> initialize [

	super initialize.
	rows := 1000000.
	sortRows := 100000.
	groups := 1000.
	repeats := 5.
	results := OrderedCollection new.
	verdicts := OrderedCollection new
]

{ #category : 'testing' }
SQLiteCallbackBenchmark >> isAvailable [

	^ SQLite isAvailable and: [ CallbackKit isAvailableFor: SQLitePrimitives ]
]

{ #category : 'private' }
SQLiteCallbackBenchmark >> microsecondsToRun: aBlock [
	"The least microseconds of repeats runs of aBlock, after a warm-up run, each run after garbageCollectMost"

	aBlock value.
	^ ((1 to: repeats) collect: [ :k |
		   | start |
		   Smalltalk garbageCollectMost.
		   start := Time microsecondClockValue.
		   aBlock value.
		   Time microsecondClockValue - start ]) min
]

{ #category : 'private' }
SQLiteCallbackBenchmark >> open [

	^ SQLite memory
]

{ #category : 'running' }
SQLiteCallbackBenchmark >> report [
	"Measure and answer the table as a String"

	results := OrderedCollection new.
	verdicts := OrderedCollection new.
	^ String streamContents: [ :stream |
		  stream
			  nextPutAll: 'SQLiteCallbackBenchmark on ';
			  nextPutAll: Smalltalk vm version lines first;
			  nextPutAll: ', ';
			  nextPutAll: SystemVersion current printString;
			  cr.
		  self isAvailable
			  ifFalse: [
				  stream
					  nextPutAll: 'no backend of the callback kit for the SQLitePlugin here: nothing measured';
					  cr ]
			  ifTrue: [
				  | db plain |
				  db := self open.
				  plain := self open.
				  [
				  self fill: db.
				  plain execute: 'CREATE TABLE t(x INTEGER, y INTEGER, s TEXT)'.
				  plain execute: 'INSERT INTO t WITH RECURSIVE c(x) AS (SELECT 1 UNION ALL SELECT x + 1 FROM c WHERE x < ' , rows printString
					  , ') SELECT x, x * 3, ''name'' || x FROM c'.
				  self benchFunction: db plain: plain.
				  self benchCollation: db.
				  self benchAggregate: db ] ensure: [
					  db close.
					  plain close ].
				  results do: [ :each |
					  stream
						  nextPutAll: each first;
						  nextPutAll: ': ';
						  nextPutAll: (each second asFloat printShowingDecimalPlaces: 1);
						  space;
						  nextPutAll: each third;
						  cr ].
				  verdicts do: [ :each |
					  stream
						  nextPutAll: (each last
								   ifTrue: [ 'PASS ' ]
								   ifFalse: [ 'MISS ' ]);
						  nextPutAll: each first;
						  nextPutAll: ' ';
						  nextPutAll: (each second asFloat printShowingDecimalPlaces: 1);
						  nextPutAll: ' <= ';
						  print: each third;
						  cr ] ] ]
]

{ #category : 'accessing' }
SQLiteCallbackBenchmark >> repeats: anInteger [

	repeats := anInteger
]

{ #category : 'accessing' }
SQLiteCallbackBenchmark >> results [

	^ results
]

{ #category : 'accessing' }
SQLiteCallbackBenchmark >> rows: anInteger [

	rows := anInteger
]

{ #category : 'accessing' }
SQLiteCallbackBenchmark >> sortRows: anInteger [

	sortRows := anInteger
]

{ #category : 'private' }
SQLiteCallbackBenchmark >> verdict: aName value: aNumber limit: aLimit [

	verdicts add: {
			aName.
			aNumber.
			aLimit.
			(aNumber <= aLimit) }
]

{ #category : 'accessing' }
SQLiteCallbackBenchmark >> verdicts [

	^ verdicts
]
