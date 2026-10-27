" TLC model config (.cfg next to a .tla module)
if exists("b:current_syntax")
  finish
endif

syntax keyword tlacfgKeyword SPECIFICATION INIT NEXT INVARIANT INVARIANTS PROPERTY PROPERTIES
syntax keyword tlacfgKeyword CONSTANT CONSTANTS CONSTRAINT CONSTRAINTS ACTION_CONSTRAINT
syntax keyword tlacfgKeyword ACTION_CONSTRAINTS SYMMETRY VIEW ALIAS POSTCONDITION CHECK_DEADLOCK
syntax match tlacfgOperator /<-\|=/
syntax match tlacfgComment /\\\*.*$/
syntax region tlacfgComment start=/(\*/ end=/\*)/

highlight default link tlacfgKeyword Keyword
highlight default link tlacfgOperator Operator
highlight default link tlacfgComment Comment

let b:current_syntax = "tlacfg"
