Extension { #name : 'SQLiteConnection' }

{ #category : '*SQLite-Callbacks' }
SQLiteConnection >> authorizer: aBlockOrNil [
	"Make aBlockOrNil my authorizer (nil removes it): SQLite asks it while it prepares a statement, after the plugin's own authorizer, for each table, column, function, pragma... that the statement uses (SQLiteAuthorizerCallback): [ :action :arg1 :arg2 :database :triggerOrView | #ok, #ignore or #deny ]. The statements prepared before are authorized again at their next step. Signal CallbackKitUnavailable where the plugin cannot call back (WebAssembly)"

	self withCallbacksDo: [ :blocks | blocks authorizer: aBlockOrNil ]
]

{ #category : '*SQLite-Callbacks' }
SQLiteConnection >> checkCallbackBlock: aBlock arguments: anInteger [
	"Signal SQLiteArgumentError when aBlock is a block that does not take anInteger arguments"

	aBlock ifNil: [ ^ SQLiteArgumentError signal: 'a block is needed' value: aBlock ].
	(aBlock isBlock and: [ aBlock numArgs ~= anInteger ]) ifTrue: [
		^ SQLiteArgumentError signal: 'the block takes ' , aBlock numArgs printString , ' arguments, not ' , anInteger printString value: aBlock ]
]

{ #category : '*SQLite-Callbacks' }
SQLiteConnection >> checkFunctionArity: anInteger [

	(anInteger isInteger and: [ anInteger between: -1 and: 1000 ]) ifFalse: [
		^ SQLiteArgumentError signal: 'the arguments of a function are -1 (any number) to 1000' value: anInteger ]
]

{ #category : '*SQLite-Callbacks' }
SQLiteConnection >> createAggregate: aName arguments: anInteger flags: flagSymbols init: anObject step: stepBlock inverse: inverseBlockOrNil value: valueBlockOrNil final: finalBlock [
	"Make the aggregate SQL function aName of anInteger arguments (-1: any number, passed as one Array); a window function when inverseBlockOrNil and valueBlockOrNil are given (both or neither). For each group: the accumulator starts as anObject (a block without argument is evaluated, once per group: the form for a mutable accumulator); stepBlock (and inverseBlock, which removes a row from a window frame) takes the accumulator and the arguments and answers the new accumulator; valueBlock (the current value of a window) and finalBlock (the end of the group) take the accumulator and answer the result. When the statement ends abnormally (a timeout, the progress block's false, a failed block, a close of its operation, a bad UTF-8 row in #strict mode) finalBlock is not evaluated; when SQLite itself stops the statement with an SQL error (an integer overflow...), it evaluates finalBlock while it halts, before the error reaches the image, and an error finalBlock raises then is the one signalled. The flags are those of createFunction:arguments:flags:do:"

	| arguments |
	self checkFunctionArity: anInteger.
	arguments := anInteger = -1
		             ifTrue: [ 2 ]
		             ifFalse: [ anInteger + 1 ].
	self checkCallbackBlock: stepBlock arguments: arguments.
	self checkCallbackBlock: finalBlock arguments: 1.
	inverseBlockOrNil isNil = valueBlockOrNil isNil ifFalse: [
		^ SQLiteArgumentError signal: 'a window function needs both an inverse and a value block' value: aName ].
	inverseBlockOrNil ifNotNil: [
		self checkCallbackBlock: inverseBlockOrNil arguments: arguments.
		self checkCallbackBlock: valueBlockOrNil arguments: 1 ].
	self withCallbacksDo: [ :blocks |
		blocks
			function: aName
			arguments: anInteger
			flags: flagSymbols
			kind: (inverseBlockOrNil
					 ifNil: [ 1 ]
					 ifNotNil: [ 2 ])
			callback: (SQLiteAggregateCallback
					 arguments: anInteger
					 init: anObject
					 step: stepBlock
					 inverse: inverseBlockOrNil
					 value: valueBlockOrNil
					 final: finalBlock
					 callbacks: blocks) ]
]

{ #category : '*SQLite-Callbacks' }
SQLiteConnection >> createAggregate: aName arguments: anInteger init: anObject step: stepBlock final: finalBlock [
	"Make the aggregate SQL function aName (see createAggregate:arguments:flags:init:step:inverse:value:final:), for example a sum: createAggregate: 'mysum' arguments: 1 init: 0 step: [ :sum :x | sum + x ] final: [ :sum | sum ]"

	self
		createAggregate: aName
		arguments: anInteger
		flags: #(  )
		init: anObject
		step: stepBlock
		inverse: nil
		value: nil
		final: finalBlock
]

{ #category : '*SQLite-Callbacks' }
SQLiteConnection >> createAggregate: aName arguments: anInteger init: anObject step: stepBlock inverse: inverseBlock value: valueBlock final: finalBlock [
	"Make the window function aName (see createAggregate:arguments:flags:init:step:inverse:value:final:), usable as an aggregate and with OVER"

	self
		createAggregate: aName
		arguments: anInteger
		flags: #(  )
		init: anObject
		step: stepBlock
		inverse: inverseBlock
		value: valueBlock
		final: finalBlock
]

{ #category : '*SQLite-Callbacks' }
SQLiteConnection >> createCollation: aName do: aBlock [
	"Make aBlock the collation aName: [ :a :b | an Integer, negative, 0 or positive when a sorts before, with or after b ] (two Strings). SQLite compares with it in ORDER BY, GROUP BY, DISTINCT, indexes and comparisons with COLLATE aName. When the block fails, the error reaches the caller; SQLite cannot take a failure, so the comparisons left answer 0 and the statement is stopped (inside the sorter of an ORDER BY, by sqlite3_interrupt, which stops every running statement of the connection), and a transaction in which it wrote cannot commit. To sort the rows of a plain ORDER BY, sorting them in the image is faster"

	self checkCallbackBlock: aBlock arguments: 2.
	self withCallbacksDo: [ :blocks | blocks collation: aName block: aBlock ]
]

{ #category : '*SQLite-Callbacks' }
SQLiteConnection >> createFunction: aName arguments: anInteger do: aBlock [
	"Make aBlock the SQL function aName of anInteger arguments (see createFunction:arguments:flags:do:), for example createFunction: 'twice' arguments: 1 do: [ :x | x * 2 ]"

	self createFunction: aName arguments: anInteger flags: #(  ) do: aBlock
]

{ #category : '*SQLite-Callbacks' }
SQLiteConnection >> createFunction: aName arguments: anInteger flags: flagSymbols do: aBlock [
	"Make aBlock the SQL function aName of anInteger arguments (-1: any number, passed to aBlock as one Array). SQLite calls it while it runs a statement, in the process that runs it, with the arguments (nil, Integers, Floats, Strings, ByteArrays: as the rows come in the connection's text mode); its answer is taken as a parameter is bound (nil, Booleans, Integers of 64 bits, Floats, Strings, ByteArrays, dates and times, SQLiteUtf8, my converters). An error of aBlock reaches the caller as it is, and the statement is abandoned. flagSymbols: #deterministic (the same arguments always give the same answer: SQLite may use it in an index and call it less), #innocuous (it may be called from the schema: views, triggers, CHECK constraints, indexes; without it they cannot call it, so that a database from elsewhere cannot run image code). The functions run when a batch is fetched, up to a batch of rows ahead of the rows read; the plugin's own instr, replace, trim, ltrim, rtrim and unhex cannot be replaced. Signal CallbackKitUnavailable where the plugin cannot call back (WebAssembly)"

	self checkFunctionArity: anInteger.
	self checkCallbackBlock: aBlock arguments: (anInteger = -1
			 ifTrue: [ 1 ]
			 ifFalse: [ anInteger ]).
	self withCallbacksDo: [ :blocks |
		blocks
			function: aName
			arguments: anInteger
			flags: flagSymbols
			kind: 0
			callback: (SQLiteFunctionCallback block: aBlock arguments: anInteger callbacks: blocks) ]
]

{ #category : '*SQLite-Callbacks' }
SQLiteConnection >> hasCallbackFunction: aName arguments: anInteger [
	"Whether a function aName of anInteger arguments of the image is registered on me"

	^ callbacks notNil and: [ callbacks includesFunction: aName arguments: anInteger ]
]

{ #category : '*SQLite-Callbacks' }
SQLiteConnection >> progressEvery: aDurationOrMilliseconds do: aBlockOrNil [
	"Make aBlockOrNil my progress block (nil removes it): while a statement runs, SQLite asks it at most once per aDurationOrMilliseconds of SQLite's time (the time of the image's blocks is not counted), with the time the statement has spent in SQLite (a Duration); false stops the statement (SQLiteInterrupted), anything else lets it go on. Signal CallbackKitUnavailable where the plugin cannot call back (WebAssembly)"

	| milliseconds |
	milliseconds := aDurationOrMilliseconds isInteger
		                ifTrue: [ aDurationOrMilliseconds ]
		                ifFalse: [ aDurationOrMilliseconds asMilliSeconds ].
	(milliseconds isInteger and: [ milliseconds between: 1 and: 16r7FFFFFFF ]) ifFalse: [
		^ SQLiteArgumentError signal: 'the period of a progress block is 1 ms to 2 raisedTo: 31 ms' value: aDurationOrMilliseconds ].
	aBlockOrNil ifNotNil: [
		(aBlockOrNil isBlock and: [ aBlockOrNil numArgs > 1 ]) ifTrue: [
			^ SQLiteArgumentError signal: 'a progress block takes the elapsed time or nothing' value: aBlockOrNil ] ].
	self withCallbacksDo: [ :blocks | blocks progressEvery: milliseconds do: aBlockOrNil ]
]

{ #category : '*SQLite-Callbacks' }
SQLiteConnection >> removeCollation: aName [
	"Remove the collation aName of the image; answer whether there was one"

	^ self withCallbacksDo: [ :blocks | blocks removeCollation: aName ]
]

{ #category : '*SQLite-Callbacks' }
SQLiteConnection >> removeFunction: aName arguments: anInteger [
	"Remove the function (scalar, aggregate or window) aName of anInteger arguments of the image; answer whether there was one"

	^ self withCallbacksDo: [ :blocks | blocks removeFunction: aName arguments: anInteger ]
]

{ #category : '*SQLite-Callbacks' }
SQLiteConnection >> withCallbacksDo: aBlock [
	"Inside critical: evaluate aBlock with my SQLiteCallbacks (made now when I have none); when no block is left registered and no operation runs, drop it, so that my statements run without the callback kit again"

	^ self critical: [
		  | blocks |
		  self checkUsable.
		  blocks := callbacks ifNil: [ SQLiteCallbacks on: self ].
		  [
		  | answer |
		  answer := aBlock value: blocks.
		  blocks isEmpty ifFalse: [ callbacks := blocks ].
		  answer ] ensure: [ (blocks isEmpty and: [ blocks hasRunningOperations not ]) ifTrue: [ callbacks := nil ] ] ]
]
