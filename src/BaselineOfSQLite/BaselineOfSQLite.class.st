"
The baseline of SQLite (https://github.com/massimo-nocentini/sqlite.st): SQLite 3.54.1 (https://sqlite.org) for Pharo 12 to 15, with an API of its own, run in C by the `SQLitePlugin` of the VM (`plugins/SQLitePlugin` and `docs/SQLite.md` of https://github.com/massimo-nocentini/pharo-vm), which contains SQLite with FTS5, R*Tree, the math functions and the session extension.

## Groups

- `Core` (the package `SQLite`: the facade, connections, statements, cursors and rows, limits, values, the primitives and the errors);
- `Tests` (`SQLite-Tests`);
- `Benchmarks` (`SQLite-Benchmarks`: not loaded by default);
- `default` loads `Core` and `Tests`.

## Dependencies

None: the packages need nothing but the stock images and, to open a database, a VM with the `SQLitePlugin`. Without the plugin they load, and everything that needs SQLite signals `SQLiteUnavailable`.
"
Class {
	#name : 'BaselineOfSQLite',
	#superclass : 'BaselineOf',
	#category : 'BaselineOfSQLite',
	#package : 'BaselineOfSQLite'
}

{ #category : 'baselines' }
BaselineOfSQLite >> baseline: spec [
	<baseline>
	spec for: #common do: [
		spec
			package: 'SQLite';
			package: 'SQLite-Tests' with: [ spec requires: #( 'SQLite' ) ];
			package: 'SQLite-Benchmarks' with: [ spec requires: #( 'SQLite' ) ].
		spec
			group: 'Core' with: #( 'SQLite' );
			group: 'Tests' with: #( 'SQLite-Tests' );
			group: 'Benchmarks' with: #( 'SQLite-Benchmarks' );
			group: 'default' with: #( 'Core' 'Tests' ) ]
]
