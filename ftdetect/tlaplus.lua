-- A .cfg with a same-named .tla next to it is a TLC model config
vim.filetype.add({
  pattern = {
    [".*%.cfg"] = {
      function(path)
        if vim.uv.fs_stat((path:gsub("%.cfg$", ".tla"))) then
          return "tlacfg"
        end
      end,
      { priority = 10 },
    },
  },
})
