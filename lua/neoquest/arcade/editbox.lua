-- Shared real Vim edit buffer, key counting, goal checks, and lock blocking
-- Used by both Arcade (arena.lua) and Duel (duel.lua).
local M = {}
-- LuaJIT bundled with Neovim 0.9 miscompiles tight loops in some modules.
if jit and vim.fn.has('nvim-0.10') == 0 then jit.off(true, true) end

local api = vim.api
local fn = vim.fn

local EDIT_NS = api.nvim_create_namespace('neoquest_editbox_marks')
local box_seq = 0

function M.mode_display()
  local m = api.nvim_get_mode().mode
  local c = m:sub(1, 1)
  if c == 'n' then
    if m:sub(1, 2) == 'no' then return 'OP-PENDING', 'o' end
    return 'NORMAL', 'n'
  elseif c == 'i' then
    return 'INSERT', 'i'
  elseif m == 'v' then
    return 'VISUAL', 'v'
  elseif m == 'V' then
    return 'V-LINE', 'v'
  elseif c == '\22' then
    return 'V-BLOCK', 'v'
  elseif c == 'R' then
    return 'REPLACE', 'r'
  elseif c == 's' or c == 'S' or c == '\19' then
    return 'SELECT', 's'
  elseif c == 'c' then
    return 'COMMAND', 'c'
  end
  return m:upper(), c
end

function M.is_goal_met(rep, buf, win)
  if not rep or not buf or not api.nvim_buf_is_valid(buf) or not win or not api.nvim_win_is_valid(win) then
    return false
  end
  local mode = api.nvim_get_mode().mode
  if mode ~= (rep.mode or 'n') then
    return false
  end
  if rep.goal and rep.goal.cursor then
    local cur = api.nvim_win_get_cursor(win)
    if cur[1] ~= rep.goal.cursor[1] or cur[2] ~= rep.goal.cursor[2] then
      return false
    end
  end
  if rep.goal and rep.goal.lines then
    local lines = api.nvim_buf_get_lines(buf, 0, -1, false)
    if #lines ~= #rep.goal.lines then return false end
    for i = 1, #lines do
      if lines[i] ~= rep.goal.lines[i] then return false end
    end
  end
  return true
end

-- Describes the first change outside the target, which the goal check would reject without a reason.
-- Movement reps have no line to edit, so any change there counts.
function M.stray_change(rep, buf)
  if not rep or not buf or not api.nvim_buf_is_valid(buf) then return nil end
  local lines = api.nvim_buf_get_lines(buf, 0, -1, false)
  local target = rep.goal and rep.goal.lines and rep.mark and rep.mark[1] or nil
  if #lines < #rep.lines then return 'A line was deleted' end
  if #lines > #rep.lines then return 'A line was added' end
  for i = 1, #lines do
    if i ~= target and lines[i] ~= rep.lines[i] then return string.format('Line %d changed', i) end
  end
  return nil
end

local function format_cursor_steps(lines, cr, cc, tr, tc)
  local parts = {}
  local dr = tr - cr
  if dr > 0 then
    parts[#parts + 1] = string.format('j (%dx)', dr)
  elseif dr < 0 then
    parts[#parts + 1] = string.format('k (%dx)', -dr)
  end
  local target_line = lines[tr] or ''
  local col_after_v = (dr ~= 0) and math.min(cc, math.max(0, #target_line - 1)) or cc
  local dc = tc - col_after_v
  if dc > 0 then
    parts[#parts + 1] = string.format('l (%dx)', dc)
  elseif dc < 0 then
    parts[#parts + 1] = string.format('h (%dx)', -dc)
  end
  return table.concat(parts, ', ')
end

-- Returns recovery guidance when the player made a wrong move or typed wrong text
-- on the target line. Returns nil when on track or at the starting state.
function M.recovery_hint(rep, buf, win, mode_kind)
  if not rep or not buf or not api.nvim_buf_is_valid(buf) or not win or not api.nvim_win_is_valid(win) then
    return nil
  end
  local lines = api.nvim_buf_get_lines(buf, 0, -1, false)

  if rep.goal and rep.goal.lines then
    local target_row = (rep.mark and rep.mark[1]) or 1
    local orig_line = rep.lines[target_row] or ''
    local goal_line = rep.goal.lines[target_row] or ''
    local cur_line = lines[target_row] or ''
    if cur_line ~= orig_line and cur_line ~= goal_line then
      if mode_kind == 'i' and rep.mark then
        local ins_col = rep.mark[2]
        local prefix = orig_line:sub(1, ins_col)
        local suffix = orig_line:sub(ins_col + 1)
        local ins_text = goal_line:sub(ins_col + 1, #goal_line - #suffix)
        if cur_line:sub(1, #prefix) == prefix
          and (#suffix == 0 or cur_line:sub(-#suffix) == suffix)
          and #cur_line >= (#prefix + #suffix) then
          local typed = cur_line:sub(#prefix + 1, #cur_line - #suffix)
          if #typed > 0 and ins_text:sub(1, #typed) == typed then
            return nil
          end
        end
      end
      if mode_kind == 'i' then
        return string.format('Wrong text on line %d. Press <Esc>, then u to undo first.', target_row)
      end
      return string.format('Wrong text on line %d. Press u to undo first.', target_row)
    end
    if cur_line == orig_line and mode_kind == 'n' and rep.mark then
      local cur = api.nvim_win_get_cursor(win)
      local cr, cc = cur[1], cur[2]
      local tr, tc = rep.mark[1], rep.mark[2]
      if (cr ~= rep.cursor[1] or cc ~= rep.cursor[2]) and (cr ~= tr or cc ~= tc) then
        local steps = format_cursor_steps(lines, cr, cc, tr, tc)
        if steps ~= '' then
          return string.format('From here: Press %s to reach the edit spot.', steps)
        end
      end
    end
    return nil
  end

  if rep.goal and rep.goal.cursor and mode_kind == 'n' then
    local cur = api.nvim_win_get_cursor(win)
    local cr, cc = cur[1], cur[2]
    local tr, tc = rep.goal.cursor[1], rep.goal.cursor[2]
    if (cr ~= rep.cursor[1] or cc ~= rep.cursor[2]) and (cr ~= tr or cc ~= tc) then
      local steps = format_cursor_steps(lines, cr, cc, tr, tc)
      if steps ~= '' then
        return string.format('From here: Press %s to reach the target.', steps)
      end
    end
  end

  return nil
end

function M.is_countable_key(raw_key, mode, extra_ignored)
  if type(raw_key) ~= 'string' or #raw_key == 0 then return false end
  -- Ignore Neovim internal/special key codes (3-byte 0x80 ... sequences like mouse/arrows/K_IGNORE)
  local b1 = raw_key:byte(1)
  if b1 == 0x80 then return false end
  -- Ignore command-line mode keys
  if mode:sub(1, 1) == 'c' then return false end
  -- In Normal mode, ignore meta/quit/help/window-prefix keys and redundant <Esc>
  if mode == 'n' then
    if raw_key == '?' or raw_key == 'Q' or raw_key == 'Z' or raw_key == ':' or raw_key == '\3' or raw_key == '\23' or raw_key == '\27' then
      return false
    end
    if extra_ignored and extra_ignored[raw_key] then
      return false
    end
  end
  return true
end

function M.create_rep_buffer(rep)
  local buf = api.nvim_create_buf(false, true)
  vim.bo[buf].buftype = 'nofile'
  vim.bo[buf].bufhidden = 'wipe'
  vim.bo[buf].swapfile = false
  vim.bo[buf].modifiable = true
  vim.bo[buf].undolevels = -1
  api.nvim_buf_set_lines(buf, 0, -1, false, (rep and rep.lines) or { '' })
  vim.bo[buf].undolevels = 1000
  vim.bo[buf].modified = false
  return buf
end

function M.set_cursor_clean(win, cursor)
  if not win or not api.nvim_win_is_valid(win) or not cursor then return end
  if api.nvim_get_mode().mode ~= 'n' then
    pcall(vim.cmd, 'stopinsert')
  end
  api.nvim_win_set_cursor(win, cursor)
  pcall(api.nvim_win_call, win, function()
    fn.winrestview({ lnum = cursor[1], col = cursor[2], curswant = cursor[2] })
  end)
end

function M.mark_target(buf, rep, opts)
  if not buf or not api.nvim_buf_is_valid(buf) or not rep then return end
  opts = opts or {}
  api.nvim_buf_clear_namespace(buf, EDIT_NS, 0, -1)
  if opts.hide_target then
    return
  end
  local ascii = opts.ascii == true
  local fog = opts.fog == true

  if rep.goal and rep.goal.cursor then
    local r = rep.goal.cursor[1] - 1
    local c = rep.goal.cursor[2]
    local line = api.nvim_buf_get_lines(buf, r, r + 1, false)[1] or ''
    local end_c = math.min(#line, c + 1)
    pcall(api.nvim_buf_set_extmark, buf, EDIT_NS, r, c, {
      end_row = r,
      end_col = end_c,
      hl_group = 'NeoQuestArcadeTarget',
      priority = 200,
    })
    if not fog then
      pcall(api.nvim_buf_set_extmark, buf, EDIT_NS, r, 0, {
        virt_text = { { ascii and '  <-- TARGET' or '  ◀ target', 'NeoQuestArcadeWarn' } },
        virt_text_pos = 'eol',
      })
    end
  elseif rep.mark then
    local r = rep.mark[1] - 1
    local c = rep.mark[2]
    local line = api.nvim_buf_get_lines(buf, r, r + 1, false)[1] or ''
    local end_c = math.min(#line, c + 1)
    pcall(api.nvim_buf_set_extmark, buf, EDIT_NS, r, c, {
      end_row = r,
      end_col = end_c,
      hl_group = 'NeoQuestArcadeTarget',
      priority = 200,
    })
    if not fog then
      pcall(api.nvim_buf_set_extmark, buf, EDIT_NS, r, 0, {
        virt_text = { { ascii and '  <-- EDIT HERE' or '  ◀ edit here', 'NeoQuestArcadeGood' } },
        virt_text_pos = 'eol',
      })
    end
  end
end

local function close_win_safe(w)
  if w and api.nvim_win_is_valid(w) then
    pcall(api.nvim_win_close, w, true)
  end
end

local function delete_buf_safe(b)
  if b and api.nvim_buf_is_valid(b) then
    pcall(api.nvim_buf_delete, b, { force = true })
  end
end

-- Interactive standalone editbox handle:
--   editbox.open({win_opts, rep, blocked_keys, on_key, on_solve, on_overrun, on_quit}) -> box
--   box.load(rep, blocked_keys, load_opts)
--   box.pause(bool)
--   box.close()
function M.open(opts)
  opts = opts or {}
  box_seq = box_seq + 1
  local ns = api.nvim_create_namespace('neoquest_editbox_key_' .. box_seq)
  local aug = api.nvim_create_augroup('NeoQuestEditBox_' .. box_seq, { clear = true })

  local box = {
    win = nil,
    buf = nil,
    pause_buf = nil,
    rep = nil,
    blocked_set = {},
    rep_keys = 0,
    overrun_limit = opts.overrun_limit or 0,
    ascii = opts.ascii == true,
    fog = opts.fog == true,
    hide_target = opts.hide_target == true,
    paused = false,
    closing = false,
    transitioning = false,
    extra_ignored = opts.extra_ignored_keys or {},
  }

  local function ensure_pause_buf()
    if box.pause_buf and api.nvim_buf_is_valid(box.pause_buf) then
      return box.pause_buf
    end
    local pb = api.nvim_create_buf(false, true)
    vim.bo[pb].buftype = 'nofile'
    vim.bo[pb].bufhidden = 'wipe'
    vim.bo[pb].swapfile = false
    vim.bo[pb].modifiable = false
    local kopts = { buffer = pb, silent = true, nowait = true }
    if opts.on_quit then
      for _, qk in ipairs({ 'Q', '<C-c>' }) do
        vim.keymap.set('n', qk, function() opts.on_quit('q') end, kopts)
      end
    end
    for _, ek in ipairs({ 'x', 'X', 'd', 'D', 'c', 'C', 's', 'S', 'i', 'I', 'a', 'A', 'o', 'O', 'r', 'R', 'p', 'P', 'u', '<C-r>', 'J', '~' }) do
      vim.keymap.set('n', ek, '<Nop>', kopts)
    end
    box.pause_buf = pb
    return pb
  end

  local function attach_buf_maps(buf, blocked_keys)
    local bset = {}
    for _, k in ipairs(blocked_keys or {}) do
      if type(k) == 'string' and #k > 0 then
        bset[k] = true
        -- Locked key is inert in Normal, Visual, and operator-pending modes.
        vim.keymap.set({ 'n', 'x', 'o' }, k, function()
          if opts.on_blocked then opts.on_blocked(k) end
        end, { buffer = buf, silent = true, nowait = true })
      end
    end
    box.blocked_set = bset

    local kopts = { buffer = buf, silent = true, nowait = true }
    if opts.on_quit then
      vim.keymap.set({ 'n', 'x' }, 'Q', function() opts.on_quit('q') end, kopts)
      vim.keymap.set({ 'n', 'x' }, '<C-c>', function() opts.on_quit('q') end, kopts)
    end
    vim.keymap.set('i', '<C-c>', '<Esc>', { buffer = buf, silent = true, nowait = true, remap = false })

    local arrows = {
      ['<Up>']    = { key = 'k', dir = 'up' },
      ['<Down>']  = { key = 'j', dir = 'down' },
      ['<Left>']  = { key = 'h', dir = 'left' },
      ['<Right>'] = { key = 'l', dir = 'right' },
    }
    for ak, info in pairs(arrows) do
      vim.keymap.set({ 'n', 'i', 'x' }, ak, function()
        if opts.on_flash then
          opts.on_flash(string.format('Arrows disabled! Use %s to move %s.', info.key, info.dir))
        end
      end, kopts)
    end

    if opts.keymaps_fn then
      opts.keymaps_fn(buf)
    end
  end

  local init_buf = M.create_rep_buffer(opts.rep)
  local wopts = vim.tbl_extend('force', {
    relative = 'editor',
    row = 8,
    col = 4,
    width = 60,
    height = 6,
    style = 'minimal',
    border = box.ascii and 'single' or 'rounded',
    zindex = 50,
  }, opts.win_opts or {})

  box.buf = init_buf
  box.win = api.nvim_open_win(init_buf, true, wopts)
  vim.wo[box.win].number = true
  vim.wo[box.win].relativenumber = false
  vim.wo[box.win].wrap = false
  vim.wo[box.win].signcolumn = 'no'

  local function check_state()
    if box.closing or box.paused or box.transitioning or not box.rep then return end
    if not box.buf or not api.nvim_buf_is_valid(box.buf) or not box.win or not api.nvim_win_is_valid(box.win) then return end
    if api.nvim_get_current_win() ~= box.win then return end

    if M.is_goal_met(box.rep, box.buf, box.win) then
      local keys = math.max(1, box.rep_keys)
      box.transitioning = true
      if opts.on_solve then
        opts.on_solve(keys, box.rep)
      end
      return
    end
    if box.overrun_limit > 0 and box.rep_keys > box.overrun_limit then
      local keys = box.rep_keys
      box.transitioning = true
      if opts.on_overrun then
        opts.on_overrun(keys, box.rep)
      end
      return
    end
    if opts.on_mode_change then
      opts.on_mode_change()
    end
  end

  api.nvim_create_autocmd({ 'CursorMoved', 'CursorMovedI', 'TextChanged', 'TextChangedI', 'ModeChanged', 'InsertEnter', 'InsertLeave' }, {
    group = aug,
    callback = function(ev)
      if box.closing or box.paused or box.transitioning then return end
      if ev.buf == box.buf or ev.event == 'ModeChanged' then
        check_state()
      end
    end,
  })

  vim.on_key(function(key, typed)
    if box.closing or box.paused or box.transitioning then return end
    if not box.win or api.nvim_get_current_win() ~= box.win then return end
    if type(key) == 'string' and key:byte(1) == 0x80 then return end
    local raw = (type(typed) == 'string' and #typed > 0) and typed or key
    local mode = api.nvim_get_mode().mode
    local m1 = mode:sub(1, 1)
    if (m1 == 'n' or m1 == 'v' or m1 == 'V' or m1 == '\22') and box.blocked_set[raw] then
      return
    end
    if not M.is_countable_key(raw, mode, box.extra_ignored) then
      return
    end
    box.rep_keys = box.rep_keys + 1
    if opts.on_key then
      opts.on_key(raw, box.rep_keys)
    end
    if not box.flush_scheduled then
      box.flush_scheduled = true
      vim.schedule(function()
        box.flush_scheduled = false
        check_state()
      end)
    end
  end, ns)

  function box.load(rep, blocked_keys, load_opts)
    if box.closing then return end
    load_opts = load_opts or {}
    box.transitioning = true
    box.rep = rep
    box.rep_keys = 0
    if load_opts.overrun_limit ~= nil then
      box.overrun_limit = load_opts.overrun_limit
    end
    if load_opts.fog ~= nil then
      box.fog = load_opts.fog == true
    end
    if load_opts.hide_target ~= nil then
      box.hide_target = load_opts.hide_target == true
    end

    local old_buf = box.buf
    local nb = M.create_rep_buffer(rep)
    attach_buf_maps(nb, blocked_keys)
    box.buf = nb

    if box.win and api.nvim_win_is_valid(box.win) then
      if api.nvim_get_mode().mode ~= 'n' then
        pcall(vim.cmd, 'stopinsert')
      end
      if not box.paused then
        api.nvim_win_set_buf(box.win, nb)
        api.nvim_set_current_win(box.win)
        vim.wo[box.win].number = true
        vim.wo[box.win].relativenumber = false
        vim.wo[box.win].numberwidth = 3
        M.set_cursor_clean(box.win, rep and rep.cursor)
      end
    end
    delete_buf_safe(old_buf)
    M.mark_target(nb, rep, { ascii = box.ascii, fog = box.fog, hide_target = box.hide_target })
    box.transitioning = false
  end

  function box.set_fog_visible(visible)
    if box.closing or not box.buf or not box.rep then return end
    box.hide_target = not visible
    M.mark_target(box.buf, box.rep, { ascii = box.ascii, fog = box.fog, hide_target = box.hide_target })
  end

  function box.pause(paused)
    if box.closing then return end
    box.paused = (paused == true)
    if not box.win or not api.nvim_win_is_valid(box.win) then return end
    if box.paused then
      local mode = api.nvim_get_mode().mode
      if mode ~= 'n' then
        pcall(vim.cmd, 'stopinsert')
        if api.nvim_get_mode().mode ~= 'n' then
          pcall(api.nvim_feedkeys, api.nvim_replace_termcodes('<Esc>', true, false, true), 'nx', false)
        end
      end
      if box.buf and api.nvim_buf_is_valid(box.buf) then
        vim.bo[box.buf].bufhidden = 'hide'
        vim.bo[box.buf].modifiable = false
      end
      local pb = ensure_pause_buf()
      if api.nvim_win_get_buf(box.win) ~= pb then
        api.nvim_win_set_buf(box.win, pb)
      end
    else
      if box.buf and api.nvim_buf_is_valid(box.buf) then
        if api.nvim_win_get_buf(box.win) ~= box.buf then
          api.nvim_win_set_buf(box.win, box.buf)
          vim.wo[box.win].number = true
          vim.wo[box.win].relativenumber = false
          vim.wo[box.win].numberwidth = 3
        end
        vim.bo[box.buf].bufhidden = 'wipe'
        vim.bo[box.buf].modifiable = true
        if box.rep and box.rep.cursor then
          M.set_cursor_clean(box.win, box.rep.cursor)
        end
      end
      delete_buf_safe(box.pause_buf)
      box.pause_buf = nil
    end
  end

  function box.set_win_config(cfg)
    if box.closing or not box.win or not api.nvim_win_is_valid(box.win) then return end
    pcall(api.nvim_win_set_config, box.win, cfg)
  end

  function box.close()
    if box.closing then return end
    box.closing = true
    pcall(vim.on_key, nil, ns)
    pcall(api.nvim_del_augroup_by_id, aug)
    if api.nvim_get_mode().mode ~= 'n' then
      pcall(vim.cmd, 'stopinsert')
      if api.nvim_get_mode().mode ~= 'n' then
        pcall(api.nvim_feedkeys, api.nvim_replace_termcodes('<Esc>', true, false, true), 'nx', false)
      end
    end
    close_win_safe(box.win)
    delete_buf_safe(box.buf)
    delete_buf_safe(box.pause_buf)
    box.win = nil
    box.buf = nil
    box.pause_buf = nil
  end

  if opts.rep then
    box.load(opts.rep, opts.blocked_keys, {
      overrun_limit = opts.overrun_limit,
      fog = opts.fog,
      hide_target = opts.hide_target,
    })
  end

  return box
end

return M
