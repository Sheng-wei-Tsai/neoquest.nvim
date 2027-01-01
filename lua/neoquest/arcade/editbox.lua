-- Shared real Vim edit buffer, key counting, goal checks, and lock blocking
-- Used by both Arcade (arena.lua) and Duel (duel.lua).
local M = {}
-- LuaJIT bundled with Neovim 0.9 miscompiles tight loops in some modules.
if jit and vim.fn.has('nvim-0.10') == 0 then jit.off(true, true) end

local api = vim.api
local fn = vim.fn
local session = require('neoquest.arcade.session')

local EDIT_NS = api.nvim_create_namespace('neoquest_editbox_marks')
local box_seq = 0

-- Lines of text on the screen at most, and what <C-d> and <C-u> move. The same on every screen, in
-- Arcade and in Duel, so these keys end on the same line everywhere.
M.MAX_LINES = 8
M.SCROLL_LINES = M.MAX_LINES / 2

function M.mode_display()
  local m = api.nvim_get_mode().mode
  local c = m:sub(1, 1)
  if c == 'n' then
    if m:sub(1, 2) == 'no' then return 'OP-PENDING', 'o' end
    return 'NORMAL', 'n'
  elseif c == 'i' then
    return 'INSERT', 'i'
  elseif m == 'v' then
    return 'VISUAL', 'v'
  elseif m == 'V' then
    return 'V-LINE', 'v'
  elseif c == '\22' then
    return 'V-BLOCK', 'v'
  elseif c == 'R' then
    return 'REPLACE', 'r'
  elseif c == 's' or c == 'S' or c == '\19' then
    return 'SELECT', 's'
  elseif c == 'c' then
    return 'COMMAND', 'c'
  end
  return m:upper(), c
end

-- True for an exercise that is more than plain moves (hjkl, words) to a target, or such
-- moves and one insertion at rep.mark. The coach can plan a route for those simple ones only.
function M.is_multi_step(rep)
  local solution = rep and rep.solution or ''
  if rep and rep.goal and rep.goal.lines then
    return not (rep.mark and solution:match('^[hjkl]*i[^<]*<Esc>$'))
  end
  return not solution:match('^[hjklwbeWBE]*$')
end

local function is_recording()
  return fn.reg_recording() ~= ''
end

function M.is_goal_met(rep, buf, win)
  if not rep or not buf or not api.nvim_buf_is_valid(buf) or not win or not api.nvim_win_is_valid(win) then
    return false
  end
  -- The q that ends a recording belongs to this exercise, not to the next one.
  if is_recording() and M.is_multi_step(rep) then return false end
  local mode = api.nvim_get_mode().mode
  if mode ~= (rep.mode or 'n') then
    return false
  end
  if rep.goal and rep.goal.cursor then
    local cur = api.nvim_win_get_cursor(win)
    if cur[1] ~= rep.goal.cursor[1] or cur[2] ~= rep.goal.cursor[2] then
      return false
    end
  end
  if rep.goal and rep.goal.lines then
    local lines = api.nvim_buf_get_lines(buf, 0, -1, false)
    if #lines ~= #rep.goal.lines then return false end
    for i = 1, #lines do
      if lines[i] ~= rep.goal.lines[i] then return false end
    end
  end
  return true
end

-- Describes the first change outside the target, which the goal check would reject without a reason.
-- Movement reps have no line to edit, so any change there counts. An edit in several steps can
-- pass through any text on the way, so nothing counts there.
function M.stray_change(rep, buf)
  if not rep or not buf or not api.nvim_buf_is_valid(buf) then return nil end
  if rep.goal and rep.goal.lines and M.is_multi_step(rep) then return nil end
  local lines = api.nvim_buf_get_lines(buf, 0, -1, false)
  local target = rep.goal and rep.goal.lines and rep.mark and rep.mark[1] or nil
  if #lines < #rep.lines then return 'A line was deleted' end
  if #lines > #rep.lines then return 'A line was added' end
  for i = 1, #lines do
    if i ~= target and lines[i] ~= rep.lines[i] then return string.format('Line %d changed', i) end
  end
  return nil
end

-- Pure model of the motions taught so far (0-based columns). Used only to
-- suggest a route, never to judge a rep. Checked against real Neovim in tests/deck.lua.
local function char_class(ch, big)
  if ch == '' or ch:match('%s') then return 0 end
  if big or ch:match('[%w_]') then return 1 end
  return 2
end

function M.motion(lines, r, c, want, key)
  local function len(row) return #(lines[row] or '') end
  local function cls(row, col, big) return char_class((lines[row] or ''):sub(col + 1, col + 1), big) end
  if key == 'h' then
    if c == 0 then return nil end
    return r, c - 1, c - 1
  elseif key == 'l' then
    if c >= len(r) - 1 then return nil end
    return r, c + 1, c + 1
  elseif key == 'j' or key == 'k' then
    local nr = r + (key == 'j' and 1 or -1)
    if nr < 1 or nr > #lines then return nil end
    return nr, math.max(0, math.min(want, len(nr) - 1)), want
  end

  local lower = key:lower()
  local big = key ~= lower
  local back = lower == 'b'
  local nr, nc = r, c
  -- Step one character, crossing lines. Returns false at the end of the buffer.
  local function step()
    if back then
      if nc > 0 then nc = nc - 1 return true end
      if nr == 1 then return false end
      nr = nr - 1
      nc = math.max(0, len(nr) - 1)
    else
      if nc < len(nr) - 1 then nc = nc + 1 return true end
      if nr == #lines then return false end
      nr, nc = nr + 1, 0
    end
    return true
  end

  if lower == 'w' then
    local start, row = cls(nr, nc, big), nr
    while start ~= 0 and nr == row and cls(nr, nc, big) == start do
      if not step() then return nil end
    end
    while cls(nr, nc, big) == 0 and len(nr) > 0 do
      if not step() then return nil end
    end
  else
    -- e and b are mirror images: leave the current spot, skip blanks, run to the word's far edge.
    if not step() then return nil end
    while cls(nr, nc, big) == 0 do
      if not step() then return nil end
    end
    local word, d = cls(nr, nc, big), back and -1 or 1
    while nc + d >= 0 and nc + d < len(nr) and cls(nr, nc + d, big) == word do nc = nc + d end
  end
  return nr, nc, nc
end

-- Shortest route from the cursor to the target, using only keys this rep has taught.
-- Stays on the rep's own solution when the player is already part-way along it.
local function route(rep, lines, r, c, want, tr, tc)
  local moves = rep.goal.lines and (rep.solution:match('^([hjkl]*)i') or '') or rep.solution
  local pr, pc, pw = rep.cursor[1], rep.cursor[2], rep.cursor[2]
  for i = 1, #moves do
    pr, pc, pw = M.motion(lines, pr, pc, pw, moves:sub(i, i))
    if not pr then break end
    if pr == r and pc == c then return moves:sub(i + 1) end
  end

  local keys = { 'h', 'j', 'k', 'l' }
  if moves:find('[wbeWBE]') then
    -- The first word lesson teaches only w and b, so never suggest e there.
    local taught = moves:find('[WBE]') and { 'W', 'B', 'E', 'w', 'b', 'e' }
      or (moves:find('e') and { 'w', 'b', 'e' } or { 'w', 'b' })
    for i = #taught, 1, -1 do table.insert(keys, 1, taught[i]) end
  end
  local queue, head = { { r, c, want, '' } }, 1
  local seen = { [r .. ':' .. c .. ':' .. want] = true }
  while queue[head] do
    local n = queue[head]
    head = head + 1
    if n[1] == tr and n[2] == tc then return n[4] end
    for _, key in ipairs(keys) do
      local nr, nc, nw = M.motion(lines, n[1], n[2], n[3], key)
      if nr then
        local id = nr .. ':' .. nc .. ':' .. nw
        if not seen[id] then
          seen[id] = true
          queue[#queue + 1] = { nr, nc, nw, n[4] .. key }
        end
      end
    end
  end
  return ''
end

function M.format_move_steps(moves)
  local parts, i = {}, 1
  while i <= #moves do
    local ch, j = moves:sub(i, i), i + 1
    while moves:sub(j, j) == ch do j = j + 1 end
    parts[#parts + 1] = string.format('%s (%dx)', ch, j - i)
    i = j
  end
  return table.concat(parts, ', ')
end

-- Movement guidance from the current cursor. Second value is true while the player is
-- still getting closer (a normal next step, not a mistake).
local function move_hint(rep, lines, win, tr, tc, place)
  local cur = api.nvim_win_get_cursor(win)
  local r, c = cur[1], cur[2]
  if (r == rep.cursor[1] and c == rep.cursor[2]) or (r == tr and c == tc) then return nil end
  local want = math.min(vim.fn.getcurpos(win)[5] - 1, 999)
  local moves = route(rep, lines, r, c, math.max(want, c), tr, tc)
  if moves == '' then return nil end
  local budget = rep.goal.lines and #(rep.solution:match('^([hjkl]*)i') or '') or rep.par
  local on_track = #moves < budget
  return string.format('%s: Press %s to reach %s.', on_track and 'Next' or 'From here',
    M.format_move_steps(moves), place), on_track
end

-- For edits in several steps. There are many good ways, so this never judges the way there.
-- It only says what is still different once the player has used more keys than par.
local function difference(rep, lines, keys)
  if is_recording() then
    return vim.deep_equal(lines, rep.goal.lines) and 'Text matches! Press q to stop recording.' or nil
  end
  if keys <= (rep.par or 0) or vim.deep_equal(lines, rep.lines) then return nil end
  local extra = #lines - #rep.goal.lines
  if extra ~= 0 then
    local n = math.abs(extra)
    return string.format('%d line%s too %s. Press u to take back a change.', n, n == 1 and '' or 's', extra > 0 and 'many' or 'few')
  end
  for i, line in ipairs(lines) do
    if line ~= rep.goal.lines[i] then
      return string.format('Line %d is not as wanted yet. Press u to take back a change.', i)
    end
  end
end

-- Returns recovery guidance when the player made a wrong move or typed wrong text
-- on the target line, plus true when it is only the next step of a good route.
-- hide_moves keeps the route secret (goal-only reps before the player asks for help).
-- keys is how many the player has used in this rep.
function M.recovery_hint(rep, buf, win, mode_kind, hide_moves, keys)
  if not rep or not buf or not api.nvim_buf_is_valid(buf) or not win or not api.nvim_win_is_valid(win) then
    return nil
  end
  local lines = api.nvim_buf_get_lines(buf, 0, -1, false)

  if M.is_multi_step(rep) then
    if mode_kind ~= 'n' then return nil end
    if rep.goal.lines then return difference(rep, lines, keys or 0), true end
    if is_recording() and vim.deep_equal(api.nvim_win_get_cursor(win), rep.goal.cursor) then
      return 'On target! Press q to stop recording.', true
    end
    return nil
  end

  if rep.goal and rep.goal.lines then
    local target_row = (rep.mark and rep.mark[1]) or 1
    local orig_line = rep.lines[target_row] or ''
    local goal_line = rep.goal.lines[target_row] or ''
    local cur_line = lines[target_row] or ''
    if cur_line ~= orig_line and cur_line ~= goal_line then
      if mode_kind == 'i' and rep.mark then
        local ins_col = rep.mark[2]
        local prefix = orig_line:sub(1, ins_col)
        local suffix = orig_line:sub(ins_col + 1)
        local ins_text = goal_line:sub(ins_col + 1, #goal_line - #suffix)
        if cur_line:sub(1, #prefix) == prefix
          and (#suffix == 0 or cur_line:sub(-#suffix) == suffix)
          and #cur_line >= (#prefix + #suffix) then
          local typed = cur_line:sub(#prefix + 1, #cur_line - #suffix)
          if #typed > 0 and ins_text:sub(1, #typed) == typed then
            return nil
          end
        end
      end
      if mode_kind == 'i' then
        return string.format('Wrong text on line %d. Press <Esc>, then u to undo first.', target_row)
      end
      return string.format('Wrong text on line %d. Press u to undo first.', target_row)
    end
    if cur_line == orig_line and mode_kind == 'n' and rep.mark and not hide_moves then
      return move_hint(rep, lines, win, rep.mark[1], rep.mark[2], 'the edit spot')
    end
    return nil
  end

  if rep.goal and rep.goal.cursor and mode_kind == 'n' and not hide_moves then
    return move_hint(rep, lines, win, rep.goal.cursor[1], rep.goal.cursor[2], 'the target')
  end
  return nil
end

function M.is_countable_key(raw_key, mode, extra_ignored)
  if type(raw_key) ~= 'string' or #raw_key == 0 then return false end
  -- Ignore Neovim internal/special key codes (3-byte 0x80 ... sequences like mouse/arrows/K_IGNORE)
  local b1 = raw_key:byte(1)
  if b1 == 0x80 then return false end
  -- A search is part of the solution. The : command line is only for leaving.
  if mode:sub(1, 1) == 'c' then return fn.getcmdtype():match('^[/?=]$') ~= nil end
  -- In Normal mode, ignore meta/quit/help/window-prefix keys and redundant <Esc>
  if mode == 'n' then
    if raw_key == '?' or raw_key == 'Q' or raw_key == 'Z' or raw_key == ':' or raw_key == '\3' or raw_key == '\23' or raw_key == '\27' then
      return false
    end
    if extra_ignored and extra_ignored[raw_key] then
      return false
    end
  end
  return true
end

-- Normal mode keys that take the next key as an argument, so f: and r? are two real keys.
local TAKES_KEY = {}
for k in ('fFtTrmq@`\'"gz'):gmatch('.') do TAKES_KEY[k] = true end

-- Turns vim.on_key calls into the keys that count. read() returns those keys, and true when
-- the call was no typed key but a replay by . or @, or the inside of a command such as D.
-- Needs Neovim 0.10, which passes an empty `typed` for these.
function M.key_reader(extra_ignored)
  local reader, is_argument = {}, false

  function reader.reset() is_argument = false end

  function reader.read(key, typed, mode, blocked)
    if key == '' then return {}, false end
    if typed == '' then return {}, key:byte(1) ~= 0x80 end
    local arg = is_argument
    is_argument = false
    -- Internal codes, including the callbacks of the game's own mappings such as ZZ
    if key:byte(1) == 0x80 then return {}, false end

    local keys = {}
    for _, k in ipairs(session.split_keys(typed)) do
      k = session.plain_key(k)
      if arg and k ~= '\27' and k ~= '\3' then
        keys[#keys + 1] = k
        arg = false
      elseif not (blocked and blocked[k] and mode:match('^[nvV\22]')) then
        if M.is_countable_key(k, mode, extra_ignored) then keys[#keys + 1] = k end
        arg = mode == 'n' and TAKES_KEY[k] == true and not (k == 'q' and is_recording())
      end
    end
    is_argument = arg
    return keys, false
  end

  return reader
end

-- The last search must not light up in the next exercise, and messages such as
-- '3 fewer lines' must not stay on the last row.
function M.clear_leftovers()
  vim.schedule(function()
    if vim.v.hlsearch == 1 then vim.v.hlsearch = 0 end
    if api.nvim_get_mode().mode:sub(1, 1) ~= 'c' then api.nvim_echo({ { '' } }, false, {}) end
  end)
end

-- Neovim does not repaint windows by itself while a search is being typed.
function M.repaint_in_search()
  if fn.getcmdtype():match('^[/?]$') then pcall(vim.cmd, 'redraw') end
end

-- Ends a recording that is still running when an exercise starts over.
function M.stop_recording(rep)
  if is_recording() and M.is_multi_step(rep) and api.nvim_get_mode().mode == 'n' then
    pcall(vim.cmd, 'normal! q')
  end
end

-- What a goal changes, top to bottom: { kind, row, text } for each line to show. kind is WANTED for
-- a line that must read like this, ADD for a new one, REMOVE for one that has to go. row counts in
-- the goal, for REMOVE in the text as it was.
local function changes(rep)
  local from, to, out = rep.lines, rep.goal.lines, {}
  if #from == #to then
    for i, line in ipairs(to) do
      if line ~= from[i] then out[#out + 1] = { kind = 'WANTED', row = i, text = line } end
    end
    return out
  end
  local diff = vim.text and vim.text.diff or vim.diff
  local hunks = diff(table.concat(from, '\n') .. '\n', table.concat(to, '\n') .. '\n', { result_type = 'indices' })
  for _, hunk in ipairs(hunks) do
    local old_row, old_count, row, count = unpack(hunk)
    local kind, lines = old_count == 0 and 'ADD' or 'WANTED', to
    if count == 0 then kind, lines, row, count = 'REMOVE', from, old_row, old_count end
    for i = row, row + count - 1 do out[#out + 1] = { kind = kind, row = i, text = lines[i] } end
  end
  return out
end

-- Text on the panel around the buffer has to be as wide as it looks in the buffer.
local function expand_tabs(text)
  while text:find('\t', 1, true) do
    text = text:gsub('^([^\t]*)\t', function(head) return head .. (' '):rep(8 - fn.strdisplaywidth(head) % 8) end)
  end
  return text
end

-- The changed lines as rows for a small screen, at most max of them.
function M.wanted_rows(rep, max)
  if not (rep and rep.goal and rep.goal.lines) then return {} end
  local list, rows = changes(rep), {}
  for i, c in ipairs(list) do
    if i == max and #list > max then
      rows[i] = string.format('  ... and %d more lines', #list - max + 1)
      break
    end
    local label = string.format(c.row < 10 and '  %s (line %d):' or '  %s (L%d):', c.kind, c.row)
    rows[i] = string.format(#list > 1 and '%-18s %s' or '%s %s', label, expand_tabs(c.text))
  end
  return rows
end

-- The whole goal for a wide screen: rows of { text, changed }, scrolled to the first change
-- when it has more than max lines, and the number of the first line shown.
function M.goal_rows(rep, max)
  local is_changed, first = {}, nil
  for _, c in ipairs(changes(rep)) do
    first = first or c.row
    if c.kind ~= 'REMOVE' then is_changed[c.row] = true end
  end
  local lines, rows = rep.goal.lines, {}
  local top = math.max(1, math.min((first or 1) - 1, #lines - max + 1))
  for i = top, math.min(#lines, top + max - 1) do
    rows[#rows + 1] = { text = expand_tabs(lines[i]), changed = is_changed[i] }
  end
  return rows, top
end

-- 'without lines 2, 4-6 and 9' for the lines that have to go, else nil.
local function without(rep)
  local ranges, count = {}, 0
  for _, c in ipairs(changes(rep)) do
    if c.kind == 'REMOVE' then
      local last = ranges[#ranges]
      count = count + 1
      if last and c.row == last[2] + 1 then last[2] = c.row else ranges[#ranges + 1] = { c.row, c.row } end
    end
  end
  if count == 0 then return nil end
  for i, r in ipairs(ranges) do ranges[i] = r[1] == r[2] and tostring(r[1]) or r[1] .. '-' .. r[2] end
  local tail = table.remove(ranges)
  local head = #ranges > 0 and table.concat(ranges, ', ') .. ' and ' or ''
  return (count == 1 and 'without line ' or 'without lines ') .. head .. tail
end

-- Title above goal_rows, at most width columns if it can be: the lines to remove, which the goal
-- itself cannot show, and top, the first line shown.
function M.goal_title(rep, top, width)
  local gone = without(rep)
  local from = top > 1 and string.format('from line %d', top) or nil
  if not gone then return string.format('WANTED RESULT (%s):', from or 'Normal mode') end
  local both = from and from .. ', ' .. gone or gone
  local title
  for _, form in ipairs({ { 'WANTED RESULT', both }, { 'WANTED', both }, { 'WANTED RESULT', gone }, { 'WANTED', gone } }) do
    title = string.format('%s (%s):', form[1], form[2])
    if #title <= width then break end
  end
  return title
end

-- True when goal_rows(rep, max) leaves out a line to add or change that a list of list_max rows
-- would name.
function M.needs_list(rep, max, list_max)
  local list = changes(rep)
  local _, top = M.goal_rows(rep, max)
  for _, c in ipairs(list) do
    if c.kind ~= 'REMOVE' and c.row > top + max - 1 then return #list <= list_max end
  end
  return false
end

-- Widest line of the text and its goal
function M.text_width(rep)
  local w = 0
  for _, lines in ipairs({ rep.lines, rep.goal and rep.goal.lines or {} }) do
    for _, line in ipairs(lines) do w = math.max(w, fn.strdisplaywidth(line)) end
  end
  return w
end

-- '- target on line 25, below ' when the next line to reach is scrolled out of view, else ''.
-- An exercise with a task keeps the number to itself: finding the line is the exercise.
function M.offscreen_hint(rep, buf, win)
  if not (rep and rep.goal and buf and api.nvim_buf_is_valid(buf) and win and api.nvim_win_is_valid(win))
    or api.nvim_win_get_buf(win) ~= buf then
    return ''
  end
  local row = rep.goal.cursor and rep.goal.cursor[1]
  if not row then
    local lines = api.nvim_buf_get_lines(buf, 0, -1, false)
    for i = 1, math.max(#lines, #rep.goal.lines) do
      if lines[i] ~= rep.goal.lines[i] then row = math.min(i, #lines) break end
    end
  end
  local top, bottom = unpack(api.nvim_win_call(win, function() return { fn.line('w0'), fn.line('w$') } end))
  if not row or row > api.nvim_buf_line_count(buf) or (row >= top and row <= bottom) then return '' end
  local side = row < top and 'above' or 'below'
  return rep.task and string.format('- target %s ', side) or string.format('- target on line %d, %s ', row, side)
end

function M.create_rep_buffer(rep)
  local buf = api.nvim_create_buf(false, true)
  vim.bo[buf].buftype = 'nofile'
  vim.bo[buf].bufhidden = 'wipe'
  vim.bo[buf].swapfile = false
  vim.bo[buf].modifiable = true
  vim.bo[buf].undolevels = -1
  api.nvim_buf_set_lines(buf, 0, -1, false, (rep and rep.lines) or { '' })
  vim.bo[buf].undolevels = 1000
  vim.bo[buf].modified = false
  return buf
end

function M.set_cursor_clean(win, cursor)
  if not win or not api.nvim_win_is_valid(win) or not cursor then return end
  if api.nvim_get_mode().mode ~= 'n' then
    pcall(vim.cmd, 'stopinsert')
  end
  api.nvim_win_set_cursor(win, cursor)
  pcall(api.nvim_win_call, win, function()
    fn.winrestview({ lnum = cursor[1], col = cursor[2], curswant = cursor[2] })
  end)
end

function M.mark_target(buf, rep, opts)
  if not buf or not api.nvim_buf_is_valid(buf) or not rep then return end
  opts = opts or {}
  api.nvim_buf_clear_namespace(buf, EDIT_NS, 0, -1)
  if opts.hide_target then
    return
  end
  local ascii = opts.ascii == true
  local fog = opts.fog == true

  if rep.goal and rep.goal.cursor then
    local r = rep.goal.cursor[1] - 1
    local c = rep.goal.cursor[2]
    local line = api.nvim_buf_get_lines(buf, r, r + 1, false)[1] or ''
    local end_c = math.min(#line, c + 1)
    pcall(api.nvim_buf_set_extmark, buf, EDIT_NS, r, c, {
      end_row = r,
      end_col = end_c,
      hl_group = 'NeoQuestArcadeTarget',
      priority = 200,
    })
    if not fog then
      pcall(api.nvim_buf_set_extmark, buf, EDIT_NS, r, 0, {
        virt_text = { { ascii and '  <-- TARGET' or '  ◀ target', 'NeoQuestArcadeWarn' } },
        virt_text_pos = 'eol',
      })
    end
  elseif rep.mark then
    local r = rep.mark[1] - 1
    local c = rep.mark[2]
    local line = api.nvim_buf_get_lines(buf, r, r + 1, false)[1] or ''
    local end_c = math.min(#line, c + 1)
    pcall(api.nvim_buf_set_extmark, buf, EDIT_NS, r, c, {
      end_row = r,
      end_col = end_c,
      hl_group = 'NeoQuestArcadeTarget',
      priority = 200,
    })
    if not fog then
      pcall(api.nvim_buf_set_extmark, buf, EDIT_NS, r, 0, {
        virt_text = { { ascii and '  <-- EDIT HERE' or '  ◀ edit here', 'NeoQuestArcadeGood' } },
        virt_text_pos = 'eol',
      })
    end
  end
end

local function close_win_safe(w)
  if w and api.nvim_win_is_valid(w) then
    pcall(api.nvim_win_close, w, true)
  end
end

local function delete_buf_safe(b)
  if b and api.nvim_buf_is_valid(b) then
    pcall(api.nvim_buf_delete, b, { force = true })
  end
end

-- Interactive standalone editbox handle:
--   editbox.open({win_opts, rep, blocked_keys, on_key, on_solve, on_overrun, on_quit}) -> box
--   box.load(rep, blocked_keys, load_opts)
--   box.pause(bool)
--   box.close()
function M.open(opts)
  opts = opts or {}
  box_seq = box_seq + 1
  local ns = api.nvim_create_namespace('neoquest_editbox_key_' .. box_seq)
  local aug = api.nvim_create_augroup('NeoQuestEditBox_' .. box_seq, { clear = true })

  local box = {
    win = nil,
    buf = nil,
    pause_buf = nil,
    rep = nil,
    blocked_set = {},
    rep_keys = 0,
    overrun_limit = opts.overrun_limit or 0,
    ascii = opts.ascii == true,
    fog = opts.fog == true,
    hide_target = opts.hide_target == true,
    paused = false,
    closing = false,
    transitioning = false,
    replaying = false,
  }
  local reader = M.key_reader(opts.extra_ignored_keys)

  local function ensure_pause_buf()
    if box.pause_buf and api.nvim_buf_is_valid(box.pause_buf) then
      return box.pause_buf
    end
    local pb = api.nvim_create_buf(false, true)
    vim.bo[pb].buftype = 'nofile'
    vim.bo[pb].bufhidden = 'wipe'
    vim.bo[pb].swapfile = false
    vim.bo[pb].modifiable = false
    local kopts = { buffer = pb, silent = true, nowait = true }
    if opts.on_quit then
      for _, qk in ipairs({ 'Q', '<C-c>' }) do
        vim.keymap.set('n', qk, function() opts.on_quit('q') end, kopts)
      end
      session.attach_quit_guard(pb, opts.on_quit)
    end
    for _, ek in ipairs({ 'x', 'X', 'd', 'D', 'c', 'C', 's', 'S', 'i', 'I', 'a', 'A', 'o', 'O', 'r', 'R', 'p', 'P', 'u', '<C-r>', 'J', '~' }) do
      vim.keymap.set('n', ek, '<Nop>', kopts)
    end
    session.own_maps(pb)
    box.pause_buf = pb
    return pb
  end

  local function attach_buf_maps(buf, blocked_keys)
    local bset = {}
    for _, k in ipairs(blocked_keys or {}) do
      if type(k) == 'string' and #k > 0 then
        bset[k] = true
        -- Locked key is inert in Normal, Visual, and operator-pending modes.
        vim.keymap.set({ 'n', 'x', 'o' }, k, function()
          if opts.on_blocked then opts.on_blocked(k) end
        end, { buffer = buf, silent = true, nowait = true })
      end
    end
    box.blocked_set = bset

    local kopts = { buffer = buf, silent = true, nowait = true }
    if opts.on_quit then
      vim.keymap.set({ 'n', 'x' }, 'Q', function() opts.on_quit('q') end, kopts)
      vim.keymap.set({ 'n', 'x' }, '<C-c>', function() opts.on_quit('q') end, kopts)
    end
    vim.keymap.set('i', '<C-c>', '<Esc>', { buffer = buf, silent = true, nowait = true, remap = false })

    local arrows = {
      ['<Up>']    = { key = 'k', dir = 'up' },
      ['<Down>']  = { key = 'j', dir = 'down' },
      ['<Left>']  = { key = 'h', dir = 'left' },
      ['<Right>'] = { key = 'l', dir = 'right' },
    }
    for ak, info in pairs(arrows) do
      vim.keymap.set({ 'n', 'i', 'x' }, ak, function()
        if opts.on_flash then
          opts.on_flash(string.format('Arrows disabled! Use %s to move %s.', info.key, info.dir))
        end
      end, kopts)
    end

    if opts.keymaps_fn then
      opts.keymaps_fn(buf)
    end
  end

  local init_buf = M.create_rep_buffer(opts.rep)
  local wopts = vim.tbl_extend('force', {
    relative = 'editor',
    row = 8,
    col = 4,
    width = 60,
    height = 6,
    style = 'minimal',
    border = box.ascii and 'single' or 'rounded',
    zindex = 50,
  }, opts.win_opts or {})

  box.buf = init_buf
  box.win = api.nvim_open_win(init_buf, true, wopts)
  session.focus(box.win)
  vim.wo[box.win].number = true
  vim.wo[box.win].relativenumber = false
  vim.wo[box.win].wrap = false
  vim.wo[box.win].signcolumn = 'no'
  vim.wo[box.win].winhighlight = 'NormalFloat:Normal,FloatBorder:NeoQuestArcadeBorder,FloatTitle:NeoQuestArcadeTitle'

  local function check_state(when_idle)
    if box.closing or box.paused or box.transitioning or not box.rep then return end
    -- The rest of a replay must not run on into the next exercise.
    if box.replaying and not when_idle then return end
    if not box.buf or not api.nvim_buf_is_valid(box.buf) or not box.win or not api.nvim_win_is_valid(box.win) then return end
    if api.nvim_get_current_win() ~= box.win then return end

    if M.is_goal_met(box.rep, box.buf, box.win) then
      local keys = math.max(1, box.rep_keys)
      box.transitioning = true
      if opts.on_solve then
        opts.on_solve(keys, box.rep)
      end
      return
    end
    if box.overrun_limit > 0 and box.rep_keys > box.overrun_limit then
      local keys = box.rep_keys
      box.transitioning = true
      if opts.on_overrun then
        opts.on_overrun(keys, box.rep)
      end
      return
    end
    if opts.on_mode_change then
      opts.on_mode_change()
    end
  end

  api.nvim_create_autocmd({ 'CursorMoved', 'CursorMovedI', 'TextChanged', 'TextChangedI', 'ModeChanged', 'InsertEnter', 'InsertLeave' }, {
    group = aug,
    callback = function(ev)
      if box.closing or box.paused or box.transitioning then return end
      if ev.buf == box.buf or ev.event == 'ModeChanged' then
        check_state()
      end
    end,
  })

  vim.on_key(function(key, typed)
    if box.closing or box.paused or box.transitioning then return end
    if not box.win or api.nvim_get_current_win() ~= box.win then return end
    if box.replaying and typed ~= '' then
      -- The replay is over, and this key comes after it.
      check_state(true)
      box.replaying = false
      if box.closing or box.paused or box.transitioning then return end
    end
    local keys, replayed = reader.read(key, typed, api.nvim_get_mode().mode, box.blocked_set)
    if replayed then box.replaying = true end
    if #keys == 0 and not replayed then return end
    for _, raw in ipairs(keys) do
      box.rep_keys = box.rep_keys + 1
      if opts.on_key then
        opts.on_key(raw, box.rep_keys)
      end
    end
    if not box.flush_scheduled then
      box.flush_scheduled = true
      -- Runs when no key is waiting, so after the whole replay
      vim.schedule(function()
        box.flush_scheduled = false
        session.hold()
        check_state(true)
        box.replaying = false
        M.repaint_in_search()
      end)
    end
  end, ns)

  function box.load(rep, blocked_keys, load_opts)
    if box.closing then return end
    load_opts = load_opts or {}
    box.transitioning = true
    M.stop_recording(box.rep)
    M.clear_leftovers()
    reader.reset()
    box.rep = rep
    box.rep_keys = 0
    box.replaying = false
    if load_opts.overrun_limit ~= nil then
      box.overrun_limit = load_opts.overrun_limit
    end
    if load_opts.fog ~= nil then
      box.fog = load_opts.fog == true
    end
    if load_opts.hide_target ~= nil then
      box.hide_target = load_opts.hide_target == true
    end

    local old_buf = box.buf
    local nb = M.create_rep_buffer(rep)
    session.own_maps(nb, function() attach_buf_maps(nb, blocked_keys) end)
    box.buf = nb

    if box.win and api.nvim_win_is_valid(box.win) then
      if api.nvim_get_mode().mode ~= 'n' then
        pcall(vim.cmd, 'stopinsert')
      end
      if not box.paused then
        session.show(box.win, nb)
        api.nvim_set_current_win(box.win)
        vim.wo[box.win].number = true
        vim.wo[box.win].relativenumber = false
        vim.wo[box.win].numberwidth = 3
        session.guard_edit(nb, box.win)
        M.set_cursor_clean(box.win, rep and rep.cursor)
      end
    end
    delete_buf_safe(old_buf)
    M.mark_target(nb, rep, { ascii = box.ascii, fog = box.fog, hide_target = box.hide_target })
    box.transitioning = false
  end

  function box.set_fog_visible(visible)
    if box.closing or not box.buf or not box.rep then return end
    box.hide_target = not visible
    M.mark_target(box.buf, box.rep, { ascii = box.ascii, fog = box.fog, hide_target = box.hide_target })
  end

  function box.pause(paused)
    if box.closing then return end
    box.paused = (paused == true)
    if not box.win or not api.nvim_win_is_valid(box.win) then return end
    if box.paused then
      session.to_normal()
      if box.buf and api.nvim_buf_is_valid(box.buf) then
        vim.bo[box.buf].bufhidden = 'hide'
        vim.bo[box.buf].modifiable = false
      end
      local pb = ensure_pause_buf()
      if api.nvim_win_get_buf(box.win) ~= pb then
        session.show(box.win, pb)
      end
    else
      if box.buf and api.nvim_buf_is_valid(box.buf) then
        if api.nvim_win_get_buf(box.win) ~= box.buf then
          session.show(box.win, box.buf)
          vim.wo[box.win].number = true
          vim.wo[box.win].relativenumber = false
          vim.wo[box.win].numberwidth = 3
        end
        vim.bo[box.buf].bufhidden = 'wipe'
        vim.bo[box.buf].modifiable = true
        session.guard_edit(box.buf, box.win)
        if box.rep and box.rep.cursor then
          M.set_cursor_clean(box.win, box.rep.cursor)
        end
      end
      delete_buf_safe(box.pause_buf)
      box.pause_buf = nil
    end
  end

  function box.set_win_config(cfg)
    if box.closing or not box.win or not api.nvim_win_is_valid(box.win) then return end
    pcall(api.nvim_win_set_config, box.win, cfg)
  end

  function box.close()
    if box.closing then return end
    box.closing = true
    pcall(vim.on_key, nil, ns)
    pcall(api.nvim_del_augroup_by_id, aug)
    session.focus(nil)
    close_win_safe(box.win)
    delete_buf_safe(box.buf)
    delete_buf_safe(box.pause_buf)
    box.win = nil
    box.buf = nil
    box.pause_buf = nil
  end

  if opts.rep then
    box.load(opts.rep, opts.blocked_keys, {
      overrun_limit = opts.overrun_limit,
      fog = opts.fog,
      hide_target = opts.hide_target,
    })
  end

  return box
end

return M
