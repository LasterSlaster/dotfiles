local wezterm = require("wezterm")
local act = wezterm.action

-- config_builder() reports unknown or mistyped options instead of ignoring them.
local config = wezterm.config_builder()

-- Window background opacity (0.0 fully transparent, 1.0 fully opaque)
config.window_background_opacity = 0.7
config.text_background_opacity = 0.8
config.macos_window_background_blur = 22

-- Matches the rose-pine colorscheme in Neovim
config.color_scheme = "rose-pine-moon"

config.hide_tab_bar_if_only_one_tab = true
config.tab_bar_at_bottom = true

config.font = wezterm.font("Hack Nerd Font")

-- Option+Left/Right send Alt-b/Alt-f, which zsh and most line editors read as backward-word/forward-word
config.keys = {
  { key = "LeftArrow", mods = "OPT", action = act.SendString("\x1bb") },
  { key = "RightArrow", mods = "OPT", action = act.SendString("\x1bf") },
}

return config
