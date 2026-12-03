"
I am signalled for SQLite's result code 23 `SQLITE_AUTH`: the authorizer of the plugin denied the statement at prepare: the pragmas `hard_heap_limit`, `soft_heap_limit`, `mmap_size` and `writable_schema`, an `ATTACH` of a `file:` URI that chooses a refused VFS or `nolock=1`, and an `ATTACH` of a file before `allowAttach:`.
"
Class {
	#name : 'SQLiteAuth',
	#superclass : 'SQLiteError',
	#category : 'SQLite-Errors',
	#package : 'SQLite',
	#tag : 'Errors'
}
