"
I measure sqlite.st on the VM that runs me, and print a table (`SQLiteBenchmark run`, or `SQLiteBenchmark new rows: 20000; report`):

- reading: a table of `rows` rows (200,000 by default) of six columns (`a` a small integer, `b` an integer near 2 raisedTo: 62, `c` a REAL, `d` ASCII text, `e` Latin-1 or Greek text, `f` 16 random bytes or NULL), read with batches of 1, 16, 256 and 4096 rows: nanoseconds per row;
- inserting: `rows // 2` rows of three columns in one transaction with one prepared statement: nanoseconds per row;
- point lookups: `rows // 2` primary key lookups through `valueOf:with:` (the statement cache): microseconds per lookup;
- full text: an FTS5 query over `rows // 10` documents, run 100 times: microseconds per query.

Every connection I open is in memory, has a timeout of 60 s and is closed at the end. I am not run by any test.
"
Class {
	#name : 'SQLiteBenchmark',
	#superclass : 'Object',
	#instVars : [
		'rows',
		'results'
	],
	#category : 'SQLite-Benchmarks-Benchmarks',
	#package : 'SQLite-Benchmarks',
	#tag : 'Benchmarks'
}

{ #category : 'running' }
SQLiteBenchmark class >> run [
	"Run the benchmark with its default size and answer the report (a String)"

	^ self new report
]

{ #category : 'private' }
SQLiteBenchmark >> add: aName value: aNumber unit: aString [
	results add: {
			aName.
			aNumber.
			aString }
]

{ #category : 'running' }
SQLiteBenchmark >> benchFullText: db [
	| documents words random microseconds count |
	documents := rows // 10.
	words := #( 'alpha' 'beta' 'gamma' 'delta' 'epsilon' 'zeta' 'eta' 'theta' 'iota' 'kappa' 'lambda' 'mu' ).
	random := Random seed: 42.
	db execute: 'CREATE VIRTUAL TABLE docs USING fts5(body)'.
	db prepare: 'INSERT INTO docs(body) VALUES (?)' do: [ :statement |
		db transaction: [
			1 to: documents do: [ :i |
				statement executeWith: { (String streamContents: [ :stream |
						  1 to: 12 do: [ :k |
							  stream
								  nextPutAll: (words at: (random nextInteger: words size));
								  space ] ]) } ] ] ].
	count := 0.
	microseconds := self microsecondsToRun: [
		                1 to: 100 do: [ :i | count := count + (db valueOf: 'SELECT count(*) FROM docs WHERE docs MATCH ''alpha AND beta NOT gamma''') ] ].
	self add: 'full text, ' , documents printString , ' documents (us per query)' value: microseconds / 100 unit: 'us'.
	^ count
]

{ #category : 'running' }
SQLiteBenchmark >> benchInserts: db [
	| count microseconds |
	count := rows // 2.
	db execute: 'CREATE TABLE ins(id INTEGER PRIMARY KEY, n INTEGER, s TEXT)'.
	db prepare: 'INSERT INTO ins(n, s) VALUES (?, ?)' do: [ :statement |
		microseconds := self microsecondsToRun: [ db transaction: [ 1 to: count do: [ :i | statement executeWith: { i. 'value' } ] ] ] ].
	self add: 'insert, ' , count printString , ' rows, one transaction (ns per row)' value: microseconds * 1000 / count unit: 'ns'.
	^ db valueOf: 'SELECT count(*) FROM ins'
]

{ #category : 'running' }
SQLiteBenchmark >> benchLookups: db [
	| count random microseconds found |
	count := rows // 2.
	random := Random seed: 7.
	found := 0.
	microseconds := self microsecondsToRun: [
		                1 to: count do: [ :i |
			                (db valueOf: 'SELECT d FROM w WHERE rowid = ?' with: { random nextInteger: rows }) ifNotNil: [ found := found + 1 ] ] ].
	self add: 'point lookup, ' , count printString , ' (us per lookup)' value: microseconds / count unit: 'us'.
	^ found
]

{ #category : 'running' }
SQLiteBenchmark >> benchReads: db [
	#( 1 16 256 4096 ) do: [ :batch |
		| count microseconds |
		db limits: (db limits
				 rowsPerBatch: batch;
				 firstBatchRows: batch;
				 yourself).
		count := 0.
		microseconds := self microsecondsToRun: [ db query: 'SELECT a, b, c, d, e, f FROM w' do: [ :row | count := count + 1 ] ].
		count = rows ifFalse: [ self error: 'read ' , count printString , ' rows' ].
		self add: 'read ' , rows printString , ' rows of 6 columns, batches of ' , batch printString , ' (ns per row)' value: microseconds * 1000 / rows unit: 'ns' ]
]

{ #category : 'running' }
SQLiteBenchmark >> fill: db [
	db execute: 'CREATE TABLE w(a INTEGER, b INTEGER, c REAL, d TEXT, e TEXT, f BLOB)'.
	db
		execute: 'WITH RECURSIVE c(x) AS (SELECT 1 UNION ALL SELECT x + 1 FROM c WHERE x < ?)
INSERT INTO w SELECT x % 100, (CASE x % 2 WHEN 0 THEN 1 ELSE -1 END) * (4611686018427387904 - x), x * 0.25, printf(''row %d'', x), (CASE x % 2 WHEN 0 THEN printf(''caffè %d'', x) ELSE printf(''αβγδ %d'', x) END), (CASE x % 3 WHEN 0 THEN NULL ELSE randomblob(16) END) FROM c'
		with: { rows }
]

{ #category : 'initialization' }
SQLiteBenchmark >> initialize [
	super initialize.
	rows := 200000.
	results := OrderedCollection new
]

{ #category : 'private' }
SQLiteBenchmark >> microsecondsToRun: aBlock [
	| start |
	Smalltalk garbageCollect.
	start := Time microsecondClockValue.
	aBlock value.
	^ Time microsecondClockValue - start
]

{ #category : 'running' }
SQLiteBenchmark >> report [
	"Run every benchmark and answer the table, a String"

	| db |
	results := OrderedCollection new.
	db := SQLite memory.
	[
	db timeout: 60 seconds.
	self fill: db.
	self benchReads: db.
	self benchLookups: db.
	self benchInserts: db.
	self benchFullText: db ] ensure: [ db close ].
	^ String streamContents: [ :stream | self printResultsOn: stream ]
]

{ #category : 'printing' }
SQLiteBenchmark >> printResultsOn: aStream [
	| info |
	info := SQLite pluginInfo.
	aStream
		nextPutAll: 'SQLite ';
		nextPutAll: (info at: #version);
		nextPutAll: ', ';
		nextPutAll: (info at: #pluginVersion);
		nextPutAll: ', ';
		nextPutAll: (info at: #platform);
		nextPutAll: ' ';
		nextPutAll: (info at: #host);
		nextPutAll: ', Pharo ';
		nextPutAll: SystemVersion current dottedMajorMinorPatch;
		nextPutAll: ', ';
		nextPutAll: OSPlatform current name;
		nextPutAll: ' ';
		nextPutAll: (Smalltalk vm wordSize * 8) printString;
		nextPutAll: '-bit';
		nextPutAll: ', ';
		nextPutAll: Date today yyyymmdd;
		cr.
	results do: [ :each |
		aStream
			nextPutAll: ((each at: 2) printShowingDecimalPlaces: 2) ;
			space;
			nextPutAll: (each at: 3);
			tab;
			nextPutAll: (each at: 1);
			cr ]
]

{ #category : 'accessing' }
SQLiteBenchmark >> results [
	"{ name. value. unit } of the last report"

	^ results
]

{ #category : 'accessing' }
SQLiteBenchmark >> rows [
	^ rows
]

{ #category : 'accessing' }
SQLiteBenchmark >> rows: anInteger [
	"The rows of the read table (200,000 by default); the other benchmarks take a half or a tenth"

	rows := anInteger
]
