-- Checks Arcade chapters by running every solution in real Neovim.
-- Usage: nvim --headless -u NONE -i NONE -n -l scripts/check-chapter.lua [chapter] [--write]
--   chapter   check only this one, for example 2. Default: every chapter.
--   --write   first fill in goal and par for fixed exercises that have none
--
-- Skills are matched against the keys of a solution. A skill with a count in it, such as
-- '5G', also teaches counts. f F t T r q @ m ` ' and " take the next key as an argument.

local api, fn = vim.api, vim.fn
local root = fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h')
package.path = root .. '/lua/?.lua;' .. root .. '/lua/?/init.lua;' .. package.path

local chapters = require('neoquest.arcade.chapters')
local drills = require('neoquest.arcade.drills')

-- Room in an 80-column terminal: the edit window is 72 wide with 3 for line numbers, and
-- the rows around it have 78 minus their labels. See render_bg in arena.lua.
local MAX_LINE = 69
local MAX_WANTED = 59
local MAX_COACH = 69
local MAX_NAME = 16
local MAX_ART = 16
local MAX_LABEL = 19
local MAX_BOSS_DESC = 41

local only, write
for _, a in ipairs(arg or {}) do
  if a == '--write' then write = true else only = tonumber(a) or a end
end

local buf = api.nvim_create_buf(false, true)
api.nvim_set_current_buf(buf)
vim.bo[buf].swapfile = false
vim.wo.wrap = false
vim.o.showmode = false
vim.opt.shortmess:append('sSq')

local function width(s) return fn.strdisplaywidth(s) end

local PRINTABLE = { ['<Space>'] = ' ', ['<lt>'] = '<', ['<Bslash>'] = '\\', ['<Bar>'] = '|' }

-- 'A;<Esc>' -> { 'A', ';', '<Esc>' }, spelled the way Neovim spells them
local function split_keys(raw)
  local out = {}
  local s, i = fn.keytrans(raw), 1
  while i <= #s do
    local key = s:match('^<[^<>]+>', i) or fn.strcharpart(s:sub(i), 0, 1)
    out[#out + 1] = PRINTABLE[key] or key
    i = i + #key
  end
  return out
end

local function keys_of(text)
  return split_keys(api.nvim_replace_termcodes(text, true, false, true))
end

local function is_met(goal, lines, cursor)
  return (not goal.lines or vim.deep_equal(goal.lines, lines))
    and (not goal.cursor or vim.deep_equal(goal.cursor, cursor))
end

-- Types the solution and returns what Neovim shows before the next key, plus the mode each
-- key was typed in. Returns nil if a key failed, because Neovim then drops the rest.
local KEY_NS = api.nvim_create_namespace('neoquest_check_chapter')
local function type_solution(rep, count)
  api.nvim_buf_set_lines(buf, 0, -1, false, rep.lines)
  api.nvim_win_set_cursor(0, rep.cursor)
  -- An exercise must not lean on text or a search left over from the one before.
  for reg in ('0123456789abcdefghijklmnopqrstuvwxyz-/"'):gmatch('.') do fn.setreg(reg, '') end

  local typed_in, result = {}, nil
  vim.on_key(function(key, typed)
    if result or typed == '' then return end -- '' means replayed by . or a macro
    if #typed_in >= count then
      result = {
        lines = api.nvim_buf_get_lines(buf, 0, -1, false),
        cursor = api.nvim_win_get_cursor(0),
        mode = api.nvim_get_mode().mode,
        typed_in = typed_in,
      }
      return
    end
    local mode = api.nvim_get_mode().mode
    for _, k in ipairs(split_keys(typed or key)) do typed_in[#typed_in + 1] = { key = k, mode = mode } end
  end, KEY_NS)
  local raw = api.nvim_replace_termcodes(rep.solution .. '<Esc>', true, false, true)
  local ok = pcall(api.nvim_feedkeys, raw, 'xt', false)
  vim.on_key(nil, KEY_NS)
  return ok and result or nil
end

local TAKES_KEY = {}
for k in ('fFtTrq@m`\'"'):gmatch('.') do TAKES_KEY[k] = true end

local function takes_key(skill)
  local last, before = skill[#skill], skill[#skill - 1]
  if not before then return TAKES_KEY[last] end
  return last:match('^[fFtT]$') and before ~= 'i' and before ~= 'a' -- dt" but not dit
end

-- The first key that is not part of a taught skill, or nil. Text typed in Insert mode, a
-- search and a command line are free.
local function untaught_key(typed_in, skills)
  local taught, counts = {}, false
  for _, text in ipairs(skills) do
    local skill = {}
    for _, k in ipairs(keys_of(text)) do
      if k:match('^[1-9]$') then counts = true else skill[#skill + 1] = k end
    end
    taught[#taught + 1] = skill
  end

  local runs = { {} }
  for _, t in ipairs(typed_in) do
    local m = t.mode:sub(1, 1)
    local special = t.key:match('^<.+>$') and t.key ~= '<CR>' and t.key ~= '<Tab>' and t.key ~= '<BS>'
    if m == 'c' or ((m == 'i' or m == 'R') and not special) then
      if #runs[#runs] > 0 then runs[#runs + 1] = {} end
    else
      table.insert(runs[#runs], t.key)
    end
  end

  for _, keys in ipairs(runs) do
    local furthest, seen = 1, {}
    local function reach(pos)
      if seen[pos] or pos > #keys + 1 then return end
      seen[pos] = true
      furthest = math.max(furthest, pos)
      if counts and keys[pos] and keys[pos]:match('^%d$') then reach(pos + 1) end
      for _, skill in ipairs(taught) do
        local n = 0
        while n < #skill and keys[pos + n] == skill[n + 1] do n = n + 1 end
        if n == #skill and n > 0 then
          -- Neovim reports the key after r as Replace mode text, so it may be missing here.
          if takes_key(skill) then reach(math.min(pos + n, #keys) + 1) end
          if not takes_key(skill) or skill[1] == 'q' then reach(pos + n) end
        end
      end
    end
    reach(1)
    if furthest <= #keys then return keys[furthest] end
  end
  return nil
end

local problems = 0
local function problem(where, text, ...)
  problems = problems + 1
  io.stderr:write('FAIL ', where, ': ', string.format(text, ...), '\n')
end

local function check_rep(where, rep, taught)
  where = string.format('%s (%s)', where, tostring(rep.solution))
  local count = #keys_of(rep.solution)
  if not rep.goal or not rep.par then
    return problem(where, 'has no goal or par. Run again with --write to fill them in.')
  end
  if is_met(rep.goal, rep.lines, rep.cursor) then
    problem(where, 'starts already solved')
  end
  if rep.par ~= count then problem(where, 'par is %d, not %d', count, rep.par) end

  local result = type_solution(rep, count)
  if not result then
    problem(where, 'misses its goal: Neovim rejected one of the keys')
  else
    if result.mode ~= (rep.mode or 'n') or not is_met(rep.goal, result.lines, result.cursor) then
      problem(where, 'misses its goal: ends in mode %s at %s with %s', result.mode,
        vim.inspect(result.cursor), vim.inspect(result.lines))
    end
    local key = untaught_key(result.typed_in, taught)
    if key then problem(where, 'uses %s, which is not taught yet', key) end
  end
  if not vim.tbl_contains(taught, rep.skill) then
    problem(where, 'has skill %s, which is not taught yet', tostring(rep.skill))
  end

  for _, line in ipairs(rep.lines) do
    if width(line) > MAX_LINE then problem(where, 'does not fit 80 columns: text over %d wide', MAX_LINE) break end
  end
  for i, line in ipairs(rep.goal.lines or {}) do
    if line ~= rep.lines[i] and width(line) > MAX_WANTED then
      problem(where, 'does not fit 80 columns: changed text over %d wide', MAX_WANTED)
      break
    end
  end
  if type(rep.coach) ~= 'string' or rep.coach == '' then
    problem(where, 'has no coach text')
  elseif width(rep.coach) > MAX_COACH then
    problem(where, 'does not fit 80 columns: coach text over %d wide', MAX_COACH)
  end
end

local function check_text(where, what, text, max)
  if type(text) ~= 'string' or text == '' then
    problem(where, 'has no %s', what)
  elseif width(text) > max then
    problem(where, 'does not fit 80 columns: %s over %d wide', what, max)
  end
end

-- Generated exercises are sampled over several rounds.
local function sample(source, phase, check)
  for seed = 1, 5 do
    for n = 1, 20 do check(string.format('%s #%d seed %d', source, n, seed), drills.rep(source, n, seed, phase)) end
  end
end

local function check_chapter(chapter)
  local reps = 0
  for _, ls in ipairs(chapter.lessons) do
    local taught = chapters.taught(ls.id)
    local function check(where, rep)
      reps = reps + 1
      check_rep(where, rep, taught)
    end
    check_text(ls.id, 'name', ls.name, MAX_NAME)
    local before = problems
    if ls.rep then
      sample(ls.id, nil, check)
      for _, skill in ipairs(ls.skills) do sample('skill:' .. skill, nil, check) end
    else
      for i, rep in ipairs(ls.reps) do check(ls.id .. ' #' .. i, rep) end
    end
    if problems == before then
      local keys = 0
      for n = 1, 10 do keys = keys + drills.rep(ls.id, n, 1).par end
      if ls.goal_keys ~= keys then problem(ls.id, 'goal_keys must be %d, the par of one round', keys) end
    end
  end

  local boss = chapter.boss
  local taught = chapters.taught(chapter.lessons[#chapter.lessons].id)
  check_text(boss.id, 'name', boss.name, MAX_NAME)
  if #boss.phase_skills ~= 3 or #boss.phases ~= 2
    or not (boss.hp > boss.phases[1] and boss.phases[1] > boss.phases[2] and boss.phases[2] > 0) then
    problem(boss.id, 'needs three phases, with two falling HP limits below hp')
  end
  for phase, p in ipairs(boss.phase_skills) do
    local where = boss.id .. ' phase ' .. phase
    check_text(where, 'label', p.label, MAX_LABEL)
    check_text(where, 'desc', p.desc, MAX_BOSS_DESC)
    local known = #p.skills > 0
    for _, skill in ipairs(p.skills) do
      if not vim.tbl_contains(taught, skill) then
        known = false
        problem(where, 'uses %s, which is not taught yet', skill)
      end
    end
    if boss.rep and known then
      sample(boss.id, phase, function(at, rep)
        reps = reps + 1
        check_rep(at .. ' phase ' .. phase, rep, taught)
      end)
    end
  end
  for _, pose in ipairs({ 'idle', 'hurt', 'phase' }) do
    local art = boss.art[pose] or {}
    if #art ~= 4 then problem(boss.id, 'art.%s needs 4 lines', pose) end
    for _, line in ipairs(art) do
      if width(line) > MAX_ART then problem(boss.id, 'does not fit 80 columns: art.%s over %d wide', pose, MAX_ART) end
    end
  end
  return reps
end

local function quote(s)
  if s:find("[%c\\']") then return (string.format('%q', s):gsub('\\\n', '\\n')) end
  return "'" .. s .. "'"
end

local function goal_source(goal)
  if goal.cursor then return string.format('{ cursor = { %d, %d } }', goal.cursor[1], goal.cursor[2]) end
  return '{ lines = { ' .. table.concat(vim.tbl_map(quote, goal.lines), ', ') .. ' } }'
end

-- Adds the missing goal and par right after each solution in the chapter file.
local function fill_in(chapter)
  local path = string.format('%s/lua/neoquest/arcade/chapters/ch%02d.lua', root, chapter.id)
  local f = assert(io.open(path, 'rb'))
  local text = f:read('*a')
  f:close()

  local reps = {}
  for _, ls in ipairs(chapter.lessons) do vim.list_extend(reps, ls.reps or {}) end

  local out, pos, filled = {}, 1, 0
  for _, rep in ipairs(reps) do
    local _, open, q = text:find("solution%s*=%s*(['\"])", pos)
    local close = open and open + 1
    while close and close <= #text and text:sub(close, close) ~= q do
      close = close + (text:sub(close, close) == '\\' and 2 or 1)
    end
    local written = open and loadstring('return ' .. text:sub(open, close))
    if not written or written() ~= rep.solution then
      return problem(path, 'cannot find the solution %s in the file. Write each one as solution = \'...\'', rep.solution)
    end
    out[#out + 1] = text:sub(pos, close)
    pos = close + 1

    if not rep.goal or not rep.par then
      local count = #keys_of(rep.solution)
      local result = type_solution(rep, count)
      if not result then
        return problem(path, 'the solution %s fails in Neovim', rep.solution)
      end
      if not rep.goal then
        rep.goal = vim.deep_equal(result.lines, rep.lines) and { cursor = result.cursor } or { lines = result.lines }
        out[#out + 1] = ', goal = ' .. goal_source(rep.goal)
      end
      if not rep.par then
        rep.par = count
        out[#out + 1] = ', par = ' .. count
      end
      filled = filled + 1
    end
  end
  if filled == 0 then return end
  out[#out + 1] = text:sub(pos)

  -- Never replace the author's file with something that reads differently.
  local new = table.concat(out)
  local again, got = loadstring(new, '@' .. path), {}
  for _, ls in ipairs(again and again().lessons or {}) do vim.list_extend(got, ls.reps or {}) end
  if not vim.deep_equal(got, reps) then
    return problem(path, 'could not fill in goal and par. The file is unchanged.')
  end
  f = assert(io.open(path, 'wb'))
  f:write(new)
  f:close()
  print(string.format('Filled in %d exercises in %s', filled, path))
end

local found = false
for _, chapter in ipairs(chapters.list) do
  if not only or chapter.id == only then
    found = true
    if write then fill_in(chapter) end
    local before = problems
    local reps = check_chapter(chapter)
    if problems == before then
      print(string.format('PASS chapter %d: %d exercises solved in Neovim', chapter.id, reps))
    end
  end
end
if not found then problem('check-chapter', 'no chapter %s', tostring(only)) end
os.exit(problems == 0 and 0 or 1)
