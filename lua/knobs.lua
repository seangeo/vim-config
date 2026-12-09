-- Keyboard knob actions (Keychron Q11).
-- Right knob: F16/F17 step through the active list. Ctrl+Alt+Shift+E selects
-- the next list.
-- Left knob: F18/F19 step through buffers. Ctrl+Alt+Shift+D opens the buffer
-- picker.
-- Assign these keys in Keychron Launcher. The Launcher accepts a modifier
-- combination on a knob press only. macOS captures F14 and F15 (brightness).

local M = {}

-- Move in the quickfix list. Wrap at the ends.
local function quickfix(dir)
  local cmd, wrap = "cnext", "cfirst"
  if dir < 0 then
    cmd, wrap = "cprevious", "clast"
  end
  if not pcall(vim.cmd, cmd) then
    pcall(vim.cmd, wrap)
  end
end

-- Move to the next or previous Aerial symbol, relative to the cursor.
-- aerial.next and aerial.prev stick on a multi-clause Elixir function. Expert
-- reports the function and its first clause at the same position. Aerial then
-- resolves the cursor to the function, not the clause. This function compares
-- positions only, so symbols at one position are one stop.
local function symbols(dir)
  local positions = {}
  for _, item in require("aerial.data").get_or_create(0):iter({ skip_hidden = true }) do
    local range = item.selection_range or item
    table.insert(positions, { range.lnum, range.col })
  end
  if #positions == 0 then
    return
  end
  table.sort(positions, function(a, b)
    if a[1] ~= b[1] then
      return a[1] < b[1]
    end
    return a[2] < b[2]
  end)

  local cursor = vim.api.nvim_win_get_cursor(0)
  local function after(pos)
    return pos[1] > cursor[1] or (pos[1] == cursor[1] and pos[2] > cursor[2])
  end
  local function before(pos)
    return pos[1] < cursor[1] or (pos[1] == cursor[1] and pos[2] < cursor[2])
  end

  -- Wrap to the first or last position when none lies in that direction.
  local target = dir > 0 and positions[1] or positions[#positions]
  if dir > 0 then
    for _, pos in ipairs(positions) do
      if after(pos) then
        target = pos
        break
      end
    end
  else
    for i = #positions, 1, -1 do
      if before(positions[i]) then
        target = positions[i]
        break
      end
    end
  end

  vim.cmd("normal! m'")
  vim.api.nvim_win_set_cursor(0, target)
end

local lists = {
  {
    name = "diagnostics",
    step = function(dir)
      vim.diagnostic.jump({ count = dir, float = true })
    end,
  },
  { name = "quickfix", step = quickfix },
  {
    name = "hunks",
    step = function(dir)
      require("gitsigns").nav_hunk(dir > 0 and "next" or "prev")
    end,
  },
  { name = "symbols", step = symbols },
}

-- The active list name is stored in the Neovim state directory.
local state_file = vim.fn.stdpath("state") .. "/knobs-list"

local function load_active()
  local ok, lines = pcall(vim.fn.readfile, state_file)
  if ok and lines[1] then
    for i, list in ipairs(lists) do
      if list.name == lines[1] then
        return i
      end
    end
  end
  return 1
end

local active = load_active()

local function save_active()
  vim.fn.mkdir(vim.fn.stdpath("state"), "p")
  pcall(vim.fn.writefile, { lists[active].name }, state_file)
end

-- Rebuild the statusline now. Lualine caches the statusline string and
-- rebuilds it on a timer of up to 100 ms. The command "redrawstatus" draws
-- the cached string, so the new list name appears late.
local function refresh_statusline()
  require("lualine").refresh({ place = { "statusline" } })
end

local function select_list(name)
  for i, list in ipairs(lists) do
    if list.name == name then
      active = i
    end
  end
  save_active()
  refresh_statusline()
end

-- Move one item in the active list. The direction is 1 (next) or -1 (previous).
function M.step(dir)
  lists[active].step(dir)
end

-- Select the next list. Wrap after the last list.
function M.cycle()
  active = active % #lists + 1
  save_active()
  refresh_statusline()
end

-- Select a list by name. Do nothing for an unknown name.
function M.select(name)
  select_list(name)
end

-- Return the name of the active list for the statusline.
function M.current()
  return "󰓏 " .. lists[active].name
end

-- Move one buffer. The direction is 1 (next) or -1 (previous).
function M.buffer(dir)
  vim.cmd(dir > 0 and "bnext" or "bprevious")
end

-- Open the buffer picker.
function M.buffer_picker()
  require("telescope.builtin").buffers()
end

-- Select the quickfix list when a command fills it (:grep, :make, a failed
-- Neotest run) or when the quickfix window opens (Telescope).
local group = vim.api.nvim_create_augroup("knobs_quickfix", {})

-- The commands that fill a location list start with "l". Skip them.
vim.api.nvim_create_autocmd("QuickFixCmdPost", {
  group = group,
  pattern = "[^l]*",
  callback = function()
    select_list("quickfix")
  end,
})

-- A location list window also has the filetype "qf". Skip it.
vim.api.nvim_create_autocmd("FileType", {
  group = group,
  pattern = "qf",
  callback = function()
    if vim.fn.getwininfo(vim.api.nvim_get_current_win())[1].loclist == 0 then
      select_list("quickfix")
    end
  end,
})

return M
