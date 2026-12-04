-- =============================================================================
-- lua/config/icons.lua — Nerd Font glyphs, or plain characters where the font has none
--
-- Nerd Font glyphs sit in Unicode's private use areas. The Claude desktop
-- app's terminal panel draws with a font that has nothing there, so every
-- such glyph shows as a box. Plugins ship them in their defaults, so each one
-- that draws icons passes its icon table through M.plain.
-- =============================================================================

local M = {}

M.nerd = vim.env.TERM_PROGRAM ~= "claude-desktop"

local function is_private(codepoint)
	return (codepoint >= 0xE000 and codepoint <= 0xF8FF) or codepoint >= 0xF0000
end

-- A copy of `value` with every Nerd Font glyph in its strings replaced by `fallback` (default "•").
function M.plain(value, fallback)
	fallback = fallback or "•"
	if type(value) == "string" then
		local chars = {}
		for _, codepoint in ipairs(vim.fn.str2list(value)) do
			chars[#chars + 1] = is_private(codepoint) and fallback or vim.fn.nr2char(codepoint)
		end
		return table.concat(chars)
	end
	if type(value) == "table" then
		local copy = {}
		for key, item in pairs(value) do
			copy[key] = M.plain(item, fallback)
		end
		return copy
	end
	return value
end

-- which-key's key names, as its README gives them for terminals without a Nerd Font.
M.which_key_keys = {
	Up = "<Up> ", Down = "<Down> ", Left = "<Left> ", Right = "<Right> ",
	C = "<C-…> ", M = "<M-…> ", D = "<D-…> ", S = "<S-…> ",
	CR = "<CR> ", Esc = "<Esc> ", ScrollWheelDown = "<ScrollWheelDown> ", ScrollWheelUp = "<ScrollWheelUp> ",
	NL = "<NL> ", BS = "<BS> ", Space = "<Space> ", Tab = "<Tab> ",
	F1 = "<F1>", F2 = "<F2>", F3 = "<F3>", F4 = "<F4>", F5 = "<F5>", F6 = "<F6>",
	F7 = "<F7>", F8 = "<F8>", F9 = "<F9>", F10 = "<F10>", F11 = "<F11>", F12 = "<F12>",
}

return M
