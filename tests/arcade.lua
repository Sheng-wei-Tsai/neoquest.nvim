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
  store._write_fn = nil
  pcall(function() require('neoquest.arcade.session').arm_discard(false) end)
  pcall(uv.fs_unlink, store.path())
  pcall(uv.fs_unlink, store.legacy_path())
  local ldir = store.legacy_path() .. '.lock'
  local st = uv.fs_lstat(ldir)
  if st and st.type == 'link' then
    pcall(uv.fs_unlink, ldir)
  elseif st and st.type == 'directory' then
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

  -- Corrupt and newer legacy neoquest_arcade.json files must stay byte-identical,
  -- emit a warning, AND still allow the append-only journal to work!
  local bad_cases = {
    { label = 'truncated JSON', raw = '{"version":1,"xp":', err = 'corrupt' },
    { label = 'empty file', raw = '', err = 'corrupt' },
    { label = 'wrong field types', raw = '{"version":1,"xp":"lots","streak":0,"best_streak":0,"last_day":"","onboarded":false,"settings":{"graphics":"auto","motion":true},"lessons":{},"skills":{},"bosses":{}}', err = 'corrupt' },
    { label = 'nested string crits', raw = '{"version":1,"xp":125,"streak":1,"best_streak":1,"last_day":"2026-02-10","onboarded":true,"settings":{"graphics":"auto","motion":true},"lessons":{"1.1":{"clears":1,"sum_ms":10000,"sum_keys":25,"best_ms":10000,"fewest_keys":25,"rounds":[{"ms":10000,"keys":25,"crits":"bad","kills":5,"day":"2026-02-10"}]}},"skills":{},"bosses":{}}', err = 'corrupt' },
    { label = 'nested string kills', raw = '{"version":1,"xp":125,"streak":1,"best_streak":1,"last_day":"2026-02-10","onboarded":true,"settings":{"graphics":"auto","motion":true},"lessons":{"1.1":{"clears":1,"sum_ms":10000,"sum_keys":25,"best_ms":10000,"fewest_keys":25,"rounds":[{"ms":10000,"keys":25,"crits":10,"kills":"bad","day":"2026-02-10"}]}},"skills":{},"bosses":{}}', err = 'corrupt' },
    { label = 'nested numeric day', raw = '{"version":1,"xp":125,"streak":1,"best_streak":1,"last_day":"2026-02-10","onboarded":true,"settings":{"graphics":"auto","motion":true},"lessons":{"1.1":{"clears":1,"sum_ms":10000,"sum_keys":25,"best_ms":10000,"fewest_keys":25,"rounds":[{"ms":10000,"keys":25,"crits":10,"kills":5,"day":12345}]}},"skills":{},"bosses":{}}', err = 'corrupt' },
    { label = 'nested non-bool skill', raw = '{"version":1,"xp":125,"streak":1,"best_streak":1,"last_day":"2026-02-10","onboarded":true,"settings":{"graphics":"auto","motion":true},"lessons":{},"skills":{"j":["yes"]},"bosses":{}}', err = 'corrupt' },
    { label = 'newer version', raw = '{"version":2,"xp":100}', err = 'newer' },
  }
  for _, tc in ipairs(bad_cases) do
    reset_save(store)
    write_bytes(store.legacy_path(), tc.raw)
    local loaded, lerr, meta = store.load()
    assert(lerr == tc.err and meta.old_err == tc.err, tc.label .. ': expected err=' .. tc.err .. ', got ' .. tostring(lerr))
    assert(loaded.version == 1 and loaded.xp == 0, tc.label .. ': state should still be usable')
    local st_after, ok = store.save_round({ lesson = '1.1', ms = 5000, keys = 10, crits = 0, kills = 0, reps = {}, day = '2026-02-01' })
    assert(ok == true, tc.label .. ': journal must still work alongside corrupt/newer old save')
    assert(st_after.xp == 50 and st_after.lessons['1.1'].clears == 1, tc.label .. ': journal round missing')
    assert(read_bytes(store.legacy_path()) == tc.raw, tc.label .. ': legacy file bytes were modified!')
  end

  -- Unknown event types skipped silently; unreadable lines skipped with warning; bytes kept;
  -- streak events ordered by local day; leading newline added when file lacks trailing newline.
  reset_save(store)
  local messy = table.concat({
    '{"v":1,"id":"d3","type":"round","lesson":"1.1","ms":4000,"keys":10,"crits":0,"kills":0,"day":"2026-02-03"}',
    '{"v":1,"id":"unk1","type":"future_badge","foo":"bar"}',
    'not-valid-json-line',
    '{"v":1,"id":"d1","type":"round","lesson":"1.1","ms":4000,"keys":10,"crits":0,"kills":0,"day":"2026-02-01"}',
    '{"v":1,"id":"d2","type":"round","lesson":"1.1","ms":4000,"keys":10,"crits":0,"kills":0,"day":"2026-02-02"}',
  }, '\n') -- intentionally NO trailing newline!
  write_bytes(store.path(), messy)
  local st_m, err_m, meta_m = store.load()
  assert(err_m == 'journal_warn' and meta_m.bad_lines == 1, 'expected 1 unreadable line warning, got ' .. tostring(meta_m.bad_lines))
  assert(st_m.lessons['1.1'].clears == 3 and st_m.xp == 150, 'expected 3 valid rounds applied')
  assert(st_m.streak == 3 and st_m.best_streak == 3 and st_m.last_day == '2026-02-03',
    string.format('expected ordered streak=3 last=2026-02-03, got %d %s', st_m.streak, st_m.last_day))
  assert(read_bytes(store.path()) == messy, 'load must keep unreadable & unknown bytes intact')

  -- Appending to file without trailing newline starts with \n so previous line is not corrupted
  local st_m2, ok_m2 = store.save_round({ lesson = '1.2', ms = 3000, keys = 8, crits = 0, kills = 0, day = '2026-02-04' })
  assert(ok_m2 == true and st_m2.lessons['1.2'].clears == 1 and st_m2.streak == 4,
    'append after non-newline-terminated file failed: streak=' .. tostring(st_m2.streak))
  assert(read_bytes(store.path()):find('not-valid-json-line', 1, true), 'unreadable line bytes disappeared')
  assert(read_bytes(store.path()):find('future_badge', 1, true), 'unknown event bytes disappeared')

  -- Short write detection + same-id retry (nothing counts twice!)
  reset_save(store)
  store._write_fn = function(fd, payload, offset)
    local half = math.max(1, math.floor(#payload / 2))
    uv.fs_write(fd, payload:sub(1, half), offset)
    return half, nil, nil
  end
  local _, ok_sw, err_sw, xp_sw = store.save_round({ lesson = '1.1', ms = 5000, keys = 12, crits = 2, kills = 1, day = '2026-02-10' })
  assert(ok_sw == false and err_sw == 'short_write' and xp_sw == 65,
    'short write must fail with short_write and own xp=65, got ' .. tostring(ok_sw) .. '/' .. tostring(err_sw) .. '/' .. tostring(xp_sw))
  assert(store.pending_count() == 1, 'short-written event must remain queued')
  store._write_fn = nil
  local st_fl, ok_fl = store.flush_pending()
  assert(ok_fl == true and store.pending_count() == 0, 'retry after short write must succeed')
  assert(st_fl.lessons['1.1'].clears == 1 and st_fl.xp == 65, 'retry must count round once, got clears=' .. tostring(st_fl.lessons['1.1'].clears))
  -- Writing the same event id twice into the file must still apply only once
  local raw_once = read_bytes(store.path())
  local valid_line = raw_once:match('([^\n]+)\n$')
  write_bytes(store.path(), raw_once .. valid_line .. '\n')
  local st_dedup = store.load()
  assert(st_dedup.lessons['1.1'].clears == 1 and st_dedup.xp == 65, 'duplicate id must be ignored')

  -- Fourth QA Finding 3: concurrent partial write before writer's write() still leaves intact event readable
  reset_save(store)
  store._write_fn = function(fd, payload, offset)
    -- Simulate another process writing 22 partial bytes & dying right before our single write()
    local fd2 = assert(uv.fs_open(store.path(), 'a', 420))
    uv.fs_write(fd2, '{"v":1,"id":"partial"', -1)
    uv.fs_close(fd2)
    return uv.fs_write(fd, payload, offset)
  end
  local _, ok_f3 = store.save_round({ lesson = '1.1', ms = 4000, keys = 10, crits = 0, kills = 0, day = '2026-02-10' })
  store._write_fn = nil
  assert(ok_f3 == true and store.pending_count() == 0, 'Finding 3: write should succeed')
  local st_f3, err_f3, meta_f3 = store.load()
  assert(err_f3 == 'journal_warn' and meta_f3.bad_lines == 1, 'Finding 3: expected 1 warning for partial line, got ' .. tostring(meta_f3.bad_lines))
  assert(st_f3.lessons['1.1'] and st_f3.lessons['1.1'].clears == 1 and st_f3.xp == 50,
    'Finding 3: intact event was merged onto partial line and lost!')

  -- Fourth QA Finding 5: refuse to append when result would exceed MAX_JOURNAL_SIZE and report not saved
  reset_save(store)
  local _, ok_seed5 = store.save_round({ lesson = '1.1', ms = 4000, keys = 10, crits = 0, kills = 0, day = '2026-02-10' })
  assert(ok_seed5 == true)
  local fd_big = assert(uv.fs_open(store.path(), 'r+', 420))
  assert(uv.fs_ftruncate(fd_big, 67108864))
  uv.fs_close(fd_big)
  local _, ok_lim, err_lim = store.save_round({ lesson = '1.2', ms = 4000, keys = 10, crits = 0, kills = 0, day = '2026-02-10' })
  assert(ok_lim == false and err_lim == 'file_too_large',
    'Finding 5: expected refusal with file_too_large, got ' .. tostring(ok_lim) .. '/' .. tostring(err_lim))
  assert(store.pending_count() == 1, 'Finding 5: refused event must remain queued')
  local stat_lim = uv.fs_stat(store.path())
  assert(stat_lim and stat_lim.size <= 67108864, 'Finding 5: journal grew past loadable size limit!')
  reset_save(store)

  -- Finding 1 (store): symlinked neoquest_arcade.json.lock never touched or deleted
  reset_save(store)
  local victim_dir = vim.env.NQ_TEST_HOME .. '/victim_lock_target'
  fn.mkdir(victim_dir, 'p')
  write_bytes(victim_dir .. '/owner', '999999|past|1\n')
  write_bytes(victim_dir .. '/.owner.mine', 'foreign-owner-data\n')
  local lock_sym = store.legacy_path() .. '.lock'
  local save_dir = fn.fnamemodify(store.path(), ':h')
  if fn.isdirectory(save_dir) == 0 then fn.mkdir(save_dir, 'p') end
  assert(uv.fs_symlink(victim_dir, lock_sym), 'symlink setup failed')
  local _, ok_sym = store.save_round({ lesson = '1.1', ms = 5000, keys = 10, crits = 0, kills = 0, day = '2026-02-10' })
  assert(ok_sym == true, 'Finding 1: save_round should succeed unaffected by .lock symlink')
  assert(read_bytes(victim_dir .. '/owner') == '999999|past|1\n', 'Finding 1: victim owner file was touched!')
  assert(read_bytes(victim_dir .. '/.owner.mine') == 'foreign-owner-data\n', 'Finding 1: victim .owner.mine was touched!')
  pcall(uv.fs_unlink, lock_sym)

  -- Finding 4 (fast fail on read-only dir) & Finding 7 (retry reports own XP, not queued sum)
  reset_save(store)
  if fn.isdirectory(save_dir) == 0 then fn.mkdir(save_dir, 'p') end
  assert(uv.fs_chmod(save_dir, tonumber('555', 8)), 'chmod 555 failed')
  local t0 = uv.hrtime()
  local _, ro1, ro_err1, xp1 = store.save_round({ lesson = '1.1', ms = 4000, keys = 10, crits = 0, kills = 0, day = '2026-02-10' })
  local ro_ms = (uv.hrtime() - t0) / 1e6
  local _, ro2, _, xp2 = store.save_round({ lesson = '1.1', ms = 4000, keys = 10, crits = 0, kills = 0, day = '2026-02-10' })
  uv.fs_chmod(save_dir, tonumber('755', 8))
  assert(ro1 == false and ro2 == false and ro_err1 ~= nil, 'F4/F7: read-only saves must fail')
  assert(ro_ms < 500, string.format('F4: permission failure took %.1f ms', ro_ms))
  assert(xp1 == 50 and xp2 == 50, 'F7: queued rounds must report own 50 XP')
  assert(store.pending_count() == 2, 'F7: expected 2 queued rounds')
  -- Restore permissions and save a 3rd 50 XP round: MUST return 50 (NOT 150!), total persisted = 150!
  local st7, ok7, _, xp3 = store.save_round({ lesson = '1.1', ms = 4000, keys = 10, crits = 0, kills = 0, day = '2026-02-10' })
  assert(ok7 == true and store.pending_count() == 0, 'F7: 3rd round should flush all 3')
  assert(xp3 == 50, 'Finding 7: 3rd round reported ' .. tostring(xp3) .. ' XP instead of its own 50 XP!')
  assert(st7.lessons['1.1'].clears == 3 and st7.xp == 150, 'F7: persisted state should have 3 clears & 150 XP')
  local st7b, ok7b = store.flush_pending()
  local st7c, ok7c = store.flush_pending()
  assert(ok7b and ok7c and st7b.xp == 150 and st7c.xp == 150, 'F7: subsequent flushes must add zero')

  -- Load performance: 10,000 rounds MUST load in < 100 ms of CPU time (a busy machine must not fail this)
  reset_save(store)
  local big_lines = {}
  for i = 1, 10000 do
    big_lines[i] = string.format(
      '{"v":1,"id":"perf-%d","type":"round","lesson":"1.1","ms":%d,"keys":%d,"crits":2,"kills":1,"day":"2026-02-%02d"}',
      i, 2000 + (i % 500), 10 + (i % 15), ((i - 1) % 28) + 1
    )
  end
  write_bytes(store.path(), table.concat(big_lines, '\n') .. '\n')
  local pt0 = os.clock()
  local st10k, err10k = store.load()
  local load10k_ms = (os.clock() - pt0) * 1000
  assert(err10k == nil, '10k load err: ' .. tostring(err10k))
  assert(st10k.lessons['1.1'].clears == 10000 and #st10k.lessons['1.1'].rounds == 50,
    '10k load mismatch: clears=' .. tostring(st10k.lessons['1.1'].clears))
  assert(load10k_ms < 100, string.format('10,000-round load took %.1f ms (>= 100 ms limit)', load10k_ms))

  -- Part D: 8 processes writing 50 rounds each = exactly 400 rounds
  reset_save(store)
  local worker8_lua = [[
    vim.opt.runtimepath:prepend(vim.fn.getcwd())
    local store = require('neoquest.arcade.store')
    local wid = vim.env.WORKER_ID
    for i = 1, 50 do
      local _, ok, err = store.save_round({
        lesson = '1.1',
        ms = 1000 + i,
        keys = 10 + (i % 5),
        crits = 1,
        kills = 1,
        day = '2026-02-10',
      })
      assert(ok, 'worker ' .. tostring(wid) .. ' round ' .. i .. ' failed: ' .. tostring(err))
    end
  ]]
  local w8_path = vim.env.NQ_TEST_HOME .. '/worker8.lua'
  write_bytes(w8_path, worker8_lua)
  local done8, bad8 = 0, {}
  for w = 1, 8 do
    fn.jobstart({ vim.v.progpath, '--headless', '-u', 'NONE', '-i', 'NONE', '-n', '-l', w8_path }, {
      env = { NQ_TEST_HOME = vim.env.NQ_TEST_HOME, XDG_DATA_HOME = vim.env.XDG_DATA_HOME, WORKER_ID = tostring(w) },
      on_exit = function(_, code)
        if code ~= 0 then bad8[#bad8 + 1] = string.format('w%d=%d', w, code) end
        done8 = done8 + 1
      end,
    })
  end
  assert(vim.wait(15000, function() return done8 == 8 end, 20), '8 concurrent writers timed out')
  assert(#bad8 == 0, '8 concurrent writers errors: ' .. table.concat(bad8, ', '))
  local st400, err400, meta400 = store.load()
  assert(err400 == nil and meta400.bad_lines == 0, '400-round journal had errors: ' .. tostring(err400))
  assert(st400.lessons['1.1'].clears == 400 and st400.xp == 400 * 60,
    string.format('expected 400 clears / 24000 XP, got %s / %s', tostring(st400.lessons['1.1'].clears), tostring(st400.xp)))

  -- Part D: SIGKILL during writing loses at most the round being written
  reset_save(store)
  local count_file = vim.env.NQ_TEST_HOME .. '/kill_written.txt'
  local kill_writer_lua = [[
    vim.opt.runtimepath:prepend(vim.fn.getcwd())
    local store = require('neoquest.arcade.store')
    local uv = vim.uv or vim.loop
    local cf = vim.env.COUNT_FILE
    for i = 1, 200 do
      local _, ok = store.save_round({ lesson = '1.1', ms = 1000, keys = 10, crits = 0, kills = 0, day = '2026-02-10' })
      if ok then
        local fd = uv.fs_open(cf, 'w', 420)
        if fd then uv.fs_write(fd, tostring(i), 0); uv.fs_close(fd) end
      end
      uv.sleep(3)
    end
  ]]
  local kw_path = vim.env.NQ_TEST_HOME .. '/kill_writer.lua'
  write_bytes(kw_path, kill_writer_lua)
  local kw_done = false
  local kw_job = fn.jobstart({ vim.v.progpath, '--headless', '-u', 'NONE', '-i', 'NONE', '-n', '-l', kw_path }, {
    env = { NQ_TEST_HOME = vim.env.NQ_TEST_HOME, XDG_DATA_HOME = vim.env.XDG_DATA_HOME, COUNT_FILE = count_file },
    on_exit = function() kw_done = true end,
  })
  -- Wait until at least 5 rounds have been written, then SIGKILL mid-writing
  assert(vim.wait(4000, function()
    local c = tonumber(read_bytes(count_file) or '0') or 0
    return c >= 5 or kw_done
  end, 5), 'kill_writer never started writing')
  local kw_pid = fn.jobpid(kw_job)
  if kw_pid and kw_pid > 0 then pcall(uv.kill, kw_pid, 'sigkill') end
  assert(vim.wait(3000, function() return kw_done end, 10), 'kill_writer did not exit after SIGKILL')
  local reported = tonumber(read_bytes(count_file) or '0') or 0
  local st_k = store.load()
  local got_clears = (st_k.lessons['1.1'] and st_k.lessons['1.1'].clears) or 0
  assert(got_clears >= reported and got_clears <= reported + 1,
    string.format('SIGKILL writer: expected %d..%d clears, got %d', reported, reported + 1, got_clears))
  -- Subsequent write after SIGKILL must succeed cleanly
  local st_k2, ok_k2 = store.save_round({ lesson = '1.2', ms = 2000, keys = 10, crits = 0, kills = 0, day = '2026-02-10' })
  assert(ok_k2 == true and st_k2.lessons['1.2'].clears == 1, 'write after SIGKILL failed')

  -- Finding 4 / Part D: ef6d83e process + new process writing together lose nothing
  reset_save(store)
  local ef_dir = vim.env.NQ_TEST_HOME .. '/ef6d83e_copy'
  fn.mkdir(ef_dir, 'p')
  fn.system(string.format('git archive refs/tags/ef6d83e | tar -x -C %s', fn.shellescape(ef_dir)))
  assert(vim.v.shell_error == 0, 'failed to extract ef6d83e for concurrency test')
  local ef_lua = [[
    vim.opt.runtimepath:prepend(vim.env.EF_DIR)
    local store = require('neoquest.arcade.store')
    local uv = vim.uv or vim.loop
    local _, ok = store.update(function(s)
      uv.sleep(300)
      store.record_round(s, { lesson = '1.1', ms = 5000, keys = 10, crits = 0, kills = 0, reps = {}, day = '2026-02-10' })
    end)
    assert(ok, 'ef6d83e write failed')
  ]]
  local ef_script = vim.env.NQ_TEST_HOME .. '/ef_writer.lua'
  write_bytes(ef_script, ef_lua)
  local ef_done, ef_rc = false, -1
  fn.jobstart({ vim.v.progpath, '--headless', '-u', 'NONE', '-i', 'NONE', '-n', '-l', ef_script }, {
    env = { NQ_TEST_HOME = vim.env.NQ_TEST_HOME, XDG_DATA_HOME = vim.env.XDG_DATA_HOME, EF_DIR = ef_dir },
    on_exit = function(_, rc) ef_done, ef_rc = true, rc end,
  })
  vim.wait(100, function() return false end, 10)
  local _, ok_new = store.save_round({ lesson = '1.2', ms = 5000, keys = 10, crits = 0, kills = 0, day = '2026-02-10' })
  assert(ok_new == true, 'Finding 4: new process write failed while ef6d83e was running')
  assert(vim.wait(4000, function() return ef_done end, 20) and ef_rc == 0, 'Finding 4: ef6d83e writer failed')
  local st_both, err_both = store.load()
  assert(err_both == nil, 'Finding 4: load error after concurrent ef6d83e + new writes: ' .. tostring(err_both))
  assert(st_both.lessons['1.1'] and st_both.lessons['1.1'].clears == 1, 'Finding 4: ef6d83e 1.1 round lost!')
  assert(st_both.lessons['1.2'] and st_both.lessons['1.2'].clears == 1, 'Finding 4: new 1.2 round lost!')
  assert(st_both.xp == 100, 'Finding 4: expected 100 XP total, got ' .. tostring(st_both.xp))

  reset_save(store)
  print(string.format('PASS Task 2 & Part B/D: JSONL journal, short-write retry, lock-symlink safe, 10k load (%.1f ms), 8x50=400, SIGKILL, ef6d83e+new, F1/F4/F7', load10k_ms))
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
  assert(#drills.chapters[1].lessons == 5, 'expected 5 lessons in Chapter 1')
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

  -- 3) Burst input (jjjjj) is NEVER drained or dropped: advances across reps and counts all 5 keys
  do
    reset_save(store)
    arena.play('1.1', { seed = 11 })
    local rep1 = arena.current_rep()
    assert(rep1.solution == 'j')
    feed('jjjjj')
    vim.wait(40, function() return false end, 10)
    local st_info = arena.debug_state()
    assert(st_info.rep_index >= 2 and st_info.total_keys == 5 and st_info.shield == 3,
      'burst keys must not be drained: ' .. vim.inspect(st_info))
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

  -- 4b) Playtest: a stray edit on another line is named, and u recovers the rep
  do
    local function screen()
      local out = {}
      for _, b in ipairs(api.nvim_list_bufs()) do
        if api.nvim_buf_is_loaded(b) then
          vim.list_extend(out, api.nvim_buf_get_lines(b, 0, -1, false))
        end
      end
      return table.concat(out, '\n')
    end
    local function settle() vim.wait(40, function() return false end, 10) end

    reset_save(store)
    arena.play('1.3', { seed = 5 })
    local rep = arena.current_rep()
    local target = rep.mark[1]
    local stray = target == 1 and 2 or 1
    assert(not screen():find('changed by mistake', 1, true), 'warning shown before any mistake')
    api.nvim_win_set_cursor(0, { stray, 0 })
    feed('iz<Esc>')
    settle()
    assert(screen():find('Line ' .. stray .. ' changed by mistake. Press u to undo.', 1, true),
      'stray edit must name the changed line:\n' .. screen())
    feed('u')
    settle()
    assert(not screen():find('changed by mistake', 1, true), 'warning must clear after u')
    api.nvim_win_set_cursor(0, rep.cursor)
    feed(rep.solution)
    settle()
    assert(arena.debug_state().rep_index == 2, 'rep must be solvable after undoing the stray edit')
    feed('Q')

    -- Movement rep: x damages the text, u repairs it
    reset_save(store)
    arena.play('1.1', { seed = 42 })
    feed('x')
    settle()
    assert(screen():find('changed by mistake. Press u to undo.', 1, true), 'x in a movement rep must be explained')
    feed('Q')
    for keys, msg in pairs({ Gdd = 'A line was deleted by mistake.', ['o<Esc>'] = 'A line was added by mistake.' }) do
      arena.play('1.1', { seed = 42 })
      feed(keys)
      settle()
      assert(screen():find(msg, 1, true), keys .. ' must say: ' .. msg)
      feed('Q')
    end
  end

  -- 4c) Playtest: a weak-spot drill trains the skill but never touches the lesson's records
  do
    reset_save(store)
    store.save_round({ lesson = '1.4', ms = 9000, keys = 30, crits = 1, kills = 1, day = '2026-02-10' })
    local before = store.load()
    arena.play('skill:b', { seed = 42 })
    for _ = 1, 10 do
      feed(arena.current_rep().solution)
      vim.wait(20, function() return false end, 5)
    end
    feed('<CR>')
    if arena.is_open() then feed('Q') end
    local after = store.load()
    assert(vim.deep_equal(before.lessons, after.lessons), 'drill changed lesson records: ' .. vim.inspect(after.lessons))
    assert(#after.skills.b == 10 and after.xp > before.xp, 'drill must still record skill samples and XP')
    assert(store.total_seconds(after) >= store.total_seconds(before), 'drill time must not be lost')
    assert(after.drill_ms > 0, 'drill time must count towards total time')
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

    -- Finding 5 / Part C: NEVER drain or drop input; held-key overrun keeps total keys,
    -- disqualifies crit for that rep, and refunds boss charge ONLY for continuous held chains.
    -- C1) Deliberate fast taps 80ms apart MUST work (reach rep 3!)
    reset_save(store)
    vim.o.columns, vim.o.lines = 100, 30
    arena.play('1.1', { seed = 42 })
    assert(arena.current_rep().solution == 'j')
    feed('j') -- solves rep 1
    vim.wait(80, function() return false end, 10)
    assert(arena.debug_state().rep_index == 2, 'C1: expected rep 2 after first j')
    feed('j') -- 1st j of rep 2 (par=2)
    vim.wait(80, function() return false end, 10)
    feed('j') -- 2nd j of rep 2 -> MUST solve rep 2 and advance to rep 3!
    vim.wait(40, function() return false end, 10)
    local fast_st = arena.debug_state()
    assert(fast_st.rep_index == 3, 'C1: deliberate 80ms taps were dropped! stuck at rep ' .. tostring(fast_st.rep_index))
    assert(fast_st.combo == 2 and fast_st.shield == 3, 'C1: unexpected combo/shield: ' .. vim.inspect(fast_st))
    feed('Q')

    -- C2) Finding 5 burst: single 8-j burst must advance through reps 1-3 and count ALL 8 keys!
    reset_save(store)
    arena.play('1.1', { seed = 42 })
    feed('jjjjjjjj')
    vim.wait(40, function() return false end, 10)
    local b8 = arena.debug_state()
    assert(b8.rep_index == 4 and b8.rep_keys == 2 and b8.total_keys == 8 and b8.combo == 3 and b8.crits == 3 and b8.shield == 3,
      'Finding 5 (8-j burst): buffered input was dropped or miscounted: ' .. vim.inspect(b8))
    feed('Q')

    -- C3) Finding 5 lesson overrun: 15 j at 35ms keeps total_keys=15, disables crit on rep 4, then k gives 16 keys & 3 crits (NOT 4!)
    reset_save(store)
    arena.play('1.1', { seed = 42 })
    for _ = 1, 15 do
      feed('j')
      vim.wait(35, function() return false end, 5)
    end
    local h15 = arena.debug_state()
    assert(h15.rep_index == 4 and h15.total_keys == 15 and h15.shield == 3 and h15.combo == 3 and h15.rep_no_crit == true,
      'Finding 5 (15-j overrun): unexpected state: ' .. vim.inspect(h15))
    feed('k')
    vim.wait(30, function() return false end, 5)
    local h16 = arena.debug_state()
    assert(h16.rep_index == 5 and h16.total_keys == 16 and h16.crits == 3 and h16.combo == 4 and h16.shield == 3,
      'Finding 5 (15-j + k): rep 4 must not grant crit and must count all 16 keys: ' .. vim.inspect(h16))
    feed('Q')

    -- C4) Held key repeats at 30ms, 60ms, and 90ms intervals keep shield & combo, count all keys, disable crit
    for _, gap_ms in ipairs({ 30, 60, 90 }) do
      reset_save(store)
      arena.play('1.1', { seed = 42 })
      for _ = 1, 20 do
        feed('j')
        vim.wait(gap_ms, function() return false end, 10)
      end
      local hst = arena.debug_state()
      assert(hst.shield == 3 and hst.combo == 3 and hst.total_keys == 20 and hst.rep_no_crit == true,
        string.format('C4 (%dms repeat): unexpected state: %s', gap_ms, vim.inspect(hst)))
      feed('Q')
    end

    -- C5) Finding 5 boss overrun (Case 1 — continuous held chain refunded, total keys kept, no crit):
    -- Boss phase 1: kll (3 keys, HP 200->185), then 11 l at 35ms (resets rep 2, charge 0, total 14, no crit),
    -- then jjh -> HP 175 (normal hit 10, NOT crit 15), crits=1, combo=2, shield=3, total_keys=17!
    reset_save(store)
    arena.play('boss1', { seed = 42 })
    feed('kll')
    vim.wait(35, function() return false end, 5)
    for _ = 1, 11 do
      feed('l')
      vim.wait(35, function() return false end, 5)
    end
    local bp1 = arena.debug_state()
    assert(bp1.rep_index == 2 and bp1.shield == 3 and bp1.combo == 1 and bp1.charge_keys == 0
      and bp1.total_keys == 14 and bp1.rep_no_crit == true,
      'Finding 5 (boss 11-l): unexpected state: ' .. vim.inspect(bp1))
    feed('jjh')
    vim.wait(30, function() return false end, 5)
    local bp2 = arena.debug_state()
    assert(bp2.rep_index == 3 and bp2.enemy_hp == 175 and bp2.crits == 1 and bp2.combo == 2
      and bp2.shield == 3 and bp2.total_keys == 17,
      'Finding 5 (boss 11-l + jjh): expected HP=175, crits=1, combo=2, shield=3, total=17: ' .. vim.inspect(bp2))
    feed('Q')

    -- C5b) Fourth QA Finding 7: partial boss hold (10 l after kll, ending BEFORE overrun)
    -- MUST NOT charge the boss (charge_keys stays 0), still counts in total_keys,
    -- and one wrong key k after it adds only 1 charge (no Wyrm Blast)!
    reset_save(store)
    arena.play('boss1', { seed = 42 })
    feed('kll')
    vim.wait(35, function() return false end, 5)
    for _ = 1, 10 do
      feed('l')
      vim.wait(35, function() return false end, 5)
    end
    local bp_part = arena.debug_state()
    assert(bp_part.rep_index == 2 and bp_part.charge_keys == 0 and bp_part.total_keys == 13
      and bp_part.shield == 3 and bp_part.combo == 1,
      'Finding 7 (partial 10-l hold): held keys must not charge boss: ' .. vim.inspect(bp_part))
    feed('k') -- 1 wrong key after hold ends -> charge_keys becomes 1, NO Wyrm Blast!
    vim.wait(30, function() return false end, 5)
    local bp_after_k = arena.debug_state()
    assert(bp_after_k.charge_keys == 1 and bp_after_k.shield == 3 and bp_after_k.combo == 1 and bp_after_k.total_keys == 14,
      'Finding 7 (10-l hold + wrong k): expected charge=1, shield=3, combo=1, total=14: ' .. vim.inspect(bp_after_k))
    feed('Q')

    -- C6) Boss held-chain broken by (a) different key OR (b) gap > 120ms -> charges boss normally & blasts!
    reset_save(store)
    arena.play('boss1', { seed = 42 })
    feed('kll')
    vim.wait(35, function() return false end, 5)
    feed('h') -- different key breaks held chain (charge_keys=1)
    vim.wait(30, function() return false end, 5)
    for _ = 1, 10 do
      feed('l')
      vim.wait(30, function() return false end, 5)
    end
    local bb_diff = arena.debug_state()
    assert(bb_diff.shield == 2 and bb_diff.combo == 0,
      'C6a (boss different key breaks chain): expected Wyrm Blast shield=2 combo=0: ' .. vim.inspect(bb_diff))
    feed('Q')

    reset_save(store)
    arena.play('boss1', { seed = 42 })
    feed('kll')
    vim.wait(150, function() return false end, 10) -- gap > 120ms breaks held chain
    for _ = 1, 11 do
      feed('l')
      vim.wait(30, function() return false end, 5)
    end
    local bb_gap = arena.debug_state()
    assert(bb_gap.shield == 2 and bb_gap.combo == 0,
      'C6b (boss gap > 120ms breaks chain): expected Wyrm Blast shield=2 combo=0: ' .. vim.inspect(bb_gap))
    feed('Q')

    -- C7) Normal deliberate wrong-key overrun in lesson still costs 1 shield and resets combo
    reset_save(store)
    arena.play('1.1', { seed = 42 })
    feed('j') -- solve rep 1 (combo=1)
    vim.wait(150, function() return false end, 10)
    for _ = 1, 11 do
      feed('l')
      vim.wait(10, function() return false end, 5)
    end
    local miss_st = arena.debug_state()
    assert(miss_st.shield == 2 and miss_st.combo == 0,
      'C7: deliberate wrong-key overrun should cost 1 shield & reset combo: ' .. vim.inspect(miss_st))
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

    -- A label too long for the hole keeps whole words ("26"), never a cut one ("26 key")
    local small = table.concat(canvas.ring(96, 18, 6, stops, 'full', { '96%', '26 keys', '/25 keys' }).lines, '\n')
    assert(small:find('26', 1, true) and small:find('/25', 1, true), 'small ring lost its value:\n' .. small)
    assert(not small:find('k', 1, true), 'small ring shows a cut word:\n' .. small)
    local big = table.concat(canvas.ring(96, 30, 12, stops, 'full', { '96%', '26 keys', '/25 keys' }).lines, '\n')
    assert(big:find('26 keys', 1, true) and big:find('/25 keys', 1, true), 'big ring must keep the unit:\n' .. big)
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
  -- Every graphics mode, so the result never depends on the locale of the machine running the test
  for _, gfx in ipairs({ 'ascii', '256', 'full' }) do
    vim.env.NEOQUEST_GRAPHICS = gfx
    reset_save(store)
    store.save_round({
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

    -- 80x24: fits without scrolling, shows Continue, all metrics, 24%, weak spot and footer
    vim.o.columns, vim.o.lines = 80, 24
    home.open({ instant = true })
    assert_fits(80, 24, 'metrics 80x24')
    local txt80 = buf_text()
    assert(txt80:find('CONTINUE', 1, true), '80x24 missing CONTINUE')
    assert(txt80:find('24%', 1, true), gfx .. ' 80x24 missing 24% for 82s vs 20s goal:\n' .. txt80)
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
  vim.env.NEOQUEST_GRAPHICS = nil

  -- 3) Corrupt old save & unreadable journal line show a warning and stay playable
  do
    reset_save(store)
    local bad = '{"version":1,"xp":'
    write_bytes(store.legacy_path(), bad)
    vim.o.columns, vim.o.lines = 100, 30
    home.open({ instant = true })
    local txt = buf_text()
    assert(txt:lower():find('corrupt', 1, true) or txt:lower():find('warning', 1, true),
      'corrupt save must show warning on dashboard')
    assert(txt:find('CONTINUE', 1, true), 'dashboard must stay playable with corrupt save')
    feed('q')
    assert(read_bytes(store.legacy_path()) == bad, 'dashboard must not overwrite corrupt save')

    reset_save(store)
    local bad_j = 'corrupt-journal-line\n'
    write_bytes(store.path(), bad_j)
    home.open({ instant = true })
    local txt_j = buf_text()
    assert(txt_j:lower():find('unreadable', 1, true), 'unreadable journal line must show warning:\n' .. txt_j)
    feed('q')
    assert(read_bytes(store.path()) == bad_j, 'dashboard must keep unreadable journal bytes')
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
    -- Later chapters come before weak spots, so finish them as well
    for i, chapter in ipairs(require('neoquest.arcade.drills').chapters) do
      if i > 1 then
        assert(home.continue_target(st).id == chapter.lessons[1].id, 'Continue must move on to chapter ' .. chapter.id)
        for _, ls in ipairs(chapter.lessons) do
          store.record_round(st, { lesson = ls.id, ms = 20000, keys = 25, crits = 5, kills = 3, reps = {}, day = '2026-02-10' })
        end
        assert(home.continue_target(st).id == chapter.boss.id)
        store.record_boss(st, { boss = chapter.boss.id, won = true, shield = 3, day = '2026-02-10' })
      end
    end
    local after_boss = home.continue_target(st)
    assert(after_boss.kind == 'weak' and after_boss.skill == 'w',
      'after boss win Continue must target weak spot, got ' .. vim.inspect(after_boss))
  end

  -- 5) :NeoQuest arcade command and completion
  do
    reset_save(store)
    store.save_round({ lesson = '1.1', ms = 5000, keys = 10, crits = 0, kills = 0, day = '2026-02-10' })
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

  -- 6) Finding 3 & Finding 4 UI checks:
  -- Unwritable save dir -> queued round appears in Dashboard numbers marked NOT SAVED,
  -- first q warns what will be lost and stays open, [s] saves once writable, second q discards & quits.
  do
    reset_save(store)
    local save_dir = fn.fnamemodify(store.path(), ':h')
    if fn.isdirectory(save_dir) == 0 then fn.mkdir(save_dir, 'p') end
    assert(uv.fs_chmod(save_dir, tonumber('555', 8)))

    -- Queue a 125 XP round (10 crits, 5 kills) while dir is read-only
    local _, ok_ro, _, xp_ro = store.save_round({
      lesson = '1.1', ms = 8000, keys = 25, crits = 10, kills = 5, day = '2026-02-10',
    })
    assert(ok_ro == false and xp_ro == 125 and store.pending_count() == 1)

    vim.o.columns, vim.o.lines = 100, 30
    home.open({ instant = true })
    local txt_ns = buf_text()
    assert(txt_ns:find('125 XP', 1, true), 'Finding 3: Dashboard must include queued round XP:\n' .. txt_ns)
    assert(txt_ns:upper():find('NOT SAVED', 1, true), 'Finding 3: Dashboard must mark queued data as NOT SAVED:\n' .. txt_ns)

    -- First q must NOT close Dashboard; must show what will be lost!
    feed('q')
    assert(home.is_open(), 'Finding 3: first q with unsaved round must NOT silently exit!')
    local txt_warn = buf_text()
    assert(txt_warn:find('1 round (125 XP)', 1, true), 'Finding 3: quit gate must show what will be lost:\n' .. txt_warn)

    -- Restore permissions and press s to save, then q exits cleanly with round persisted
    uv.fs_chmod(save_dir, tonumber('755', 8))
    feed('s')
    assert(store.pending_count() == 0, 'Finding 3: [s] on Dashboard should flush queued round')
    feed('q')
    assert(not home.is_open(), 'Finding 3: q after saving should close cleanly')
    local persisted = store.load({ disk_only = true })
    assert(persisted.lessons['1.1'] and persisted.lessons['1.1'].clears == 1 and persisted.xp == 125,
      'Finding 3: saved round missing on disk!')

    -- Second test: pressing m on read-only dir stays fast (< 500ms), first q warns, second q discards & exits!
    reset_save(store)
    assert(uv.fs_chmod(save_dir, tonumber('555', 8)))
    home.open({ instant = true })
    local t0 = uv.hrtime()
    feed('m')
    local dt = (uv.hrtime() - t0) / 1e6
    local txt_m = buf_text()
    feed('q') -- 1st q: warn
    local stayed_open = home.is_open()
    feed('q') -- 2nd q: confirmed discard & quit
    local closed_after = not home.is_open()
    uv.fs_chmod(save_dir, tonumber('755', 8))
    assert(dt < 500, string.format('F4 UI: m on read-only dir took %.1f ms', dt))
    assert(txt_m:lower():find('not saved', 1, true), 'F4 UI: Dashboard must show "not saved":\n' .. txt_m)
    assert(stayed_open, 'Finding 3: first q after unsaved setting must stay open')
    assert(closed_after, 'Finding 3: explicit second q must discard and close')
    assert(store.pending_count() == 0, 'Finding 3: pending queue should be cleared after confirmed discard')

    -- Fourth QA Finding 4: EVERY exit path (:q, :q!, :qa, :wq, ZZ, ZQ, <C-w>c, and closing window)
    -- from Dashboard, Result Card, and Arena must require confirmation on 1st attempt and leave on 2nd!
    local arena_mod = require('neoquest.arcade.arena')
    local exit_seqs = { ':q<CR>', ':q!<CR>', ':qa<CR>', ':wq<CR>', 'ZZ', 'ZQ', '<C-w>c' }

    -- 4a) Dashboard: every Ex & mapped exit path (plugin + standalone no_standalone_quit)
    for _, seq in ipairs(exit_seqs) do
      reset_save(store)
      assert(uv.fs_chmod(save_dir, tonumber('555', 8)))
      store.save_round({ lesson = '1.1', ms = 5000, keys = 10, crits = 0, kills = 0, day = '2026-02-10' })
      home.open({ instant = true, no_standalone_quit = true })
      feed(seq)
      vim.wait(30, function() return false end, 5)
      local open1 = home.is_open()
      local txt1 = open1 and buf_text() or ''
      feed(seq)
      vim.wait(30, function() return false end, 5)
      local open2 = home.is_open()
      uv.fs_chmod(save_dir, tonumber('755', 8))
      assert(open1, 'Finding 4 (Dashboard 1st ' .. seq .. '): bypassed unsaved confirmation!')
      assert(txt1:find('UNSAVED', 1, true), 'Finding 4 (Dashboard 1st ' .. seq .. '): missing warning:\n' .. txt1)
      assert(not open2, 'Finding 4 (Dashboard 2nd ' .. seq .. '): failed to leave on 2nd attempt!')
    end

    -- 4b) Dashboard: programmatic nvim_win_close reopens Dashboard with warning on 1st close, leaves on 2nd
    reset_save(store)
    assert(uv.fs_chmod(save_dir, tonumber('555', 8)))
    store.save_round({ lesson = '1.1', ms = 5000, keys = 10, crits = 0, kills = 0, day = '2026-02-10' })
    home.open({ instant = true, no_standalone_quit = true })
    api.nvim_win_close(api.nvim_get_current_win(), true)
    vim.wait(60, function() return home.is_open() end, 5)
    local reopened = home.is_open()
    local retxt = reopened and buf_text() or ''
    if reopened then
      api.nvim_win_close(api.nvim_get_current_win(), true)
      vim.wait(60, function() return not home.is_open() end, 5)
    end
    local closed_win2 = not home.is_open()
    uv.fs_chmod(save_dir, tonumber('755', 8))
    assert(reopened and retxt:find('UNSAVED', 1, true), 'Finding 4 (Dashboard WinClosed): did not reopen with warning!')
    assert(closed_win2, 'Finding 4 (Dashboard 2nd WinClosed): failed to close on 2nd attempt!')

    -- 4c) Arena: :q, :q!, :qa, :wq, ZZ, ZQ, <C-w>c and WinClosed with unsaved round queued
    for _, seq in ipairs(exit_seqs) do
      reset_save(store)
      assert(uv.fs_chmod(save_dir, tonumber('555', 8)))
      store.save_round({ lesson = '1.1', ms = 5000, keys = 10, crits = 0, kills = 0, day = '2026-02-10' })
      arena_mod.play('1.1', { seed = 42 })
      feed(seq)
      vim.wait(30, function() return false end, 5)
      local a_open1 = arena_mod.is_open() or home.is_open()
      feed(seq)
      vim.wait(30, function() return false end, 5)
      local a_open2 = arena_mod.is_open() or home.is_open()
      uv.fs_chmod(save_dir, tonumber('755', 8))
      assert(a_open1, 'Finding 4 (Arena 1st ' .. seq .. '): bypassed unsaved confirmation!')
      assert(not a_open2, 'Finding 4 (Arena 2nd ' .. seq .. '): failed to leave on 2nd attempt!')
    end

    -- 4d) Result Card: finish lesson 1.1 with read-only dir, test :q, :q!, :qa, :wq, ZZ, ZQ, <C-w>c
    for _, seq in ipairs(exit_seqs) do
      reset_save(store)
      assert(uv.fs_chmod(save_dir, tonumber('555', 8)))
      arena_mod.play('1.1', { seed = 42 })
      for _ = 1, 10 do
        local r = arena_mod.current_rep()
        feed(r.solution)
        vim.wait(10, function() return false end, 5)
      end
      assert(arena_mod.debug_state().showing_result == true, 'Finding 4d: expected result card')
      feed(seq)
      vim.wait(30, function() return false end, 5)
      local r_open1 = arena_mod.is_open() or home.is_open()
      feed(seq)
      vim.wait(30, function() return false end, 5)
      local r_open2 = arena_mod.is_open() or home.is_open()
      uv.fs_chmod(save_dir, tonumber('755', 8))
      assert(r_open1, 'Finding 4 (Result 1st ' .. seq .. '): bypassed unsaved confirmation!')
      assert(not r_open2, 'Finding 4 (Result 2nd ' .. seq .. '): failed to leave on 2nd attempt!')
    end

    -- 4e) Arena & Result Card programmatic nvim_win_close reopens Dashboard with warning on 1st close, leaves on 2nd
    for _, screen in ipairs({ 'arena', 'result' }) do
      reset_save(store)
      assert(uv.fs_chmod(save_dir, tonumber('555', 8)))
      if screen == 'arena' then
        store.save_round({ lesson = '1.1', ms = 5000, keys = 10, crits = 0, kills = 0, day = '2026-02-10' })
        arena_mod.play('1.1', { seed = 42, no_standalone_quit = true })
      else
        arena_mod.play('1.1', { seed = 42, no_standalone_quit = true })
        for _ = 1, 10 do
          local r = arena_mod.current_rep()
          feed(r.solution)
          vim.wait(10, function() return false end, 5)
        end
      end
      api.nvim_win_close(api.nvim_get_current_win(), true)
      vim.wait(60, function() return home.is_open() end, 5)
      local reopened_s = home.is_open()
      local retxt_s = reopened_s and buf_text() or ''
      if reopened_s then
        api.nvim_win_close(api.nvim_get_current_win(), true)
        vim.wait(60, function() return not home.is_open() end, 5)
      end
      local closed_s2 = not home.is_open()
      uv.fs_chmod(save_dir, tonumber('755', 8))
      assert(reopened_s and retxt_s:find('UNSAVED', 1, true),
        'Finding 4 (' .. screen .. ' WinClosed): did not reopen Dashboard with warning!')
      assert(closed_s2, 'Finding 4 (' .. screen .. ' 2nd WinClosed): failed to close on 2nd attempt!')
    end

    -- 4f) Standalone mode (vim.g.neoquest_standalone = true): :q on Dashboard with unsaved round
    -- does NOT quit Neovim on 1st attempt, and exits cleanly on 2nd attempt!
    reset_save(store)
    local prev_sa = vim.g.neoquest_standalone
    vim.g.neoquest_standalone = true
    assert(uv.fs_chmod(save_dir, tonumber('555', 8)))
    store.save_round({ lesson = '1.1', ms = 5000, keys = 10, crits = 0, kills = 0, day = '2026-02-10' })
    home.open({ instant = true, no_standalone_quit = true })
    feed(':q<CR>')
    vim.wait(30, function() return false end, 5)
    local sa_open1 = home.is_open()
    feed(':q<CR>')
    vim.wait(30, function() return false end, 5)
    local sa_open2 = home.is_open()
    uv.fs_chmod(save_dir, tonumber('755', 8))
    vim.g.neoquest_standalone = prev_sa
    assert(sa_open1 and not sa_open2, 'Finding 4 (standalone :q): expected stay open on 1st :q and close on 2nd')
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
    store.save_round({ lesson = '1.1', ms = 82000, keys = 30, crits = 2, kills = 1, reps = {}, day = '2026-02-10' })
    vim.o.columns, vim.o.lines = 80, 24
    home.open({ instant = true })
    local txt_ring80 = buf_text()
    assert(txt_ring80:find(' 24% ', 1, true), 'Item 8: small 80x24 ring number 24% lacks clear space gap:\n' .. txt_ring80)
    feed('q')
  end

  reset_save(store)
  print('PASS Task 6: dashboard (fresh, 24% ring, 80x24/100x30/200x50/79x23, corrupt warning, Continue targets, :NeoQuest arcade)')
end

-- =========================================================================
-- Beta Part 1 Items 2 & 3: Recovery coach & Solved alone / with help
-- =========================================================================
do
  local api = vim.api
  local arena = require('neoquest.arcade.arena')
  local home = require('neoquest.arcade.home')
  local store = require('neoquest.arcade.store')
  local editbox = require('neoquest.arcade.editbox')

  local function feed(keys)
    local tc = api.nvim_replace_termcodes(keys, true, false, true)
    api.nvim_feedkeys(tc, 'mx', false)
  end

  local function bg_text()
    for _, w in ipairs(api.nvim_list_wins()) do
      local cfg = api.nvim_win_get_config(w)
      if cfg.relative == 'editor' and cfg.focusable == false then
        local b = api.nvim_win_get_buf(w)
        return table.concat(api.nvim_buf_get_lines(b, 0, -1, false), '\n')
      end
    end
    return ''
  end

  local function home_text()
    local b = api.nvim_get_current_buf()
    return table.concat(api.nvim_buf_get_lines(b, 0, -1, false), '\n')
  end

  vim.o.columns, vim.o.lines = 100, 30
  reset_save(store)

  -- Item 2a: Wrong move in 1.2 shows path from current cursor position
  arena.play('1.2', { seed = 101 })
  local rep1 = arena.current_rep()
  -- Move in opposite horizontal direction (if target is right 'l', press 'h'; else 'l')
  local wrong_k = (rep1.goal.cursor[2] > rep1.cursor[2]) and 'h' or 'l'
  feed(wrong_k)
  vim.wait(40, function() return false end, 10)
  local txt_wrong_move = bg_text()
  assert(txt_wrong_move:find('From here:', 1, true),
    'Item 2a: wrong move must show path from current cursor ("From here:"), got:\n' .. txt_wrong_move)
  arena.close()

  -- Item 2a-2: a correct first step of a longer route is not a mistake, and must not teach a slower way
  for _, id in ipairs({ '1.4', '1.5' }) do
    arena.play(id, { seed = 101 })
    local checked = false
    for _ = 1, 8 do
      local rep = arena.current_rep()
      if #rep.solution >= 2 then
        feed(rep.solution:sub(1, 1))
        vim.wait(30, function() return false end, 10)
        local txt = bg_text()
        assert(txt:find('Next: Press ' .. rep.solution:sub(2, 2) .. ' (', 1, true),
          id .. ': after a correct ' .. rep.solution:sub(1, 1) .. ' of ' .. rep.solution .. ' the coach must keep the route, got:\n' .. txt)
        checked = true
        break
      end
      feed(rep.solution)
      vim.wait(30, function() return false end, 5)
    end
    assert(checked, id .. ': no multi-key rep found')
    arena.close()
  end

  -- Item 3-2: a goal-only rep must not reveal the route after a move until ? is pressed
  arena.play('1.4', { seed = 101 })
  for _ = 1, 8 do
    feed(arena.current_rep().solution)
    vim.wait(30, function() return false end, 5)
  end
  do
    local rep = arena.current_rep()
    feed(rep.cursor[2] < rep.goal.cursor[2] and 'l' or 'h')
    vim.wait(30, function() return false end, 10)
    local txt = bg_text()
    assert(txt:find('Goal:', 1, true) and not txt:find('From here:', 1, true) and not txt:find('Next:', 1, true),
      'Item 3-2: goal-only rep leaked the route after one move:\n' .. txt)
    feed('?')
    vim.wait(30, function() return false end, 10)
    txt = bg_text()
    assert(txt:find('From here:', 1, true) or txt:find('Next:', 1, true), 'Item 3-2: ? must show the route from here:\n' .. txt)
  end
  arena.close()

  -- Item 2b: Wrong text (ix<Esc>) in 1.3 tells player to press u first
  arena.play('1.3', { seed = 101 })
  feed('ix<Esc>')
  vim.wait(40, function() return false end, 10)
  local txt_wrong_edit = bg_text()
  assert(txt_wrong_edit:find('u to undo', 1, true),
    'Item 2b: wrong text ix<Esc> must tell player to press u to undo first, got:\n' .. txt_wrong_edit)
  -- Stray edit message still works (delete a line)
  feed('udd')
  vim.wait(40, function() return false end, 10)
  local txt_stray = bg_text()
  assert(txt_stray:find('A line was deleted', 1, true),
    'Item 2c: stray edit message must be preserved, got:\n' .. txt_stray)
  arena.close()

  -- Item 3: Goal-only on last 2 reps, ? marks "with help" without punishing, shown on result & dashboard
  reset_save(store)
  arena.play('1.1', { seed = 202 })
  for i = 1, 10 do
    local rep = arena.current_rep()
    if i == 3 then
      -- Ask for help on rep 3; must not punish crit or XP
      feed('?')
      vim.wait(20, function() return false end, 5)
    end
    if i >= 9 then
      -- Last two reps must show only the goal at first (no "Press j" / "Press k")
      local t_goal = bg_text()
      assert(t_goal:find('Goal:', 1, true) and not t_goal:find('Coach: Press ', 1, true),
        'Item 3: rep ' .. i .. ' must show only goal at first, got:\n' .. t_goal)
      if i == 10 then
        -- '?' still works on goal-only reps
        feed('?')
        vim.wait(20, function() return false end, 5)
        local t_hint = bg_text()
        assert(t_hint:find('Solution:', 1, true), 'Item 3: ? must still reveal solution on rep 10')
      end
    end
    feed(rep.solution)
    vim.wait(30, function() return false end, 5)
  end
  local ds = arena.debug_state()
  assert(ds.showing_result == true, 'Item 3: should be on result screen')
  assert(ds.crits == 10, 'Item 3: asking for ? must not punish crits (got ' .. tostring(ds.crits) .. ')')
  local res_txt = bg_text()
  assert(res_txt:find('Alone', 1, true) and res_txt:find('8', 1, true) and res_txt:find('With help', 1, true) and res_txt:find('2', 1, true),
    'Item 3: result screen must show alone (8) and with help (2), got:\n' .. res_txt)
  feed('q')

  -- Verify saved counts in store & shown on dashboard
  local st = store.load()
  assert(st.lessons['1.1'].alone == 8 and st.lessons['1.1'].helped == 2,
    string.format('Item 3: store must record alone=8, helped=2, got alone=%s helped=%s',
      tostring(st.lessons['1.1'].alone), tostring(st.lessons['1.1'].helped)))
  home.open({ instant = true })
  local htxt = home_text()
  assert(htxt:find('Alone', 1, true) and htxt:find('8', 1, true) and htxt:find('Help', 1, true) and htxt:find('2', 1, true),
    'Item 3: dashboard must show alone and help counts, got:\n' .. htxt)
  feed('q')

  -- Item 3: Boss Phase 3 shows only the goal at first, ? still works
  arena.play('boss1', { seed = 303 })
  local safety = 0
  while arena.debug_state().phase < 3 and safety < 30 do
    safety = safety + 1
    local rep = arena.current_rep()
    feed(rep.solution)
    vim.wait(20, function() return false end, 5)
  end
  assert(arena.debug_state().phase == 3, 'Item 3: should reach Boss Phase 3')
  local p3_txt = bg_text()
  assert(p3_txt:find('Goal:', 1, true) and not p3_txt:find('Coach: P3:', 1, true),
    'Item 3: Boss Phase 3 must show only goal at first, got:\n' .. p3_txt)
  feed('?')
  vim.wait(20, function() return false end, 5)
  assert(bg_text():find('Solution:', 1, true), 'Item 3: ? must work in Boss Phase 3')
  arena.close()

  -- Item 3: Old save (without alone/helped) loads unchanged
  reset_save(store)
  write_bytes(store.path(), '{"v":1,"id":"old-1","type":"round","lesson":"1.1","ms":15000,"keys":20,"crits":5,"kills":2,"day":"2026-02-01"}\n')
  local old_st, old_err, old_meta = store.load()
  assert(old_err == nil and (old_meta.bad_lines or 0) == 0, 'Item 3: old save must load cleanly')
  assert(old_st.lessons['1.1'].clears == 1 and (old_st.lessons['1.1'].alone or 0) == 0, 'Item 3: old save clears unchanged')

  reset_save(store)
  print('PASS Beta Part 1 Items 2 & 3: recovery coach + alone/with-help + goal-only + save compat')
end

-- =========================================================================
-- Beta Part 1 Item 4: Lesson 1.5 mixes keys & Boss Phase 3 varies
-- =========================================================================
do
  local drills = require('neoquest.arcade.drills')

  local mixed_1_5 = 0
  for n = 1, 10 do
    local rep = drills.rep('1.5', n, 42)
    local seen = {}
    local distinct = 0
    for i = 1, #rep.solution do
      local ch = rep.solution:sub(i, i)
      if not seen[ch] then
        seen[ch] = true
        distinct = distinct + 1
      end
    end
    if distinct >= 2 then mixed_1_5 = mixed_1_5 + 1 end
    assert(rep.par <= 5, 'Item 4: 1.5 rep ' .. n .. ' par too high for beginner: ' .. rep.par)
  end
  assert(mixed_1_5 >= 4, 'Item 4: Lesson 1.5 must mix keys in at least 4 of 10 reps, got ' .. mixed_1_5)

  local p3_moves = {}
  local p3_move_count = 0
  local p3_multi = 0
  for n = 1, 8 do
    local rep = drills.rep('boss1.3', n, 42)
    local move = rep.solution:match('^(.-)i') or ''
    if not p3_moves[move] then
      p3_moves[move] = true
      p3_move_count = p3_move_count + 1
    end
    if #move >= 2 then p3_multi = p3_multi + 1 end
    assert(rep.par <= 8, 'Item 4: boss1.3 rep ' .. n .. ' par too high for beginner: ' .. rep.par)
  end
  assert(p3_move_count >= 3 and p3_multi >= 2,
    string.format('Item 4: Boss Phase 3 must vary with multi-key moves (got %d distinct, %d multi)', p3_move_count, p3_multi))

  print('PASS Beta Part 1 Item 4: Lesson 1.5 mixed keys + Boss Phase 3 variety')
end

-- =========================================================================
-- Beta Part 1 Item 7: Dashboard keys label, <2 records view, 80x24 [h/l]
-- =========================================================================
do
  local api = vim.api
  local home = require('neoquest.arcade.home')
  local store = require('neoquest.arcade.store')

  local function feed(keys)
    local tc = api.nvim_replace_termcodes(keys, true, false, true)
    api.nvim_feedkeys(tc, 'mx', false)
  end

  local function home_text()
    local b = api.nvim_get_current_buf()
    return table.concat(api.nvim_buf_get_lines(b, 0, -1, false), '\n')
  end

  reset_save(store)
  store.save_round({ lesson = '1.1', ms = 18500, keys = 25, crits = 9, kills = 3, alone = 9, helped = 1, day = '2026-02-10' })

  -- 80x24: must write "25 keys" (not "25k"), show last result (not empty chart), and show [h/l]
  vim.o.columns, vim.o.lines = 80, 24
  home.open({ instant = true })
  local txt80 = home_text()
  assert(txt80:find('25 keys', 1, true), 'Item 7: must write "25 keys" instead of "25k", got:\n' .. txt80)
  assert(not txt80:find('25k', 1, true), 'Item 7: must not write "25k", got:\n' .. txt80)
  assert(txt80:find('Last round:', 1, true) and txt80:find('18.5s', 1, true),
    'Item 7: with 1 record must show last result instead of empty chart, got:\n' .. txt80)
  assert(txt80:find('[h/l]', 1, true), 'Item 7: 80x24 footer must show lesson-switch keys [h/l], got:\n' .. txt80)
  feed('q')

  -- 140x42 with 2 records: shows full charts (not "Last round:")
  store.save_round({ lesson = '1.1', ms = 14200, keys = 22, crits = 10, kills = 4, alone = 10, helped = 0, day = '2026-02-11' })
  vim.o.columns, vim.o.lines = 140, 42
  home.open({ instant = true })
  local txt140 = home_text()
  assert(txt140:find('22 keys', 1, true) and txt140:find('25 keys', 1, true),
    'Item 7: 140x42 must write "keys" for fewest and goal, got:\n' .. txt140)
  assert(txt140:find('Round Time', 1, true) and not txt140:find('Last round:', 1, true),
    'Item 7: with >= 2 records must show trend charts, got:\n' .. txt140)
  feed('q')

  reset_save(store)
  print('PASS Beta Part 1 Item 7: Dashboard keys label, <2 records summary, 80x24 [h/l]')
end
