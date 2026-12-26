-- NeoQuest hands-on coding engine: safe pure-Lua 5.1 Python expression subset
local M = {}

local MAX_LEN = 180
local MAX_DEPTH = 24
local MAX_STEPS = 256
local MAX_INT = 1000000000000

M.MAX_LEN = MAX_LEN
M.MAX_DEPTH = MAX_DEPTH
M.MAX_INT = MAX_INT

local ALLOWED_CALLS = {
  min = true,
  max = true,
  len = true,
}

local FORBIDDEN_KW = {
  None = true,
  as = true,
  assert = true,
  async = true,
  await = true,
  ["break"] = true,
  class = true,
  continue = true,
  def = true,
  del = true,
  elif = true,
  ["else"] = true,
  except = true,
  finally = true,
  ["for"] = true,
  from = true,
  global = true,
  ["if"] = true,
  import = true,
  ["in"] = true,
  is = true,
  lambda = true,
  nonlocal = true,
  pass = true,
  raise = true,
  ["return"] = true,
  try = true,
  ["while"] = true,
  with = true,
  yield = true,
}

local UNSUPPORTED_TWO = {
  ["**"] = true,
  ["<<"] = true,
  [">>"] = true,
  [":="] = true,
  ["+="] = true,
  ["-="] = true,
  ["*="] = true,
  ["/="] = true,
  ["%="] = true,
  ["->"] = true,
}

local COMP_OPS = {
  ["=="] = true,
  ["!="] = true,
  ["<"] = true,
  ["<="] = true,
  [">"] = true,
  [">="] = true,
}

local function is_digit(b)
  return b ~= nil and b >= 48 and b <= 57
end

local function is_ident_start(b)
  return b ~= nil and ((b >= 65 and b <= 90) or (b >= 97 and b <= 122) or b == 95)
end

local function is_ident_part(b)
  return is_ident_start(b) or is_digit(b)
end

local function tokenize(text)
  if type(text) ~= "string" then
    return nil, "expression must be a string"
  end
  local n = #text
  if n == 0 then
    return nil, "empty expression"
  end
  if n > MAX_LEN then
    return nil, "expression exceeds 180-byte limit"
  end

  local tokens = {}
  local i = 1
  while i <= n do
    local b = string.byte(text, i)
    if b == 32 or b == 9 or b == 10 or b == 13 then
      i = i + 1
    elseif is_digit(b) then
      local start = i
      while i <= n and is_digit(string.byte(text, i)) do
        i = i + 1
      end
      local nb = string.byte(text, i)
      if nb == 46 then
        return nil, "floats are not supported at position " .. start
      end
      if is_ident_start(nb) then
        return nil, "invalid integer literal at position " .. start
      end
      local raw = string.sub(text, start, i - 1)
      if #raw > 1 and string.byte(raw, 1) == 48 then
        return nil, "leading zeros are not allowed at position " .. start
      end
      if #raw > 13 then
        return nil, "integer literal out of bounds at position " .. start
      end
      local val = tonumber(raw)
      if not val or val > MAX_INT then
        return nil, "integer literal out of bounds at position " .. start
      end
      tokens[#tokens + 1] = { kind = "INT", value = val, raw = raw, pos = start }
    elseif is_ident_start(b) then
      local start = i
      while i <= n and is_ident_part(string.byte(text, i)) do
        i = i + 1
      end
      local word = string.sub(text, start, i - 1)
      if word == "True" then
        tokens[#tokens + 1] = { kind = "BOOL", value = true, raw = word, pos = start }
      elseif word == "False" then
        tokens[#tokens + 1] = { kind = "BOOL", value = false, raw = word, pos = start }
      elseif word == "and" or word == "or" or word == "not" then
        tokens[#tokens + 1] = { kind = "OP", value = word, raw = word, pos = start }
      elseif FORBIDDEN_KW[word] then
        return nil, "unsupported keyword '" .. word .. "' at position " .. start
      else
        tokens[#tokens + 1] = { kind = "IDENT", value = word, raw = word, pos = start }
      end
    else
      local two = string.sub(text, i, i + 1)
      if two == "//" or two == "==" or two == "!=" or two == "<=" or two == ">=" then
        tokens[#tokens + 1] = { kind = "OP", value = two, raw = two, pos = i }
        i = i + 2
      elseif UNSUPPORTED_TWO[two] then
        return nil, "unsupported operator '" .. two .. "' at position " .. i
      else
        local ch = string.sub(text, i, i)
        if ch == "+" or ch == "-" or ch == "*" or ch == "%" or ch == "<" or ch == ">" then
          tokens[#tokens + 1] = { kind = "OP", value = ch, raw = ch, pos = i }
          i = i + 1
        elseif ch == "(" or ch == ")" or ch == "[" or ch == "]" or ch == "," then
          tokens[#tokens + 1] = { kind = "PUNCT", value = ch, raw = ch, pos = i }
          i = i + 1
        elseif ch == "/" then
          return nil, "float division '/' is not supported (use '//') at position " .. i
        elseif ch == "=" then
          return nil, "assignment '=' is not supported (use '==') at position " .. i
        elseif ch == "'" or ch == '"' then
          return nil, "string literals are not supported at position " .. i
        elseif ch == "." then
          return nil, "floats and attribute access '.' are not supported at position " .. i
        else
          return nil, "unexpected character at position " .. i
        end
      end
    end
  end

  if #tokens == 0 then
    return nil, "empty expression"
  end
  tokens[#tokens + 1] = { kind = "EOF", value = "", raw = "end of input", pos = n + 1 }
  return tokens
end

local parse_expr

local function peek(p)
  return p.tokens[p.pos]
end

local function consume(p)
  local tok = p.tokens[p.pos]
  p.pos = p.pos + 1
  return tok
end

local function enter_depth(p)
  p.depth = p.depth + 1
  if p.depth > MAX_DEPTH then
    return "expression nesting exceeds depth limit"
  end
  return nil
end

local function leave_depth(p)
  p.depth = p.depth - 1
end

local function parse_primary(p)
  local tok = peek(p)
  if tok.kind == "INT" or tok.kind == "BOOL" then
    consume(p)
    return { tag = "lit", value = tok.value }
  end

  if tok.kind == "IDENT" then
    consume(p)
    local nxt = peek(p)
    if nxt.kind == "PUNCT" and nxt.value == "(" then
      if not ALLOWED_CALLS[tok.value] then
        return nil, "unsupported function '" .. tok.value .. "' at position " .. tok.pos
      end
      local derr = enter_depth(p)
      if derr then
        return nil, derr
      end
      consume(p)
      if peek(p).kind == "PUNCT" and peek(p).value == ")" then
        leave_depth(p)
        return nil, "function '" .. tok.value .. "' requires at least one argument"
      end
      local args = {}
      while true do
        local arg, aerr = parse_expr(p)
        if aerr then
          leave_depth(p)
          return nil, aerr
        end
        args[#args + 1] = arg
        local sep = peek(p)
        if sep.kind == "PUNCT" and sep.value == "," then
          consume(p)
        else
          break
        end
      end
      local close = peek(p)
      if close.kind ~= "PUNCT" or close.value ~= ")" then
        leave_depth(p)
        return nil, "expected ')' at position " .. close.pos
      end
      consume(p)
      leave_depth(p)
      if tok.value == "len" and #args ~= 1 then
        return nil, "len() takes exactly 1 argument"
      end
      return { tag = "call", name = tok.value, args = args }
    end
    return { tag = "var", name = tok.value }
  end

  if tok.kind == "PUNCT" and tok.value == "(" then
    local derr = enter_depth(p)
    if derr then
      return nil, derr
    end
    consume(p)
    local inner, err = parse_expr(p)
    if err then
      leave_depth(p)
      return nil, err
    end
    local close = peek(p)
    if close.kind ~= "PUNCT" or close.value ~= ")" then
      leave_depth(p)
      return nil, "expected ')' at position " .. close.pos
    end
    consume(p)
    leave_depth(p)
    return inner
  end

  return nil, "unexpected " .. tok.raw .. " at position " .. tok.pos
end

local function parse_postfix(p)
  local node, err = parse_primary(p)
  if err then
    return nil, err
  end
  while peek(p).kind == "PUNCT" and peek(p).value == "[" do
    local derr = enter_depth(p)
    if derr then
      return nil, derr
    end
    consume(p)
    local idx, ierr = parse_expr(p)
    if ierr then
      leave_depth(p)
      return nil, ierr
    end
    local close = peek(p)
    if close.kind ~= "PUNCT" or close.value ~= "]" then
      leave_depth(p)
      return nil, "expected ']' at position " .. close.pos
    end
    consume(p)
    leave_depth(p)
    node = { tag = "index", target = node, index = idx }
  end
  return node
end

local function parse_unary(p)
  local tok = peek(p)
  if tok.kind == "OP" and (tok.value == "+" or tok.value == "-") then
    local derr = enter_depth(p)
    if derr then
      return nil, derr
    end
    consume(p)
    local inner, err = parse_unary(p)
    leave_depth(p)
    if err then
      return nil, err
    end
    return { tag = "unary", op = tok.value, expr = inner }
  end
  return parse_postfix(p)
end

local function parse_mul(p)
  local first, err = parse_unary(p)
  if err then
    return nil, err
  end
  local ops, rest = {}, {}
  while true do
    local tok = peek(p)
    if tok.kind == "OP" and (tok.value == "*" or tok.value == "//" or tok.value == "%") then
      consume(p)
      local rhs, rerr = parse_unary(p)
      if rerr then
        return nil, rerr
      end
      ops[#ops + 1] = tok.value
      rest[#rest + 1] = rhs
    else
      break
    end
  end
  if #ops == 0 then
    return first
  end
  return { tag = "arith", first = first, ops = ops, rest = rest }
end

local function parse_add(p)
  local first, err = parse_mul(p)
  if err then
    return nil, err
  end
  local ops, rest = {}, {}
  while true do
    local tok = peek(p)
    if tok.kind == "OP" and (tok.value == "+" or tok.value == "-") then
      consume(p)
      local rhs, rerr = parse_mul(p)
      if rerr then
        return nil, rerr
      end
      ops[#ops + 1] = tok.value
      rest[#rest + 1] = rhs
    else
      break
    end
  end
  if #ops == 0 then
    return first
  end
  return { tag = "arith", first = first, ops = ops, rest = rest }
end

local function parse_cmp(p)
  local first, err = parse_add(p)
  if err then
    return nil, err
  end
  local ops, rest = {}, {}
  while true do
    local tok = peek(p)
    if tok.kind == "OP" and COMP_OPS[tok.value] then
      consume(p)
      local rhs, rerr = parse_add(p)
      if rerr then
        return nil, rerr
      end
      ops[#ops + 1] = tok.value
      rest[#rest + 1] = rhs
    else
      break
    end
  end
  if #ops == 0 then
    return first
  end
  return { tag = "cmp", first = first, ops = ops, rest = rest }
end

local function parse_not(p)
  local tok = peek(p)
  if tok.kind == "OP" and tok.value == "not" then
    local derr = enter_depth(p)
    if derr then
      return nil, derr
    end
    consume(p)
    local inner, err = parse_not(p)
    leave_depth(p)
    if err then
      return nil, err
    end
    return { tag = "not", expr = inner }
  end
  return parse_cmp(p)
end

local function parse_and(p)
  local first, err = parse_not(p)
  if err then
    return nil, err
  end
  local items = { first }
  while peek(p).kind == "OP" and peek(p).value == "and" do
    consume(p)
    local rhs, rerr = parse_not(p)
    if rerr then
      return nil, rerr
    end
    items[#items + 1] = rhs
  end
  if #items == 1 then
    return first
  end
  return { tag = "and", items = items }
end

parse_expr = function(p)
  local first, err = parse_and(p)
  if err then
    return nil, err
  end
  local items = { first }
  while peek(p).kind == "OP" and peek(p).value == "or" do
    consume(p)
    local rhs, rerr = parse_and(p)
    if rerr then
      return nil, rerr
    end
    items[#items + 1] = rhs
  end
  if #items == 1 then
    return first
  end
  return { tag = "or", items = items }
end

local function compile(text)
  local tokens, terr = tokenize(text)
  if terr then
    return nil, terr
  end
  local p = { tokens = tokens, pos = 1, depth = 0 }
  local ast, perr = parse_expr(p)
  if perr then
    return nil, perr
  end
  local trailing = peek(p)
  if trailing.kind ~= "EOF" then
    return nil, "unexpected " .. trailing.raw .. " at position " .. trailing.pos
  end
  return ast
end

local function is_truthy(v)
  local t = type(v)
  if t == "boolean" then
    return v
  elseif t == "number" then
    return v ~= 0
  elseif t == "table" then
    return #v > 0
  end
  return false
end

local function as_int(v, ctx)
  local t = type(v)
  if t == "number" then
    if v == 0 then
      return 0
    end
    return v
  elseif t == "boolean" then
    return v and 1 or 0
  end
  return nil, ctx .. " expects an integer"
end

local function check_int_bounds(v)
  if v ~= v or v < -MAX_INT or v > MAX_INT then
    return nil, "integer overflow"
  end
  if v == 0 then
    v = 0
  end
  return v
end

local function validate_env_value(val, name, depth)
  local t = type(val)
  if t == "boolean" then
    return val
  elseif t == "number" then
    if val ~= val or val < -MAX_INT or val > MAX_INT or math.floor(val) ~= val then
      return nil, "variable '" .. name .. "' is not a bounded integer"
    end
    if val == 0 then
      val = 0
    end
    return val
  elseif t == "table" then
    if depth > 4 then
      return nil, "variable '" .. name .. "' nesting too deep"
    end
    local count = 0
    for k, _ in pairs(val) do
      if type(k) ~= "number" or k < 1 or math.floor(k) ~= k then
        return nil, "variable '" .. name .. "' must be a list"
      end
      count = count + 1
    end
    for idx = 1, count do
      if val[idx] == nil then
        return nil, "variable '" .. name .. "' must be a contiguous list"
      end
      local _, verr = validate_env_value(val[idx], name, depth + 1)
      if verr then
        return nil, verr
      end
    end
    return val
  end
  return nil, "unsupported type for variable '" .. name .. "'"
end

local function apply_arith(op, left, right)
  local a, aerr = as_int(left, "operator '" .. op .. "'")
  if aerr then
    return nil, aerr
  end
  local b, berr = as_int(right, "operator '" .. op .. "'")
  if berr then
    return nil, berr
  end

  if op == "+" then
    return check_int_bounds(a + b)
  elseif op == "-" then
    return check_int_bounds(a - b)
  elseif op == "*" then
    if a == 0 or b == 0 then
      return 0
    end
    if math.abs(a) > MAX_INT / math.abs(b) then
      return nil, "integer overflow"
    end
    return check_int_bounds(a * b)
  elseif op == "//" or op == "%" then
    if b == 0 then
      return nil, (op == "//") and "integer division by zero" or "integer modulo by zero"
    end
    local q = math.floor(a / b)
    local r = a - q * b
    if b > 0 then
      while r < 0 do
        q = q - 1
        r = r + b
      end
      while r >= b do
        q = q + 1
        r = r - b
      end
    else
      while r > 0 do
        q = q - 1
        r = r + b
      end
      while r <= b do
        q = q + 1
        r = r - b
      end
    end
    if op == "//" then
      return check_int_bounds(q)
    end
    return check_int_bounds(r)
  end
  return nil, "unknown arithmetic operator"
end

local function lists_equal(a, b, depth)
  if depth > 4 then
    return nil, "list comparison too deep"
  end
  if #a ~= #b then
    return false
  end
  for i = 1, #a do
    local x, y = a[i], b[i]
    local tx, ty = type(x), type(y)
    if tx == "table" and ty == "table" then
      local eq, err = lists_equal(x, y, depth + 1)
      if err then
        return nil, err
      end
      if not eq then
        return false
      end
    elseif tx == "table" or ty == "table" then
      return false
    else
      local ix = as_int(x, "comparison")
      local iy = as_int(y, "comparison")
      if ix ~= iy then
        return false
      end
    end
  end
  return true
end

local function apply_cmp(op, left, right)
  local tl, tr = type(left), type(right)
  if tl == "table" or tr == "table" then
    if op == "==" or op == "!=" then
      if tl ~= tr then
        return op == "!="
      end
      local eq, err = lists_equal(left, right, 1)
      if err then
        return nil, err
      end
      if op == "==" then
        return eq
      end
      return not eq
    end
    return nil, "ordering '" .. op .. "' is not supported on lists"
  end

  local a, aerr = as_int(left, "comparison")
  if aerr then
    return nil, aerr
  end
  local b, berr = as_int(right, "comparison")
  if berr then
    return nil, berr
  end

  if op == "==" then
    return a == b
  elseif op == "!=" then
    return a ~= b
  elseif op == "<" then
    return a < b
  elseif op == "<=" then
    return a <= b
  elseif op == ">" then
    return a > b
  elseif op == ">=" then
    return a >= b
  end
  return nil, "unknown comparison operator"
end

local eval_node

local function eval_call(name, arg_nodes, env, state)
  local vals = {}
  for i = 1, #arg_nodes do
    local v, err = eval_node(arg_nodes[i], env, state)
    if err then
      return nil, err
    end
    vals[i] = v
  end

  if name == "len" then
    if #vals ~= 1 then
      return nil, "len() takes exactly 1 argument"
    end
    if type(vals[1]) ~= "table" then
      return nil, "len() expects a list"
    end
    return #vals[1]
  end

  local items
  if #vals == 1 then
    if type(vals[1]) ~= "table" then
      return nil, name .. "() with 1 argument expects a list"
    end
    if #vals[1] == 0 then
      return nil, name .. "() arg is an empty list"
    end
    items = vals[1]
  else
    items = vals
  end

  local best = items[1]
  local best_num, berr = as_int(best, name .. "()")
  if berr then
    return nil, berr
  end
  local pick_min = (name == "min")
  for i = 2, #items do
    local cur = items[i]
    local cur_num, cerr = as_int(cur, name .. "()")
    if cerr then
      return nil, cerr
    end
    if (pick_min and cur_num < best_num) or ((not pick_min) and cur_num > best_num) then
      best = cur
      best_num = cur_num
    end
  end
  return best
end

local function eval_inner(node, env, state)
  local tag = node.tag
  if tag == "lit" then
    return node.value
  elseif tag == "var" then
    local v = env[node.name]
    if v == nil then
      return nil, "undefined variable '" .. node.name .. "'"
    end
    return validate_env_value(v, node.name, 0)
  elseif tag == "unary" then
    local val, err = eval_node(node.expr, env, state)
    if err then
      return nil, err
    end
    local num, nerr = as_int(val, "unary '" .. node.op .. "'")
    if nerr then
      return nil, nerr
    end
    if node.op == "-" then
      return check_int_bounds(-num)
    end
    return num
  elseif tag == "not" then
    local val, err = eval_node(node.expr, env, state)
    if err then
      return nil, err
    end
    return not is_truthy(val)
  elseif tag == "and" then
    local val, err
    for i = 1, #node.items do
      val, err = eval_node(node.items[i], env, state)
      if err then
        return nil, err
      end
      if not is_truthy(val) then
        return val
      end
    end
    return val
  elseif tag == "or" then
    local val, err
    for i = 1, #node.items do
      val, err = eval_node(node.items[i], env, state)
      if err then
        return nil, err
      end
      if is_truthy(val) then
        return val
      end
    end
    return val
  elseif tag == "arith" then
    local acc, err = eval_node(node.first, env, state)
    if err then
      return nil, err
    end
    for i = 1, #node.ops do
      local rhs, rerr = eval_node(node.rest[i], env, state)
      if rerr then
        return nil, rerr
      end
      acc, err = apply_arith(node.ops[i], acc, rhs)
      if err then
        return nil, err
      end
    end
    return acc
  elseif tag == "cmp" then
    local left, err = eval_node(node.first, env, state)
    if err then
      return nil, err
    end
    for i = 1, #node.ops do
      local right, rerr = eval_node(node.rest[i], env, state)
      if rerr then
        return nil, rerr
      end
      local ok, cerr = apply_cmp(node.ops[i], left, right)
      if cerr then
        return nil, cerr
      end
      if not ok then
        return false
      end
      left = right
    end
    return true
  elseif tag == "call" then
    return eval_call(node.name, node.args, env, state)
  elseif tag == "index" then
    local target, terr = eval_node(node.target, env, state)
    if terr then
      return nil, terr
    end
    if type(target) ~= "table" then
      return nil, "object is not subscriptable"
    end
    local idx, ierr = eval_node(node.index, env, state)
    if ierr then
      return nil, ierr
    end
    if type(idx) ~= "number" then
      return nil, "list index must be an integer"
    end
    local n = #target
    local i = idx
    if i < 0 then
      i = i + n
    end
    if i < 0 or i >= n then
      return nil, "list index out of range"
    end
    local elem = target[i + 1]
    if elem == nil then
      return nil, "list index out of range"
    end
    return elem
  end
  return nil, "internal evaluation error"
end

eval_node = function(node, env, state)
  state.steps = state.steps + 1
  if state.steps > MAX_STEPS then
    return nil, "evaluation step limit exceeded"
  end
  state.depth = state.depth + 1
  if state.depth > MAX_DEPTH then
    state.depth = state.depth - 1
    return nil, "evaluation depth limit exceeded"
  end
  local val, err = eval_inner(node, env, state)
  state.depth = state.depth - 1
  return val, err
end

local function eval_ast(ast, env)
  if env == nil then
    env = {}
  elseif type(env) ~= "table" then
    return nil, "env must be a table"
  end
  local state = { depth = 0, steps = 0 }
  return eval_node(ast, env, state)
end

function M.eval(text, env)
  local ast, cerr = compile(text)
  if cerr then
    return nil, cerr
  end
  return eval_ast(ast, env)
end

local function format_val(v)
  local t = type(v)
  if t == "boolean" then
    return v and "True" or "False"
  elseif t == "number" then
    if v == 0 then
      return "0"
    end
    return tostring(v)
  elseif t == "table" then
    local parts = {}
    for i = 1, #v do
      parts[i] = format_val(v[i])
    end
    return "[" .. table.concat(parts, ", ") .. "]"
  end
  return tostring(v)
end

local function format_env(env)
  if type(env) ~= "table" then
    return ""
  end
  local keys = {}
  for k, _ in pairs(env) do
    if type(k) == "string" then
      keys[#keys + 1] = k
    end
  end
  table.sort(keys)
  local parts = {}
  for i = 1, #keys do
    local k = keys[i]
    parts[i] = k .. "=" .. format_val(env[k])
  end
  return table.concat(parts, ", ")
end

function M.check(task, text)
  if type(task) ~= "table" or type(task.tests) ~= "table" or #task.tests == 0 then
    return false, "invalid task definition"
  end
  if type(text) ~= "string" then
    return false, "invalid input: expected expression string"
  end
  local ast, cerr = compile(text)
  if cerr then
    return false, "invalid expression: " .. cerr
  end

  local total = #task.tests
  for i = 1, total do
    local tc = task.tests[i]
    if type(tc) ~= "table" or type(tc.env) ~= "table" or tc.expected == nil then
      return false, "invalid test case " .. i
    end
    local got, rerr = eval_ast(ast, tc.env)
    if rerr then
      return false, string.format("case %d (%s): %s", i, format_env(tc.env), rerr)
    end
    if type(got) ~= type(tc.expected) or got ~= tc.expected then
      return false, string.format(
        "case %d (%s): expected %s, got %s",
        i,
        format_env(tc.env),
        format_val(tc.expected),
        format_val(got)
      )
    end
  end
  return true, string.format("passed %d/%d cases", total, total)
end

M.labs = {
  {
    id = "fundamentals",
    title = "Fundamentals",
    tasks = {
      {
        title = "Ceiling Page Count",
        brief = "Return pages needed for items >= 0 with page size > 0 using integer math (0 items need 0 pages).",
        signature = "def pages(items, size):",
        hint = "Add size - 1 before floor-dividing by size so remainders round up.",
        solution = "(items + size - 1) // size",
        tests = {
          { env = { items = 0, size = 10 }, expected = 0 },
          { env = { items = 1, size = 10 }, expected = 1 },
          { env = { items = 20, size = 10 }, expected = 2 },
          { env = { items = 21, size = 10 }, expected = 3 },
          { env = { items = 7, size = 1 }, expected = 7 },
        },
      },
      {
        title = "Clamp Value",
        brief = "Clamp integer x into the closed interval [lo, hi], where lo <= hi.",
        signature = "def clamp(x, lo, hi):",
        hint = "Combine min and max to enforce both lower and upper bounds.",
        solution = "max(lo, min(x, hi))",
        tests = {
          { env = { x = 5, lo = 0, hi = 10 }, expected = 5 },
          { env = { x = -3, lo = 0, hi = 10 }, expected = 0 },
          { env = { x = 15, lo = 0, hi = 10 }, expected = 10 },
          { env = { x = 7, lo = 7, hi = 7 }, expected = 7 },
          { env = { x = -10, lo = -5, hi = -1 }, expected = -5 },
        },
      },
      {
        title = "Safe Divisibility Check",
        brief = "Return True if d is non-zero and divides n evenly, else False without dividing by zero.",
        signature = "def divides(n, d):",
        hint = "Use short-circuiting 'and' to guard against d == 0 before taking n % d.",
        solution = "d != 0 and n % d == 0",
        tests = {
          { env = { n = 12, d = 4 }, expected = true },
          { env = { n = 12, d = 5 }, expected = false },
          { env = { n = 12, d = 0 }, expected = false },
          { env = { n = 0, d = 7 }, expected = true },
          { env = { n = -18, d = 6 }, expected = true },
        },
      },
    },
  },
  {
    id = "data_structures",
    title = "Data Structures",
    tasks = {
      {
        title = "Safe Index Match",
        brief = "Return True if 0 <= i < len(xs) and xs[i] == target, else False safely.",
        signature = "def at_eq(xs, i, target):",
        hint = "Chain bounds checks before indexing xs[i] with 'and'.",
        solution = "0 <= i < len(xs) and xs[i] == target",
        tests = {
          { env = { xs = { 10, 20, 30 }, i = 1, target = 20 }, expected = true },
          { env = { xs = { 10, 20, 30 }, i = 3, target = 30 }, expected = false },
          { env = { xs = { 10, 20, 30 }, i = -1, target = 30 }, expected = false },
          { env = { xs = {}, i = 0, target = 0 }, expected = false },
          { env = { xs = { 5 }, i = 0, target = 5 }, expected = true },
        },
      },
      {
        title = "Ring Buffer Next Slot",
        brief = "Return the element in non-empty circular buffer buf located step positions ahead of head.",
        signature = "def ring_peek(buf, head, step):",
        hint = "Wrap (head + step) using modulo len(buf) before indexing.",
        solution = "buf[(head + step) % len(buf)]",
        tests = {
          { env = { buf = { 4, 8, 15, 16 }, head = 1, step = 2 }, expected = 16 },
          { env = { buf = { 4, 8, 15, 16 }, head = 3, step = 2 }, expected = 8 },
          { env = { buf = { 4, 8, 15, 16 }, head = 0, step = -1 }, expected = 16 },
          { env = { buf = { 99 }, head = 0, step = 5 }, expected = 99 },
          { env = { buf = { 10, 20, 30 }, head = 2, step = 4 }, expected = 10 },
        },
      },
      {
        title = "Heap Parent Value",
        brief = "Return the parent value of node i in 0-indexed binary heap h; for root i == 0 return h[0].",
        signature = "def heap_parent(h, i):",
        hint = "A non-root node at index i has parent (i - 1) // 2; floor the index at 0.",
        solution = "h[max(0, (i - 1) // 2)]",
        tests = {
          { env = { h = { 1, 3, 5, 7, 9, 11, 13 }, i = 0 }, expected = 1 },
          { env = { h = { 1, 3, 5, 7, 9, 11, 13 }, i = 1 }, expected = 1 },
          { env = { h = { 1, 3, 5, 7, 9, 11, 13 }, i = 2 }, expected = 1 },
          { env = { h = { 1, 3, 5, 7, 9, 11, 13 }, i = 4 }, expected = 3 },
          { env = { h = { 1, 3, 5, 7, 9, 11, 13 }, i = 6 }, expected = 5 },
        },
      },
    },
  },
  {
    id = "algorithms",
    title = "Algorithms",
    tasks = {
      {
        title = "Binary Search Midpoint",
        brief = "Return the element at the lower midpoint of sorted arr slice [lo, hi] (0 <= lo <= hi < len(arr)).",
        signature = "def mid_val(arr, lo, hi):",
        hint = "Compute lo + (hi - lo) // 2 and index into arr.",
        solution = "arr[lo + (hi - lo) // 2]",
        tests = {
          { env = { arr = { 2, 4, 6, 8, 10 }, lo = 0, hi = 4 }, expected = 6 },
          { env = { arr = { 2, 4, 6, 8, 10 }, lo = 0, hi = 3 }, expected = 4 },
          { env = { arr = { 2, 4, 6, 8, 10 }, lo = 3, hi = 4 }, expected = 8 },
          { env = { arr = { 42 }, lo = 0, hi = 0 }, expected = 42 },
        },
      },
      {
        title = "Interval Overlap Length",
        brief = "Return the overlap length of intervals [a1, a2] and [b1, b2] (a1 <= a2, b1 <= b2), or 0 if disjoint.",
        signature = "def overlap(a1, a2, b1, b2):",
        hint = "Subtract the larger start from the smaller end, then floor at 0.",
        solution = "max(0, min(a2, b2) - max(a1, b1))",
        tests = {
          { env = { a1 = 1, a2 = 5, b1 = 3, b2 = 8 }, expected = 2 },
          { env = { a1 = 1, a2 = 3, b1 = 5, b2 = 8 }, expected = 0 },
          { env = { a1 = 2, a2 = 6, b1 = 6, b2 = 9 }, expected = 0 },
          { env = { a1 = 0, a2 = 10, b1 = 3, b2 = 7 }, expected = 4 },
          { env = { a1 = -5, a2 = 2, b1 = -2, b2 = 5 }, expected = 4 },
        },
      },
      {
        title = "Local Peak Detector",
        brief = "Return True if a[i] is strictly greater than all existing immediate neighbors in non-empty a.",
        signature = "def is_peak(a, i):",
        hint = "Use short-circuit 'or' to skip left check at i == 0 and right check at i == len(a) - 1.",
        solution = "(i == 0 or a[i] > a[i - 1]) and (i == len(a) - 1 or a[i] > a[i + 1])",
        tests = {
          { env = { a = { 1, 5, 3 }, i = 1 }, expected = true },
          { env = { a = { 1, 5, 5 }, i = 1 }, expected = false },
          { env = { a = { 9, 4, 2 }, i = 0 }, expected = true },
          { env = { a = { 1, 3, 7 }, i = 2 }, expected = true },
          { env = { a = { 42 }, i = 0 }, expected = true },
        },
      },
    },
  },
  {
    id = "systems_math",
    title = "Systems Capacity & Retry Math",
    tasks = {
      {
        title = "Replica Autoscaler",
        brief = "Return pods needed for rps at per_pod (> 0) capacity each, rounded up and clamped to [min_p, max_p].",
        signature = "def replicas(rps, per_pod, min_p, max_p):",
        hint = "Compute ceiling division for raw pods, then clamp between min_p and max_p.",
        solution = "max(min_p, min(max_p, (rps + per_pod - 1) // per_pod))",
        tests = {
          { env = { rps = 0, per_pod = 100, min_p = 2, max_p = 10 }, expected = 2 },
          { env = { rps = 250, per_pod = 100, min_p = 2, max_p = 10 }, expected = 3 },
          { env = { rps = 500, per_pod = 100, min_p = 2, max_p = 10 }, expected = 5 },
          { env = { rps = 2500, per_pod = 100, min_p = 2, max_p = 10 }, expected = 10 },
          { env = { rps = 1, per_pod = 50, min_p = 1, max_p = 4 }, expected = 1 },
        },
      },
      {
        title = "Token Bucket Admission",
        brief = "Return True if tokens refilled by dt * rate (capped at cap) are enough to pay cost.",
        signature = "def can_admit(tokens, dt, rate, cap, cost):",
        hint = "Cap tokens + dt * rate at cap with min, then compare with cost.",
        solution = "min(cap, tokens + dt * rate) >= cost",
        tests = {
          { env = { tokens = 3, dt = 2, rate = 5, cap = 10, cost = 10 }, expected = true },
          { env = { tokens = 3, dt = 2, rate = 5, cap = 10, cost = 11 }, expected = false },
          { env = { tokens = 2, dt = 0, rate = 5, cap = 10, cost = 3 }, expected = false },
          { env = { tokens = 0, dt = 3, rate = 4, cap = 20, cost = 12 }, expected = true },
          { env = { tokens = 5, dt = 1, rate = 0, cap = 10, cost = 5 }, expected = true },
        },
      },
      {
        title = "Bounded Backoff Delay",
        brief = "Return backoff table[attempt] + jitter capped at cap; clamp attempt into [0, len(table) - 1].",
        signature = "def backoff_ms(table, attempt, jitter, cap):",
        hint = "Clamp attempt into valid table indices before adding jitter and capping at cap.",
        solution = "min(cap, table[max(0, min(attempt, len(table) - 1))] + jitter)",
        tests = {
          { env = { table = { 100, 200, 400, 800 }, attempt = 0, jitter = 25, cap = 1000 }, expected = 125 },
          { env = { table = { 100, 200, 400, 800 }, attempt = 2, jitter = 50, cap = 420 }, expected = 420 },
          { env = { table = { 100, 200, 400, 800 }, attempt = 7, jitter = 100, cap = 1000 }, expected = 900 },
          { env = { table = { 100, 200, 400, 800 }, attempt = -2, jitter = 10, cap = 500 }, expected = 110 },
          { env = { table = { 250 }, attempt = 3, jitter = 0, cap = 200 }, expected = 200 },
        },
      },
    },
  },
  {
    id = "ai_safety_gates",
    title = "Safe AI Tool Gates & Evals",
    tasks = {
      {
        title = "Context Budget Gate",
        brief = "Return True if prompt_tok >= 0, max_out > 0, and prompt_tok + max_out + reserve <= limit.",
        signature = "def fits_ctx(prompt_tok, max_out, reserve, limit):",
        hint = "Combine all three budget invariants with 'and'.",
        solution = "prompt_tok >= 0 and max_out > 0 and prompt_tok + max_out + reserve <= limit",
        tests = {
          { env = { prompt_tok = 3000, max_out = 1000, reserve = 96, limit = 4096 }, expected = true },
          { env = { prompt_tok = 3001, max_out = 1000, reserve = 96, limit = 4096 }, expected = false },
          { env = { prompt_tok = 500, max_out = 0, reserve = 100, limit = 4096 }, expected = false },
          { env = { prompt_tok = -10, max_out = 500, reserve = 100, limit = 4096 }, expected = false },
          { env = { prompt_tok = 0, max_out = 128, reserve = 0, limit = 128 }, expected = true },
        },
      },
      {
        title = "Tool Execution Guard",
        brief = "Allow tool call if calls < max_calls, risk <= max_risk, and either sandbox is True or human approved.",
        signature = "def allow_tool(risk, max_risk, approved, sandbox, calls, max_calls):",
        hint = "Parenthesize (sandbox or approved) so 'and' applies to both.",
        solution = "calls < max_calls and risk <= max_risk and (sandbox or approved)",
        tests = {
          { env = { risk = 5, max_risk = 5, approved = false, sandbox = true, calls = 2, max_calls = 3 }, expected = true },
          { env = { risk = 2, max_risk = 5, approved = false, sandbox = true, calls = 1, max_calls = 3 }, expected = true },
          { env = { risk = 2, max_risk = 5, approved = true, sandbox = false, calls = 2, max_calls = 3 }, expected = true },
          { env = { risk = 2, max_risk = 5, approved = false, sandbox = false, calls = 0, max_calls = 3 }, expected = false },
          { env = { risk = 6, max_risk = 5, approved = true, sandbox = true, calls = 0, max_calls = 3 }, expected = false },
          { env = { risk = 1, max_risk = 5, approved = true, sandbox = true, calls = 3, max_calls = 3 }, expected = false },
        },
      },
      {
        title = "Eval Suite Release Gate",
        brief = "Return True if scores is non-empty, red_flags == 0, min(scores) >= min_floor, and max(scores) >= min_best.",
        signature = "def ship_model(scores, min_floor, min_best, red_flags):",
        hint = "Check len(scores) > 0 before calling min(scores) and max(scores).",
        solution = "len(scores) > 0 and red_flags == 0 and min(scores) >= min_floor and max(scores) >= min_best",
        tests = {
          { env = { scores = { 82, 91, 88 }, min_floor = 80, min_best = 90, red_flags = 0 }, expected = true },
          { env = { scores = { 79, 95, 92 }, min_floor = 80, min_best = 90, red_flags = 0 }, expected = false },
          { env = { scores = { 84, 88, 86 }, min_floor = 80, min_best = 90, red_flags = 0 }, expected = false },
          { env = { scores = { 95, 98 }, min_floor = 80, min_best = 90, red_flags = 1 }, expected = false },
          { env = { scores = { 80, 90 }, min_floor = 80, min_best = 90, red_flags = 0 }, expected = true },
          { env = { scores = {}, min_floor = 80, min_best = 90, red_flags = 0 }, expected = false },
        },
      },
    },
  },
}

return M
