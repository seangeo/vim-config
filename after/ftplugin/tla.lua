-- TLA+ buffer settings, Unicode conceal, and SANY/TLC key mappings (see lua/tlaplus.lua)
local bufnr = vim.api.nvim_get_current_buf()

vim.bo.commentstring = "\\* %s"
-- Block comments (* ... *) continue with " * " on Enter. Line comments \* continue with "\* ".
vim.bo.comments = "s1:(*,mb:*,ex:*),b:\\*"
vim.opt_local.formatoptions:append("r")
vim.opt_local.formatoptions:append("o")

-- Typing "*" inside an auto-paired "()" opens a block comment: "(|)" becomes "(* | *)".
vim.keymap.set("i", "*", function()
  local col = vim.api.nvim_win_get_cursor(0)[2]
  local line = vim.api.nvim_get_current_line()
  if line:sub(col, col + 1) == "()" then
    return "*  *" .. vim.keycode("<Left><Left>")
  end
  return "*"
end, { buffer = bufnr, expr = true, replace_keycodes = false, desc = "TLA+ open block comment" })

-- Enter inside "(* | *)" leaves the closing "*)" glued to the new " * " line. Move it to its
-- own line: the cursor line becomes " * |" and the next line " *)".
vim.api.nvim_create_autocmd("TextChangedI", {
  buffer = bufnr,
  callback = function()
    local row, col = unpack(vim.api.nvim_win_get_cursor(0))
    local line = vim.api.nvim_get_current_line()
    local lead = line:match("^%s*%*%s")
    if lead and #lead == col and line:sub(col + 1) == "*)" then
      vim.api.nvim_buf_set_lines(0, row - 1, row, false, { lead, line:match("^%s*") .. "*)" })
      vim.api.nvim_win_set_cursor(0, { row, #lead })
    end
  end,
})
vim.bo.expandtab = true
vim.bo.shiftwidth = 2
vim.bo.softtabstop = 2

-- ASCII operators are shown as math symbols by conceal rules in queries/tlaplus/highlights.scm.
-- The file stays ASCII. The cursor line is revealed so editing and alignment stay readable.
vim.wo.conceallevel = 2
vim.wo.concealcursor = ""

local map = function(lhs, rhs, desc)
  vim.keymap.set("n", lhs, rhs, { buffer = bufnr, silent = true, desc = desc })
end

map("<leader>ru", function()
  vim.wo.conceallevel = vim.wo.conceallevel == 0 and 2 or 0
end, "TLA+ toggle Unicode conceal")
map("<leader>rs", function()
  require("tlaplus").check(bufnr)
end, "TLA+ SANY check")
map("<leader>rt", function()
  require("tlaplus").tlc(bufnr)
end, "TLA+ run TLC")

map("<leader>rc", function()
  require("tlaplus").tlc(bufnr, { "-coverage", "1" })
end, "TLA+ run TLC with coverage")
map("<leader>rg", function()
  require("tlaplus_cfg").generate(bufnr)
end, "TLA+ generate .cfg")

-- Typeset the module to Foo.pdf next to the file (see M.pdf). Needs LaTeX (BasicTeX).
map("<leader>rp", function()
  require("tlaplus").pdf(bufnr)
end, "TLA+ generate PDF")
map("<leader>rP", function()
  require("tlaplus").pdf(bufnr, { open = true })
end, "TLA+ generate PDF and open it")
vim.api.nvim_buf_create_user_command(bufnr, "TLAPdf", function(opts)
  require("tlaplus").pdf(bufnr, { open = opts.bang })
end, { bang = true, desc = "Typeset this module to Foo.pdf; ! also opens it" })

-- Headings in the PDF: toggle bold (or larger bold) on the comment line under the cursor,
-- using TLATeX's `^ ... ^' LaTeX escape (see M.heading).
map("<leader>rh", function()
  require("tlaplus").heading(bufnr)
end, "TLA+ toggle bold heading (PDF)")
map("<leader>rH", function()
  require("tlaplus").heading(bufnr, nil, true)
end, "TLA+ toggle larger bold heading (PDF)")

-- Boxed comments (see M.box). Width is 77 unless b:tla_box_width is set.
map("<leader>rb", function()
  require("tlaplus").box_range(bufnr, vim.fn.line("."))
end, "TLA+ box comment (blank line: rule)")
vim.keymap.set("x", "<leader>rb", function()
  local first, last = vim.fn.line("v"), vim.fn.line(".")
  if first > last then
    first, last = last, first
  end
  vim.api.nvim_feedkeys(vim.keycode("<Esc>"), "nx", false)
  require("tlaplus").box_range(bufnr, first, last)
end, { buffer = bufnr, silent = true, desc = "TLA+ box selected lines" })
vim.api.nvim_buf_create_user_command(bufnr, "TLABox", function(opts)
  local width = tonumber(opts.args)
  if opts.range > 0 then
    require("tlaplus").box_range(bufnr, opts.line1, opts.line2, width)
  else
    require("tlaplus").box_range(bufnr, vim.fn.line("."), nil, width)
  end
end, { nargs = "?", range = true, desc = "Box lines as a Lamport-style comment, e.g. :TLABox 70" })

-- Evaluate an expression in this module's context, without saving (see M.eval).
map("<leader>te", function()
  vim.ui.input({ prompt = "TLA+ expression: " }, function(expr)
    require("tlaplus").eval_and_show(bufnr, expr)
  end)
end, "TLA+ evaluate expression")
vim.keymap.set("x", "<leader>te", function()
  local region = vim.fn.getregion(vim.fn.getpos("v"), vim.fn.getpos("."), { type = vim.fn.mode() })
  vim.api.nvim_feedkeys(vim.keycode("<Esc>"), "nx", false)
  require("tlaplus").eval_and_show(bufnr, table.concat(region, "\n"))
end, { buffer = bufnr, silent = true, desc = "TLA+ evaluate selection" })
vim.api.nvim_buf_create_user_command(bufnr, "TLAEval", function(opts)
  require("tlaplus").eval_and_show(bufnr, opts.args)
end, { nargs = "+", desc = "Evaluate a TLA+ expression in this module" })

vim.api.nvim_buf_create_user_command(bufnr, "TLACfg", function()
  require("tlaplus_cfg").generate(bufnr)
end, { desc = "Generate Foo.cfg for this module" })

vim.api.nvim_buf_create_user_command(bufnr, "TLC", function(opts)
  require("tlaplus").tlc(bufnr, opts.fargs)
end, { nargs = "*", desc = "Run TLC on this module, e.g. :TLC -deadlock" })

vim.api.nvim_create_autocmd("BufWritePost", {
  buffer = bufnr,
  callback = function()
    require("tlaplus").check(bufnr)
  end,
})
