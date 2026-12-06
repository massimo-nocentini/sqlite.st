"
I test the image's blocks inside SQLite (the group `Callbacks`): functions, aggregates and window functions, collations, the authorizer and the progress block, run by the plugin through the callback kit.

- values of every kind both ways, variadic functions, the checks of arities, names and flags;
- errors: a block's error reaches the caller as it is (its handler runs while the operation is still pending), a Warning resumed returns into the block, bad answers, and afterwards the statement and the connection work on;
- `SQLITE_DIRECTONLY` (a view cannot call a function that is not #innocuous), #deterministic in an index;
- aggregates with batch ends and time slices (GROUP BY over an index in group order, `rowsPerBatch` 7, a slice of 1 ms), a window frame whose accumulator spans batches of 7 rows, accumulators dropped at the end and at a reset;
- collations, and a collation that fails: the error reaches the caller, a second statement of the connection runs on, a write is rolled back;
- the authorizer `#deny` and `#ignore`, the progress block (false: `SQLiteInterrupted`); neither may use its connection;
- nesting: a function that queries its own connection (with an aggregate inside), the timeout that excludes the image's time, a recursion of nested statements up to the kit's 64 live operations (`CallbackKitTooDeep` beyond);
- processes: two processes on one connection (the second gets `SQLiteBusy` `#inUse`), the caller terminated inside a block, the quit with an operation held as by a debugger (`closeAtQuit`: the WAL is checkpointed);
- `reopen` registers the blocks again; `close` and `release` from a block are refused.

Where the plugin cannot call back (WebAssembly) only `testUnavailable` runs: every registration signals `CallbackKitUnavailable`, and the connection works as without the group. Every test ends with no live operation in the plugin.
"
Class {
	#name : 'SQLiteCallbackTest',
	#superclass : 'SQLiteTestCase',
	#instVars : [
		'db'
	],
	#category : 'SQLite-Callbacks-Tests',
	#package : 'SQLite-Callbacks-Tests'
}

{ #category : 'helpers' }
SQLiteCallbackTest >> assertNoLiveOperation [

	self assert: (CallbackKit liveOperationsFor: SQLitePrimitives) equals: 0
]

{ #category : 'helpers' }
SQLiteCallbackTest >> column: aSql [
	"The first column of the rows of aSql, as an Array"

	^ (db rowsOf: aSql) collect: [ :row | row at: 1 ]
]

{ #category : 'helpers' }
SQLiteCallbackTest >> isKitAvailable [

	^ CallbackKit isAvailableFor: SQLitePrimitives
]

{ #category : 'helpers' }
SQLiteCallbackTest >> live [

	^ CallbackKit liveOperationsFor: SQLitePrimitives
]

{ #category : 'helpers' }
SQLiteCallbackTest >> values: aSql [
	"The rows of aSql as Arrays"

	^ (db rowsOf: aSql) collect: [ :row | row values asArray ]
]

{ #category : 'running' }
SQLiteCallbackTest >> setUp [

	super setUp.
	self requirePlugin.
	(self selector = #testUnavailable) = self isKitAvailable ifTrue: [
		self skip: (self isKitAvailable
				 ifTrue: [ 'the SQLitePlugin can call back on this VM' ]
				 ifFalse: [ 'the SQLitePlugin cannot call back on this VM' ]) ].
	db := self memory.
	db execute: 'CREATE TABLE t(x INTEGER, s TEXT); INSERT INTO t VALUES (1, ''a''), (2, ''b''), (3, ''c'')'
]

{ #category : 'running' }
SQLiteCallbackTest >> tearDown [

	self isKitAvailable ifTrue: [ self assertNoLiveOperation ].
	super tearDown
]

{ #category : 'tests' }
SQLiteCallbackTest >> testAccumulatorsDroppedAtAReset [
	"A window's accumulator lives across result rows, so across batches (one row a batch here): a reset (the cursor closed early) drops it, the end of an execution too"

	db createAggregate: 'wsum' arguments: 1 init: 0 step: [ :sum :x | sum + x ] inverse: [ :sum :x | sum - x ] value: [ :sum | sum ] final: [ :sum | sum ].
	db execute: 'CREATE TABLE g(x INTEGER)'.
	db execute: 'INSERT INTO g WITH RECURSIVE c(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM c WHERE i < 100) SELECT i FROM c'.
	db currentLimits rowsPerBatch: 1.
	db prepare: 'SELECT x, wsum(x) OVER (ORDER BY x ROWS BETWEEN 1 PRECEDING AND CURRENT ROW) FROM g ORDER BY x' do: [ :statement |
		| cursor |
		cursor := statement cursor.
		self assert: cursor next values asArray equals: #( 1 1 ).
		self assert: cursor next values asArray equals: #( 2 3 ).
		self assert: cursor next values asArray equals: #( 3 5 ).
		self assert: (statement instVarNamed: 'accumulators') size equals: 1.
		cursor close.
		self assert: (statement instVarNamed: 'accumulators') isNil.
		self assert: (statement cursor upToEnd collect: [ :row | row at: 2 ]) equals: ((1 to: 100) collect: [ :x | x * 2 - 1 ]) asArray.
		self assert: (statement instVarNamed: 'accumulators') isNil ]
]

{ #category : 'tests' }
SQLiteCallbackTest >> testAggregate [

	db createAggregate: 'mysum' arguments: 1 init: 0 step: [ :sum :x | sum + x ] final: [ :sum | sum ].
	db
		createAggregate: 'gather'
		arguments: 2
		init: [ OrderedCollection new ]
		step: [ :all :x :s |
			all add: s -> x.
			all ]
		final: [ :all | (all collect: [ :each | each key , each value printString ]) asArray inject: '' into: [ :text :each | text , each ] ].
	db execute: 'CREATE TABLE g(k INTEGER, x INTEGER)'.
	db execute: 'INSERT INTO g WITH RECURSIVE c(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM c WHERE i < 3000) SELECT i % 7, i FROM c'.
	self assert: (self values: 'SELECT k, mysum(x) FROM g GROUP BY k ORDER BY k') equals: (self values: 'SELECT k, sum(x) FROM g GROUP BY k ORDER BY k').
	self assert: (db valueOf: 'SELECT mysum(x) FROM g WHERE x < 0') equals: 0.
	self assert: (db valueOf: 'SELECT gather(x, s) FROM (SELECT x, s FROM t ORDER BY x)') equals: 'a1b2c3'.
	self assert: (db valueOf: 'SELECT gather(x, s) FROM t WHERE x < 0') equals: ''
]

{ #category : 'tests' }
SQLiteCallbackTest >> testAggregateFinalNotAskedAfterAnAbnormalEnd [
	"An aggregate's final: block is not asked when its statement ends abnormally: a timeout, the progress block's false, a bad UTF-8 row in #strict mode (the fetch resets the statement with a window's group open); its error cannot replace the real one (agy u6 A3). A runtime SQL error inside the step is SQLite's own halt: there final: runs (documented in createAggregate:...), and the SQL error is signalled when final: does not fail"

	| finals error st |
	finals := OrderedCollection new.
	db execute: 'CREATE TABLE n(x INTEGER); INSERT INTO n WITH RECURSIVE c(x) AS (SELECT 1 UNION ALL SELECT x + 1 FROM c WHERE x < 300000) SELECT x FROM c'.
	db
		createAggregate: 'mysum'
		arguments: 1
		init: 0
		step: [ :acc :x | acc + x ]
		final: [ :acc |
			finals add: acc.
			Error signal: 'raised in final:' ].
	"a timeout (of SQLite's time)"
	db timeout: 30 milliSeconds.
	error := [ db valueOf: 'SELECT mysum(a.x) FROM n a, (SELECT 1 UNION ALL SELECT 2 UNION ALL SELECT 3) b' ] on: Error do: [ :e | e ].
	self assert: error class equals: SQLiteTimeout.
	db timeout: nil.
	"the progress block's false"
	db progressEvery: 1 do: [ false ].
	error := [ db valueOf: 'SELECT mysum(x) FROM n' ] on: Error do: [ :e | e ].
	self assert: error class equals: SQLiteInterrupted.
	db progressEvery: 1 do: nil.
	self assert: finals isEmpty.
	"a bad UTF-8 row in #strict mode, a window's group open"
	db
		createAggregate: 'wsum'
		arguments: 1
		init: 0
		step: [ :acc :x | acc + x ]
		inverse: [ :acc :x | acc - x ]
		value: [ :acc | acc ]
		final: [ :acc |
			finals add: acc.
			Error signal: 'raised in final:' ].
	db execute: 'CREATE TABLE u8(x INTEGER, s TEXT); INSERT INTO u8 VALUES (1, ''a''), (2, CAST(x''FF'' AS TEXT)), (3, ''c''), (4, ''d'')'.
	st := db prepare: 'SELECT x, s, wsum(x) OVER (ORDER BY x ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) FROM u8'.
	st textMode: #strict.
	error := [ st cursor upToEnd ] on: Error do: [ :e | e ].
	self assert: error class equals: SQLiteTextError.
	self assert: finals isEmpty.
	"a runtime SQL error: SQLite's halt runs final:, here answering, and the SQL error is signalled"
	db
		createAggregate: 'mysum'
		arguments: 1
		init: 0
		step: [ :acc :x | acc + x ]
		final: [ :acc |
			finals add: acc.
			acc ].
	error := [ db valueOf: 'SELECT mysum(CASE WHEN x = 500 THEN abs(-9223372036854775807 - 1) ELSE x END) FROM n' ] on: Error do: [ :e | e ].
	self assert: (error isKindOf: SQLiteError).
	self assert: (error messageText includesSubstring: 'overflow').
	self assert: (db valueOf: 'SELECT mysum(x) FROM n WHERE x <= 10') equals: 55.
	self assertNoLiveOperation
]

{ #category : 'tests' }
SQLiteCallbackTest >> testAggregateFinalRestartedAndAValueInit [
	"The Restart of the request in the debugger while an aggregate's final: runs evaluates final: again with the same accumulator (it goes once final: answered); init: an Association is a value, not a block to evaluate (agy u6 A14: 0 instead of 6, and the Association's value)"

	| n finals ctx sem done process result |
	n := 0.
	finals := OrderedCollection new.
	sem := Semaphore new.
	done := Semaphore new.
	db
		createAggregate: 'mysum'
		arguments: 1
		init: 0
		step: [ :acc :x | acc + x ]
		final: [ :acc |
			n := n + 1.
			finals add: acc.
			n = 1 ifTrue: [
				ctx := thisContext findContextSuchThat: [ :c | c selector == #answerPendingRequest ].
				sem signal.
				Processor activeProcess suspend ].
			acc ].
	process := [
	           result := db valueOf: 'SELECT mysum(x) FROM t'.
	           done signal ] fork.
	self wait: sem.
	self assert: (process popTo: ctx) identicalTo: ctx.
	process restartTop.
	process resume.
	self wait: done.
	self assert: result equals: 6.
	self assert: finals asArray equals: #( 6 6 ).
	db createAggregate: 'firstpair' arguments: 1 init: #a -> 1 step: [ :acc :x | acc ] final: [ :acc | acc printString ].
	self assert: (db valueOf: 'SELECT firstpair(x) FROM t') equals: (#a -> 1) printString
]

{ #category : 'tests' }
SQLiteCallbackTest >> testAggregateAcrossBatchEndsAndSlices [
	"GROUP BY over an index in group order, 7 rows a batch and slices of 1 ms that the step's delays end: the results are sum()'s. (SQLite runs every step of a group inside the one sqlite3_step that answers the group before it, so a batch, which ends between two rows, never cuts a group: a window's accumulator does span batches, testWindowFunction)"

	| sliced want got plan |
	db execute: 'CREATE TABLE g(k INTEGER, x INTEGER); CREATE INDEX gk ON g(k)'.
	db execute: 'INSERT INTO g WITH RECURSIVE c(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM c WHERE i < 1500) SELECT i % 30, i FROM c'.
	plan := (db rowsOf: 'EXPLAIN QUERY PLAN SELECT k, sum(x) FROM g GROUP BY k') collect: [ :row | row at: 4 ].
	self assert: (plan anySatisfy: [ :each | each includesSubstring: 'gk' ]) description: 'GROUP BY k runs over the index'.
	db
		createAggregate: 'mysum'
		arguments: 1
		init: 0
		step: [ :sum :x |
			x \\ 97 = 0 ifTrue: [ (Delay forMilliseconds: 2) wait ].
			sum + x ]
		final: [ :sum | sum ].
	want := self values: 'SELECT k, sum(x) FROM g GROUP BY k'.
	db currentLimits
		rowsPerBatch: 7;
		timeSlice: 1.
	sliced := SQLite statistics at: #slicedBatches.
	got := self values: 'SELECT k, mysum(x) FROM g GROUP BY k'.
	self assert: got equals: want.
	self assert: got size equals: 30.
	self assert: (SQLite statistics at: #slicedBatches) > sliced description: 'some batches ended on the time slice'
]

{ #category : 'tests' }
SQLiteCallbackTest >> testArgumentsChecked [

	self should: [ db createFunction: 'f' arguments: 2 do: [ :x | x ] ] raise: SQLiteArgumentError.
	self should: [ db createFunction: 'f' arguments: 1001 do: [ :x | x ] ] raise: SQLiteArgumentError.
	self should: [ db createFunction: 'f' arguments: 1 flags: #( #pure ) do: [ :x | x ] ] raise: SQLiteArgumentError.
	self should: [ db createFunction: '' arguments: 1 do: [ :x | x ] ] raise: SQLiteArgumentError.
	self should: [ db createFunction: 'instr' arguments: 2 do: [ :a :b | 0 ] ] raise: SQLiteArgumentError.
	self should: [ db createFunction: 'replace' arguments: 3 do: [ :a :b :c | a ] ] raise: SQLiteArgumentError.
	self should: [ db createAggregate: 'a' arguments: 1 init: 0 step: [ :x | x ] final: [ :s | s ] ] raise: SQLiteArgumentError.
	self should: [ db createAggregate: 'a' arguments: 1 init: 0 step: [ :s :x | s ] inverse: [ :s :x | s ] value: nil final: [ :s | s ] ] raise: SQLiteArgumentError.
	self should: [ db createCollation: 'c' do: [ :a | 0 ] ] raise: SQLiteArgumentError.
	self should: [ db progressEvery: 0 do: [ true ] ] raise: SQLiteArgumentError.
	self assert: db callbacks isNil.
	"instr of 3 arguments is not the plugin's"
	db createFunction: 'instr' arguments: 3 do: [ :a :b :c | c ].
	self assert: (db valueOf: 'SELECT instr(''abc'', ''b''), instr(1, 2, 3)') equals: 2.
	self assert: ((db rowsOf: 'SELECT instr(1, 2, 3)') first at: 1) equals: 3
]

{ #category : 'tests' }
SQLiteCallbackTest >> testAuthorizer [

	| seen |
	db execute: 'CREATE TABLE au(plain, secret); INSERT INTO au VALUES (1, 2)'.
	seen := Set new.
	db authorizer: [ :action :table :column |
		seen add: action.
		(action = #read and: [ column = 'secret' ])
			ifTrue: [ #deny ]
			ifFalse: [ #ok ] ].
	self should: [ db valueOf: 'SELECT secret FROM au' ] raise: SQLiteAuth.
	self assert: (db valueOf: 'SELECT plain FROM au') equals: 1.
	self assert: (seen includesAll: #( #select #read )).
	db authorizer: [ :action :table :column :database :trigger |
		(action = #read and: [ column = 'secret' ])
			ifTrue: [ #ignore ]
			ifFalse: [ #ok ] ].
	self assert: (db valueOf: 'SELECT secret FROM au') isNil.
	self assert: (db valueOf: 'SELECT plain FROM au') equals: 1.
	db authorizer: [ :action | action = #insert ifTrue: [ #deny ] ifFalse: [ #ok ] ].
	self should: [ db execute: 'INSERT INTO au VALUES (3, 4)' ] raise: SQLiteAuth.
	db authorizer: [ :action | 42 ].
	self should: [ db valueOf: 'SELECT 1' ] raise: SQLiteAuth.
	db authorizer: nil.
	self assert: db callbacks isNil.
	self assert: (db valueOf: 'SELECT secret FROM au') equals: 2
]

{ #category : 'tests' }
SQLiteCallbackTest >> testAuthorizerAndProgressCannotUseTheirConnection [

	| inside |
	db authorizer: [ :action |
		inside ifNil: [ inside := [ db valueOf: 'SELECT 1' ] on: SQLiteError do: [ :e | e class ] ].
		#ok ].
	self assert: (db valueOf: 'SELECT x FROM t WHERE x = 2') equals: 2.
	self assert: inside equals: SQLiteMisuse.
	db authorizer: nil.
	inside := nil.
	db progressEvery: 1 do: [
		inside ifNil: [ inside := [ db valueOf: 'SELECT 1' ] on: SQLiteError do: [ :e | e class ] ].
		true ].
	db valueOf: 'WITH RECURSIVE c(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM c WHERE i < 3000000) SELECT count(*) FROM c'.
	self assert: inside equals: SQLiteMisuse
]

{ #category : 'tests' }
SQLiteCallbackTest >> testBlobSessionAndBackupMatrixInBothRestrictedBlocks [
	"Every use of the connection by a blob, a session or a backup, inside an authorizer and inside a progress block of that connection: SQLiteMisuse, and nothing changed (agy w4 A5, N1's matrix: the session's enabled: and indirect:, the backup's finish, and each use inside an authorizer were untested)"

	| blob session other backup sql uses check |
	db execute: 'CREATE TABLE b(v BLOB); INSERT INTO b VALUES (x''01020304''); CREATE TABLE u(k PRIMARY KEY, v)'.
	db execute: 'CREATE TABLE big(x); INSERT INTO big WITH RECURSIVE c(x) AS (SELECT 1 UNION ALL SELECT x + 1 FROM c WHERE x < 20000) SELECT x FROM c'.
	blob := db blobOn: 'b' column: 'v' row: 1 writable: true.
	session := db newSession.
	session attach: 'u'.
	db execute: 'INSERT INTO u VALUES (1, 10)'.
	other := self memory.
	backup := db newBackupTo: other.
	sql := 'SELECT sum(a.x) FROM big a, (SELECT 1 UNION ALL SELECT 2) b'.
	uses := {
		        (#write -> [ blob write: #[ 9 9 ] at: 0 ]).
		        (#read -> [ blob readFrom: 0 count: 4 ]).
		        (#reopen -> [ blob reopenAt: 1 ]).
		        (#attach -> [ session attach: 'b' ]).
		        (#changeset -> [ session changeset ]).
		        (#enabled -> [ session enabled: false ]).
		        (#indirect -> [ session indirect: true ]).
		        (#backupStep -> [ backup step: 5 ]).
		        (#backupFinish -> [ backup finish ]) }.
	check := [ :install :remove |
	         | results |
	         results := Dictionary new.
	         install value: [
		         results isEmpty ifTrue: [
			         uses do: [ :each |
				         results at: each key put: ([
					          each value value.
					          nil ]
						          on: Error
						          do: [ :e | e class ]) ] ] ].
	         self assert: (db valueOf: sql) equals: 400020000.
	         remove value.
	         self assert: results size equals: uses size.
	         results keysAndValuesDo: [ :what :error | self assert: error == SQLiteMisuse description: what , ' answered ' , error printString ] ].
	check
		value: [ :action | db progressEvery: 1 do: [ action value. true ] ]
		value: [ db progressEvery: 1 do: nil ].
	check
		value: [ :action | db authorizer: [ :code | action value. #ok ] ]
		value: [ db authorizer: nil ].
	"nothing changed"
	self assert: (blob readFrom: 0 count: 4) equals: #[ 1 2 3 4 ].
	blob close.
	self assert: session isEnabled.
	self assert: session changeset bytes size > 0.
	[ backup step: 1024 ] whileFalse.
	backup finish.
	self assert: (other valueOf: 'SELECT count(*) FROM big') equals: 20000.
	session close.
	other close
]

{ #category : 'tests' }
SQLiteCallbackTest >> testBlobSessionAndBackupCannotUseTheirConnection [
	"SQLite's rule for an authorizer and a progress block (they must not use their connection) holds for blobs, sessions and backups too: a blob's write, read and reopen, a session's attach and changeset, and a backup's step on its source signal SQLiteMisuse inside such a block and change nothing (agy u6 N1)"

	| blob session other backup results sql |
	db execute: 'CREATE TABLE b(v BLOB); INSERT INTO b VALUES (x''01020304''); CREATE TABLE u(k PRIMARY KEY, v)'.
	db execute: 'CREATE TABLE big(x); INSERT INTO big WITH RECURSIVE c(x) AS (SELECT 1 UNION ALL SELECT x + 1 FROM c WHERE x < 20000) SELECT x FROM c'.
	blob := db blobOn: 'b' column: 'v' row: 1 writable: true.
	session := db newSession.
	session attach: 'u'.
	db execute: 'INSERT INTO u VALUES (1, 10)'.
	other := self memory.
	backup := db newBackupTo: other.
	sql := 'SELECT sum(a.x) FROM big a, (SELECT 1 UNION ALL SELECT 2) b'.
	results := Dictionary new.
	db progressEvery: 1 do: [
		results isEmpty ifTrue: [
			{
				(#write -> [ blob write: #[ 9 9 ] at: 0 ]).
				(#read -> [ blob readFrom: 0 count: 4 ]).
				(#reopen -> [ blob reopenAt: 1 ]).
				(#attach -> [ session attach: 'b' ]).
				(#changeset -> [ session changeset ]).
				(#backupStep -> [ backup step: 5 ]) } do: [ :each |
				results at: each key put: ([
					 each value value.
					 nil ]
						 on: Error
						 do: [ :e | e class ]) ] ].
		true ].
	self assert: (db valueOf: sql) equals: 400020000.
	results keysAndValuesDo: [ :what :error | self assert: error == SQLiteMisuse description: what , ' answered ' , error printString ].
	self assert: results size equals: 6.
	db progressEvery: 1 do: nil.
	results := Dictionary new.
	db authorizer: [ :action |
		results isEmpty ifTrue: [
			results at: #write put: ([
				 blob write: #[ 7 7 ] at: 2.
				 nil ]
					 on: Error
					 do: [ :e | e class ]) ].
		#ok ].
	self assert: (db valueOf: 'SELECT count(*) FROM big') equals: 20000.
	self assert: (results at: #write) equals: SQLiteMisuse.
	db authorizer: nil.
	self assert: (blob readFrom: 0 count: 4) equals: #[ 1 2 3 4 ].
	blob close.
	self assert: session changeset size > 0.
	session close.
	backup step: 1024.
	self assert: backup isDone.
	backup finish.
	self assert: (db valueOf: 'PRAGMA integrity_check') equals: 'ok'.
	other close
]

{ #category : 'tests' }
SQLiteCallbackTest >> testAuthorizerErrorInTheRestLeaksNoStatement [
	"An authorizer that fails while newStatement: prepares the rest of SQL holding two statements (to refuse the second): the error reaches the caller, and the first statement, already prepared, is released in the plugin, not left there until the connection closes (agy u6 A5)"

	| armed live error |
	db execute: 'CREATE TABLE t2(y)'.
	armed := false.
	db authorizer: [ :action :table |
		(armed and: [ table = 't2' ]) ifTrue: [ 1 / 0 ].
		#ok ].
	3 timesRepeat: [ Smalltalk garbageCollect ].
	live := SQLite statistics at: #liveStatements.
	armed := true.
	error := [ db prepare: 'SELECT x FROM t; SELECT y FROM t2' ] on: ZeroDivide do: [ :e | e ].
	armed := false.
	self assert: error class equals: ZeroDivide.
	3 timesRepeat: [ Smalltalk garbageCollect ].
	self assert: (SQLite statistics at: #liveStatements) equals: live.
	self should: [ db prepare: 'SELECT x FROM t; SELECT y FROM t2' ] raise: SQLiteArgumentError.
	self assert: (SQLite statistics at: #liveStatements) equals: live
]

{ #category : 'tests' }
SQLiteCallbackTest >> testBackend [

	| info |
	self assert: (CallbackKit backendFor: SQLitePrimitives) equals: #coroutine.
	info := CallbackKit infoFor: SQLitePrimitives.
	self assert: (info at: #backend) equals: #coroutine.
	self assert: (info at: #maxLive) equals: 64.
	self assert: ((info at: #stacks) collect: [ :each | each key ]) asSet equals: #( 'SQLite step' 'SQLite prepare' ) asSet.
	self assert: ((info at: #stacks) allSatisfy: [ :each | each value = 4194304 ]).
	"a connection without blocks runs without the kit"
	self assert: db callbacks isNil
]

{ #category : 'tests' }
SQLiteCallbackTest >> testBadAnswers [

	db createFunction: 'bad' arguments: 1 do: [ :i | { Object new. 2 raisedTo: 70. Float nan. 'ok' } at: i ].
	self should: [ db valueOf: 'SELECT bad(1)' ] raise: SQLiteArgumentError.
	self should: [ db valueOf: 'SELECT bad(2)' ] raise: CallbackKitBadAnswer.
	self should: [ db valueOf: 'SELECT bad(3)' ] raise: SQLiteArgumentError.
	self assertNoLiveOperation.
	self assert: (db valueOf: 'SELECT bad(4)') equals: 'ok'.
	db createCollation: 'boolean' do: [ :a :b | a < b ].
	self should: [ db rowsOf: 'SELECT s FROM t ORDER BY s COLLATE boolean' ] raise: CallbackKitBadAnswer.
	self assertNoLiveOperation.
	self assert: (self column: 'SELECT s FROM t ORDER BY s') equals: #( 'a' 'b' 'c' )
]

{ #category : 'tests' }
SQLiteCallbackTest >> testBadAnswerResumed [
	"A CallbackKitBadAnswer resumed (as the debugger's Proceed does): the batch's operation was closed before the signal, so CallbackKitAborted follows and says why (not a MessageNotUnderstood of the statement); nothing stays live and the connection works on"

	| error |
	db createFunction: 'big' arguments: 1 do: [ :x | 2 raisedTo: 70 ].
	error := [
	         [ db rowsOf: 'SELECT big(x) FROM t' ]
		         on: CallbackKitBadAnswer
		         do: [ :e | e resumeUnchecked: nil ] ]
		         on: Error
		         do: [ :e | e ].
	self assert: error class equals: CallbackKitAborted.
	self assert: (error messageText includesSubstring: 'resumed').
	self assertNoLiveOperation.
	self assert: (db valueOf: 'SELECT count(*) FROM t') equals: 3
]

{ #category : 'tests' }
SQLiteCallbackTest >> testCloseAndReleaseFromABlockRefused [

	| statement errors |
	errors := OrderedCollection new.
	db createFunction: 'probe' arguments: 1 do: [ :x |
		x = 2 ifTrue: [
			errors add: ([ db close ] on: SQLiteError do: [ :e | e class ]).
			errors add: ([ statement release ] on: SQLiteError do: [ :e | e class ]).
			errors add: ([ statement reset ] on: SQLiteError do: [ :e | e class ]).
			errors add: ([ statement execute ] on: SQLiteError do: [ :e | e class ]) ].
		x ].
	statement := db prepare: 'SELECT probe(x) FROM t'.
	[
	self assert: (statement cursor upToEnd collect: [ :row | row at: 1 ]) equals: #( 1 2 3 ).
	self assert: errors asArray equals: { SQLiteMisuse. SQLiteMisuse. SQLiteMisuse. SQLiteMisuse }.
	self assert: db isOpen.
	self assert: (statement cursor upToEnd collect: [ :row | row at: 1 ]) equals: #( 1 2 3 ) ] ensure: [ statement release ]
]

{ #category : 'tests' }
SQLiteCallbackTest >> testCloseOfAnOuterOperationIsRefused [
	"A block of a statement nested in an outer statement of the same connection cannot close the outer operation (CallbackKitError, nothing closed): SQLite's statements end innermost first. The error unwinds the inner statement, then the outer one, and the aborted UPDATE leaves nothing behind (an outer statement aborted under a running inner one would have kept both statements' writes)"

	| connection result errors |
	connection := self open: 'lifo.db'.
	connection execute: 'CREATE TABLE u(x INTEGER); CREATE TABLE log(y INTEGER)'.
	connection execute: 'BEGIN'.
	1 to: 10 do: [ :i | connection execute: 'INSERT INTO u VALUES (?)' with: { i } ].
	connection execute: 'COMMIT'.
	errors := OrderedCollection new.
	connection createFunction: 'g' arguments: 1 do: [ :x |
		x = 5 ifTrue: [
			| operations |
			operations := connection callbacks runningOperations.
			errors add: operations size.
			[ operations first close ] ensure: [
				errors add: (operations allSatisfy: [ :each | each isLive ]).
				errors add: connection callbacks runningOperations size ] ].
		x ].
	connection createFunction: 'f' arguments: 1 do: [ :x |
		connection execute: 'INSERT INTO log VALUES (g(?))' with: { x }.
		x * 10 ].
	result := [
	          connection execute: 'UPDATE u SET x = f(x)'.
	          #updated ]
		          on: CallbackKitError
		          do: [ :e | e messageText ].
	self assert: (result includesSubstring: 'innermost first').
	self assert: errors asArray equals: #( 2 true 2 ).
	self deny: connection isInTransaction.
	self assert: ((connection rowsOf: 'SELECT x FROM u ORDER BY rowid') collect: [ :row | row at: 1 ]) asArray equals: (1 to: 10) asArray.
	self assert: (connection valueOf: 'SELECT count(*) FROM log') equals: 0.
	self assert: (connection valueOf: 'PRAGMA integrity_check') equals: 'ok'
]

{ #category : 'tests' }
SQLiteCallbackTest >> testCollation [

	| words want |
	db createCollation: 'reversed' do: [ :a :b |
		a reversed = b reversed
			ifTrue: [ 0 ]
			ifFalse: [
				a reversed < b reversed
					ifTrue: [ -1 ]
					ifFalse: [ 1 ] ] ].
	db createCollation: 'NoCase2' do: [ :a :b | (a asLowercase compare: b asLowercase) - 2 ].
	db execute: 'CREATE TABLE c(s TEXT)'.
	db execute: 'INSERT INTO c WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 2000) SELECT hex(randomblob(3)) FROM n'.
	words := self column: 'SELECT s FROM c ORDER BY s COLLATE reversed'.
	want := (words asSortedCollection: [ :a :b | a reversed <= b reversed ]) asArray.
	self assert: words equals: want.
	db execute: 'CREATE TABLE w(s TEXT); INSERT INTO w VALUES (''Abc''), (''aBC''), (''abd'')'.
	self assert: (db valueOf: 'SELECT count(DISTINCT s COLLATE nocase2) FROM w') equals: 2.
	"in an index"
	db execute: 'CREATE INDEX cr ON c(s COLLATE reversed)'.
	self assert: (self column: 'SELECT s FROM c INDEXED BY cr ORDER BY s COLLATE reversed') equals: ((self column: 'SELECT s FROM c') asSortedCollection: [ :a :b | a reversed <= b reversed ]) asArray.
	self assert: (db valueOf: 'PRAGMA integrity_check') equals: 'ok'
]

{ #category : 'tests' }
SQLiteCallbackTest >> testCollationAbortDeliversNoRow [
	"A collation that fails at its first comparison of a small ORDER BY (one row a batch): SQLite answers the comparisons left 0 and reaches a row while the image closes the operation. The plugin puts no row into the batch (the close never calls the sink) and resets the statement itself: it is no longer busy before sqlite.st resets it at its next use (agy u6 A4)"

	| calls values statement handle caught |
	db execute: 'CREATE TABLE five(s TEXT); INSERT INTO five VALUES (''d''), (''b''), (''e''), (''a''), (''c'')'.
	calls := 0.
	db createCollation: 'c' do: [ :a :b |
		calls := calls + 1.
		calls = 1 ifTrue: [
			values := db callbacks runningOperations last buffers first.
			statement := (db callbacks instVarNamed: #running) last value.
			handle := statement handle.
			1 / 0 ].
		(a compare: b) - 2 ].
	db currentLimits rowsPerBatch: 1.
	statement := db prepare: 'SELECT s FROM five ORDER BY s COLLATE c'.
	caught := [
	          statement cursor upToEnd.
	          nil ]
		          on: ZeroDivide
		          do: [ :e | e class ].
	self assert: caught equals: ZeroDivide.
	self assert: calls equals: 1.
	self assertNoLiveOperation.
	self assert: (values allSatisfy: [ :each | each isNil ]).
	self deny: ((SQLitePrimitives primStatementInfo: handle) at: 6).
	self assert: (db valueOf: 'SELECT count(*) FROM five') equals: 5.
	self assert: (statement cursor upToEnd collect: [ :row | row at: 1 ]) asArray equals: #( 'a' 'b' 'c' 'd' 'e' )
]

{ #category : 'tests' }
SQLiteCallbackTest >> testCollationErrorAfterTheStep [
	"A collation cannot fail in SQLite: the block's error reaches the caller, the comparisons left answer 0 without asking it, the statement is stopped by the progress handler while a second statement of the connection runs on, and a write is rolled back"

	| calls failing other caught |
	calls := 0.
	failing := true.
	db createCollation: 'fragile' do: [ :a :b |
		calls := calls + 1.
		(failing and: [ calls = 5 ]) ifTrue: [ 1 / 0 ].
		a size - b size ].
	db execute: 'CREATE TABLE big(s TEXT)'.
	db execute: 'INSERT INTO big WITH RECURSIVE c(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM c WHERE i < 30000) SELECT hex(randomblob(4)) FROM c'.
	db currentLimits rowsPerBatch: 1.
	other := db query: 'SELECT x FROM t ORDER BY x'.
	self assert: (other next at: 1) equals: 1.
	caught := [
	          db valueOf: 'SELECT count(*) FROM big WHERE s > ''M'' COLLATE fragile'.
	          nil ]
		          on: ZeroDivide
		          do: [ :e | e class ].
	self assert: caught equals: ZeroDivide.
	self assert: calls equals: 5.
	self assertNoLiveOperation.
	self assert: (other upToEnd collect: [ :row | row at: 1 ]) equals: #( 2 3 ).
	"the statement runs again"
	failing := false.
	self assert: (db valueOf: 'SELECT count(*) FROM big WHERE s > ''M'' COLLATE fragile') equals: 30000.
	"a write that the collation's error stops leaves nothing behind"
	db execute: 'CREATE TABLE ci(s TEXT); CREATE INDEX cii ON ci(s COLLATE fragile)'.
	calls := 0.
	failing := true.
	caught := [
	          db transaction: [ 1 to: 50 do: [ :i | db execute: 'INSERT INTO ci VALUES (?)' with: { i printString } ] ].
	          nil ]
		          on: ZeroDivide
		          do: [ :e | e class ].
	self assert: caught equals: ZeroDivide.
	failing := false.
	self assert: (db valueOf: 'SELECT count(*) FROM ci') equals: 0.
	self assert: (db valueOf: 'PRAGMA integrity_check') equals: 'ok'.
	self deny: db isInTransaction
]

{ #category : 'tests' }
SQLiteCallbackTest >> testDirectOnlyAndInnocuous [

	db createFunction: 'twice' arguments: 1 do: [ :x | x * 2 ].
	db execute: 'CREATE VIEW v2 AS SELECT twice(x) AS y FROM t'.
	self assert: (self column: 'SELECT twice(x) FROM t ORDER BY x') equals: #( 2 4 6 ).
	self should: [ db rowsOf: 'SELECT y FROM v2' ] raise: SQLiteError.
	db createFunction: 'twice' arguments: 1 flags: #( #innocuous ) do: [ :x | x * 2 ].
	self assert: (self column: 'SELECT y FROM v2 ORDER BY y') equals: #( 2 4 6 ).
	"an index expression takes only a deterministic function"
	self should: [ db execute: 'CREATE INDEX tt ON t(twice(x))' ] raise: SQLiteError.
	db createFunction: 'twice' arguments: 1 flags: #( #innocuous #deterministic ) do: [ :x | x * 2 ].
	db execute: 'CREATE INDEX tt ON t(twice(x))'.
	self assert: (db valueOf: 'SELECT x FROM t WHERE twice(x) = 4') equals: 2.
	self assert: (db valueOf: 'PRAGMA integrity_check') equals: 'ok'
]

{ #category : 'tests' }
SQLiteCallbackTest >> testErrorInAFunctionReachesTheCaller [

	| caught liveInHandler |
	db createFunction: 'boom' arguments: 1 do: [ :x |
		x = 2 ifTrue: [ 1 / 0 ].
		x ].
	caught := [
	          db rowsOf: 'SELECT boom(x) FROM t'.
	          nil ]
		          on: ZeroDivide
		          do: [ :e |
			          "the handler runs before the unwind: the operation is still pending, the block's frames are on the stack"
			          liveInHandler := self live.
			          e return: e ].
	self assert: caught class equals: ZeroDivide.
	self assert: liveInHandler equals: 1.
	self assertNoLiveOperation.
	"the statement (from the cache) and the connection work on"
	self assert: (self column: 'SELECT boom(x) FROM t WHERE x <> 2 ORDER BY x') equals: #( 1 3 ).
	self should: [ db rowsOf: 'SELECT boom(x) FROM t' ] raise: ZeroDivide.
	self assert: (db valueOf: 'SELECT count(*) FROM t') equals: 3
]

{ #category : 'tests' }
SQLiteCallbackTest >> testFunctionQueriesItsConnection [

	db createAggregate: 'mysum' arguments: 1 init: 0 step: [ :sum :x | sum + x ] final: [ :sum | sum ].
	db createFunction: 'lookup' arguments: 1 do: [ :x | db valueOf: 'SELECT s FROM t WHERE x = ?' with: { x } ].
	db createFunction: 'upTo' arguments: 1 do: [ :x | db valueOf: 'SELECT mysum(x) FROM t WHERE x <= ?' with: { x } ].
	self assert: (self values: 'SELECT x, lookup(x), upTo(x) FROM t ORDER BY x') equals: #( #( 1 'a' 1 ) #( 2 'b' 3 ) #( 3 'c' 6 ) ).
	"the outer aggregate's accumulators and the inner ones' are apart"
	self assert: (db valueOf: 'SELECT mysum(upTo(x)) FROM t') equals: 10.
	db execute: 'CREATE TABLE log(x)'.
	db createFunction: 'logged' arguments: 1 do: [ :x |
		db execute: 'INSERT INTO log VALUES (?)' with: { x }.
		x ].
	self assert: (self column: 'SELECT logged(x) FROM t ORDER BY x') equals: #( 1 2 3 ).
	self assert: (self column: 'SELECT x FROM log ORDER BY x') equals: #( 1 2 3 )
]

{ #category : 'tests' }
SQLiteCallbackTest >> testLongSqlWithAnAuthorizer [
	"The prepare of 2 MB of SQL that asks the authorizer about 300 times does not scan or convert the whole SQL again at every resend (agy u6 A15: 386 ms in ASCII, 1221 ms with one non-ASCII character, against 4 and 9 ms without an authorizer): it costs a few times the prepare without one"

	| columns sqlA sqlW calls time withA withW withoutA withoutW |
	columns := (1 to: 300) inject: '' into: [ :acc :i | acc , 'x, ' ].
	sqlA := 'SELECT ' , columns , 'x FROM t /* ' , (String new: 2000000 withAll: $a) , ' */'.
	sqlW := 'SELECT ' , columns , 'x FROM t /* ' , (String new: 2000000 withAll: $a) , (String with: (Character value: 233)) , ' */'.
	time := [ :sql |
	        | best |
	        best := SmallInteger maxVal.
	        3 timesRepeat: [
		        | t |
		        Smalltalk garbageCollectMost.
		        t := Time microsecondClockValue.
		        (db prepare: sql) release.
		        best := best min: Time microsecondClockValue - t ].
	        best ].
	withoutA := time value: sqlA.
	withoutW := time value: sqlW.
	calls := 0.
	db authorizer: [ :action |
		calls := calls + 1.
		#ok ].
	withA := time value: sqlA.
	withW := time value: sqlW.
	self assert: calls > 900.
	self assert: withA < (withoutA * 5 + 20000) description: 'ASCII: ' , withA printString , ' us against ' , withoutA printString.
	self assert: withW < (withoutW * 5 + 20000) description: 'non-ASCII: ' , withW printString , ' us against ' , withoutW printString
]

{ #category : 'tests' }
SQLiteCallbackTest >> testManyCallsWithScavenges [

	| before rows |
	db createFunction: 'churn' arguments: 1 do: [ :x |
		(1 to: 100) collect: [ :i | Array new: 4 ].
		x * 2 ].
	db execute: 'CREATE TABLE n(x INTEGER)'.
	db execute: 'INSERT INTO n WITH RECURSIVE c(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM c WHERE i < 30000) SELECT i FROM c'.
	before := Smalltalk vm parameterAt: 9.
	rows := self column: 'SELECT churn(x) FROM n ORDER BY x'.
	self assert: rows equals: ((1 to: 30000) collect: [ :i | 2 * i ]) asArray.
	self assert: (Smalltalk vm parameterAt: 9) > before description: 'scavenges ran in the blocks'
]

{ #category : 'tests' }
SQLiteCallbackTest >> testNestingDepth [
	"A function that runs itself through a nested statement: each level is an operation of its own (a C stack of 4 MiB); beyond the kit's 64 live operations, CallbackKitTooDeep"

	db createFunction: 'depth' arguments: 1 do: [ :n |
		n = 0
			ifTrue: [ 0 ]
			ifFalse: [ 1 + (db valueOf: 'SELECT depth(?)' with: { n - 1 }) ] ].
	self assert: (db valueOf: 'SELECT depth(20)') equals: 20.
	self should: [ db valueOf: 'SELECT depth(100)' ] raise: CallbackKitTooDeep.
	self assertNoLiveOperation.
	self assert: (db valueOf: 'SELECT depth(3)') equals: 3
]

{ #category : 'tests' }
SQLiteCallbackTest >> testProgress [

	| calls elapsed sql |
	sql := 'WITH RECURSIVE c(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM c WHERE i < 2000000) SELECT count(*) FROM c'.
	calls := 0.
	db progressEvery: 5 milliSeconds do: [ :spent |
		calls := calls + 1.
		elapsed := spent.
		true ].
	self assert: (db valueOf: sql) equals: 2000000.
	self assert: calls > 2.
	self assert: elapsed > 5 milliSeconds.
	calls := 0.
	db progressEvery: 5 do: [ :spent |
		calls := calls + 1.
		spent < 15 milliSeconds ].
	self should: [ db valueOf: sql ] raise: SQLiteInterrupted withExceptionDo: [ :e | self assert: e reason equals: #other ].
	self assert: calls >= 3.
	db progressEvery: 5 do: [ nil ].
	self assert: (db valueOf: sql) equals: 2000000.
	db progressEvery: 5 do: nil.
	self assert: db callbacks isNil
]

{ #category : 'tests' }
SQLiteCallbackTest >> testQuitWithAnOperationHeldAsByADebugger [
	"At quit (SQLiteRegistry closeAll), a connection whose process is stopped inside a block is closed: its operation is aborted first, without waiting for its Mutex, and the clean close checkpoints the WAL"

	| file connection entered process |
	file := self directory / 'held.db'.
	connection := self track: (SQLite open: file).
	connection valueOf: 'PRAGMA journal_mode=WAL'.
	connection execute: 'CREATE TABLE w(x INTEGER)'.
	connection execute: 'INSERT INTO w WITH RECURSIVE c(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM c WHERE i < 1000) SELECT i FROM c'.
	self assert: (file parent / 'held.db-wal') exists.
	entered := Semaphore new.
	connection createFunction: 'hold' arguments: 1 do: [ :x |
		x = 500 ifTrue: [
			entered signal.
			Semaphore new wait ].
		x ].
	process := [ connection rowsOf: 'SELECT hold(x) FROM w' ] forkAt: Processor userBackgroundPriority.
	self wait: entered.
	process suspend.
	self assert: self live equals: 1.
	connection closeAtQuit.
	self deny: connection isOpen.
	self assertNoLiveOperation.
	self deny: (file parent / 'held.db-wal') exists.
	process terminate.
	self assert: process isTerminated.
	SQLite open: file do: [ :again | self assert: (again valueOf: 'SELECT count(*) FROM w') equals: 1000 ]
]

{ #category : 'tests' }
SQLiteCallbackTest >> testResumeOfAnOuterOperationIsRefused [
	"A block of an inner statement (INSERT ... g(?), run by the block of f in the outer UPDATE of the same connection) sends the outer statement's primitive by hand with an answer it forged for the outer operation: the plugin refuses to resume the outer operation while the inner one is live (CallbackKitError, the outer stays live), as it refuses its close; the UPDATE then ends consistently (agy u6 A2: the outer statement ran to its end under the inner one, its writes vanished, and it ran again)"

	| connection error stmt1 |
	connection := self open: 'resume.db'.
	connection execute: 'CREATE TABLE r(x INTEGER); CREATE TABLE log(y INTEGER)'.
	connection transaction: [ 1 to: 10 do: [ :i | connection execute: 'INSERT INTO r VALUES (?)' with: { i } ] ].
	connection createFunction: 'g' arguments: 1 do: [ :x |
		x = 5 ifTrue: [
			| op1 |
			op1 := connection callbacks runningOperations first.
			stmt1 := (connection callbacks instVarNamed: #running) first value.
			op1 instVarNamed: #answer put: op1 requestArgs first * 10.
			op1 instVarNamed: #answerSeq put: op1 requestSeq.
			error := [
			         SQLitePrimitives
				         primStep: stmt1 handle
				         into: (Array new: 256)
				         max: 256
				         limits: ((WordArray new: 8)
						          at: 2 put: 16rFFFFFFFF;
						          yourself)
				         header: (WordArray new: 10)
				         wide: WideString new
				         op: op1 ]
				         on: Error
				         do: [ :e | e ].
			self assert: op1 isLive ].
		x ].
	connection createFunction: 'f' arguments: 1 do: [ :x |
		connection execute: 'INSERT INTO log VALUES (g(?))' with: { x }.
		x * 10 ].
	connection execute: 'UPDATE r SET x = f(x)'.
	self assert: error class equals: CallbackKitError.
	self assert: ((connection rowsOf: 'SELECT x FROM r ORDER BY rowid') collect: [ :row | row at: 1 ]) asArray equals: (10 to: 100 by: 10) asArray.
	self assert: ((connection rowsOf: 'SELECT y FROM log ORDER BY rowid') collect: [ :row | row at: 1 ]) asArray equals: (1 to: 10) asArray.
	self assert: (connection valueOf: 'PRAGMA integrity_check') equals: 'ok'.
	self assertNoLiveOperation
]

{ #category : 'tests' }
SQLiteCallbackTest >> testQuitWithAnOperationNotSentYet [
	"At quit, a connection whose process holds its Mutex with an operation started but not sent yet (id 0: stopped as in the OutOfMemory of makeRoom:, simulated here) is closed at once, without waiting busyTimeout for the Mutex (agy u6 N3: 5 s, and the connection left open)"

	| connection entered process start |
	connection := self open: 'held0.db'.
	connection createFunction: 'f' arguments: 1 do: [ :x | x ].
	entered := Semaphore new.
	process := [
	           connection critical: [
		           (connection callbacks instVarNamed: #running) addLast: connection callbacks newOperation -> nil.
		           entered signal.
		           Semaphore new wait ] ] forkAt: Processor userBackgroundPriority.
	self wait: entered.
	process suspend.
	start := Time millisecondClockValue.
	connection closeAtQuit.
	self assert: Time millisecondClockValue - start < 1000.
	self deny: connection isOpen.
	process terminate.
	self assertNoLiveOperation
]

{ #category : 'tests' }
SQLiteCallbackTest >> testReopenFromABlockRefused [
	"reopen from a block of the connection is refused (SQLiteMisuse) and changes nothing: the statement of the block ends normally with its operation, and the close afterwards closes the one C connection (no leak: the plugin's live connections drop back, the WAL files go)"

	| connection errors liveBefore |
	connection := self open: 'reopen-block.db'.
	connection execute: 'PRAGMA journal_mode=WAL'.
	connection execute: 'CREATE TABLE r(x INTEGER); INSERT INTO r VALUES (1), (2), (3)'.
	errors := OrderedCollection new.
	connection createFunction: 'f' arguments: 1 do: [ :x |
		x = 2 ifTrue: [ errors add: ([ connection reopen ] on: SQLiteError do: [ :e | e class ]) ].
		x * 10 ].
	liveBefore := SQLite statistics at: #liveConnections.
	self assert: ((connection rowsOf: 'SELECT f(x) FROM r ORDER BY x') collect: [ :row | row at: 1 ]) asArray equals: #( 10 20 30 ).
	self assert: errors asArray equals: { SQLiteMisuse }.
	self assert: connection isOpen.
	self deny: connection callbacks hasRunningOperations.
	self assert: (SQLite statistics at: #liveConnections) equals: liveBefore.
	connection close.
	self assert: (SQLite statistics at: #liveConnections) equals: liveBefore - 1.
	self deny: (self directory / 'reopen-block.db-wal') exists
]

{ #category : 'tests' }
SQLiteCallbackTest >> testReopenWithoutTheKitIsRefused [
	"A connection with blocks is not reopened where the plugin cannot call back (a VM without the kit's backend, WebAssembly or PHARO_CBK_BACKEND=none, simulated here by the backend CallbackKit remembers for this session): CallbackKitUnavailable, and it stays closed, so that its authorizer is never dropped silently (agy u6 A9: after a save and a start without the backend, a table the authorizer denied became readable). Where the backend is back, the reopen registers the blocks again"

	| connection backends saved error |
	connection := self open: 'reopen-none.db'.
	connection execute: 'CREATE TABLE secret(x); INSERT INTO secret VALUES (42)'.
	connection authorizer: [ :action :table |
		table = 'secret'
			ifTrue: [ #deny ]
			ifFalse: [ #ok ] ].
	self should: [ connection rowsOf: 'SELECT x FROM secret' ] raise: SQLiteAuth.
	connection close.
	backends := CallbackKit classPool at: #Backends.
	saved := backends at: SQLitePrimitives.
	backends at: SQLitePrimitives put: #none.
	[
	error := [
	         connection reopen.
	         nil ]
		         on: CallbackKitUnavailable
		         do: [ :e | e ] ] ensure: [ backends at: SQLitePrimitives put: saved ].
	self assert: error class equals: CallbackKitUnavailable.
	self deny: connection isOpen.
	connection reopen.
	self should: [ connection rowsOf: 'SELECT x FROM secret' ] raise: SQLiteAuth.
	connection authorizer: nil.
	self assert: (connection valueOf: 'SELECT x FROM secret') equals: 42.
	"without blocks the connection reopens anywhere"
	connection close.
	backends at: SQLitePrimitives put: #none.
	[ connection reopen ] ensure: [ backends at: SQLitePrimitives put: saved ].
	self assert: (connection valueOf: 'SELECT x FROM secret') equals: 42
]

{ #category : 'tests' }
SQLiteCallbackTest >> testReopenRegistersTheBlocksAgain [

	| connection denied |
	connection := self open: 'reopen.db'.
	connection execute: 'CREATE TABLE r(x INTEGER, s TEXT); INSERT INTO r VALUES (1, ''b''), (2, ''a'')'.
	connection createFunction: 'twice' arguments: 1 do: [ :x | x * 2 ].
	connection createAggregate: 'mysum' arguments: 1 init: 0 step: [ :sum :x | sum + x ] final: [ :sum | sum ].
	connection createCollation: 'backwards' do: [ :a :b | (b compare: a) - 2 ].
	denied := 0.
	connection authorizer: [ :action |
		action = #delete
			ifTrue: [
				denied := denied + 1.
				#deny ]
			ifFalse: [ #ok ] ].
	connection close.
	connection reopen.
	self assert: (connection valueOf: 'SELECT twice(21)') equals: 42.
	self assert: (connection valueOf: 'SELECT mysum(x) FROM r') equals: 3.
	self assert: ((connection rowsOf: 'SELECT s FROM r ORDER BY s COLLATE backwards') collect: [ :row | row at: 1 ]) equals: #( 'b' 'a' ).
	self should: [ connection execute: 'DELETE FROM r' ] raise: SQLiteAuth.
	self assert: denied equals: 1
]

{ #category : 'tests' }
SQLiteCallbackTest >> testReleaseAllWhileABlockRuns [
	"SQLite releaseAll while a block runs inside SQLite (here: from the block itself) is refused before anything changes: SQLiteMisuse, every connection stays open and usable, and the statement of the block ends normally"

	| other errors |
	other := self open: 'other.db'.
	other execute: 'CREATE TABLE o(x INTEGER); INSERT INTO o VALUES (7)'.
	errors := OrderedCollection new.
	db createFunction: 'probe' arguments: 1 do: [ :x |
		x = 2 ifTrue: [ errors add: ([ SQLite releaseAll ] on: SQLiteError do: [ :e | e class ]) ].
		x ].
	self assert: (self column: 'SELECT probe(x) FROM t ORDER BY x') equals: #( 1 2 3 ).
	self assert: errors asArray equals: { SQLiteMisuse }.
	self assert: db isOpen.
	self assert: other isOpen.
	self assert: (other valueOf: 'SELECT x FROM o') equals: 7.
	self assert: (db valueOf: 'SELECT count(*) FROM t') equals: 3
]

{ #category : 'tests' }
SQLiteCallbackTest >> testReleaseInsideARestrictedBlockIsRefused [
	"Inside a progress block (or an authorizer) of their connection, a statement's release, a blob's and a session's close and a backup's finish (on its source) signal SQLiteMisuse and change nothing: the object stays open, the plugin keeps it, and it is released afterwards (agy u6 A6: they said closed while the plugin kept them)"

	| st blob session other backup results counts |
	db execute: 'CREATE TABLE b(v BLOB); INSERT INTO b VALUES (x''01020304''); CREATE TABLE u(k PRIMARY KEY, v)'.
	db execute: 'CREATE TABLE big(x); INSERT INTO big WITH RECURSIVE c(x) AS (SELECT 1 UNION ALL SELECT x + 1 FROM c WHERE x < 20000) SELECT x FROM c'.
	st := db prepare: 'SELECT 42'.
	blob := db blobOn: 'b' column: 'v' row: 1 writable: false.
	session := db newSession.
	other := self memory.
	backup := db newBackupTo: other.
	counts := [ (db info) in: [ :info | { info at: #statements. info at: #blobs. info at: #sessions. info at: #backups } ] ].
	results := Dictionary new.
	db progressEvery: 1 do: [
		results isEmpty ifTrue: [
			{
				(#statement -> [ st release ]).
				(#blob -> [ blob close ]).
				(#session -> [ session close ]).
				(#backup -> [ backup finish ]) } do: [ :each |
				results at: each key put: ([
					 each value value.
					 nil ]
						 on: Error
						 do: [ :e | e class ]) ] ].
		true ].
	self assert: (db valueOf: 'SELECT sum(a.x) FROM big a, (SELECT 1 UNION ALL SELECT 2) b') equals: 400020000.
	db progressEvery: 1 do: nil.
	self assert: results size equals: 4.
	results keysAndValuesDo: [ :what :error | self assert: error == SQLiteMisuse description: what , ' answered ' , error printString ].
	self deny: st isClosed.
	self deny: blob isClosed.
	self deny: session isClosed.
	self deny: backup isClosed.
	self assert: (db valueOf: 'SELECT 42') equals: 42.
	self assert: (counts value first: 4) allButFirst equals: #( 1 1 1 ).
	st release.
	blob close.
	session close.
	backup finish.
	self assert: st isClosed.
	self assert: backup isClosed.
	self assert: counts value allButFirst equals: #( 0 0 0 ).
	other close
]

{ #category : 'tests' }
SQLiteCallbackTest >> testNamesDifferOutsideASCII [
	"SQLite folds the case of ASCII letters only: functions 'É' and 'é' are two functions with their own blocks, collations too; 'A' and 'a' name one (agy u6 A12: they shared a key, and an unrelated block ran)"

	| up low |
	up := String with: (Character value: 16rC9).
	low := String with: (Character value: 16rE9).
	db createFunction: up arguments: 1 do: [ :x | 'upper' ].
	db createFunction: low arguments: 1 do: [ :x | 'lower' ].
	db createFunction: 'other' arguments: 1 do: [ :x | 'other' ].
	self assert: (db valueOf: 'SELECT ' , up , '(1)') equals: 'upper'.
	self assert: (db valueOf: 'SELECT ' , low , '(1)') equals: 'lower'.
	self assert: (db hasCallbackFunction: up arguments: 1).
	self assert: (db removeFunction: up arguments: 1).
	self assert: (db valueOf: 'SELECT ' , low , '(1)') equals: 'lower'.
	db createFunction: 'Twice' arguments: 1 do: [ :x | x * 2 ].
	db createFunction: 'TWICE' arguments: 1 do: [ :x | x * 3 ].
	self assert: (db valueOf: 'SELECT twice(2)') equals: 6.
	self assert: (db removeFunction: 'twice' arguments: 1).
	self deny: (db hasCallbackFunction: 'Twice' arguments: 1).
	db createCollation: up do: [ :a :b | (b compare: a) - 2 ].
	db createCollation: low do: [ :a :b | (a compare: b) - 2 ].
	self assert: (self column: 'SELECT s FROM t ORDER BY s COLLATE ' , up) equals: #( 'c' 'b' 'a' ).
	self assert: (self column: 'SELECT s FROM t ORDER BY s COLLATE ' , low) equals: #( 'a' 'b' 'c' )
]

{ #category : 'tests' }
SQLiteCallbackTest >> testRemoveAndReplace [

	db createFunction: 'f' arguments: 1 do: [ :x | x + 1 ].
	self assert: (db valueOf: 'SELECT f(1)') equals: 2.
	db createFunction: 'F' arguments: 1 do: [ :x | x + 10 ].
	self assert: (db valueOf: 'SELECT f(1)') equals: 11.
	self assert: db callbacks registry size equals: 1.
	db createFunction: 'f' arguments: 2 do: [ :x :y | x + y ].
	self assert: (db valueOf: 'SELECT f(1, 2)') equals: 3.
	self assert: (db removeFunction: 'f' arguments: 1).
	self deny: (db removeFunction: 'f' arguments: 1).
	self should: [ db valueOf: 'SELECT f(1)' ] raise: SQLiteError.
	self assert: (db valueOf: 'SELECT f(1, 2)') equals: 3.
	db createCollation: 'c' do: [ :a :b | 0 ].
	self assert: (db removeCollation: 'C').
	self deny: (db removeCollation: 'c').
	self should: [ db valueOf: 'SELECT ''a'' < ''b'' COLLATE c' ] raise: SQLiteError.
	self assert: (db removeFunction: 'f' arguments: 2).
	self assert: db callbacks isNil.
	self assert: (db valueOf: 'SELECT abs(-1)') equals: 1
]

{ #category : 'tests' }
SQLiteCallbackTest >> testResumedWarningReturnsIntoTheBlock [

	db createFunction: 'warn' arguments: 1 do: [ :x | (Warning signal: 'w') + x ].
	self
		assert: ([ self column: 'SELECT warn(x) FROM t ORDER BY x' ] on: Warning do: [ :w | w resume: 100 ])
		equals: #( 101 102 103 )
]

{ #category : 'tests' }
SQLiteCallbackTest >> testRowLargerThanTheFreeMemory [
	"On a connection with blocks a row is made on the operation's stack, where the plugin never collects nor grows memory: a blob larger than the free old space finds no room there. The plugin answers the operation fresh with the bytes the row needs (not a failure the VM retries), the image grows memory, and the step runs again"

	| bytes room blob |
	db createFunction: 'same' arguments: 1 do: [ :x | x ].
	Smalltalk garbageCollect.
	bytes := (Smalltalk vm parameterAt: 54) + (16 * 1024 * 1024).
	room := CallbackKitOperation roomMade.
	blob := db valueOf: 'SELECT zeroblob(?)' with: { bytes }.
	self assert: blob size equals: bytes.
	self assert: CallbackKitOperation roomMade > room.
	blob := nil.
	self assert: (db valueOf: 'SELECT same(41) + 1') equals: 42
]

{ #category : 'tests' }
SQLiteCallbackTest >> testApplyToACollatedKeyIsUndone [
	"An apply to a table whose key has a collation of the image, which cannot be asked outside an operation: the apply fails with SQLiteError 'query aborted', explained, keeps none of its rows and leaves no transaction open; inside a transaction the transaction still commits its own writes (agy w4 A4: the apply left its savepoint, so a transaction, open, and poisoned the enclosing one, whose COMMIT then rolled everything back); with noSavepoint its writes stay, so the transaction does not commit"

	| source changeset replica error policy |
	source := self memory.
	source execute: 'CREATE TABLE kv(k TEXT PRIMARY KEY, v)'.
	changeset := source trackChangesDuring: [ source execute: 'INSERT INTO kv VALUES (''a'', 1), (''b'', 2), (''c'', 3)' ].
	source close.
	replica := self memory.
	replica createCollation: 'backwards' do: [ :a :b | (b compare: a) - 2 ].
	replica execute: 'CREATE TABLE kv(k TEXT PRIMARY KEY COLLATE backwards, v); CREATE TABLE other(x)'.
	replica execute: 'INSERT INTO kv VALUES (''z'', 0)'.
	error := [ replica apply: changeset ] on: SQLiteError do: [ :e | e ].
	self assert: (error isKindOf: SQLiteError).
	self assert: error code equals: 4.
	self assert: (error messageText includesSubstring: 'a collation of the image cannot be asked').
	self deny: replica isInTransaction.
	self assert: (replica valueOf: 'SELECT count(*) FROM kv') equals: 1.
	"inside a transaction"
	replica execute: 'BEGIN'.
	replica execute: 'INSERT INTO other VALUES (1)'.
	error := [ replica apply: changeset ] on: SQLiteError do: [ :e | e ].
	self assert: error code equals: 4.
	self assert: replica isInTransaction.
	replica execute: 'COMMIT'.
	self assert: (replica valueOf: 'SELECT count(*) FROM other') equals: 1.
	self assert: (replica valueOf: 'SELECT count(*) FROM kv') equals: 1.
	"without the apply's savepoint, inside a transaction: its writes would stay, so the COMMIT rolls back"
	policy := SQLiteConflictPolicy default
		          noSavepoint: true;
		          yourself.
	replica execute: 'BEGIN'.
	replica execute: 'INSERT INTO other VALUES (2)'.
	[ replica apply: changeset policy: policy ] on: SQLiteError do: [ :e | e ].
	self should: [ replica execute: 'COMMIT' ] raise: SQLiteError.
	self deny: replica isInTransaction.
	self assert: (replica valueOf: 'SELECT count(*) FROM other') equals: 1.
	self assert: (replica valueOf: 'PRAGMA integrity_check') equals: 'ok'.
	replica close
]

{ #category : 'tests' }
SQLiteCallbackTest >> testApplyToACollatedKeyKeepsTheCallersSavepoints [
	"The undo of an apply stopped by a collation of the image reaches only the apply's own writes, whatever the names of the caller's savepoints: one named changeset_apply as SQLite's own savepoint of the apply is, one named as the plugin's, and others, keep their writes and can be released (agy's review of workflow 5, cbkit A4: the undo rolled back and released the caller's changeset_apply)"

	| source changeset replica error |
	source := self memory.
	source execute: 'CREATE TABLE kv(k TEXT PRIMARY KEY, v)'.
	changeset := source trackChangesDuring: [ source execute: 'INSERT INTO kv VALUES (''a'', 1), (''b'', 2)' ].
	source close.
	replica := self memory.
	replica createCollation: 'backwards' do: [ :a :b | (b compare: a) - 2 ].
	replica execute: 'CREATE TABLE kv(k TEXT PRIMARY KEY COLLATE backwards, v); CREATE TABLE keep(x)'.
	replica execute: 'INSERT INTO kv VALUES (''z'', 0)'.
	#( 'changeset_apply' 'pharo_sqlite_plugin_apply' 'mine' ) do: [ :name |
		replica execute: 'DELETE FROM keep'.
		replica execute: 'BEGIN'.
		replica execute: 'INSERT INTO keep VALUES (1)'.
		replica execute: 'SAVEPOINT ' , name.
		replica execute: 'INSERT INTO keep VALUES (2)'.
		error := [ replica apply: changeset ] on: SQLiteError do: [ :e | e ].
		self assert: (error isKindOf: SQLiteError).
		self assert: error code equals: 4.
		self assert: ((replica rowsOf: 'SELECT x FROM keep ORDER BY x') collect: [ :row | row first ]) asArray equals: #( 1 2 ).
		replica execute: 'RELEASE ' , name.
		replica execute: 'COMMIT'.
		self deny: replica isInTransaction.
		self assert: ((replica rowsOf: 'SELECT x FROM keep ORDER BY x') collect: [ :row | row first ]) asArray equals: #( 1 2 ).
		self assert: (replica valueOf: 'SELECT count(*) FROM kv') equals: 1 ].
	"a successful apply inside the caller's savepoint of SQLite's name"
	replica execute: 'BEGIN'.
	replica execute: 'SAVEPOINT changeset_apply'.
	source := self memory.
	source execute: 'CREATE TABLE plain(k PRIMARY KEY, v)'.
	changeset := source trackChangesDuring: [ source execute: 'INSERT INTO plain VALUES (1, 2)' ].
	source close.
	replica execute: 'CREATE TABLE plain(k PRIMARY KEY, v)'.
	replica apply: changeset.
	replica execute: 'RELEASE changeset_apply'.
	replica execute: 'COMMIT'.
	self assert: (replica valueOf: 'SELECT v FROM plain WHERE k = 1') equals: 2.
	self assert: (replica valueOf: 'PRAGMA integrity_check') equals: 'ok'.
	replica close
]

{ #category : 'tests' }
SQLiteCallbackTest >> testAttachUnderAnAuthorizer [
	"A session's attach: under an authorizer of the image works (the session reads the table's schema at its first change, inside the operation of that statement, where the authorizer is asked); its changeset, which runs without the kit, cannot ask it: SQLiteAuth, explained (agy w4 A4: the attach under an authorizer was untested)"

	| session error asked |
	db execute: 'CREATE TABLE kv(k PRIMARY KEY, v)'.
	asked := 0.
	db authorizer: [ :action |
		asked := asked + 1.
		#ok ].
	session := db newSession.
	session attach: 'kv'.
	db execute: 'INSERT INTO kv VALUES (1, ''one'')'.
	self assert: asked > 0.
	error := [ session changeset ] on: SQLiteAuth do: [ :e | e ].
	self assert: error class equals: SQLiteAuth.
	self assert: (error messageText includesSubstring: 'cannot be asked').
	db authorizer: nil.
	self assert: session changeset bytes size > 0.
	session close
]

{ #category : 'tests' }
SQLiteCallbackTest >> testChangesetOfACollatedKeyIsNotGiven [
	"A session's changeset over a table whose key has a collation of the image, which cannot be asked there (no operation): the changeset is not given (SQLiteError 'query aborted', explained; before, it came back built with comparisons answered 0), and the enclosing transaction still commits (agy w4 A4: it was poisoned, and its COMMIT rolled everything back)"

	| session error |
	db createCollation: 'backwards' do: [ :a :b | (b compare: a) - 2 ].
	db execute: 'CREATE TABLE kv(k TEXT PRIMARY KEY COLLATE backwards, v); CREATE TABLE other(x)'.
	session := db newSession.
	session attach: 'kv'.
	db execute: 'BEGIN'.
	db execute: 'INSERT INTO other VALUES (1)'.
	db execute: 'INSERT INTO kv VALUES (''a'', 1), (''b'', 2)'.
	error := [ session changeset ] on: SQLiteError do: [ :e | e ].
	self assert: (error isKindOf: SQLiteError).
	self assert: error code equals: 4.
	self assert: (error messageText includesSubstring: 'a collation of the image cannot be asked').
	db execute: 'COMMIT'.
	self assert: (db valueOf: 'SELECT count(*) FROM other') equals: 1.
	self assert: (db valueOf: 'SELECT count(*) FROM kv') equals: 2.
	session close
]

{ #category : 'tests' }
SQLiteCallbackTest >> testSessionsAndApplyRunWithoutTheKit [
	"A session's changeset and an apply run without the callback kit: SQLite's queries inside them cannot ask the image, so an authorizer of the image, even one that allows everything, answers deny there, and the SQLiteAuth says why; without the authorizer around the call they work (agy u6 N2: documented, not routed through the kit)"

	| session changeset error replica |
	db execute: 'CREATE TABLE kv(k PRIMARY KEY, v)'.
	session := db newSession.
	session attach: 'kv'.
	db execute: 'INSERT INTO kv VALUES (1, ''one''), (2, ''two'')'.
	db authorizer: [ :action | #ok ].
	error := [ session changeset ] on: SQLiteAuth do: [ :e | e ].
	self assert: error class equals: SQLiteAuth.
	self assert: (error messageText includesSubstring: 'cannot be asked').
	db authorizer: nil.
	changeset := session changeset.
	self assert: changeset bytes size > 0.
	session close.
	replica := self memory.
	replica execute: 'CREATE TABLE kv(k PRIMARY KEY, v)'.
	replica authorizer: [ :action | #ok ].
	error := [ replica apply: changeset ] on: SQLiteAuth do: [ :e | e ].
	self assert: error class equals: SQLiteAuth.
	self assert: (error messageText includesSubstring: 'cannot be asked').
	self assert: (replica valueOf: 'SELECT count(*) FROM kv') equals: 0.
	replica authorizer: nil.
	replica apply: changeset.
	self assert: (replica valueOf: 'SELECT count(*) FROM kv') equals: 2.
	replica close
]

{ #category : 'tests' }
SQLiteCallbackTest >> testStatementCollectedInsideAProgressBlockIsReleasedAfterIt [
	"A statement collected while a progress block of its connection runs: the plugin refuses its finalizer's release (the connection is the block's), which SQLiteHandleFinalizer keeps and releases when the operation ends, not at the connection's close"

	| holder live before deferredInBlock query |
	db execute: 'CREATE TABLE big(x INTEGER)'.
	db execute: 'INSERT INTO big WITH RECURSIVE c(x) AS (SELECT 1 UNION ALL SELECT x + 1 FROM c WHERE x < 300000) SELECT x FROM c'.
	query := 'SELECT sum(a.x) FROM big a, (SELECT 1 UNION ALL SELECT 2) b'.
	db execute: query.
	live := [ SQLite statistics at: #liveStatements ].
	holder := Array with: (db prepare: 'SELECT 42').
	before := live value.
	deferredInBlock := nil.
	db progressEvery: 1 do: [
		holder first ifNotNil: [
			holder at: 1 put: nil.
			3 timesRepeat: [
				Smalltalk garbageCollect.
				(Delay forMilliseconds: 20) wait ].
			deferredInBlock := SQLiteHandleFinalizer deferred size ].
		true ].
	db execute: query.
	self assert: holder first isNil.
	self assert: deferredInBlock equals: 1.
	self assert: SQLiteHandleFinalizer deferred isEmpty.
	self assert: live value equals: before - 1
]

{ #category : 'tests' }
SQLiteCallbackTest >> testTamperedDestinationsAreRefused [
	"A block that changes the destinations of its batch (the operation's private buffers, reached here with instVarNamed:) cannot make the plugin write a row elsewhere: the resend checks them as the first send did (values a mutable Array with room for the batch, the wide prototype an empty words object, not nil), the batch signals CallbackKitError and nothing is written; the connection works on (agy u6 A1: UCS-4 into an 8-byte ByteArray, code points into an Array, rows into a read-only Array)"

	| wide readOnly |
	wide := String new: 8 withAll: (Character value: 16r20AC).
	db execute: 'INSERT INTO t VALUES (4, ?)' with: { wide }.
	#( #bytes #array #nil #readOnlyCopy #readOnly ) do: [ :mode |
		| done error |
		done := false.
		readOnly := (Array new: 1024) beReadOnlyObject; yourself.
		db createFunction: 'f' arguments: 1 do: [ :x |
			done ifFalse: [
				| buffers |
				done := true.
				buffers := db callbacks runningOperations last instVarNamed: #buffers.
				mode = #bytes ifTrue: [ buffers at: 3 put: ByteArray new ].
				mode = #array ifTrue: [ buffers at: 3 put: Array new ].
				mode = #nil ifTrue: [ buffers at: 3 put: nil ].
				mode = #readOnlyCopy ifTrue: [ buffers at: 1 put: readOnly ].
				mode = #readOnly ifTrue: [ (buffers at: 1) beReadOnlyObject ] ].
			x ].
		error := [ db rowsOf: 'SELECT f(x), s FROM t' ]
			         on: Error
			         do: [ :e | e ].
		self assert: (error isKindOf: Error) description: mode.
		mode = #readOnly ifFalse: [ self assert: error class == CallbackKitError description: mode ].
		self assert: (readOnly allSatisfy: [ :each | each isNil ]) description: mode.
		self assertNoLiveOperation.
		db removeFunction: 'f' arguments: 1 ].
	self assert: (self column: 'SELECT s FROM t WHERE x = 4') equals: { wide }.
	self assert: (db valueOf: 'PRAGMA integrity_check') equals: 'ok'
]

{ #category : 'tests' }
SQLiteCallbackTest >> testTamperedHeaderAndInfoAreRefused [
	"A block that changes the step's header (op.buffers' second slot) or the prepare's info (its first): the batch or the prepare signals CallbackKitError, the kit's error (also for the object itself made read-only, which the resend's own check of its arguments refuses with #'no modification'), and nothing is written into the object put there. A header made read-only, nil or bytes is refused before SQLite goes on (a DML statement then changes nothing); a mutable words object of another class (a WideString) at the end, where the plugin checks the class (agy's review of workflow 4, A1)"

	#( #wide #readOnly #nil #bytes ) do: [ :mode |
		| done error swapped |
		done := false.
		swapped := nil.
		db createFunction: 'f' arguments: 1 do: [ :x |
			done ifFalse: [
				| buffers |
				done := true.
				buffers := db callbacks runningOperations last instVarNamed: #buffers.
				mode = #wide ifTrue: [ buffers at: 2 put: (swapped := WideString new: 10) ].
				mode = #readOnly ifTrue: [ (buffers at: 2) beReadOnlyObject ].
				mode = #nil ifTrue: [ buffers at: 2 put: nil ].
				mode = #bytes ifTrue: [ buffers at: 2 put: (swapped := ByteArray new: 64) ] ].
			x ].
		error := [ db execute: 'UPDATE t SET x = f(x) + 10' ]
			         on: Error
			         do: [ :e | e ].
		self assert: error class == CallbackKitError description: mode , ': ' , error printString.
		swapped ifNotNil: [ self assert: (swapped allSatisfy: [ :each | each = swapped first ]) description: mode ].
		mode = #wide ifFalse: [ self assert: (self column: 'SELECT x FROM t ORDER BY x') = #( 1 2 3 ) description: mode ].
		self assertNoLiveOperation.
		db removeFunction: 'f' arguments: 1.
		db execute: 'UPDATE t SET x = x - 10 WHERE x > 10' ].
	"the prepare's info, from an authorizer"
	#( #wide #readOnly #nil ) do: [ :mode |
		| done error swapped |
		done := false.
		swapped := nil.
		db authorizer: [ :action |
			done ifFalse: [
				| buffers |
				done := true.
				buffers := db callbacks runningOperations last instVarNamed: #buffers.
				mode = #wide ifTrue: [ buffers at: 1 put: (swapped := WideString new: 8) ].
				mode = #readOnly ifTrue: [ (buffers at: 1) beReadOnlyObject ].
				mode = #nil ifTrue: [ buffers at: 1 put: nil ] ].
			#ok ].
		error := [ db prepare: 'SELECT x FROM t' ]
			         on: Error
			         do: [ :e | e ].
		db authorizer: nil.
		self assert: error class == CallbackKitError description: 'prepare ' , mode , ': ' , error printString.
		swapped ifNotNil: [ self assert: (swapped allSatisfy: [ :each | each = swapped first ]) description: mode ].
		self assertNoLiveOperation ].
	self assert: (self column: 'SELECT x FROM t ORDER BY x') equals: #( 1 2 3 ).
	self assert: (db valueOf: 'PRAGMA integrity_check') equals: 'ok'
]

{ #category : 'tests' }
SQLiteCallbackTest >> testTerminateTheCallerInsideABlock [

	| entered process |
	entered := Semaphore new.
	db createFunction: 'wait' arguments: 1 do: [ :x |
		x = 2 ifTrue: [
			entered signal.
			Semaphore new wait ].
		x ].
	process := [ db rowsOf: 'SELECT wait(x) FROM t' ] forkAt: Processor userBackgroundPriority.
	self wait: entered.
	self assert: self live equals: 1.
	process terminate.
	self assert: process isTerminated.
	self assertNoLiveOperation.
	"the connection is free, its statement runs again"
	self assert: (self column: 'SELECT wait(x) FROM t WHERE x <> 2 ORDER BY x') equals: #( 1 3 ).
	self assert: (db valueOf: 'SELECT count(*) FROM t') equals: 3
]

{ #category : 'tests' }
SQLiteCallbackTest >> testTimeoutExcludesTheImage [
	"A timeout of 50 ms over three calls of a block of 30 ms each: the time of the image is not SQLite's"

	db createFunction: 'slow' arguments: 1 do: [ :x |
		(Delay forMilliseconds: 30) wait.
		x ].
	db timeout: 50 milliSeconds.
	db prepare: 'SELECT slow(x) FROM t ORDER BY x' do: [ :statement |
		self assert: (statement cursor upToEnd collect: [ :row | row at: 1 ]) equals: #( 1 2 3 ) ].
	db createFunction: 'spin' arguments: 1 do: [ :x | x ].
	self
		should: [ db valueOf: 'WITH RECURSIVE c(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM c WHERE i < 100000000) SELECT count(spin(i)) FROM c' ]
		raise: SQLiteTimeout
]

{ #category : 'tests' }
SQLiteCallbackTest >> testTwoProcessesOnOneConnection [
	"The connection's Mutex is held for the whole batch, block included: another process waits busyTimeout, then SQLiteBusy #inUse"

	| entered release done result |
	entered := Semaphore new.
	release := Semaphore new.
	done := Semaphore new.
	db createFunction: 'hold' arguments: 1 do: [ :x |
		entered signal.
		release wait.
		x ].
	db busyTimeout: 200 milliSeconds.
	[
	result := db valueOf: 'SELECT hold(7)'.
	done signal ] forkAt: Processor userBackgroundPriority.
	self wait: entered.
	self should: [ db valueOf: 'SELECT 1' ] raise: SQLiteBusy withExceptionDo: [ :e | self assert: e reason equals: #inUse ].
	release signal.
	self wait: done.
	self assert: result equals: 7.
	self assert: (db valueOf: 'SELECT 1') equals: 1
]

{ #category : 'tests' }
SQLiteCallbackTest >> testUnavailable [
	"Where the plugin cannot call back (WebAssembly): every registration signals CallbackKitUnavailable, and the connection works as without the group"

	self deny: (CallbackKit isAvailableFor: SQLitePrimitives).
	self should: [ db createFunction: 'f' arguments: 1 do: [ :x | x ] ] raise: CallbackKitUnavailable.
	self should: [ db createAggregate: 'a' arguments: 1 init: 0 step: [ :s :x | s + x ] final: [ :s | s ] ] raise: CallbackKitUnavailable.
	self should: [ db createAggregate: 'w' arguments: 1 init: 0 step: [ :s :x | s + x ] inverse: [ :s :x | s - x ] value: [ :s | s ] final: [ :s | s ] ] raise: CallbackKitUnavailable.
	self should: [ db createCollation: 'c' do: [ :a :b | 0 ] ] raise: CallbackKitUnavailable.
	self should: [ db authorizer: [ :action | #ok ] ] raise: CallbackKitUnavailable.
	self should: [ db progressEvery: 100 do: [ true ] ] raise: CallbackKitUnavailable.
	self deny: (db removeFunction: 'f' arguments: 1).
	self deny: (db removeCollation: 'c').
	db authorizer: nil.
	db progressEvery: 100 do: nil.
	self assert: db callbacks isNil.
	self assert: (self column: 'SELECT x FROM t ORDER BY x') equals: #( 1 2 3 ).
	self should: [ db valueOf: 'SELECT f(1)' ] raise: SQLiteError
]

{ #category : 'tests' }
SQLiteCallbackTest >> testValuesBothWays [

	| values echoed answers wide latin |
	wide := String with: (Character value: 955) with: $x with: (Character value: 16r1F600).
	latin := String with: (Character value: 233) with: $t with: (Character value: 233).
	values := {
		          nil. 0. -1. SmallInteger maxVal. SmallInteger maxVal + 1. (2 raisedTo: 63) - 1. (2 raisedTo: 63) negated. 1.5. -0.0. Float infinity. 1.0e300. ''. 'abc'.
		          (String with: (Character value: 233)). wide. #[  ]. #[ 0 1 255 ] }.
	db createFunction: 'echo' arguments: 1 do: [ :x | x ].
	db createFunction: 'classOf' arguments: 1 do: [ :x | x class name ].
	echoed := values collect: [ :each | db valueOf: 'SELECT echo(?)' with: { each } ].
	self assert: echoed equals: values.
	self assert: (echoed collect: [ :each | each class ]) equals: (values collect: [ :each | each class ]).
	self assert: (db valueOf: 'SELECT classOf(?)' with: { 'abc' }) equals: 'ByteString'.
	self assert: (db valueOf: 'SELECT classOf(?)' with: { #[ 1 ] }) equals: 'ByteArray'.
	self assert: (db valueOf: 'SELECT classOf(?)' with: { 1.0 }) equals: 'SmallFloat64'.
	answers := {
		           true. false. #sym. (Date year: 2026 month: 12 day: 6). (SQLiteUtf8 on: latin utf8Encoded). (3 @ 4). wide asSymbol }.
	db bindConverter: [ :point | point x printString , ',' , point y printString ] forClass: Point.
	db createFunction: 'answer' arguments: 1 do: [ :i | answers at: i ].
	self
		assert: ((1 to: answers size) collect: [ :i | db valueOf: 'SELECT answer(?)' with: { i } ])
		equals: { 1. 0. 'sym'. '2026-12-06'. latin. '3,4'. wide }.
	"the text mode of the rows is the one of the arguments"
	db currentLimits textMode: #utf8.
	self assert: (db valueOf: 'SELECT classOf(?)' with: { latin }) equals: 'ByteArray' utf8Encoded.
	db currentLimits textMode: #string.
	"any number of arguments: one Array"
	db createFunction: 'nargs' arguments: -1 do: [ :all | all size ].
	self assert: (db valueOf: 'SELECT nargs(1, ''two'', NULL, 4.0)') equals: 4.
	self assert: (db valueOf: 'SELECT nargs()') equals: 0
]

{ #category : 'tests' }
SQLiteCallbackTest >> testWindowFunction [
	"A window function over a sliding frame equals SQLite's sum(); 7 rows a batch, so that the accumulator of a partition spans batches (each batch is an operation of its own)"

	| frame want got |
	db createAggregate: 'wsum' arguments: 1 init: 0 step: [ :sum :x | sum + x ] inverse: [ :sum :x | sum - x ] value: [ :sum | sum ] final: [ :sum | sum ].
	db execute: 'CREATE TABLE w(p INTEGER, x INTEGER)'.
	db execute: 'INSERT INTO w WITH RECURSIVE c(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM c WHERE i < 300) SELECT i % 3, i * i FROM c'.
	db currentLimits rowsPerBatch: 7.
	frame := ' OVER (PARTITION BY p ORDER BY x ROWS BETWEEN 2 PRECEDING AND 1 FOLLOWING) FROM w ORDER BY p, x'.
	want := self values: 'SELECT p, x, sum(x)' , frame.
	got := self values: 'SELECT p, x, wsum(x)' , frame.
	self assert: got size equals: 300.
	self assert: got equals: want.
	"as a plain aggregate too"
	self assert: (db valueOf: 'SELECT wsum(x) FROM w') equals: (db valueOf: 'SELECT sum(x) FROM w')
]

{ #category : 'tests' }
SQLiteCallbackTest >> testResumeOfANonOperationIsRefused [
	"The kit's resume sent by hand with something that is not a CallbackKitOperation signals CallbackKitError (agy's review of workflow 5, cbkit A9: MessageNotUnderstood)"

	#( nil 42 ) do: [ :each |
		self should: [ SQLitePrimitives primCallbackResume: each answer: 1 ] raise: CallbackKitError ]
]
