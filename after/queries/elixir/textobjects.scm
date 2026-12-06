;; extends

; The plugin's Elixir query defines no @call and only matches the parameters
; of definitions. These patterns add both for ordinary calls.
; The grammar parses def, defmodule, if, case and the like as calls too.
; The #not-any-of? predicate excludes them.
; A predicate applies to the whole pattern, so each target kind (local call,
; remote call) has its own pattern.

; @call.outer: the whole call. @call.inner: the arguments without the parentheses.
(call
  target: ((identifier) @_name
    (#not-any-of? @_name
      "def" "defp" "defmacro" "defmacrop" "defn" "defnp" "defmodule" "defprotocol" "defimpl"
      "if" "unless" "case" "cond" "with" "for" "try" "receive" "quote"))
  (arguments
    (_)+ @call.inner)) @call.outer

(call
  target: (dot)
  (arguments
    (_)+ @call.inner)) @call.outer

; @parameter: each argument of a call, with its trailing comma in the outer range.
(call
  target: ((identifier) @_name
    (#not-any-of? @_name
      "def" "defp" "defmacro" "defmacrop" "defn" "defnp" "defmodule" "defprotocol" "defimpl"
      "if" "unless" "case" "cond" "with" "for" "try" "receive" "quote"))
  (arguments
    (_) @parameter.inner @parameter.outer
    .
    "," @parameter.outer))

(call
  target: ((identifier) @_name
    (#not-any-of? @_name
      "def" "defp" "defmacro" "defmacrop" "defn" "defnp" "defmodule" "defprotocol" "defimpl"
      "if" "unless" "case" "cond" "with" "for" "try" "receive" "quote"))
  (arguments
    ((_) @parameter.inner @parameter.outer) @parameter.outer
    .))

(call
  target: (dot)
  (arguments
    (_) @parameter.inner @parameter.outer
    .
    "," @parameter.outer))

(call
  target: (dot)
  (arguments
    ((_) @parameter.inner @parameter.outer) @parameter.outer
    .))
