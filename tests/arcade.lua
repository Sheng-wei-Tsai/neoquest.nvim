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

  -- 7) 200 seeds of every lesson and boss phase: official solution works in real Neovim
  --    AND BFS over movement reps proves no shorter solution exists using keys taught so far.
  local taught_by_source = {
    ['1.1'] = { 'j', 'k' },
    ['1.2'] = { 'j', 'k', 'h', 'l' },
    ['1.4'] = { 'j', 'k', 'h', 'l', 'w', 'b' },
    ['1.5'] = { 'j', 'k', 'h', 'l', 'w', 'b', 'e', 'W', 'B', 'E' },
    ['boss1.1'] = { 'j', 'k', 'h', 'l', 'w', 'b', 'e', 'W', 'B', 'E' },
    ['boss1.2'] = { 'j', 'k', 'h', 'l', 'w', 'b', 'e', 'W', 'B', 'E' },
  }

  local sources = { '1.1', '1.2', '1.3', '1.4', '1.5', 'boss1.1', 'boss1.2', 'boss1.3' }
  for _, src in ipairs(sources) do
    for seed = 1, 200 do
      local n = ((seed - 1) % 10) + 1
      local rep = drills.rep(src, n, seed)
      assert(rep.coach and #rep.coach > 0, src .. ' missing coach')
      assert(rep.skill and #rep.skill > 0, src .. ' missing skill')
      run_solution_in_nvim(rep)

      -- BFS check on movement reps across all 200 seeds
      if taught_by_source[src] and rep.goal.cursor then
        local shorter = bfs_shortest_motion(rep, taught_by_source[src], rep.par - 1)
        assert(shorter == nil,
          string.format('%s n=%d seed=%d: found shorter %q < par %d (sol=%q)',
            src, n, seed, tostring(shorter), rep.par, rep.solution))
      end
    end
  end

  -- 8) Boss phase weak-spot verification:
  --    Phase 1: w/b/e/W/B/E alone cannot solve in <= par keys; requires h/j/k/l
  --    Phase 2: h/j/k/l alone cannot solve in <= par keys; requires w/b/e
  --    Phase 3: requires i and <Esc> (goal.lines differs from start lines)
  for seed = 1, 20 do
    local p1 = drills.rep('boss1.1', ((seed - 1) % 10) + 1, seed)
    assert(p1.solution:match('^[hjkl]+$'), 'boss1.1 solution must use hjkl: ' .. p1.solution)
    local alt1 = bfs_shortest_motion(p1, { 'w', 'b', 'e', 'W', 'B', 'E' }, p1.par)
    assert(alt1 == nil, 'boss1.1 solved without hjkl: ' .. tostring(alt1))

    local p2 = drills.rep('boss1.2', ((seed - 1) % 10) + 1, seed)
    assert(p2.solution:match('[wbe]'), 'boss1.2 solution must use w/b/e: ' .. p2.solution)
    local alt2 = bfs_shortest_motion(p2, { 'h', 'j', 'k', 'l' }, p2.par)
    assert(alt2 == nil, 'boss1.2 solved with only hjkl in <= par: ' .. tostring(alt2))

    local p3 = drills.rep('boss1.3', ((seed - 1) % 10) + 1, seed)
    assert(p3.goal.lines ~= nil, 'boss1.3 must be a text edit goal')
    assert(p3.solution:find('i', 1, true) and p3.solution:find('<Esc>', 1, true),
      'boss1.3 solution must use i and <Esc>: ' .. p3.solution)
  end

  print('PASS Task 3: battle rules, 200-seed real Neovim solutions, BFS optimality & boss phases')
end
