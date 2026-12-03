"
I am signalled for SQLite's result code 19 `SQLITE_CONSTRAINT`. `kind` names the constraint from the extended code: `#check` 275, `#commitHook` 531, `#foreignKey` 787, `#function` 1043, `#notNull` 1299, `#primaryKey` 1555, `#trigger` 1811, `#unique` 2067, `#virtualTable` 2323, `#rowid` 2579, `#pinned` 2835, `#datatype` 3091, else `#other`.
"
Class {
	#name : 'SQLiteConstraintViolation',
	#superclass : 'SQLiteError',
	#category : 'SQLite-Errors',
	#package : 'SQLite',
	#tag : 'Errors'
}

{ #category : 'accessing' }
SQLiteConstraintViolation >> kind [
	"The constraint, from the extended code (see my class comment)"

	#( 275 #check 531 #commitHook 787 #foreignKey 1043 #function 1299 #notNull 1555 #primaryKey 1811 #trigger 2067 #unique 2323 #virtualTable 2579 #rowid 2835 #pinned 3091 #datatype )
		pairsDo: [ :each :name | each = extendedCode ifTrue: [ ^ name ] ].
	^ #other
]
