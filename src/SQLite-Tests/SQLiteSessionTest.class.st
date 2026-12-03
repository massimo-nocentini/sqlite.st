"
I test sessions and changesets: a changeset and a patchset of inserts, updates and deletes, decoded (`SQLiteChange`, the presence of old and new values); `inverted` undoing a change; `,` combining two; applying to a copy; each conflict type with each policy action and the conflict log; the table filter; a foreign key conflict; an apply cut by a timeout leaving nothing; `trackChangesDuring:`; enabling, indirect changes and the session's counters; the method tables of `SQLiteSession`, `SQLiteChangeset` and `SQLiteConflictPolicy`.
"
Class {
	#name : 'SQLiteSessionTest',
	#superclass : 'SQLiteTestCase',
	#instVars : [
		'db'
	],
	#category : 'SQLite-Tests-Tests',
	#package : 'SQLite-Tests',
	#tag : 'Tests'
}

{ #category : 'helpers' }
SQLiteSessionTest >> copyOfDb [
	"A new memory connection with the contents of db"

	| copy |
	copy := self memory.
	db backupTo: copy.
	^ copy
]

{ #category : 'helpers' }
SQLiteSessionTest >> rowsOf: aConnection [
	^ (aConnection rowsOf: 'SELECT id, name, n FROM t ORDER BY id') collect: [ :each | each values ]
]

{ #category : 'running' }
SQLiteSessionTest >> setUp [
	super setUp.
	self requirePlugin.
	db := self memory.
	db execute: 'CREATE TABLE t(id INTEGER PRIMARY KEY, name TEXT, n INTEGER)'.
	db execute: 'INSERT INTO t VALUES (?, ?, ?)' withAll: #( #( 1 'one' 10 ) #( 2 'two' 20 ) #( 3 'three' 30 ) )
]

{ #category : 'tests' }
SQLiteSessionTest >> testApplyCutByATimeoutLeavesNothing [
	| source target changeset count rolledBack |
	count := self size: 100000.
	source := self memory.
	source execute: 'CREATE TABLE big(id INTEGER PRIMARY KEY, v TEXT)'.
	target := self memory.
	target execute: 'CREATE TABLE big(id INTEGER PRIMARY KEY, v TEXT)'.
	changeset := source trackChangesDuring: [
		             source
			             execute: 'WITH RECURSIVE c(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM c WHERE i < ?) INSERT INTO big SELECT i, printf(''value %d'', i) FROM c'
			             with: { count } ].
	target timeout: (Duration milliSeconds: 1).
	self should: [ target apply: changeset ] raise: SQLiteTimeout.
	target timeout: 10 seconds.
	self assert: (target valueOf: 'SELECT count(*) FROM big') equals: 0.
	self deny: target isInTransaction.
	"inside a transaction: when the cut lands in one of the apply's reads, its own savepoint is rolled back, the transaction stays, and transaction: rolls it back; when it lands in one of its writes, SQLite rolls the whole transaction back, as for any cut write (transactionRolledBack).  Where it lands depends on the time: both happen on WebAssembly (lane 88).  Either way nothing is left"
	target timeout: (Duration milliSeconds: 1).
	self
		should: [
			target transaction: [
				target execute: 'INSERT INTO big VALUES (0, ''before'')'.
				target apply: changeset ] ]
		raise: SQLiteTimeout
		withExceptionDo: [ :error | rolledBack := error transactionRolledBack ].
	self assert: (#( true false ) includes: rolledBack).
	target timeout: 10 seconds.
	self deny: target isInTransaction.
	self assert: (target valueOf: 'SELECT count(*) FROM big') equals: 0.
	self assert: (target apply: changeset) equals: 0.
	self assert: (target valueOf: 'SELECT count(*) FROM big') equals: count
]

{ #category : 'tests' }
SQLiteSessionTest >> testApplyToACopy [
	| copy changeset |
	copy := self copyOfDb.
	changeset := db trackChangesDuring: [
		             db execute: 'INSERT INTO t VALUES (4, ''four'', 40)'.
		             db execute: 'UPDATE t SET n = n + 1 WHERE id = 1'.
		             db execute: 'DELETE FROM t WHERE id = 2' ].
	self assert: (changeset applyTo: copy) equals: 0.
	self assert: (self rowsOf: copy) equals: (self rowsOf: db).
	self assert: (self rowsOf: copy) equals: #( #( 1 'one' 11 ) #( 3 'three' 30 ) #( 4 'four' 40 ) )
]

{ #category : 'tests' }
SQLiteSessionTest >> testChangesetDecoded [
	| session changes |
	session := db newSession.
	session attach: 't'.
	db execute: 'INSERT INTO t VALUES (4, ''four'', 40)'.
	db execute: 'UPDATE t SET n = 21 WHERE id = 2'.
	db execute: 'DELETE FROM t WHERE id = 3'.
	changes := session changeset changes.
	session close.
	self assert: (changes collect: [ :each | each operation ]) asSet equals: #( #insert #update #delete ) asSet.
	self assert: (changes collect: [ :each | each table ]) asSet equals: #( 't' ) asSet.
	(changes detect: [ :each | each operation = #insert ]) in: [ :insert |
		self assert: insert oldValues isNil.
		self assert: insert newValues equals: #( 4 'four' 40 ).
		self deny: insert isIndirect ].
	(changes detect: [ :each | each operation = #update ]) in: [ :update |
		self assert: update columnCount equals: 3.
		self assert: (update hasOldValueAt: 1).
		self deny: (update hasNewValueAt: 1).
		self deny: (update hasOldValueAt: 2).
		self assert: (update hasOldValueAt: 3).
		self assert: (update hasNewValueAt: 3).
		self assert: (update oldValues at: 3) equals: 20.
		self assert: (update newValues at: 3) equals: 21 ].
	(changes detect: [ :each | each operation = #delete ]) in: [ :delete |
		self assert: delete oldValues equals: #( 3 'three' 30 ).
		self assert: delete newValues isNil ]
]

{ #category : 'tests' }
SQLiteSessionTest >> testCombine [
	| first second both copy |
	copy := self copyOfDb.
	first := db trackChangesDuring: [ db execute: 'INSERT INTO t VALUES (4, ''four'', 40)' ].
	second := db trackChangesDuring: [ db execute: 'UPDATE t SET n = 41 WHERE id = 4' ].
	both := first , second.
	self assert: both changes size equals: 1.
	self assert: both changes first newValues equals: #( 4 'four' 41 ).
	both applyTo: copy.
	self assert: (self rowsOf: copy) equals: (self rowsOf: db).
	self should: [ first , 'x' ] raise: SQLiteArgumentError
]

{ #category : 'tests' }
SQLiteSessionTest >> testConflictLog [
	| changeset target policy |
	changeset := db trackChangesDuring: [ db execute: 'UPDATE t SET n = n * 2' ].
	target := self copyOfDb.
	target execute: 'UPDATE t SET name = upper(name)'.
	target execute: 'UPDATE t SET n = 0'.
	policy := SQLiteConflictPolicy default
		          onData: #omit;
		          logSize: 2;
		          yourself.
	self assert: (target apply: changeset policy: policy) equals: 3.
	self assert: policy conflictCount equals: 3.
	self assert: policy log size equals: 2.
	self deny: policy isLogComplete.
	self assert: (policy log collect: [ :each | each type ]) asArray equals: #( #data #data ).
	self assert: (policy log collect: [ :each | each operation ]) asArray equals: #( #update #update ).
	self assert: policy log first table equals: 't'.
	self assert: (target valueOf: 'SELECT sum(n) FROM t') equals: 0
]

{ #category : 'tests' }
SQLiteSessionTest >> testConflictPolicies [
	| changeset target policy |
	target := self copyOfDb.
	changeset := db trackChangesDuring: [
		             db execute: 'INSERT INTO t VALUES (4, ''four'', 40)'.
		             db execute: 'UPDATE t SET n = 21 WHERE id = 2'.
		             db execute: 'DELETE FROM t WHERE id = 3' ].
	"the target differs: 4 is there (CONFLICT), 2 has another n (DATA), 3 is gone (NOTFOUND)"
	target execute: 'INSERT INTO t VALUES (4, ''FOUR'', 0); UPDATE t SET n = 22 WHERE id = 2; DELETE FROM t WHERE id = 3'.
	"abort, the default: nothing is applied"
	self
		should: [ target apply: changeset ]
		raise: SQLiteError
		withExceptionDo: [ :error | self assert: error code equals: 4 ].
	self assert: (self rowsOf: target) equals: #( #( 1 'one' 10 ) #( 2 'two' 22 ) #( 4 'FOUR' 0 ) ).
	"omit everywhere: nothing changes, three conflicts logged"
	policy := SQLiteConflictPolicy default
		          onData: #omit;
		          onNotFound: #omit;
		          onConflict: #omit;
		          yourself.
	self assert: (target apply: changeset policy: policy) equals: 3.
	self assert: (policy log collect: [ :each | each type ]) asSet equals: #( #data #notFound #conflict ) asSet.
	self assert: policy isLogComplete.
	self assert: (self rowsOf: target) equals: #( #( 1 'one' 10 ) #( 2 'two' 22 ) #( 4 'FOUR' 0 ) ).
	"replace data and conflict"
	policy
		onData: #replace;
		onConflict: #replace.
	self assert: (target apply: changeset policy: policy) equals: 3.
	self assert: (self rowsOf: target) equals: #( #( 1 'one' 10 ) #( 2 'two' 21 ) #( 4 'four' 40 ) )
]

{ #category : 'tests' }
SQLiteSessionTest >> testConstraintConflict [
	| source target changeset policy |
	source := self memory.
	source execute: 'CREATE TABLE u(id INTEGER PRIMARY KEY, code TEXT)'.
	target := self memory.
	target execute: 'CREATE TABLE u(id INTEGER PRIMARY KEY, code TEXT UNIQUE)'.
	target execute: 'INSERT INTO u VALUES (1, ''x'')'.
	changeset := source trackChangesDuring: [ source execute: 'INSERT INTO u VALUES (2, ''x''), (3, ''y'')' ].
	self should: [ target apply: changeset ] raise: SQLiteError.
	policy := SQLiteConflictPolicy default
		          onConstraint: #omit;
		          yourself.
	self assert: (target apply: changeset policy: policy) equals: 1.
	self assert: policy log first type equals: #constraint.
	self assert: (target valueOf: 'SELECT group_concat(id) FROM (SELECT id FROM u ORDER BY id)') equals: '1,3'
]

{ #category : 'tests' }
SQLiteSessionTest >> testForeignKeyConflict [
	| source target changeset policy |
	source := self memory.
	source execute: 'CREATE TABLE parent(id INTEGER PRIMARY KEY); CREATE TABLE child(id INTEGER PRIMARY KEY, p INTEGER REFERENCES parent(id))'.
	target := self memory.
	target execute: 'CREATE TABLE parent(id INTEGER PRIMARY KEY); CREATE TABLE child(id INTEGER PRIMARY KEY, p INTEGER REFERENCES parent(id))'.
	target foreignKeys: true.
	changeset := source trackChangesDuring: [ source execute: 'INSERT INTO child VALUES (1, 99)' ].
	self should: [ target apply: changeset ] raise: SQLiteError.
	self assert: (target valueOf: 'SELECT count(*) FROM child') equals: 0.
	policy := SQLiteConflictPolicy default
		          onForeignKey: #omit;
		          yourself.
	self assert: (target apply: changeset policy: policy) equals: 1.
	self assert: policy log first type equals: #foreignKey.
	self assert: policy log first operation isNil.
	self assert: (target valueOf: 'SELECT count(*) FROM child') equals: 1
]

{ #category : 'tests' }
SQLiteSessionTest >> testInverted [
	| before changeset |
	before := self rowsOf: db.
	changeset := db trackChangesDuring: [
		             db execute: 'INSERT INTO t VALUES (4, ''four'', 40)'.
		             db execute: 'UPDATE t SET name = ''TWO'' WHERE id = 2'.
		             db execute: 'DELETE FROM t WHERE id = 1' ].
	self deny: (self rowsOf: db) equals: before.
	db apply: changeset inverted.
	self assert: (self rowsOf: db) equals: before.
	self assert: changeset inverted inverted equals: changeset
]

{ #category : 'tests' }
SQLiteSessionTest >> testPatchset [
	| session patchset changes copy |
	copy := self copyOfDb.
	session := db newSession.
	session attachAll.
	db execute: 'UPDATE t SET n = 0 WHERE id = 1'.
	db execute: 'DELETE FROM t WHERE id = 2'.
	patchset := session patchset.
	self assert: patchset isPatchset.
	self deny: session changeset isPatchset.
	self assert: patchset size < session changeset size.
	session close.
	changes := patchset changes.
	(changes detect: [ :each | each operation = #update ]) in: [ :update |
		self assert: (update hasOldValueAt: 1).
		self deny: (update hasOldValueAt: 3) ].
	self should: [ patchset inverted ] raise: SQLiteError.
	patchset applyTo: copy.
	self assert: (self rowsOf: copy) equals: (self rowsOf: db)
]

{ #category : 'tests' }
SQLiteSessionTest >> testPolicyArguments [
	| policy |
	policy := SQLiteConflictPolicy default.
	self assert: (policy actionAt: #data) equals: #abort.
	self assert: policy policyBytes equals: #[ 0 2 2 2 2 2 ].
	self should: [ policy onNotFound: #replace ] raise: SQLiteArgumentError.
	self should: [ policy onConstraint: #replace ] raise: SQLiteArgumentError.
	self should: [ policy onForeignKey: #replace ] raise: SQLiteArgumentError.
	self should: [ policy onData: #skip ] raise: SQLiteArgumentError.
	self should: [ policy actionAt: #nosuch ] raise: SQLiteArgumentError.
	self should: [ policy logSize: -1 ] raise: SQLiteArgumentError.
	self should: [ policy tables: 't' ] raise: SQLiteArgumentError.
	self should: [ policy ignoreNoop: 1 ] raise: SQLiteArgumentError.
	policy
		onData: #replace;
		onNotFound: #omit;
		onConflict: #replace;
		onConstraint: #omit;
		onForeignKey: #omit;
		noSavepoint: true;
		ignoreNoop: true;
		fkNoAction: true.
	self assert: policy policyBytes equals: #[ 0 1 0 1 0 0 ].
	self assert: policy flagsWord equals: 2r1101.
	policy noSavepoint: false.
	self assert: policy flagsWord equals: 2r1100.
	self should: [ db apply: 'changes' ] raise: SQLiteArgumentError.
	self should: [ db apply: ByteArray new policy: nil ] raise: SQLiteArgumentError.
	self assert: (db apply: ByteArray new) equals: 0
]

{ #category : 'tests' }
SQLiteSessionTest >> testSessionSwitchesAndCounters [
	| session |
	session := db newSession.
	self assert: session isEnabled.
	self deny: session isIndirect.
	self assert: session isEmpty.
	session attach: 't'.
	session enabled: false.
	db execute: 'DELETE FROM t WHERE id = 1'.
	self assert: session isEmpty.
	session enabled: true.
	session indirect: true.
	db execute: 'DELETE FROM t WHERE id = 2'.
	self deny: session isEmpty.
	self assert: session memoryUsed > 0.
	self assert: session changesetSize equals: session changeset size.
	self assert: session changeset changes size equals: 1.
	self assert: session changeset changes first isIndirect.
	self should: [ session enabled: 1 ] raise: SQLiteArgumentError.
	self should: [ session attach: 42 ] raise: SQLiteArgumentError.
	session close.
	session close.
	self assert: session isClosed.
	self should: [ session changeset ] raise: SQLiteClosed.
	self assert: (db newSessionDo: [ :each | each isEmpty ]).
	self should: [ db newSessionOn: 42 ] raise: SQLiteArgumentError
]

{ #category : 'tests' }
SQLiteSessionTest >> testTableFilter [
	| changeset target policy |
	db execute: 'CREATE TABLE other(id INTEGER PRIMARY KEY, v)'.
	target := self copyOfDb.
	changeset := db trackChangesDuring: [
		             db execute: 'INSERT INTO t VALUES (4, ''four'', 40)'.
		             db execute: 'INSERT INTO other VALUES (1, ''x'')' ].
	policy := SQLiteConflictPolicy default
		          tables: #( 'other' );
		          yourself.
	target apply: changeset policy: policy.
	self assert: (target valueOf: 'SELECT count(*) FROM other') equals: 1.
	self assert: (target valueOf: 'SELECT count(*) FROM t') equals: 3
]

{ #category : 'tests' }
SQLiteSessionTest >> testTrackChangesDuring [
	| changeset |
	changeset := db trackChangesDuring: [ :connection | connection execute: 'UPDATE t SET n = 0' ].
	self assert: changeset changes size equals: 3.
	self deny: changeset isEmpty.
	self assert: (db trackChangesDuring: [  ]) isEmpty.
	self assert: (db info at: #sessions) equals: 0.
	self assert: (SQLiteChangeset bytes: changeset bytes copy) equals: changeset.
	self should: [ SQLiteChangeset bytes: 'x' ] raise: SQLiteArgumentError.
	self should: [ (SQLiteChangeset bytes: #[ 84 1 2 3 ]) changes ] raise: SQLiteError
]

{ #category : 'tests' }
SQLiteSessionTest >> testTableFilterEmpty [
	"tables: #() applies no table (nil applies every table)"

	| changeset target |
	target := self copyOfDb.
	changeset := db trackChangesDuring: [ db execute: 'INSERT INTO t VALUES (4, ''four'', 40)' ].
	target apply: changeset policy: (SQLiteConflictPolicy default tables: #(  ); yourself).
	self assert: (target valueOf: 'SELECT count(*) FROM t') equals: 3.
	target apply: changeset policy: (SQLiteConflictPolicy default tables: nil; yourself).
	self assert: (target valueOf: 'SELECT count(*) FROM t') equals: 4
]
