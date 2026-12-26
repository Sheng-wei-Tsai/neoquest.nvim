-- Supervisor for the `neoquest-link connect` helper subprocess.
-- Starts the helper via an argument list (never a shell string), passes the
-- target on stdin (never in process args), and exchanges newline-delimited JSON.
local M = {}
if jit and vim.fn.has('nvim-0.10') == 0 then jit.off(true, true) end

local fn = vim.fn
local MAX_LINE_BYTES = 8192

local function plugin_root()
  if vim.env.NEOQUEST_ROOT and vim.env.NEOQUEST_ROOT ~= '' then
    return vim.env.NEOQUEST_ROOT
  end
  local src = debug.getinfo(1, 'S').source
  if type(src) == 'string' and src:sub(1, 1) == '@' then
    local p = src:sub(2)
    -- .../lua/neoquest/arcade/link.lua -> 4 levels up
    return fn.fnamemodify(p, ':h:h:h:h')
  end
  return fn.getcwd()
end

function M.find_bin(override)
  local candidates = {}
  if type(override) == 'string' and override ~= '' then
    candidates[#candidates + 1] = override
  elseif vim.env.NEOQUEST_LINK_BIN and vim.env.NEOQUEST_LINK_BIN ~= '' then
    candidates[#candidates + 1] = vim.env.NEOQUEST_LINK_BIN
  else
    local root = plugin_root()
    candidates[#candidates + 1] = root .. '/link/neoquest-link'
    candidates[#candidates + 1] = root .. '/bin/neoquest-link'
    local in_path = fn.exepath('neoquest-link')
    if type(in_path) == 'string' and in_path ~= '' then
      candidates[#candidates + 1] = in_path
    end
  end
  for _, p in ipairs(candidates) do
    if fn.executable(p) == 1 then
      return p
    end
  end
  return nil
end

function M.valid_invite(s)
  if type(s) ~= 'string' then return false end
  if not s:match('^nq1%.') then return false end
  if s:find('[%z\1-\31\127%s]') then return false end
  local rest = s:sub(5)
  local before_code, code = rest:match('^(.+)%.([A-Za-z2-9]+)$')
  if not before_code or not code or #code ~= 6 then return false end
  local hostport, pin = before_code:match('^(.+)%.([A-Za-z0-9_%-]+)$')
  if not hostport or not pin or #pin ~= 43 then return false end
  if not hostport:find(':%d+$') then return false end
  return true
end

function M.valid_url(s)
  if type(s) ~= 'string' or #s == 0 or #s > 512 then return false end
  if s:find('[%z\1-\31\127%s]') then return false end
  if s:find('@', 1, true) then return false end
  if s:match('^wss://[^/]+') then return true end
  if s:match('^ws://127%.%d+%.%d+%.%d+:%d+') then return true end
  if s:match('^ws://%[::1%]:%d+') then return true end
  return false
end

function M.validate_target(target)
  if type(target) == 'table' then
    if type(target.invite) == 'string' and target.invite ~= '' then
      if not M.valid_invite(target.invite) then return nil, 'invalid_target' end
      return { invite = target.invite }, nil
    end
    if type(target.url) == 'string' and target.url ~= '' then
      if not M.valid_url(target.url) then return nil, 'invalid_target' end
      return { url = target.url }, nil
    end
    return nil, 'invalid_target'
  elseif type(target) == 'string' then
    if target:match('^nq1%.') then
      if not M.valid_invite(target) then return nil, 'invalid_target' end
      return { invite = target }, nil
    end
    if not M.valid_url(target) then return nil, 'invalid_target' end
    return { url = target }, nil
  end
  return nil, 'invalid_target'
end

-- Starts `neoquest-link connect` and returns a handle { send(tbl), stop() }.
function M.start(target, opts)
  opts = opts or {}
  local on_msg = opts.on_msg or function() end
  local on_status = opts.on_status or function() end

  local spec, terr = M.validate_target(target)
  if not spec then
    vim.schedule(function() on_status('invalid_target', 0) end)
    return nil, terr
  end

  local bin = M.find_bin(opts.bin)
  if not bin then
    vim.schedule(function() on_status('missing', 0) end)
    return nil, 'missing'
  end

  local h = {
    jid = nil,
    stopped = false,
    buf = '',
  }

  local function handle_line(line)
    if h.stopped then return end
    if #line == 0 then return end
    if #line > MAX_LINE_BYTES then
      h.stop()
      on_status('protocol_violation', 0)
      return
    end
    local ok, obj = pcall(vim.json.decode, line)
    if not ok or type(obj) ~= 'table' or type(obj.t) ~= 'string' then
      h.stop()
      on_status('protocol_violation', 0)
      return
    end
    if obj.t == 'link' then
      on_status(tostring(obj.status or 'offline'), tonumber(obj.rtt_ms) or 0)
    else
      on_msg(obj)
    end
  end

  local jid = fn.jobstart({ bin, 'connect' }, {
    stdout_buffered = false,
    stderr_buffered = false,
    on_stdout = function(_, data)
      if h.stopped or type(data) ~= 'table' then return end
      for i = 1, #data do
        local chunk = data[i]
        if i == 1 then
          h.buf = h.buf .. chunk
        else
          local completed = h.buf
          h.buf = chunk
          if #completed > 0 then
            vim.schedule(function() handle_line(completed) end)
          end
        end
        if #h.buf > MAX_LINE_BYTES then
          h.buf = ''
          vim.schedule(function()
            if not h.stopped then
              h.stop()
              on_status('protocol_violation', 0)
            end
          end)
          return
        end
      end
    end,
    on_exit = function(_, code)
      if h.stopped then return end
      h.stopped = true
      h.jid = nil
      vim.schedule(function()
        on_status('crashed', tonumber(code) or 1)
      end)
    end,
  })

  if type(jid) ~= 'number' or jid <= 0 then
    vim.schedule(function() on_status('missing', 0) end)
    return nil, 'spawn_failed'
  end
  h.jid = jid

  function h.send(tbl)
    if h.stopped or not h.jid then return false end
    local ok, encoded = pcall(vim.json.encode, tbl)
    if not ok or type(encoded) ~= 'string' or encoded:find('\n', 1, true) then
      return false
    end
    local sent = pcall(fn.chansend, h.jid, encoded .. '\n')
    return sent
  end

  function h.stop()
    if h.stopped then return end
    h.stopped = true
    local id = h.jid
    h.jid = nil
    if id then
      pcall(fn.chanclose, id, 'stdin')
      pcall(fn.jobstop, id)
    end
  end

  -- Send the target JSON line on stdin immediately (never in argv).
  h.send(spec)
  return h, nil
end

return M
