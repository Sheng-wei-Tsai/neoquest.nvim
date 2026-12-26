local M = {}
-- LuaJIT bundled with Neovim 0.9 miscompiles this module (values swap type mid-loop).
if jit and vim.fn.has('nvim-0.10') == 0 then jit.off(true, true) end

local api = vim.api
local fn = vim.fn
local bit = bit

local VALID_MODES = { full = true, ['256'] = true, ascii = true }

-- 2x2 Unicode quadrant block lookup indexed by 4-bit mask:
-- bit 0 (1): top-left, bit 1 (2): top-right, bit 2 (4): bottom-left, bit 3 (8): bottom-right
local QUAD_CHARS = {
  [0]  = ' ',
  [1]  = '▘',
  [2]  = '▝',
  [3]  = '▀',
  [4]  = '▖',
  [5]  = '▌',
  [6]  = '▞',
  [7]  = '▛',
  [8]  = '▗',
  [9]  = '▚',
  [10] = '▐',
  [11] = '▜',
  [12] = '▄',
  [13] = '▙',
  [14] = '▟',
  [15] = '█',
}

local function clamp(v, lo, hi)
  if v < lo then return lo end
  if v > hi then return hi end
  return v
end

local function pad_ascii(s, cols)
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
  axis    = 'NeoQuestCanvasAxis',
  center  = 'NeoQuestCanvasCenter',
  sub     = 'NeoQuestCanvasSub',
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
      NeoQuestCanvasAxis  = {},
      NeoQuestCanvasCenter = { bold = true },
      NeoQuestCanvasSub   = {},
    }
    for k, v in pairs(mono) do api.nvim_set_hl(0, k, v) end
    return
  end

  local defs = {
    NeoQuestRingBlue1   = { fg = '#56cfe1', ctermfg = 45,  bold = true },
    NeoQuestRingBlue2   = { fg = '#4895ef', ctermfg = 39,  bold = true },
    NeoQuestRingBlue3   = { fg = '#4361ee', ctermfg = 63,  bold = true },
    NeoQuestRingBlue4   = { fg = '#5e60ce', ctermfg = 62,  bold = true },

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

    NeoQuestCanvasTrack  = { fg = '#414868', ctermfg = 239 },
    NeoQuestCanvasAxis   = { fg = '#565f89', ctermfg = 242 },
    NeoQuestCanvasCenter = { fg = '#f0f4ff', ctermfg = 255, bold = true },
    NeoQuestCanvasSub    = { fg = '#9aa5ce', ctermfg = 248 },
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

-- Draw a solid 2x2 quadrant-block ring (with optional centered text inside the hollow middle),
-- or a clean labelled ASCII bar in 'ascii' mode.
function M.ring(pct, cols, rows, stops, mode, center_lines)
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
      elseif center_lines and r == mid + 1 and center_lines[2] then
        local sub = center_lines[2] .. (center_lines[3] and (' ' .. center_lines[3]) or '')
        lines[r] = center_ascii(sub, cols)
        spans[#spans + 1] = { row = r - 1, start_col = 0, end_col = #lines[r], hl = M.STOPS.sub }
      else
        lines[r] = string.rep(' ', cols)
      end
    end
    return { lines = lines, spans = spans }
  end

  -- 2x2 solid quadrant-block grid:
  -- Terminal cell aspect is ~1:2 (height ~ 2x width), so each 2x2 subpixel is ~0.5 col x 1.0 col.
  local W = cols * 2
  local H = rows * 2
  local cx = (W - 1) / 2
  local cy = (H - 1) / 2
  local max_rx = (cols - 0.5) / 2
  local max_ry = (rows - 0.25)
  local r_out = math.min(max_rx, max_ry)
  local r_in = r_out * ((rows <= 6) and 0.74 or 0.68)
  local fill_frac = p / 100

  -- Build cell arrays first so center_lines can be stamped cleanly inside the hollow middle
  local cell_grid = {}
  local hl_grid = {}
  local no_col = (vim.env.NO_COLOR ~= nil and vim.env.NO_COLOR ~= '')

  for r = 0, rows - 1 do
    cell_grid[r + 1] = {}
    hl_grid[r + 1] = {}
    for c = 0, cols - 1 do
      local fill_bits = 0
      local track_bits = 0
      local fill_frac_sum, fill_count = 0, 0

      for dy_i = 0, 1 do
        for dx_i = 0, 1 do
          local x = c * 2 + dx_i
          local y = r * 2 + dy_i
          local dx = (x - cx) * 0.5
          local dy = (y - cy) * 1.0
          local dist = math.sqrt(dx * dx + dy * dy)
          if dist >= r_in and dist <= r_out then
            local angle = math.atan2(dx, -dy)
            if angle < 0 then angle = angle + 2 * math.pi end
            local frac = angle / (2 * math.pi)
            local qbit = bit.lshift(1, dy_i * 2 + dx_i)
            if fill_frac > 0 and (fill_frac >= 1 or frac < fill_frac) then
              fill_bits = bit.bor(fill_bits, qbit)
              fill_frac_sum = fill_frac_sum + frac
              fill_count = fill_count + 1
            else
              track_bits = bit.bor(track_bits, qbit)
            end
          end
        end
      end

      if fill_bits ~= 0 then
        -- Render solid quadrant block for filled arc
        cell_grid[r + 1][c + 1] = QUAD_CHARS[fill_bits]
        local avg_frac = fill_frac_sum / fill_count
        hl_grid[r + 1][c + 1] = pick_stop(fill_stops, avg_frac)
      elseif track_bits ~= 0 then
        -- Clearly visible unfilled track (uses light shade in NO_COLOR so track != filled)
        cell_grid[r + 1][c + 1] = no_col and '░' or QUAD_CHARS[track_bits]
        hl_grid[r + 1][c + 1] = track_hl
      else
        cell_grid[r + 1][c + 1] = ' '
        hl_grid[r + 1][c + 1] = nil
      end
    end
  end

  -- Overlay optional centered labels INSIDE the hollow ring interior with a clear 1-cell margin
  if type(center_lines) == 'table' and #center_lines > 0 then
    local hole_w = math.max(0, math.floor(r_in * 2 - 2.2))
    local hole_h = math.max(0, math.floor(r_in - 0.5))
    local show_n = math.min(#center_lines, hole_h)
    if hole_w >= 4 and show_n >= 1 then
      local start_row = math.floor((rows - show_n) / 2) + 1
      for idx = 1, show_n do
        local txt = tostring(center_lines[idx] or '')
        -- Drop the unit instead of cutting it: "26 keys" becomes "26", not "26 key"
        if #txt > hole_w then txt = (txt:match('^(%S+)%s') or txt):sub(1, hole_w) end
        local row_i = start_row + idx - 1
        local start_col = math.floor((cols - #txt) / 2) + 1
        local lbl_hl = (idx == 1) and M.STOPS.center or M.STOPS.sub
        -- Verify the entire text span AND its immediate left/right neighbors are empty space
        local fits_with_gap = (row_i >= 1 and row_i <= rows and start_col >= 2 and (start_col + #txt) <= cols)
        if fits_with_gap then
          for k = -1, #txt do
            if cell_grid[row_i][start_col + k] ~= ' ' then
              fits_with_gap = false
              break
            end
          end
        end
        if fits_with_gap then
          for k = 1, #txt do
            local col_i = start_col + k - 1
            cell_grid[row_i][col_i] = txt:sub(k, k)
            hl_grid[row_i][col_i] = lbl_hl
          end
        end
      end
    end
  end

  local lines = {}
  local spans = {}
  for r = 1, rows do
    local line, row_spans = pack_row(cell_grid[r], hl_grid[r], r - 1)
    lines[r] = line
    for i = 1, #row_spans do
      spans[#spans + 1] = row_spans[i]
    end
  end
  return { lines = lines, spans = spans }
end

local function fmt_axis_val(v, unit)
  local u = unit or ''
  if v >= 100 then
    return string.format('%d%s', math.floor(v + 0.5), u)
  elseif v == math.floor(v) then
    return string.format('%d%s', v, u)
  else
    return string.format('%.1f%s', v, u)
  end
end

-- Bold interpolated 2x2 quadrant-block line chart with Y-axis min/max labels and baseline.
function M.line(values, cols, rows, stops, mode, opts)
  cols = math.max(1, math.floor(cols or 28))
  rows = math.max(1, math.floor(rows or 6))
  values = values or {}
  opts = opts or {}
  local line_stops = (type(stops) == 'table' and stops.fill) or stops or M.STOPS.green
  local track_hl = (type(stops) == 'table' and stops.track) or M.STOPS.track
  local axis_hl = M.STOPS.axis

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

  local show_axis = (cols >= 14 and rows >= 3)
  local label_w = show_axis and 5 or 0
  local plot_cols = show_axis and (cols - label_w - 1) or cols
  local plot_rows = show_axis and (rows - 1) or rows
  local max_lbl = show_axis and pad_ascii(fmt_axis_val(max_v, opts.unit), label_w) or ''
  local min_lbl = show_axis and pad_ascii(fmt_axis_val(min_v, opts.unit), label_w) or ''
  -- Right-align numeric axis labels
  if show_axis then
    local s_max = fmt_axis_val(max_v, opts.unit)
    if #s_max > label_w then s_max = s_max:sub(1, label_w) end
    max_lbl = string.rep(' ', label_w - #s_max) .. s_max

    local s_min = fmt_axis_val(min_v, opts.unit)
    if #s_min > label_w then s_min = s_min:sub(1, label_w) end
    min_lbl = string.rep(' ', label_w - #s_min) .. s_min
  end

  if mode == 'ascii' then
    local grid = {}
    for r = 1, plot_rows do
      grid[r] = {}
      for c = 1, plot_cols do grid[r][c] = ' ' end
    end

    local function val_row(v)
      if span_v == 0 then return math.ceil(plot_rows / 2) end
      local norm = (v - min_v) / span_v
      return clamp(plot_rows - math.floor(norm * (plot_rows - 1) + 0.5), 1, plot_rows)
    end

    if n == 1 then
      grid[math.ceil(plot_rows / 2)][math.ceil(plot_cols / 2)] = '#'
    else
      -- Smoothly interpolate across every plot column
      for c = 1, plot_cols do
        local pos = ((c - 1) / math.max(1, plot_cols - 1)) * (n - 1) + 1
        local i0 = math.floor(pos)
        local i1 = math.min(n, i0 + 1)
        local frac = pos - i0
        local v = values[i0] + (values[i1] - values[i0]) * frac
        local r = val_row(v)
        grid[r][c] = '#'
      end
    end

    local lines = {}
    local spans = {}
    local hl = pick_stop(line_stops, 0.7)
    for r = 1, plot_rows do
      local prefix = ''
      if show_axis then
        local lbl = (r == 1) and max_lbl or ((r == plot_rows) and min_lbl or string.rep(' ', label_w))
        prefix = lbl .. '|'
      end
      local body = table.concat(grid[r])
      local line = pad_ascii(prefix .. body, cols)
      lines[r] = line
      if show_axis then
        spans[#spans + 1] = { row = r - 1, start_col = 0, end_col = #prefix, hl = axis_hl }
      end
      if hl then
        local i = #prefix + 1
        while i <= #line do
          if line:sub(i, i) ~= ' ' then
            local j = i
            while j <= #line and line:sub(j, j) ~= ' ' do j = j + 1 end
            spans[#spans + 1] = { row = r - 1, start_col = i - 1, end_col = j - 1, hl = hl }
            i = j
          else
            i = i + 1
          end
        end
      end
    end
    if show_axis then
      local base = string.rep(' ', label_w) .. '+' .. string.rep('-', plot_cols)
      lines[rows] = pad_ascii(base, cols)
      spans[#spans + 1] = { row = rows - 1, start_col = 0, end_col = #lines[rows], hl = axis_hl }
    end
    return { lines = lines, spans = spans }
  end

  -- Bold solid 2x2 quadrant-block continuous curve with vertical thickness
  local W = plot_cols * 2
  local H = plot_rows * 2
  local grid = {}
  for r = 0, plot_rows - 1 do
    grid[r] = {}
    for c = 0, plot_cols - 1 do grid[r][c] = 0 end
  end

  local function set_px(x, y)
    x = clamp(math.floor(x + 0.5), 0, W - 1)
    y = clamp(math.floor(y + 0.5), 0, H - 1)
    local c = math.floor(x / 2)
    local r = math.floor(y / 2)
    local qbit = bit.lshift(1, (y % 2) * 2 + (x % 2))
    grid[r][c] = bit.bor(grid[r][c], qbit)
  end

  local function val_to_y(v)
    if span_v == 0 then
      return math.floor((H - 1) / 2)
    end
    local norm = (v - min_v) / span_v
    return clamp((1 - norm) * (H - 2), 0, H - 2)
  end

  if n == 1 then
    local cx = math.floor((W - 1) / 2)
    local cy = math.floor((H - 1) / 2)
    set_px(cx, cy)
    set_px(math.min(W - 1, cx + 1), cy)
    set_px(cx, math.min(H - 1, cy + 1))
    set_px(math.min(W - 1, cx + 1), math.min(H - 1, cy + 1))
  else
    -- Sample every horizontal subpixel x = 0..W-1 and connect vertically so there are zero gaps or dashes
    local prev_y = nil
    for x = 0, W - 1 do
      local pos = (x / math.max(1, W - 1)) * (n - 1) + 1
      local i0 = math.floor(pos)
      local i1 = math.min(n, i0 + 1)
      local frac = pos - i0
      local v = values[i0] + (values[i1] - values[i0]) * frac
      local y = math.floor(val_to_y(v) + 0.5)
      if prev_y ~= nil then
        local y_lo = math.min(prev_y, y)
        local y_hi = math.max(prev_y, y)
        for yy = y_lo, y_hi do
          set_px(x, yy)
          set_px(x, math.min(H - 1, yy + 1))
        end
      else
        set_px(x, y)
        set_px(x, math.min(H - 1, y + 1))
      end
      prev_y = y
    end
  end

  local lines = {}
  local spans = {}
  for r = 0, plot_rows - 1 do
    local cells = {}
    local hls = {}
    local col_out = 1
    if show_axis then
      local lbl = (r == 0) and max_lbl or ((r == plot_rows - 1) and min_lbl or string.rep(' ', label_w))
      for k = 1, #lbl do
        cells[col_out] = lbl:sub(k, k)
        hls[col_out] = axis_hl
        col_out = col_out + 1
      end
      cells[col_out] = '│'
      hls[col_out] = axis_hl
      col_out = col_out + 1
    end
    for c = 0, plot_cols - 1 do
      local bits = grid[r][c]
      cells[col_out] = QUAD_CHARS[bits]
      if bits ~= 0 then
        local frac = plot_cols > 1 and (c / (plot_cols - 1)) or 1
        hls[col_out] = pick_stop(line_stops, frac)
      else
        hls[col_out] = nil
      end
      col_out = col_out + 1
    end
    local line, row_spans = pack_row(cells, hls, r)
    lines[r + 1] = line
    for i = 1, #row_spans do
      spans[#spans + 1] = row_spans[i]
    end
  end

  if show_axis then
    local cells, hls = {}, {}
    local col_out = 1
    for _ = 1, label_w do
      cells[col_out] = ' '
      hls[col_out] = axis_hl
      col_out = col_out + 1
    end
    cells[col_out] = '└'
    hls[col_out] = axis_hl
    col_out = col_out + 1
    for _ = 1, plot_cols do
      cells[col_out] = '─'
      hls[col_out] = axis_hl
      col_out = col_out + 1
    end
    local line, row_spans = pack_row(cells, hls, rows - 1)
    lines[rows] = line
    for i = 1, #row_spans do
      spans[#spans + 1] = row_spans[i]
    end
  end

  return { lines = lines, spans = spans }
end

return M
