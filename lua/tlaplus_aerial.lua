-- Aerial outline for TLA+: comments marked as headings (`^\textbf{...}^' or the larger
-- `^{\large\textbf{...}}^', see tlaplus.heading) appear as sections, and the operators that
-- follow them are nested under them. The tree-sitter query in queries/tlaplus/aerial.scm
-- captures every comment; this module keeps the headings.
local M = {}

local KIND = "Namespace"

-- Aerial calls this for every parsed symbol. Returns false to drop it.
function M.post_parse_symbol(_, item, ctx)
  if ctx.lang ~= "tlaplus" or item.kind ~= KIND then
    return true
  end
  local larger = item.name:match("`%^{\\large\\textbf{(.-)}}%^'")
  local title = larger or item.name:match("`%^\\textbf{(.-)}%^'")
  if not title then
    return false
  end
  item.name = vim.trim((title:gsub("%s+", " ")))
  item.heading_rank = larger and 1 or 2
  return true
end

local function set_level(item, level)
  item.level = level
  for _, child in ipairs(item.children or {}) do
    set_level(child, level + 1)
  end
end

local function last_descendant(item)
  local last = item.children and item.children[#item.children]
  return last and last_descendant(last) or item
end

-- The grammar attaches a comment that follows a definition to that definition, so a heading
-- can arrive nested inside the operator above it. Pull every heading out of whatever holds it.
local function extract_headings(item, found)
  if not item.children then
    return
  end
  local keep = {}
  for _, child in ipairs(item.children) do
    extract_headings(child, found)
    if child.heading_rank then
      table.insert(found, child)
    else
      table.insert(keep, child)
    end
  end
  item.children = #keep > 0 and keep or nil
end

-- A heading covers the lines of everything nested under it, so the outline can tell which
-- section the cursor is in.
local function stretch(item)
  for _, child in ipairs(item.children or {}) do
    stretch(child)
  end
  if item.heading_rank and item.children then
    local last = last_descendant(item)
    item.end_lnum, item.end_col = last.end_lnum, last.end_col
  end
end

-- Aerial calls this once with the whole tree. Nests everything under the nearest heading
-- above it: larger headings hold bold ones, and both hold the operators that follow.
function M.post_add_all_symbols(bufnr, items, ctx)
  if ctx.lang ~= "tlaplus" then
    return items
  end
  for _, module in ipairs(items) do
    if module.children then
      local found = {}
      for _, kid in ipairs(module.children) do
        extract_headings(kid, found)
      end
      local kids = vim.list_extend(vim.list_slice(module.children), found)
      table.sort(kids, function(a, b)
        return a.lnum < b.lnum
      end)
      -- A definition's range runs on over the comments after it. Cut it where the next
      -- entry starts, so the heading is not inside the operator above it.
      for i = 1, #kids - 1 do
        local item, nxt = kids[i], kids[i + 1]
        if item.end_lnum >= nxt.lnum then
          item.end_lnum = math.max(item.lnum, nxt.lnum - 1)
          local text = vim.api.nvim_buf_get_lines(bufnr, item.end_lnum - 1, item.end_lnum, false)[1] or ""
          item.end_col = #text
        end
      end

      module.children = {}
      local stack = {}
      for _, kid in ipairs(kids) do
        local rank = kid.heading_rank
        while rank and #stack > 0 and stack[#stack].heading_rank >= rank do
          table.remove(stack)
        end
        local parent = stack[#stack] or module
        parent.children = parent.children or {}
        table.insert(parent.children, kid)
        kid.parent = parent
        set_level(kid, parent.level + 1)
        if rank then
          table.insert(stack, kid)
        end
      end
      stretch(module)
    end
  end
  return items
end

return M
