-- =============================================================================
-- lua/claude/init.lua — link this Neovim to a Claude Code session
--
-- The Claude Code mod `nvim-link` finds this Neovim through a registry file,
-- then calls M.rpc over the server socket (`nvim --server … --remote-expr`).
-- Claude can open and mark code here and read what is shown; `:ClaudeAsk`
-- queues a question that the mod collects on its next poll.
--
-- Keys (Space i): a ask · p places · c changes · r review · x clear marks · l pick session
-- =============================================================================

local M = {}

local ns = vim.api.nvim_create_namespace("claude")
local dir = vim.fn.stdpath("state") .. "/claude"
local registry = dir .. "/" .. vim.fn.getpid() .. ".json"
local max_places = 50
local max_selection_lines = 200
local max_note = 80

-- The one Claude Code session this Neovim belongs to:
-- { id, base = <commit the session started from>, label, seen = <loop time of its last call> }
local session
-- An owner that has not called for this long (it polls every second) is gone, and the next session may claim.
local stale_ms = 5000
-- Every session that called recently, owner or not, so Space i l can offer them:
-- id -> { label, base, seen, active_at = <epoch ms of the person's last prompt there> }
local candidates = {}
-- A new Neovim waits this long for the sessions that find it, then takes the one the person used last.
local born = vim.uv.now()
local choose_ms = 4000
-- Sessions that moved to another Neovim; the automatic choice skips them until the person picks one.
local declined = {}
-- What Claude opened: { path, line, end_line, note }, newest last
local places = {}
local qf_id
-- Questions from :ClaudeAsk, handed to the mod by its `poll` call. They stay in
-- memory so no other process can add one in the user's name.
local asks = {}

local function notify(text, level)
	vim.notify(text, level or vim.log.levels.INFO, { title = "Claude" })
end

local function relative(path)
	return vim.fn.fnamemodify(path, ":~:.")
end

-- Written to a temp name, then renamed, so the mod never reads half a file.
local function write_json(path, value)
	local tmp = path .. ".tmp"
	local file = assert(io.open(tmp, "w"))
	file:write(vim.json.encode(value))
	file:close()
	assert(os.rename(tmp, path))
end

local function register()
	vim.fn.mkdir(dir, "p")
	write_json(registry, {
		server = vim.v.servername,
		cwd = vim.fn.getcwd(),
		pid = vim.fn.getpid(),
		started = os.time(),
		-- Set in terminals the Claude desktop app opens: the sessions whose panel started this Neovim.
		launched_by = vim.env.CLAUDE_CODE_LAUNCHED_BY_SESSION_IDS,
	})
end

local function set_highlights()
	vim.api.nvim_set_hl(0, "ClaudeMark", { link = "DiffChange", default = true })
	vim.api.nvim_set_hl(0, "ClaudeSign", { link = "DiagnosticWarn", default = true })
	vim.api.nvim_set_hl(0, "ClaudeNote", { link = "DiagnosticVirtualTextWarn", default = true })
end

-- A file Claude opens may have a swap file; its prompt would block the remote call.
local function load(path)
	local group = vim.api.nvim_create_augroup("claude-swap", { clear = true })
	vim.api.nvim_create_autocmd("SwapExists", {
		group = group,
		callback = function()
			vim.v.swapchoice = "o"
		end,
	})
	local buf = vim.fn.bufadd(path)
	local ok, err = pcall(vim.fn.bufload, buf)
	vim.api.nvim_del_augroup_by_id(group)
	if not ok then
		error(err)
	end
	vim.bo[buf].buflisted = true
	return buf
end

local function clamp(value, low, high)
	return math.min(math.max(value, low), high)
end

local function mark(buf, place)
	local last = vim.api.nvim_buf_line_count(buf)
	local first_line = clamp(place.line, 1, last)
	local last_line = clamp(place.end_line, first_line, last)
	for line = first_line, last_line do
		vim.api.nvim_buf_set_extmark(buf, ns, line - 1, 0, {
			line_hl_group = "ClaudeMark",
			sign_text = "▎",
			sign_hl_group = "ClaudeSign",
			priority = 150,
		})
	end
	if place.note and place.note ~= "" then
		vim.api.nvim_buf_set_extmark(buf, ns, first_line - 1, 0, {
			virt_text = { { "◆ Claude: " .. place.note, "ClaudeNote" } },
			virt_text_pos = "eol",
		})
	end
end

local function set_quickfix()
	local items = {}
	for _, place in ipairs(places) do
		items[#items + 1] = { filename = place.path, lnum = place.line, end_lnum = place.end_line, text = place.note or "" }
	end
	if qf_id and vim.fn.setqflist({}, "r", { id = qf_id, title = "Claude", items = items }) == 0 then
		return
	end
	vim.fn.setqflist({}, " ", { title = "Claude", items = items })
	qf_id = vim.fn.getqflist({ id = 0 }).id
end

-- An empty window or the start screen is reused; anything else keeps its tab and the file opens in its own.
local function show(place)
	local current = vim.api.nvim_get_current_buf()
	local is_empty = vim.api.nvim_buf_get_name(current) == "" and not vim.bo[current].modified and vim.bo[current].buftype == ""
	local is_blank = is_empty or vim.bo[current].filetype == "ministarter"
	vim.cmd((is_blank and "drop " or "tab drop ") .. vim.fn.fnameescape(place.path))
	vim.api.nvim_win_set_cursor(0, { clamp(place.line, 1, vim.api.nvim_buf_line_count(0)), 0 })
	vim.cmd("normal! zz")
end

local function is_typing()
	local mode = vim.api.nvim_get_mode().mode
	return mode:match("^[iRct]") ~= nil
end

-- The live visual selection, else the last one when the cursor still sits in it.
local function selection()
	local mode = vim.api.nvim_get_mode().mode
	local is_live = mode:match("^[vV\22]") ~= nil
	local from = vim.fn.getpos(is_live and "v" or "'<")[2]
	local to = vim.fn.getpos(is_live and "." or "'>")[2]
	if from == 0 or to == 0 then
		return nil
	end
	from, to = math.min(from, to), math.max(from, to)
	local cursor = vim.api.nvim_win_get_cursor(0)[1]
	if not is_live and (cursor < from or cursor > to) then
		return nil
	end
	local lines = vim.api.nvim_buf_get_lines(0, from - 1, math.min(to, from + max_selection_lines - 1), false)
	return { start = from, ["end"] = to, text = table.concat(lines, "\n"), is_live = is_live }
end

local ops = {}

-- Sessions whose terminal panel started this Neovim (the desktop app sets the variable in its terminals).
local launchers = vim.split(vim.env.CLAUDE_CODE_LAUNCHED_BY_SESSION_IDS or "", ",", { trimempty = true })

-- Several Claude sessions may find this Neovim. The first keeps it while it runs, the session whose
-- terminal started it takes it from one that only found it, and `force` (/code) takes it from anyone.
local function note_candidate(req, now)
	local known = candidates[req.session]
	candidates[req.session] = {
		label = type(req.label) == "string" and req.label or (known and known.label) or req.session:sub(1, 8),
		base = req.base,
		seen = now,
		active_at = tonumber(req.active_at) or (known and known.active_at) or 0,
	}
end

-- The session that started this Neovim, else the one where the person typed most recently.
local function best_candidate(now)
	local best
	for id, candidate in pairs(candidates) do
		if now - candidate.seen < 2 * stale_ms and not declined[id] then
			local score = vim.tbl_contains(launchers, id) and math.huge or candidate.active_at
			if not best or score > best.score then
				best = { id = id, score = score, candidate = candidate }
			end
		end
	end
	return best
end

local function claim(req)
	if type(req.session) ~= "string" then
		return false, "No Claude session given"
	end
	local now = vim.uv.now()
	note_candidate(req, now)
	if not session and not req.force then
		if now - born < choose_ms then
			return false, "Neovim is still choosing a Claude session"
		end
		local best = best_candidate(now)
		if best and best.id ~= req.session then
			-- The chosen session may be linked elsewhere; its next hello answers `picked`.
			session = { id = best.id, base = best.candidate.base, label = best.candidate.label, seen = now, forced = false, pending = true }
			vim.cmd.redrawstatus()
			notify(("Linked to Claude session %s. Space i l switches."):format(session.label))
		end
	end
	local is_owner = session and session.id == req.session
	local is_launcher = vim.tbl_contains(launchers, req.session)
	local is_free = not session or now - session.seen >= stale_ms
	if not (is_owner or is_free or req.force or (is_launcher and not session.forced)) then
		return false, ("Neovim is linked to another Claude session (%s)"):format(session.label)
	end
	local is_new = not session or session.id ~= req.session
	local label = type(req.label) == "string" and req.label
		or (not is_new and session.label)
		or req.session:sub(1, 8)
	local forced = req.force == true or (not is_new and session.forced) or false
	session = { id = req.session, base = req.base, label = label, seen = now, forced = forced }
	if is_new then
		vim.cmd.redrawstatus()
		notify(("Linked to Claude session %s. Space i l switches."):format(label))
	end
	return true
end

-- Space i l: the person picks which running Claude session this Neovim belongs to.
function M.pick()
	local now = vim.uv.now()
	local choices = {}
	for id, candidate in pairs(candidates) do
		if now - candidate.seen < 2 * stale_ms then
			choices[#choices + 1] = vim.tbl_extend("force", candidate, { id = id })
		end
	end
	if #choices == 0 then
		notify("No Claude session has found this Neovim yet. Run /code in the session you want.", vim.log.levels.WARN)
		return
	end
	table.sort(choices, function(a, b) return a.label < b.label end)
	vim.ui.select(choices, {
		prompt = "Link Neovim to Claude session",
		format_item = function(choice)
			return (session and session.id == choice.id and "● " or "  ") .. choice.label
		end,
	}, function(choice)
		if not choice then
			return
		end
		declined[choice.id] = nil
		session = { id = choice.id, base = choice.base, label = choice.label, seen = vim.uv.now(), forced = true, pending = true }
		vim.cmd.redrawstatus()
		notify("Linked to Claude session " .. choice.label)
	end)
end

function ops.link()
	return { ok = true, server = vim.v.servername, cwd = vim.fn.getcwd() }
end

function ops.open(req)
	local added = {}
	-- Every path is checked before anything is marked, so a bad one changes nothing.
	for _, item in ipairs(type(req.places) == "table" and req.places or {}) do
		local path = type(item.path) == "string" and vim.fn.fnamemodify(item.path, ":p") or ""
		if vim.fn.filereadable(path) == 0 then
			return { error = "No such file: " .. tostring(item.path) }
		end
		local line = tonumber(item.line) or 1
		local note = type(item.note) == "string" and item.note ~= "" and item.note:sub(1, max_note) or nil
		added[#added + 1] = { path = path, line = line, end_line = tonumber(item.end_line) or line, note = note }
	end
	if #added == 0 then
		return { error = "No places given" }
	end
	for _, place in ipairs(added) do
		mark(load(place.path), place)
		places[#places + 1] = place
	end
	while #places > max_places do
		table.remove(places, 1)
	end
	set_quickfix()

	local first = added[1]
	local where = relative(first.path) .. ":" .. first.line
	if is_typing() then
		notify(("Claude marked %s. Space i p lists Claude's places."):format(where))
		return { shown = false, reason = "The user is typing, so the places were marked and listed but not opened." }
	end
	show(first)
	notify(("Claude opened %s%s"):format(where, first.note and (" · " .. first.note) or ""))
	return { shown = true }
end

local function is_file(buf)
	return vim.api.nvim_buf_get_name(buf) ~= "" and vim.bo[buf].buftype == ""
end

-- The window a person reads in a tab: the focused one, else the last-used file
-- window, so a focused file tree or quickfix list still reports the file beside it.
local function file_window(tab)
	local focused = vim.api.nvim_tabpage_get_win(tab)
	if is_file(vim.api.nvim_win_get_buf(focused)) then
		return focused
	end
	local number = vim.api.nvim_tabpage_get_number(tab)
	local previous = vim.fn.win_getid(vim.fn.tabpagewinnr(number, "#"), number)
	if previous ~= 0 and is_file(vim.api.nvim_win_get_buf(previous)) then
		return previous
	end
	for _, win in ipairs(vim.api.nvim_tabpage_list_wins(tab)) do
		if vim.api.nvim_win_get_config(win).relative == "" and is_file(vim.api.nvim_win_get_buf(win)) then
			return win
		end
	end
	return nil
end

local function state()
	local tabs = {}
	for _, tab in ipairs(vim.api.nvim_list_tabpages()) do
		local win = file_window(tab)
		if win then
			tabs[#tabs + 1] = relative(vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(win)))
		end
	end
	local win = file_window(0)
	local buf = win and vim.api.nvim_win_get_buf(win)
	-- A selection exists only in the focused window.
	local is_focused = win == vim.api.nvim_get_current_win()
	return {
		cwd = vim.fn.getcwd(),
		file = buf and relative(vim.api.nvim_buf_get_name(buf)) or vim.NIL,
		line = win and vim.api.nvim_win_get_cursor(win)[1] or 0,
		mode = vim.api.nvim_get_mode().mode,
		modified = buf and vim.bo[buf].modified or false,
		selection = is_focused and selection() or vim.NIL,
		tabs = tabs,
		places = #places,
	}
end

function ops.state()
	return state()
end

-- The mod's regular call: what is shown now, plus the questions queued since the last poll.
function ops.poll()
	local taken = asks
	asks = {}
	local answer = state()
	answer.asks = taken
	return answer
end

function ops.clear()
	M.clear()
	return { ok = true }
end

-- Entry point for the mod: one JSON request in, one JSON answer out.
function M.rpc(raw)
	local ok, req = pcall(vim.json.decode, raw)
	if not ok then
		return vim.json.encode({ error = "Bad JSON: " .. tostring(req) })
	end
	if type(req) == "table" and req.op == "hello" and type(req.session) == "string" then
		-- A session linked elsewhere announces itself so Space i l can offer it; `picked` tells it to move here.
		local now = vim.uv.now()
		note_candidate(req, now)
		if req.decline then
			-- The session stays with a newer Neovim; skip it from now on unless the person picks it.
			declined[req.session] = true
			if session and session.id == req.session then
				session = nil
				vim.cmd.redrawstatus()
			end
			return vim.json.encode({ ok = true, picked = false })
		end
		if session and session.id == req.session and not session.pending then
			-- Sessions say hello only to Neovims they are not linked to: the owner moved to another Neovim.
			declined[req.session] = true
			session = nil
			vim.cmd.redrawstatus()
		end
		if not session and now - born >= choose_ms and not declined[req.session] then
			claim({ session = req.session, label = req.label, base = req.base, active_at = req.active_at })
			-- A session that only says hello is linked elsewhere; it moves here when this answers `picked`.
			if session and session.id == req.session then
				session.pending = true
			end
		end
		return vim.json.encode({ ok = true, picked = session ~= nil and session.id == req.session })
	end
	if type(req) ~= "table" or not ops[req.op] then
		return vim.json.encode({ error = "Unknown request" })
	end
	local is_owner, reason = claim(req)
	if not is_owner then
		return vim.json.encode({ error = reason, busy = true })
	end
	local done, result = pcall(ops[req.op], req)
	return vim.json.encode(done and result or { error = tostring(result) })
end

function M.status()
	return session and ("◆ Claude: " .. session.label) or ""
end

function M.ask(opts)
	if not session then
		notify("No Claude Code session is linked to this Neovim.", vim.log.levels.WARN)
		return
	end
	local path = vim.api.nvim_buf_get_name(0)
	if path == "" or vim.bo.buftype ~= "" then
		notify("Open a file first, then ask about its lines.", vim.log.levels.WARN)
		return
	end
	local from, to = opts.line1, opts.line2
	local text = table.concat(vim.api.nvim_buf_get_lines(0, from - 1, math.min(to, from + max_selection_lines - 1), false), "\n")
	local function send(question)
		if not question or vim.trim(question) == "" then
			return
		end
		asks[#asks + 1] = {
			path = relative(path),
			start = from,
			["end"] = to,
			filetype = vim.bo.filetype,
			text = text,
			question = vim.trim(question),
		}
		notify("Sent to Claude")
	end
	if opts.args ~= "" then
		send(opts.args)
	else
		vim.ui.input({ prompt = ("Ask Claude about lines %d-%d: "):format(from, to) }, send)
	end
end

function M.places()
	if #places == 0 then
		notify("Claude has not opened any places yet.")
		return
	end
	set_quickfix()
	local nr = vim.fn.getqflist({ id = qf_id, nr = 0 }).nr
	vim.cmd(nr .. "chistory")
	vim.cmd("copen")
end

-- Side-by-side diffs do not fit a narrow terminal panel; stack them there.
function M.changes()
	local ok, diffview = pcall(require, "diffview")
	if not ok then
		notify("diffview.nvim is not installed.", vim.log.levels.WARN)
		return
	end
	-- One changes view at a time: an open one is replaced, not stacked in another tab.
	local lib = require("diffview.lib")
	for _, view in ipairs({ unpack(lib.views) }) do
		view:close()
		lib.dispose_view(view)
	end
	local layout = vim.o.columns < 140 and "diff2_vertical" or "diff2_horizontal"
	local plain = not require("config.icons").nerd
	diffview.setup({
		view = { default = { layout = layout }, file_history = { layout = layout } },
		use_icons = not plain,
		icons = plain and { folder_closed = "▸", folder_open = "▾" } or nil,
		signs = plain and { fold_closed = "▸", fold_open = "▾", done = "✓" } or nil,
	})
	local base = session and session.base
	vim.cmd("DiffviewOpen " .. (base or "HEAD"))
	if not base then
		notify("No starting point for this session, so this shows all uncommitted changes.")
	end
end

function M.review()
	vim.ui.input({ prompt = "Pull request number (empty lists open PRs): " }, function(number)
		if number == nil then
			return
		end
		if vim.trim(number) == "" then
			vim.cmd("Octo pr list")
			return
		end
		vim.cmd("Octo pr edit " .. vim.trim(number))
		notify("Space v s starts a review, Space v r resumes drafts, including Claude's.")
	end)
end

function M.clear()
	for _, buf in ipairs(vim.api.nvim_list_bufs()) do
		vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
	end
	places = {}
	set_quickfix()
end

function M.setup()
	set_highlights()
	register()

	local group = vim.api.nvim_create_augroup("claude", { clear = true })
	vim.api.nvim_create_autocmd("ColorScheme", { group = group, callback = set_highlights })
	vim.api.nvim_create_autocmd("DirChanged", { group = group, callback = register })
	vim.api.nvim_create_autocmd("VimLeavePre", {
		group = group,
		callback = function()
			os.remove(registry)
		end,
	})

	vim.api.nvim_create_user_command("ClaudeAsk", M.ask, { range = true, nargs = "*", desc = "Ask Claude about these lines" })
	vim.api.nvim_create_user_command("ClaudePlaces", M.places, { desc = "List the places Claude opened" })
	vim.api.nvim_create_user_command("ClaudeChanges", M.changes, { desc = "Show the changes made in this Claude session" })
	vim.api.nvim_create_user_command("ClaudeReview", M.review, { desc = "Review a pull request" })
	vim.api.nvim_create_user_command("ClaudeClear", M.clear, { desc = "Clear Claude's marks and places" })
	vim.api.nvim_create_user_command("ClaudeLink", M.pick, { desc = "Link Neovim to a Claude session" })

	local map = vim.keymap.set
	map("n", "<leader>ia", "<cmd>ClaudeAsk<cr>", { desc = "Ask Claude about this line" })
	map("x", "<leader>ia", ":ClaudeAsk<cr>", { desc = "Ask Claude about the selection" })
	map("n", "<leader>ip", M.places, { desc = "Claude's places" })
	map("n", "<leader>ic", M.changes, { desc = "Changes this session" })
	map("n", "<leader>ir", M.review, { desc = "Review a pull request" })
	map("n", "<leader>ix", M.clear, { desc = "Clear Claude's marks" })
	map("n", "<leader>il", M.pick, { desc = "Link to a Claude session" })
end

return M
