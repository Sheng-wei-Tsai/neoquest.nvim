-- Checks Arcade chapters by running every solution in real Neovim, and the rules for fixed
-- exercises that need no player. scripts/shorter-ways.lua then looks for shorter solutions.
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
local editbox = require('neoquest.arcade.editbox')

-- Room in an 80-column terminal: the edit window is 72 wide with 3 for line numbers, and
-- the rows around it have 78 minus their labels. See render_bg in arena.lua.
local MAX_LINE = 69
local MAX_WANTED = 59
local MAX_COACH = 69
local MAX_NAME = 16
local MAX_ART = 16
local MAX_LABEL = 19
local MAX_BOSS_DESC = 41
local MAX_TASK = 51
local MAX_HINT = 61 -- the keys and the coach text share one row after ?

local MIN_LESSON = 20
local MIN_PHASE = 14
local MAX_CHANGES = 4 -- lines to change that fit at 80x24
local MIN_ENEMIES = 3
local SHORT_TEXT = 8 -- a text of more lines may come back with another cursor or goal

-- The tests check tiny chapters about one thing, always with NQ_TEST_HOME set. Those skip the
-- rules on the size and content of a real chapter. make test-arcade checks the real ones without.
local is_real = (vim.env.NQ_TEST_HOME or '') == ''

local only, write
for _, a in ipairs(arg or {}) do
  if a == '--write' then write = true else only = tonumber(a) or a end
end

local buf = api.nvim_create_buf(false, true)
api.nvim_set_current_buf(buf)
vim.bo[buf].swapfile = false
vim.wo.wrap = false
vim.o.showmode = false
vim.o.report = 9999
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
  vim.wo.scroll = 4 -- as in the arena, so <C-d> and <C-u> have one answer on every screen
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

-- A chapter's fixed exercises: { where, reps, min } for each lesson and each boss phase. A
-- lesson has one goal_keys for every round, so there both exercises of a pair need the same par.
local function fixed_lists(chapter)
  local lists, boss = {}, chapter.boss
  for _, ls in ipairs(chapter.lessons) do
    if ls.reps then lists[#lists + 1] = { where = ls.id, reps = ls.reps, min = MIN_LESSON, same_par = true } end
  end
  if #lists > 0 and not boss.rep then
    for phase = 1, #boss.phase_skills do
      local reps = boss.reps and boss.reps[phase] or {}
      lists[#lists + 1] = { where = boss.id .. ' phase ' .. phase, reps = reps, min = MIN_PHASE }
    end
  end
  return lists
end

-- What the text, the goal and the hints of fixed exercises have to keep to.
local function check_fixed(chapter)
  local by_text = {}
  for _, list in ipairs(fixed_lists(chapter)) do
    local reps = list.reps
    if #reps < list.min then problem(list.where, 'has %d exercises, needs at least %d', #reps, list.min) end
    if #reps % 2 == 1 then problem(list.where, 'has %d exercises. They come in pairs, so write an even number', #reps) end
    for i = 2, #reps, 2 do
      local a, b = reps[i - 1].par, reps[i].par
      if list.same_par and a and b and a ~= b then
        problem(list.where, '#%d and #%d are a pair, but have par %d and %d', i - 1, i, a, b)
      end
    end

    for i, rep in ipairs(reps) do
      local where = string.format('%s #%d (%s)', list.where, i, tostring(rep.solution))
      local text = table.concat(rep.lines, '\n')
      by_text[text] = by_text[text] or {}
      for _, other in ipairs(by_text[text]) do
        if vim.deep_equal(other.rep.cursor, rep.cursor) and vim.deep_equal(other.rep.goal, rep.goal) then
          problem(where, 'is the same exercise as %s', other.where)
          break
        elseif #rep.lines <= SHORT_TEXT then
          problem(where, 'has the same text as %s. Only a text over %d lines may come back', other.where, SHORT_TEXT)
          break
        end
      end
      table.insert(by_text[text], { where = where, rep = rep })

      local changes = #editbox.wanted_rows(rep, math.huge)
      if changes > MAX_CHANGES then problem(where, 'changes %d lines, at most %d fit', changes, MAX_CHANGES) end
      for n, line in ipairs(rep.goal and rep.goal.lines or {}) do
        if line:find('%s$') then problem(where, 'has a space at the end of goal line %d, which nobody can see', n) end
      end
      local hint = width(tostring(rep.solution) .. tostring(rep.coach or ''))
      if hint > MAX_HINT then problem(where, 'does not fit 80 columns: keys and coach text are %d wide, %d fit', hint, MAX_HINT) end
      if rep.task ~= nil then
        if type(rep.task) ~= 'string' or rep.task == '' then
          problem(where, 'has a task that is not a text')
        else
          if rep.task:find('%.%s*$') then problem(where, 'has a task with a period at the end. The arena adds one') end
          if width(rep.task) > MAX_TASK then problem(where, 'does not fit 80 columns: task over %d wide', MAX_TASK) end
        end
      end
    end
  end
end

-- Generated exercises are sampled over several rounds.
local function sample(source, phase, check)
  for seed = 1, 5 do
    for n = 1, 20 do check(string.format('%s #%d seed %d', source, n, seed), drills.rep(source, n, seed, phase)) end
  end
end

local function check_art(where, art)
  for _, pose in ipairs(art.poses) do
    local lines = art.of[pose] or {}
    if #lines ~= 4 then problem(where, '%s%s needs 4 lines', art.label, pose) end
    for _, line in ipairs(lines) do
      if width(line) > MAX_ART then
        problem(where, 'does not fit 80 columns: %s%s over %d wide', art.label, pose, MAX_ART)
      end
      if not line:find('^[ -~]*$') then
        problem(where, '%s%s may only use printable ASCII characters: %s', art.label, pose, line)
      end
    end
  end
end

-- Chapter 1 has none of its own and uses the ones in arena.lua.
local function check_enemies(chapter)
  local enemies, seen = chapter.enemies or {}, {}
  if chapter.id >= 2 and #enemies < MIN_ENEMIES and is_real then
    problem('chapter ' .. chapter.id, 'has %d enemies of its own, needs at least %d', #enemies, MIN_ENEMIES)
  end
  for i, enemy in ipairs(enemies) do
    local where = 'enemy ' .. i
    check_text(where, 'name', enemy.name, MAX_NAME)
    if enemy.name and seen[enemy.name] then problem(where, 'has the same name as enemy %d', seen[enemy.name]) end
    seen[enemy.name or i] = seen[enemy.name or i] or i
    check_art(where, { label = '', of = enemy, poses = { 'idle', 'hurt', 'ko' } })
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
      local low, high = math.huge, 0
      for seed = 1, ls.reps and 50 or 1 do
        local keys = 0
        for n = 1, 10 do keys = keys + drills.rep(ls.id, n, seed).par end
        low, high = math.min(low, keys), math.max(high, keys)
      end
      if low < high and is_real then
        problem(ls.id, 'has rounds with par %d to %d. Exercises that take turns need the same par', low, high)
      elseif ls.goal_keys ~= low then
        problem(ls.id, 'goal_keys must be %d, the par of one round', low)
      end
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
    local function check(at, rep)
      reps = reps + 1
      check_rep(at, rep, taught)
    end
    if boss.rep and known then
      sample(boss.id, phase, function(at, rep) check(at .. ' phase ' .. phase, rep) end)
    elseif boss.reps then
      for i, rep in ipairs(boss.reps[phase] or {}) do check(where .. ' #' .. i, rep) end
    end
  end
  check_art(boss.id, { label = 'art.', of = boss.art, poses = { 'idle', 'hurt', 'phase' } })
  check_enemies(chapter)
  if is_real then check_fixed(chapter) end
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

local function all_fixed(chapter)
  local reps = {}
  for _, list in ipairs(fixed_lists(chapter)) do vim.list_extend(reps, list.reps) end
  return reps
end

-- Every solution = '...' in a chapter file, as the positions of its first and last character
local function solutions_in(text)
  local found, pos = {}, 1
  while true do
    local first, open, q = text:find("%f[%w_]solution%s*=%s*(['\"])", pos)
    if not first then return found end
    local close = open + 1
    while close <= #text and text:sub(close, close) ~= q do
      close = close + (text:sub(close, close) == '\\' and 2 or 1)
    end
    found[#found + 1] = { first, close }
    pos = close + 1
  end
end

-- The text with add[i] put right after solution number i
local function insert_after(text, places, add)
  local out, pos = {}, 1
  for i, place in ipairs(places) do
    if add[i] then
      out[#out + 1] = text:sub(pos, place[2]) .. add[i]
      pos = place[2] + 1
    end
  end
  return table.concat(out) .. text:sub(pos)
end

-- Adds the missing goal and par right after each solution in the chapter file.
local function fill_in(chapter)
  local path = string.format('%s/lua/neoquest/arcade/chapters/ch%02d.lua', root, chapter.id)
  local f = assert(io.open(path, 'rb'))
  local text = f:read('*a')
  f:close()

  -- Exercises can stand anywhere in the file. So number the solutions in a copy, load it,
  -- and see which exercise got which number.
  local places, numbers = solutions_in(text), {}
  for i = 1, #places do numbers[i] = ', written_at = ' .. i end
  local numbered = loadstring(insert_after(text, places, numbers), '@' .. path)
  if not numbered then return problem(path, 'could not be read again. The file is unchanged.') end
  numbered = all_fixed(numbered())

  local reps, add, filled = all_fixed(chapter), {}, 0
  for i, rep in ipairs(reps) do
    if not rep.goal or not rep.par then
      local at = numbered[i].written_at
      if not at then
        return problem(path, 'cannot find the solution %s in the file. Write each one as solution = \'...\'', rep.solution)
      end
      local count = #keys_of(rep.solution)
      local result = type_solution(rep, count)
      if not result then
        return problem(path, 'the solution %s fails in Neovim', rep.solution)
      end
      add[at] = ''
      if not rep.goal then
        rep.goal = vim.deep_equal(result.lines, rep.lines) and { cursor = result.cursor } or { lines = result.lines }
        add[at] = ', goal = ' .. goal_source(rep.goal)
      end
      if not rep.par then
        rep.par = count
        add[at] = add[at] .. ', par = ' .. count
      end
      filled = filled + 1
    end
  end
  if filled == 0 then return end

  -- Never replace the author's file with something that reads differently.
  local new = insert_after(text, places, add)
  local again = loadstring(new, '@' .. path)
  if not again or not vim.deep_equal(all_fixed(again()), reps) then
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
