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
  store.clear_pending()
  local p = store.path()
  pcall(uv.fs_unlink, p)
  local ldir = p .. '.lock'
  local sc = uv.fs_scandir(ldir)
  if sc then
    while true do
      local name = uv.fs_scandir_next(sc)
      if not name then break end
      pcall(uv.fs_unlink, ldir .. '/' .. name)
    end
  end
  pcall(uv.fs_rmdir, ldir)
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
    return fn.jobstart({ vim.v.progpath, '--headless', '-u', 'NONE', '-i', 'NONE', '-n', '-l', script_path }, {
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

  -- =========================================================================
  -- Regression tests for QA Findings 4, 5, 6 (store safety, timeouts, locking)
  -- =========================================================================
  do
    -- Finding 5: nested invalid fields (crits="bad", kills="bad", day=123, etc.) -> corrupt & untouched
    reset_save(store)
    local _, ok_seed = store.update(function(s)
      store.record_round(s, {
        lesson = '1.1', ms = 10000, keys = 25, crits = 10, kills = 5,
        reps = { { skill = 'j', ok = true } }, day = '2026-02-10',
      })
    end)
    assert(ok_seed, 'F5 seed write failed')
    local valid_raw = read_bytes(store.path())
    local nested_bad = {
      { label = 'nested string crits', raw = valid_raw:gsub('"crits":10', '"crits":"bad"') },
      { label = 'nested string kills', raw = valid_raw:gsub('"kills":5', '"kills":"bad"') },
      { label = 'nested numeric day', raw = valid_raw:gsub('"day":"2026%-02%-10"', '"day":12345') },
      { label = 'nested non-bool skill', raw = valid_raw:gsub('%[true%]', '["yes"]') },
    }
    for _, tc in ipairs(nested_bad) do
      assert(tc.raw ~= valid_raw, 'F5 mutation did not apply for ' .. tc.label)
      write_bytes(store.path(), tc.raw)
      local _, lerr = store.load()
      assert(lerr == 'corrupt', 'F5 ' .. tc.label .. ': expected corrupt, got ' .. tostring(lerr))
      local _, uok = store.update(function(s)
        store.record_round(s, { lesson = '1.1', ms = 5000, keys = 20, crits = 1, kills = 1, reps = {}, day = '2026-02-10' })
      end)
      assert(uok == false, 'F5 ' .. tc.label .. ': update must return false')
      assert(read_bytes(store.path()) == tc.raw, 'F5 ' .. tc.label .. ': bytes were modified!')
    end
    reset_save(store)

    -- Finding 4: read-only save dir fails immediately (< 1s) without hanging
    local save_dir = fn.fnamemodify(store.path(), ':h')
    if fn.isdirectory(save_dir) == 0 then fn.mkdir(save_dir, 'p') end
    assert(uv.fs_chmod(save_dir, tonumber('555', 8)), 'chmod 555 failed')
    local t0 = uv.hrtime()
    local _, ro_ok, ro_err = store.update(function(s)
      s.settings.motion = false
    end)
    local elapsed_ms = (uv.hrtime() - t0) / 1e6
    uv.fs_chmod(save_dir, tonumber('755', 8))
    assert(ro_ok == false, 'F4: read-only dir must return ok=false')
    assert(elapsed_ms < 500, string.format('F4: permission failure took %.1f ms (expected immediate < 500ms)', elapsed_ms))
    assert(ro_err ~= nil, 'F4: expected error reason on permission failure')

    -- Finding 6: live lock owner is NEVER evicted; dead owner is immediately reclaimed
    reset_save(store)
    local holder_lua = [[
      vim.opt.runtimepath:prepend(vim.fn.getcwd())
      local store = require('neoquest.arcade.store')
      local uv = vim.uv or vim.loop
      local _, ok = store.update(function(s)
        uv.sleep(1500)
        store.record_round(s, {
          lesson = '1.1', ms = 9000, keys = 25, crits = 5, kills = 2,
          reps = {}, day = '2026-02-11',
        })
      end)
      assert(ok, 'holder update failed')
    ]]
    local holder_path = vim.env.NQ_TEST_HOME .. '/holder.lua'
    write_bytes(holder_path, holder_lua)
    local holder_done, holder_rc = false, -1
    fn.jobstart({ vim.v.progpath, '--headless', '-u', 'NONE', '-i', 'NONE', '-n', '-l', holder_path }, {
      env = { NQ_TEST_HOME = vim.env.NQ_TEST_HOME, XDG_DATA_HOME = vim.env.XDG_DATA_HOME },
      on_exit = function(_, rc) holder_done, holder_rc = true, rc end,
    })
    -- Wait for holder to acquire the lock directory
    local lock_seen = vim.wait(2000, function() return uv.fs_stat(store.path() .. '.lock') ~= nil end, 10)
    assert(lock_seen, 'F6: holder did not create lock')

    -- Contender arrives while holder (alive PID) is sleeping inside lock:
    -- Must NOT evict holder, and must give up within <= 1.2s returning ok=false
    local ct0 = uv.hrtime()
    local _, cont_ok = store.update(function(s)
      store.record_round(s, {
        lesson = '1.2', ms = 8000, keys = 20, crits = 0, kills = 0,
        reps = {}, day = '2026-02-11',
      })
    end)
    local cont_ms = (uv.hrtime() - ct0) / 1e6
    assert(cont_ok == false, 'F6: contender must NOT evict live lock owner')
    assert(cont_ms <= 1200, string.format('F4/F6: contender waited %.1f ms (> 1.2s bound)', cont_ms))

    assert(vim.wait(4000, function() return holder_done end, 20), 'F6: holder did not finish')
    assert(holder_rc == 0, 'F6: holder exited ' .. tostring(holder_rc))
    local after_holder = store.load()
    assert(after_holder.lessons['1.1'] and after_holder.lessons['1.1'].clears == 1,
      'F6: holder write must survive intact')
    assert(after_holder.lessons['1.2'] == nil, 'F6: timed-out contender must not have written')

    -- Dead PID lock is reclaimed promptly
    local lock_dir = store.path() .. '.lock'
    assert(uv.fs_mkdir(lock_dir, 448))
    write_bytes(lock_dir .. '/owner', '999999:dead-token')
    local dt0 = uv.hrtime()
    local _, dead_ok = store.update(function(s)
      store.record_round(s, {
        lesson = '1.2', ms = 8000, keys = 20, crits = 1, kills = 1,
        reps = {}, day = '2026-02-11',
      })
    end)
    local dead_ms = (uv.hrtime() - dt0) / 1e6
    assert(dead_ok == true, 'F6: dead PID lock must be reclaimed')
    assert(dead_ms < 500, string.format('F6: dead lock recovery took %.1f ms', dead_ms))

    reset_save(store)
    print('PASS F4-F6: read-only fast fail, strict nested validation, live-owner PID locking')

    -- =======================================================================
    -- Item 5: Crash before owner rename, PID reuse via start_time, pending-save retry
    -- =======================================================================
    do
      -- 5a: Crash right before renaming .owner.<pid>.<seq> -> owner (non-empty lock_dir)
      reset_save(store)
      local ldir = store.path() .. '.lock'
      assert(uv.fs_mkdir(ldir, 448))
      write_bytes(ldir .. '/.owner.999999.1', '999999|Mon Jan  1 00:00:00 1990|crashed')
      local t0 = uv.hrtime()
      local _, ok5a = store.update(function(s)
        store.record_round(s, { lesson = '1.1', ms = 5000, keys = 25, crits = 5, kills = 2, reps = {}, day = '2026-02-12' })
      end)
      local ms5a = (uv.hrtime() - t0) / 1e6
      assert(ok5a == true, 'Item 5a: failed to recover lock with unrenamed .owner.<dead_pid>')
      assert(ms5a < 500, string.format('Item 5a: recovery too slow (%.1f ms)', ms5a))

      -- 5b: PID reuse — live PID in owner file with mismatched or missing start_time
      for _, fake_owner in ipairs({
        tostring(uv.os_getpid()) .. '|Mon Jan  1 00:00:00 1990|reused',
        tostring(uv.os_getpid()) .. ':1234:1',
      }) do
        assert(uv.fs_mkdir(ldir, 448))
        write_bytes(ldir .. '/owner', fake_owner)
        local t1 = uv.hrtime()
        local _, ok5b = store.update(function(s)
          store.record_round(s, { lesson = '1.2', ms = 6000, keys = 22, crits = 3, kills = 1, reps = {}, day = '2026-02-12' })
        end)
        local ms5b = (uv.hrtime() - t1) / 1e6
        assert(ok5b == true, 'Item 5b: failed to reclaim reused-PID lock: ' .. fake_owner)
        assert(ms5b < 500, string.format('Item 5b: reused-PID recovery too slow (%.1f ms)', ms5b))
      end

      -- 5c: Pending-save queue keeps overlapping rounds when locked and flushes both once free
      reset_save(store)
      local h2_done, h2_rc = false, -1
      fn.jobstart({ vim.v.progpath, '--headless', '-u', 'NONE', '-i', 'NONE', '-n', '-l', holder_path }, {
        env = { NQ_TEST_HOME = vim.env.NQ_TEST_HOME, XDG_DATA_HOME = vim.env.XDG_DATA_HOME },
        on_exit = function(_, rc) h2_done, h2_rc = true, rc end,
      })
      assert(vim.wait(2000, function() return uv.fs_stat(ldir) ~= nil end, 10), 'Item 5c: holder did not lock')

      -- Contender uses store.save_round while holder sleeps -> returns locked, queues in memory
      local _, ok_q, err_q = store.save_round({
        lesson = '1.2', ms = 7000, keys = 22, crits = 4, kills = 2, reps = {}, day = '2026-02-12',
      })
      assert(ok_q == false and err_q == 'locked', 'Item 5c: expected locked, got ' .. tostring(ok_q) .. '/' .. tostring(err_q))
      assert(store.pending_count() == 1, 'Item 5c: round should be queued in memory')

      assert(vim.wait(4000, function() return h2_done end, 20) and h2_rc == 0, 'Item 5c: holder failed')
      local _, ok_fl = store.flush_pending()
      assert(ok_fl == true and store.pending_count() == 0, 'Item 5c: flush_pending should persist queued round')
      local both = store.load()
      assert(both.lessons['1.1'] and both.lessons['1.1'].clears == 1, 'Item 5c: holder 1.1 round lost')
      assert(both.lessons['1.2'] and both.lessons['1.2'].clears == 1, 'Item 5c: queued 1.2 round lost')

      reset_save(store)
      print('PASS Item 5: pre-rename crash recovery, PID-reuse start_time check, pending-save queue')
    end
  end
end

-- =========================================================================
-- Task 3: Battle rules and Chapter 1 drills tests
-- =========================================================================
do
  local api = vim.api
  local battle = require('neoquest.arcade.battle')
  local drills = require('neoquest.arcade.drills')

  -- Helper: parse key sequence string like "jjll" or "iok<Esc>" into key tokens
  local function split_keys(seq)
    local out, i = {}, 1
    while i <= #seq do
      if seq:sub(i, i) == '<' then
        local close = seq:find('>', i, true)
        assert(close, 'unclosed key token in ' .. seq)
        out[#out + 1] = seq:sub(i, close)
        i = close + 1
      else
        out[#out + 1] = seq:sub(i, i)
        i = i + 1
      end
    end
    return out
  end

  local function find_effect(effects, typ)
    for _, e in ipairs(effects) do
      if e.type == typ then return e end
    end
    return nil
  end

  -- 1) Ten crits in a row: damages 15,15,20,20,20,25,25,25,25,25; 30 HP no overkill -> 5 kills
  do
    local b = battle.new('lesson')
    local expected_dmg = { 15, 15, 20, 20, 20, 25, 25, 25, 25, 25 }
    local kills = 0
    for i = 1, 10 do
      battle.start_rep(b, 3)
      local fx = battle.apply(b, { type = 'solve', keys = 3 })
      local crit = find_effect(fx, 'crit')
      assert(crit and crit.value == expected_dmg[i],
        string.format('rep %d: expected crit %d, got %s', i, expected_dmg[i], vim.inspect(fx)))
      if find_effect(fx, 'kill') then kills = kills + 1 end
      if i == 10 then
        assert(find_effect(fx, 'win'), 'expected win on rep 10')
      end
    end
    assert(kills == 5 and b.kills == 5, 'expected 5 kills, got ' .. tostring(kills))
  end

  -- 2) Miss resets combo and costs 1 shield; 3rd miss in lesson emits refill and never lose
  do
    local b = battle.new('lesson')
    battle.start_rep(b, 2)
    battle.apply(b, { type = 'solve', keys = 2 })
    battle.apply(b, { type = 'solve', keys = 2 })
    assert(b.combo == 2)

    -- 2 * par + 6 = 10 -> 11th key triggers miss
    for miss_n = 1, 3 do
      battle.start_rep(b, 2)
      local fx
      for k = 1, 11 do
        fx = battle.apply(b, { type = 'key' })
        if k < 11 then
          assert(#fx == 0, 'unexpected effect before 2*par+7 at key ' .. k)
        end
      end
      assert(find_effect(fx, 'miss'), 'expected miss on key 11')
      assert(find_effect(fx, 'shield'), 'expected shield on miss')
      assert(b.combo == 0, 'miss must reset combo')
      assert(not find_effect(fx, 'lose'), 'lesson must never emit lose')
      if miss_n == 3 then
        assert(find_effect(fx, 'refill'), '3rd miss in lesson must emit refill')
        assert(b.shield == 3, 'shield must refill to 3')
      end
    end
  end

  -- 3) Boss at 135 HP hit for 25 stops at 130 and emits phase; heals 1 shield capped at 3
  do
    local b = battle.new('boss', { 130, 65 })
    b.enemy_hp = 135
    b.combo = 5 -- next solve makes combo=6 -> crit=15+10=25
    b.shield = 2
    battle.start_rep(b, 3)
    local fx = battle.apply(b, { type = 'solve', keys = 3 })
    assert(b.enemy_hp == 130, 'boss HP must stop at 130, got ' .. tostring(b.enemy_hp))
    local ph = find_effect(fx, 'phase')
    assert(ph and ph.value == 2, 'expected phase 2 effect')
    assert(b.shield == 3, 'phase change must heal 1 shield to 3')

    -- Cap at 3 when already at 3
    b.enemy_hp = 70
    b.shield = 3
    battle.start_rep(b, 3)
    local fx2 = battle.apply(b, { type = 'solve', keys = 3 })
    assert(b.enemy_hp == 65, 'boss HP must stop at 65')
    assert(find_effect(fx2, 'phase'), 'expected phase 3 effect')
    assert(b.shield == 3, 'shield must stay capped at 3')
  end

  -- 4) Boss charge emits shield at exactly par + 8 unsolved keys, then restarts; 0 shield emits lose
  do
    local b = battle.new('boss', { 130, 65 })
    battle.start_rep(b, 3) -- charge fires at 11
    for cycle = 1, 3 do
      local fx
      for k = 1, 11 do
        fx = battle.apply(b, { type = 'key' })
        if k < 11 then
          assert(#fx == 0, 'boss charge fired early at key ' .. k)
        end
      end
      assert(find_effect(fx, 'shield'), 'boss charge must emit shield at par + 8')
      if cycle < 3 then
        assert(not find_effect(fx, 'lose'), 'boss should not lose before 0 shield')
      else
        assert(find_effect(fx, 'lose'), 'boss must emit lose at 0 shield')
      end
    end
  end

  -- Helper: run keys in a real scratch Neovim buffer and check goal
  local scratch_buf = api.nvim_create_buf(false, true)
  local scratch_win = api.nvim_get_current_win()
  api.nvim_win_set_buf(scratch_win, scratch_buf)

  local function is_goal_met(rep, buf, win)
    local mode = api.nvim_get_mode().mode
    if mode ~= (rep.mode or 'n') then return false end
    if rep.goal.cursor then
      local cur = api.nvim_win_get_cursor(win)
      if cur[1] ~= rep.goal.cursor[1] or cur[2] ~= rep.goal.cursor[2] then
        return false
      end
    end
    if rep.goal.lines then
      local cur_lines = api.nvim_buf_get_lines(buf, 0, -1, false)
      if #cur_lines ~= #rep.goal.lines then return false end
      for i = 1, #cur_lines do
        if cur_lines[i] ~= rep.goal.lines[i] then return false end
      end
    end
    return true
  end

  local function run_solution_in_nvim(rep)
    api.nvim_buf_set_lines(scratch_buf, 0, -1, false, rep.lines)
    api.nvim_win_set_cursor(scratch_win, rep.cursor)
    -- Ensure Normal mode
    api.nvim_feedkeys(api.nvim_replace_termcodes('<Esc>', true, false, true), 'nx', false)
    assert(not is_goal_met(rep, scratch_buf, scratch_win),
      'start state already satisfies goal! ' .. vim.inspect(rep))

    local tokens = split_keys(rep.solution)
    assert(#tokens == rep.par,
      string.format('solution %q has %d keys != par %d', rep.solution, #tokens, rep.par))

    local raw = api.nvim_replace_termcodes(rep.solution, true, false, true)
    api.nvim_feedkeys(raw, 'nx', false)
    assert(is_goal_met(rep, scratch_buf, scratch_win),
      string.format('solution %q did not reach goal! cur=%s lines=%s expected=%s',
        rep.solution,
        vim.inspect(api.nvim_win_get_cursor(scratch_win)),
        vim.inspect(api.nvim_buf_get_lines(scratch_buf, 0, -1, false)),
        vim.inspect(rep.goal)))
  end

  -- Helper: BFS over real Neovim Normal-mode motions up to max_depth
  local function bfs_shortest_motion(rep, allowed_keys, max_depth)
    if max_depth <= 0 then return nil end
    api.nvim_buf_set_lines(scratch_buf, 0, -1, false, rep.lines)
    local target_r, target_c = rep.goal.cursor[1], rep.goal.cursor[2]
    local start_key = rep.cursor[1] .. ':' .. rep.cursor[2]
    local visited = { [start_key] = true }
    local queue = { { r = rep.cursor[1], c = rep.cursor[2], d = 0, path = '' } }
    local head = 1

    while head <= #queue do
      local node = queue[head]
      head = head + 1
      if node.d < max_depth then
        for _, k in ipairs(allowed_keys) do
          api.nvim_win_set_cursor(scratch_win, { node.r, node.c })
          api.nvim_feedkeys(k, 'nx', false)
          local nxt = api.nvim_win_get_cursor(scratch_win)
          if nxt[1] == target_r and nxt[2] == target_c then
            return node.path .. k
          end
          local nk = nxt[1] .. ':' .. nxt[2]
          if not visited[nk] then
            visited[nk] = true
            queue[#queue + 1] = { r = nxt[1], c = nxt[2], d = node.d + 1, path = node.path .. k }
          end
        end
      end
    end
    return nil
  end

  -- 5) Lesson 1.1 reps 1-3 only need 'j'; rep 1 has par 1
  for seed = 1, 20 do
    local r1 = drills.rep('1.1', 1, seed)
    assert(r1.par == 1 and r1.solution == 'j', '1.1 rep 1 must have par=1 and solution=j')
    for n = 1, 3 do
      local rn = drills.rep('1.1', n, seed)
      assert(rn.solution:match('^j+$'), '1.1 reps 1-3 must only need j, got ' .. rn.solution)
    end
  end

  -- 6) Lesson metadata: 5 lessons, goal_seconds > 0, goal_keys == sum of 10 pars
  assert(#drills.lessons == 5, 'expected 5 lessons')
  for _, lesson in ipairs(drills.lessons) do
    assert(lesson.goal_seconds and lesson.goal_seconds > 0, lesson.id .. ' missing goal_seconds')
    local sum_par = 0
    for n = 1, 10 do
      sum_par = sum_par + drills.rep(lesson.id, n, 1).par
    end
    assert(lesson.goal_keys == sum_par,
      string.format('%s goal_keys=%s != sum_par=%d', lesson.id, tostring(lesson.goal_keys), sum_par))
  end

  -- 7) Item 9: Full 200 seeds x ALL 10 reps of every lesson and boss phase (16,000 cases!)
  --    Split across 4 parallel child nvim workers so full coverage stays fast with zero sampling.
  do
    local drill_worker_lua = [[
      local api = vim.api
      vim.opt.runtimepath:prepend(vim.fn.getcwd())
      local drills = require('neoquest.arcade.drills')

      local s_start = tonumber(vim.env.SEED_START)
      local s_end = tonumber(vim.env.SEED_END)
      local scratch_buf = api.nvim_create_buf(false, true)
      local scratch_win = api.nvim_get_current_win()
      api.nvim_win_set_buf(scratch_win, scratch_buf)

      local function split_keys(seq)
        local out, i = {}, 1
        while i <= #seq do
          if seq:sub(i, i) == '<' then
            local close = seq:find('>', i, true)
            assert(close, 'unclosed key token in ' .. seq)
            out[#out + 1] = seq:sub(i, close)
            i = close + 1
          else
            out[#out + 1] = seq:sub(i, i)
            i = i + 1
          end
        end
        return out
      end

      local function is_goal_met(rep)
        if api.nvim_get_mode().mode ~= (rep.mode or 'n') then return false end
        if rep.goal.cursor then
          local cur = api.nvim_win_get_cursor(scratch_win)
          if cur[1] ~= rep.goal.cursor[1] or cur[2] ~= rep.goal.cursor[2] then return false end
        end
        if rep.goal.lines then
          local cl = api.nvim_buf_get_lines(scratch_buf, 0, -1, false)
          if #cl ~= #rep.goal.lines then return false end
          for i = 1, #cl do
            if cl[i] ~= rep.goal.lines[i] then return false end
          end
        end
        return true
      end

      local function bfs_shortest(rep, allowed_keys, max_depth)
        if max_depth <= 0 then return nil end
        api.nvim_buf_set_lines(scratch_buf, 0, -1, false, rep.lines)
        local tr, tc = rep.goal.cursor[1], rep.goal.cursor[2]
        local sk = rep.cursor[1] .. ':' .. rep.cursor[2]
        local visited = { [sk] = true }
        local queue = { { r = rep.cursor[1], c = rep.cursor[2], d = 0, path = '' } }
        local head = 1
        while head <= #queue do
          local node = queue[head]
          head = head + 1
          if node.d < max_depth then
            for _, k in ipairs(allowed_keys) do
              api.nvim_win_set_cursor(scratch_win, { node.r, node.c })
              api.nvim_feedkeys(k, 'nx', false)
              local nxt = api.nvim_win_get_cursor(scratch_win)
              if nxt[1] == tr and nxt[2] == tc then return node.path .. k end
              local nk = nxt[1] .. ':' .. nxt[2]
              if not visited[nk] then
                visited[nk] = true
                queue[#queue + 1] = { r = nxt[1], c = nxt[2], d = node.d + 1, path = node.path .. k }
              end
            end
          end
        end
        return nil
      end

      local taught = {
        ['1.1'] = { 'j', 'k' },
        ['1.2'] = { 'j', 'k', 'h', 'l' },
        ['1.4'] = { 'j', 'k', 'h', 'l', 'w', 'b' },
        ['1.5'] = { 'j', 'k', 'h', 'l', 'w', 'b', 'e', 'W', 'B', 'E' },
        ['boss1.1'] = { 'j', 'k', 'h', 'l', 'w', 'b', 'e', 'W', 'B', 'E' },
        ['boss1.2'] = { 'j', 'k', 'h', 'l', 'w', 'b', 'e', 'W', 'B', 'E' },
      }
      local sources = { '1.1', '1.2', '1.3', '1.4', '1.5', 'boss1.1', 'boss1.2', 'boss1.3' }
      local esc = api.nvim_replace_termcodes('<Esc>', true, false, true)

      for _, src in ipairs(sources) do
        for seed = s_start, s_end do
          for n = 1, 10 do
            local rep = drills.rep(src, n, seed)
            assert(rep.coach and #rep.coach > 0 and #rep.coach <= 70,
              string.format('%s n=%d seed=%d coach invalid/too long (%d): %s', src, n, seed, #(rep.coach or ''), tostring(rep.coach)))
            assert(rep.skill and #rep.skill > 0, src .. ' missing skill')
            api.nvim_buf_set_lines(scratch_buf, 0, -1, false, rep.lines)
            api.nvim_win_set_cursor(scratch_win, rep.cursor)
            api.nvim_feedkeys(esc, 'nx', false)
            assert(not is_goal_met(rep), string.format('%s n=%d seed=%d start already meets goal', src, n, seed))
            assert(#split_keys(rep.solution) == rep.par,
              string.format('%s n=%d seed=%d sol %q != par %d', src, n, seed, rep.solution, rep.par))
            api.nvim_feedkeys(api.nvim_replace_termcodes(rep.solution, true, false, true), 'nx', false)
            assert(is_goal_met(rep), string.format('%s n=%d seed=%d sol %q missed goal', src, n, seed, rep.solution))

            if taught[src] and rep.goal.cursor then
              local shorter = bfs_shortest(rep, taught[src], rep.par - 1)
              assert(shorter == nil,
                string.format('%s n=%d seed=%d shorter %q < par %d', src, n, seed, tostring(shorter), rep.par))
            end
            if src == 'boss1.1' then
              assert(rep.solution:match('^[hjkl]+$'))
              local alt1 = bfs_shortest(rep, { 'w', 'b', 'e', 'W', 'B', 'E' }, rep.par)
              assert(alt1 == nil, string.format('boss1.1 n=%d seed=%d solved without hjkl: %s', n, seed, tostring(alt1)))
            elseif src == 'boss1.2' then
              assert(rep.solution:match('^[wbe]+$'))
              local alt2 = bfs_shortest(rep, { 'h', 'j', 'k', 'l', 'W', 'B', 'E' }, rep.par)
              assert(alt2 == nil, string.format('boss1.2 n=%d seed=%d solved without w/b/e: %s', n, seed, tostring(alt2)))
            elseif src == 'boss1.3' then
              assert(rep.goal.lines ~= nil and rep.solution:find('i', 1, true) and rep.solution:find('<Esc>', 1, true))
            end
          end
        end
      end
    ]]

    local dw_path = vim.env.NQ_TEST_HOME .. '/drill_worker.lua'
    write_bytes(dw_path, drill_worker_lua)
    local workers_done = 0
    local worker_errs = {}
    local ranges = { { 1, 50 }, { 51, 100 }, { 101, 150 }, { 151, 200 } }
    for wi, rg in ipairs(ranges) do
      local stderr_lines = {}
      fn.jobstart({ vim.v.progpath, '--headless', '-u', 'NONE', '-i', 'NONE', '-n', '-l', dw_path }, {
        env = {
          SEED_START = tostring(rg[1]),
          SEED_END = tostring(rg[2]),
        },
        on_stderr = function(_, data)
          for _, l in ipairs(data or {}) do
            if l ~= '' then stderr_lines[#stderr_lines + 1] = l end
          end
        end,
        on_exit = function(_, code)
          if code ~= 0 then
            worker_errs[#worker_errs + 1] = string.format('worker %d (%d..%d) rc=%d: %s',
              wi, rg[1], rg[2], code, table.concat(stderr_lines, '\n'))
          end
          workers_done = workers_done + 1
        end,
      })
    end
    assert(vim.wait(30000, function() return workers_done == #ranges end, 20),
      'Item 9: parallel drill verification workers timed out')
    assert(#worker_errs == 0, 'Item 9: drill verification failures:\n' .. table.concat(worker_errs, '\n'))
  end

  print('PASS Task 3 & Item 9: battle rules, ALL 200x10 (16,000) real Neovim solutions, full BFS optimality & boss phases')
end

-- =========================================================================
-- Task 4: Arena tests
-- =========================================================================
do
  local api = vim.api
  local store = require('neoquest.arcade.store')
  local arena = require('neoquest.arcade.arena')

  local function feed(seq)
    api.nvim_feedkeys(api.nvim_replace_termcodes(seq, true, false, true), 'xt', false)
  end

  local function valid_buf_count()
    local c = 0
    for _, b in ipairs(api.nvim_list_bufs()) do
      if api.nvim_buf_is_valid(b) and api.nvim_buf_is_loaded(b) then
        c = c + 1
      end
    end
    return c
  end

  vim.o.columns, vim.o.lines = 100, 30
  reset_save(store)

  -- 1) Full 1.1 round recorded once
  do
    local exited, exit_result = false, nil
    arena.play('1.1', {
      seed = 42,
      on_exit = function(res)
        exited = true
        exit_result = res
      end,
    })
    assert(arena.is_open(), 'arena should be open')
    for i = 1, 10 do
      local rep = arena.current_rep()
      assert(rep ~= nil, 'missing rep ' .. i)
      feed(rep.solution)
      vim.wait(150, function() return false end, 10)
    end
    -- Round should be complete and recorded once in store
    local st, err = store.load()
    assert(err == nil and st.lessons['1.1'] and st.lessons['1.1'].clears == 1,
      'expected 1.1 recorded exactly once, got ' .. vim.inspect(st.lessons['1.1']))
    assert(st.lessons['1.1'].rounds[1].crits == 10,
      'expected 10 crits, got ' .. tostring(st.lessons['1.1'].rounds[1].crits))
    -- Exit result card
    feed('<CR>')
    assert(exited and not arena.is_open(), 'arena should close after result card <CR>')
    assert(exit_result and exit_result.won == true, 'expected exit_result.won == true')
    -- Still recorded exactly once
    local st2 = store.load()
    assert(st2.lessons['1.1'].clears == 1, 'round should not be double-recorded')
  end

  -- 2) Exit mid-round records nothing; test each quit command (Q, :q, :q!, :wq, ZZ, <C-c>)
  do
    reset_save(store)
    local quit_cmds = { 'Q', ':q<CR>', ':q!<CR>', ':wq<CR>', 'ZZ', '<C-c>' }
    for _, qcmd in ipairs(quit_cmds) do
      local exited, res = false, 'sentinel'
      arena.play('1.1', {
        seed = 7,
        on_exit = function(r)
          exited = true
          res = r
        end,
      })
      -- Solve 2 reps first so we are truly mid-round
      for _ = 1, 2 do
        local rep = arena.current_rep()
        feed(rep.solution)
        vim.wait(150, function() return false end, 10)
      end
      feed(qcmd)
      vim.wait(30, function() return exited end, 5)
      assert(exited and not arena.is_open(), 'quit command failed to close arena: ' .. qcmd)
      assert(res == nil, 'mid-round quit should pass nil result for ' .. qcmd)
      local st = store.load()
      assert(st.lessons['1.1'] == nil, 'mid-round quit must record nothing for ' .. qcmd)
    end
  end

  -- 3) Leftover keys after a solve must not count against the next rep
  do
    reset_save(store)
    arena.play('1.1', { seed = 11 })
    local rep1 = arena.current_rep()
    assert(rep1.solution == 'j')
    -- Send solution PLUS 4 extra 'j's in one burst (simulating held j)
    feed('jjjjj')
    vim.wait(40, function() return false end, 10)
    local rep2 = arena.current_rep()
    assert(rep2 ~= nil, 'should have advanced to rep 2')
    local st_info = arena.debug_state()
    assert(st_info.rep_index == 2, 'expected rep_index=2, got ' .. tostring(st_info.rep_index))
    assert(st_info.rep_keys == 0, 'leftover keys leaked into rep 2: ' .. tostring(st_info.rep_keys))
    feed('Q')
  end

  -- 4) 'u' after a solve must not undo the previous rep (fresh scratch buffer per rep)
  do
    reset_save(store)
    arena.play('1.3', { seed = 5 })
    local rep1 = arena.current_rep()
    local buf1 = api.nvim_get_current_buf()
    feed(rep1.solution)
    vim.wait(40, function() return false end, 10)
    local buf2 = api.nvim_get_current_buf()
    assert(buf2 ~= buf1, 'each rep must use a fresh scratch buffer')
    local lines_before_u = api.nvim_buf_get_lines(buf2, 0, -1, false)
    feed('u')
    vim.wait(20, function() return false end, 10)
    local lines_after_u = api.nvim_buf_get_lines(buf2, 0, -1, false)
    assert(vim.deep_equal(lines_before_u, lines_after_u), 'u changed fresh rep buffer!')
    feed('Q')
  end

  -- 5) Resize to 60x20 mid-round and back to 100x30: round survives
  do
    reset_save(store)
    arena.play('1.1', { seed = 19 })
    for _ = 1, 3 do
      feed(arena.current_rep().solution)
      vim.wait(150, function() return false end, 10)
    end
    assert(arena.debug_state().rep_index == 4)
    vim.o.columns, vim.o.lines = 60, 20
    api.nvim_exec_autocmds('VimResized', {})
    vim.wait(20, function() return false end, 10)
    assert(arena.is_open() and arena.debug_state().too_small == true, 'expected too_small notice at 60x20')
    vim.o.columns, vim.o.lines = 100, 30
    api.nvim_exec_autocmds('VimResized', {})
    vim.wait(20, function() return false end, 10)
    assert(arena.is_open() and arena.debug_state().too_small == false, 'should recover at 100x30')
    assert(arena.debug_state().rep_index == 4, 'rep_index lost across resize')
    -- Complete remaining 7 reps after resize
    for _ = 4, 10 do
      feed(arena.current_rep().solution)
      vim.wait(150, function() return false end, 10)
    end
    local st = store.load()
    assert(st.lessons['1.1'] and st.lessons['1.1'].clears == 1, 'round should complete after resize recovery')
    feed('<CR>')
  end

  -- 6) Ten open/close cycles leave window, buffer, autocmd and option counts unchanged
  do
    reset_save(store)
    local orig_win = api.nvim_get_current_win()
    local orig_buf = api.nvim_get_current_buf()
    local orig_wins = #api.nvim_list_wins()
    local orig_bufs = valid_buf_count()
    local orig_aus = #api.nvim_get_autocmds({})
    local orig_mouse = vim.o.mouse
    local orig_showmode = vim.o.showmode
    local orig_ruler = vim.o.ruler
    local orig_showcmd = vim.o.showcmd
    local orig_laststatus = vim.o.laststatus

    for cycle = 1, 10 do
      arena.play('1.1', { seed = cycle })
      feed(arena.current_rep().solution)
      vim.wait(10, function() return false end, 5)
      feed('Q')
      vim.wait(20, function() return not arena.is_open() end, 5)
    end

    assert(api.nvim_get_current_win() == orig_win, 'current window changed')
    assert(api.nvim_get_current_buf() == orig_buf, 'current buffer changed')
    assert(#api.nvim_list_wins() == orig_wins,
      string.format('window count leaked: %d -> %d', orig_wins, #api.nvim_list_wins()))
    assert(valid_buf_count() == orig_bufs,
      string.format('buffer count leaked: %d -> %d', orig_bufs, valid_buf_count()))
    assert(#api.nvim_get_autocmds({}) == orig_aus,
      string.format('autocmd count leaked: %d -> %d', orig_aus, #api.nvim_get_autocmds({})))
    assert(vim.o.mouse == orig_mouse, 'mouse option not restored')
    assert(vim.o.showmode == orig_showmode, 'showmode option not restored')
    assert(vim.o.ruler == orig_ruler, 'ruler option not restored')
    assert(vim.o.showcmd == orig_showcmd, 'showcmd option not restored')
    assert(vim.o.laststatus == orig_laststatus, 'laststatus option not restored')
  end

  reset_save(store)
  print('PASS Task 4: arena (full round, mid-round quits, leftover keys, undo isolation, resize, 10x leak check)')

  -- =========================================================================
  -- Regression tests for QA Findings 7, 8, 9, 10 (modes, macros, held repeats, pause edits)
  -- =========================================================================
  do
    local function bg_text()
      for _, w in ipairs(api.nvim_list_wins()) do
        local b = api.nvim_win_get_buf(w)
        if b ~= api.nvim_get_current_buf() then
          local txt = table.concat(api.nvim_buf_get_lines(b, 0, -1, false), '\n')
          if txt:find('NEOQUEST', 1, true) then return txt end
        end
      end
      return ''
    end

    -- Finding 7: real mode display (INSERT, VISUAL), Esc-first coach/arrows, mode-safe footer, Visual Q leaves
    reset_save(store)
    vim.o.columns, vim.o.lines = 80, 24
    arena.play('1.1', { seed = 42 })
    local ins_txt, ins_arrow_txt = nil, nil
    local f7_au = api.nvim_create_augroup('TestF7Check', { clear = true })
    api.nvim_create_autocmd('ModeChanged', {
      group = f7_au,
      pattern = '*:i*',
      once = true,
      callback = function()
        ins_txt = bg_text()
      end,
    })
    local bg_buf_id
    for _, w in ipairs(api.nvim_list_wins()) do
      local b = api.nvim_win_get_buf(w)
      if b ~= api.nvim_get_current_buf() then
        local txt = table.concat(api.nvim_buf_get_lines(b, 0, -1, false), '\n')
        if txt:find('NEOQUEST', 1, true) then bg_buf_id = b; break end
      end
    end
    assert(bg_buf_id, 'F7: could not locate bg_buf')
    api.nvim_buf_attach(bg_buf_id, false, {
      on_lines = function()
        local txt = table.concat(api.nvim_buf_get_lines(bg_buf_id, 0, -1, false), '\n')
        if txt:find('Arrows disabled!', 1, true) then
          ins_arrow_txt = txt
        end
      end,
    })
    feed('i<Down><Esc>')
    api.nvim_del_augroup_by_id(f7_au)
    vim.wait(20, function() return false end, 5)
    assert(ins_txt and ins_txt:find('INSERT', 1, true), 'F7: HUD must show INSERT mode:\n' .. tostring(ins_txt))
    assert(ins_txt:find('<Esc>', 1, true) or ins_txt:find('Esc', 1, true), 'F7: Insert coach must tell user to press Esc')
    assert(not ins_txt:find('[?] Solution', 1, true), 'F7: Insert footer must NOT advertise [?] Solution')
    assert(not ins_txt:find('[Q / :q]', 1, true), 'F7: Insert footer must NOT advertise [Q / :q]')
    assert(ins_arrow_txt and ins_arrow_txt:find('Press <Esc> first', 1, true),
      'F7: Insert arrow nudge must say Esc first:\n' .. tostring(ins_arrow_txt))

    -- Visual mode: must show VISUAL (not NORMAL), and Q must exit cleanly without E354
    feed('v')
    vim.wait(20, function() return false end, 5)
    local vis_txt = bg_text()
    assert(vis_txt:find('VISUAL', 1, true), 'F7: HUD must show VISUAL mode:\n' .. vis_txt)
    assert(not vis_txt:find('[NORMAL]', 1, true), 'F7: HUD must NOT say [NORMAL] while in Visual mode')
    assert(not vis_txt:find('[?] Solution', 1, true), 'F7: Visual footer must NOT advertise [?] Solution')
    feed('Q')
    vim.wait(30, function() return not arena.is_open() end, 5)
    assert(not arena.is_open(), 'F7: Q in Visual mode must leave arena cleanly')

    -- Finding 8: macro recording stopped & player registers restored on every exit path
    reset_save(store)
    fn.setreg('a', 'KEEP_ME')
    for _, seq in ipairs({ 'qaQ', 'qa:q<CR>', 'qaZZ', 'qa<C-c>' }) do
      arena.play('1.1', { seed = 42 })
      feed(seq)
      vim.wait(30, function() return not arena.is_open() end, 5)
      assert(not arena.is_open(), 'F8: failed to exit with ' .. seq)
      assert(fn.reg_recording() == '', 'F8: macro recording leaked after ' .. seq .. ': ' .. fn.reg_recording())
      assert(fn.getreg('a') == 'KEEP_ME', 'F8: register a clobbered after ' .. seq .. ': ' .. tostring(fn.getreg('a')))
    end

    -- Finding 9 / Item 6: NEVER drop input.
    -- 6a) Deliberate fast taps 80ms apart MUST work (reach rep 3!)
    reset_save(store)
    vim.o.columns, vim.o.lines = 100, 30
    arena.play('1.1', { seed = 42 })
    assert(arena.current_rep().solution == 'j')
    feed('j') -- solves rep 1
    vim.wait(80, function() return false end, 10)
    assert(arena.debug_state().rep_index == 2, 'Item 6a: expected rep 2 after first j')
    feed('j') -- 1st j of rep 2 (par=2)
    vim.wait(80, function() return false end, 10)
    feed('j') -- 2nd j of rep 2 -> MUST solve rep 2 and advance to rep 3!
    vim.wait(40, function() return false end, 10)
    local fast_st = arena.debug_state()
    assert(fast_st.rep_index == 3, 'Item 6a: deliberate 80ms taps were dropped! stuck at rep ' .. tostring(fast_st.rep_index))
    assert(fast_st.combo == 2 and fast_st.shield == 3, 'Item 6a: unexpected combo/shield: ' .. vim.inspect(fast_st))
    feed('Q')

    -- 6b) Burst (jjjjjjjjjjjjjjjjjj) must never drop shield or combo on overrun
    reset_save(store)
    arena.play('1.1', { seed = 42 })
    feed(string.rep('j', 18))
    vim.wait(40, function() return false end, 10)
    local burst_st = arena.debug_state()
    assert(burst_st.shield == 3 and burst_st.combo >= 1,
      'Item 6b: burst lost shield or combo: ' .. vim.inspect(burst_st))
    feed('Q')

    -- 6c) Held key repeats at 30ms, 60ms, and 90ms intervals must reset overrun without losing shield or combo
    for _, gap_ms in ipairs({ 30, 60, 90 }) do
      reset_save(store)
      arena.play('1.1', { seed = 42 })
      for _ = 1, 20 do
        feed('j')
        vim.wait(gap_ms, function() return false end, 10)
      end
      local hst = arena.debug_state()
      assert(hst.shield == 3 and hst.combo >= 1,
        string.format('Item 6c (%dms repeat): lost shield or combo: %s', gap_ms, vim.inspect(hst)))
      feed('Q')
    end

    -- 6d) Normal deliberate wrong-key overrun MUST still cost 1 shield and reset combo
    reset_save(store)
    arena.play('1.1', { seed = 42 })
    feed('j') -- solve rep 1 (combo=1)
    vim.wait(150, function() return false end, 10)
    -- Rep 2 par=2 -> miss_limit = 10 -> 11 wrong 'l' keys must trigger real miss!
    for _ = 1, 11 do
      feed('l')
      vim.wait(10, function() return false end, 5)
    end
    local miss_st = arena.debug_state()
    assert(miss_st.shield == 2 and miss_st.combo == 0,
      'Item 6d: deliberate wrong-key overrun should cost 1 shield & reset combo: ' .. vim.inspect(miss_st))
    feed('Q')

    -- Finding 10: no edits permitted while resize message is showing (60x20)
    reset_save(store)
    vim.o.columns, vim.o.lines = 80, 24
    arena.play('1.1', { seed = 42 })
    local orig_lines = api.nvim_buf_get_lines(api.nvim_get_current_buf(), 0, -1, false)
    vim.o.columns, vim.o.lines = 60, 20
    api.nvim_exec_autocmds('VimResized', {})
    vim.wait(20, function() return false end, 5)
    assert(arena.debug_state().too_small == true)
    feed('xdd')
    vim.wait(20, function() return false end, 5)
    vim.o.columns, vim.o.lines = 80, 24
    api.nvim_exec_autocmds('VimResized', {})
    vim.wait(20, function() return false end, 5)
    local after_lines = api.nvim_buf_get_lines(api.nvim_get_current_buf(), 0, -1, false)
    assert(vim.deep_equal(orig_lines, after_lines),
      'F10: buffer was edited while resize pause was active!\nbefore=' .. vim.inspect(orig_lines) .. '\nafter=' .. vim.inspect(after_lines))
    assert(arena.debug_state().rep_keys == 0, 'F10: keys during resize pause were counted')
    feed('Q')

    -- Item 8: 80x24 Boss weakness line & coach lines must NOT truncate key names
    reset_save(store)
    vim.o.columns, vim.o.lines = 80, 24
    arena.play('boss1', { seed = 42 })
    local boss80 = bg_text()
    assert(boss80:find('h j k l', 1, true), 'Item 8: 80x24 boss phase 1 truncated h j k l:\n' .. boss80)
    assert(boss80:find('Weak: h j k l (step inside scales)', 1, true),
      'Item 8: 80x24 boss weakness desc truncated:\n' .. boss80)
    feed('Q')

    reset_save(store)
    print('PASS F7-F10 & Items 6/8: real mode UI/Visual Q, macro/register cleanup, overrun held-key rule, pause edit lock, 80x24 fit')
  end
end

-- =========================================================================
-- Task 5: Canvas tests
-- =========================================================================
do
  local canvas = require('neoquest.arcade.canvas')

  -- Helper: check UTF-8 character boundary at 0-indexed byte offset
  local function is_utf8_boundary(s, byte_idx)
    if byte_idx == 0 or byte_idx == #s then return true end
    if byte_idx < 0 or byte_idx > #s then return false end
    local b = s:byte(byte_idx + 1)
    -- UTF-8 continuation bytes are 10xxxxxx (0x80..0xBF)
    return b < 0x80 or b >= 0xC0
  end

  local function check_ascii_only(lines, label)
    for r, line in ipairs(lines) do
      for i = 1, #line do
        local b = line:byte(i)
        assert(b >= 32 and b <= 126,
          string.format('%s row %d col %d has non-ASCII byte %d', label, r, i, b))
      end
    end
  end

  local function check_canvas_invariants(res, cols, rows, mode, label)
    assert(#res.lines == rows, string.format('%s: expected %d rows, got %d', label, rows, #res.lines))
    for r, line in ipairs(res.lines) do
      local dw = fn.strdisplaywidth(line)
      assert(dw == cols, string.format('%s row %d: expected width %d, got %d (%q)', label, r, cols, dw, line))
    end
    for _, sp in ipairs(res.spans) do
      assert(sp.row >= 0 and sp.row < rows, label .. ': span row out of bounds')
      local line = res.lines[sp.row + 1]
      assert(sp.start_col >= 0 and sp.end_col <= #line and sp.start_col <= sp.end_col,
        label .. ': span byte range out of bounds')
      assert(is_utf8_boundary(line, sp.start_col), label .. ': span start not on UTF-8 boundary')
      assert(is_utf8_boundary(line, sp.end_col), label .. ': span end not on UTF-8 boundary')
    end
    if mode == 'ascii' then
      check_ascii_only(res.lines, label)
    end
  end

  -- 1) Mode detection table from spec + overrides + NO_COLOR
  do
    local m, col
    m, col = canvas.mode({ graphics = 'auto' }, { LANG = 'en_US.UTF-8', COLORTERM = 'truecolor', TERM = 'xterm-256color' })
    assert(m == 'full' and col == true, 'expected full/true, got ' .. tostring(m) .. '/' .. tostring(col))

    m, col = canvas.mode({ graphics = 'auto' }, { LANG = 'en_US.UTF-8', TERM = 'xterm-256color' })
    assert(m == '256' and col == true, 'expected 256/true, got ' .. tostring(m) .. '/' .. tostring(col))

    m, col = canvas.mode({ graphics = 'auto' }, { LANG = 'C', TERM = 'xterm-256color' })
    assert(m == 'ascii' and col == true, 'non-UTF-8 must pick ascii')

    m, col = canvas.mode({ graphics = 'auto' }, { LANG = 'en_US.UTF-8', TERM = 'linux' })
    assert(m == 'ascii' and col == true, 'TERM=linux must pick ascii')

    m, col = canvas.mode({ graphics = 'auto' }, { LANG = 'en_US.UTF-8', TERM = 'dumb' })
    assert(m == 'ascii' and col == true, 'TERM=dumb must pick ascii')

    -- Settings override detection
    m, col = canvas.mode({ graphics = 'ascii' }, { LANG = 'en_US.UTF-8', COLORTERM = 'truecolor', TERM = 'xterm-256color' })
    assert(m == 'ascii' and col == true, 'settings must override auto detection')

    -- NEOQUEST_GRAPHICS overrides settings
    m, col = canvas.mode({ graphics = 'ascii' }, { NEOQUEST_GRAPHICS = '256', LANG = 'C', TERM = 'dumb' })
    assert(m == '256' and col == true, 'NEOQUEST_GRAPHICS must override settings')

    -- NO_COLOR turns colour off
    m, col = canvas.mode({ graphics = 'auto' }, { LANG = 'en_US.UTF-8', COLORTERM = 'truecolor', NO_COLOR = '1' })
    assert(m == 'full' and col == false, 'NO_COLOR must turn colour off')

    -- Finding 12: production fallback (no explicit env table) must respect LC_ALL=C, not Neovim's internal utf-8 encoding
    local lc_out = fn.system({
      'env', 'LC_ALL=C', 'LANG=C', 'TERM=xterm-256color',
      vim.v.progpath, '--headless', '-u', 'NONE', '-i', 'NONE', '-n', '--noplugin',
      '-c', 'lua vim.opt.runtimepath:prepend(vim.fn.getcwd()); local m = require("neoquest.arcade.canvas").mode({graphics="auto"}); io.write(m); os.exit(0)',
    })
    assert(lc_out == 'ascii', 'F12: LC_ALL=C without explicit env must detect ascii, got ' .. tostring(lc_out))
  end

  -- 2) Ring tests: widths, UTF-8 boundaries, 0/50/100% fill geometry, clamping, ASCII bytes
  do
    local stops = { 'FillA', 'FillB', 'FillC' }
    local fill_set = { FillA = true, FillB = true, FillC = true }

    for _, mode in ipairs({ 'full', '256', 'ascii' }) do
      for _, pct in ipairs({ -25, 0, 50, 100, 180 }) do
        local res = canvas.ring(pct, 16, 7, stops, mode)
        check_canvas_invariants(res, 16, 7, mode, 'ring_' .. mode .. '_' .. pct)
      end
    end

    -- Check 0%, 50%, 100% fill distribution in braille ('full')
    local r0 = canvas.ring(0, 16, 7, stops, 'full')
    local r50 = canvas.ring(50, 16, 7, stops, 'full')
    local r100 = canvas.ring(100, 16, 7, stops, 'full')

    local function count_fill_halves(res)
      local left, right = 0, 0
      for _, sp in ipairs(res.spans) do
        if fill_set[sp.hl] then
          local line = res.lines[sp.row + 1]
          local prefix_w = fn.strdisplaywidth(line:sub(1, sp.start_col))
          local span_w = fn.strdisplaywidth(line:sub(sp.start_col + 1, sp.end_col))
          for c = prefix_w, prefix_w + span_w - 1 do
            if c < 8 then left = left + 1 else right = right + 1 end
          end
        end
      end
      return left, right
    end

    local l0, rt0 = count_fill_halves(r0)
    assert(l0 == 0 and rt0 == 0, string.format('0%% ring should fill none, got L=%d R=%d', l0, rt0))

    local l50, rt50 = count_fill_halves(r50)
    assert(l50 == 0 and rt50 > 0, string.format('50%% ring should fill right half only, got L=%d R=%d', l50, rt50))

    local l100, rt100 = count_fill_halves(r100)
    assert(l100 > 0 and rt100 > 0 and l100 == rt100,
      string.format('100%% ring should fill both halves equally, got L=%d R=%d', l100, rt100))

    -- Clamping: -25 equals 0, 180 equals 100
    assert(vim.deep_equal(canvas.ring(-25, 16, 7, stops, 'full').lines, r0.lines), 'negative pct must clamp to 0')
    assert(vim.deep_equal(canvas.ring(180, 16, 7, stops, 'full').lines, r100.lines), '>100 pct must clamp to 100')
  end

  -- 3) Line chart tests: 0, 1, 20, and all-equal values across all 3 modes
  do
    local stops = { 'Green1', 'Green2', 'Green3' }
    local datasets = {
      empty = {},
      single = { 42 },
      equal = { 10, 10, 10, 10, 10 },
      twenty = { 35, 32, 30, 28, 29, 25, 24, 22, 23, 20, 21, 19, 18, 19, 17, 16, 15, 16, 14, 13 },
    }
    for _, mode in ipairs({ 'full', '256', 'ascii' }) do
      for name, vals in pairs(datasets) do
        local res = canvas.line(vals, 30, 6, stops, mode)
        check_canvas_invariants(res, 30, 6, mode, 'line_' .. mode .. '_' .. name)
      end
    end
  end

  print('PASS Task 5: canvas (mode table, rings 0/50/100 + clamp, line charts 0/1/20/equal, UTF-8 & ASCII)')
end

-- =========================================================================
-- Task 6: Dashboard & :NeoQuest arcade tests
-- =========================================================================
do
  local api = vim.api
  local store = require('neoquest.arcade.store')
  local home = require('neoquest.arcade.home')

  local function feed(seq)
    api.nvim_feedkeys(api.nvim_replace_termcodes(seq, true, false, true), 'xt', false)
  end

  local function buf_lines()
    return api.nvim_buf_get_lines(api.nvim_get_current_buf(), 0, -1, false)
  end

  local function buf_text()
    return table.concat(buf_lines(), '\n')
  end

  local function assert_fits(cols, rows, label)
    local ls = buf_lines()
    assert(#ls <= rows, string.format('%s: %d lines > %d rows', label, #ls, rows))
    for i, l in ipairs(ls) do
      local dw = fn.strdisplaywidth(l)
      assert(dw <= cols, string.format('%s line %d: width %d > %d (%q)', label, i, dw, cols, l))
    end
  end

  -- 1) Fresh state shows invitations and no invented numbers
  do
    reset_save(store)
    vim.o.columns, vim.o.lines = 100, 30
    home.open({ instant = true })
    assert(home.is_open(), 'home should be open')
    local txt = buf_text()
    assert(txt:find('CONTINUE', 1, true), 'missing CONTINUE')
    assert(txt:find('1.1 First Steps', 1, true), 'fresh Continue should target 1.1 First Steps')
    assert(txt:find('Play round 1 to light up', 1, true), 'fresh charts must show invitation, not fake data')
    assert_fits(100, 30, 'fresh 100x30')
    feed('q')
    assert(not home.is_open(), 'q should close home')
  end

  -- 2) 82 s best with a 20 s goal draws 24%; test 80x24, 100x30, 200x50 & 79x23
  do
    reset_save(store)
    store.update(function(st)
      store.record_round(st, {
        lesson = '1.1',
        ms = 82000,
        keys = 30,
        crits = 2,
        kills = 1,
        reps = {
          { skill = 'j', ok = true },
          { skill = 'j', ok = false },
          { skill = 'j', ok = true },
          { skill = 'j', ok = false },
          { skill = 'j', ok = true },
        },
        day = '2026-02-10',
      })
    end)

    -- 80x24: fits without scrolling, shows Continue, all metrics, 24%, weak spot and footer
    vim.o.columns, vim.o.lines = 80, 24
    home.open({ instant = true })
    assert_fits(80, 24, 'metrics 80x24')
    local txt80 = buf_text()
    assert(txt80:find('CONTINUE', 1, true), '80x24 missing CONTINUE')
    assert(txt80:find('24%', 1, true), '80x24 missing 24% for 82s vs 20s goal:\n' .. txt80)
    assert(txt80:find('TIME', 1, true) and txt80:find('FASTEST', 1, true) and txt80:find('FEWEST', 1, true),
      '80x24 missing metric headers')
    assert(txt80:find('Weak Spot', 1, true), '80x24 missing Weak Spot')
    assert(txt80:find('[q] Quit', 1, true), '80x24 missing footer')

    -- 100x30
    vim.o.columns, vim.o.lines = 100, 30
    api.nvim_exec_autocmds('VimResized', {})
    assert_fits(100, 30, 'metrics 100x30')

    -- 200x50
    vim.o.columns, vim.o.lines = 200, 50
    api.nvim_exec_autocmds('VimResized', {})
    assert_fits(200, 50, 'metrics 200x50')

    -- 79x23 shows resize message
    vim.o.columns, vim.o.lines = 79, 23
    api.nvim_exec_autocmds('VimResized', {})
    assert_fits(79, 23, 'too_small 79x23')
    local txt_small = buf_text()
    assert(txt_small:find('80x24', 1, true), '79x23 must show 80x24 resize message')

    vim.o.columns, vim.o.lines = 100, 30
    feed('q')
  end

  -- 3) Corrupt save shows a warning and stays playable
  do
    reset_save(store)
    local bad = '{"version":1,"xp":'
    write_bytes(store.path(), bad)
    vim.o.columns, vim.o.lines = 100, 30
    home.open({ instant = true })
    local txt = buf_text()
    assert(txt:lower():find('corrupt', 1, true) or txt:lower():find('warning', 1, true),
      'corrupt save must show warning on dashboard')
    assert(txt:find('CONTINUE', 1, true), 'dashboard must stay playable with corrupt save')
    feed('q')
    assert(read_bytes(store.path()) == bad, 'dashboard must not overwrite corrupt save')
    reset_save(store)
  end

  -- 4) Continue target progression: first uncleared lesson -> boss -> weak spot
  do
    local st = store.default_state()
    assert(home.continue_target(st).id == '1.1')
    store.record_round(st, { lesson = '1.1', ms = 20000, keys = 25, crits = 5, kills = 3, reps = {}, day = '2026-02-10' })
    assert(home.continue_target(st).id == '1.2')
    for _, id in ipairs({ '1.2', '1.3', '1.4', '1.5' }) do
      store.record_round(st, {
        lesson = id,
        ms = 20000,
        keys = 25,
        crits = 5,
        kills = 3,
        reps = {
          { skill = 'w', ok = true },
          { skill = 'w', ok = false },
        },
        day = '2026-02-10',
      })
    end
    assert(home.continue_target(st).id == 'boss1', 'after 5 lessons Continue must target boss1')
    store.record_boss(st, { boss = 'boss1', won = true, shield = 3, day = '2026-02-10' })
    local after_boss = home.continue_target(st)
    assert(after_boss.kind == 'weak' and after_boss.skill == 'w',
      'after boss win Continue must target weak spot, got ' .. vim.inspect(after_boss))
  end

  -- 5) :NeoQuest arcade command and completion
  do
    reset_save(store)
    store.update(function(st) st.onboarded = true end)
    vim.o.columns, vim.o.lines = 100, 30
    vim.cmd('NeoQuest arcade')
    assert(home.is_open(), ':NeoQuest arcade should open home when onboarded')
    feed('q')
    assert(not home.is_open())

    local comp = fn.getcompletion('NeoQuest a', 'cmdline')
    local has_arcade = false
    for _, c in ipairs(comp) do
      if c == 'arcade' then has_arcade = true end
    end
    assert(has_arcade, ':NeoQuest completion must include arcade')
  end

  -- 6) Finding 4 UI check: read-only save dir on Dashboard shows "not saved" and quits immediately
  do
    reset_save(store)
    local save_dir = fn.fnamemodify(store.path(), ':h')
    if fn.isdirectory(save_dir) == 0 then fn.mkdir(save_dir, 'p') end
    assert(uv.fs_chmod(save_dir, tonumber('555', 8)))
    vim.o.columns, vim.o.lines = 100, 30
    home.open({ instant = true })
    local t0 = uv.hrtime()
    feed('m')
    local dt = (uv.hrtime() - t0) / 1e6
    local txt = buf_text()
    feed('q')
    uv.fs_chmod(save_dir, tonumber('755', 8))
    assert(dt < 500, string.format('F4 UI: m on read-only dir took %.1f ms', dt))
    assert(txt:lower():find('not saved', 1, true), 'F4 UI: Dashboard must show "not saved" on read-only dir:\n' .. txt)
    assert(not home.is_open(), 'F4 UI: Dashboard must stay responsive and close on q')
  end

  -- 7) Finding 8 full plugin flow: :NeoQuest arcade on fresh state -> qaQ -> q on Dashboard
  do
    reset_save(store)
    fn.setreg('a', 'KEEP_PLUGIN')
    vim.o.columns, vim.o.lines = 100, 30
    vim.cmd('NeoQuest arcade')
    feed('qaQ')
    vim.wait(40, function() return false end, 10)
    feed('q')
    vim.wait(40, function() return not home.is_open() end, 10)
    assert(fn.reg_recording() == '', 'F8 full flow: reg_recording leaked: ' .. fn.reg_recording())
    assert(fn.getreg('a') == 'KEEP_PLUGIN', 'F8 full flow: reg a clobbered: ' .. tostring(fn.getreg('a')))

    -- Direct macro recording on Dashboard -> q
    home.open({ instant = true })
    feed('qaq')
    vim.wait(40, function() return not home.is_open() end, 10)
    assert(fn.reg_recording() == '', 'F8 dashboard: reg_recording leaked: ' .. fn.reg_recording())
    assert(fn.getreg('a') == 'KEEP_PLUGIN', 'F8 dashboard: reg a clobbered: ' .. tostring(fn.getreg('a')))

    -- Item 7: pre-existing macro recording declines opening as plugin and preserves recording;
    -- unset registers stay unset after closing.
    reset_save(store)
    fn.setreg('z', {})
    assert(next(fn.getreginfo('z')) == nil, 'Item 7 setup: reg z should start unset')
    feed('qa')
    assert(fn.reg_recording() == 'a', 'Item 7 setup: recording a should be active')
    local opened = require('neoquest.arcade').open()
    assert(opened == false and not require('neoquest.arcade.arena').is_open() and not home.is_open(),
      'Item 7: plugin must decline to open while macro is recording')
    assert(fn.reg_recording() == 'a', 'Item 7: pre-existing macro recording must remain active')
    api.nvim_feedkeys('q', 'nx', false) -- stop our test recording cleanly
    assert(fn.reg_recording() == '')

    -- Verify unset register 'z' stays truly unset after opening and closing Arcade
    home.open({ instant = true })
    feed('q')
    assert(next(fn.getreginfo('z')) == nil,
      'Item 7: unset register z became set: ' .. vim.inspect(fn.getreginfo('z')))

    -- Item 8: small 80x24 rings have a clear space gap around centered numbers
    reset_save(store)
    store.update(function(st)
      store.record_round(st, { lesson = '1.1', ms = 82000, keys = 30, crits = 2, kills = 1, reps = {}, day = '2026-02-10' })
    end)
    vim.o.columns, vim.o.lines = 80, 24
    home.open({ instant = true })
    local txt_ring80 = buf_text()
    assert(txt_ring80:find(' 24% ', 1, true), 'Item 8: small 80x24 ring number 24% lacks clear space gap:\n' .. txt_ring80)
    feed('q')
  end

  reset_save(store)
  print('PASS Task 6: dashboard (fresh, 24% ring, 80x24/100x30/200x50/79x23, corrupt warning, Continue targets, :NeoQuest arcade)')
end
