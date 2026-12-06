return {
  "nvim-treesitter/nvim-treesitter-textobjects",
  branch = "main",
  dependencies = { "nvim-treesitter/nvim-treesitter" },
  config = function()
    require("nvim-treesitter-textobjects").setup({
      select = { lookahead = true },
      move = { set_jumps = true },
    })

    local select = require("nvim-treesitter-textobjects.select")
    local move = require("nvim-treesitter-textobjects.move")
    local swap = require("nvim-treesitter-textobjects.swap")

    local objects = {
      f = { "function", "function" },
      c = { "call", "call" },
      a = { "parameter", "argument" },
      b = { "block", "block" },
    }
    for key, obj in pairs(objects) do
      local capture, name = obj[1], obj[2]
      vim.keymap.set({ "x", "o" }, "a" .. key, function()
        select.select_textobject("@" .. capture .. ".outer", "textobjects")
      end, { desc = "Around " .. name })
      vim.keymap.set({ "x", "o" }, "i" .. key, function()
        select.select_textobject("@" .. capture .. ".inner", "textobjects")
      end, { desc = "Inside " .. name })
    end

    vim.keymap.set({ "n", "x", "o" }, "]f", function()
      move.goto_next_start("@function.outer", "textobjects")
    end, { desc = "Next function" })
    vim.keymap.set({ "n", "x", "o" }, "[f", function()
      move.goto_previous_start("@function.outer", "textobjects")
    end, { desc = "Previous function" })
    vim.keymap.set({ "n", "x", "o" }, "]a", function()
      move.goto_next_start("@parameter.inner", "textobjects")
    end, { desc = "Next argument" })
    vim.keymap.set({ "n", "x", "o" }, "[a", function()
      move.goto_previous_start("@parameter.inner", "textobjects")
    end, { desc = "Previous argument" })

    -- <leader>a is taken by "Run all tests" (testing.lua)
    vim.keymap.set("n", "<leader>sn", function()
      swap.swap_next("@parameter.inner")
    end, { desc = "Swap argument with next" })
    vim.keymap.set("n", "<leader>sp", function()
      swap.swap_previous("@parameter.inner")
    end, { desc = "Swap argument with previous" })
  end,
}
