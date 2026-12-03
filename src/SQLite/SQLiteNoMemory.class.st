"
I am signalled for SQLite's result code 7 `SQLITE_NOMEM`: SQLite reached the hard heap limit of the plugin (`SQLite heapLimit`, 1 GiB natively and 64 MiB on WebAssembly by default) or the C heap is exhausted. The object memory of the image is another matter: it signals the stock `OutOfMemory`.
"
Class {
	#name : 'SQLiteNoMemory',
	#superclass : 'SQLiteError',
	#category : 'SQLite-Errors',
	#package : 'SQLite',
	#tag : 'Errors'
}
