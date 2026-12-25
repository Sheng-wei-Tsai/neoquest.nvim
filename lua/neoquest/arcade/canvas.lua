local M = {}

local api = vim.api
local fn = vim.fn
local bit = bit

local VALID_MODES = { full = true, ['256'] = true, ascii = true }

local DOT_BITS = {
  [0] = { [0] = 0x01, [1] = 0x02, [2] = 0x04, [3] = 0x40 },
  [1] = { [0] = 0x08, [1] = 0x10, [2] = 0x20, [3] = 0x80 },
}

local function braille_char(bits)
  if bits == 0 then return ' ' end
  local cp = 0x2800 + bits
  local b1 = 0xE0 + math.floor(cp / 4096)
  local b2 = 0x80 + (math.floor(cp / 64) % 64)
  local b3 = 0x80 + (cp % 64)
  return string.char(b1, b2, b3)
end

local function clamp(v, lo, hi)
  if v < lo then return lo end
  if v > hi then return hi end
  return v
end

local function pad_ascii(s, cols)
  -- Strip any non-printable-ASCII byte so ASCII mode stays strictly 32..126
  local clean = s:gsub('[^%z\32-\126]', '?'):gsub('%z', '')
  if #clean > cols then
    return clean:sub(1, cols)
  elseif #clean < cols then
    return clean .. string.rep(' ', cols - #clean)
  end
  return clean
end

local function center_ascii(s, cols)
  local clean = s:gsub('[^%z\32-\126]', '?'):gsub('%z', '')
  if #clean >= cols then
    return clean:sub(1, cols)
  end
  local left = math.floor((cols - #clean) / 2)
  local right = cols - #clean - left
  return string.rep(' ', left) .. clean .. string.rep(' ', right)
end

local function env_nonempty(tbl, key)
  local v = tbl[key]
  if type(v) == 'string' and v ~= '' then
    return v
  end
  return nil
end

function M.mode(settings, env)
  local e = env or vim.env
  local no_color = env_nonempty(e, 'NO_COLOR')
  local colour = (no_color == nil)

  local override = env_nonempty(e, 'NEOQUEST_GRAPHICS')
  if override and VALID_MODES[override] then
    return override, colour
  end

  local pref = settings and settings.graphics
  if VALID_MODES[pref] then
    return pref, colour
  end

  local term = (env_nonempty(e, 'TERM') or ''):lower()
  if term == 'linux' or term == 'dumb' then
    return 'ascii', colour
  end

  -- Detect UTF-8 strictly from environment locale (LC_ALL > LC_CTYPE > LANG),
  -- NEVER from Neovim's internal vim.o.encoding (which is always 'utf-8').
  local locale = (env_nonempty(e, 'LC_ALL') or env_nonempty(e, 'LC_CTYPE') or env_nonempty(e, 'LANG') or ''):lower()
  local is_utf8 = locale:find('utf%-?8') ~= nil
  if not is_utf8 then
    return 'ascii', colour
  end

  local colorterm = (env_nonempty(e, 'COLORTERM') or ''):lower()
  local term_prog = (env_nonempty(e, 'TERM_PROGRAM') or ''):lower()
  local truecolor = colorterm:find('truecolor', 1, true) ~= nil
    or colorterm:find('24bit', 1, true) ~= nil
    or term:find('truecolor', 1, true) ~= nil
    or term:find('direct', 1, true) ~= nil
    or term:find('kitty', 1, true) ~= nil
    or term:find('alacritty', 1, true) ~= nil
    or term:find('wezterm', 1, true) ~= nil
    or term:find('ghostty', 1, true) ~= nil
    or term_prog == 'iterm.app'
    or term_prog == 'wezterm'
    or term_prog == 'ghostty'
    or term_prog == 'vscode'

  if truecolor then
    return 'full', colour
  end
  return '256', colour
end

M.STOPS = {
  blue    = { 'NeoQuestRingBlue1', 'NeoQuestRingBlue2', 'NeoQuestRingBlue3', 'NeoQuestRingBlue4' },
  magenta = { 'NeoQuestRingMag1',  'NeoQuestRingMag2',  'NeoQuestRingMag3',  'NeoQuestRingMag4' },
  orange  = { 'NeoQuestRingRed1',  'NeoQuestRingRed2',  'NeoQuestRingRed3',  'NeoQuestRingRed4' },
  green   = { 'NeoQuestChartGreen1', 'NeoQuestChartGreen2', 'NeoQuestChartGreen3', 'NeoQuestChartGreen4' },
  track   = 'NeoQuestCanvasTrack',
}

function M.setup_highlights(colour)
  if colour == false then
    local mono = {
      NeoQuestRingBlue1 = { bold = true },
      NeoQuestRingBlue2 = { bold = true },
      NeoQuestRingBlue3 = { bold = true },
      NeoQuestRingBlue4 = { bold = true },
      NeoQuestRingMag1  = { bold = true },
      NeoQuestRingMag2  = { bold = true },
      NeoQuestRingMag3  = { bold = true },
      NeoQuestRingMag4  = { bold = true },
      NeoQuestRingRed1  = { bold = true },
      NeoQuestRingRed2  = { bold = true },
      NeoQuestRingRed3  = { bold = true },
      NeoQuestRingRed4  = { bold = true },
      NeoQuestChartGreen1 = { bold = true },
      NeoQuestChartGreen2 = { bold = true },
      NeoQuestChartGreen3 = { bold = true },
      NeoQuestChartGreen4 = { bold = true },
      NeoQuestCanvasTrack = {},
    }
    for k, v in pairs(mono) do api.nvim_set_hl(0, k, v) end
    return
  end

  local defs = {
    NeoQuestRingBlue1   = { fg = '#4cc9f0', ctermfg = 45,  bold = true },
    NeoQuestRingBlue2   = { fg = '#4895ef', ctermfg = 39,  bold = true },
    NeoQuestRingBlue3   = { fg = '#4361ee', ctermfg = 63,  bold = true },
    NeoQuestRingBlue4   = { fg = '#3a0ca3', ctermfg = 57,  bold = true },

    NeoQuestRingMag1    = { fg = '#9d4edd', ctermfg = 135, bold = true },
    NeoQuestRingMag2    = { fg = '#c77dff', ctermfg = 177, bold = true },
    NeoQuestRingMag3    = { fg = '#e056fd', ctermfg = 171, bold = true },
    NeoQuestRingMag4    = { fg = '#ff4d94', ctermfg = 205, bold = true },

    NeoQuestRingRed1    = { fg = '#ffb703', ctermfg = 214, bold = true },
    NeoQuestRingRed2    = { fg = '#fb8500', ctermfg = 208, bold = true },
    NeoQuestRingRed3    = { fg = '#f45d22', ctermfg = 202, bold = true },
    NeoQuestRingRed4    = { fg = '#e63946', ctermfg = 196, bold = true },

    NeoQuestChartGreen1 = { fg = '#2ec4b6', ctermfg = 43,  bold = true },
    NeoQuestChartGreen2 = { fg = '#52b788', ctermfg = 78,  bold = true },
    NeoQuestChartGreen3 = { fg = '#74c69d', ctermfg = 114, bold = true },
    NeoQuestChartGreen4 = { fg = '#95d5b2', ctermfg = 151, bold = true },

    NeoQuestCanvasTrack = { fg = '#3b4261', ctermfg = 238 },
  }
  for k, v in pairs(defs) do api.nvim_set_hl(0, k, v) end
end

local function pick_stop(stops, frac)
  if not stops or #stops == 0 then return nil end
  local idx = math.floor(clamp(frac, 0, 0.999999) * #stops) + 1
  return stops[clamp(idx, 1, #stops)]
end

local function pack_row(cells, hls, row_idx)
  local parts = {}
  local spans = {}
  local byte_pos = 0
  local cur_hl, cur_start = nil, 0

  for c = 1, #cells do
    local ch = cells[c]
    local hl = hls[c]
    if hl ~= cur_hl then
      if cur_hl ~= nil and byte_pos > cur_start then
        spans[#spans + 1] = {
          row = row_idx,
          start_col = cur_start,
          end_col = byte_pos,
          hl = cur_hl,
        }
      end
      cur_hl = hl
      cur_start = byte_pos
    end
    parts[c] = ch
    byte_pos = byte_pos + #ch
  end

  if cur_hl ~= nil and byte_pos > cur_start then
    spans[#spans + 1] = {
      row = row_idx,
      start_col = cur_start,
      end_col = byte_pos,
      hl = cur_hl,
    }
  end

  return table.concat(parts), spans
end

function M.ring(pct, cols, rows, stops, mode)
  cols = math.max(1, math.floor(cols or 16))
  rows = math.max(1, math.floor(rows or 7))
  local p = clamp(tonumber(pct) or 0, 0, 100)
  local fill_stops = (type(stops) == 'table' and stops.fill) or stops or M.STOPS.blue
  local track_hl = (type(stops) == 'table' and stops.track) or M.STOPS.track

  if mode == 'ascii' then
    local lines = {}
    local spans = {}
    local mid = math.ceil(rows / 2)
    local pct_str = string.format('%3d%%', math.floor(p + 0.5))
    local bar_w = math.max(2, cols - #pct_str - 3)
    local filled = math.floor((p / 100) * bar_w + 0.5)
    local bar = '[' .. string.rep('#', filled) .. string.rep('-', bar_w - filled) .. '] ' .. pct_str

    for r = 1, rows do
      if r == mid then
        local line = center_ascii(bar, cols)
        lines[r] = line
        local bstart = line:find('[', 1, true)
        if bstart and filled > 0 then
          local fill_hl = pick_stop(fill_stops, p / 100)
          if fill_hl then
            spans[#spans + 1] = {
              row = r - 1,
              start_col = bstart,
              end_col = bstart + filled,
              hl = fill_hl,
            }
          end
        end
      else
        lines[r] = string.rep(' ', cols)
      end
    end
    return { lines = lines, spans = spans }
  end

  local W = cols * 2
  local H = rows * 4
  local cx = (W - 1) / 2
  local cy = (H - 1) / 2
  local r_out = math.min(W, H) / 2 - 0.5
  local r_in = r_out * 0.60
  local r_mid = (r_out + r_in) / 2
  local fill_frac = p / 100

  local lines = {}
  local spans = {}

  for r = 0, rows - 1 do
    local cells = {}
    local hls = {}
    for c = 0, cols - 1 do
      local bits = 0
      local has_fill = false
      local fill_frac_sum, fill_dot_count = 0, 0
      local has_track = false

      for dx_i = 0, 1 do
        for dy_i = 0, 3 do
          local x = c * 2 + dx_i
          local y = r * 4 + dy_i
          local dx = x - cx
          local dy = y - cy
          local dist = math.sqrt(dx * dx + dy * dy)
          if dist >= r_in and dist <= r_out then
            local angle = math.atan2(dx, -dy)
            if angle < 0 then angle = angle + 2 * math.pi end
            local frac = angle / (2 * math.pi)
            if fill_frac > 0 and (fill_frac >= 1 or frac < fill_frac) then
              bits = bit.bor(bits, DOT_BITS[dx_i][dy_i])
              has_fill = true
              fill_frac_sum = fill_frac_sum + frac
              fill_dot_count = fill_dot_count + 1
            elseif math.abs(dist - r_mid) <= 0.65 then
              bits = bit.bor(bits, DOT_BITS[dx_i][dy_i])
              has_track = true
            end
          end
        end
      end

      cells[c + 1] = braille_char(bits)
      if has_fill then
        local avg_frac = fill_frac_sum / fill_dot_count
        hls[c + 1] = pick_stop(fill_stops, avg_frac)
      elseif has_track then
        hls[c + 1] = track_hl
      else
        hls[c + 1] = nil
      end
    end

    local line, row_spans = pack_row(cells, hls, r)
    lines[r + 1] = line
    for i = 1, #row_spans do
      spans[#spans + 1] = row_spans[i]
    end
  end

  return { lines = lines, spans = spans }
end

function M.line(values, cols, rows, stops, mode)
  cols = math.max(1, math.floor(cols or 28))
  rows = math.max(1, math.floor(rows or 6))
  values = values or {}
  local line_stops = (type(stops) == 'table' and stops.fill) or stops or M.STOPS.green
  local track_hl = (type(stops) == 'table' and stops.track) or M.STOPS.track

  if #values == 0 then
    local lines = {}
    local spans = {}
    local mid = math.ceil(rows / 2)
    local msg = 'Play round 1 to light up'
    for r = 1, rows do
      if r == mid then
        lines[r] = center_ascii(msg, cols)
        spans[#spans + 1] = {
          row = r - 1,
          start_col = 0,
          end_col = #lines[r],
          hl = track_hl,
        }
      else
        lines[r] = string.rep(' ', cols)
      end
    end
    return { lines = lines, spans = spans }
  end

  local n = #values
  local min_v, max_v = values[1], values[1]
  for i = 2, n do
    if values[i] < min_v then min_v = values[i] end
    if values[i] > max_v then max_v = values[i] end
  end
  local span_v = max_v - min_v

  if mode == 'ascii' then
    local grid = {}
    for r = 1, rows do
      grid[r] = {}
      for c = 1, cols do grid[r][c] = ' ' end
    end

    local function plot_row(v)
      if span_v == 0 then
        return math.ceil(rows / 2)
      end
      local norm = (v - min_v) / span_v
      return clamp(rows - math.floor(norm * (rows - 1) + 0.5), 1, rows)
    end

    if n == 1 then
      local r = math.ceil(rows / 2)
      local c = math.ceil(cols / 2)
      grid[r][c] = '*'
    else
      local prev_c, prev_r = nil, nil
      for i = 1, n do
        local c = clamp(math.floor(((i - 1) / (n - 1)) * (cols - 1) + 0.5) + 1, 1, cols)
        local r = plot_row(values[i])
        if prev_c then
          local steps = math.max(math.abs(c - prev_c), math.abs(r - prev_r), 1)
          for s = 0, steps do
            local ic = math.floor(prev_c + (c - prev_c) * (s / steps) + 0.5)
            local ir = math.floor(prev_r + (r - prev_r) * (s / steps) + 0.5)
            if grid[ir][ic] == ' ' then grid[ir][ic] = '-' end
          end
        end
        grid[r][c] = '*'
        prev_c, prev_r = c, r
      end
    end

    local lines = {}
    local spans = {}
    local hl = pick_stop(line_stops, 0.7)
    for r = 1, rows do
      local line = pad_ascii(table.concat(grid[r]), cols)
      lines[r] = line
      if hl then
        -- Highlight non-space runs
        local i = 1
        while i <= #line do
          if line:sub(i, i) ~= ' ' then
            local j = i
            while j <= #line and line:sub(j, j) ~= ' ' do j = j + 1 end
            spans[#spans + 1] = {
              row = r - 1,
              start_col = i - 1,
              end_col = j - 1,
              hl = hl,
            }
            i = j
          else
            i = i + 1
          end
        end
      end
    end
    return { lines = lines, spans = spans }
  end

  -- Braille mode ('full' or '256')
  local W = cols * 2
  local H = rows * 4
  local grid = {}
  for r = 0, rows - 1 do
    grid[r] = {}
    for c = 0, cols - 1 do grid[r][c] = 0 end
  end

  local function set_dot(x, y)
    x = clamp(math.floor(x + 0.5), 0, W - 1)
    y = clamp(math.floor(y + 0.5), 0, H - 1)
    local c = math.floor(x / 2)
    local r = math.floor(y / 4)
    grid[r][c] = bit.bor(grid[r][c], DOT_BITS[x % 2][y % 4])
  end

  local function draw_seg(x0, y0, x1, y1)
    local steps = math.max(math.abs(x1 - x0), math.abs(y1 - y0), 1)
    for s = 0, steps do
      local t = s / steps
      set_dot(x0 + (x1 - x0) * t, y0 + (y1 - y0) * t)
    end
  end

  local function val_to_y(v)
    if span_v == 0 then
      return math.floor((H - 1) / 2)
    end
    local norm = (v - min_v) / span_v
    return clamp(math.floor((1 - norm) * (H - 3) + 1 + 0.5), 1, H - 2)
  end

  if n == 1 then
    local cx = math.floor((W - 1) / 2)
    local cy = math.floor((H - 1) / 2)
    set_dot(cx, cy)
    set_dot(math.min(W - 1, cx + 1), cy)
  else
    local px, py = nil, nil
    for i = 1, n do
      local x = math.floor(((i - 1) / (n - 1)) * (W - 1) + 0.5)
      local y = val_to_y(values[i])
      if px ~= nil then
        draw_seg(px, py, x, y)
      else
        set_dot(x, y)
      end
      px, py = x, y
    end
  end

  local lines = {}
  local spans = {}
  for r = 0, rows - 1 do
    local cells = {}
    local hls = {}
    for c = 0, cols - 1 do
      local bits = grid[r][c]
      cells[c + 1] = braille_char(bits)
      if bits ~= 0 then
        local frac = cols > 1 and (c / (cols - 1)) or 1
        hls[c + 1] = pick_stop(line_stops, frac)
      else
        hls[c + 1] = nil
      end
    end
    local line, row_spans = pack_row(cells, hls, r)
    lines[r + 1] = line
    for i = 1, #row_spans do
      spans[#spans + 1] = row_spans[i]
    end
  end

  return { lines = lines, spans = spans }
end

return M
