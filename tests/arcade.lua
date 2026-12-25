-- Run via make test-arcade with an isolated user data directory.
assert(vim.env.NQ_TEST_HOME and vim.env.NQ_TEST_HOME == vim.env.XDG_DATA_HOME,
  'Run via make test-arcade with isolated NQ_TEST_HOME == XDG_DATA_HOME')
vim.opt.runtimepath:prepend(vim.fn.getcwd())
vim.cmd('runtime plugin/neoquest.lua')

local fn = vim.fn
local uv = vim.uv or vim.loop

local function read_bytes(p)
  local fd = uv.fs_open(p, 'r', 420)
  if not fd then return nil end
  local st = uv.fs_fstat(fd)
  local data = st.size > 0 and uv.fs_read(fd, st.size, 0) or ''
  uv.fs_close(fd)
  return data
end

local function write_bytes(p, data)
  local dir = fn.fnamemodify(p, ':h')
  if fn.isdirectory(dir) == 0 then fn.mkdir(dir, 'p') end
  local fd = assert(uv.fs_open(p, 'w', 420))
  if #data > 0 then assert(uv.fs_write(fd, data, 0) == #data) end
  uv.fs_close(fd)
end

local function reset_save(store)
  local p = store.path()
  pcall(uv.fs_unlink, p)
  pcall(uv.fs_rmdir, p .. '.lock')
end

-- =========================================================================
-- Task 2: Store tests
-- =========================================================================
do
  local store = require('neoquest.arcade.store')
  reset_save(store)

  -- Fresh load
  local st, err = store.load()
  assert(err == nil, 'expected nil err on fresh load, got: ' .. tostring(err))
  assert(st.version == 1 and st.xp == 0 and st.streak == 0 and st.onboarded == false)
  assert(store.level(0) == 1)
  assert(store.level(49) == 1)
  assert(store.level(50) == 2)
  assert(store.level(200) == 3)

  -- Unlock checks on fresh state
  assert(store.unlocked(st, '1.1') == true)
  assert(store.unlocked(st, '1.2') == false)
  assert(store.unlocked(st, 'boss1') == false)

  -- Round with 4 crits and 3 kills gives 50 + 20 + 15 = 85 XP
  store.record_round(st, {
    lesson = '1.1',
    ms = 12000,
    keys = 18,
    crits = 4,
    kills = 3,
    reps = {
      { skill = 'j', ok = true },
      { skill = 'j', ok = true },
      { skill = 'j', ok = true },
      { skill = 'j', ok = true },
    },
    day = '2026-01-31',
  })
  assert(st.xp == 85, 'expected 85 XP, got ' .. tostring(st.xp))
  assert(st.streak == 1, 'expected streak 1, got ' .. tostring(st.streak))
  assert(st.best_streak == 1)
  assert(store.unlocked(st, '1.2') == true, '1.2 should unlock after 1.1 clear')
  assert(store.unlocked(st, '1.3') == false, '1.3 should still be locked')
  assert(store.unlocked(st, 'boss1') == false)

  -- weak_spot ignores a skill with only 4 samples
  local ws, wp = store.weak_spot(st)
  assert(ws == nil and wp == nil, 'weak_spot should ignore < 5 samples')

  -- Same-day round keeps streak at 1
  store.record_round(st, {
    lesson = '1.1',
    ms = 11000,
    keys = 15,
    crits = 0,
    kills = 0,
    reps = { { skill = 'j', ok = true } },
    day = '2026-01-31',
  })
  assert(st.streak == 1, 'same-day round must keep streak at 1')
  -- 5 samples of 'j', all 100% -> weak_spot still nil
  ws, wp = store.weak_spot(st)
  assert(ws == nil and wp == nil, 'weak_spot should return nil when all skills 100%')

  -- Next local day across month boundary -> streak 2
  store.record_round(st, {
    lesson = '1.2',
    ms = 15000,
    keys = 20,
    crits = 0,
    kills = 0,
    reps = {
      { skill = 'h', ok = true },
      { skill = 'h', ok = false },
      { skill = 'h', ok = true },
      { skill = 'h', ok = false },
      { skill = 'h', ok = true },
    },
    day = '2026-02-01',
  })
  assert(st.streak == 2, 'month boundary next day must give streak 2, got ' .. tostring(st.streak))
  assert(st.best_streak == 2)
  ws, wp = store.weak_spot(st)
  assert(ws == 'h' and wp == 60, 'expected weak_spot h 60, got ' .. tostring(ws) .. ' ' .. tostring(wp))

  -- Gap resets streak to 1, best_streak remains 2
  store.record_round(st, {
    lesson = '1.3',
    ms = 20000,
    keys = 30,
    crits = 0,
    kills = 0,
    reps = {},
    day = '2026-02-05',
  })
  assert(st.streak == 1, 'gap must reset streak to 1, got ' .. tostring(st.streak))
  assert(st.best_streak == 2)

  -- Unlock boss requires all 5 lessons cleared
  store.record_round(st, { lesson = '1.4', ms = 10000, keys = 20, crits = 0, kills = 0, reps = {}, day = '2026-02-05' })
  assert(store.unlocked(st, 'boss1') == false)
  store.record_round(st, { lesson = '1.5', ms = 10000, keys = 20, crits = 0, kills = 0, reps = {}, day = '2026-02-05' })
  assert(store.unlocked(st, 'boss1') == true)

  -- Boss XP: loss = 0, first win = 200, second win = 50
  local xp_before = st.xp
  store.record_boss(st, { boss = 'boss1', won = false, shield = 0, day = '2026-02-05' })
  assert(st.xp == xp_before, 'boss loss should give 0 XP')
  store.record_boss(st, { boss = 'boss1', won = true, shield = 2, day = '2026-02-05' })
  assert(st.xp == xp_before + 200, 'first boss win should give 200 XP')
  assert(st.bosses.boss1.wins == 1 and st.bosses.boss1.best_shield == 2)
  store.record_boss(st, { boss = 'boss1', won = true, shield = 3, day = '2026-02-05' })
  assert(st.xp == xp_before + 250, 'second boss win should give 50 XP')
  assert(st.bosses.boss1.wins == 2 and st.bosses.boss1.best_shield == 3)

  -- 60 rounds keep 50 in rounds while clears, sum_ms and sum_keys cover all 60
  local st60 = store.default_state()
  local expected_ms, expected_keys = 0, 0
  for i = 1, 60 do
    local ms = 1000 + i * 10
    local keys = 10 + i
    expected_ms = expected_ms + ms
    expected_keys = expected_keys + keys
    store.record_round(st60, {
      lesson = '1.1',
      ms = ms,
      keys = keys,
      crits = 0,
      kills = 0,
      reps = {},
      day = '2026-02-01',
    })
  end
  local l1 = st60.lessons['1.1']
  assert(#l1.rounds == 50, 'expected 50 kept rounds, got ' .. tostring(#l1.rounds))
  assert(l1.clears == 60, 'expected clears=60, got ' .. tostring(l1.clears))
  assert(l1.sum_ms == expected_ms, 'sum_ms mismatch')
  assert(l1.sum_keys == expected_keys, 'sum_keys mismatch')
  assert(l1.best_ms == 1010, 'best_ms mismatch')
  assert(l1.fewest_keys == 11, 'fewest_keys mismatch')

  -- Corrupt and newer files must remain byte-for-byte unchanged
  local bad_cases = {
    { label = 'truncated JSON', raw = '{"version":1,"xp":', err = 'corrupt' },
    { label = 'empty file', raw = '', err = 'corrupt' },
    { label = 'wrong field types', raw = '{"version":1,"xp":"lots","streak":0,"best_streak":0,"last_day":"","onboarded":false,"settings":{"graphics":"auto","motion":true},"lessons":{},"skills":{},"bosses":{}}', err = 'corrupt' },
    { label = 'newer version', raw = '{"version":2,"xp":100}', err = 'newer' },
  }
  for _, tc in ipairs(bad_cases) do
    reset_save(store)
    write_bytes(store.path(), tc.raw)
    local loaded, lerr = store.load()
    assert(lerr == tc.err, tc.label .. ': expected err=' .. tc.err .. ', got ' .. tostring(lerr))
    assert(loaded.version == 1 and loaded.xp == 0, tc.label .. ': state should still be usable')
    local _, ok = store.update(function(s)
      store.record_round(s, { lesson = '1.1', ms = 5000, keys = 10, crits = 0, kills = 0, reps = {}, day = '2026-02-01' })
    end)
    assert(ok == false, tc.label .. ': update must return ok=false')
    assert(read_bytes(store.path()) == tc.raw, tc.label .. ': file was modified!')
  end

  -- Two separate nvim processes recording at once keep both rounds
  reset_save(store)
  local worker_lua = [[
    vim.opt.runtimepath:prepend(vim.fn.getcwd())
    local store = require('neoquest.arcade.store')
    local id = vim.env.WORKER_ID
    for i = 1, 5 do
      local _, ok = store.update(function(s)
        store.record_round(s, {
          lesson = id,
          ms = 1000 + i,
          keys = 10 + i,
          crits = 1,
          kills = 1,
          reps = { { skill = 'j', ok = true } },
          day = '2026-02-10',
        })
      end)
      assert(ok, 'concurrent update failed for ' .. id)
    end
  ]]
  local script_path = vim.env.NQ_TEST_HOME .. '/worker.lua'
  write_bytes(script_path, worker_lua)

  local done_count = 0
  local exit_codes = {}
  local function spawn_worker(wid)
    return fn.jobstart({ 'nvim', '--headless', '-u', 'NONE', '-i', 'NONE', '-n', '-l', script_path }, {
      env = {
        NQ_TEST_HOME = vim.env.NQ_TEST_HOME,
        XDG_DATA_HOME = vim.env.XDG_DATA_HOME,
        WORKER_ID = wid,
      },
      on_exit = function(_, code)
        exit_codes[wid] = code
        done_count = done_count + 1
      end,
    })
  end
  spawn_worker('1.1')
  spawn_worker('1.2')
  local waited = vim.wait(10000, function() return done_count == 2 end, 20)
  assert(waited, 'concurrent nvim workers timed out')
  assert(exit_codes['1.1'] == 0 and exit_codes['1.2'] == 0,
    'worker exit codes: ' .. vim.inspect(exit_codes))

  local final_st, final_err = store.load()
  assert(final_err == nil, 'corrupt save after concurrent writes')
  assert(final_st.lessons['1.1'] and final_st.lessons['1.1'].clears == 5,
    'expected 5 clears for 1.1, got ' .. tostring(final_st.lessons['1.1'] and final_st.lessons['1.1'].clears))
  assert(final_st.lessons['1.2'] and final_st.lessons['1.2'].clears == 5,
    'expected 5 clears for 1.2, got ' .. tostring(final_st.lessons['1.2'] and final_st.lessons['1.2'].clears))
  assert(final_st.xp == 10 * 60, 'expected 600 XP across 10 rounds, got ' .. tostring(final_st.xp))

  reset_save(store)
  print('PASS Task 2: store (XP, streak, locks, 60-round cap, weak_spot, corrupt/newer, concurrent writes)')
end
