-- =============================================================================
-- lua/plugins/tools.lua — Productivity / tool plugins
-- =============================================================================
-- fzf-lua, terminal (toggleterm), undotree, window management, CSS colours.
-- All disabled in VSCode.
-- =============================================================================

local not_vscode = function() return not vim.g.vscode end

return {

  -- --------------------------------------------------------------------------
  -- fzf-lua — fuzzy pickers for files, text, buffers and git (uses the fzf binary)
  -- Bindings:
  --   <C-p>        find files
  --   <leader>s    live ripgrep search in the project
  --   <leader>b    buffer list
  --   <leader>/    search lines in current buffer
  --   <leader>H    recently opened files
  --   <leader>gc   git branches: enter checks out, ctrl-x deletes
  --   <leader>gb   same branch picker
  --   <C-x><C-f>   path completion (insert mode)
  -- --------------------------------------------------------------------------
  {
    "ibhagwan/fzf-lua",
    cond = not_vscode,
    cmd  = "FzfLua",
    keys = {
      { "<C-p>",      function() require("fzf-lua").files() end,         desc = "Find files" },
      { "<leader>s",  function() require("fzf-lua").live_grep() end,     desc = "Project search (rg)" },
      { "<leader>/",  function() require("fzf-lua").blines() end,        desc = "Search buffer lines" },
      { "<leader>b",  function() require("fzf-lua").buffers() end,       desc = "Buffer list" },
      { "<leader>H",  function() require("fzf-lua").oldfiles() end,      desc = "File history" },
      { "<leader>gc", function() require("fzf-lua").git_branches() end,  desc = "Git checkout branch" },
      { "<leader>gb", function() require("fzf-lua").git_branches() end,  desc = "Git branches" },
      { "<c-x><c-f>", function() require("fzf-lua").complete_path() end, mode = "i", desc = "Path completion" },
    },
    opts = function()
      local nerd = require("config.icons").nerd
      return {
        winopts  = { width = 0.9, height = 0.9, preview = { layout = "flex", flip_columns = 140 } },
        defaults = { file_icons = nerd, git_icons = nerd },
        files    = { fd_opts = "--color=never --type f --hidden --follow --exclude .git --exclude .idea" },
        grep     = { rg_opts = "--column --line-number --no-heading --color=always --smart-case --hidden --glob '!.git' --max-columns=4096 -e" },
      }
    end,
    init = function()
      -- Esc leaves terminal mode in :terminal buffers, but fzf-lua's own terminal keeps Esc to close the picker.
      vim.api.nvim_create_autocmd("TermOpen", {
        callback = function(args)
          vim.keymap.set("t", "<Esc>", [[<C-\><C-n>]], { buffer = args.buf, desc = "Esc exits terminal mode" })
        end,
        desc = "Esc exits terminal mode",
      })
      -- fzf-lua sets its filetype after TermOpen, so the mapping is taken back here.
      vim.api.nvim_create_autocmd("FileType", {
        pattern  = "fzf",
        callback = function(args)
          pcall(vim.keymap.del, "t", "<Esc>", { buffer = args.buf })
        end,
        desc = "Esc closes fzf-lua",
      })
    end,
  },

  -- --------------------------------------------------------------------------
  -- conform.nvim — async formatter that works with any external tool
  -- Runs on save; falls back to coc's LSP formatter if no formatter is found.
  -- Add per-filetype formatters under formatters_by_ft as needed.
  -- :ConformInfo  shows what formatters are active for the current buffer.
  -- --------------------------------------------------------------------------
  {
    "stevearc/conform.nvim",
    cond  = not_vscode,
    event = "BufWritePre",
    cmd   = "ConformInfo",
    keys  = {
      {
        "<leader>cf",
        function()
          require("conform").format({ async = true, lsp_format = "fallback" })
        end,
        desc = "Format buffer (conform)",
      },
    },
    opts = {
      -- Format silently on save with a 500 ms timeout.
      -- Set to nil (or remove) to disable format-on-save entirely.
      format_on_save = function(bufnr)
        -- Skip format-on-save for files without a configured formatter so that
        -- coc doesn't get a spurious trigger either.
        local ft = vim.bo[bufnr].filetype
        local have_formatter = #require("conform").list_formatters(bufnr) > 0
        if not have_formatter then return nil end
        return { timeout_ms = 500, lsp_format = "fallback" }
      end,

      formatters_by_ft = {
        lua        = { "stylua" },
        javascript = { "prettierd", "prettier", stop_after_first = true },
        typescript = { "prettierd", "prettier", stop_after_first = true },
        json       = { "prettierd", "prettier", stop_after_first = true },
        css        = { "prettierd", "prettier", stop_after_first = true },
        html       = { "prettierd", "prettier", stop_after_first = true },
        python     = { "black" },
        go         = { "goimports", "golines" },
        sh         = { "shfmt" },
        -- scala / dart / java — handled by coc-metals / coc-flutter / coc-java
      },
    },
  },

  -- --------------------------------------------------------------------------
  -- Toggleterm — Lua-native replacement for vim-floaterm
  -- <leader>,     toggle the last / default terminal
  -- <leader>gg    lazygit in a floating terminal
  -- Inside the terminal:
  --   ,q          hide terminal
  --   ,<space>    toggle terminal
  --   <A-]>       send literal Esc to the running program
  -- --------------------------------------------------------------------------
  {
    "akinsho/toggleterm.nvim",
    cond    = not_vscode,
    version = "*",
    event   = "VeryLazy",
    config  = function()
      require("toggleterm").setup({
        size      = function(term)
          if term.direction == "horizontal" then return 15
          elseif term.direction == "vertical" then return vim.o.columns * 0.4
          end
        end,
        open_mapping    = nil,          -- we define our own mappings below
        direction       = "float",
        float_opts      = { border = "curved" },
        shade_terminals = false,
      })

      local map = vim.keymap.set

      -- Toggle default floating terminal
      map("n", "<leader>,", "<cmd>ToggleTerm<CR>",
        { silent = true, desc = "Toggle terminal" })

      -- Lazygit in a floating terminal
      local Terminal = require("toggleterm.terminal").Terminal
      local lazygit  = Terminal:new({
        cmd       = "lazygit",
        direction = "float",
        hidden    = true,
        float_opts = { border = "curved" },
        on_open   = function(t)
          -- Esc in normal mode inside lazygit terminal closes it
          vim.keymap.set("n", "<Esc>", "<cmd>close<CR>",
            { buffer = t.bufnr, silent = true })
        end,
      })

      map("n", "<leader>gg", function() lazygit:toggle() end,
        { silent = true, desc = "Toggle lazygit" })

      -- Terminal mode bindings (mirrors former floaterm ,* bindings)
      map("t", "<A-]>",    "<Esc>",               { desc = "Send Esc to program" })
      map("t", ",q",       "<cmd>ToggleTerm<CR>", { desc = "Hide terminal" })
      map("t", ",<space>", "<cmd>ToggleTerm<CR>", { desc = "Toggle terminal" })
    end,
  },

  -- --------------------------------------------------------------------------
  -- Undotree — visual undo history browser
  -- <leader>u to open
  -- --------------------------------------------------------------------------
  {
    "mbbill/undotree",
    cond  = not_vscode,
    event = "VeryLazy",
    keys  = {
      { "<leader>u", ":UndotreeShow<CR>", desc = "Open undotree" },
    },
  },

  -- --------------------------------------------------------------------------
  -- nvim-window — interactive window picker
  -- <leader><leader> shows labels; press the label letter to jump
  -- --------------------------------------------------------------------------
  {
    "https://gitlab.com/yorickpeterse/nvim-window.git",
    cond  = not_vscode,
    event = "VeryLazy",
    keys  = {
      {
        "<leader><leader>",
        function() require("nvim-window").pick() end,
        desc = "Pick window",
      },
    },
    config = function()
      require("nvim-window").setup({})
    end,
  },

  -- --------------------------------------------------------------------------
  -- WinShift — move and swap windows interactively
  -- <C-W><C-M> / <C-W>m  enter Win-Move mode
  -- <C-W>x               swap two windows
  -- --------------------------------------------------------------------------
  {
    "sindrets/winshift.nvim",
    cond  = not_vscode,
    event = "VeryLazy",
    keys  = {
      { "<C-W><C-M>", "<cmd>WinShift<CR>",      desc = "Win-Move mode" },
      { "<C-W>m",     "<cmd>WinShift<CR>",      desc = "Win-Move mode" },
      { "<C-W>x",     "<cmd>WinShift swap<CR>", desc = "Swap windows" },
      { "<C-M-H>",    "<cmd>WinShift left<CR>",  desc = "Move window left" },
      { "<C-M-J>",    "<cmd>WinShift down<CR>",  desc = "Move window down" },
      { "<C-M-K>",    "<cmd>WinShift up<CR>",    desc = "Move window up" },
      { "<C-M-L>",    "<cmd>WinShift right<CR>", desc = "Move window right" },
    },
    config = function()
      require("winshift").setup()
    end,
  },

  -- ap/vim-css-color → replaced by mini.hipatterns hex_color highlighter

  -- --------------------------------------------------------------------------
  -- vim-suda — read / write files with sudo without restarting Neovim
  -- :SudaRead  [path]   open a root-owned file into current buffer
  -- :SudaWrite [path]   save current buffer with sudo
  -- <leader>W           quick :SudaWrite shortcut
  -- --------------------------------------------------------------------------
  {
    "lambdalisue/vim-suda",
    cond = not_vscode,
    cmd  = { "SudaRead", "SudaWrite" },
    keys = {
      { "<leader>W", "<cmd>SudaWrite<CR>", desc = "Write with sudo" },
    },
  },
}
