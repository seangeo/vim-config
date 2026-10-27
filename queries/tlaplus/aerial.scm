(module
  name: (identifier) @name
  (#set! "kind" "Module")) @symbol

(operator_definition
  name: (_) @name
  (#set! "kind" "Function")) @symbol

(function_definition
  name: (identifier) @name
  (#set! "kind" "Function")) @symbol

(theorem
  name: (identifier) @name
  (#set! "kind" "Function")) @symbol

; Comments are candidates for outline headings. lua/tlaplus_aerial.lua keeps the ones
; marked as bold or larger headings (see M.heading in lua/tlaplus.lua) and drops the rest.
((block_comment) @name @symbol
  (#set! "kind" "Namespace"))

((comment) @name @symbol
  (#set! "kind" "Namespace"))
