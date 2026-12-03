"
I am a checklist: the behaviours that the 121 tests of Pharo-SQLite3 (`SQLite3-Core-Tests`) check, rewritten for this API from their descriptions (their code is neither copied nor run): multilingual table names, column names and values; tables and columns with spaces; rows by index and by name; column names and declared types; the storage classes; Booleans, dates and big integers; prepared statements bound again; scripts; transactions committed and rolled back; changes and the last rowid; errors (constraints, a missing file, syntax with its position, a closed statement, double-quoted identifiers); an object stored as text; a backup; a database in a temporary file deleted after use; random rows.
"
Class {
	#name : 'SQLiteChecklistTest',
	#superclass : 'SQLiteTestCase',
	#instVars : [
		'db'
	],
	#category : 'SQLite-Tests-Tests',
	#package : 'SQLite-Tests',
	#tag : 'Tests'
}

{ #category : 'running' }
SQLiteChecklistTest >> setUp [
	super setUp.
	self requirePlugin.
	db := self memory
]

{ #category : 'tests' }
SQLiteChecklistTest >> testBackup [
	| copy |
	db execute: 'CREATE TABLE t(x); INSERT INTO t VALUES (1), (2), (3)'.
	copy := self open: 'backup.db'.
	db backupTo: copy.
	self assert: (copy valueOf: 'SELECT sum(x) FROM t') equals: 6
]

{ #category : 'tests' }
SQLiteChecklistTest >> testBooleansDatesAndBigIntegers [
	| row |
	db execute: 'CREATE TABLE t(flag BOOLEAN, day DATE, stamp DATETIME, big INTEGER)'.
	db execute: 'INSERT INTO t VALUES (?, ?, ?, ?)' with: {
			true.
			(Date year: 2024 month: 2 day: 29).
			(DateAndTime year: 2024 month: 2 day: 29 hour: 23 minute: 59 second: 58 offset: Duration zero).
			SmallInteger maxVal + 1 }.
	row := (db rowsOf: 'SELECT flag, day, stamp, big FROM t') first.
	self assert: (row at: 1) equals: 1.
	self assert: (row booleanAt: #flag).
	self assert: (row dateAt: #day) equals: (Date year: 2024 month: 2 day: 29).
	self assert: (row dateAndTimeAt: #stamp) equals: (DateAndTime year: 2024 month: 2 day: 29 hour: 23 minute: 59 second: 58 offset: Duration zero).
	self assert: (row at: #big) equals: SmallInteger maxVal + 1.
	self assert: (db valueOf: 'SELECT typeof(day) FROM t') equals: 'text'
]

{ #category : 'tests' }
SQLiteChecklistTest >> testChangesAndLastRowId [
	db execute: 'CREATE TABLE t(id INTEGER PRIMARY KEY, x)'.
	self assert: (db insert: 'INSERT INTO t(x) VALUES (?)' with: #( 'a' )) equals: 1.
	self assert: (db insert: 'INSERT INTO t(x) VALUES (?)' with: #( 'b' )) equals: 2.
	self assert: (db execute: 'UPDATE t SET x = upper(x)') equals: 2.
	self assert: db changes equals: 2.
	self assert: db lastInsertRowId equals: 2.
	self assert: (db execute: 'DELETE FROM t WHERE id = 1') equals: 1
]

{ #category : 'tests' }
SQLiteChecklistTest >> testColumnNamesAndDeclaredTypes [
	db execute: 'CREATE TABLE t(id INTEGER PRIMARY KEY, name VARCHAR(20), price REAL, picture BLOB)'.
	self assert: (db columnNamesOf: 't') equals: #( 'id' 'name' 'price' 'picture' ).
	db prepare: 'SELECT id, name AS label, price * 2, picture FROM t' do: [ :statement |
		self assert: statement columnNames equals: #( 'id' 'label' 'price * 2' 'picture' ).
		self assert: statement declaredTypes equals: #( 'INTEGER' 'VARCHAR(20)' nil 'BLOB' ) ]
]

{ #category : 'tests' }
SQLiteChecklistTest >> testConstraintErrors [
	db execute: 'CREATE TABLE t(id INTEGER PRIMARY KEY, code TEXT UNIQUE NOT NULL, n INTEGER CHECK (n > 0))'.
	db execute: 'INSERT INTO t VALUES (1, ''a'', 1)'.
	self should: [ db execute: 'INSERT INTO t VALUES (2, ''a'', 1)' ] raise: SQLiteConstraintViolation withExceptionDo: [ :error |
		self assert: error kind equals: #unique ].
	self should: [ db execute: 'INSERT INTO t VALUES (3, NULL, 1)' ] raise: SQLiteConstraintViolation withExceptionDo: [ :error |
		self assert: error kind equals: #notNull ].
	self should: [ db execute: 'INSERT INTO t VALUES (1, ''b'', 1)' ] raise: SQLiteConstraintViolation withExceptionDo: [ :error |
		self assert: error kind equals: #primaryKey ].
	self should: [ db execute: 'INSERT INTO t VALUES (4, ''c'', 0)' ] raise: SQLiteConstraintViolation withExceptionDo: [ :error |
		self assert: error kind equals: #check ].
	self assert: (db valueOf: 'SELECT count(*) FROM t') equals: 1
]

{ #category : 'tests' }
SQLiteChecklistTest >> testDoubleQuotedStringsAreIdentifiers [
	"The plugin compiles SQLite without double-quoted string literals: a double-quoted name is an identifier, and a missing one is an error"

	db execute: 'CREATE TABLE "table"(x); INSERT INTO "table" VALUES (1)'.
	self assert: (db valueOf: 'SELECT x FROM "table"') equals: 1.
	self should: [ db valueOf: 'SELECT "no such column" FROM "table"' ] raise: SQLiteError
]

{ #category : 'tests' }
SQLiteChecklistTest >> testMissingFile [
	self should: [ SQLite open: self directory / 'missing' / 'x.db' ] raise: SQLiteCantOpen.
	self should: [ SQLite open: (self directory / 'nothing.db') options: #( #readOnly ) ] raise: SQLiteCantOpen
]

{ #category : 'tests' }
SQLiteChecklistTest >> testMultilingualNames [
	"Table and column names in Chinese, Japanese and Czech"

	db execute: 'CREATE TABLE 表格 (名前 TEXT, číslo INTEGER)'.
	db execute: 'INSERT INTO 表格 VALUES (?, ?)' with: #( 'テスト' 1 ).
	self assert: (db tableNames includes: '表格').
	self assert: (db columnNamesOf: '表格') equals: #( '名前' 'číslo' ).
	self assert: ((db rowsOf: 'SELECT * FROM 表格') first at: '名前') equals: 'テスト'.
	self assert: ((db rowsOf: 'SELECT * FROM 表格') first at: #'číslo') equals: 1
]

{ #category : 'tests' }
SQLiteChecklistTest >> testMultilingualValues [
	| values |
	values := #( '中文字符' '日本語のテキスト' 'Příliš žluťoučký kůň' 'Grüße' 'ascii' '😀 emoji' ).
	db execute: 'CREATE TABLE t(id INTEGER PRIMARY KEY, s TEXT)'.
	db execute: 'INSERT INTO t(s) VALUES (?)' withAll: (values collect: [ :each | { each } ]).
	self assert: ((db rowsOf: 'SELECT s FROM t ORDER BY id') collect: [ :row | row first ]) asArray equals: values.
	self assert: (db valueOf: 'SELECT length(s) FROM t WHERE id = 3') equals: 20.
	self assert: (db valueOf: 'SELECT id FROM t WHERE s = ?' with: #( '日本語のテキスト' )) equals: 2
]

{ #category : 'tests' }
SQLiteChecklistTest >> testNullsAndStorageClasses [
	| row |
	db execute: 'CREATE TABLE t(a, b, c, d, e)'.
	db execute: 'INSERT INTO t VALUES (?, ?, ?, ?, ?)' with: { nil. 42. 3.5. 'text'. #[ 1 2 ] }.
	row := (db rowsOf: 'SELECT a, b, c, d, e, typeof(a), typeof(b), typeof(c), typeof(d), typeof(e) FROM t') first.
	self assert: (row isNullAt: 1).
	self assert: (row values first: 5) equals: { nil. 42. 3.5. 'text'. #[ 1 2 ] }.
	self assert: (row values last: 5) equals: #( 'null' 'integer' 'real' 'text' 'blob' )
]

{ #category : 'tests' }
SQLiteChecklistTest >> testObjectStoredAsText [
	"An object kept in a column as its STON text (Pharo-SQLite3 used Fuel and a BLOB)"

	| object |
	object := Dictionary new
		          at: #name put: 'Ada';
		          at: #numbers put: #( 1 2 3 );
		          yourself.
	db execute: 'CREATE TABLE objects(id INTEGER PRIMARY KEY, ston TEXT)'.
	db execute: 'INSERT INTO objects(ston) VALUES (?)' with: { STON toString: object }.
	self assert: (STON fromString: (db valueOf: 'SELECT ston FROM objects')) equals: object
]

{ #category : 'tests' }
SQLiteChecklistTest >> testPreparedStatementBoundAgain [
	db execute: 'CREATE TABLE t(x)'.
	db prepare: 'INSERT INTO t VALUES (?)' do: [ :statement |
		1 to: 10 do: [ :i | statement executeWith: { i } ] ].
	db prepare: 'SELECT x FROM t WHERE x > ? ORDER BY x' do: [ :statement |
		self assert: ((statement cursorWith: #( 7 )) upToEnd collect: [ :row | row first ]) asArray equals: #( 8 9 10 ).
		self assert: ((statement cursorWith: #( 8 )) upToEnd collect: [ :row | row first ]) asArray equals: #( 9 10 ) ]
]

{ #category : 'tests' }
SQLiteChecklistTest >> testRandomRows [
	| random numbers |
	random := self random.
	numbers := (1 to: 500) collect: [ :i | (random nextInteger: 1000000) - 500000 ].
	db execute: 'CREATE TABLE t(n INTEGER)'.
	db execute: 'INSERT INTO t VALUES (?)' withAll: (numbers collect: [ :each | { each } ]).
	self assert: (db valueOf: 'SELECT sum(n) FROM t') equals: (numbers inject: 0 into: [ :a :b | a + b ]).
	self assert: (db valueOf: 'SELECT max(n) FROM t') equals: (numbers inject: numbers first into: [ :a :b | a max: b ])
]

{ #category : 'tests' }
SQLiteChecklistTest >> testRowsByIndexAndName [
	| row |
	db execute: 'CREATE TABLE t(first_name TEXT, Age INTEGER)'.
	db execute: 'INSERT INTO t VALUES (''Ada'', 36)'.
	row := (db rowsOf: 'SELECT first_name, Age FROM t') first.
	self assert: (row at: 1) equals: 'Ada'.
	self assert: (row at: 'first_name') equals: 'Ada'.
	self assert: (row at: #age) equals: 36.
	self assert: row size equals: 2.
	self assert: (row at: 'nosuch' ifAbsent: [ #none ]) equals: #none.
	self assert: row asDictionary keys asArray equals: #( 'first_name' 'Age' ).
	self assert: row asDictionary values asArray equals: #( 'Ada' 36 )
]

{ #category : 'tests' }
SQLiteChecklistTest >> testScript [
	db execute: 'CREATE TABLE a(x); CREATE TABLE b(y);
		INSERT INTO a VALUES (1); INSERT INTO b VALUES (2); /* a comment */ INSERT INTO b VALUES (3);'.
	self assert: (db valueOf: 'SELECT (SELECT sum(x) FROM a) + (SELECT sum(y) FROM b)') equals: 6
]

{ #category : 'tests' }
SQLiteChecklistTest >> testSyntaxErrorAndClosedStatement [
	| statement |
	self should: [ db execute: 'SELECT 1 FROMM t' ] raise: SQLiteError withExceptionDo: [ :error |
		self assert: error code equals: 1.
		self assert: (error messageText includesSubstring: 'near "t"').
		self assert: error position equals: 16 ].
	statement := db prepare: 'SELECT 1'.
	statement release.
	self should: [ statement execute ] raise: SQLiteClosed
]

{ #category : 'tests' }
SQLiteChecklistTest >> testTablesAndColumnsWithSpaces [
	db execute: 'CREATE TABLE "my table" ("first column" TEXT, "second column" INTEGER)'.
	db execute: 'INSERT INTO "my table" VALUES (?, ?)' with: #( 'x' 1 ).
	self assert: (db tableNames includes: 'my table').
	self assert: ((db rowsOf: 'SELECT * FROM "my table"') first at: 'second column') equals: 1.
	self assert: (db columnNamesOf: 'my table') equals: #( 'first column' 'second column' )
]

{ #category : 'tests' }
SQLiteChecklistTest >> testTemporaryFileDeletedAfterUse [
	| file |
	file := self directory / 'temporary.db'.
	SQLite open: file do: [ :connection | connection execute: 'CREATE TABLE t(x); INSERT INTO t VALUES (1)' ].
	self assert: file exists.
	SQLite open: file do: [ :connection | self assert: (connection valueOf: 'SELECT x FROM t') equals: 1 ].
	file delete.
	self deny: file exists
]

{ #category : 'tests' }
SQLiteChecklistTest >> testTransactions [
	db execute: 'CREATE TABLE t(x)'.
	db transaction: [
		db execute: 'INSERT INTO t VALUES (1)'.
		self assert: db isInTransaction ].
	self deny: db isInTransaction.
	self should: [
		db transaction: [
			db execute: 'INSERT INTO t VALUES (2)'.
			db execute: 'INSERT INTO nosuch VALUES (3)' ] ] raise: SQLiteError.
	self assert: (db valueOf: 'SELECT group_concat(x) FROM t') equals: '1'.
	db execute: 'BEGIN'.
	db execute: 'INSERT INTO t VALUES (4)'.
	db execute: 'ROLLBACK'.
	self assert: (db valueOf: 'SELECT count(*) FROM t') equals: 1
]

{ #category : 'tests' }
SQLiteChecklistTest >> testVersion [
	self assert: (db valueOf: 'SELECT sqlite_version()') equals: SQLite version.
	self assert: SQLite version equals: '3.54.1'
]
