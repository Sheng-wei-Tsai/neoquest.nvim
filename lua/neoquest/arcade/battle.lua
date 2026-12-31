local M = {}
-- LuaJIT bundled with Neovim 0.9 miscompiles this module (values swap type mid-loop).
if jit and vim.fn.has('nvim-0.10') == 0 then jit.off(true, true) end

local DEFAULT_BOSS_HP = 200
local DEFAULT_BOSS_PHASES = { 130, 65 }

function M.new(kind, phases, hp)
  if kind == 'boss' then
    hp = hp or DEFAULT_BOSS_HP
    local p = {}
    for i, v in ipairs(phases or DEFAULT_BOSS_PHASES) do
      p[i] = v
    end
    return {
      kind = 'boss',
      enemy_hp = hp,
      enemy_max_hp = hp,
      phases = p,
      phase = 1,
      shield = 3,
      max_shield = 3,
      combo = 0,
      crits = 0,
      kills = 0,
      solved_reps = 0,
      total_reps = nil,
      par = 1,
      rep_keys = 0,
      charge_keys = 0,
      charge_limit = 9,
      miss_limit = nil,
      finished = false,
      won = false,
    }
  end

  return {
    kind = 'lesson',
    enemy_hp = 30,
    enemy_max_hp = 30,
    phases = {},
    phase = 1,
    shield = 3,
    max_shield = 3,
    combo = 0,
    crits = 0,
    kills = 0,
    solved_reps = 0,
    total_reps = 10,
    par = 1,
    rep_keys = 0,
    charge_keys = 0,
    charge_limit = nil,
    miss_limit = 8,
    finished = false,
    won = false,
  }
end

function M.start_rep(b, par)
  b.par = math.max(1, math.floor(par or 1))
  b.rep_keys = 0
  b.charge_keys = 0
  if b.kind == 'boss' then
    b.charge_limit = b.par + 8
    b.miss_limit = nil
  else
    b.miss_limit = 2 * b.par + 6
    b.charge_limit = nil
  end
end

local function combo_bonus(combo)
  if combo >= 6 then return 10 end
  if combo >= 3 then return 5 end
  return 0
end

function M.apply(b, ev)
  if b.finished or type(ev) ~= 'table' then
    return {}
  end

  local effects = {}

  if ev.type == 'key' then
    b.rep_keys = b.rep_keys + 1
    if b.kind == 'lesson' then
      if b.rep_keys > b.miss_limit then
        b.combo = 0
        b.shield = math.max(0, b.shield - 1)
        b.rep_keys = 0
        effects[#effects + 1] = { type = 'miss', value = 1 }
        effects[#effects + 1] = { type = 'shield', value = b.shield }
        if b.shield <= 0 then
          b.shield = b.max_shield
          effects[#effects + 1] = { type = 'refill', value = b.shield }
        end
      end
    else
      b.charge_keys = b.charge_keys + 1
      if b.charge_keys >= b.charge_limit then
        b.charge_keys = 0
        b.combo = 0
        b.shield = math.max(0, b.shield - 1)
        effects[#effects + 1] = { type = 'shield', value = b.shield }
        if b.shield <= 0 then
          b.finished = true
          b.won = false
          effects[#effects + 1] = { type = 'lose', value = 0 }
        end
      end
    end
    return effects
  end

  if ev.type == 'solve' then
    local keys = ev.keys ~= nil and ev.keys or b.rep_keys
    local is_crit = (not ev.no_crit) and (keys <= b.par)
    b.combo = b.combo + 1
    local base = is_crit and 15 or 10
    local dmg = base + combo_bonus(b.combo)

    if is_crit then
      b.crits = b.crits + 1
      effects[#effects + 1] = { type = 'crit', value = dmg }
    else
      effects[#effects + 1] = { type = 'hit', value = dmg }
    end

    b.rep_keys = 0
    b.charge_keys = 0
    b.solved_reps = b.solved_reps + 1

    if b.kind == 'lesson' then
      b.enemy_hp = b.enemy_hp - dmg
      if b.enemy_hp <= 0 then
        b.kills = b.kills + 1
        b.enemy_hp = b.enemy_max_hp
        effects[#effects + 1] = { type = 'kill', value = b.kills }
      end
      if b.solved_reps >= b.total_reps then
        b.finished = true
        b.won = true
        effects[#effects + 1] = { type = 'win', value = b.kills }
      end
    else
      local threshold = b.phases[b.phase]
      if threshold and b.enemy_hp > threshold and (b.enemy_hp - dmg) <= threshold then
        b.enemy_hp = threshold
        b.phase = b.phase + 1
        b.shield = math.min(b.max_shield, b.shield + 1)
        effects[#effects + 1] = { type = 'phase', value = b.phase }
      else
        b.enemy_hp = math.max(0, b.enemy_hp - dmg)
        if b.enemy_hp <= 0 then
          b.kills = b.kills + 1
          b.finished = true
          b.won = true
          effects[#effects + 1] = { type = 'kill', value = b.kills }
          effects[#effects + 1] = { type = 'win', value = b.shield }
        end
      end
    end

    return effects
  end

  return effects
end

return M
