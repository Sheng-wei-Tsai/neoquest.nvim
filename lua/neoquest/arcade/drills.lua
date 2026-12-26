local M = {}
-- LuaJIT bundled with Neovim 0.9 miscompiles this module (values swap type mid-loop).
if jit and vim.fn.has('nvim-0.10') == 0 then jit.off(true, true) end

local function make_rng(seed)
  local state = (tonumber(seed) or 1) % 2147483647
  if state <= 0 then state = 1 end
  return function(lo, hi)
    state = (state * 48271) % 2147483647
    if not lo then return state end
    if not hi then return (state % lo) + 1 end
    return lo + (state % (hi - lo + 1))
  end
end

local function hash_str(s)
  local h = 2166136261
  for i = 1, #s do
    h = (h * 16777619 + s:byte(i)) % 2147483647
  end
  return h
end

local function pick(rng, list)
  return list[rng(1, #list)]
end

local SKILL_TO_LESSON = {
  j = '1.1',
  k = '1.1',
  h = '1.2',
  l = '1.2',
  i = '1.3',
  ['<Esc>'] = '1.3',
  w = '1.4',
  b = '1.4',
  e = '1.5',
  W = '1.5',
  B = '1.5',
  E = '1.5',
}

function M.skill_lesson(skill)
  return SKILL_TO_LESSON[skill] or '1.1'
end

M.lessons = {
  {
    id = '1.1',
    name = 'First Steps',
    skills = { 'j', 'k' },
    desc = 'Move down with j and up with k',
    goal_seconds = 20,
    goal_keys = 25,
  },
  {
    id = '1.2',
    name = 'Side Step',
    skills = { 'h', 'l' },
    desc = 'Move left with h and right with l',
    goal_seconds = 25,
    goal_keys = 22,
  },
  {
    id = '1.3',
    name = 'Switch Modes',
    skills = { 'i', '<Esc>' },
    desc = 'Enter Insert mode with i, return with <Esc>',
    goal_seconds = 35,
    goal_keys = 42,
  },
  {
    id = '1.4',
    name = 'Word Hopper',
    skills = { 'w', 'b' },
    desc = 'Jump forward with w and back with b',
    goal_seconds = 30,
    goal_keys = 23,
  },
  {
    id = '1.5',
    name = 'Word Edges',
    skills = { 'e', 'W', 'B', 'E' },
    desc = 'Jump to word ends with e and cross symbols with W B E',
    goal_seconds = 35,
    goal_keys = 23,
  },
}

M.lesson_by_id = {}
for _, ls in ipairs(M.lessons) do
  M.lesson_by_id[ls.id] = ls
end

M.boss = {
  id = 'boss1',
  name = 'Null Wyrm',
  hp = 200,
  phases = { 130, 65 },
  phase_skills = {
    {
      label = 'h j k l',
      skills = { 'h', 'j', 'k', 'l' },
      desc = 'Weak: h j k l (step inside scales)',
    },
    {
      label = 'w b e',
      skills = { 'w', 'b', 'e' },
      desc = 'Weak: w b e (leap across symbols)',
    },
    {
      label = 'i <Esc>',
      skills = { 'i', '<Esc>' },
      desc = 'Weak: i <Esc> (patch wyrm core)',
    },
  },
}

-- =========================================================================
-- Text pools (all original, clean plain English / small code snippets)
-- =========================================================================

local VERTICAL_BLOCKS = {
  {
    'lantern_glow   = 12   # north gate',
    'river_depth    = 24   # stone ford',
    'bridge_span    = 36   # iron arch',
    'tower_height   = 48   # watch post',
    'market_stalls  = 60   # east yard',
    'harbor_ships   = 72   # calm quay',
    'beacon_flame   = 84   # high cliff',
  },
  {
    'camp_north     = "pine_ridge_01"',
    'camp_west      = "moss_creek_02"',
    'camp_south     = "fern_basin_03"',
    'camp_east      = "slate_pass_04"',
    'camp_upper     = "wind_ledge_05"',
    'camp_lower     = "mist_shore_06"',
    'camp_center    = "warm_hearth07"',
  },
  {
    'step_01: gather dry kindling wood',
    'step_02: strike flint near tinder',
    'step_03: shield spark from breeze',
    'step_04: place kettle on iron bar',
    'step_05: pour clear spring water ',
    'step_06: steep wild mint leaves  ',
    'step_07: share warm tea by embers',
  },
}

local GRID_BLOCKS = {
  {
    'north_gate_opens_onto_a_wide_stone_road',
    'brass_lamps_hang_from_every_wooden_post',
    'fresh_bread_cools_near_the_bakery_steps',
    'small_boats_drift_past_the_timber_piers',
    'quiet_owls_perch_high_on_the_bell_tower',
    'clear_stars_shine_over_the_harbor_walls',
  },
  {
    'local_score_table_holds_every_best_time',
    'daily_quest_board_lists_three_new_tasks',
    'guild_forge_heats_clean_bars_of_copper ',
    'scout_boots_leave_crisp_prints_in_frost',
    'watch_bells_chime_twice_at_sunset_hour ',
    'stone_steps_climb_up_to_the_upper_keep ',
  },
  {
    'alpha_01_bravo_02_charlie_03_delta_04_x',
    'ember_11_frost_12_granite_13_haven_14_y',
    'ivory_21_juniper2_kestrel_23_lumen_24_z',
    'maple_31_nectar_3_orchard_33_pearl_34_a',
    'quartz41_ripple_4_saffron_43_thyme_44_b',
    'umber_51_velvet_5_willow__53_zephy_54_c',
  },
}

local WORD_POOL = {
  'amber', 'anvil', 'aspen', 'badge', 'birch', 'blade', 'bloom', 'breeze',
  'brook', 'cairn', 'cedar', 'chalk', 'cinder', 'cliff', 'clover', 'copper',
  'coral', 'crane', 'crest', 'crown', 'dusk', 'elder', 'ember', 'fable',
  'falcon', 'flint', 'forge', 'frost', 'glade', 'gleam', 'glyph', 'grain',
  'grove', 'harbor', 'haven', 'hazel', 'hearth', 'heron', 'ivory', 'jasper',
  'lance', 'larch', 'ledge', 'linen', 'lumen', 'maple', 'marsh', 'meadow',
  'mirth', 'mortar', 'north', 'ochre', 'olive', 'opal', 'orbit', 'otter',
  'pebble', 'perch', 'petal', 'pillar', 'plume', 'prism', 'quail', 'quartz',
  'quill', 'raven', 'ridge', 'ripple', 'river', 'robin', 'rune', 'sable',
  'saffron', 'shard', 'shield', 'shimmer', 'slate', 'spark', 'spire', 'spruce',
  'stone', 'storm', 'swift', 'talon', 'thistle', 'thorn', 'thyme', 'timber',
  'torch', 'trail', 'tulip', 'umber', 'valor', 'vault', 'velvet', 'verge',
  'vigor', 'willow', 'wren', 'zephyr',
}

local PUNCT_WORDS = {
  'src/http.c', 'cfg/app.yml', 'bin/run.sh', 'doc/api.md',
  'lib/ui-2.js', 'pkg/db.go', 'app/grid.ts', 'cmd/cli.rs',
  'var/log.txt', 'etc/net.cfg', 'opt/v3.sh', 'usr/std.h',
  'dev/tty.io', 'tmp/job.pid', 'srv/web.yml', 'mnt/a1.img',
  'tst/ok-1.py', 'tol/fmt.sh', 'spc/r1.md', 'dat/s8.csv',
}

local SCALE_LINES = {
  'wyrmscale_obsidian_corridor_north',
  'wyrmscale_basalt_bastion_westward',
  'wyrmscale_cinder_vault_thresholdx',
  'wyrmscale_granite_archway_central',
  'wyrmscale_ironwood_gallery_passes',
  'wyrmscale_sapphire_sanctum_bottom',
}

-- Edit templates: { before_line, insert_col (0-based), insert_text, after_line, desc_word }
-- Every template has at least 2 chars after insert_col so cursor at insert_col+1 is valid in Normal mode.
local EDIT_1_POOL = {
  { 'hllo world', 1, 'e', 'hello world', 'hello' },
  { 'fire spak now', 8, 'r', 'fire spark now', 'spark' },
  { 'open gte now', 6, 'a', 'open gate now', 'gate' },
  { 'gold con bag', 7, 'i', 'gold coin bag', 'coin' },
  { 'fast rn pace', 6, 'u', 'fast run pace', 'run' },
  { 'iron ky ring', 6, 'e', 'iron key ring', 'key' },
  { 'deep sa mist', 6, 'e', 'deep sea mist', 'sea' },
  { 'calm by tide', 6, 'a', 'calm bay tide', 'bay' },
}

local EDIT_2_CLEAN = {
  { 'vim rks hard', 5, 'oc', 'vim rocks hard', 'rocks' },
  { 'red fme glow', 5, 'la', 'red flame glow', 'flame' },
  { 'ice srm wind', 5, 'to', 'ice storm wind', 'storm' },
  { 'low sde tree', 5, 'ha', 'low shade tree', 'shade' },
  { 'big sne wall', 5, 'to', 'big stone wall', 'stone' },
  { 'dry fnt chip', 5, 'li', 'dry flint chip', 'flint' },
  { 'top cst peak', 5, 're', 'top crest peak', 'crest' },
  { 'dim spk light', 6, 'ar', 'dim spark light', 'spark' },
}

local BOSS_EDIT_POOL = {
  { 'shield_core = "rdy"', 16, 'ea', 'shield_core = "ready"', 'ready' },
  { 'wyrm_ward   = "actve"', 18, 'i', 'wyrm_ward   = "active"', 'active' },
  { 'rune_seal   = "slid"', 16, 'o', 'rune_seal   = "solid"', 'solid' },
  { 'gate_lock   = "fxed"', 16, 'i', 'gate_lock   = "fixed"', 'fixed' },
  { 'flame_key   = "opn"', 17, 'e', 'flame_key   = "open"', 'open' },
  { 'spell_tag   = "sfe"', 16, 'a', 'spell_tag   = "safe"', 'safe' },
  { 'blade_vow   = "tre"', 17, 'u', 'blade_vow   = "true"', 'true' },
  { 'hearth_id   = "wrm"', 16, 'a', 'hearth_id   = "warm"', 'warm' },
}

for _, pool in ipairs({ EDIT_1_POOL, EDIT_2_CLEAN, BOSS_EDIT_POOL }) do
  for _, tpl in ipairs(pool) do
    local before, col, ins, after = tpl[1], tpl[2], tpl[3], tpl[4]
    assert(col >= 0 and col + 1 < #before, 'edit col out of safe Normal-mode range: ' .. before)
    assert(before:sub(1, col) .. ins .. before:sub(col + 1) == after,
      'edit template mismatch: ' .. before .. ' + ' .. ins .. ' != ' .. after)
  end
end

local function copy_lines(t)
  local out = {}
  for i = 1, #t do out[i] = t[i] end
  return out
end

-- Formats a string of normal-mode motion keys (e.g. "jll", "kkhh", "we")
-- into literal counted steps ("j (1x), l (2x)", "k (2x), h (2x)", "w (1x), e (1x)").
local function format_move_steps(move_str)
  if type(move_str) ~= 'string' or #move_str == 0 then return '' end
  local parts = {}
  local i = 1
  while i <= #move_str do
    local ch = move_str:sub(i, i)
    local j = i + 1
    while j <= #move_str and move_str:sub(j, j) == ch do
      j = j + 1
    end
    local cnt = j - i
    parts[#parts + 1] = string.format('%s (%dx)', ch, cnt)
    i = j
  end
  return table.concat(parts, ', ')
end

local function make_word_lines(rng, num_lines, words_per_line)
  local lines = {}
  local starts = {}
  local ends = {}
  for r = 1, num_lines do
    local parts, st, en = {}, {}, {}
    local col = 0
    for w = 1, words_per_line do
      local word = pick(rng, WORD_POOL)
      st[w] = col
      en[w] = col + #word - 1
      parts[w] = word
      col = col + #word + 1
    end
    lines[r] = table.concat(parts, ' ')
    starts[r] = st
    ends[r] = en
  end
  return lines, starts, ends
end

local function make_punct_lines(rng, num_lines, words_per_line)
  local lines = {}
  local starts = {}
  local ends = {}
  for r = 1, num_lines do
    local parts, st, en = {}, {}, {}
    local col = 0
    for w = 1, words_per_line do
      local word = pick(rng, PUNCT_WORDS)
      st[w] = col
      en[w] = col + #word - 1
      parts[w] = word
      col = col + #word + 1
    end
    lines[r] = table.concat(parts, ' ')
    starts[r] = st
    ends[r] = en
  end
  return lines, starts, ends
end

-- =========================================================================
-- Lesson 1.1: First Steps (j, k)
-- =========================================================================
local SPEC_1_1 = {
  { dir = 'j', dist = 1 },
  { dir = 'j', dist = 2 },
  { dir = 'j', dist = 3 },
  { dir = 'k', dist = 1 },
  { dir = 'k', dist = 2 },
  { dir = 'k', dist = 3 },
  { dir = 'mix', dist = 2 },
  { dir = 'mix', dist = 3 },
  { dir = 'mix', dist = 4 },
  { dir = 'mix', dist = 4 },
}

local function gen_1_1(n, rng, force_skill)
  local slot = SPEC_1_1[((n - 1) % #SPEC_1_1) + 1]
  local dir = force_skill or slot.dir
  if dir == 'mix' then
    dir = (rng(1, 2) == 1) and 'j' or 'k'
  end
  local dist = slot.dist
  local lines = copy_lines(pick(rng, VERTICAL_BLOCKS))
  local num = #lines
  local start_r, target_r
  if dir == 'j' then
    start_r = rng(1, num - dist)
    target_r = start_r + dist
  else
    start_r = rng(1 + dist, num)
    target_r = start_r - dist
  end

  local valid_cols = {}
  for c = 2, 16 do
    local ch_t = lines[target_r]:sub(c + 1, c + 1)
    local ch_s = lines[start_r]:sub(c + 1, c + 1)
    if ch_t ~= '' and ch_t ~= ' ' and ch_s ~= '' and ch_s ~= ' ' then
      valid_cols[#valid_cols + 1] = c
    end
  end
  local col = #valid_cols > 0 and pick(rng, valid_cols) or rng(2, 10)

  local sol = string.rep(dir, dist)
  local word_dir = (dir == 'j') and 'down' or 'up'
  local ch = lines[target_r]:sub(col + 1, col + 1)

  return {
    lines = lines,
    cursor = { start_r, col },
    goal = { cursor = { target_r, col } },
    mode = 'n',
    skill = dir,
    par = dist,
    solution = sol,
    coach = string.format('Press %s to move %s to "%s" on line %d.', format_move_steps(sol), word_dir, ch, target_r),
  }
end

-- =========================================================================
-- Lesson 1.2: Side Step (h, l)
-- =========================================================================
local SPEC_1_2 = {
  { hdir = 'l', hd = 1, vd = 0 },
  { hdir = 'l', hd = 2, vd = 0 },
  { hdir = 'l', hd = 3, vd = 0 },
  { hdir = 'h', hd = 1, vd = 0 },
  { hdir = 'h', hd = 2, vd = 0 },
  { hdir = 'h', hd = 3, vd = 0 },
  { hdir = 'l', hd = 1, vd = 1 },
  { hdir = 'h', hd = 1, vd = 1 },
  { hdir = 'l', hd = 2, vd = 1 },
  { hdir = 'h', hd = 2, vd = 1 },
}

local function gen_1_2(n, rng, force_skill)
  local slot = SPEC_1_2[((n - 1) % #SPEC_1_2) + 1]
  local hdir = force_skill or slot.hdir
  local hd = slot.hd
  local vd = slot.vd
  local lines = copy_lines(pick(rng, GRID_BLOCKS))
  local num = #lines

  local start_r, target_r, vdir
  if vd == 0 then
    start_r = rng(1, num)
    target_r = start_r
    vdir = ''
  else
    if rng(1, 2) == 1 then
      start_r = rng(1, num - vd)
      target_r = start_r + vd
      vdir = 'j'
    else
      start_r = rng(1 + vd, num)
      target_r = start_r - vd
      vdir = 'k'
    end
  end

  local start_c, target_c
  if hdir == 'l' then
    start_c = rng(4, 24)
    target_c = start_c + hd
  else
    start_c = rng(8, 28)
    target_c = start_c - hd
  end

  local sol = string.rep(vdir, vd) .. string.rep(hdir, hd)
  local par = vd + hd
  local ch = lines[target_r]:sub(target_c + 1, target_c + 1)
  local hword = (hdir == 'l') and 'right' or 'left'
  local coach
  if vd == 0 then
    coach = string.format('Press %s to step %s to "%s" at col %d.', format_move_steps(sol), hword, ch, target_c + 1)
  else
    coach = string.format('Press %s to reach "%s" (L%d, C%d).', format_move_steps(sol), ch, target_r, target_c + 1)
  end

  return {
    lines = lines,
    cursor = { start_r, start_c },
    goal = { cursor = { target_r, target_c } },
    mode = 'n',
    skill = hdir,
    par = par,
    solution = sol,
    coach = coach,
  }
end

-- =========================================================================
-- Lesson 1.3: Switch Modes (i, <Esc>)
-- =========================================================================
local SPEC_1_3 = {
  { chars = 1, move = '', skill = 'i' },
  { chars = 1, move = '', skill = 'i' },
  { chars = 2, move = '', skill = 'i' },
  { chars = 2, move = '', skill = '<Esc>' },
  { chars = 1, move = 'j', skill = 'i' },
  { chars = 1, move = 'k', skill = '<Esc>' },
  { chars = 2, move = 'j', skill = 'i' },
  { chars = 1, move = 'h', skill = '<Esc>' },
  { chars = 2, move = 'k', skill = 'i' },
  { chars = 2, move = 'jh', skill = '<Esc>' },
}

local function gen_1_3(n, rng, force_skill)
  local slot = SPEC_1_3[((n - 1) % #SPEC_1_3) + 1]
  local tpl = (slot.chars == 1) and pick(rng, EDIT_1_POOL) or pick(rng, EDIT_2_CLEAN)
  local before_line, ins_col, ins_text, after_line, word = tpl[1], tpl[2], tpl[3], tpl[4], tpl[5]

  local lines = {
    '-- Fix the marked line --',
    'note_a: keep calm and steady',
    before_line,
    'note_b: press Esc when done ',
  }
  local goal_lines = copy_lines(lines)
  goal_lines[3] = after_line

  local start_r, start_c = 3, ins_col
  if slot.move == 'j' then
    start_r = 2
  elseif slot.move == 'k' then
    start_r = 4
  elseif slot.move == 'h' then
    start_c = ins_col + 1
  elseif slot.move == 'jh' then
    start_r = 2
    start_c = ins_col + 1
  end

  local sol = slot.move .. 'i' .. ins_text .. '<Esc>'
  local par = #slot.move + 1 + #ins_text + 1
  local coach
  if slot.move == '' then
    coach = string.format('Press i, type "%s", then <Esc> to form "%s".', ins_text, word)
  else
    coach = string.format('Press %s, i, type "%s", then <Esc> for "%s".', format_move_steps(slot.move), ins_text, word)
  end

  return {
    lines = lines,
    cursor = { start_r, start_c },
    goal = { lines = goal_lines },
    mark = { 3, ins_col },
    mode = 'n',
    skill = force_skill or slot.skill,
    par = par,
    solution = sol,
    coach = coach,
  }
end

-- =========================================================================
-- Lesson 1.4: Word Hopper (w, b)
-- =========================================================================
local SPEC_1_4 = {
  { dir = 'w', dist = 1, v = 0 },
  { dir = 'w', dist = 2, v = 0 },
  { dir = 'w', dist = 3, v = 0 },
  { dir = 'b', dist = 1, v = 0 },
  { dir = 'b', dist = 2, v = 0 },
  { dir = 'b', dist = 3, v = 0 },
  { dir = 'mix', dist = 2, v = 0 },
  { dir = 'mix', dist = 3, v = 0 },
  { dir = 'w', dist = 2, v = 1 },
  { dir = 'b', dist = 2, v = -1 },
}

local function gen_1_4(n, rng, force_skill)
  local slot = SPEC_1_4[((n - 1) % #SPEC_1_4) + 1]
  local dir = force_skill or slot.dir
  if dir == 'mix' then
    dir = (rng(1, 2) == 1) and 'w' or 'b'
  end
  local dist = slot.dist
  local v = force_skill and 0 or slot.v

  local lines, starts = make_word_lines(rng, 5, 6)
  local start_r, target_r, start_c, target_c, sol, par

  if v == 0 then
    start_r = rng(1, 5)
    target_r = start_r
    if dir == 'w' then
      local wi = rng(1, 6 - dist)
      start_c = starts[start_r][wi]
      target_c = starts[target_r][wi + dist]
    else
      local wi = rng(1 + dist, 6)
      start_c = starts[start_r][wi]
      target_c = starts[target_r][wi - dist]
    end
    sol = string.rep(dir, dist)
    par = dist
  elseif v == 1 then
    -- Down 1 line from col 0, then w*dist
    start_r = rng(1, 4)
    target_r = start_r + 1
    start_c = 0
    target_c = starts[target_r][1 + dist]
    sol = 'j' .. string.rep('w', dist)
    par = 1 + dist
  else
    -- Up 1 line from aligned column at word 5, then b*dist
    -- Make words 1..4 on start_r and target_r have identical prefix lengths so k lands on word 5 start!
    target_r = rng(1, 4)
    start_r = target_r + 1
    local prefix = lines[target_r]:sub(1, starts[target_r][5])
    local tail = pick(rng, WORD_POOL) .. ' ' .. pick(rng, WORD_POOL)
    lines[start_r] = prefix .. tail
    start_c = starts[target_r][5]
    target_c = starts[target_r][5 - dist]
    sol = 'k' .. string.rep('b', dist)
    par = 1 + dist
  end

  local target_word = lines[target_r]:sub(target_c + 1):match('^%a+') or ''
  local coach
  if v == 0 then
    coach = string.format('Press %s to land on "%s" (line %d).', format_move_steps(sol), target_word, target_r)
  else
    coach = string.format('Press %s to reach "%s" (line %d).', format_move_steps(sol), target_word, target_r)
  end

  return {
    lines = lines,
    cursor = { start_r, start_c },
    goal = { cursor = { target_r, target_c } },
    mode = 'n',
    skill = dir,
    par = par,
    solution = sol,
    coach = coach,
  }
end

-- =========================================================================
-- Lesson 1.5: Word Edges (e, W, B, E)
-- =========================================================================
local SPEC_1_5 = {
  { kind = 'e',   dist = 1, skill = 'e' },
  { kind = 'W',   dist = 2, skill = 'W' },
  { kind = 'B',   dist = 2, skill = 'B' },
  { kind = 'E',   dist = 2, skill = 'E' },
  { kind = 'We',  dist = 1, skill = 'W' },
  { kind = 'Be',  dist = 1, skill = 'B' },
  { kind = 'jWW', dist = 2, skill = 'W' },
  { kind = 'kEE', dist = 2, skill = 'E' },
  { kind = 'WWe', dist = 2, skill = 'e' },
  { kind = 'BBe', dist = 2, skill = 'e' },
}

local function gen_1_5(n, rng, force_skill)
  local slot = SPEC_1_5[((n - 1) % #SPEC_1_5) + 1]
  local kind = force_skill or slot.kind
  local skill = force_skill or slot.skill
  local dist = force_skill and (((n - 1) % 3) + 1) or slot.dist

  local lines, starts, ends
  local start_r, target_r, start_c, target_c, sol, par

  if kind == 'e' then
    lines, starts, ends = make_word_lines(rng, 5, 6)
    start_r = rng(1, 5)
    target_r = start_r
    local wi = rng(1, 5 - dist)
    start_c = starts[start_r][wi]
    target_c = ends[start_r][wi + dist - 1]
    sol = string.rep('e', dist)
    par = dist
  elseif kind == 'W' or kind == 'B' or kind == 'E' then
    lines, starts, ends = make_punct_lines(rng, 4, 5)
    start_r = rng(1, 4)
    target_r = start_r
    if kind == 'W' then
      local wi = rng(1, 4 - dist)
      start_c = starts[start_r][wi]
      target_c = starts[start_r][wi + dist]
    elseif kind == 'B' then
      local wi = rng(1 + dist, 4)
      start_c = starts[start_r][wi]
      target_c = starts[start_r][wi - dist]
    else -- 'E'
      local wi = rng(1, 5 - dist)
      start_c = starts[start_r][wi]
      target_c = ends[start_r][wi + dist - 1]
    end
    sol = string.rep(kind, dist)
    par = dist
  elseif kind == 'We' or kind == 'WWe' then
    lines, starts, ends = make_punct_lines(rng, 4, 5)
    start_r = rng(1, 4)
    target_r = start_r
    local wi = rng(1, 4 - dist)
    start_c = starts[start_r][wi]
    target_c = starts[start_r][wi + dist] + 2
    sol = string.rep('W', dist) .. 'e'
    par = dist + 1
  elseif kind == 'Be' or kind == 'BBe' then
    lines, starts, ends = make_punct_lines(rng, 4, 5)
    start_r = rng(1, 4)
    target_r = start_r
    local wi = rng(1 + dist, 4)
    start_c = starts[start_r][wi]
    target_c = starts[start_r][wi - dist] + 2
    sol = string.rep('B', dist) .. 'e'
    par = dist + 1
  elseif kind == 'jWW' then
    lines, starts, ends = make_punct_lines(rng, 4, 5)
    start_r = rng(1, 3)
    target_r = start_r + 1
    start_c = 0
    target_c = starts[target_r][1 + dist]
    sol = 'j' .. string.rep('W', dist)
    par = 1 + dist
  else -- 'kEE'
    lines, starts, ends = make_punct_lines(rng, 4, 5)
    target_r = rng(1, 3)
    start_r = target_r + 1
    start_c = 0
    target_c = ends[target_r][dist]
    sol = 'k' .. string.rep('E', dist)
    par = 1 + dist
  end

  local ch = lines[target_r]:sub(target_c + 1, target_c + 1)

  return {
    lines = lines,
    cursor = { start_r, start_c },
    goal = { cursor = { target_r, target_c } },
    mode = 'n',
    skill = skill,
    par = par,
    solution = sol,
    coach = string.format('Press %s to reach "%s" (L%d, C%d).', format_move_steps(sol), ch, target_r, target_c + 1),
  }
end

-- =========================================================================
-- Boss 1: Null Wyrm (Phases 1, 2, 3)
-- =========================================================================
local function gen_boss_p1(n, rng)
  local lines = copy_lines(SCALE_LINES)
  local num = #lines
  local vd = ((n - 1) % 2) + 1 -- 1 or 2
  local hd = (n % 2) + 1       -- 2 or 1 (so vd + hd = 3, or 4)
  if n % 3 == 0 then vd, hd = 2, 2 end

  local vdir = (rng(1, 2) == 1) and 'j' or 'k'
  local hdir = (rng(1, 2) == 1) and 'l' or 'h'

  local start_r, target_r
  if vdir == 'j' then
    start_r = rng(1, num - vd)
    target_r = start_r + vd
  else
    start_r = rng(1 + vd, num)
    target_r = start_r - vd
  end

  local start_c, target_c
  if hdir == 'l' then
    start_c = rng(6, 18)
    target_c = start_c + hd
  else
    start_c = rng(10, 24)
    target_c = start_c - hd
  end

  local sol = string.rep(vdir, vd) .. string.rep(hdir, hd)
  local par = vd + hd
  local ch = lines[target_r]:sub(target_c + 1, target_c + 1)

  return {
    lines = lines,
    cursor = { start_r, start_c },
    goal = { cursor = { target_r, target_c } },
    mode = 'n',
    skill = (n % 2 == 0) and vdir or hdir,
    par = par,
    solution = sol,
    coach = string.format('P1: Press %s to hit "%s" (L%d, C%d).', format_move_steps(sol), ch, target_r, target_c + 1),
  }
end

local P2_SEPS = { '.', ':', '/', '-' }

local function make_compound_lines(rng, num_lines, words_per_line)
  local lines, starts, ends = {}, {}, {}
  for r = 1, num_lines do
    local parts, st, en = {}, {}, {}
    local col = 0
    for w = 1, words_per_line do
      local word = pick(rng, WORD_POOL)
      -- Guarantee >= 5 chars so h/l can never rival w/b/e
      while #word < 5 do
        word = pick(rng, WORD_POOL)
      end
      st[w] = col
      en[w] = col + #word - 1
      parts[#parts + 1] = word
      col = col + #word
      if w < words_per_line then
        parts[#parts + 1] = pick(rng, P2_SEPS)
        col = col + 1
      end
    end
    lines[r] = table.concat(parts)
    starts[r] = st
    ends[r] = en
  end
  return lines, starts, ends
end

local function gen_boss_p2(n, rng)
  -- Compound punctuated identifiers with NO spaces: entire line is a single WORD,
  -- so W/B/E only reach line start/end and can NEVER solve interior targets at par.
  local lines, starts, ends = make_compound_lines(rng, 5, 6)
  local r = rng(1, 5)
  local kind = ((n - 1) % 3) + 1
  local skill, start_c, target_c, sol, par

  if kind == 1 then
    -- 'w': jump across punctuation to interior word start (words 3 or 4)
    skill = 'w'
    local wi = rng(2, 3) -- 2->3 or 3->4 (always >= 2 words from both line edges)
    start_c = starts[r][wi]
    target_c = starts[r][wi + 1]
    sol = 'ww'
    par = 2
  elseif kind == 2 then
    -- 'b': jump back across punctuation to interior word start (words 3 or 4)
    skill = 'b'
    local wi = rng(4, 5) -- 4->3 or 5->4 (target is word 3 or 4, far from col 0 & line end)
    start_c = starts[r][wi]
    target_c = starts[r][wi - 1]
    sol = 'bb'
    par = 2
  else
    -- 'e': jump across punctuation to interior word end (end of word 3 or 4)
    skill = 'e'
    local wi = rng(2, 3) -- 2->end(3) or 3->end(4) via w (to punct) + e (to word end)
    start_c = starts[r][wi]
    target_c = ends[r][wi + 1]
    sol = 'we'
    par = 2
  end

  local ch = lines[r]:sub(target_c + 1, target_c + 1)
  local coach = string.format('P2: Press %s to reach "%s" (line %d).', format_move_steps(sol), ch, r)
  return {
    lines = lines,
    cursor = { r, start_c },
    goal = { cursor = { r, target_c } },
    mode = 'n',
    skill = skill,
    par = par,
    solution = sol,
    coach = coach,
  }
end

local function gen_boss_p3(n, rng)
  local tpl = BOSS_EDIT_POOL[((n - 1 + rng(0, #BOSS_EDIT_POOL - 1)) % #BOSS_EDIT_POOL) + 1]
  local before_line, ins_col, ins_text, after_line, word = tpl[1], tpl[2], tpl[3], tpl[4], tpl[5]

  local variant = ((n - 1) % 4) + 1
  local lines, target_r, start_r, start_c, move

  if variant == 1 then
    target_r = 3
    lines = {
      '-- Null Wyrm Core Seal --',
      'phase_three = "active_seal"',
      before_line,
      'wyrm_status = "vulnerable!"',
      'ward_matrix = "calibrated"',
    }
    start_r, start_c = 2, ins_col - 1
    move = 'jl'
  elseif variant == 2 then
    target_r = 3
    lines = {
      '-- Null Wyrm Core Seal --',
      'phase_three = "active_seal"',
      before_line,
      'wyrm_status = "vulnerable!"',
      'ward_matrix = "calibrated"',
    }
    start_r, start_c = 4, ins_col + 1
    move = 'kh'
  elseif variant == 3 then
    target_r = 4
    lines = {
      '-- Null Wyrm Core Seal --',
      'phase_three = "active_seal"',
      'ward_matrix = "calibrated"',
      before_line,
      'wyrm_status = "vulnerable!"',
    }
    start_r, start_c = 2, ins_col - 1
    move = 'jjl'
  else
    target_r = 2
    lines = {
      '-- Null Wyrm Core Seal --',
      before_line,
      'phase_three = "active_seal"',
      'wyrm_status = "vulnerable!"',
      'ward_matrix = "calibrated"',
    }
    start_r, start_c = 2, ins_col - 3
    move = 'lll'
  end

  local goal_lines = copy_lines(lines)
  goal_lines[target_r] = after_line

  local sol = move .. 'i' .. ins_text .. '<Esc>'
  local par = #move + 1 + #ins_text + 1
  local coach = string.format('P3: Press %s, i, type "%s", then <Esc> for "%s".',
    format_move_steps(move), ins_text, word)

  return {
    lines = lines,
    cursor = { start_r, start_c },
    goal = { lines = goal_lines },
    mark = { target_r, ins_col },
    mode = 'n',
    skill = (n % 2 == 0) and '<Esc>' or 'i',
    par = par,
    solution = sol,
    coach = coach,
  }
end

-- =========================================================================
-- Public rep dispatcher
-- =========================================================================
function M.rep(source_id, n, seed, phase)
  local idx = math.max(1, math.floor(n or 1))
  local mixed_seed = (tonumber(seed) or 1) * 131 + idx * 977 + hash_str(tostring(source_id))
  local rng = make_rng(mixed_seed)

  if source_id == '1.1' then
    return gen_1_1(idx, rng)
  elseif source_id == '1.2' then
    return gen_1_2(idx, rng)
  elseif source_id == '1.3' then
    return gen_1_3(idx, rng)
  elseif source_id == '1.4' then
    return gen_1_4(idx, rng)
  elseif source_id == '1.5' then
    return gen_1_5(idx, rng)
  elseif source_id == 'boss1.1' or (source_id == 'boss1' and (phase == 1 or (not phase and ((idx - 1) % 3) == 0))) then
    return gen_boss_p1(idx, rng)
  elseif source_id == 'boss1.2' or (source_id == 'boss1' and (phase == 2 or (not phase and ((idx - 1) % 3) == 1))) then
    return gen_boss_p2(idx, rng)
  elseif source_id == 'boss1.3' or (source_id == 'boss1' and (phase == 3 or (not phase and ((idx - 1) % 3) == 2))) then
    return gen_boss_p3(idx, rng)
  end

  -- Support skill-focused drills (used by Dashboard weak-spot practice)
  local skill = tostring(source_id):gsub('^skill:', '')
  if skill == 'j' or skill == 'k' then
    return gen_1_1(idx, rng, skill)
  elseif skill == 'h' or skill == 'l' then
    return gen_1_2(idx, rng, skill)
  elseif skill == 'i' or skill == '<Esc>' then
    return gen_1_3(idx, rng, skill)
  elseif skill == 'w' or skill == 'b' then
    return gen_1_4(idx, rng, skill)
  elseif skill == 'e' or skill == 'W' or skill == 'B' or skill == 'E' then
    return gen_1_5(idx, rng, skill)
  end

  error('Unknown drill source: ' .. tostring(source_id))
end

return M
