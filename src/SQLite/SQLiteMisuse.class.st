"
I am signalled for SQLite's result code 21 `SQLITE_MISUSE`, and for the plugin's statuses `-7` (the connection is the destination of a live backup: nothing was run) and `-10` (the statement was reset or bound again under its cursor), and for a second cursor on a statement that has one.
"
Class {
	#name : 'SQLiteMisuse',
	#superclass : 'SQLiteError',
	#category : 'SQLite-Errors',
	#package : 'SQLite',
	#tag : 'Errors'
}
