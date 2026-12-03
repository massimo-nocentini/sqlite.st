"
I am signalled for SQLite's result code 6 `SQLITE_LOCKED`: a conflict inside the connection itself, for example a `DROP TABLE` while a cursor of the same connection reads the table. I am a `SQLiteBusy` (same retry rules, `mustRollback` and `reason`, which is `#locked`), so that `on: SQLiteBusy` catches both.
"
Class {
	#name : 'SQLiteLocked',
	#superclass : 'SQLiteBusy',
	#category : 'SQLite-Errors',
	#package : 'SQLite',
	#tag : 'Errors'
}

{ #category : 'accessing' }
SQLiteLocked >> reason [
	^ reason ifNil: [ #locked ]
]
