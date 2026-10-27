return {
  "stevearc/aerial.nvim",
  dependencies = {
    "nvim-treesitter/nvim-treesitter",
    "nvim-tree/nvim-web-devicons",
  },
  event = "VeryLazy",
  opts = {
    backends = { "lsp", "treesitter", "markdown", "man" },
    -- elixir: with both elixirls and expert attached (see languageservers.lua),
    -- prefer expert's documentSymbol response -- it includes full
    -- pattern-matched function heads, where elixirls only gives plain names.
    lsp = {
      priority = { expert = 20 },
    },
    -- TLA+: headings (comments marked bold, see lua/tlaplus_aerial.lua) are Namespace symbols.
    filter_kind = {
      ["_"] = { "Class", "Constructor", "Enum", "Function", "Interface", "Module", "Method", "Struct" },
      tla = { "Module", "Function", "Namespace" },
    },
    post_parse_symbol = function(bufnr, item, ctx)
      return require("tlaplus_aerial").post_parse_symbol(bufnr, item, ctx)
    end,
    post_add_all_symbols = function(bufnr, items, ctx)
      return require("tlaplus_aerial").post_add_all_symbols(bufnr, items, ctx)
    end,
    layout = {
      default_direction = "right",
      min_width = 30,
    },
  },
  keys = {
    { "<leader>o", "<cmd>AerialToggle<cr>", desc = "Aerial (outline)" },
  },
}
