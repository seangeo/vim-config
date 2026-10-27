-- TLA+ tooling: SANY diagnostics and a TLC runner.
-- Java and tla2tools.jar come from the global mise config (java, github:tlaplus/tlaplus,
-- and the `tlc` mise task).
local M = {}

local severity = vim.diagnostic.severity
local ns = vim.api.nvim_create_namespace("tlaplus_sany")
local trace_ns = vim.api.nvim_create_namespace("tlaplus_trace")

local cov_ns = vim.api.nvim_create_namespace("tlaplus_coverage")
local cov_diag_ns = vim.api.nvim_create_namespace("tlaplus_coverage_diag")

vim.api.nvim_set_hl(0, "TlcCoverage", { link = "Comment", default = true })
vim.api.nvim_set_hl(0, "TlcUnchanged", { link = "Comment", default = true })
vim.api.nvim_set_hl(0, "TlcChanged", { bold = true, default = true })

local function mise(args)
  local cmd = { vim.fn.exepath("mise") ~= "" and vim.fn.exepath("mise") or "mise" }
  vim.list_extend(cmd, args)
  return cmd
end

local jar_path
local function jar()
  if not jar_path then
    local res = vim.system(mise({ "where", "github:tlaplus/tlaplus" }), { text = true }):wait()
    if res.code ~= 0 then
      error("mise could not find github:tlaplus/tlaplus: " .. vim.trim(res.stderr or ""))
    end
    jar_path = vim.trim(res.stdout) .. "/tla2tools.jar"
  end
  return jar_path
end

-- Parse SANY output (also embedded in TLC output) and TLC trace state lines.
-- Returns items: { file, lnum, col, end_lnum, end_col, text, severity, state }
-- with 1-based positions. `dir` resolves "of module Foo" to dir/Foo.tla.
function M.parse(lines, dir)
  local items = {}
  local parsing_file
  local sev = severity.ERROR
  local cur

  local function flush()
    if cur and #cur.msg > 0 then
      cur.text = table.concat(cur.msg, " ")
      cur.msg = nil
      table.insert(items, cur)
    end
    cur = nil
  end

  for _, line in ipairs(lines) do
    local file = line:match("^Parsing file (.+)")
    local pl, pc = line:match("^Encountered .- at line (%d+), column (%d+)")
    if not pl then
      pl, pc = line:match("^Lexical error at line (%d+), column (%d+)")
    end
    local l1, c1, l2, c2, mod = line:match("^line (%d+), col (%d+) to line (%d+), col (%d+) of module (%S+)")
    local sn, sl1, sc1, sl2, sc2, smod =
      line:match("^State (%d+): <.- line (%d+), col (%d+) to line (%d+), col (%d+) of module (%S+)>")

    if file then
      flush()
      parsing_file = vim.trim(file)
    elseif pl then
      flush()
      table.insert(items, {
        file = parsing_file,
        lnum = tonumber(pl),
        col = tonumber(pc),
        end_lnum = tonumber(pl),
        end_col = tonumber(pc),
        text = vim.trim(line),
        severity = severity.ERROR,
      })
    elseif line:match("^%*%*%* Errors") then
      flush()
      sev = severity.ERROR
    elseif line:match("^%*%*%* Warnings") then
      flush()
      sev = severity.WARN
    elseif mod then
      flush()
      cur = {
        file = dir .. "/" .. mod .. ".tla",
        lnum = tonumber(l1),
        col = tonumber(c1),
        end_lnum = tonumber(l2),
        end_col = tonumber(c2),
        msg = {},
        severity = sev,
      }
    elseif sn then
      flush()
      table.insert(items, {
        file = dir .. "/" .. smod .. ".tla",
        lnum = tonumber(sl1),
        col = tonumber(sc1),
        end_lnum = tonumber(sl2),
        end_col = tonumber(sc2),
        text = vim.trim(line),
        severity = severity.INFO,
        state = true,
      })
    elseif cur then
      if line:match("%S") then
        table.insert(cur.msg, vim.trim(line))
      elseif #cur.msg > 0 then
        flush()
      end
    end
  end
  flush()
  return items
end

-- One-line verdict for TLC output: returns text, ok. nil while there is no verdict yet.
function M.summarize(lines)
  local err, depth, distinct, completed
  local trace_len
  for _, line in ipairs(lines) do
    local n = line:match("^State (%d+):")
    if n then
      trace_len = tonumber(n)
    end
    local e = line:match("^Error: (.+)")
    if e and not err and not e:match("behavior") then
      err = e:gsub("%.$", "")
    end
    if line:match("^Model checking completed%. No error") then
      completed = true
    end
    distinct = line:match("^[%d,]+ states generated, ([%d,]+) distinct states found") or distinct
    depth = line:match("^The depth of the complete state graph search is (%d+)") or depth
  end
  if err then
    return "✗ " .. err .. (trace_len and (" (trace of " .. trace_len .. " states)") or ""), false
  elseif completed then
    return "✓ No error: " .. (distinct or "?") .. " distinct states, depth " .. (depth or "?"), true
  end
end

-- Dim variables that did not change since the previous state of a TLC trace, bold the ones
-- that did, and show the previous value at the end of changed variables' first line.
function M.annotate_trace(buf)
  vim.api.nvim_buf_clear_namespace(buf, trace_ns, 0, -1)
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local states, cur, var = {}, nil, nil
  for i, line in ipairs(lines) do
    if line:match("^State %d+:") then
      cur, var = { vars = {} }, nil
      table.insert(states, cur)
    elseif line:match("^Back to state") or line == "" then
      cur, var = nil, nil
    elseif cur then
      -- several variables print as "/\ name = value", a single one as "name = value"
      local name, rest = line:match("^/\\ ([%a_][%w_]*) = (.*)$")
      if not name then
        name, rest = line:match("^([%a_][%w_]*) = (.*)$")
      end
      if name then
        var = { first = i, last = i, text = rest }
        cur.vars[name] = var
      elseif var then
        var.last = i
        var.text = var.text .. "\n" .. line
      end
    end
  end

  local function mark(var, group)
    for l = var.first, var.last do
      vim.api.nvim_buf_set_extmark(buf, trace_ns, l - 1, 0, {
        end_row = l - 1,
        end_col = #lines[l],
        hl_group = group,
        priority = 200,
      })
    end
  end

  for s = 2, #states do
    for name, var in pairs(states[s].vars) do
      local before = states[s - 1].vars[name]
      if before and before.text == var.text then
        mark(var, "TlcUnchanged")
      elseif before then
        mark(var, "TlcChanged")
        local old = before.text:gsub("%s*\n%s*", " ")
        if #old > 60 then
          old = old:sub(1, 57) .. "..."
        end
        vim.api.nvim_buf_set_extmark(buf, trace_ns, var.first - 1, 0, {
          virt_text = { { "   ← was " .. old, "TlcUnchanged" } },
        })
      end
    end
  end
end

local function number(s)
  return tonumber((s:gsub(",", "")))
end

-- Parse the last coverage report in TLC output (-coverage). Returns:
--   actions: { name, file, lnum, col, end_lnum, end_col, distinct, generated }
--   zeros:   { file, lnum, col, end_lnum, end_col, text } for actions that never fire and
--            subexpressions that were never evaluated
-- An action prints as "<Name line ...>: new_distinct:total_generated". For an action with
-- several disjuncts the header repeats, with the disjunct's span in parentheses.
function M.parse_coverage(lines, dir)
  local actions, zeros, in_block = {}, {}, false
  for _, line in ipairs(lines) do
    if line:match("^The coverage statistics") then
      actions, zeros, in_block = {}, {}, true
    elseif line:match("^End of statistics") then
      in_block = false
    elseif in_block then
      local name, l1, c1, l2, c2, mod, extra, distinct, generated = line:match(
        "^<(%S+) line (%d+), col (%d+) to line (%d+), col (%d+) of module (%S+)(.-)>: ([%d,]+):([%d,]+)%s*$"
      )
      if name then
        local a, b, c, d = extra:match("%((%d+) (%d+) (%d+) (%d+)%)")
        local action = {
          name = name,
          file = dir .. "/" .. mod .. ".tla",
          lnum = tonumber(a or l1),
          col = tonumber(b or c1),
          end_lnum = tonumber(c or l2),
          end_col = tonumber(d or c2),
          distinct = number(distinct),
          generated = number(generated),
        }
        table.insert(actions, action)
        if action.generated == 0 then
          table.insert(zeros, vim.tbl_extend("force", action, { text = "action " .. name .. " never fires" }))
        end
      else
        local s1, sc1, s2, sc2, smod, count =
          line:match("^%s*|*line (%d+), col (%d+) to line (%d+), col (%d+) of module (%S+): ([%d,]+)%s*$")
        if s1 and number(count) == 0 then
          table.insert(zeros, {
            file = dir .. "/" .. smod .. ".tla",
            lnum = tonumber(s1),
            col = tonumber(sc1),
            end_lnum = tonumber(s2),
            end_col = tonumber(sc2),
            text = "never evaluated",
          })
        end
      end
    end
  end
  return actions, zeros
end

local covered = {}

local function clear_coverage()
  for buf in pairs(covered) do
    if vim.api.nvim_buf_is_valid(buf) then
      vim.api.nvim_buf_clear_namespace(buf, cov_ns, 0, -1)
      vim.diagnostic.reset(cov_diag_ns, buf)
    end
  end
  covered = {}
end

local function loaded_buffer(file)
  local buf = vim.fn.bufnr(file)
  if buf ~= -1 and vim.api.nvim_buf_is_loaded(buf) then
    return buf
  end
end

-- Annotate loaded modules with the coverage in `lines`: per-action counts as virtual text and
-- a warning for anything that never ran. Returns the zero-coverage items.
function M.show_coverage(lines, dir)
  local actions, zeros = M.parse_coverage(lines, dir)
  for _, action in ipairs(actions) do
    local buf = loaded_buffer(action.file)
    if buf and action.lnum <= vim.api.nvim_buf_line_count(buf) then
      covered[buf] = true
      vim.api.nvim_buf_set_extmark(buf, cov_ns, action.lnum - 1, 0, {
        virt_text = {
          {
            string.format("   %s: %d new / %d generated", action.name, action.distinct, action.generated),
            action.generated == 0 and "DiagnosticWarn" or "TlcCoverage",
          },
        },
      })
    end
  end
  local by_buf = {}
  for _, zero in ipairs(zeros) do
    local buf = loaded_buffer(zero.file)
    if buf then
      by_buf[buf] = by_buf[buf] or {}
      table.insert(by_buf[buf], {
        lnum = zero.lnum - 1,
        col = zero.col - 1,
        end_lnum = zero.end_lnum - 1,
        end_col = zero.end_col,
        severity = severity.WARN,
        message = zero.text,
        source = "TLC coverage",
      })
    end
  end
  for buf, diagnostics in pairs(by_buf) do
    covered[buf] = true
    vim.diagnostic.set(cov_diag_ns, buf, diagnostics)
  end
  return zeros
end

-- Fold each trace state in the TLC output window.
function M.foldexpr()
  local line = vim.fn.getline(vim.v.lnum)
  if line:match("^State %d+:") or line:match("^Back to state") then
    return ">1"
  elseif
    line:match("^Error:")
    or line:match("^%d+ states generated")
    or line:match("^Finished")
    or line:match("^Model checking completed")
  then
    return "0"
  end
  return "="
end

local function realpath(path)
  return path and (vim.uv.fs_realpath(path) or path)
end

-- Run SANY on the buffer's file and publish the result as diagnostics.
function M.check(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local file = vim.api.nvim_buf_get_name(bufnr)
  local dir = vim.fs.dirname(file)
  local ok, err = pcall(function()
    vim.system(
      mise({ "exec", "--", "java", "-cp", jar(), "tla2sany.SANY", file }),
      { cwd = dir, text = true },
      function(res)
        vim.schedule(function()
          if not vim.api.nvim_buf_is_valid(bufnr) then
            return
          end
          local real = realpath(file)
          local diagnostics = {}
          for _, item in ipairs(M.parse(vim.split(res.stdout or "", "\n"), dir)) do
            if realpath(item.file) == real then
              table.insert(diagnostics, {
                lnum = item.lnum - 1,
                col = item.col - 1,
                end_lnum = item.end_lnum - 1,
                end_col = item.end_col,
                severity = item.severity,
                message = item.text,
                source = "SANY",
              })
            end
          end
          vim.diagnostic.set(ns, bufnr, diagnostics)
        end)
      end
    )
  end)
  if not ok then
    vim.notify("SANY: " .. tostring(err), vim.log.levels.ERROR)
  end
end

-- TLC output window ---------------------------------------------------------

local out_buf
local job

local function output_window()
  if not (out_buf and vim.api.nvim_buf_is_valid(out_buf)) then
    out_buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_name(out_buf, "[TLC]")
    vim.bo[out_buf].filetype = "tlc"
    vim.keymap.set("n", "q", "<cmd>close<cr>", { buffer = out_buf, desc = "Close TLC output" })
  end
  local win = vim.fn.bufwinid(out_buf)
  if win == -1 then
    vim.cmd("botright 15split")
    win = vim.api.nvim_get_current_win()
    vim.api.nvim_win_set_buf(win, out_buf)
    vim.wo[win].foldmethod = "expr"
    vim.wo[win].foldexpr = "v:lua.require'tlaplus'.foldexpr()"
    vim.wo[win].foldlevel = 99
    vim.cmd("wincmd p")
  end
  return win
end

local function set_winbar(text, group)
  local win = out_buf and vim.fn.bufwinid(out_buf) or -1
  if win ~= -1 then
    vim.wo[win].winbar = "%#" .. group .. "# " .. text:gsub("%%", "%%%%") .. "%*"
  end
end

local function append(data)
  if not (out_buf and vim.api.nvim_buf_is_valid(out_buf)) then
    return
  end
  -- jobstart chunks split on newlines: the first element continues the last line
  local last = vim.api.nvim_buf_line_count(out_buf)
  local prev = vim.api.nvim_buf_get_lines(out_buf, last - 1, last, false)[1]
  data[1] = prev .. data[1]
  vim.api.nvim_buf_set_lines(out_buf, last - 1, last, false, data)
  local win = vim.fn.bufwinid(out_buf)
  if win ~= -1 then
    vim.api.nvim_win_set_cursor(win, { vim.api.nvim_buf_line_count(out_buf), 0 })
  end
end

-- Run TLC on the buffer's module with the same-named .cfg. `args` are extra TLC flags.
-- Results land in the [TLC] window; SANY errors and trace states go to quickfix.
function M.tlc(bufnr, args)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local file = vim.api.nvim_buf_get_name(bufnr)
  local dir = vim.fs.dirname(file)
  local name = vim.fn.fnamemodify(file, ":t:r")
  if vim.fn.filereadable(dir .. "/" .. name .. ".cfg") == 0 then
    vim.notify("TLC: no " .. name .. ".cfg next to " .. name .. ".tla", vim.log.levels.ERROR)
    return
  end
  vim.cmd("silent update")

  if job then
    vim.fn.jobstop(job)
  end
  output_window()
  vim.api.nvim_buf_set_lines(out_buf, 0, -1, false, { "" })
  vim.api.nvim_buf_clear_namespace(out_buf, trace_ns, 0, -1)
  clear_coverage()
  set_winbar("Running TLC on " .. name .. "…", "Comment")

  local cmd = mise({ "run", "tlc" })
  vim.list_extend(cmd, args or {})
  vim.list_extend(cmd, { "-config", name .. ".cfg", name .. ".tla" })

  local function on_data(_, data)
    vim.schedule(function()
      append(data)
    end)
  end
  local id
  id = vim.fn.jobstart(cmd, {
    cwd = dir,
    on_stdout = on_data,
    on_stderr = on_data,
    on_exit = function(_, code)
      vim.schedule(function()
        if job == id then
          job = nil
        end
        if not (out_buf and vim.api.nvim_buf_is_valid(out_buf)) then
          return
        end
        local lines = vim.api.nvim_buf_get_lines(out_buf, 0, -1, false)
        local items = M.parse(lines, dir)
        M.annotate_trace(out_buf)
        vim.list_extend(items, M.show_coverage(lines, dir))
        local qf = vim.tbl_map(function(item)
          return {
            filename = item.file,
            lnum = item.lnum,
            col = item.col,
            end_lnum = item.end_lnum,
            end_col = item.end_col,
            text = item.text,
            type = item.state and "I" or (item.severity == severity.ERROR and "E" or "W"),
          }
        end, items)
        vim.fn.setqflist({}, " ", { title = "TLC " .. name, items = qf })
        local text, ok = M.summarize(lines)
        if not text then
          local errors = vim.tbl_filter(function(item)
            return not item.state and item.severity == severity.ERROR
          end, items)
          if #errors > 0 then
            text = "✗ " .. #errors .. " SANY error(s): " .. errors[1].text
          else
            text = code == 0 and "TLC finished" or ("TLC failed (exit " .. code .. ")")
          end
          ok = code == 0 and #errors == 0
        end
        set_winbar(text, ok and "DiagnosticOk" or "DiagnosticError")
        vim.notify("TLC " .. name .. ": " .. text, ok and vim.log.levels.INFO or vim.log.levels.WARN)
      end)
    end,
  })
  if id <= 0 then
    vim.notify("TLC: could not start mise", vim.log.levels.ERROR)
    return
  end
  job = id
end

-- The module's name as declared on its "---- MODULE Foo ----" line, else the file's name.
local function module_name(lines, file)
  for _, line in ipairs(lines) do
    local declared = line:match("^%-%-%-%-+%s*MODULE%s+([%w_]+)")
    if declared then
      return declared
    end
  end
  return vim.fn.fnamemodify(file, ":t:r")
end

-- Evaluate an expression in the context of the buffer's module, like the Toolbox's
-- "Evaluate Constant Expression". TLC checks a scratch module that EXTENDS the buffer's
-- current text (saved or not) and has no behavior spec, so nothing is written next to
-- the spec. Constants and the behavior spec (SPECIFICATION, or INIT and NEXT) are taken from
-- Foo.cfg when it exists. A module with VARIABLES needs the behavior spec or TLC refuses to
-- start. TLC prints the value before it computes initial states, so it is stopped then.
local CFG_KEYWORDS = {
  CONSTANT = true, CONSTANTS = true, SPECIFICATION = true, INIT = true, NEXT = true,
  INVARIANT = true, INVARIANTS = true, PROPERTY = true, PROPERTIES = true,
  CONSTRAINT = true, CONSTRAINTS = true, ACTION_CONSTRAINT = true,
  ACTION_CONSTRAINTS = true, SYMMETRY = true, VIEW = true, ALIAS = true,
  POSTCONDITION = true, CHECK_DEADLOCK = true,
}

-- What an evaluation keeps of a .cfg: CONSTANT(S) blocks and the behavior spec. Properties,
-- invariants and the rest are dropped.
local EVAL_CFG_KEEP = {
  CONSTANT = true, CONSTANTS = true, SPECIFICATION = true, INIT = true, NEXT = true,
}

function M.eval_cfg(lines)
  local out, keep = {}, false
  for _, line in ipairs(lines) do
    local word = line:match("^%s*([%w_]+)")
    if word and CFG_KEYWORDS[word] then
      keep = EVAL_CFG_KEEP[word] == true
    end
    if keep then
      table.insert(out, line)
    end
  end
  return out
end

local EVAL_NOISE = {
  "^TLC2 Version", "^Running ", "^With ", "^Starting", "^Parsing", "^Semantic",
  "^Linting", "^Finished", "^Computing", "^Implied", "^Model checking completed",
  "^%s*Estimates", "^%s*because two", "^%s*calculated", "^%s*based on", "^%d+ states",
  "^The depth", "^Loading", "^Warning: Please run", "^%(Use the %-nowarning",
  "^Residual stack", "^ExtendableExpr", "^Expression starting", "^Definition starting",
  "^Module body", "^tla2sany", "^%*%*%* Abort", "^In module", "^Could not parse",
  "^Fatal errors", "^Error: Parsing", "^%*%*%*Parse Error",
}

-- Returns the lines TLC printed between the markers, or nil and the error text.
function M.eval_result(lines)
  local first, last
  for i, line in ipairs(lines) do
    if line:find("@@BEGIN", 1, true) then
      first = i
    elseif line:find("@@END", 1, true) then
      last = i
    end
  end
  if first and last then
    return vim.list_slice(lines, first + 1, last - 1)
  end
  local rest = vim.tbl_filter(function(line)
    if not line:match("%S") then
      return false
    end
    for _, pat in ipairs(EVAL_NOISE) do
      if line:match(pat) then
        return false
      end
    end
    return true
  end, lines)
  return nil, rest
end

-- Calls on_done(ok, lines) with the printed value, or with TLC's error text.
function M.eval(bufnr, expr, on_done)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local file = vim.api.nvim_buf_get_name(bufnr)
  local dir = vim.fs.dirname(file)
  local text = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local name = module_name(text, file)

  local ok, java = pcall(jar)
  if not ok then
    on_done(false, { tostring(java) })
    return
  end

  local tmp = vim.fn.tempname()
  vim.fn.mkdir(tmp, "p")
  vim.fn.writefile(text, tmp .. "/" .. name .. ".tla")
  local cfg = dir .. "/" .. name .. ".cfg"
  local cfg_lines = vim.fn.filereadable(cfg) == 1 and M.eval_cfg(vim.fn.readfile(cfg)) or {}
  vim.fn.writefile(cfg_lines, tmp .. "/EvalScratch.cfg")

  local scratch = { "---- MODULE EvalScratch ----", "EXTENDS " .. name .. ", TLC", "EvalExpr__ ==" }
  for _, line in ipairs(vim.split(expr, "\n")) do
    table.insert(scratch, "  " .. line)
  end
  vim.list_extend(scratch, {
    'ASSUME PrintT("@@BEGIN") /\\ PrintT(EvalExpr__) /\\ PrintT("@@END")',
    "====",
  })
  vim.fn.writefile(scratch, tmp .. "/EvalScratch.tla")

  local cmd = mise({
    "exec", "--", "java", "-DTLA-Library=" .. dir, "-cp", java,
    "tlc2.TLC", "-config", "EvalScratch.cfg", "EvalScratch.tla",
  })
  local out, proc, stopped = "", nil, false
  proc = vim.system(cmd, {
    cwd = tmp,
    text = true,
    timeout = 60000,
    stdout = function(_, data)
      out = out .. (data or "")
      if not stopped and out:find("@@END", 1, true) then
        stopped = true
        proc:kill("sigterm")
      end
    end,
  }, function(res)
    vim.schedule(function()
      vim.fn.delete(tmp, "rf")
      local lines = vim.split(out .. (res.stderr or ""), "\n")
      local result, errors = M.eval_result(lines)
      if result then
        on_done(true, result)
      elseif res.signal ~= 0 then
        on_done(false, { "TLC did not finish within 60s" })
      else
        on_done(false, #errors > 0 and errors or { "TLC failed (exit " .. res.code .. ")" })
      end
    end)
  end)
end

-- Typeset the buffer's module to Foo.pdf next to the file, with TLATeX (tla2tex in
-- tla2tools.jar): LaTeX makes a dvi, dvipdfmx turns it into the pdf. Comments are shaded
-- unless vim.g.tla_pdf_shade is false. vim.g.tla_pdf_shade_margin sets the padding of the
-- grey boxes in points (TLATeX uses 1): it patches \graymargin in the .tex and re-runs latex.
-- The margin pads all four sides, and above about 2 the grey paints over neighbouring lines. The buffer's current text is used, saved or not, and
-- every intermediate file stays in a scratch directory. LaTeX comes from BasicTeX, whose
-- /Library/TeX/texbin is not on the shell's PATH.
local TEXBIN = "/Library/TeX/texbin"

function M.pdf(bufnr, opts)
  opts = opts or {}
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local file = vim.api.nvim_buf_get_name(bufnr)
  local dir = vim.fs.dirname(file)
  local text = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local name = module_name(text, file)

  for _, tool in ipairs({ "latex", "dvipdfmx" }) do
    if vim.fn.executable(tool) == 0 and vim.fn.executable(TEXBIN .. "/" .. tool) == 0 then
      vim.notify(
        "TLA+ PDF: " .. tool .. " not found. Install LaTeX, e.g. `brew install basictex`.",
        vim.log.levels.ERROR
      )
      return
    end
  end
  local ok, java = pcall(jar)
  if not ok then
    vim.notify("TLA+ PDF: " .. tostring(java), vim.log.levels.ERROR)
    return
  end

  local tmp = vim.fn.tempname()
  vim.fn.mkdir(tmp, "p")
  vim.fn.writefile(text, tmp .. "/" .. name .. ".tla")

  local function fail(detail)
    vim.notify("TLA+ PDF failed:\n" .. detail, vim.log.levels.ERROR)
    vim.fn.delete(tmp, "rf")
  end
  local function latex_errors(res)
    local log = tmp .. "/" .. name .. ".log"
    local errors = vim.tbl_filter(function(line)
      return line:match("^!") ~= nil
    end, vim.fn.filereadable(log) == 1 and vim.fn.readfile(log) or {})
    if #errors > 0 then
      return table.concat(vim.list_slice(errors, 1, 3), "\n")
    end
    return vim.trim((res.stdout or "") .. (res.stderr or ""))
  end

  local cmd = mise({ "exec", "--", "java", "-cp", java, "tla2tex.TLA" })
  if vim.g.tla_pdf_shade ~= false then
    table.insert(cmd, "-shade")
  end
  vim.list_extend(cmd, { "-nops", name .. ".tla" })
  local env = { PATH = TEXBIN .. ":" .. (vim.env.PATH or "") }

  vim.notify("TLA+ PDF: typesetting " .. name .. "…")
  vim.system(cmd, { cwd = tmp, env = env, text = true, timeout = 120000 }, function(tex)
    vim.schedule(function()
      if vim.fn.filereadable(tmp .. "/" .. name .. ".dvi") == 0 then
        return fail(latex_errors(tex))
      end
      local function to_pdf()
        vim.system({ "dvipdfmx", name .. ".dvi" }, { cwd = tmp, env = env, text = true, timeout = 120000 }, function(conv)
        vim.schedule(function()
          local pdf = tmp .. "/" .. name .. ".pdf"
          if vim.fn.filereadable(pdf) == 0 then
            return fail(vim.trim((conv.stdout or "") .. (conv.stderr or "")))
          end
          local target = dir .. "/" .. name .. ".pdf"
          vim.fn.writefile(vim.fn.readfile(pdf, "B"), target, "b")
          vim.fn.delete(tmp, "rf")
          vim.notify("TLA+ PDF: wrote " .. vim.fn.fnamemodify(target, ":~:."))
          if opts.open then
            vim.ui.open(target)
          end
        end)
        end)
      end

      local margin = tonumber(vim.g.tla_pdf_shade_margin)
      if margin and margin >= 0 and vim.g.tla_pdf_shade ~= false then
        local texfile = tmp .. "/" .. name .. ".tex"
        local patched = table.concat(vim.fn.readfile(texfile), "\n"):gsub("(\\def\\graymargin){[%d%.]+}", "%1{" .. margin .. "}")
        vim.fn.writefile(vim.split(patched, "\n"), texfile)
        local latex = { "latex", "-interaction=nonstopmode", name .. ".tex" }
        vim.system(latex, { cwd = tmp, env = env, text = true, timeout = 120000 }, function()
          vim.schedule(function()
            if vim.fn.filereadable(tmp .. "/" .. name .. ".dvi") == 0 then
              return fail(latex_errors({}))
            end
            to_pdf()
          end)
        end)
      else
        to_pdf()
      end
    end)
  end)
end

-- Boxed comments as in Lamport's specs: a full-width rule above and below, and the text
-- as "(* text      *)" lines of the same width.
--   (***************************************************************************)
--   (* The set of all nodes.                                                   *)
--   (***************************************************************************)
M.box_width = 77

local BOXED = "^%s*%(%*.*%*%)%s*$"

function M.rule(width)
  return "(" .. string.rep("*", width - 2) .. ")"
end

-- Text of a comment line without its markers: "\* foo", "(* foo *)", " * foo".
-- Indentation inside a marked comment is kept. Returns nil for a rule line.
local function unmark(line)
  if line:match("^%s*%(%*+%)%s*$") then
    return nil
  end
  if line:match("^%s*%*+%)%s*$") then
    return ""
  end
  local n
  line, n = line:gsub("^%s*\\%*+%s?", "", 1)
  if n == 0 then
    line, n = line:gsub("^%s*%(%*+%s?", "", 1)
  end
  if n == 0 then
    line, n = line:gsub("^%s*%*%s?", "", 1)
  end
  line = line:gsub("%s*%*+%)%s*$", ""):gsub("%s+$", "")
  return n > 0 and line or vim.trim(line)
end

-- Box `lines` (plain text or existing comments). Each source line stays one line, and a
-- line that does not fit is wrapped at word boundaries. Blank lines stay as empty boxed lines.
function M.box(lines, width)
  width = width or M.box_width
  local max = width - 6
  local out = { M.rule(width) }
  local function emit(text)
    local pad = math.max(1, width - 5 - vim.fn.strdisplaywidth(text))
    table.insert(out, "(* " .. text .. string.rep(" ", pad) .. "*)")
  end
  local texts = {}
  for _, line in ipairs(lines) do
    local text = unmark(line)
    if text then
      table.insert(texts, text)
    end
  end
  while texts[1] == "" do
    table.remove(texts, 1)
  end
  while texts[#texts] == "" do
    table.remove(texts)
  end
  for _, text in ipairs(texts) do
    if vim.fn.strdisplaywidth(text) <= max or text:find("`^", 1, true) then
      emit(text)
    else
      local current = ""
      for _, word in ipairs(vim.split(text, "%s+", { trimempty = true })) do
        if current == "" then
          current = word
        elseif vim.fn.strdisplaywidth(current .. " " .. word) <= max then
          current = current .. " " .. word
        else
          emit(current)
          current = word
        end
      end
      emit(current)
    end
  end
  table.insert(out, M.rule(width))
  return out
end

-- Box lines first..last of the buffer. Without a range: a blank line becomes a lone rule,
-- a line inside an existing boxed comment re-boxes the whole box, any other line is boxed.
function M.box_range(bufnr, first, last, width)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  width = width or vim.b[bufnr].tla_box_width or M.box_width
  local get = function(a, b)
    return vim.api.nvim_buf_get_lines(bufnr, a - 1, b, false)
  end
  local indent = get(first, first)[1]:match("^%s*")
  local lines
  if not last then
    local line = get(first, first)[1]
    if not line:match("%S") then
      vim.api.nvim_buf_set_lines(bufnr, first - 1, first, false, { M.rule(width) })
      return
    end
    last = first
    if line:match(BOXED) then
      -- Re-box the whole box the cursor is in: from rule to rule, inclusive.
      local total = vim.api.nvim_buf_line_count(bufnr)
      local function boxed(n)
        return n >= 1 and n <= total and get(n, n)[1]:match(BOXED) ~= nil
      end
      local function is_rule(n)
        return get(n, n)[1]:match("^%s*%(%*+%)%s*$") ~= nil
      end
      local function extend(from, step)
        local n = from
        while boxed(n + step) do
          n = n + step
          if is_rule(n) then
            break
          end
        end
        return n
      end
      if is_rule(first) then
        if boxed(first + 1) and not is_rule(first + 1) then
          last = extend(first, 1)
        else
          first = extend(first, -1)
        end
      else
        first, last = extend(first, -1), extend(first, 1)
      end
    end
  end
  lines = M.box(get(first, last), width)
  for i, line in ipairs(lines) do
    lines[i] = indent .. line
  end
  vim.api.nvim_buf_set_lines(bufnr, first - 1, last, false, lines)
end

-- Make the text of a comment line a heading by wrapping it in TLATeX's `^ ... ^' LaTeX
-- escape: bold, or larger bold with `large`. Toggles when the text is already wrapped. A
-- boxed line keeps its width. Text characters LaTeX treats specially are warned about.
local HEADINGS = {
  { "`^\\textbf{", "}^'" },
  { "`^{\\large\\textbf{", "}}^'" },
}

function M.heading(bufnr, row, large)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  row = row or vim.api.nvim_win_get_cursor(0)[1]
  local line = vim.api.nvim_buf_get_lines(bufnr, row - 1, row, false)[1]
  local lead, text, tail
  if line:match("^%s*%(%*+%)%s*$") then
    return vim.notify("TLA+ heading: this line is a rule, not text", vim.log.levels.WARN)
  end
  local indent, body = line:match("^(%s*%(%*)%s?(.-)%s*%*%)%s*$")
  if indent then
    lead, text, tail = indent .. " ", body, "*)"
  else
    indent, body = line:match("^(%s*\\%*)%s?(.*)$")
    if indent then
      lead, text, tail = indent .. " ", vim.trim(body), ""
    end
  end
  if not lead or text == "" then
    return vim.notify("TLA+ heading: put the cursor on a comment line with text", vim.log.levels.WARN)
  end

  local function wrapped(kind)
    local before, after = HEADINGS[kind][1], HEADINGS[kind][2]
    local inner = text:match("^" .. vim.pesc(before) .. "(.*)" .. vim.pesc(after) .. "$")
    return inner
  end
  local bold, larger = wrapped(1), wrapped(2)
  local new
  if bold or larger then
    local kind = larger and 2 or 1
    -- toggling off, or switching between bold and larger
    if (kind == 2) == (large == true) then
      new = bold or larger
    else
      local before, after = HEADINGS[large and 2 or 1][1], HEADINGS[large and 2 or 1][2]
      new = before .. (bold or larger) .. after
    end
  else
    if text:find("[_~#$%%^&<>\\\"]") then
      vim.notify(
        "TLA+ heading: the text has characters LaTeX treats specially (_ ~ # $ % ^ & < > \\ \"); escape them, e.g. \\_",
        vim.log.levels.WARN
      )
    end
    local kind = large and 2 or 1
    new = HEADINGS[kind][1] .. text .. HEADINGS[kind][2]
  end

  local out
  if tail == "*)" then
    local pad = math.max(1, vim.fn.strdisplaywidth(line) - vim.fn.strdisplaywidth(lead .. new) - 2)
    out = lead .. new .. string.rep(" ", pad) .. "*)"
  else
    out = lead .. new
  end
  vim.api.nvim_buf_set_lines(bufnr, row - 1, row, false, { out })
end

-- Evaluate `expr` and show the value, or the error, in a floating window at the cursor.
function M.eval_and_show(bufnr, expr)
  expr = vim.trim(expr or "")
  if expr == "" then
    return
  end
  M.eval(bufnr, expr, function(ok, lines)
    local title = ok and "= " or "✗ "
    local shown = vim.list_extend({ title .. vim.split(expr, "\n")[1] }, lines)
    vim.lsp.util.open_floating_preview(shown, "text", {
      border = "rounded",
      focus = false,
      max_width = 100,
      max_height = 30,
    })
  end)
end

return M
