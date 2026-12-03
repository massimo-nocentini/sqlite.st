"
I am signalled for SQLite's result codes 11 `SQLITE_CORRUPT` (the database file is malformed) and 26 `SQLITE_NOTADB` (the file is not a database). `SQLite openUntrusted:` signals me when `PRAGMA quick_check` does not answer `ok`.
"
Class {
	#name : 'SQLiteCorrupt',
	#superclass : 'SQLiteError',
	#category : 'SQLite-Errors',
	#package : 'SQLite',
	#tag : 'Errors'
}
