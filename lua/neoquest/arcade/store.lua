local M = {}

local fn = vim.fn
local uv = vim.uv or vim.loop

M.LESSON_ORDER = { '1.1', '1.2', '1.3', '1.4', '1.5' }

local VALID_GRAPHICS = {
  auto = true,
  full = true,
  ['256'] = true,
  ascii = true,
}

local MAX_FILE_SIZE = 1048576
local MAX_ROUNDS = 50
local MAX_SKILL_SAMPLES = 30
local MIN_WEAK_SAMPLES = 5
local LOCK_STALE_SEC = 5
local LOCK_WAIT_MS = 5000

local function is_nonneg_int(v)
  return type(v) == 'number' and v == v and v >= 0 and math.floor(v) == v and v < math.huge
end

local function is_nonneg_num(v)
  return type(v) == 'number' and v == v and v >= 0 and v < math.huge
end

local function today_str()
  return os.date('%Y-%m-%d')
end

local function date_ts(s)
  if type(s) ~= 'string' then return nil end
  local y, m, d = s:match('^(%d%d%d%d)%-(%d%d)%-(%d%d)$')
  if not y then return nil end
  return os.time({ year = tonumber(y), month = tonumber(m), day = tonumber(d), hour = 12 })
end

local function day_diff(a, b)
  local ta, tb = date_ts(a), date_ts(b)
  if not ta or not tb then return 999 end
  return math.floor((tb - ta) / 86400 + 0.5)
end

function M.path()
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
  }
end

local function validate_and_copy(data)
  if type(data) ~= 'table' then return nil, 'corrupt' end
  if type(data.version) ~= 'number' or data.version ~= math.floor(data.version) or data.version < 1 then
    return nil, 'corrupt'
  end
  if data.version > 1 then
    return nil, 'newer'
  end

  if not is_nonneg_int(data.xp) then return nil, 'corrupt' end
  if not is_nonneg_int(data.streak) then return nil, 'corrupt' end
  if not is_nonneg_int(data.best_streak) then return nil, 'corrupt' end
  if type(data.last_day) ~= 'string' then return nil, 'corrupt' end
  if type(data.onboarded) ~= 'boolean' then return nil, 'corrupt' end

  if type(data.settings) ~= 'table' then return nil, 'corrupt' end
  if not VALID_GRAPHICS[data.settings.graphics] then return nil, 'corrupt' end
  if type(data.settings.motion) ~= 'boolean' then return nil, 'corrupt' end

  if type(data.lessons) ~= 'table' then return nil, 'corrupt' end
  if type(data.skills) ~= 'table' then return nil, 'corrupt' end
  if type(data.bosses) ~= 'table' then return nil, 'corrupt' end

  local st = M.default_state()
  st.xp = data.xp
  st.streak = data.streak
  st.best_streak = math.max(data.streak, data.best_streak)
  st.last_day = data.last_day
  st.onboarded = data.onboarded
  st.settings.graphics = data.settings.graphics
  st.settings.motion = data.settings.motion

  for id, rec in pairs(data.lessons) do
    if type(id) ~= 'string' or type(rec) ~= 'table' then return nil, 'corrupt' end
    if not is_nonneg_int(rec.clears) or not is_nonneg_num(rec.sum_ms) or not is_nonneg_int(rec.sum_keys) then
      return nil, 'corrupt'
    end
    if rec.best_ms ~= nil and not is_nonneg_num(rec.best_ms) then return nil, 'corrupt' end
    if rec.fewest_keys ~= nil and not is_nonneg_int(rec.fewest_keys) then return nil, 'corrupt' end
    if type(rec.rounds) ~= 'table' then return nil, 'corrupt' end
    local rounds = {}
    for i = 1, #rec.rounds do
      local r = rec.rounds[i]
      if type(r) ~= 'table' or not is_nonneg_num(r.ms) or not is_nonneg_int(r.keys) then
        return nil, 'corrupt'
      end
      rounds[i] = {
        ms = r.ms,
        keys = r.keys,
        crits = is_nonneg_int(r.crits) and r.crits or 0,
        kills = is_nonneg_int(r.kills) and r.kills or 0,
        day = type(r.day) == 'string' and r.day or '',
      }
    end
    st.lessons[id] = {
      clears = rec.clears,
      sum_ms = rec.sum_ms,
      sum_keys = rec.sum_keys,
      best_ms = rec.best_ms,
      fewest_keys = rec.fewest_keys,
      rounds = rounds,
    }
  end

  for skill, list in pairs(data.skills) do
    if type(skill) ~= 'string' or type(list) ~= 'table' then return nil, 'corrupt' end
    local copy = {}
    for i = 1, #list do
      if type(list[i]) ~= 'boolean' then return nil, 'corrupt' end
      copy[i] = list[i]
    end
    st.skills[skill] = copy
  end

  for id, b in pairs(data.bosses) do
    if type(id) ~= 'string' or type(b) ~= 'table' then return nil, 'corrupt' end
    if not is_nonneg_int(b.wins) or not is_nonneg_int(b.best_shield) then
      return nil, 'corrupt'
    end
    st.bosses[id] = {
      wins = b.wins,
      best_shield = b.best_shield,
    }
  end

  return st, nil
end

function M.load()
  local p = M.path()
  local stat = uv.fs_stat(p)
  if not stat then
    return M.default_state(), nil
  end
  if stat.type ~= 'file' or stat.size == 0 or stat.size > MAX_FILE_SIZE then
    return M.default_state(), 'corrupt'
  end
  local fd = uv.fs_open(p, 'r', 420)
  if not fd then
    return M.default_state(), 'corrupt'
  end
  local raw = uv.fs_read(fd, stat.size, 0)
  uv.fs_close(fd)
  if type(raw) ~= 'string' or raw == '' then
    return M.default_state(), 'corrupt'
  end
  local ok, data = pcall(vim.json.decode, raw)
  if not ok then
    return M.default_state(), 'corrupt'
  end
  local st, err = validate_and_copy(data)
  if err then
    return M.default_state(), err
  end
  return st, nil
end

local function encode_state(st)
  local lessons = next(st.lessons) and st.lessons or vim.empty_dict()
  local skills = next(st.skills) and st.skills or vim.empty_dict()
  local bosses = next(st.bosses) and st.bosses or vim.empty_dict()
  return vim.json.encode({
    version = 1,
    xp = st.xp,
    streak = st.streak,
    best_streak = st.best_streak,
    last_day = st.last_day,
    onboarded = st.onboarded == true,
    settings = {
      graphics = st.settings.graphics,
      motion = st.settings.motion == true,
    },
    lessons = lessons,
    skills = skills,
    bosses = bosses,
  })
end

local function sleep_ms(ms)
  if uv.sleep then
    uv.sleep(ms)
  else
    vim.wait(ms, function() return false end, ms)
  end
end

local function acquire_lock(lock_dir)
  local deadline = uv.now() + LOCK_WAIT_MS
  while true do
    local ok = uv.fs_mkdir(lock_dir, 448)
    if ok then
      return true
    end
    local stat = uv.fs_stat(lock_dir)
    if stat and stat.mtime and stat.mtime.sec then
      local age = os.time() - stat.mtime.sec
      if age >= LOCK_STALE_SEC then
        pcall(uv.fs_rmdir, lock_dir)
      end
    end
    if uv.now() >= deadline then
      return false
    end
    sleep_ms(5)
  end
end

local function atomic_write(p, payload)
  local fd, tmp = uv.fs_mkstemp(p .. '.XXXXXX')
  if not fd then return false end
  local wok = uv.fs_write(fd, payload, 0)
  local synced = uv.fs_fsync(fd)
  uv.fs_close(fd)
  if wok ~= #payload or not synced then
    pcall(uv.fs_unlink, tmp)
    return false
  end
  local rok = uv.fs_rename(tmp, p)
  if not rok then
    pcall(uv.fs_unlink, tmp)
    return false
  end
  return true
end

function M.update(mutator)
  local p = M.path()
  local dir = fn.fnamemodify(p, ':h')
  if fn.isdirectory(dir) == 0 then
    fn.mkdir(dir, 'p')
  end
  local lock_dir = p .. '.lock'
  if not acquire_lock(lock_dir) then
    local st = M.load()
    return st, false
  end

  local st, err = M.load()
  if err ~= nil then
    pcall(uv.fs_rmdir, lock_dir)
    return st, false
  end

  local ok_mut, mut_err = pcall(mutator, st)
  if not ok_mut then
    pcall(uv.fs_rmdir, lock_dir)
    error(mut_err)
  end

  local ok_enc, payload = pcall(encode_state, st)
  local ok_write = false
  if ok_enc and type(payload) == 'string' then
    ok_write = atomic_write(p, payload)
  end
  pcall(uv.fs_rmdir, lock_dir)
  return st, ok_write
end

local function touch_streak(st, day)
  local d = (type(day) == 'string' and day ~= '') and day or today_str()
  if st.last_day == d then
    if st.streak == 0 then st.streak = 1 end
  elseif st.last_day ~= '' and day_diff(st.last_day, d) == 1 then
    st.streak = st.streak + 1
    st.last_day = d
  elseif st.last_day ~= '' and day_diff(st.last_day, d) < 0 then
    -- Out-of-order past timestamp: preserve current streak
    if st.streak == 0 then st.streak = 1 end
  else
    st.streak = 1
    st.last_day = d
  end
  if st.streak > st.best_streak then
    st.best_streak = st.streak
  end
end

function M.record_round(st, r)
  local id = tostring(r.lesson)
  local ms = math.max(0, math.floor(r.ms or 0))
  local keys = math.max(0, math.floor(r.keys or 0))
  local crits = math.max(0, math.floor(r.crits or 0))
  local kills = math.max(0, math.floor(r.kills or 0))
  local day = (type(r.day) == 'string' and r.day ~= '') and r.day or today_str()

  local xp_gain = 50 + 5 * crits + 5 * kills
  st.xp = st.xp + xp_gain
  st.onboarded = true
  touch_streak(st, day)

  local rec = st.lessons[id]
  if not rec then
    rec = {
      clears = 0,
      sum_ms = 0,
      sum_keys = 0,
      best_ms = nil,
      fewest_keys = nil,
      rounds = {},
    }
    st.lessons[id] = rec
  end

  rec.clears = rec.clears + 1
  rec.sum_ms = rec.sum_ms + ms
  rec.sum_keys = rec.sum_keys + keys
  rec.best_ms = rec.best_ms and math.min(rec.best_ms, ms) or ms
  rec.fewest_keys = rec.fewest_keys and math.min(rec.fewest_keys, keys) or keys
  rec.rounds[#rec.rounds + 1] = {
    ms = ms,
    keys = keys,
    crits = crits,
    kills = kills,
    day = day,
  }
  while #rec.rounds > MAX_ROUNDS do
    table.remove(rec.rounds, 1)
  end

  for _, rep in ipairs(r.reps or {}) do
    if type(rep.skill) == 'string' and rep.skill ~= '' then
      local list = st.skills[rep.skill]
      if not list then
        list = {}
        st.skills[rep.skill] = list
      end
      list[#list + 1] = rep.ok == true
      while #list > MAX_SKILL_SAMPLES do
        table.remove(list, 1)
      end
    end
  end

  return xp_gain
end

function M.record_boss(st, r)
  local id = tostring(r.boss or 'boss1')
  local won = r.won == true
  local shield = math.max(0, math.floor(r.shield or 0))
  local day = (type(r.day) == 'string' and r.day ~= '') and r.day or today_str()

  local b = st.bosses[id]
  if not b then
    b = { wins = 0, best_shield = 0 }
    st.bosses[id] = b
  end

  if not won then
    return 0
  end

  local xp_gain = (b.wins == 0) and 200 or 50
  b.wins = b.wins + 1
  if shield > b.best_shield then
    b.best_shield = shield
  end
  st.xp = st.xp + xp_gain
  st.onboarded = true
  touch_streak(st, day)
  return xp_gain
end

function M.unlocked(st, lesson_id)
  if lesson_id == '1.1' then return true end
  if lesson_id == 'boss1' then
    for _, id in ipairs(M.LESSON_ORDER) do
      local rec = st.lessons[id]
      if not rec or rec.clears < 1 then return false end
    end
    return true
  end
  for i = 2, #M.LESSON_ORDER do
    if M.LESSON_ORDER[i] == lesson_id then
      local prev = st.lessons[M.LESSON_ORDER[i - 1]]
      return prev ~= nil and prev.clears >= 1
    end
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
  local ms = 0
  for _, rec in pairs(st.lessons or {}) do
    ms = ms + (rec.sum_ms or 0)
  end
  return ms / 1000
end

return M
