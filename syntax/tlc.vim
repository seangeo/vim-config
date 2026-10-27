" TLC model checker output (the [TLC] window, see lua/tlaplus.lua)
if exists("b:current_syntax")
  finish
endif

syntax match tlcError /^Error:.*/
syntax match tlcState /^\%(State \d\+\|Back to state \d\+\):.*/
syntax match tlcVar /^\%(\/\\ \)\=\zs[A-Za-z_][A-Za-z0-9_]*\ze = /
syntax match tlcOk /^Model checking completed\..*/
syntax match tlcStats /^\%(\d\+ states generated\|The depth\|The average\|Finished\).*/

highlight default link tlcError ErrorMsg
highlight default link tlcState Title
highlight default link tlcVar Identifier
highlight default link tlcOk String
highlight default link tlcStats Comment

let b:current_syntax = "tlc"
