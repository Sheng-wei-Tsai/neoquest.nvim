local M = {}
local api, fn, uv = vim.api, vim.fn, vim.uv or vim.loop
local NS = api.nvim_create_namespace('neoquest_learn')
local SAVE_PATH = fn.stdpath('data') .. '/neoquest_learn.json'
local RANKS = { { 0, 'Novice' }, { 300, 'Apprentice' }, { 700, 'Scripter' }, { 1200, 'Artisan' }, { 1800, 'Architect' }, { 2400, 'Grandmaster' } }
local active = nil

local function trim(s) return tostring(s or ''):gsub('^%s+', ''):gsub('%s+$', '') end
local function today_str() return os.date('%Y-%m-%d') end

local function date_ts(s)
  local y, m, d = (s or ''):match('^(%d%d%d%d)%-(%d%d)%-(%d%d)$')
  return y and os.time({ year = tonumber(y), month = tonumber(m), day = tonumber(d), hour = 12 }) or nil
end

local function day_diff(a, b)
  local ta, tb = date_ts(a), date_ts(b)
  return (ta and tb) and math.floor((tb - ta) / 86400 + 0.5) or 999
end

local function default_state(corrupt)
  return {
    version = 1, xp = 0, completed = {}, streak = 0, best_streak = 0,
    last_day = '', daily_done = '', mistakes = 0, perfects = 0, corrupt = corrupt or false,
  }
end

local function load_state()
  local stat = uv.fs_stat(SAVE_PATH)
  if not stat then return default_state(false) end
  if stat.type ~= 'file' or stat.size > 65536 then return default_state(true) end
  local fd = uv.fs_open(SAVE_PATH, 'r', 420)
  if not fd then return default_state(true) end
  local raw = uv.fs_read(fd, stat.size, 0)
  uv.fs_close(fd)
  if type(raw) ~= 'string' or raw == '' then return default_state(true) end
  local ok, data = pcall(vim.json.decode, raw)
  if not ok or type(data) ~= 'table' or data.version ~= 1 or type(data.xp) ~= 'number' or type(data.completed) ~= 'table' then
    return default_state(true)
  end
  local st = default_state(false)
  st.original = raw
  if data.forge ~= nil and not require('neoquest.forge').valid(data.forge) then
    return default_state(true)
  end
  st.forge = data.forge
  st.xp = math.max(0, math.floor(data.xp))
  st.streak = type(data.streak) == 'number' and math.max(0, math.floor(data.streak)) or 0
  st.best_streak = type(data.best_streak) == 'number' and math.max(st.streak, math.floor(data.best_streak)) or st.streak
  st.last_day = type(data.last_day) == 'string' and data.last_day or ''
  if day_diff(st.last_day, today_str()) > 1 then st.streak = 0 end
  st.daily_done = type(data.daily_done) == 'string' and data.daily_done or ''
  st.mistakes = type(data.mistakes) == 'number' and math.max(0, math.floor(data.mistakes)) or 0
  st.perfects = type(data.perfects) == 'number' and math.max(0, math.floor(data.perfects)) or 0
  for k, v in pairs(data.completed) do
    if v == true then st.completed[tostring(k)] = true elseif type(v) == 'number' then st.completed[tostring(v)] = true end
  end
  return st
end

local function write_state(st)
  if st.corrupt then return false end
  local dir = fn.fnamemodify(SAVE_PATH, ':h')
  if fn.isdirectory(dir) == 0 then fn.mkdir(dir, 'p') end
  local comp = next(st.completed) and st.completed or vim.empty_dict()
  local ok, payload = pcall(vim.json.encode, {
    version = 1, xp = st.xp, completed = comp, forge = st.forge, streak = st.streak, best_streak = st.best_streak,
    last_day = st.last_day, daily_done = st.daily_done, mistakes = st.mistakes, perfects = st.perfects,
  })
  if not ok then return false end
  local previous = load_state()
  if previous.corrupt or previous.original ~= st.original then return false end
  local fd, tmp = uv.fs_mkstemp(SAVE_PATH .. '.XXXXXX')
  if not fd then return false end
  local wok = uv.fs_write(fd, payload, 0)
  local synced = uv.fs_fsync(fd)
  uv.fs_close(fd)
  if wok ~= #payload or not synced then uv.fs_unlink(tmp); return false end
  local rok = uv.fs_rename(tmp, SAVE_PATH)
  if not rok then uv.fs_unlink(tmp); return false end
  st.original = payload
  return true
end

local function save_state(st)
  if st.corrupt then return end
  local ok, saved = pcall(write_state, st)
  st.unsaved = not (ok and saved)
end

local function is_done(st, i) return st.completed[tostring(i)] == true end
local function is_unlocked(st, i) return i == 1 or is_done(st, i - 1) end

local function completed_count(st, n)
  local c = 0
  for i = 1, n do if is_done(st, i) then c = c + 1 end end
  return c
end

local function next_uncompleted(st, n)
  for i = 1, n do if is_unlocked(st, i) and not is_done(st, i) then return i end end
  return n
end

local function rank_info(xp)
  local cur, nxt = RANKS[1][2], nil
  for i, r in ipairs(RANKS) do
    if xp >= r[1] then cur = r[2]; nxt = RANKS[i + 1] end
  end
  return cur, nxt
end

local function touch_streak(st)
  local today = today_str()
  if st.last_day == today then return end
  st.streak = (st.last_day ~= '' and day_diff(st.last_day, today) == 1) and (st.streak + 1) or 1
  st.last_day = today
  if st.streak > st.best_streak then st.best_streak = st.streak end
end

local function daily_indices(st, lessons)
  local unlocked = {}
  for i = 1, #lessons do if is_unlocked(st, i) then unlocked[#unlocked + 1] = i end end
  local n = #unlocked
  if n == 0 then return {} end
  local seed = math.floor((date_ts(today_str()) or os.time()) / 86400)
  local count, pick, used = math.min(3, n), {}, {}
  local step = n > 1 and ((seed % (n - 1)) + 1) or 1
  local pos = (seed % n) + 1
  while #pick < count do
    while used[pos] do pos = (pos % n) + 1 end
    used[pos] = true
    pick[#pick + 1] = unlocked[pos]
    pos = ((pos - 1 + step) % n) + 1
  end
  return pick
end

local function setup_hl()
  local defs = {
    NeoQuestBorder = { fg = '#5c6a72', ctermfg = 244 },
    NeoQuestTitle = { fg = '#7aa2f7', ctermfg = 111, bold = true },
    NeoQuestAccent = { fg = '#bb9af7', ctermfg = 177, bold = true },
    NeoQuestGood = { fg = '#9ece6a', ctermfg = 149, bold = true },
    NeoQuestWarn = { fg = '#e0af68', ctermfg = 179, bold = true },
    NeoQuestErr = { fg = '#f7768e', ctermfg = 204, bold = true },
    NeoQuestDim = { fg = '#6b7394', ctermfg = 242 },
    NeoQuestKey = { fg = '#7dcfff', ctermfg = 117, bold = true },
    NeoQuestRelic = { fg = '#ff9e64', ctermfg = 215, bold = true },
    NeoQuestSel = { fg = '#c0caf5', bg = '#283457', ctermfg = 255, ctermbg = 24, bold = true },
  }
  for k, v in pairs(defs) do api.nvim_set_hl(0, k, v) end
end

local function clip_w(s, w)
  if fn.strdisplaywidth(s) <= w then return s end
  local out, n = '', fn.strchars(s)
  for i = 0, n - 1 do
    local ch = fn.strcharpart(s, i, 1)
    if fn.strdisplaywidth(out .. ch) > w then break end
    out = out .. ch
  end
  return out
end

local function wrap_text(text, width, prefix)
  prefix = prefix or ''
  local lim = math.max(8, width - fn.strdisplaywidth(prefix))
  local res = {}
  for para in (tostring(text or ''):gsub('\r\n', '\n') .. '\n'):gmatch('(.-)\n') do
    if fn.strdisplaywidth(para) <= lim then
      res[#res + 1] = prefix .. para
    else
      local line = ''
      for word in para:gmatch('%S+') do
        local cand = line == '' and word or (line .. ' ' .. word)
        if fn.strdisplaywidth(cand) <= lim then
          line = cand
        else
          if line ~= '' then res[#res + 1] = prefix .. line; line = '' end
          while fn.strdisplaywidth(word) > lim do
            local chunk = clip_w(word, lim)
            res[#res + 1] = prefix .. chunk
            word = word:sub(#chunk + 1)
          end
          line = word
        end
      end
      if line ~= '' then res[#res + 1] = prefix .. line end
    end
  end
  return res
end

local function meter(done, total, w)
  local fill = total > 0 and math.floor((done / total) * w + 0.5) or 0
  return '[' .. string.rep('█', fill) .. string.rep('░', math.max(0, w - fill)) .. ']'
end

local function build_body(app, w)
  local st, lessons, rows = app.state, app.lessons, {}
  local function add(text, hl, full) rows[#rows + 1] = { text = text or '', hl = hl, full = full } end
  local function add_wrap(text, hl, pref)
    for _, ln in ipairs(wrap_text(text, w, pref)) do add(ln, hl) end
  end
  if st.corrupt then add_wrap('! Corrupt save detected — read-only mode (save file preserved).', 'NeoQuestErr') end
  if app.flash and app.view ~= 'lesson' then add_wrap(app.flash.text, app.flash.hl); add('') end

  if app.view == 'home' then
    local done, total = completed_count(st, #lessons), #lessons
    local rank, nxt = rank_info(st.xp)
    local dlist = daily_indices(st, lessons)
    local dstat = st.daily_done == today_str() and 'Claimed today (replay +0 XP)' or ('Ready (+75 XP, ' .. #dlist .. (#dlist == 1 and ' drill)' or ' drills)'))
    add('  ◆  N E O Q U E S T  ::  L E A R N  ◆', 'NeoQuestTitle')
    add('  New to Vim? Press v for guided practice. No experience needed.', 'NeoQuestGood')
    add('')
    add(string.format('  Rank: %-12s  XP: %-6d  %s', rank, st.xp, nxt and ('Next: ' .. nxt[2] .. ' @ ' .. nxt[1]) or 'MAX RANK'), 'NeoQuestAccent')
    add(string.format('  Journey: %2d/%-2d %s   Streak: %dd (Best %dd)', done, total, meter(done, total, 16), st.streak, st.best_streak), 'NeoQuestGood')
    add(string.format('  Relics:  %2d/%-2d collected   Perfects: %d   Mistakes: %d', done, total, st.perfects, st.mistakes), 'NeoQuestRelic')
    add('')
    local nxt_i = next_uncompleted(st, total)
    local nl = lessons[nxt_i]
    add('  [c / Enter] Continue   -> #' .. nxt_i .. ' ' .. nl.title .. ' (' .. nl.track .. ')', 'NeoQuestKey')
    add('  [f]         Forge      -> Code labs, boss fights and spaced review', 'NeoQuestRelic')
    add('  [m]         Journey    -> Sequential 1-' .. total .. ' map & level replay', 'NeoQuestKey')
    add('  [d]         Daily      -> ' .. dstat, 'NeoQuestKey')
    add('  [g]         Gallery    -> Inspect ' .. done .. '/' .. total .. ' named relics', 'NeoQuestKey')
    add('  [q]         Quit       -> Restore original editor cleanly', 'NeoQuestDim')
  elseif app.view == 'journey' then
    add('  JOURNEY MAP — Sequential Unlock (Enter to play/replay)', 'NeoQuestTitle')
    add('')
    for i, ls in ipairs(lessons) do
      local done, open = is_done(st, i), is_unlocked(st, i)
      local icon = done and '✓' or (open and '▸' or '·')
      local tag = done and ('[' .. ls.relic .. ']') or (open and '[UNLOCKED]' or '[LOCKED]')
      local txt = string.format(' %s %02d  %-10s  %s  %s', icon, i, clip_w(ls.track, 10), ls.title, tag)
      local sel = (i == app.cursor)
      local hl = sel and 'NeoQuestSel' or (done and 'NeoQuestGood' or (open and 'NeoQuestKey' or 'NeoQuestDim'))
      add(txt, hl, sel)
    end
  elseif app.view == 'gallery' then
    local done = completed_count(st, #lessons)
    add(string.format('  RELIC GALLERY — %d/%d Collected %s', done, #lessons, meter(done, #lessons, 18)), 'NeoQuestRelic')
    add('')
    for i, ls in ipairs(lessons) do
      local have, sel = is_done(st, i), (i == app.cursor)
      local txt = have
        and string.format(' ✦ %02d  %-22s  %s (%s)', i, ls.relic, ls.title, ls.track)
        or string.format(' · %02d  %-22s  Clear lesson #%02d to unlock', i, '??? [Locked]', i)
      add(txt, sel and 'NeoQuestSel' or (have and 'NeoQuestRelic' or 'NeoQuestDim'), sel)
    end
  elseif app.view == 'lesson' then
    local ls = lessons[app.lesson_idx]
    local is_daily = app.mode == 'daily'
    local replay = (not is_daily) and is_done(st, app.lesson_idx) and not app.just_unlocked
    local hdr = is_daily
      and string.format('DAILY PRACTICE %d/%d  ·  #%02d %s  [%s]', app.daily_pos, #app.daily_queue, app.lesson_idx, ls.title, ls.track)
      or string.format('LESSON %02d/%02d  ·  %s  [%s]%s', app.lesson_idx, #lessons, ls.title, ls.track, replay and ' (REPLAY)' or '')
    add(hdr, 'NeoQuestTitle')
    add('')
    add_wrap(ls.brief, nil, '  ')
    add('')
    add('  CHALLENGE:', 'NeoQuestAccent')
    add_wrap(ls.question, 'NeoQuestKey', '  ')
    add('')
    if ls.steps then
      for i, step in ipairs(ls.steps) do
        add_wrap(('[%d] %s'):format(i, step), app.order:find(tostring(i)) and 'NeoQuestGood' or 'NeoQuestKey', '  ')
      end
      add('  Sequence: ' .. app.order .. string.rep('_', #ls.steps - #app.order), 'NeoQuestRelic')
    elseif ls.choices and #ls.choices > 0 then
      for ci, ch in ipairs(ls.choices) do
        add_wrap(string.format('[%d] %s', ci, ch), app.solved and (tostring(ci) == trim(ls.answer) and 'NeoQuestGood' or 'NeoQuestDim') or nil, '  ')
      end
    else
      local prompt = app.solved and ('  Accepted code: ' .. ls.answer) or '  Typed code challenge — press <Enter> or [a] to input answer'
      add_wrap(prompt, app.solved and 'NeoQuestGood' or 'NeoQuestWarn')
      if app.last_input and not app.solved then add_wrap('  Last attempt: ' .. app.last_input, 'NeoQuestDim') end
    end
    if app.show_hint and not app.solved then
      add('')
      if app.flash then add_wrap(app.flash.text, app.flash.hl, '  ') end
      add_wrap('HINT: ' .. ls.hint, 'NeoQuestWarn', '  ')
    end
    if app.solved then
      add('')
      add_wrap('✓ ' .. (app.win_note or 'Correct!'), 'NeoQuestGood', '  ')
      if app.relic_note then add_wrap('✦ ' .. app.relic_note, 'NeoQuestRelic', '  ') end
      add('')
      add('  WHY IT WORKS:', 'NeoQuestAccent')
      add_wrap(ls.why, nil, '  ')
      add('')
      local nxt_lbl = is_daily
        and (app.daily_pos < #app.daily_queue and '[Enter/n] Next Daily Drill' or '[Enter/n] Finish Daily Practice')
        or (app.lesson_idx < #lessons and '[Enter/n] Next Lesson' or '[Enter/n] Return to Journey')
      add('  ' .. nxt_lbl .. '   [r] Replay   [m] Map   [h] Home', 'NeoQuestKey')
    end
  end
  return rows
end

local function render(app)
  if not (app.buf and api.nvim_buf_is_valid(app.buf) and app.win and api.nvim_win_is_valid(app.win)) then return end
  local win_w, win_h = api.nvim_win_get_width(app.win), api.nvim_win_get_height(app.win)
  local box_w = math.max(36, math.min(78, win_w - 2))
  local inner_w = box_w - 2
  local pad_x = math.max(0, math.floor((win_w - (box_w + 2)) / 2))
  local margin = string.rep(' ', pad_x)
  local body_h = math.max(4, win_h - 6)
  local body = build_body(app, inner_w)
  app.body_h = body_h
  app.max_scroll = math.max(0, #body - body_h)
  if app.follow then app.scroll, app.follow = app.max_scroll, false end
  if app.view == 'journey' or app.view == 'gallery' then
    local cur_row = app.cursor + (app.state.corrupt and 3 or 2) + (app.flash and 2 or 0)
    if cur_row - 1 < app.scroll then app.scroll = math.max(0, cur_row - 1) end
    if cur_row > app.scroll + body_h then app.scroll = cur_row - body_h end
  end
  app.scroll = math.max(0, math.min(app.scroll, app.max_scroll))

  local lines, hls = {}, {}
  local function push_hl(lnum, c1, c2, group) hls[#hls + 1] = { lnum, c1, c2, group } end
  local function frame_line(text, hl, full)
    local clipped = clip_w(text, inner_w)
    local pad_r = math.max(0, inner_w - fn.strdisplaywidth(clipped))
    local s = margin .. '│ ' .. clipped .. string.rep(' ', pad_r) .. ' │'
    local idx = #lines
    lines[idx + 1] = s
    push_hl(idx, pad_x, pad_x + 3, 'NeoQuestBorder')
    if hl then push_hl(idx, pad_x + 4, full and (#s - 4) or (pad_x + 4 + #clipped), hl) end
    push_hl(idx, #s - 3, #s, 'NeoQuestBorder')
  end
  local function rule(l, r, label)
    local lbl = label and (' ' .. label .. ' ') or ''
    local lw = fn.strdisplaywidth(lbl)
    local left = math.max(1, math.floor((box_w - lw) / 2))
    local right = math.max(1, box_w - lw - left)
    local s = margin .. l .. string.rep('─', left) .. lbl .. string.rep('─', right) .. r
    local idx = #lines
    lines[idx + 1] = s
    push_hl(idx, 0, #s, 'NeoQuestBorder')
    if label then
      local c1 = pad_x + #l + left * 3
      push_hl(idx, c1, c1 + #lbl, 'NeoQuestDim')
    end
  end

  local st = app.state
  local rank = rank_info(st.xp)
  local top_txt = string.format('NEOQUEST │ %s │ %d XP │ ★ %dd │ %d/%d', rank, st.xp, st.streak, completed_count(st, #app.lessons), #app.lessons)
  rule('╭', '╮')
  if st.unsaved or st.corrupt then
    frame_line('READ ONLY · Progress not saved. Check your save file and reopen.', 'NeoQuestErr')
  else
    frame_line(top_txt, 'NeoQuestTitle')
  end
  rule('├', '┤')
  for r = 1, body_h do
    local item = body[app.scroll + r]
    if item then frame_line(item.text, item.hl, item.full) else frame_line('', nil) end
  end
  local scr = app.max_scroll > 0 and string.format('▲▼ %d-%d/%d', app.scroll + 1, math.min(#body, app.scroll + body_h), #body) or nil
  rule('├', '┤', scr)
  local keys = app.view == 'home' and '[c] Play  [f] Forge  [m] Map  [d] Daily  [g] Gallery  [j/k] Scroll  [q] Quit'
    or app.view == 'lesson' and (app.solved and '[Enter/n] Next  [r] Replay  [j/k] Scroll  [m] Map  [h] Home  [Q] Quit'
      or ((app.lessons[app.lesson_idx].steps and '1-4 Order BS Undo' or app.lessons[app.lesson_idx].choices and '[1-3] Answer' or '[Enter/a] Code') .. '  [?] Hint  [j/k] Scroll  [q] Back  [Q] Quit'))
    or '[j/k] Move  [Enter] Open  [d] Daily  [g] Gallery  [h/q] Home  [Q] Quit'
  frame_line(keys, 'NeoQuestDim')
  rule('╰', '╯')

  vim.bo[app.buf].modifiable = true
  api.nvim_buf_set_lines(app.buf, 0, -1, false, lines)
  vim.bo[app.buf].modifiable = false
  api.nvim_buf_clear_namespace(app.buf, NS, 0, -1)
  for _, h in ipairs(hls) do api.nvim_buf_add_highlight(app.buf, NS, h[4], h[1], h[2], h[3]) end
end

local function open_lesson(app, idx, mode)
  app.view, app.mode, app.lesson_idx = 'lesson', mode or 'journey', idx
  app.order = ''
  app.solved, app.show_hint, app.attempt_mistakes = false, false, 0
  app.just_unlocked, app.last_input, app.win_note, app.relic_note, app.flash, app.scroll = false, nil, nil, nil, nil, 0
  render(app)
end

local function submit_answer(app, raw)
  if app.view ~= 'lesson' or app.solved then return end
  local ls, st = app.lessons[app.lesson_idx], app.state
  local got, want = trim(raw), trim(ls.answer)
  app.follow = true
  app.last_input = fn.strcharpart(got, 0, 80)
  if got == want then
    app.solved, app.flash = true, nil
    touch_streak(st)
    if app.mode == 'daily' then
      local done_all = app.daily_pos >= #app.daily_queue
      if done_all then
        local today = today_str()
        if st.daily_done ~= today then
          st.daily_done = today
          st.xp = st.xp + 75
          app.win_note = 'Daily Practice Complete! +75 XP earned (streak: ' .. st.streak .. 'd).'
        else
          app.win_note = 'Daily Practice Complete! (+0 XP — daily reward already claimed today).'
        end
      else
        app.win_note = string.format('Correct! Daily drill %d/%d cleared.', app.daily_pos, #app.daily_queue)
      end
    else
      if not is_done(st, app.lesson_idx) then
        local bonus = app.attempt_mistakes == 0 and 25 or 0
        st.completed[tostring(app.lesson_idx)] = true
        st.xp = st.xp + 100 + bonus
        if bonus > 0 then st.perfects = st.perfects + 1 end
        app.just_unlocked = true
        app.win_note = bonus > 0 and 'Flawless clear! +125 XP (+25 Perfect bonus).' or 'Lesson cleared! +100 XP earned.'
        app.relic_note = 'Relic unlocked: ' .. ls.relic
      else
        app.win_note = 'Correct! Replay complete (+0 XP — already mastered).'
      end
    end
    save_state(st)
  else
    app.attempt_mistakes = app.attempt_mistakes + 1
    app.show_hint = true
    st.mistakes = st.mistakes + 1
    save_state(st)
    app.flash = { text = string.format('✗ Not quite (attempt #%d) — check the hint below and retry!', app.attempt_mistakes), hl = 'NeoQuestErr' }
  end
  render(app)
end

local function close_app(app)
  if not app or app.closed then return end
  app.closed = true
  active = nil
  pcall(api.nvim_del_augroup_by_id, app.augroup)
  if app.win and api.nvim_win_is_valid(app.win) then pcall(api.nvim_win_close, app.win, true) end
  if app.buf and api.nvim_buf_is_valid(app.buf) then pcall(api.nvim_buf_delete, app.buf, { force = true }) end
  if app.prev_win and api.nvim_win_is_valid(app.prev_win) then pcall(api.nvim_set_current_win, app.prev_win) end
  api.nvim_echo({ { '' } }, false, {})
  if vim.g.neoquest_standalone then
    vim.schedule(function()
      if #api.nvim_list_wins() == 1 and api.nvim_get_current_win() == app.prev_win then vim.cmd('quit') end
    end)
  end
end

function M.open()
  if active and active.win and api.nvim_win_is_valid(active.win) then
    api.nvim_set_current_win(active.win)
    render(active)
    return true
  end
  local ok, lessons = pcall(require, 'neoquest.lessons')
  if not ok or type(lessons) ~= 'table' or #lessons == 0 then
    vim.notify('NeoQuest Learn: failed to load neoquest.lessons', vim.log.levels.ERROR)
    return false
  end
  setup_hl()
  local prev_win = api.nvim_get_current_win()
  local buf = api.nvim_create_buf(false, true)
  vim.bo[buf].buftype, vim.bo[buf].bufhidden, vim.bo[buf].swapfile = 'nofile', 'wipe', false
  vim.bo[buf].modifiable, vim.bo[buf].filetype = false, 'neoquest-learn'
  local win = api.nvim_open_win(buf, true, {
    relative = 'editor', row = 0, col = 0, zindex = 50, style = 'minimal', border = 'none',
    width = math.max(40, vim.o.columns), height = math.max(12, vim.o.lines - math.max(1, vim.o.cmdheight)),
  })
  vim.wo[win].wrap, vim.wo[win].cursorline, vim.wo[win].scrolloff = false, false, 0

  local st = load_state()
  local app = {
    buf = buf, win = win, prev_win = prev_win, state = st, lessons = lessons,
    view = 'home', cursor = next_uncompleted(st, #lessons), scroll = 0, body_h = 16, max_scroll = 0,
    augroup = api.nvim_create_augroup('NeoQuestLearn_' .. buf, { clear = true }),
  }
  active = app

  api.nvim_create_autocmd('VimResized', {
    group = app.augroup,
    callback = function()
      if app.win and api.nvim_win_is_valid(app.win) then
        api.nvim_win_set_config(app.win, {
          relative = 'editor', row = 0, col = 0,
          width = math.max(40, vim.o.columns), height = math.max(12, vim.o.lines - math.max(1, vim.o.cmdheight)),
        })
        render(app)
      end
    end,
  })
  api.nvim_create_autocmd({ 'BufWipeout', 'WinClosed' }, {
    group = app.augroup, buffer = buf, once = true, callback = function() close_app(app) end,
  })

  local function map(lhs, rhs) vim.keymap.set('n', lhs, rhs, { buffer = buf, silent = true, nowait = true }) end
  local function go(v) app.view, app.flash, app.scroll = v, nil, 0; render(app) end
  local function step(d)
    if app.view == 'journey' or app.view == 'gallery' then
      app.cursor = math.max(1, math.min(#lessons, app.cursor + d))
    else
      app.scroll = math.max(0, math.min(app.max_scroll, app.scroll + d))
    end
    render(app)
  end
  local function start_daily()
    local q = daily_indices(app.state, lessons)
    if #q == 0 then return end
    app.daily_queue, app.daily_pos = q, 1
    open_lesson(app, q[1], 'daily')
  end
  local function prompt_code()
    if app.view ~= 'lesson' or app.solved then return end
    local ls = lessons[app.lesson_idx]
    if ls.steps or ls.choices then return end
    local iok, ans = pcall(fn.input, { prompt = 'Code > ', cancelreturn = '' })
    api.nvim_echo({ { '' } }, false, {})
    if iok and ans ~= '' then submit_answer(app, ans) end
  end
  local function advance()
    if app.view ~= 'lesson' or not app.solved then return end
    if app.mode == 'daily' then
      if app.daily_pos < #app.daily_queue then
        app.daily_pos = app.daily_pos + 1
        open_lesson(app, app.daily_queue[app.daily_pos], 'daily')
      else
        go('home')
      end
    elseif app.lesson_idx < #lessons and is_unlocked(app.state, app.lesson_idx + 1) then
      app.cursor = app.lesson_idx + 1
      open_lesson(app, app.lesson_idx + 1, 'journey')
    else
      go('journey')
    end
  end

  map('f', function()
    require('neoquest.forge').open(app.state, function(st, passed)
      if passed then touch_streak(st) end
      save_state(st)
      render(app)
    end, require('neoquest.forge_review').request)
  end)
  map('v', function() if app.view == 'home' then require('neoquest.ui').basics() end end)
  map('Q', function() close_app(app) end)
  map('q', function() if app.view == 'home' then close_app(app) elseif app.view == 'lesson' and app.mode == 'journey' then go('journey') else go('home') end end)
  map('<Esc>', function() if app.view == 'home' then close_app(app) else go('home') end end)
  map('h', function() go('home') end)
  map('<BS>', function()
    if app.view == 'lesson' and lessons[app.lesson_idx].steps and not app.solved then
      app.order = app.order:sub(1,-2)
      render(app)
    else go('home') end
  end)
  map('m', function() app.cursor = next_uncompleted(app.state, #lessons); go('journey') end)
  map('g', function() go('gallery') end)
  map('d', start_daily)
  map('c', function() local i = next_uncompleted(app.state, #lessons); app.cursor = i; open_lesson(app, i, 'journey') end)
  map('j', function() step(1) end)
  map('<Down>', function() step(1) end)
  map('k', function() step(-1) end)
  map('<Up>', function() step(-1) end)
  map('<C-d>', function() app.scroll = math.min(app.max_scroll, app.scroll + math.max(1, math.floor(app.body_h / 2))); render(app) end)
  map('<PageDown>', function() app.scroll = math.min(app.max_scroll, app.scroll + math.max(1, app.body_h - 1)); render(app) end)
  map('<C-u>', function() app.scroll = math.max(0, app.scroll - math.max(1, math.floor(app.body_h / 2))); render(app) end)
  map('<PageUp>', function() app.scroll = math.max(0, app.scroll - math.max(1, app.body_h - 1)); render(app) end)
  map('?', function() if app.view == 'lesson' and not app.solved then app.show_hint, app.follow = true, true; render(app) end end)
  map('a', prompt_code)
  map('n', advance)
  map('r', function() if app.view == 'lesson' and app.solved then open_lesson(app, app.lesson_idx, app.mode) end end)
  for _, d in ipairs({ '1', '2', '3', '4' }) do
    map(d, function()
      if app.view == 'lesson' and not app.solved then
        local ls = lessons[app.lesson_idx]
        if ls.steps and ls.steps[tonumber(d)] and not app.order:find(d) then
          app.order = app.order .. d
          if #app.order == #ls.steps then
            local attempt = app.order
            if attempt ~= ls.answer then app.order = '' end
            submit_answer(app, attempt)
          else
            render(app)
          end
        elseif ls.choices and #ls.choices >= tonumber(d) then submit_answer(app, d) end
      end
    end)
  end
  local function on_enter()
    if app.view == 'home' then
      local i = next_uncompleted(app.state, #lessons); app.cursor = i; open_lesson(app, i, 'journey')
    elseif app.view == 'journey' then
      if is_unlocked(app.state, app.cursor) then open_lesson(app, app.cursor, 'journey')
      else app.flash = { text = string.format('Locked! Clear Lesson #%02d first.', app.cursor - 1), hl = 'NeoQuestWarn' }; render(app) end
    elseif app.view == 'gallery' then
      if is_done(app.state, app.cursor) then open_lesson(app, app.cursor, 'journey')
      else app.flash = { text = string.format('Relic locked — clear Lesson #%02d to earn it.', app.cursor), hl = 'NeoQuestWarn' }; render(app) end
    elseif app.view == 'lesson' then
      if app.solved then advance() else prompt_code() end
    end
  end
  map('<CR>', on_enter)
  map('<Space>', on_enter)

  render(app)
  return true
end

return M
