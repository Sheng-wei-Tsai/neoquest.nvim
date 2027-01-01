-- Headless Neovim verification for link/internal/deck/deck.json
-- Run via: make test-deck

local root = vim.fn.getcwd()
local deck_path = root .. '/link/internal/deck/deck.json'
local gen_script = root .. '/scripts/gen-deck.lua'

local function fail(msg)
  io.stderr:write('FAIL: ' .. msg .. '\n')
  os.exit(1)
end

local function read_file(path)
  local f = io.open(path, 'rb')
  if not f then return nil end
  local data = f:read('*a')
  f:close()
  return data
end

local raw = read_file(deck_path)
if not raw or #raw == 0 then
  fail('deck.json missing or empty at ' .. deck_path)
end

local ok_json, deck = pcall(vim.json.decode, raw)
if not ok_json or type(deck) ~= 'table' then
  fail('deck.json is not valid JSON array: ' .. tostring(deck))
end

package.path = root .. '/lua/?.lua;' .. root .. '/lua/?/init.lua;' .. package.path
local chapters = require('neoquest.arcade.chapters')
local text_checksum = require('neoquest.arcade.duel').text_checksum
local TAUGHT_MOVE_KEYS = {
  ['1.1'] = { 'j', 'k' },
  ['1.2'] = { 'h', 'j', 'k', 'l' },
  ['1.3'] = { 'h', 'j', 'k', 'l' },
  ['1.4'] = { 'h', 'j', 'k', 'l', 'w', 'b' },
  ['1.5'] = { 'h', 'j', 'k', 'l', 'w', 'b', 'e', 'W', 'B', 'E' },
}

local function split_keys(sol)
  local keys = {}
  local i = 1
  while i <= #sol do
    if sol:sub(i, i) == '<' then
      local j = sol:find('>', i + 1, true)
      if j then
        keys[#keys + 1] = sol:sub(i, j)
        i = j + 1
      else
        keys[#keys + 1] = sol:sub(i, i)
        i = i + 1
      end
    else
      keys[#keys + 1] = sol:sub(i, i)
      i = i + 1
    end
  end
  return keys
end

local function expected_tier(par)
  if par <= 2 then return 1 end
  if par <= 4 then return 2 end
  return 3
end

local buf = vim.api.nvim_create_buf(false, true)
vim.api.nvim_set_current_buf(buf)
vim.bo[buf].buftype = 'nofile'
vim.bo[buf].swapfile = false
vim.wo.wrap = false

local function parse_coach_keys(coach)
  if type(coach) ~= 'string' or #coach == 0 then return nil, 'empty coach' end
  local keys = {}
  -- Parse literal motion steps: "<key> (<N>x)" where <key> is a single motion char
  -- Followed optionally by ", i, type "<text>", then <Esc>" (or starting directly with "Press i, type "<text>", then <Esc>")
  local body = coach:match('[Pp]ress%s+(.+)$')
  if not body then
    return nil, 'coach does not start instructions with Press: ' .. coach
  end
  local i = 1
  local found_any = false
  while i <= #body do
    -- Skip leading separators ", ", " then ", ", then "
    local sep_end = body:match('^[,%s]+then%s+()', i) or body:match('^[,%s]+()', i)
    if sep_end then i = sep_end end

    -- Match edit sequence: i, type "<text>", then <Esc>
    local ins_text, after_edit = body:match('^i,%s*type%s*"([^"]*)",%s*then%s*<Esc>()', i)
    if ins_text then
      keys[#keys + 1] = 'i'
      for k = 1, #ins_text do
        keys[#keys + 1] = ins_text:sub(k, k)
      end
      keys[#keys + 1] = '<Esc>'
      found_any = true
      i = after_edit
      break
    end

    -- Match counted motion key: <key> (<N>x)
    local mkey, mcnt, after_m = body:match('^([A-Za-z])%s*%((%d+)x%)()', i)
    if mkey and mcnt then
      local n = tonumber(mcnt)
      if not n or n < 1 then
        return nil, 'invalid count in coach: ' .. coach
      end
      for _ = 1, n do
        keys[#keys + 1] = mkey
      end
      found_any = true
      i = after_m
    else
      break
    end
  end
  if not found_any then
    return nil, 'could not parse literal counted keys from coach: ' .. coach
  end
  return keys, nil
end

local function verify_coach(rep, label)
  local keys, perr = parse_coach_keys(rep.coach)
  if not keys then
    fail(string.format('%s: %s', label, tostring(perr)))
  end
  if #keys > rep.par then
    fail(string.format('%s: coach key count %d > par %d (coach=%q)', label, #keys, rep.par, rep.coach))
  end

  vim.api.nvim_buf_set_lines(buf, 0, -1, false, rep.lines)
  vim.api.nvim_win_set_cursor(0, { rep.cursor[1], rep.cursor[2] })
  local seq = table.concat(keys)
  local tc = vim.api.nvim_replace_termcodes(seq, true, false, true)
  vim.api.nvim_feedkeys(tc, 'nx', false)

  local mode = vim.api.nvim_get_mode().mode
  if mode ~= 'n' then
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes('<Esc>', true, false, true), 'nx', false)
    fail(string.format('%s: coach ended in mode %q instead of normal (coach=%q)', label, mode, rep.coach))
  end

  if rep.goal.cursor then
    local pos = vim.api.nvim_win_get_cursor(0)
    if pos[1] ~= rep.goal.cursor[1] or pos[2] ~= rep.goal.cursor[2] then
      fail(string.format('%s: following coach %q landed at {%d,%d}, expected {%d,%d}',
        label, rep.coach, pos[1], pos[2], rep.goal.cursor[1], rep.goal.cursor[2]))
    end
  elseif rep.goal.lines then
    local got = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    if #got ~= #rep.goal.lines then
      fail(string.format('%s: coach line count %d != %d', label, #got, #rep.goal.lines))
    end
    for idx = 1, #got do
      if got[idx] ~= rep.goal.lines[idx] then
        fail(string.format('%s: coach line %d = %q, expected %q', label, idx, got[idx], rep.goal.lines[idx]))
      end
    end
  end
end

local function verify_solution(rep)
  local keys = split_keys(rep.solution)
  if #keys ~= rep.par then
    fail(string.format('rep %s: solution key count %d != par %d (%s)', rep.id, #keys, rep.par, rep.solution))
  end
  if rep.tier ~= expected_tier(rep.par) then
    fail(string.format('rep %s: tier %d != expected %d for par %d', rep.id, rep.tier, expected_tier(rep.par), rep.par))
  end

  vim.api.nvim_buf_set_lines(buf, 0, -1, false, rep.lines)
  vim.api.nvim_win_set_cursor(0, { rep.cursor[1], rep.cursor[2] })
  local tc = vim.api.nvim_replace_termcodes(rep.solution, true, false, true)
  vim.api.nvim_feedkeys(tc, 'nx', false)

  local mode = vim.api.nvim_get_mode().mode
  if mode ~= 'n' then
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes('<Esc>', true, false, true), 'nx', false)
    fail(string.format('rep %s: ended in mode %q instead of normal', rep.id, mode))
  end

  if rep.goal.cursor then
    local pos = vim.api.nvim_win_get_cursor(0)
    if pos[1] ~= rep.goal.cursor[1] or pos[2] ~= rep.goal.cursor[2] then
      fail(string.format('rep %s: cursor landed at {%d,%d}, expected {%d,%d}',
        rep.id, pos[1], pos[2], rep.goal.cursor[1], rep.goal.cursor[2]))
    end
  elseif rep.goal.lines then
    local got = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    if #got ~= #rep.goal.lines then
      fail(string.format('rep %s: line count %d != %d', rep.id, #got, #rep.goal.lines))
    end
    for i = 1, #got do
      if got[i] ~= rep.goal.lines[i] then
        fail(string.format('rep %s: line %d = %q, expected %q', rep.id, i, got[i], rep.goal.lines[i]))
      end
    end
  else
    fail(string.format('rep %s: goal has neither cursor nor lines', rep.id))
  end
end

local function bfs_without_key(rep, locked_key)
  local all_keys = TAUGHT_MOVE_KEYS[rep.lesson]
  if not all_keys then
    fail(string.format('rep %s: unknown lesson %s', rep.id, tostring(rep.lesson)))
  end
  local allowed = {}
  for _, k in ipairs(all_keys) do
    if k ~= locked_key then
      allowed[#allowed + 1] = k
    end
  end

  vim.api.nvim_buf_set_lines(buf, 0, -1, false, rep.lines)
  local sr, sc = rep.cursor[1], rep.cursor[2]
  local tr, tc = rep.goal.cursor[1], rep.goal.cursor[2]
  if sr == tr and sc == tc then return 0, '' end

  local start_k = sr .. ':' .. sc
  local visited = { [start_k] = true }
  local queue = { { r = sr, c = sc, dist = 0, path = '' } }
  local head = 1

  while head <= #queue do
    local cur = queue[head]
    head = head + 1
    for _, key in ipairs(allowed) do
      vim.api.nvim_win_set_cursor(0, { cur.r, cur.c })
      vim.api.nvim_feedkeys(key, 'nx', false)
      local pos = vim.api.nvim_win_get_cursor(0)
      local nr, nc = pos[1], pos[2]
      if nr == tr and nc == tc then
        return cur.dist + 1, cur.path .. key
      end
      local nk = nr .. ':' .. nc
      if not visited[nk] then
        visited[nk] = true
        queue[#queue + 1] = { r = nr, c = nc, dist = cur.dist + 1, path = cur.path .. key }
      end
    end
  end
  return nil, nil
end

-- A fixed exercise is in the deck without its text, which the game takes from the chapter file.
-- tests/arcade/duel_lessons.lua plays it, and scripts/check-chapter.lua checks the chapter.
local function verify_fixed(entry, index)
  local rep = (chapters.lesson_by_id[entry.lesson].reps or {})[index]
  if not rep or entry.id ~= string.format('%s-%02d', entry.lesson, index) then
    fail('rep ' .. entry.id .. ' is not exercise ' .. index .. ' of its lesson')
  end
  local want = { id = entry.id, lesson = entry.lesson, tier = expected_tier(rep.par), skill = rep.skill, par = rep.par, text = text_checksum(rep) }
  if not vim.deep_equal(entry, want) then
    fail('rep ' .. entry.id .. ' is not the one in the chapter: ' .. vim.inspect(entry) .. ' want ' .. vim.inspect(want))
  end
  return rep
end

local by_lesson = {}
local order = {}
local seen_ids = {}
local seen_content = {}
local lock_count = 0

for _, entry in ipairs(deck) do
  local rep = entry
  if type(rep.id) ~= 'string' or rep.id == '' then
    fail('rep missing id')
  end
  if seen_ids[rep.id] then
    fail('duplicate rep id: ' .. rep.id)
  end
  seen_ids[rep.id] = true
  local lid = rep.lesson
  if order[#order] ~= lid then order[#order + 1] = lid end
  by_lesson[lid] = (by_lesson[lid] or 0) + 1
  if rep.lines == nil then rep = verify_fixed(entry, by_lesson[lid]) end

  local sig = lid .. '|' .. table.concat(rep.lines, '\n') .. '|' ..
    rep.cursor[1] .. ',' .. rep.cursor[2] .. '|' ..
    (rep.goal.cursor and (rep.goal.cursor[1] .. ',' .. rep.goal.cursor[2]) or table.concat(rep.goal.lines, '\n'))
  if seen_content[sig] then
    fail('duplicate rep content: ' .. entry.id .. ' duplicates ' .. seen_content[sig])
  end
  seen_content[sig] = entry.id
  if rep ~= entry then goto continue end

  if (rep.starter == true) ~= (chapters.lesson_by_id[lid].duel_starter == true) then
    fail('rep ' .. rep.id .. ': starter does not match duel_starter in the chapter')
  end
  verify_solution(rep)
  verify_coach(rep, 'deck ' .. rep.id)

  if type(rep.locks) ~= 'table' then
    fail(string.format('rep %s: locks must be an object', rep.id))
  end
  for locked_key, lock_par in pairs(rep.locks) do
    lock_count = lock_count + 1
    if not rep.goal.cursor then
      fail(string.format('rep %s: lock %q on non-cursor rep', rep.id, locked_key))
    end
    local bfs_par, bfs_path = bfs_without_key(rep, locked_key)
    if not bfs_par then
      fail(string.format('rep %s: lock %q has no BFS solution', rep.id, locked_key))
    end
    if bfs_par ~= lock_par then
      fail(string.format('rep %s: lock %q par=%d, BFS=%d (path=%q)',
        rep.id, locked_key, lock_par, bfs_par, bfs_path))
    end
    -- Verify the BFS path in one shot in Neovim
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, rep.lines)
    vim.api.nvim_win_set_cursor(0, { rep.cursor[1], rep.cursor[2] })
    vim.api.nvim_feedkeys(bfs_path, 'nx', false)
    local pos = vim.api.nvim_win_get_cursor(0)
    if pos[1] ~= rep.goal.cursor[1] or pos[2] ~= rep.goal.cursor[2] then
      fail(string.format('rep %s: lock %q BFS path %q landed at {%d,%d} != {%d,%d}',
        rep.id, locked_key, bfs_path, pos[1], pos[2], rep.goal.cursor[1], rep.goal.cursor[2]))
    end
  end
  ::continue::
end

-- Every lesson of every chapter, in teaching order
local LESSONS = vim.tbl_map(function(ls) return ls.id end, chapters.lessons)
if not vim.deep_equal(order, LESSONS) then
  fail('lessons in the deck: ' .. table.concat(order, ' ') .. ', in the chapters: ' .. table.concat(LESSONS, ' '))
end
for _, ls in ipairs(chapters.lessons) do
  local c = by_lesson[ls.id]
  if ls.reps and c ~= #ls.reps then
    fail(string.format('lesson %s has %d exercises, %d of them in the deck', ls.id, #ls.reps, c))
  elseif not ls.reps and c < 40 then
    fail(string.format('lesson %s has %d distinct reps, need at least 40', ls.id, c))
  end
end

if lock_count == 0 then
  fail('deck has zero lock entries')
end

-- Also verify generated coach texts across all lessons, boss phases, and skill drills
local drills = require('neoquest.arcade.drills')
local all_sources = {
  '1.1', '1.2', '1.3', '1.4', '1.5',
  'boss1.1', 'boss1.2', 'boss1.3',
  'skill:j', 'skill:k', 'skill:h', 'skill:l', 'skill:i', 'skill:<Esc>',
  'skill:w', 'skill:b', 'skill:e', 'skill:W', 'skill:B', 'skill:E',
}
for _, src in ipairs(all_sources) do
  for seed = 1, 3 do
    for n = 1, 10 do
      local rep = drills.rep(src, n, seed)
      verify_coach(rep, string.format('%s n=%d seed=%d', src, n, seed))
    end
  end
end

-- Check deterministic regeneration
local tmp = vim.fn.tempname() .. '.json'
local cmd = { 'nvim', '--headless', '-u', 'NONE', '-i', 'NONE', '-n', '-l', gen_script, tmp }
local res = vim.fn.system(cmd)
if vim.v.shell_error ~= 0 then
  fail('gen-deck.lua failed: ' .. tostring(res))
end
local regen = read_file(tmp)
os.remove(tmp)
if regen ~= raw then
  fail('regenerated deck.json is not byte-identical to committed deck.json')
end

-- The coach's motion model must agree with real Neovim from every cursor position,
-- and following its advice from anywhere must reach the target.
do
  package.path = root .. '/lua/?.lua;' .. package.path
  local drills = require('neoquest.arcade.drills')
  local editbox = require('neoquest.arcade.editbox')
  local compared, routes = 0, 0
  local b = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_win_set_buf(0, b)
  for _, id in ipairs({ '1.1', '1.2', '1.3', '1.4', '1.5', 'boss1' }) do
    for n = 1, 10 do
      for phase = 1, (id == 'boss1' and 3 or 1) do
        local rep = drills.rep(id, n, 77, id == 'boss1' and phase or nil)
        local lines = rep.lines
        vim.api.nvim_buf_set_lines(b, 0, -1, false, lines)
        for r = 1, #lines do
          for c = 0, math.max(0, #lines[r] - 1) do
            for key in ('hjklwbeWBE'):gmatch('.') do
              vim.api.nvim_win_set_cursor(0, { r, c })
              pcall(vim.cmd, 'normal! ' .. key)
              local got = vim.api.nvim_win_get_cursor(0)
              local mr, mc = editbox.motion(lines, r, c, c, key)
              if mr and (mr ~= got[1] or mc ~= got[2]) then
                fail(string.format('motion %s from %d,%d on %q: model %d,%d, Neovim %d,%d', key, r, c, lines[r], mr, mc, got[1], got[2]))
              end
              if not mr and lines[got[1]] and (got[1] ~= r) then
                fail(string.format('motion %s from %d,%d: model says blocked, Neovim moved to %d,%d', key, r, c, got[1], got[2]))
              end
              compared = compared + 1
            end
            if (r + c) % 5 == 0 then
              vim.api.nvim_win_set_cursor(0, { r, c })
              local target = rep.goal.cursor or rep.mark
              local hint = editbox.recovery_hint(rep, b, 0, 'n')
              if hint then
                for key, count in hint:gmatch('(%a) %((%d+)x%)') do
                  if id == '1.4' and key == 'e' then fail('1.4 coach suggested e before it is taught') end
                  vim.cmd('normal! ' .. key:rep(tonumber(count)))
                end
                local got = vim.api.nvim_win_get_cursor(0)
                if got[1] ~= target[1] or got[2] ~= target[2] then
                  fail(string.format('%s rep %d from %d,%d: "%s" ends at %d,%d, want %d,%d', id, n, r, c, hint, got[1], got[2], target[1], target[2]))
                end
                routes = routes + 1
              end
            end
          end
        end
      end
    end
  end
  print(string.format('PASS Coach routes: %d motions match Neovim, %d routes reach the target', compared, routes))
end

print(string.format('OK: %d reps verified across %d lessons (%d lock entries), regeneration byte-identical',
  #deck, #LESSONS, lock_count))
