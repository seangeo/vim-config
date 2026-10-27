vim.bo.commentstring = "\\* %s"

-- completion of keywords, and of operator and constant names from the sibling .tla
require("tlaplus_cfg").setup_cmp()
