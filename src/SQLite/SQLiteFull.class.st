"
I am signalled for SQLite's result code 13 `SQLITE_FULL`: the disk is full, or the database reached `max_page_count`. A single-row write that fails so inside a transaction makes SQLite roll the transaction back (`transactionRolledBack`).
"
Class {
	#name : 'SQLiteFull',
	#superclass : 'SQLiteError',
	#category : 'SQLite-Errors',
	#package : 'SQLite',
	#tag : 'Errors'
}
