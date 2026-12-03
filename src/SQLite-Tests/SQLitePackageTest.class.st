"
I test the packages themselves (I need no plugin): the class comments (Markdown, lists rather than tables), the names (the prefix `SQLite`, never `SQLite3`), the extension methods (each begins with `sqlite`: nothing of Pharo is replaced), undeclared variables, the style of the tests of nil, and the selectors of Pharo's regular expressions.

That last rule keeps the batteries image's smoke from hanging: `VMPrimitiveOverridesRegexTest>>imagePatterns` (vm-plugins-primitives.st) harvests as regular expressions the String literals of every method that refers to one of 17 selectors (`regexSelectors`, as `SystemNavigation>>allSendersOf:` finds them: sent, or named in a literal Array) and matches them with Pharo's regular expressions, which have no match limit. No method of sqlite.st may refer to them, so that no SQL, LIKE or GLOB literal of sqlite.st is ever taken for a pattern. This class names them only inside a String, which it splits at run time.
"
Class {
	#name : 'SQLitePackageTest',
	#superclass : 'SQLiteTestCase',
	#category : 'SQLite-Tests-Tests',
	#package : 'SQLite-Tests',
	#tag : 'Tests'
}

{ #category : 'helpers' }
SQLitePackageTest >> methods [
	^ self packages flatCollect: [ :each | each methods ]
]

{ #category : 'helpers' }
SQLitePackageTest >> ownClasses [
	^ self packages flatCollect: [ :each | each definedClasses ]
]

{ #category : 'helpers' }
SQLitePackageTest >> packages [
	^ #( 'SQLite' 'SQLite-Tests' 'SQLite-Benchmarks' ) select: [ :each | self packageOrganizer hasPackage: each ] thenCollect: [ :each |
		  self packageOrganizer packageNamed: each ]
]

{ #category : 'helpers' }
SQLitePackageTest >> regexSelectors [
	"The 17 selectors whose senders VMPrimitiveOverridesRegexTest>>imagePatterns (vm-plugins-primitives.st 6e47e53) harvests, made from a String so that this method refers to none of them"

	^ ('asRegex asRegexIgnoringCase matchesRegex: matchesRegexIgnoringCase: copyWithRegex:matchesReplacedWith: copyWithRegex:matchesTranslatedUsing: allRangesOfRegexMatches: regex:matchesDo: regex:matchesCollect: allRegexMatches: prefixMatchesRegex: prefixMatchesRegexIgnoringCase: forString: forString:ignoreCase: matchesIn: matchingRangesIn: search:'
		   substrings: ' ') collect: [ :each | each asSymbol ]
]

{ #category : 'tests' }
SQLitePackageTest >> testClassComments [
	"Every class has a comment, in Markdown without HTML, footnotes or tabs at the start, whose code spans are closed"

	self ownClasses do: [ :class |
		| comment |
		comment := class comment.
		self assert: (class hasComment and: [ comment isNotEmpty ]) description: class name , ' has no comment'.
		self deny: (comment beginsWith: 'Please comment') description: class name.
		self assert: comment first isSeparator not description: class name.
		self assert: (comment occurrencesOf: $`) even description: class name , ': a code span is not closed'.
		#( '[^' '<br' '<b>' '<p>' '<code' ) do: [ :each |
			self deny: (comment includesSubstring: each) description: class name , ': ' , each ] ]
]

{ #category : 'tests' }
SQLitePackageTest >> testClassNames [
	"The prefix SQLite, never SQLite3 (the classes of Pharo-SQLite3)"

	self ownClasses do: [ :class |
		self assert: ((class name beginsWith: 'SQLite') or: [ class name beginsWith: 'ManifestSQLite' ]) description: class name.
		self deny: (class name beginsWith: 'SQLite3') description: class name ]
]

{ #category : 'tests' }
SQLitePackageTest >> testCommentsHaveNoTables [
	"Lists, not tables: the Comment tab of Pharo draws tables badly"

	self ownClasses do: [ :class |
		class comment lines do: [ :line | self deny: (line trimLeft beginsWith: '|') description: class name , ': ' , line ] ]
]

{ #category : 'tests' }
SQLitePackageTest >> testExtensionsAreOurs [
	"Nothing of Pharo is overridden: an extension method begins with sqlite"

	| own |
	own := self ownClasses asIdentitySet.
	(self packages flatCollect: [ :each | each extensionMethods ]) do: [ :method |
		((own includes: method methodClass instanceSide) or: [ method selector beginsWith: 'sqlite' ]) ifFalse: [
			self fail: method printString ] ]
]

{ #category : 'tests' }
SQLitePackageTest >> testPharoProtocols [
	"What the packages rely on exists in this image (Pharo 12 to 15): Mutex>>tryEnterCritical:ifLocked: (the bounded wait for a connection; Mutex has no critical:ifLocked:), the FinalizationRegistry, the SessionManager, the semaphore wait with a timeout of the tests"

	self assert: (Mutex canUnderstand: #tryEnterCritical:ifLocked:).
	self assert: (FinalizationRegistry canUnderstand: #add:finalizer:).
	self assert: (FinalizationRegistry canUnderstand: #remove:ifAbsent:).
	self assert: (SessionManager canUnderstand: #registerUserClassNamed:).
	self assert: (SessionManager canUnderstand: #unregisterClassNamed:).
	self assert: (Semaphore canUnderstand: #waitTimeoutMilliseconds:).
	self assert: (Date class canUnderstand: #year:month:day:).
	self assert: (Time class canUnderstand: #hour:minute:second:nanoSecond:)
]

{ #category : 'tests' }
SQLitePackageTest >> testNilStyle [
	"nil is tested with ifNil: and ifNotNil:, never compared, and isNil and notNil do not choose a branch"

	self methods do: [ :method |
		method ast allChildren do: [ :node |
			(node class name endsWith: 'MessageNode') ifTrue: [
				(#( #ifTrue: #ifFalse: #ifTrue:ifFalse: #ifFalse:ifTrue: ) includes: node selector) ifTrue: [
					| receiver |
					receiver := node receiver.
					((receiver class name endsWith: 'MessageNode') and: [
						 (#( #isNil #notNil #isNotNil ) includes: receiver selector) or: [
							 (#( #== #= #~~ #~= ) includes: receiver selector) and: [ receiver arguments first sourceCode = 'nil' ] ] ])
						ifTrue: [ self fail: method printString , ': ' , node sourceCode ] ] ] ] ]
]

{ #category : 'tests' }
SQLitePackageTest >> testNoRegexSelectors [
	"No method of the packages refers to a selector of Pharo's regular expressions that the batteries smoke harvests (see my class comment)"

	| selectors |
	selectors := self regexSelectors.
	self assert: selectors size equals: 17.
	self methods do: [ :method |
		selectors do: [ :selector |
			self deny: (method refersToLiteral: selector) description: [ method printString , ' refers to ' , selector printString ] ] ]
]

{ #category : 'tests' }
SQLitePackageTest >> testNoRegexSendersInTheImage [
	"The harvest's own query finds no method of the packages: allSendersOf: of each selector (slower: the whole image)"

	| names |
	self class isSmall ifTrue: [ ^ self skip: 'the whole image is searched 17 times: too slow on WebAssembly (testNoRegexSelectors checks the same per method)' ].
	names := (self packages collect: [ :each | each name ]) asSet.
	self regexSelectors do: [ :selector |
		(SystemNavigation default allSendersOf: selector) do: [ :method |
			self deny: (names includes: method methodClass package name) description: [ method printString , ' refers to ' , selector printString ] ] ]
]

{ #category : 'tests' }
SQLitePackageTest >> testNoUndeclared [
	self methods do: [ :method | self deny: method usesUndeclareds description: [ method printString ] ]
]
