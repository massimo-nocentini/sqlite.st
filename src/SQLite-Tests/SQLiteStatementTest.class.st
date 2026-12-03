"
I test statements and scripts: scripts with comments and non-ASCII text, error positions in characters, parameter names and Dictionary binding, `executeMany:`, `expandedSql`, reuse, the read-only copy of the SQL, the refusal of a second statement in `execute:with:` and of NUL, `execute:withAll:`, `insert:with:`, `prepare:do:`, and the statement cache.
"
Class {
	#name : 'SQLiteStatementTest',
	#superclass : 'SQLiteTestCase',
	#instVars : [
		'db'
	],
	#category : 'SQLite-Tests-Tests',
	#package : 'SQLite-Tests',
	#tag : 'Tests'
}

{ #category : 'running' }
SQLiteStatementTest >> setUp [
	super setUp.
	self requirePlugin.
	db := self memory.
	db execute: 'CREATE TABLE t(id INTEGER PRIMARY KEY, name TEXT)'
]

{ #category : 'tests' }
SQLiteStatementTest >> testDictionaryBinding [
	| statement |
	db execute: 'INSERT INTO t VALUES (:id, @name)' with: {
			(#id -> 1).
			('@name' -> 'one') } asDictionary.
	db execute: 'INSERT INTO t VALUES ($id, ?2)' with: {
			('id' -> 2).
			(2 -> 'two') } asDictionary.
	self assert: ((db rowsOf: 'SELECT name FROM t ORDER BY id') collect: [ :each | each first ]) equals: #( 'one' 'two' ).
	statement := db prepare: 'SELECT :a, @b, $c, ?4, ?'.
	self assert: statement parameterNames equals: #( ':a' '@b' '$c' '?4' nil ).
	self assert: statement parameterCount equals: 5.
	self should: [ statement bind: { (#a -> 1) } asDictionary ] raise: SQLiteArgumentError.
	self should: [ statement bind: #( 1 2 ) ] raise: SQLiteArgumentError.
	self should: [ statement bind: 'abcde' ] raise: SQLiteArgumentError.
	statement release
]

{ #category : 'tests' }
SQLiteStatementTest >> testErrorPositions [
	| sql |
	sql := 'INSERT INTO t(name) VALUES (''' , (String with: (Character value: 955)) , '''); SELECT 1 FROM t WHERE id = = 2'.
	self
		should: [ db execute: sql ]
		raise: SQLiteError
		withExceptionDo: [ :error |
			self assert: error code equals: 1.
			self assert: error sql equals: sql.
			self assert: (sql at: error position) equals: $=.
			self assert: error position equals: (sql lastIndexOf: $=) ].
	"the first statement of the script ran"
	self assert: (db valueOf: 'SELECT count(*) FROM t') equals: 1.
	self
		should: [ db valueOf: 'SELECT nocolumn FROM t' ]
		raise: SQLiteError
		withExceptionDo: [ :error |
			self assert: error messageText equals: 'no such column: nocolumn'.
			self assert: error position equals: 8 ].
	self should: [ db valueOf: 'SELECT "nocol" FROM t' ] raise: SQLiteError
]

{ #category : 'tests' }
SQLiteStatementTest >> testExecuteManyAndInserts [
	| statement id |
	self assert: (db execute: 'INSERT INTO t(name) VALUES (?)' withAll: #( #( 'a' ) #( 'b' ) #( 'c' ) )) equals: 3.
	statement := db prepare: 'INSERT INTO t(name) VALUES (?)'.
	self assert: (statement executeMany: #( #( 'd' ) #( 'e' ) )) equals: 2.
	self assert: (statement executeWith: #( 'f' )) equals: 1.
	statement release.
	self assert: statement isClosed.
	id := db insert: 'INSERT INTO t(name) VALUES (?)' with: #( 'g' ).
	self assert: id equals: 7.
	self assert: (db valueOf: 'SELECT name FROM t WHERE id = ?' with: { id }) equals: 'g'.
	self assert: (db prepare: 'SELECT count(*) FROM t' do: [ :each | each cursor upToEnd first first ]) equals: 7
]

{ #category : 'tests' }
SQLiteStatementTest >> testExpandedSqlAndInfo [
	| statement |
	statement := db prepare: 'SELECT id, name FROM t WHERE id = ? AND name = ?'.
	statement bind: #( 3 'x' ).
	self assert: statement expandedSql equals: 'SELECT id, name FROM t WHERE id = 3 AND name = ''x'''.
	self assert: statement columnNames equals: #( 'id' 'name' ).
	self assert: statement declaredTypes equals: #( 'INTEGER' 'TEXT' ).
	self assert: statement isReadOnly.
	self deny: statement isExplain.
	self assert: (db prepare: 'EXPLAIN SELECT 1') isExplain.
	self deny: (db prepare: 'DELETE FROM t') isReadOnly.
	statement release
]

{ #category : 'tests' }
SQLiteStatementTest >> testNul [
	self
		should: [ db execute: 'SELECT 1;' , (String with: (Character value: 0)) , 'SELECT 2' ]
		raise: SQLiteArgumentError.
	self should: [ db valueOf: 'SELECT 1' , (String with: (Character value: 0)) ] raise: SQLiteArgumentError.
	self should: [ db prepare: (self wide: 'SELECT 1') , (String with: (Character value: 0)) ] raise: SQLiteArgumentError
]

{ #category : 'tests' }
SQLiteStatementTest >> testReuseAndReadOnlySql [
	| sql statement |
	sql := 'SELECT 1' copy.
	statement := db prepare: sql.
	sql at: 8 put: $2.
	self assert: statement sql equals: 'SELECT 1'.
	self assert: statement sql isReadOnlyObject.
	self assert: statement cursor upToEnd first first equals: 1.
	self assert: statement cursor upToEnd first first equals: 1.
	self assert: statement execute equals: 0.
	statement release.
	self should: [ statement cursor ] raise: SQLiteClosed
]

{ #category : 'tests' }
SQLiteStatementTest >> testScripts [
	"A script of statements with comments and non-ASCII text (SQLite ends a -- comment at a line feed only: method sources may end their lines with CR, so the lines are joined with lf here)"

	| changes lf script |
	lf := String with: Character lf.
	script := '-- a comment' , lf , 'INSERT INTO t(name) VALUES (''caf' , (String with: (Character value: 233)) , ''');' , lf
	          , '/* another */ INSERT INTO t(name) VALUES (''' , (String with: (Character value: 955)) , ''');;' , lf
	          , 'UPDATE t SET name = name || ''!'' ;  -- the end' , lf.
	changes := db execute: script.
	self assert: changes equals: 2.
	self assert: ((db rowsOf: 'SELECT name FROM t ORDER BY id') collect: [ :each | each first ]) equals: {
			('caf' , (String with: (Character value: 233)) , '!').
			((String with: (Character value: 955)) , '!') }.
	self assert: (db execute: '') equals: 2.
	self assert: (db execute: '  ;; /* nothing */') equals: 2.
	self assert: (db execute: 'SELECT 1; SELECT 2') equals: 2.
	"a -- comment up to a CR only comments out the rest"
	self assert: (db execute: '-- comment' , (String with: Character cr) , 'DELETE FROM t') equals: 2.
	self assert: (db valueOf: 'SELECT count(*) FROM t') equals: 2
]

{ #category : 'tests' }
SQLiteStatementTest >> testSecondStatementRefused [
	self
		should: [ db execute: 'INSERT INTO t(name) VALUES (''a''); INSERT INTO t(name) VALUES (''b'')' with: #(  ) ]
		raise: SQLiteArgumentError.
	self assert: (db valueOf: 'SELECT count(*) FROM t') equals: 0.
	self should: [ db prepare: 'SELECT 1; SELECT 2' ] raise: SQLiteArgumentError.
	self should: [ db prepare: 'SELECT 1; garbage' ] raise: SQLiteArgumentError.
	self assert: (db valueOf: 'SELECT 1; -- a comment') equals: 1.
	self should: [ db prepare: '  -- nothing' ] raise: SQLiteArgumentError
]

{ #category : 'tests' }
SQLiteStatementTest >> testStatementCache [
	| prepares live |
	db valueOf: 'SELECT count(*) FROM t WHERE id > ?' with: #( 0 ).
	prepares := SQLite statistics at: #prepares.
	1000 timesRepeat: [ db valueOf: 'SELECT count(*) FROM t WHERE id > ?' with: #( 0 ) ].
	self assert: (SQLite statistics at: #prepares) equals: prepares.
	"eviction past the capacity releases"
	db statementCacheSize: 2.
	self assert: db statementCache size <= 2.
	live := db info at: #statements.
	1 to: 5 do: [ :i | db valueOf: 'SELECT ' , i printString ].
	self assert: db statementCache size equals: 2.
	self assert: (db info at: #statements) <= (live + 2).
	"close empties it"
	db close.
	self assert: db statementCache size equals: 0.
	"0 disables it"
	db := self memory.
	db statementCacheSize: 0.
	db valueOf: 'SELECT 1'.
	self assert: db statementCache size equals: 0.
	self assert: (db info at: #statements) equals: 0
]

{ #category : 'tests' }
SQLiteStatementTest >> testCachedStatementForgetsItsOwnLimits [
	| cursor |
	db execute: 'CREATE TABLE s(s TEXT); INSERT INTO s VALUES (''abc'')'.
	cursor := db query: 'SELECT s FROM s'.
	cursor statement textMode: #utf8; timeout: 1.
	cursor close.
	self assert: (db valueOf: 'SELECT s FROM s') equals: 'abc'.
	cursor := db query: 'SELECT s FROM s'.
	self assert: cursor statement limits timeout equals: db timeout.
	cursor close
]

{ #category : 'tests' }
SQLiteStatementTest >> testExecuteManyOnAReleasedStatement [
	| statement |
	statement := db prepare: 'INSERT INTO t(name) VALUES (?)'.
	statement release.
	self should: [ statement executeMany: #( #( 'a' ) #( 'b' ) ) ] raise: SQLiteClosed.
	self assert: (db valueOf: 'SELECT count(*) FROM t') equals: 0
]

{ #category : 'tests' }
SQLiteStatementTest >> testFirstWordsSkipLeadingComments [
	self
		assert: (SQLiteStatement firstWordsOf: '-- a note' , (String with: Character lf) , ' /* another */ insert into t VALUES (1) RETURNING id')
		equals: #( 'INSERT' 'INTO' ).
	self assert: (SQLiteStatement firstWordsOf: '/* unterminated') equals: #(  ).
	self assert: (SQLiteStatement firstWordsOf: '-- only a comment') equals: #(  ).
	self assert: (SQLiteStatement isTransactionControl: '/* c */ BEGIN IMMEDIATE').
	self assert: (db prepare: '-- c' , (String with: Character lf) , 'INSERT INTO t(name) VALUES (1) RETURNING id' do: [ :statement | statement isReturningWrite ])
]

{ #category : 'tests' }
SQLiteStatementTest >> testScriptStatementsHaveTheirOwnText [
	"each statement of a script is classified by its own text, not by the script's first words"

	| file |
	file := self open: 'script.db'.
	file execute: 'CREATE TABLE u(x); INSERT INTO u VALUES (1)'.
	file execute: 'DELETE FROM u; PRAGMA journal_mode=WAL'.
	self assert: (file valueOf: 'PRAGMA journal_mode') equals: 'wal'.
	file execute: 'UPDATE u SET x = 2; PRAGMA journal_mode=DELETE'.
	self assert: (file valueOf: 'PRAGMA journal_mode') equals: 'delete'
]

{ #category : 'tests' }
SQLiteStatementTest >> testStatusMinus9IsReserved [
	"there is no user interrupt: the plugin's status -9 is reserved, an error of the plugin if it ever came"

	self assert: (SQLiteError forStatus: -9) class equals: SQLiteInternalError
]

{ #category : 'tests' }
SQLiteStatementTest >> testTimeoutAndTimeSliceGetters [
	db timeout: 200.
	self assert: db timeout equals: 200.
	db timeout: nil.
	self assert: db timeout equals: nil.
	db timeSlice: 7.
	self assert: db timeSlice equals: 7.
	db timeSlice: nil.
	self assert: db timeSlice equals: nil
]
