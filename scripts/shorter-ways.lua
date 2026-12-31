-- Looks in real Neovim for a way to solve an exercise with fewer keys than its par.
-- Usage: nvim --headless -u NONE -i NONE -n -l scripts/shorter-ways.lua [chapter]
--   chapter   search only this one, for example 3. Default: every chapter with fixed exercises.
-- Exits with 1 when it finds a shorter way. A chapter takes about a minute. Run
-- scripts/check-chapter.lua first, because this script needs right goals and pars.
--
-- It tries every row of commands taught so far, shortest first, and goes on from each new
-- state once. What it does not try:
--   * recording and playing macros, registers with a name, and marks
--   * typed text, except what makes the text right, or one line of it
--   * search patterns, except those in the exercise's own solution
--   * exercises with a high par to the end: it stops when the time is up, and says so

local api, fn = vim.api, vim.fn
local uv = vim.uv or vim.loop
local script = fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p')
local root = fn.fnamemodify(script, ':h:h')
package.path = root .. '/lua/?.lua;' .. root .. '/lua/?/init.lua;' .. package.path
local chapters = require('neoquest.arcade.chapters')

local SECONDS = 55 -- for one chapter, all processes together

-- Every fixed exercise of a chapter: { where, rep, skills }
local function exercises(chapter)
  local list = {}
  for _, ls in ipairs(chapter.lessons) do
    for i, rep in ipairs(ls.reps or {}) do
      list[#list + 1] = { where = ls.id .. ' #' .. i, rep = rep, skills = chapters.taught(ls.id) }
    end
  end
  local all = chapters.taught(chapter.lessons[#chapter.lessons].id)
  for phase, reps in ipairs(chapter.boss.reps or {}) do
    for i, rep in ipairs(reps) do
      list[#list + 1] = { where = string.format('%s phase %d #%d', chapter.boss.id, phase, i), rep = rep, skills = all }
    end
  end
  return list
end

-- ------------------------------------------------------------------------
-- Which commands has the player been taught?
-- ------------------------------------------------------------------------
local function set(words)
  local out = {}
  for word in words:gmatch('%S+') do out[word] = true end
  return out
end
local MOVES = set('h j k l w b e W B E 0 ^ $ _ g_ | + - % { } ( ) n N * # ; , gg G ge gE gj gk H M L <C-d> <C-u> <C-f> <C-b>')
local SELECT = set('v V <C-v>')
local NOT_SEARCHED = set('q @ " m ` \'')
local NO_COUNT = set('0 ^ % v V <C-v> <Esc> * # H M L gg <C-d> <C-u> <C-f> <C-b>') -- 5gg is 5G
local BY_LINE = set('j k + - _ G { } J dd yy cc >> << gUU guu g~~')
local BY_COLUMN = set('h l x X | ~')

local function raw_keys(text)
  text = text:gsub('<$', '<lt>'):gsub('<<', '<lt><lt>')
  return api.nvim_replace_termcodes(text, true, true, true)
end

local function each_char(lines)
  local seen, out = {}, {}
  for _, line in ipairs(lines) do
    for _, c in ipairs(fn.split(line, '\\zs')) do
      if not seen[c] then
        seen[c] = true
        out[#out + 1] = c
      end
    end
  end
  return out
end

-- The counts worth trying. More than the text has room for would only repeat the last one, and
-- <C-a> and <C-x> need the differences between the numbers in the text and in the goal.
local function counts_for(name, rep)
  local target = name:match('^[dcy<>](.+)$') or name:match('^g[uU~](.+)$') or name
  local char = target:match('^[fFtT](.+)$')
  local high, out = 9, {}
  if BY_LINE[name] or BY_LINE[target] then
    high = math.max(#rep.lines, #(rep.goal.lines or {}))
  elseif BY_COLUMN[target] or char then
    high = 0
    for _, lines in ipairs({ rep.lines, rep.goal.lines or {} }) do
      for _, line in ipairs(lines) do
        local room = char and select(2, line:gsub(vim.pesc(char), '')) or fn.strchars(line)
        high = math.max(high, room)
      end
    end
  end
  for n = 2, high do out[n] = true end
  if name == '<C-a>' or name == '<C-x>' then
    for a in table.concat(rep.lines, ' '):gmatch('%d+') do
      for b in table.concat(rep.goal.lines or {}, ' '):gmatch('%d+') do
        if a ~= b then out[math.abs(a - b)] = true end
      end
    end
  end
  return out
end

-- Two lists of { keys, raw, cost, name, ... }: what can come next in Normal mode, and what can
-- come next on a selection. Both are split up by cost, the number of keys. The third result names
-- the skills that are not searched, the fourth has every other skill.
local function commands(skills, rep)
  local ops, moves, objects, alone, left_out = {}, {}, {}, {}, {}
  local joined, counts, taught_at = false, false, {}
  local function add_move(name)
    if name:match('^[ia]%S') then objects[name] = true else moves[name] = true end
  end
  for i, skill in ipairs(skills) do
    skill = skill:gsub('<lt>', '<')
    if skill:match('[1-9]') then counts = true end
    skill = skill:gsub('[1-9]%d*', '')
    local op, rest = skill:match('^(g[uU~])(.*)$')
    if not op then op, rest = skill:match('^([dcy<>])(.*)$') end
    if skill:match('^<[%w-]+>$') then op = nil end
    taught_at[skill] = taught_at[skill] or i
    if skill == '' then -- only a count
    elseif NOT_SEARCHED[skill:sub(1, 1)] then
      left_out[skill] = true
    elseif skill == '/' then
      for pattern in rep.solution:gmatch('/(.-)<CR>') do moves['/' .. pattern .. '<CR>'] = true end
    elseif op then
      ops[op] = true
      if rest == op or rest == op:sub(-1) then
        alone[skill] = true
      elseif rest ~= '' then
        joined = true
        add_move(rest)
      end
    elseif MOVES[skill] or skill:match('^[fFtT]') or skill:match('^[ia]%S') then
      add_move(skill)
    elseif skill ~= '<Esc>' then
      alone[skill] = true
    end
  end

  local chars = each_char(rep.lines)
  local goal_chars = each_char(rep.goal.lines or {})
  local normal, visual = {}, {}
  local function add(list, name, info)
    local function put(count)
      local cmd = vim.tbl_extend('force', { name = name, count = count }, info)
      cmd.at = taught_at[name] or #skills + (taught_at[name:sub(1, 1)] or #skills)
      cmd.keys = (count or '') .. name
      cmd.raw = raw_keys(cmd.keys)
      cmd.cost = fn.strchars((fn.keytrans(cmd.raw):gsub('<[^<>]+>', '.')))
      list[#list + 1] = cmd
    end
    put(nil)
    if counts and not NO_COUNT[name] then
      for n in pairs(counts_for(name, rep)) do put(n) end
    end
  end
  -- f, t and r need one more key
  local function with_chars(name, last, use)
    if not last:match('^[fFtTr]') then return use(name) end
    local prefix = name:sub(1, #name - #last) .. last:sub(1, 1)
    for _, c in ipairs(last:sub(1, 1) == 'r' and goal_chars or chars) do use(prefix .. c) end
  end

  for move in pairs(moves) do
    with_chars(move, move, function(name)
      add(normal, name, { moves = true })
      add(visual, name, { moves = true })
    end)
  end
  for name in pairs(objects) do add(visual, name, { moves = true }) end
  for name in pairs(alone) do
    with_chars(name, name, function(full)
      local info = { moves = SELECT[name], op = name:match('^<%w') and name or name:sub(1, 1) }
      add(normal, full, info)
      -- i and a wait for an object there, dd has no meaning, and x does the same as d.
      local useless = name:match('^[ia.]$') or #name == 2 and ops[name:sub(1, 1)] or name == 'x' and ops.d
      if not useless then add(visual, full, info) end
    end)
  end
  for op in pairs(ops) do
    add(visual, op, { op = op })
    if joined then
      for _, targets in ipairs({ moves, objects }) do
        for target in pairs(targets) do
          with_chars(op .. target, target, function(name) add(normal, name, { op = op }) end)
        end
      end
    end
  end
  add(visual, '<Esc>', { moves = true })
  -- Of two ways that are as short, find the one that was taught first.
  local function by_age(a, b)
    if a.at ~= b.at then return a.at < b.at end
    return a.keys < b.keys
  end
  local function sorted(list)
    table.sort(list, by_age)
    local by_cost = {}
    for _, cmd in ipairs(list) do
      by_cost[cmd.cost] = by_cost[cmd.cost] or {}
      table.insert(by_cost[cmd.cost], cmd)
    end
    return by_cost
  end
  return sorted(normal), sorted(visual), fn.sort(vim.tbl_keys(left_out)), vim.tbl_extend('force', alone, moves)
end

-- ------------------------------------------------------------------------
-- One exercise
-- ------------------------------------------------------------------------
-- What the last key has to do to the length of the text. A last key that cannot is not tried.
local SHORTER, SAME = set('x X d D <'), set('r ~ gu gU g~')

-- The texts worth typing in Insert mode at the cursor: those that make this line, or the whole
-- text, what the goal wants.
local function texts_to_type(st, goal, count)
  local texts = { [''] = true }
  if not goal then return texts end
  local row, col = st.cursor[1], st.cursor[2]
  local line = st.lines[row]
  local function between(want, before, after)
    if #want >= #before + #after and vim.startswith(want, before) and vim.endswith(want, after) then
      return want:sub(#before + 1, #want - #after)
    end
  end
  for _, want in ipairs(goal) do
    local text
    if st.mode ~= 'r' then
      text = between(want, line:sub(1, col), line:sub(col + 1))
    elseif vim.startswith(want, line:sub(1, col)) then -- R types over what is there
      for n = 0, #want - col do
        text = want:sub(col + 1, col + n)
        if line:sub(1, col) .. text .. line:sub(col + n + 1) == want then break end
      end
    end
    if text then
      texts[text] = true
      local once = count and #text % count == 0 and text:sub(1, #text / count)
      if once and once:rep(count) == text then texts[once] = true end
    end
  end
  -- Several lines at once. Neovim repeats the indent of a line by itself.
  if st.mode ~= 'r' then
    local before = table.concat(st.lines, '\n', 1, row - 1) .. (row > 1 and '\n' or '') .. line:sub(1, col)
    local after = line:sub(col + 1) .. (row < #st.lines and '\n' or '') .. table.concat(st.lines, '\n', row + 1)
    local text = between(table.concat(goal, '\n'), before, after)
    if text and text:find('\n') then
      texts[text] = true
      local parts = vim.split(text, '\n')
      for i = 2, #parts do
        local indent = goal[row + i - 2]:match('^%s*')
        if vim.startswith(parts[i], indent) then parts[i] = parts[i]:sub(#indent + 1) end
      end
      texts[table.concat(parts, '\n')] = true
    end
  end
  return texts
end

local function search(rep, skills, seconds)
  local normal, visual, left_out, known = commands(skills, rep)
  local start_text = table.concat(rep.lines, '\n')
  local goal_text = rep.goal.lines and table.concat(rep.goal.lines, '\n') or start_text
  local goal_cursor = rep.goal.cursor

  local buf = api.nvim_create_buf(false, true)
  api.nvim_set_current_buf(buf)
  vim.wo.wrap = false
  vim.wo.scroll = 4
  vim.bo.undolevels = -1
  vim.o.showmode, vim.o.showcmd, vim.o.more, vim.o.report = false, false, false, 9999
  vim.o.belloff = 'all'
  vim.opt.shortmess:append('sSqFW')

  -- silent! goes on after a key that only beeps, as it does for a player
  local function normal_keys(raw)
    pcall(api.nvim_cmd, { cmd = 'normal', bang = true, args = { raw }, mods = { silent = true, emsg_silent = true } }, {})
  end
  local function read()
    local st, at = { mode = api.nvim_get_mode().mode }, fn.getcurpos()
    st.cursor, st.wanted = { at[2], at[3] - 1 }, at[5]
    st.from = st.mode ~= 'n' and fn.getpos('v') or nil
    st.lines = api.nvim_buf_get_lines(buf, 0, -1, false)
    st.text = table.concat(st.lines, '\n')
    return st
  end
  -- Where typed text would go the last time that Insert mode started, and how often it did
  local typing, inserts, tick
  api.nvim_create_autocmd('InsertEnter', { callback = function()
    typing, inserts = read(), inserts + 1
    typing.mode = vim.v.insertmode
  end })

  -- Types keys into the exercise. Insert mode ends by itself after the last one.
  local function play(raw)
    if api.nvim_buf_get_changedtick(buf) ~= tick then
      api.nvim_buf_set_lines(buf, 0, -1, false, rep.lines)
      tick = api.nvim_buf_get_changedtick(buf)
    end
    api.nvim_win_set_cursor(0, rep.cursor)
    fn.setreg('"', '')
    if known['n'] or known['N'] then fn.setreg('/', '') end
    if known[';'] or known[','] then fn.setcharsearch({ char = '' }) end
    inserts = 0
    normal_keys(raw)
    local st = read()
    if st.mode ~= 'n' then normal_keys('\27') end
    st.register, st.regtype, st.inserts = fn.getreg('"'), fn.getregtype('"'), inserts
    return st
  end

  -- Two rows of keys that end in the same state lead to the same places
  local function id_of(st)
    local id = { st.mode, st.cursor[1], st.cursor[2], st.wanted, st.text, st.register, st.regtype }
    if st.from then id[#id + 1] = st.from[2] .. ',' .. st.from[3] end
    if known['.'] then id[#id + 1] = st.change or '' end
    if known['n'] or known['N'] then id[#id + 1] = fn.getreg('/') .. vim.v.searchforward end
    if known[';'] or known[','] then
      local last = fn.getcharsearch()
      id[#id + 1] = last.char .. last.forward .. last['until']
    end
    return table.concat(id, '\1')
  end

  -- Can the text become the goal by taking away, or by adding, one piece?
  local one_piece = {}
  local function is_one_piece(text)
    if one_piece[text] == nil then
      local short, long = text, goal_text
      if #short > #long then short, long = long, short end
      local head, tail = 0, 0
      while head < #short and short:byte(head + 1) == long:byte(head + 1) do head = head + 1 end
      while tail < #short - head and short:byte(-tail - 1) == long:byte(-tail - 1) do tail = tail + 1 end
      one_piece[text] = head + tail == #short
    end
    return one_piece[text]
  end
  local function can_be_last(node, cmd)
    if goal_cursor or node.text == goal_text then return true end
    if cmd.moves or cmd.op == 'y' then return false end
    local more = #goal_text - #node.text
    if SHORTER[cmd.op] then
      return more < 0 and (cmd.op == '<' or node.mode == '\22' or is_one_piece(node.text))
    end
    if SAME[cmd.op] then return more == 0 or goal_text:find('[\128-\255]') ~= nil end
    if node.mode == 'n' and (cmd.op == 'p' or cmd.op == 'P') then
      if node.regtype:byte() == 22 then return more > 0 end -- a block goes into several lines
      return more >= #node.register and is_one_piece(node.text)
    end
    return true
  end

  local limit = rep.par - 1
  local best
  local start = { raw = '', keys = '', mode = 'n', text = start_text, register = '', regtype = 'v', inserts = 0 }
  local layers, seen = { [0] = { start } }, {}

  local function reached(node, cmd, st, keys, raw, cost)
    if st.mode == 'n' and st.text == goal_text and (not goal_cursor or vim.deep_equal(st.cursor, goal_cursor)) then
      best = { keys = keys, cost = cost }
      limit = cost - 1
      return
    end
    if cost >= limit or (goal_cursor and st.text ~= start_text) then return end
    st.change = node.change
    if cmd.name == '.' then
      st.change = node.change .. (cmd.count or '')
    elseif st.text ~= node.text or st.inserts > node.inserts then
      st.change = keys:sub(#node.keys + 1)
      if node.from then -- . changes as much text as the selection had
        st.change = table.concat({ st.change, node.mode, node.cursor[1] - node.from[2], node.cursor[2] - node.from[3] + 1, node.wanted }, ' ')
      end
    end
    local id = id_of(st)
    if seen[id] and seen[id] <= cost then return end
    seen[id] = cost
    st.id, st.keys, st.raw, st.lines = id, keys, raw, nil
    layers[cost] = layers[cost] or {}
    table.insert(layers[cost], st)
  end

  local deadline = uv.hrtime() + seconds * 1e9
  local tries = 0

  -- One more command after node, to total keys
  local function go_on(node, cmd, total)
    if cmd.name == '.' and not node.change then return end
    if (cmd.op == 'p' or cmd.op == 'P') and node.register == '' then return end
    if total == limit and (cmd.types or not can_be_last(node, cmd)) then return end
    tries = tries + 1
    local raw, keys = node.raw .. cmd.raw, node.keys .. cmd.keys
    local st = play(raw)
    if st.inserts == node.inserts or cmd.name == '.' then return reached(node, cmd, st, keys, raw, total) end
    if node.mode == 'n' then cmd.types = true end -- known from now on: it needs an <Esc> as well
    for text in pairs(texts_to_type(typing, rep.goal.lines, cmd.count)) do
      local typed = total + fn.strchars(text) + 1
      if typed <= limit then
        local more = text:gsub('\n', '\r') .. '\27'
        reached(node, cmd, play(raw .. more), keys .. text:gsub('\n', '<CR>') .. '<Esc>', raw .. more, typed)
      end
    end
  end

  -- First everything with one key, then with two, and so on. The last command of a row with
  -- total keys follows a state that took cost keys.
  local total = 1
  while total <= limit do
    for cost = 0, total - 1 do
      for _, node in ipairs(layers[cost] or {}) do
        if node == start or seen[node.id] == cost then
          for _, cmd in ipairs((node.mode == 'n' and normal or visual)[total - cost] or {}) do
            if total > limit then break end
            go_on(node, cmd, total)
          end
          if uv.hrtime() > deadline then return { best = best, covered = total - 1, left_out = left_out, tries = tries } end
        end
      end
    end
    total = total + 1
  end
  return { best = best, covered = limit, done = true, left_out = left_out, tries = tries }
end

-- ------------------------------------------------------------------------
-- A process for each exercise, as many at once as this computer has room for
-- ------------------------------------------------------------------------
local only = tonumber((arg or {})[1])
if (arg or {})[1] and not only then
  io.stderr:write('FAIL shorter-ways: the chapter must be a number, such as 3\n')
  os.exit(1)
end
if arg and arg[2] then -- this is one of those processes
  local e = exercises(vim.tbl_filter(function(c) return c.id == only end, chapters.list)[1])[tonumber(arg[2])]
  io.stdout:write('\nRESULT ' .. vim.json.encode(search(e.rep, e.skills, tonumber(arg[3]))) .. '\n')
  os.exit(0)
end

local function search_chapter(chapter)
  local list, queue = exercises(chapter), {}
  if #list == 0 then
    print(string.format('Chapter %d has no fixed exercises', chapter.id))
    return true
  end
  for i, e in ipairs(list) do
    if not (e.rep.goal and e.rep.par) then
      io.stderr:write('FAIL ', e.where, ': has no goal or par. Run scripts/check-chapter.lua ', chapter.id, ' --write first.\n')
      return false
    end
    queue[i] = i
  end
  -- Low pars first. They are quick, and the time they leave goes to the long ones.
  table.sort(queue, function(a, b)
    local x, y = list[a].rep.par, list[b].rep.par
    return x < y or (x == y and a < b)
  end)

  local began = uv.hrtime()
  local workers = math.min(#list, math.max(1, #(uv.cpu_info() or {}) - 1))
  local running, next_up = 0, 1
  local function start_next()
    local i = queue[next_up]
    if not i then return end
    local left = SECONDS - (uv.hrtime() - began) / 1e9
    local seconds = math.max(1, left * math.min(1, workers / (#queue - next_up + 1)))
    next_up, running = next_up + 1, running + 1
    local out, err = {}, {}
    fn.jobstart({ vim.v.progpath, '--headless', '-u', 'NONE', '-i', 'NONE', '-n', '-l', script,
      tostring(chapter.id), tostring(i), tostring(seconds) }, {
      stdout_buffered = true, stderr_buffered = true,
      on_stdout = function(_, data) out = data end,
      on_stderr = function(_, data) err = data end,
      on_exit = function()
        local json = table.concat(out, '\n'):match('\nRESULT ([^\n]+)')
        list[i].result = json and vim.json.decode(json) or nil
        list[i].error = table.concat(err, '\n')
        running = running - 1
        start_next()
      end,
    })
  end
  for _ = 1, workers do start_next() end
  while running > 0 do vim.wait(1000, function() return running == 0 end, 20) end

  local ok, full, left_out, tries = true, 0, {}, 0
  for _, e in ipairs(list) do
    local where = string.format('%s (%s)', e.where, e.rep.solution)
    local r = e.result
    if not r then
      ok = false
      io.stderr:write('FAIL ', where, ': the search broke off: ', e.error, '\n')
    else
      tries = tries + r.tries
      for _, name in ipairs(r.left_out) do left_out[name] = true end
      if r.best then
        ok = false
        print(string.format('SHORTER %s: %s takes %d keys, par is %d', where, r.best.keys, r.best.cost, e.rep.par))
      end
      if r.done then
        full = full + 1
      elseif not r.best then
        print(string.format('NOT DONE %s: par is %d, nothing with up to %d keys. Time was up.', where, e.rep.par, r.covered))
      end
    end
  end
  if next(left_out) then
    print('NOT TRIED: ' .. table.concat(fn.sort(vim.tbl_keys(left_out)), ' '))
  end
  print(string.format('%s chapter %d: %d exercises, %d searched to the end, %d not. %d million tries in %d seconds.',
    ok and 'PASS' or 'FAIL', chapter.id, #list, full, #list - full, math.floor(tries / 1e6 + 0.5), (uv.hrtime() - began) / 1e9))
  return ok
end

local ok, found = true, false
for _, chapter in ipairs(chapters.list) do
  if not only or chapter.id == only then
    found = true
    ok = search_chapter(chapter) and ok
  end
end
if not found then io.stderr:write('FAIL shorter-ways: no chapter ', only, '\n') end
os.exit(ok and found and 0 or 1)
