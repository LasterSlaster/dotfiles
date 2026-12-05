-- =============================================================================
-- lua/plugins/review.lua — diffs and GitHub pull request review
--
-- diffview.nvim: :ClaudeChanges (Space i c) sets its layout and opens it.
-- octo.nvim: :ClaudeReview (Space i r) opens a PR; inside it, Space v s starts
-- a review, Space v r resumes pending drafts, Space c a adds a comment.
-- =============================================================================

local not_vscode = function() return not vim.g.vscode end

return {
  {
    "dlyongemallo/diffview.nvim",
    cond = not_vscode,
    cmd  = { "DiffviewOpen", "DiffviewClose", "DiffviewFileHistory" },
  },
  {
    "pwntester/octo.nvim",
    cond         = not_vscode,
    cmd          = "Octo",
    dependencies = { "nvim-lua/plenary.nvim", "ibhagwan/fzf-lua" },
    opts = function()
      local icons = require("config.icons")
      local opts = icons.nerd and {} or icons.plain(require("octo.config").get_default_values())
      return vim.tbl_deep_extend("force", opts, {
        picker = "fzf-lua",
        enable_builtin = true,
        -- Remotes like git@github-lasterslaster:… use per-account SSH host aliases for github.com.
        ssh_aliases = { ["github%-[%w_-]+"] = "github.com" },
      })
    end,
  },

}
