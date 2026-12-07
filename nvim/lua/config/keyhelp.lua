-- =============================================================================
-- lua/config/keyhelp.lua — which-key groups that follow the current buffer
--
-- Octo and diffview put their own keys under Space (localleader), on prefixes
-- the rest of the config uses for something else: Space c is "code" in a
-- source file, "comment" in a pull request and "conflict" in a diff. which-key
-- reads a group's name each time it draws, so one spec per prefix names it for
-- the buffer in front, and a group with no keys in that buffer stays hidden.
--
-- Space ? lists only the keys of the current buffer, searchable, and runs the one picked.
-- =============================================================================

local M = {}

-- Which plugin owns the buffer: "octo", "diffview" or nil.
local function context(buf)
	local name = vim.api.nvim_buf_get_name(buf)
	local filetype = vim.bo[buf].filetype
	if filetype:match("^octo") or name:match("^octo://") then
		return "octo"
	end
	if filetype:match("^Diffview") or name:match("^diffview://") then
		return "diffview"
	end
	-- The working-tree side of a diff is the real file, so ask diffview whether this tab is its view.
	local diffview = package.loaded["diffview.lib"]
	if diffview and diffview.get_current_view() then
		return "diffview"
	end
end

local function has_claude_marks(buf)
	local ns = vim.api.nvim_get_namespaces().claude
	return ns ~= nil and #vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, { limit = 1 }) > 0
end

-- Group names under Space, per context. `default` applies everywhere else.
local groups = {
	a   = { octo = "assignee" },
	c   = { default = "code", octo = "comment", diffview = "conflict" },
	cs  = { diffview = "take a whole side" },
	d   = { octo = "discussion" },
	f   = { default = "format" },
	g   = { default = "git", octo = "git, go to issue" },
	gh  = { default = "git hunk" },
	gw  = { default = "git worktree" },
	i   = { default = "claude", octo = "claude, issue state" },
	l   = { octo = "label" },
	n   = { octo = "notification" },
	p   = { octo = "pull request" },
	pr  = { octo = "rebase and merge" },
	ps  = { octo = "squash and merge" },
	q   = { octo = "close window, approve PR" },
	r   = { octo = "reaction, thread" },
	s   = { octo = "suggestion, stack" },
	t   = { default = "trim" },
	v   = { octo = "review, reviewer" },
}

-- Whether the buffer has keys of its own under Space + prefix. Prefixes such as
-- Space p are a plain global key until octo adds its keys below them.
local function has_local_keys(buf, prefix)
	local start = vim.keycode("<leader>" .. prefix)
	for _, map in ipairs(vim.api.nvim_buf_get_keymap(buf, "n")) do
		local lhs = vim.keycode(map.lhs)
		if #lhs > #start and lhs:sub(1, #start) == start then
			return true
		end
	end
	return false
end

local function group_name(names, prefix)
	return function()
		local buf = vim.api.nvim_get_current_buf()
		local ctx = context(buf)
		local name = names.default
		if ctx and names[ctx] and has_local_keys(buf, prefix) then
			name = names[ctx]
		end
		if prefix == "i" and has_claude_marks(buf) then
			return (name or "claude") .. " (marks in this file)"
		end
		return name
	end
end

-- Keys that quickfix windows have without a mapping, so no keymap list shows them.
local function quickfix_keys()
	local info = vim.fn.getwininfo(vim.api.nvim_get_current_win())[1]
	local list = info.loclist == 1 and vim.fn.getloclist(0, { title = 0 }) or vim.fn.getqflist({ title = 0 })
	local entry = list.title == "Claude" and "place" or "entry"
	return {
		{ lhs = "<CR>", desc = "Open this " .. entry },
		{ lhs = "<C-W><CR>", desc = "Open this " .. entry .. " in a split" },
	}
end

-- Plugins whose own help explains their keys better than their bare mappings do.
local native_help = { fugitive = "g?", ["neo-tree"] = "?", undotree = "?" }

-- which-key cannot list only this buffer's keys: it counts every key under
-- <localleader> as buffer-local, and localleader is Space like leader. So the
-- buffer's normal-mode keymaps go into an fzf-lua list; Enter runs the key.
function M.show_buffer_keys()
	local help = native_help[vim.bo.filetype]
	if help then
		vim.api.nvim_feedkeys(vim.keycode(help), "m", false)
		return
	end
	local keys = {}
	for _, map in ipairs(vim.api.nvim_buf_get_keymap(0, "n")) do
		-- which-key's own trigger keys and keys a plugin disables are not this buffer's features.
		local desc = map.desc or ""
		local hidden = desc:match("^which%-key%-trigger") or desc:match("_ignore$")
		if not map.lhs:match("^<Plug>") and not hidden then
			if desc == "" then
				desc = map.rhs or "(no description)"
			end
			keys[#keys + 1] = { lhs = vim.fn.keytrans(vim.keycode(map.lhs)), desc = desc }
		end
	end
	if vim.bo.buftype == "quickfix" then
		vim.list_extend(keys, quickfix_keys())
	end
	if #keys == 0 then
		vim.notify("This buffer has no keys of its own. Press Space and wait to see the global ones.")
		return
	end
	table.sort(keys, function(a, b) return a.lhs < b.lhs end)

	local lines, by_line = {}, {}
	for _, key in ipairs(keys) do
		local line = string.format("%-16s %s", (key.lhs:gsub("<Space>", "Space ")), key.desc)
		lines[#lines + 1] = line
		by_line[line] = key.lhs
	end
	require("fzf-lua").fzf_exec(lines, {
		prompt = "Keys> ",
		winopts = { title = " Keys for this buffer (Enter runs one) " },
		actions = {
			default = function(selected)
				local lhs = selected and by_line[selected[1]]
				if lhs then
					vim.api.nvim_feedkeys(vim.keycode(lhs), "m", false)
				end
			end,
		},
	})
end

function M.setup()
	local spec = {
		{ "<leader>?", M.show_buffer_keys, desc = "Keys for this buffer" },
		{ "<leader>1", desc = "Go to tab 1 (2 to 9 likewise)" },
	}
	for tab = 2, 9 do
		spec[#spec + 1] = { "<leader>" .. tab, hidden = true }
	end
	for prefix, names in pairs(groups) do
		spec[#spec + 1] = { "<leader>" .. prefix, group = group_name(names, prefix) }
	end
	require("which-key").add(spec)
end

return M
