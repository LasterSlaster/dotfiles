-- =============================================================================
-- init.lua — Neovim entry point
-- =============================================================================
-- Leader key MUST be set before lazy.nvim loads plugins so all plugin
-- keymaps inherit the correct leader.
vim.g.mapleader = " "
vim.g.maplocalleader = " "

-- Icons fall back to plain characters where the font has no Nerd Font glyphs
-- (the Claude desktop terminal panel): see lua/config/icons.lua
vim.g.have_nerd_font = require("config.icons").nerd

-- Disable unused providers to suppress :checkhealth warnings
vim.g.loaded_perl_provider = 0
vim.g.loaded_ruby_provider = 0
vim.g.loaded_node_provider = 0
vim.g.loaded_python3_provider = 0

-- Bootstrap lazy.nvim and load all plugin specs from lua/plugins/
require("config.lazy")

-- Core Neovim settings (options, keymaps, autocmds are loaded after plugins
-- so that plugin-provided functions/commands are available if needed)
require("config.options")
require("config.keymaps")
require("config.autocmds")

-- Link to Claude Code sessions (Space i): see lua/claude/init.lua
require("claude").setup()
