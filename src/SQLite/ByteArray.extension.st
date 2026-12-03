Extension { #name : 'ByteArray' }

{ #category : '*SQLite' }
ByteArray >> sqliteUtf8 [
	"Me, bound as UTF-8 TEXT instead of a BLOB"

	^ SQLiteUtf8 on: self
]
