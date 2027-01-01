-- Deterministic generator for link/internal/deck/deck.json from the chapters
-- Usage: nvim --headless -u NONE -i NONE -n -l scripts/gen-deck.lua [output_path]

local root = vim.fn.getcwd()
package.path = root .. '/lua/?.lua;' .. root .. '/lua/?/init.lua;' .. package.path

local chapters = require('neoquest.arcade.chapters')
local drills = require('neoquest.arcade.drills')
local duel = require('neoquest.arcade.duel')

local out_path = (arg and arg[1]) or (root .. '/link/internal/deck/deck.json')

-- The deck has every lesson, in teaching order. The Go helper knows only the lessons in it.
-- A lesson with a generator gets this many exercises, text and all. Fixed exercises are all in the
-- deck, but without their text: the server never needs it, and the game has it in the chapter file.
-- "text" is a checksum of it, so the deck changes whenever a player would see something else.
local REPS_PER_LESSON = 40
local BASE_SEED = 20261225

local MOVE_KEYS = 'hjklwbeWBE'

local buf = vim.api.nvim_create_buf(false, true)
vim.api.nvim_set_current_buf(buf)
vim.bo[buf].buftype = 'nofile'
vim.bo[buf].swapfile = false
vim.wo.wrap = false

local function compute_tier(par)
  if par <= 2 then return 1 end
  if par <= 4 then return 2 end
  return 3
end

local function bfs_without_key(rep, lesson_id, locked_key)
  local allowed = {}
  for _, k in ipairs(chapters.taught(lesson_id)) do
    if k ~= locked_key and MOVE_KEYS:find(k, 1, true) then
      allowed[#allowed + 1] = k
    end
  end

  vim.api.nvim_buf_set_lines(buf, 0, -1, false, rep.lines)
  local sr, sc = rep.cursor[1], rep.cursor[2]
  local tr, tc = rep.goal.cursor[1], rep.goal.cursor[2]
  if sr == tr and sc == tc then return 0 end

  local start_k = sr .. ':' .. sc
  local visited = { [start_k] = true }
  local queue = { { r = sr, c = sc, dist = 0 } }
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
        return cur.dist + 1
      end
      local nk = nr .. ':' .. nc
      if not visited[nk] then
        visited[nk] = true
        queue[#queue + 1] = { r = nr, c = nc, dist = cur.dist + 1 }
      end
    end
  end
  return nil
end

local function json_escape(s)
  return (s:gsub('[%z\1-\31\\"]', function(c)
    if c == '\\' then return '\\\\' end
    if c == '"' then return '\\"' end
    if c == '\n' then return '\\n' end
    if c == '\r' then return '\\r' end
    if c == '\t' then return '\\t' end
    return string.format('\\u%04x', c:byte())
  end))
end

local function encode_str(s)
  return '"' .. json_escape(s) .. '"'
end

local function encode_str_array(arr)
  local parts = {}
  for i = 1, #arr do
    parts[i] = encode_str(arr[i])
  end
  return '[' .. table.concat(parts, ',') .. ']'
end

local function encode_int_array(arr)
  local parts = {}
  for i = 1, #arr do
    parts[i] = tostring(arr[i])
  end
  return '[' .. table.concat(parts, ',') .. ']'
end

local function encode_locks(locks)
  local keys = {}
  for k in pairs(locks) do
    keys[#keys + 1] = k
  end
  table.sort(keys)
  local parts = {}
  for i = 1, #keys do
    local k = keys[i]
    parts[i] = encode_str(k) .. ':' .. tostring(locks[k])
  end
  return '{' .. table.concat(parts, ',') .. '}'
end

local function encode_goal(goal)
  if goal.cursor then
    return '{"cursor":' .. encode_int_array(goal.cursor) .. '}'
  end
  return '{"lines":' .. encode_str_array(goal.lines) .. '}'
end

local function encode_rep(r)
  local fields = {
    '"id":' .. encode_str(r.id),
    '"lesson":' .. encode_str(r.lesson),
    '"tier":' .. tostring(r.tier),
    '"skill":' .. encode_str(r.skill),
  }
  if r.text then
    fields[#fields + 1] = '"par":' .. tostring(r.par)
    fields[#fields + 1] = '"text":' .. encode_str(r.text)
    return '  {' .. table.concat(fields, ',') .. '}'
  end
  if r.starter then fields[#fields + 1] = '"starter":true' end
  vim.list_extend(fields, {
    '"lines":' .. encode_str_array(r.lines),
    '"cursor":' .. encode_int_array(r.cursor),
    '"goal":' .. encode_goal(r.goal),
    '"par":' .. tostring(r.par),
    '"solution":' .. encode_str(r.solution),
    '"coach":' .. encode_str(r.coach),
    '"locks":' .. encode_locks(r.locks),
  })
  return '  {' .. table.concat(fields, ',') .. '}'
end

local all_reps = {}

local function add_fixed(lesson)
  for i, rep in ipairs(lesson.reps) do
    all_reps[#all_reps + 1] = {
      id = string.format('%s-%02d', lesson.id, i),
      lesson = lesson.id,
      tier = compute_tier(rep.par),
      skill = rep.skill,
      par = rep.par,
      text = duel.text_checksum(rep),
    }
  end
end

local function add_generated(lesson)
  local lid = lesson.id
  local seen = {}
  local collected = 0
  local n = 1
  while collected < REPS_PER_LESSON do
    if n > 5000 then
      error('Could not collect ' .. REPS_PER_LESSON .. ' distinct reps for lesson ' .. lid)
    end
    local rep = drills.rep(lid, n, BASE_SEED)
    local sig = table.concat(rep.lines, '\n') .. '|' ..
      rep.cursor[1] .. ',' .. rep.cursor[2] .. '|' ..
      (rep.goal.cursor and (rep.goal.cursor[1] .. ',' .. rep.goal.cursor[2]) or table.concat(rep.goal.lines, '\n'))
    if not seen[sig] then
      seen[sig] = true
      collected = collected + 1
      local locks = {}
      if lesson.duel_lock and rep.goal.cursor then
        local locked_key = rep.skill
        local lpar = bfs_without_key(rep, lid, locked_key)
        if lpar and lpar > rep.par then
          locks[locked_key] = lpar
        end
      end
      all_reps[#all_reps + 1] = {
        id = string.format('%s-%02d', lid, collected),
        lesson = lid,
        tier = compute_tier(rep.par),
        skill = rep.skill,
        starter = lesson.duel_starter,
        lines = rep.lines,
        cursor = rep.cursor,
        goal = rep.goal,
        par = rep.par,
        solution = rep.solution,
        coach = rep.coach,
        locks = locks,
      }
    end
    n = n + 1
  end
end

for _, lesson in ipairs(chapters.lessons) do
  if lesson.reps then add_fixed(lesson) else add_generated(lesson) end
end

local out_lines = { '[' }
for i = 1, #all_reps do
  local comma = (i < #all_reps) and ',' or ''
  out_lines[#out_lines + 1] = encode_rep(all_reps[i]) .. comma
end
out_lines[#out_lines + 1] = ']'

local dir = vim.fn.fnamemodify(out_path, ':h')
vim.fn.mkdir(dir, 'p')

local f = assert(io.open(out_path, 'wb'))
f:write(table.concat(out_lines, '\n') .. '\n')
f:close()
