"
I test what the plugin compiles into SQLite: FTS5 (the porter and trigram tokenizers, `bm25`, `highlight`, `snippet`), R*Tree, the math functions and JSON (in the core), and the compile options the plugin reports.
"
Class {
	#name : 'SQLiteExtensionsTest',
	#superclass : 'SQLiteTestCase',
	#instVars : [
		'db'
	],
	#category : 'SQLite-Tests-Tests',
	#package : 'SQLite-Tests',
	#tag : 'Tests'
}

{ #category : 'running' }
SQLiteExtensionsTest >> setUp [
	super setUp.
	self requirePlugin.
	db := self memory
]

{ #category : 'tests' }
SQLiteExtensionsTest >> testCompileOptions [
	| options |
	options := SQLite pluginInfo at: #compileOptions.
	#( 'ENABLE_FTS5' 'ENABLE_RTREE' 'ENABLE_MATH_FUNCTIONS' 'ENABLE_SESSION' ) do: [ :each |
		self assert: (options includes: each) description: each ].
	self assert: ((db rowsOf: 'PRAGMA compile_options') collect: [ :row | row first ]) asSet equals: options asSet
]

{ #category : 'tests' }
SQLiteExtensionsTest >> testFts5Porter [
	db execute: 'CREATE VIRTUAL TABLE docs USING fts5(title, body, tokenize = ''porter unicode61'')'.
	db execute: 'INSERT INTO docs(title, body) VALUES (?, ?)' withAll: #(
			   #( 'Dogs' 'The dogs were running in the park' )
			   #( 'Cats' 'A cat sleeps all day' )
			   #( 'Runners' 'Running, runs and ran: the runner runs' ) ).
	self assert: ((db rowsOf: 'SELECT title FROM docs WHERE docs MATCH ? ORDER BY bm25(docs)' with: #( 'run' )) collect: [ :row | row first ]) asArray equals: #( 'Runners' 'Dogs' ).
	self assert: (db valueOf: 'SELECT count(*) FROM docs WHERE docs MATCH ''sleeping''') equals: 1.
	self
		assert: (db valueOf: 'SELECT highlight(docs, 1, ''['', '']'') FROM docs WHERE docs MATCH ''cat''')
		equals: 'A [cat] sleeps all day'.
	self assert: ((db valueOf: 'SELECT snippet(docs, 1, ''<'', ''>'', ''...'', 3) FROM docs WHERE docs MATCH ''park''') includesSubstring: '<park>').
	self assert: (db valueOf: 'SELECT count(*) FROM docs WHERE docs MATCH ''title:cats''') equals: 1
]

{ #category : 'tests' }
SQLiteExtensionsTest >> testFts5Trigram [
	db execute: 'CREATE VIRTUAL TABLE names USING fts5(name, tokenize = ''trigram'')'.
	db execute: 'INSERT INTO names VALUES (?)' withAll: #( #( 'Massimo' ) #( 'Grace Hopper' ) #( 'Ada Lovelace' ) #( 'Pražák' ) ).
	self assert: (db valueOf: 'SELECT name FROM names WHERE names MATCH ''opp''') equals: 'Grace Hopper'.
	self assert: (db valueOf: 'SELECT name FROM names WHERE name LIKE ''%LOVE%''') equals: 'Ada Lovelace'.
	self assert: (db valueOf: 'SELECT name FROM names WHERE names MATCH ''ražá''') equals: 'Pražák'
]

{ #category : 'tests' }
SQLiteExtensionsTest >> testJson [
	self assert: (db valueOf: 'SELECT json_extract(''{"a": [1, 2, {"b": "x"}]}'', ''$.a[2].b'')') equals: 'x'.
	self assert: (db valueOf: 'SELECT ''{"a": 5}'' ->> ''$.a''') equals: 5.
	self assert: (db valueOf: 'SELECT ''{"a": 5}'' -> ''$.a''') equals: '5'.
	self assert: (db valueOf: 'SELECT sum(value) FROM json_each(''[1, 2, 3, 4]'')') equals: 10.
	self assert: (db valueOf: 'SELECT json_group_array(x) FROM (SELECT 1 AS x UNION ALL SELECT 2)') equals: '[1,2]'.
	self assert: (db valueOf: 'SELECT json(jsonb(''{"k":"ν"}''))') equals: '{"k":"ν"}'.
	self assert: (db valueOf: 'SELECT json_valid(''{'')') equals: 0
]

{ #category : 'tests' }
SQLiteExtensionsTest >> testMath [
	self assert: (db valueOf: 'SELECT sqrt(16)') equals: 4.0.
	self assert: (db valueOf: 'SELECT pow(2, 10)') equals: 1024.0.
	self assert: ((db valueOf: 'SELECT pi()') - Float pi) abs < 1.0e-15.
	self assert: (db valueOf: 'SELECT log10(1000)') equals: 3.0.
	self assert: (db valueOf: 'SELECT ceil(1.2) + floor(1.8) + trunc(-1.5)') equals: 2.0.
	self assert: (db valueOf: 'SELECT degrees(pi())') equals: 180.0.
	self assert: (db valueOf: 'SELECT mod(7, 3)') equals: 1.0.
	self assert: (db valueOf: 'SELECT sqrt(-1)') isNil
]

{ #category : 'tests' }
SQLiteExtensionsTest >> testRtree [
	db execute: 'CREATE VIRTUAL TABLE boxes USING rtree(id, minX, maxX, minY, maxY)'.
	db execute: 'INSERT INTO boxes VALUES (?, ?, ?, ?, ?)' withAll: #( #( 1 0 10 0 10 ) #( 2 5 15 5 15 ) #( 3 20 30 20 30 ) ).
	self
		assert: ((db rowsOf: 'SELECT id FROM boxes WHERE maxX >= 8 AND minX <= 12 AND maxY >= 8 AND minY <= 12 ORDER BY id') collect: [ :row | row first ]) asArray
		equals: #( 1 2 ).
	self assert: (db valueOf: 'SELECT id FROM boxes WHERE minX >= 19') equals: 3.
	self assert: (db valueOf: 'SELECT rtreecheck(''boxes'')') equals: 'ok'
]
