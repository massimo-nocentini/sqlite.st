"
The baseline of SQLite (https://github.com/massimo-nocentini/sqlite.st): SQLite 3.54.1 (https://sqlite.org) for Pharo 12 to 15, with an API of its own, run in C by the `SQLitePlugin` of the VM (`plugins/SQLitePlugin` and `docs/SQLite.md` of https://github.com/massimo-nocentini/pharo-vm), which contains SQLite with FTS5, R*Tree, the math functions and the session extension.

## Groups

- `Core` (the package `SQLite`: the facade, connections, statements, cursors and rows, limits, values, the primitives and the errors);
- `Tests` (`SQLite-Tests`);
- `Benchmarks` (`SQLite-Benchmarks`: not loaded by default);
- `Callbacks` (`SQLite-Callbacks`: functions, aggregates and window functions, collations, an authorizer and a progress block written in Smalltalk, which SQLite runs through the callback kit of the VM: `SQLiteConnection>>#createFunction:arguments:do:` and the others of `SQLiteCallbacks`; not loaded by default);
- `CallbacksTests` (`SQLite-Callbacks-Tests`: `SQLiteCallbackTest`);
- `CallbacksBenchmarks` (`SQLite-Callbacks-Benchmarks`: `SQLiteCallbackBenchmark`, the cost of a function, a collation and an aggregate in Smalltalk);
- `default` loads `Core` and `Tests`.

## Dependencies

None for `Core`, `Tests` and `Benchmarks`: the packages need nothing but the stock images and, to open a database, a VM with the `SQLitePlugin`. Without the plugin they load, and everything that needs SQLite signals `SQLiteUnavailable`.

`Callbacks` needs the callback kit's image half already in the image: the group `Callbacks` of vm-plugins-primitives.st (https://github.com/massimo-nocentini/vm-plugins-primitives.st, package `CallbackKit`), as in the batteries image; the baseline does not load it, and nothing else of this repository depends on it. Where the plugin cannot call back (WebAssembly, a VM whose SQLitePlugin has no kit) the registrations signal `CallbackKitUnavailable` and the connections work as without the group.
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
			package: 'SQLite-Benchmarks' with: [ spec requires: #( 'SQLite' ) ];
			package: 'SQLite-Callbacks' with: [ spec requires: #( 'SQLite' ) ];
			package: 'SQLite-Callbacks-Tests' with: [ spec requires: #( 'SQLite-Callbacks' 'SQLite-Tests' ) ];
			package: 'SQLite-Callbacks-Benchmarks' with: [ spec requires: #( 'SQLite-Callbacks' ) ].
		spec
			group: 'Core' with: #( 'SQLite' );
			group: 'Tests' with: #( 'SQLite-Tests' );
			group: 'Benchmarks' with: #( 'SQLite-Benchmarks' );
			group: 'Callbacks' with: #( 'SQLite-Callbacks' );
			group: 'CallbacksTests' with: #( 'SQLite-Callbacks-Tests' );
			group: 'CallbacksBenchmarks' with: #( 'SQLite-Callbacks-Benchmarks' );
			group: 'default' with: #( 'Core' 'Tests' ) ]
]
