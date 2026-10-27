-- Generate a TLC .cfg for the current TLA+ module from its declarations and operator names.
local M = {}

local query = vim.treesitter.query.parse(
  "tlaplus",
  [[
    (constant_declaration (identifier) @constant)
    (operator_definition name: (identifier) @operator) @definition
  ]]
)

-- Names of the module's constants and of its operators that take no parameters, in source order.
local function declarations(source)
  local root = vim.treesitter.get_string_parser(source, "tlaplus"):parse()[1]:root()
  local constants, operators = {}, {}
  for id, node in query:iter_captures(root, source) do
    local capture = query.captures[id]
    if capture == "constant" then
      table.insert(constants, vim.treesitter.get_node_text(node, source))
    elseif capture == "operator" and #node:parent():field("parameter") == 0 then
      table.insert(operators, vim.treesitter.get_node_text(node, source))
    end
  end
  return constants, operators
end

-- Source text of a module: the loaded buffer if there is one (so unsaved edits count), else the file.
local function module_source(path)
  local buf = vim.fn.bufnr(path)
  if buf ~= -1 and vim.api.nvim_buf_is_loaded(buf) then
    return table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
  elseif vim.fn.filereadable(path) == 1 then
    return table.concat(vim.fn.readfile(path), "\n")
  end
end

local invariant_patterns = { "TypeOK$", "TypeInv", "Inv$", "Invariant$", "Consistent$" }
local property_patterns = { "^Live", "^Termination" }

local function matches(name, patterns)
  for _, p in ipairs(patterns) do
    if name:match(p) then
      return true
    end
  end
  return false
end

-- Returns the cfg text for the given constants and nullary operator names.
function M.render(constants, operators)
  local set = {}
  for _, name in ipairs(operators) do
    set[name] = true
  end

  local out = {}
  local spec
  if set.Spec then
    spec = "Spec"
  else
    spec = vim.tbl_filter(function(name)
      return name:match("Spec$")
    end, operators)[1]
  end
  if spec then
    table.insert(out, "SPECIFICATION " .. spec)
  elseif set.Init and set.Next then
    table.insert(out, "INIT Init")
    table.insert(out, "NEXT Next")
  else
    table.insert(out, "\\* TODO: SPECIFICATION <spec>, or INIT <init> and NEXT <next>")
  end

  for _, name in ipairs(vim.tbl_filter(function(n)
    return matches(n, invariant_patterns)
  end, operators)) do
    table.insert(out, "INVARIANT " .. name)
  end
  -- temporal properties need fairness in the spec, so they are only suggested
  for _, name in ipairs(vim.tbl_filter(function(n)
    return matches(n, property_patterns)
  end, operators)) do
    table.insert(out, "\\* PROPERTY " .. name)
  end

  if #constants > 0 then
    table.insert(out, "")
    table.insert(out, "\\* TODO: stubs assume model-value sets; use a number for numeric constants")
    for _, name in ipairs(constants) do
      local base = name:lower()
      table.insert(out, string.format("CONSTANT %s = {%s1, %s2, %s3}", name, base, base, base))
    end
  end

  return table.concat(out, "\n") .. "\n"
end

-- Write Foo.cfg next to Foo.tla and open it in a split. Never overwrites.
function M.generate(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local file = vim.api.nvim_buf_get_name(bufnr)
  local cfg = (file:gsub("%.tla$", ".cfg"))
  if vim.uv.fs_stat(cfg) then
    vim.notify(vim.fn.fnamemodify(cfg, ":t") .. " already exists", vim.log.levels.ERROR)
    return
  end
  local constants, operators = declarations(module_source(file))
  vim.fn.writefile(vim.split(M.render(constants, operators), "\n", { trimempty = true }), cfg)
  vim.cmd("vsplit " .. vim.fn.fnameescape(cfg))
end

-- nvim-cmp source for .cfg files -------------------------------------------------

-- What each keyword takes: constants, operators, or the literals listed.
local keyword_values = {
  CONSTANT = "constants",
  CONSTANTS = "constants",
  SPECIFICATION = "operators",
  INIT = "operators",
  NEXT = "operators",
  INVARIANT = "operators",
  INVARIANTS = "operators",
  PROPERTY = "operators",
  PROPERTIES = "operators",
  CONSTRAINT = "operators",
  CONSTRAINTS = "operators",
  ACTION_CONSTRAINT = "operators",
  ACTION_CONSTRAINTS = "operators",
  VIEW = "operators",
  SYMMETRY = "operators",
  ALIAS = "operators",
  POSTCONDITION = "operators",
  CHECK_DEADLOCK = { "TRUE", "FALSE" },
}
local keyword_names = vim.tbl_keys(keyword_values)
table.sort(keyword_names)

-- Keywords that take a list, so names may continue on the following lines.
local list_keywords = {
  CONSTANT = true,
  CONSTANTS = true,
  INVARIANT = true,
  INVARIANTS = true,
  PROPERTY = true,
  PROPERTIES = true,
  CONSTRAINT = true,
  CONSTRAINTS = true,
  ACTION_CONSTRAINT = true,
  ACTION_CONSTRAINTS = true,
}

local source = {}

function source:is_available()
  return vim.bo.filetype == "tlacfg"
end

function source:complete(params, callback)
  local kinds = require("cmp").lsp.CompletionItemKind
  local before = params.context.cursor_before_line
  local constants, operators = {}, {}
  local text = module_source((vim.api.nvim_buf_get_name(params.context.bufnr):gsub("%.cfg$", ".tla")))
  if text then
    constants, operators = declarations(text)
  end

  local function items(names, kind)
    return vim.tbl_map(function(name)
      return { label = name, kind = kind }
    end, names)
  end

  -- "<-" substitutes an operator for a constant or operator
  if before:match("<%-%s*[%w_]*$") then
    return callback(items(operators, kinds.Function))
  end
  -- values after "=" are free-form model values and numbers
  if before:match("=%s*[%w_{}, ]*$") then
    return callback()
  end

  local keyword = before:match("^%s*([%u_]+)%s")
  if keyword then
    local values = keyword_values[keyword]
    if values == "constants" then
      return callback(items(constants, kinds.Constant))
    elseif values == "operators" then
      return callback(items(operators, kinds.Function))
    elseif values then
      return callback(items(values, kinds.Value))
    end
    return callback()
  end

  -- start of a line: a new keyword, or another name continuing the list above
  local result = items(keyword_names, kinds.Keyword)
  local lines = vim.api.nvim_buf_get_lines(params.context.bufnr, 0, params.context.cursor.row - 1, false)
  for i = #lines, 1, -1 do
    local first = lines[i]:match("^%s*([%u_]+)")
    if first then
      if list_keywords[first] then
        local values = keyword_values[first]
        vim.list_extend(
          result,
          values == "constants" and items(constants, kinds.Constant) or items(operators, kinds.Function)
        )
      end
      break
    end
  end
  callback(result)
end

-- Register the source with nvim-cmp (once) and use it for the current buffer.
function M.setup_cmp()
  local cmp = require("cmp")
  if not M.cmp_registered then
    cmp.register_source("tlacfg", source)
    M.cmp_registered = true
  end
  cmp.setup.buffer({
    sources = cmp.config.sources({ { name = "tlacfg" } }, { { name = "buffer" } }),
  })
end

return M
