"
I am the entry of the authorizer of the image in a `SQLiteCallbacks` registry. SQLite asks it while it prepares a statement (and prepares it again), after the plugin's own C authorizer, for what that one allows: my block gets the action (a Symbol of `actionNames`: `#read`, `#select`, `#insert`, `#update`, `#delete`, `#pragma`, `#function`, `#transaction`...), its two arguments (for `#read` and `#update` the table and the column; for `#function` nil and the function's name; Strings or nil), the database (`'main'`, `'temp'`...) and the trigger or view the access comes from (or nil); it may take fewer of them, the first ones. It answers `#ok`, `#ignore` (a column read answers NULL, a write is skipped) or `#deny` (the prepare fails with `SQLiteAuth`); any other answer denies.

The block may not use its connection (SQLite's rule: `SQLiteMisuse`).
"
Class {
	#name : 'SQLiteAuthorizerCallback',
	#superclass : 'Object',
	#instVars : [
		'block'
	],
	#category : 'SQLite-Callbacks',
	#package : 'SQLite-Callbacks'
}

{ #category : 'accessing' }
SQLiteAuthorizerCallback class >> actionAt: anInteger [
	"The Symbol of SQLite's action code anInteger (0 .. 33)"

	^ self actionNames at: anInteger + 1 ifAbsent: [ anInteger ]
]

{ #category : 'accessing' }
SQLiteAuthorizerCallback class >> actionNames [
	"SQLite's action codes 0 to 33 (SQLITE_COPY .. SQLITE_RECURSIVE), in their order"

	^ #( #copy #createIndex #createTable #createTempIndex #createTempTable #createTempTrigger #createTempView #createTrigger #createView #delete #dropIndex #dropTable #dropTempIndex #dropTempTable #dropTempTrigger #dropTempView #dropTrigger #dropView #insert #pragma #read #select #transaction #update #attach #detach #alterTable #reindex #analyze #createVtable #dropVtable #function #savepoint #recursive )
]

{ #category : 'instance creation' }
SQLiteAuthorizerCallback class >> block: aBlock [

	^ self new setBlock: aBlock
]

{ #category : 'accessing' }
SQLiteAuthorizerCallback >> block [

	^ block
]

{ #category : 'initialization' }
SQLiteAuthorizerCallback >> setBlock: aBlock [

	block := aBlock
]

{ #category : 'evaluating' }
SQLiteAuthorizerCallback >> valueWithArguments: request [
	"SQLite's request {action code. arg1. arg2. database. trigger or view}: 0 ok, 1 deny or 2 ignore"

	| values answer |
	values := request copy.
	values at: 1 put: (self class actionAt: request first).
	answer := block numArgs < 5
		          ifTrue: [ block valueWithArguments: (values first: block numArgs) ]
		          ifFalse: [ block valueWithArguments: values ].
	answer == #ok ifTrue: [ ^ 0 ].
	answer == #ignore ifTrue: [ ^ 2 ].
	^ 1
]
