local M = {}
-- LuaJIT bundled with Neovim 0.9 miscompiles this module (values swap type mid-loop).
if jit and vim.fn.has('nvim-0.10') == 0 then jit.off(true, true) end

local fn = vim.fn
local uv = vim.uv or vim.loop

local chapters = require('neoquest.arcade.chapters')

local VALID_GRAPHICS = {
  auto = true,
  full = true,
  ['256'] = true,
  ascii = true,
}

local ALLOWED_OLD_KEYS = {
  version = true, xp = true, streak = true, best_streak = true, last_day = true,
  onboarded = true, settings = true, lessons = true, skills = true, bosses = true,
}
local ALLOWED_SETTINGS_KEYS = { graphics = true, motion = true }
local ALLOWED_LESSON_KEYS = { clears = true, sum_ms = true, sum_keys = true, best_ms = true, fewest_keys = true, rounds = true }
local ALLOWED_ROUND_KEYS = { ms = true, keys = true, crits = true, kills = true, day = true }
local ALLOWED_BOSS_KEYS = { wins = true, best_shield = true }

local function only_keys(t, allowed)
  for k in pairs(t) do
    if not allowed[k] then return false end
  end
  return true
end

local MAX_OLD_SIZE = 1048576
local MAX_JOURNAL_SIZE = 67108864
local MAX_ROUNDS = 50
local MAX_SKILL_SAMPLES = 30
local MIN_WEAK_SAMPLES = 5

local event_seq = 0
local pending_ops = {}
local rand_seeded = false

local function is_nonneg_int(v)
  return type(v) == 'number' and v == v and v >= 0 and math.floor(v) == v and v < math.huge
end

local function is_nonneg_num(v)
  return type(v) == 'number' and v == v and v >= 0 and v < math.huge
end

local function is_dense_array(t)
  if type(t) ~= 'table' then return false end
  local count = 0
  for k in pairs(t) do
    if type(k) ~= 'number' or k < 1 or math.floor(k) ~= k then
      return false
    end
    count = count + 1
  end
  return count == #t
end

local function today_str()
  return os.date('%Y-%m-%d')
end

local function day_serial(s)
  if type(s) ~= 'string' or #s ~= 10 then return nil end
  local y, m, d = s:match('^(%d%d%d%d)%-(%d%d)%-(%d%d)$')
  if not y then return nil end
  y, m, d = tonumber(y), tonumber(m), tonumber(d)
  if m < 1 or m > 12 or d < 1 or d > 31 then return nil end
  if m <= 2 then y = y - 1 end
  local era = math.floor(y / 400)
  local yoe = y - era * 400
  local doy = math.floor((153 * (m + (m > 2 and -3 or 9)) + 2) / 5) + d - 1
  local doe = yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy
  return era * 146097 + doe - 719468
end

local function valid_day_str(s)
  if type(s) ~= 'string' then return false end
  if s == '' then return true end
  return day_serial(s) ~= nil
end

local function day_diff(a, b)
  local sa, sb = day_serial(a), day_serial(b)
  if not sa or not sb then return 999 end
  return sb - sa
end

local function new_event_id()
  if not rand_seeded then
    rand_seeded = true
    math.randomseed((uv.hrtime() % 2147483647) + uv.os_getpid())
  end
  event_seq = event_seq + 1
  return string.format('%d-%s-%d-%06x', uv.os_getpid(), tostring(uv.hrtime()), event_seq, math.random(0, 0xffffff))
end

function M.path()
  return fn.stdpath('data') .. '/neoquest_arcade.jsonl'
end

function M.legacy_path()
  return fn.stdpath('data') .. '/neoquest_arcade.json'
end

function M.default_state()
  return {
    version = 1,
    xp = 0,
    streak = 0,
    best_streak = 0,
    last_day = '',
    onboarded = false,
    settings = {
      graphics = 'auto',
      motion = true,
    },
    lessons = {},
    skills = {},
    bosses = {},
    duel_nick = nil,
    duel = {
      played = 0,
      wins = 0,
      losses = 0,
      draws = 0,
      best_combo = 0,
    },
    _duel_seen = {},
    _duel_day_counts = {},
  }
end

local function touch_streak(st, day)
  local d = (type(day) == 'string' and day ~= '') and day or today_str()
  if st.last_day == d then
    if st.streak == 0 then st.streak = 1 end
  elseif st.last_day ~= '' and day_diff(st.last_day, d) == 1 then
    st.streak = st.streak + 1
    st.last_day = d
  elseif st.last_day ~= '' and day_diff(st.last_day, d) < 0 then
    if st.streak == 0 then st.streak = 1 end
  else
    st.streak = 1
    st.last_day = d
  end
  if st.streak > st.best_streak then
    st.best_streak = st.streak
  end
end

local function validate_old_save(data)
  if type(data) ~= 'table' or not is_nonneg_int(data.version) or data.version < 1 then
    return nil, 'corrupt'
  end
  if data.version > 1 then return nil, 'newer' end
  if not only_keys(data, ALLOWED_OLD_KEYS)
    or not is_nonneg_int(data.xp) or not is_nonneg_int(data.streak) or not is_nonneg_int(data.best_streak)
    or not valid_day_str(data.last_day) or type(data.onboarded) ~= 'boolean'
    or type(data.settings) ~= 'table' or not only_keys(data.settings, ALLOWED_SETTINGS_KEYS)
    or not VALID_GRAPHICS[data.settings.graphics] or type(data.settings.motion) ~= 'boolean'
    or type(data.lessons) ~= 'table' or type(data.skills) ~= 'table' or type(data.bosses) ~= 'table' then
    return nil, 'corrupt'
  end

  local st = M.default_state()
  st.xp, st.streak, st.best_streak, st.last_day, st.onboarded =
    data.xp, data.streak, data.best_streak, data.last_day, data.onboarded
  st.settings.graphics, st.settings.motion = data.settings.graphics, data.settings.motion

  for id, rec in pairs(data.lessons) do
    if type(id) ~= 'string' or type(rec) ~= 'table' or not only_keys(rec, ALLOWED_LESSON_KEYS)
      or not is_nonneg_int(rec.clears) or not is_nonneg_num(rec.sum_ms) or not is_nonneg_int(rec.sum_keys)
      or (rec.best_ms ~= nil and not is_nonneg_num(rec.best_ms))
      or (rec.fewest_keys ~= nil and not is_nonneg_int(rec.fewest_keys))
      or not is_dense_array(rec.rounds) then
      return nil, 'corrupt'
    end
    local rounds = {}
    for i = 1, #rec.rounds do
      local r = rec.rounds[i]
      if type(r) ~= 'table' or not only_keys(r, ALLOWED_ROUND_KEYS)
        or not is_nonneg_num(r.ms) or not is_nonneg_int(r.keys)
        or not is_nonneg_int(r.crits) or not is_nonneg_int(r.kills) or not valid_day_str(r.day) then
        return nil, 'corrupt'
      end
      rounds[i] = { ms = r.ms, keys = r.keys, crits = r.crits, kills = r.kills, day = r.day }
    end
    st.lessons[id] = {
      clears = rec.clears, sum_ms = rec.sum_ms, sum_keys = rec.sum_keys,
      best_ms = rec.best_ms, fewest_keys = rec.fewest_keys, rounds = rounds,
    }
  end

  for skill, list in pairs(data.skills) do
    if type(skill) ~= 'string' or not is_dense_array(list) then return nil, 'corrupt' end
    local copy = {}
    for i = 1, #list do
      if type(list[i]) ~= 'boolean' then return nil, 'corrupt' end
      copy[i] = list[i]
    end
    st.skills[skill] = copy
  end

  for id, b in pairs(data.bosses) do
    if type(id) ~= 'string' or type(b) ~= 'table' or not only_keys(b, ALLOWED_BOSS_KEYS)
      or not is_nonneg_int(b.wins) or not is_nonneg_int(b.best_shield) then
      return nil, 'corrupt'
    end
    st.bosses[id] = { wins = b.wins, best_shield = b.best_shield }
  end

  return st, nil
end

local function load_legacy_readonly()
  local p = M.legacy_path()
  local stat = uv.fs_stat(p)
  if not stat then return M.default_state(), nil end
  if stat.type ~= 'file' or stat.size == 0 or stat.size > MAX_OLD_SIZE then
    return M.default_state(), 'corrupt'
  end
  local fd = uv.fs_open(p, 'r', 420)
  if not fd then return M.default_state(), 'corrupt' end
  local raw = uv.fs_read(fd, stat.size, 0)
  uv.fs_close(fd)
  if type(raw) ~= 'string' or raw == '' then return M.default_state(), 'corrupt' end
  local ok, data = pcall(vim.json.decode, raw)
  if not ok then return M.default_state(), 'corrupt' end
  local st, err = validate_old_save(data)
  if err then return M.default_state(), err end
  return st, nil
end

local function apply_round_fast(st, r, defer_streak)
  local id = tostring(r.lesson)
  local ms = math.max(0, math.floor(r.ms or 0))
  local keys = math.max(0, math.floor(r.keys or 0))
  local crits = math.max(0, math.floor(r.crits or 0))
  local kills = math.max(0, math.floor(r.kills or 0))
  local alone = math.max(0, math.floor(r.alone or 0))
  local helped = math.max(0, math.floor(r.helped or 0))
  local day = (type(r.day) == 'string' and r.day ~= '') and r.day or today_str()

  local xp_gain = 50 + 5 * crits + 5 * kills
  st.xp = st.xp + xp_gain
  st.onboarded = true
  if defer_streak then
    defer_streak[day] = true
  else
    touch_streak(st, day)
  end

  -- Weak-spot drills have their own reps and par, so they never touch a lesson's records.
  if r.drill == true then
    st.drill_ms = (st.drill_ms or 0) + ms
  end
  local rec = st.lessons[id]
  if r.drill == true then
    rec = { clears = 0, sum_ms = 0, sum_keys = 0, rounds = {} }
  elseif not rec then
    rec = { clears = 0, sum_ms = 0, sum_keys = 0, best_ms = nil, fewest_keys = nil, alone = 0, helped = 0, rounds = {} }
    st.lessons[id] = rec
  end

  rec.clears = rec.clears + 1
  rec.sum_ms = rec.sum_ms + ms
  rec.sum_keys = rec.sum_keys + keys
  rec.alone = (rec.alone or 0) + alone
  rec.helped = (rec.helped or 0) + helped
  -- Kept here because only the last rounds stay in memory. Rounds from before help was
  -- counted have no numbers, so they prove nothing.
  if alone > 0 and r.helped == 0 then rec.solo = true end
  rec.best_ms = rec.best_ms and math.min(rec.best_ms, ms) or ms
  rec.fewest_keys = rec.fewest_keys and math.min(rec.fewest_keys, keys) or keys
  local rounds = rec.rounds
  rounds[#rounds + 1] = { ms = ms, keys = keys, crits = crits, kills = kills, alone = alone, helped = helped, day = day }
  if not defer_streak then
    while #rounds > MAX_ROUNDS do table.remove(rounds, 1) end
  end

  local reps = r.reps
  if reps then
    for i = 1, #reps do
      local rep = reps[i]
      local sk = rep.skill
      if type(sk) == 'string' and sk ~= '' then
        local list = st.skills[sk]
        if not list then
          list = {}
          st.skills[sk] = list
        end
        list[#list + 1] = rep.ok == true
        if not defer_streak then
          while #list > MAX_SKILL_SAMPLES do table.remove(list, 1) end
        end
      end
    end
  end

  return xp_gain
end

local function apply_boss_fast(st, r, defer_streak)
  local id = tostring(r.boss or 'boss1')
  local won = r.won == true
  local shield = math.max(0, math.floor(r.shield or 0))
  local alone = math.max(0, math.floor(r.alone or 0))
  local helped = math.max(0, math.floor(r.helped or 0))
  local day = (type(r.day) == 'string' and r.day ~= '') and r.day or today_str()

  local b = st.bosses[id]
  if not b then
    b = { wins = 0, best_shield = 0, alone = 0, helped = 0 }
    st.bosses[id] = b
  end
  if not won then return 0 end

  local xp_gain = (b.wins == 0) and 200 or 50
  b.wins = b.wins + 1
  b.alone = (b.alone or 0) + alone
  b.helped = (b.helped or 0) + helped
  if shield > b.best_shield then b.best_shield = shield end
  st.xp = st.xp + xp_gain
  st.onboarded = true
  if defer_streak then
    defer_streak[day] = true
  else
    touch_streak(st, day)
  end
  return xp_gain
end

local function apply_duel_fast(st, r, defer_streak)
  local mid = tostring(r.match_id or '')
  if mid == '' then return 0 end
  st._duel_seen = st._duel_seen or {}
  if st._duel_seen[mid] then return 0 end
  st._duel_seen[mid] = true

  local res = tostring(r.result or 'draw')
  local reason = tostring(r.reason or '')
  local forfeited = (r.forfeited == true) or (res == 'loss' and reason == 'forfeit')
  local best_combo = math.max(0, math.floor(r.best_combo or 0))
  local day = (type(r.day) == 'string' and r.day ~= '') and r.day or today_str()

  st.duel = st.duel or { played = 0, wins = 0, losses = 0, draws = 0, best_combo = 0 }
  st._duel_day_counts = st._duel_day_counts or {}

  if res == 'void' then
    return 0
  end

  st.duel.played = st.duel.played + 1
  if res == 'win' then
    st.duel.wins = st.duel.wins + 1
  elseif res == 'loss' then
    st.duel.losses = st.duel.losses + 1
  else
    st.duel.draws = st.duel.draws + 1
  end
  if best_combo > st.duel.best_combo then
    st.duel.best_combo = best_combo
  end

  local day_n = st._duel_day_counts[day] or 0
  st._duel_day_counts[day] = day_n + 1

  local xp_gain = 0
  if not forfeited and day_n < 10 then
    xp_gain = (res == 'win') and 60 or 30
    st.xp = st.xp + xp_gain
    st.onboarded = true
    if defer_streak then
      defer_streak[day] = true
    else
      touch_streak(st, day)
    end
  end
  return xp_gain
end

local function apply_event(st, ev, seen_ids, streak_days)
  if type(ev) ~= 'table' or type(ev.id) ~= 'string' or ev.id == '' or type(ev.type) ~= 'string' then
    return false
  end
  if seen_ids[ev.id] then return true end

  if ev.type == 'round' then
    if type(ev.lesson) ~= 'string' or ev.lesson == ''
      or not is_nonneg_num(ev.ms) or not is_nonneg_int(ev.keys)
      or not is_nonneg_int(ev.crits) or not is_nonneg_int(ev.kills)
      or (ev.alone ~= nil and not is_nonneg_int(ev.alone))
      or (ev.helped ~= nil and not is_nonneg_int(ev.helped))
      or (ev.drill ~= nil and type(ev.drill) ~= 'boolean')
      or not valid_day_str(ev.day) or ev.day == '' then
      return false
    end
    if ev.reps ~= nil then
      if not is_dense_array(ev.reps) then return false end
      for i = 1, #ev.reps do
        local rep = ev.reps[i]
        if type(rep) ~= 'table' or type(rep.skill) ~= 'string' or type(rep.ok) ~= 'boolean' then
          return false
        end
      end
    end
    seen_ids[ev.id] = true
    apply_round_fast(st, ev, streak_days)
    return true
  elseif ev.type == 'boss' then
    if type(ev.boss) ~= 'string' or ev.boss == ''
      or type(ev.won) ~= 'boolean' or not is_nonneg_int(ev.shield)
      or (ev.alone ~= nil and not is_nonneg_int(ev.alone))
      or (ev.helped ~= nil and not is_nonneg_int(ev.helped))
      or not valid_day_str(ev.day) or ev.day == '' then
      return false
    end
    seen_ids[ev.id] = true
    apply_boss_fast(st, ev, streak_days)
    return true
  elseif ev.type == 'settings' then
    if ev.graphics ~= nil and not VALID_GRAPHICS[ev.graphics] then return false end
    if ev.motion ~= nil and type(ev.motion) ~= 'boolean' then return false end
    seen_ids[ev.id] = true
    if ev.graphics ~= nil then st.settings.graphics = ev.graphics end
    if ev.motion ~= nil then st.settings.motion = ev.motion end
    return true
  elseif ev.type == 'duel_nick' then
    if type(ev.nick) ~= 'string' or #ev.nick < 1 or #ev.nick > 16 then return false end
    seen_ids[ev.id] = true
    st.duel_nick = ev.nick
    return true
  elseif ev.type == 'unlock_all' then
    seen_ids[ev.id] = true
    st.unlocked_all = true
    st.onboarded = true
    return true
  elseif ev.type == 'duel' then
    if type(ev.match_id) ~= 'string' or ev.match_id == ''
      or type(ev.result) ~= 'string'
      or not is_nonneg_int(ev.best_combo or 0)
      or not valid_day_str(ev.day) or ev.day == '' then
      return false
    end
    seen_ids[ev.id] = true
    apply_duel_fast(st, ev, streak_days)
    return true
  end

  -- Unknown event type: skip silently and preserve bytes
  seen_ids[ev.id] = true
  return true
end

local function trim_tail(list, max_n)
  local n = #list
  if n <= max_n then return list end
  local out = {}
  local offset = n - max_n
  for i = 1, max_n do
    out[i] = list[offset + i]
  end
  return out
end

function M.load(opts)
  local st, old_err = load_legacy_readonly()
  local seen_ids = {}
  local streak_days = {}
  local bad_lines = 0

  local jp = M.path()
  local stat = uv.fs_stat(jp)
  if stat then
    if stat.type ~= 'file' or stat.size > MAX_JOURNAL_SIZE then
      bad_lines = 1
    elseif stat.size > 0 then
      local fd = uv.fs_open(jp, 'r', 420)
      if not fd then
        bad_lines = 1
      else
        local raw = uv.fs_read(fd, stat.size, 0)
        uv.fs_close(fd)
        if type(raw) ~= 'string' then
          bad_lines = 1
        else
          for line in raw:gmatch('[^\r\n]+') do
            if line:match('%S') then
              local ok, ev = pcall(vim.json.decode, line)
              if not ok or not apply_event(st, ev, seen_ids, streak_days) then
                bad_lines = bad_lines + 1
              end
            end
          end
        end
      end
    end
  end

  if not (opts and opts.disk_only) then
    for i = 1, #pending_ops do
      apply_event(st, pending_ops[i].event, seen_ids, streak_days)
    end
  end

  -- Order streak events by local day
  local days = {}
  for d in pairs(streak_days) do
    days[#days + 1] = d
  end
  if #days > 0 then
    table.sort(days)
    for i = 1, #days do
      touch_streak(st, days[i])
    end
  end

  for _, rec in pairs(st.lessons) do
    if #rec.rounds > MAX_ROUNDS then
      rec.rounds = trim_tail(rec.rounds, MAX_ROUNDS)
    end
  end
  for sk, list in pairs(st.skills) do
    if #list > MAX_SKILL_SAMPLES then
      st.skills[sk] = trim_tail(list, MAX_SKILL_SAMPLES)
    end
  end

  local meta = {
    old_err = old_err,
    bad_lines = bad_lines,
    pending = #pending_ops,
  }
  local primary_err = old_err or (bad_lines > 0 and 'journal_warn' or nil)
  return st, primary_err, meta
end

local function append_event(ev)
  local ok_enc, json_line = pcall(vim.json.encode, ev)
  if not ok_enc or type(json_line) ~= 'string' or json_line:find('\n', 1, true) then
    return false, 'encode_failed'
  end

  local p = M.path()
  local dir = fn.fnamemodify(p, ':h')
  if fn.isdirectory(dir) == 0 then
    local ok_mk = pcall(fn.mkdir, dir, 'p')
    if not ok_mk or fn.isdirectory(dir) == 0 then
      return false, 'mkdir_failed'
    end
  end

  local fd, _, open_err = uv.fs_open(p, 'a', 420)
  if not fd then
    return false, open_err or 'open_failed'
  end

  local payload = '\n' .. json_line .. '\n'
  local fstat = uv.fs_fstat(fd)
  if fstat and fstat.size and (fstat.size + #payload) > MAX_JOURNAL_SIZE then
    pcall(uv.fs_close, fd)
    return false, 'file_too_large'
  end

  local write_fn = M._write_fn or uv.fs_write
  local written, _, werr = write_fn(fd, payload, -1)
  if type(written) ~= 'number' or written ~= #payload then
    pcall(uv.fs_close, fd)
    return false, werr or 'short_write'
  end

  local synced, _, serr = uv.fs_fsync(fd)
  pcall(uv.fs_close, fd)
  if not synced then
    return false, serr or 'fsync_failed'
  end
  return true, nil
end

function M.pending_count()
  return #pending_ops
end

function M.clear_pending()
  pending_ops = {}
end

function M.pending_summary()
  local rounds, bosses, settings, xp = 0, 0, 0, 0
  local unlocked = false
  for i = 1, #pending_ops do
    local op = pending_ops[i]
    local ev = op.event
    if ev.type == 'round' then
      rounds = rounds + 1
      xp = xp + (op.xp_gain or 0)
    elseif ev.type == 'boss' then
      if ev.won then
        bosses = bosses + 1
        xp = xp + (op.xp_gain or 0)
      end
    elseif ev.type == 'settings' then
      settings = settings + 1
    elseif ev.type == 'unlock_all' then
      unlocked = true
    end
  end
  local parts = {}
  if rounds > 0 then
    parts[#parts + 1] = string.format('%d %s', rounds, rounds == 1 and 'round' or 'rounds')
  end
  if bosses > 0 then
    parts[#parts + 1] = string.format('%d boss %s', bosses, bosses == 1 and 'win' or 'wins')
  end
  if settings > 0 then
    parts[#parts + 1] = string.format('%d %s', settings, settings == 1 and 'setting' or 'settings')
  end
  if unlocked then
    parts[#parts + 1] = 'chapter unlock'
  end
  if #parts == 0 then return 'unsaved progress' end
  local desc = table.concat(parts, ', ')
  if xp > 0 then
    desc = desc .. string.format(' (%d XP)', xp)
  end
  return desc
end

function M.flush_pending()
  local last_err = nil
  while #pending_ops > 0 do
    local ok, err = append_event(pending_ops[1].event)
    if ok then
      table.remove(pending_ops, 1)
    else
      last_err = err
      break
    end
  end
  local st = M.load()
  return st, (#pending_ops == 0), last_err
end

function M.save_round(r)
  local crits = math.max(0, math.floor(r.crits or 0))
  local kills = math.max(0, math.floor(r.kills or 0))
  local this_xp = 50 + 5 * crits + 5 * kills
  local reps = {}
  for _, rep in ipairs(r.reps or {}) do
    if type(rep.skill) == 'string' and rep.skill ~= '' then
      reps[#reps + 1] = { skill = rep.skill, ok = rep.ok == true }
    end
  end
  local ev = {
    v = 1,
    id = new_event_id(),
    type = 'round',
    lesson = tostring(r.lesson),
    ms = math.max(0, math.floor(r.ms or 0)),
    keys = math.max(0, math.floor(r.keys or 0)),
    crits = crits,
    kills = kills,
    day = (type(r.day) == 'string' and r.day ~= '') and r.day or today_str(),
  }
  if #reps > 0 then ev.reps = reps end
  if r.drill == true then ev.drill = true end
  if r.alone ~= nil then ev.alone = math.max(0, math.floor(r.alone)) end
  if r.helped ~= nil then ev.helped = math.max(0, math.floor(r.helped)) end
  pending_ops[#pending_ops + 1] = { event = ev, xp_gain = this_xp }
  local st, ok, err = M.flush_pending()
  return st, ok, err, this_xp
end

function M.save_boss(r)
  local id = tostring(r.boss or 'boss1')
  local won = r.won == true
  local cur = M.load()
  local prev_wins = (cur.bosses[id] and cur.bosses[id].wins) or 0
  local this_xp = won and ((prev_wins == 0) and 200 or 50) or 0
  local ev = {
    v = 1,
    id = new_event_id(),
    type = 'boss',
    boss = id,
    won = won,
    shield = math.max(0, math.floor(r.shield or 0)),
    day = (type(r.day) == 'string' and r.day ~= '') and r.day or today_str(),
  }
  if r.alone ~= nil then ev.alone = math.max(0, math.floor(r.alone)) end
  if r.helped ~= nil then ev.helped = math.max(0, math.floor(r.helped)) end
  pending_ops[#pending_ops + 1] = { event = ev, xp_gain = this_xp }
  local st, ok, err = M.flush_pending()
  return st, ok, err, this_xp
end

function M.save_settings(patch)
  local ev = {
    v = 1,
    id = new_event_id(),
    type = 'settings',
  }
  if patch.graphics ~= nil and VALID_GRAPHICS[patch.graphics] then
    ev.graphics = patch.graphics
  end
  if patch.motion ~= nil then
    ev.motion = patch.motion == true
  end
  pending_ops[#pending_ops + 1] = { event = ev, xp_gain = 0 }
  local st, ok, err = M.flush_pending()
  return st, ok, err
end

-- Opens every lesson and boss, for players who already know Vim. Gives nothing else.
-- 0.9.0 skips this event and keeps its own unlock rule.
function M.save_unlock_all()
  local ev = {
    v = 1,
    id = new_event_id(),
    type = 'unlock_all',
  }
  pending_ops[#pending_ops + 1] = { event = ev, xp_gain = 0 }
  return M.flush_pending()
end

function M.record_round(st, r)
  return apply_round_fast(st, r, nil)
end

function M.record_boss(st, r)
  return apply_boss_fast(st, r, nil)
end

function M.record_duel(st, r)
  return apply_duel_fast(st, r, nil)
end

function M.save_duel(r)
  local cur = M.load()
  local day = (type(r.day) == 'string' and r.day ~= '') and r.day or today_str()
  local ev = {
    v = 1,
    id = new_event_id(),
    type = 'duel',
    match_id = tostring(r.match_id or ''),
    result = tostring(r.result or 'draw'),
    reason = tostring(r.reason or ''),
    forfeited = r.forfeited == true or (r.result == 'loss' and r.reason == 'forfeit'),
    best_combo = math.max(0, math.floor(r.best_combo or 0)),
    day = day,
  }
  local this_xp = apply_duel_fast(cur, ev, nil)
  pending_ops[#pending_ops + 1] = { event = ev, xp_gain = this_xp }
  local st, ok, err = M.flush_pending()
  return st, ok, err, this_xp
end

function M.save_duel_nick(nick)
  if type(nick) ~= 'string' or #nick < 1 or #nick > 16 then
    return M.load(), false, 'invalid_nick'
  end
  local ev = {
    v = 1,
    id = new_event_id(),
    type = 'duel_nick',
    nick = nick,
  }
  pending_ops[#pending_ops + 1] = { event = ev, xp_gain = 0 }
  return M.flush_pending()
end

-- A lesson opens when the one before it is cleared, a boss when its whole chapter is
-- cleared, and a chapter when the previous boss is beaten. A player can also open them all.
function M.unlocked(st, id)
  if st.unlocked_all then
    return chapters.lesson_by_id[id] ~= nil or chapters.boss_by_id[id] ~= nil
  end
  local open = true
  for _, chapter in ipairs(chapters.list) do
    local all_cleared = true
    for _, ls in ipairs(chapter.lessons) do
      if ls.id == id then return open end
      local rec = st.lessons[ls.id]
      open = rec ~= nil and rec.clears >= 1
      all_cleared = all_cleared and open
    end
    if chapter.boss.id == id then return all_cleared end
    local boss = st.bosses[chapter.boss.id]
    open = boss ~= nil and boss.wins >= 1
  end
  return false
end

function M.level(xp)
  return math.floor(math.sqrt(math.max(0, xp or 0) / 50)) + 1
end

function M.weak_spot(st)
  local names = {}
  for k in pairs(st.skills or {}) do
    names[#names + 1] = k
  end
  table.sort(names)

  local best_skill, best_ratio, best_pct = nil, 1.0, nil
  for _, skill in ipairs(names) do
    local samples = st.skills[skill]
    local n = #samples
    if n >= MIN_WEAK_SAMPLES then
      local ok_count = 0
      for i = 1, n do
        if samples[i] then ok_count = ok_count + 1 end
      end
      local ratio = ok_count / n
      if ok_count < n and ratio < best_ratio then
        best_ratio = ratio
        best_skill = skill
        best_pct = math.floor(ratio * 100 + 0.5)
      end
    end
  end
  return best_skill, best_pct
end

function M.current_streak(st, today)
  local d = today or today_str()
  if not st.last_day or st.last_day == '' then return 0 end
  if day_diff(st.last_day, d) > 1 then return 0 end
  return st.streak or 0
end

function M.total_seconds(st)
  local ms = st.drill_ms or 0
  for _, rec in pairs(st.lessons or {}) do
    ms = ms + (rec.sum_ms or 0)
  end
  return ms / 1000
end

return M
