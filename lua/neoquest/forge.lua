local M = {}

local TRACKS = {
  { id = 1, name = "Python", boss = "Syntax Hydra", trophy = "Hydra Fang", req = {} },
  { id = 2, name = "Data Structures", boss = "Trie Warden", trophy = "Crystal Node", req = { 1 } },
  { id = 3, name = "Algorithms", boss = "Complexity Lich", trophy = "Big-O Crown", req = { 2 } },
  { id = 4, name = "Systems", boss = "Kernel Golem", trophy = "Iron Pipe", req = { 1 } },
  { id = 5, name = "Agent Engineering", boss = "Prompt Archon", trophy = "Archon Core", req = { 3, 4 } },
}

local INTERVALS = { 1, 3, 7, 14, 30 }

local GRAMMAR = {
  { "Expressions", "Return a single Python expression (no def/return/statements)." },
  { "Numbers", "Integers, variables and parentheses. Use + - * // %." },
  { "Division", "7 // 3 gives 2. 7 % 3 gives the remainder 1." },
  { "Compare", "== != < <= > >=   Example: used < limit" },
  { "Logic", "and, or, not. Guard division with n != 0 and total // n > 2." },
  { "Arrays", "len(xs) counts items. xs[0] is first. xs[len(xs)-1] is last." },
  { "Bounds", "min(a,b) selects the smaller value. max(0,x) clips negatives." },
  { "Limits", "180 bytes. No imports, loops, comprehensions or external calls." },
  { "Review", "After an attempt press c to ask local Ollama. Advice cannot change scores." },
}

local HLS = {
  NeoQuestForgeTitle = { fg = "#7dcfff", bold = true },
  NeoQuestForgeWarn = { fg = "#1a1b26", bg = "#f7768e", bold = true },
  NeoQuestForgeAccent = { fg = "#bb9af7", bold = true },
  NeoQuestForgeOk = { fg = "#9ece6a", bold = true },
  NeoQuestForgeErr = { fg = "#f7768e", bold = true },
  NeoQuestForgeMuted = { fg = "#787c99" },
  NeoQuestForgeSel = { fg = "#1a1b26", bg = "#7aa2f7", bold = true },
  NeoQuestForgeBoss = { fg = "#ff9e64", bold = true },
  NeoQuestForgeCode = { fg = "#e0af68" },
  NeoQuestForgeHint = { fg = "#73daca" },
  NeoQuestForgeReview = { fg = "#c0caf5", italic = true },
}

local function setup_hls()
  for name, opts in pairs(HLS) do
    pcall(vim.api.nvim_set_hl, 0, name, opts)
  end
end

local function local_day()
  local d = os.date("*t", os.time())
  local y = d.year - (d.month <= 2 and 1 or 0)
  local era = math.floor(y / 400)
  local yoe = y - era * 400
  local doy = math.floor((153 * (d.month + (d.month > 2 and -3 or 9)) + 2) / 5) + d.day - 1
  local doe = yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy
  return era * 146097 + doe - 719468
end

local function task_key(track, stage)
  return tostring(track) .. ":" .. tostring(stage)
end

local function wrap_text(text, width, prefix, hl, out)
  local p1 = prefix or ""
  local p2 = string.rep(" ", #p1)
  local raw = tostring(text or ""):gsub("\r\n", "\n"):gsub("\r", "\n")
  local first_para = true
  for para in (raw .. "\n"):gmatch("(.-)\n") do
    local p = first_para and p1 or p2
    first_para = false
    local avail = math.max(12, width - #p)
    if para == "" then
      out[#out + 1] = { text = p, hl = hl }
    else
      local line = ""
      for word in para:gmatch("%S+") do
        while #word > avail do
          if #line > 0 then
            out[#out + 1] = { text = p .. line, hl = hl }
            p, avail, line = p2, math.max(12, width - #p2), ""
          end
          out[#out + 1] = { text = p .. word:sub(1, avail), hl = hl }
          p, avail = p2, math.max(12, width - #p2)
          word = word:sub(avail + 1)
        end
        if #line == 0 then
          line = word
        elseif #line + 1 + #word <= avail then
          line = line .. " " .. word
        else
          out[#out + 1] = { text = p .. line, hl = hl }
          p, avail, line = p2, math.max(12, width - #p2), word
        end
      end
      if #line > 0 then
        out[#out + 1] = { text = p .. line, hl = hl }
      end
    end
  end
end

-- Existing campaign saves have no forge field. Preserve malformed saves untouched.
function M.valid(f)
  if type(f) ~= "table" or type(f.mastered) ~= "table" or type(f.trophies) ~= "table"
      or type(f.srs) ~= "table" then return false end
  for key, val in pairs(f.trophies) do
    if not TRACKS[tonumber(key)] or type(val) ~= "string" then return false end
  end
  for key, val in pairs(f.mastered) do
    if type(key) ~= "string" or not key:match("^[1-5]:[1-3]$") or val ~= true then return false end
    local rec = f.srs[key]
    if type(rec) ~= "table" or not INTERVALS[rec.step] or INTERVALS[rec.step] ~= rec.interval
      or type(rec.due_day) ~= "number" or type(rec.last_day) ~= "number" then return false end
  end
  return true
end

local function init_state(state)
  state = type(state) == "table" and state or {}
  if type(state.xp) ~= "number" then
    state.xp = tonumber(state.xp) or 0
  end
  if type(state.forge) ~= "table" then
    state.forge = {}
  end
  local f = state.forge
  if type(f.mastered) ~= "table" then f.mastered = {} end
  if type(f.trophies) ~= "table" then f.trophies = {} end
  if type(f.srs) ~= "table" then f.srs = {} end
  return state, f
end

local function calc_layout()
  local cols = vim.o.columns
  local lines = vim.o.lines
  local w = math.min(94, math.max(40, cols - 2))
  local h = math.min(29, math.max(12, lines - 3))
  local row = math.max(0, math.floor((lines - h) / 2) - 1)
  local col = math.max(0, math.floor((cols - w) / 2))
  return { w = w, h = h, row = row, col = col }
end

function M.open(state, save, review)
  setup_hls()
  local engine = require("neoquest.lab_engine")
  local forge
  state, forge = init_state(state)

  local prev_win = vim.api.nvim_get_current_win()
  local ns = vim.api.nvim_create_namespace("neoquest_forge")
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].swapfile = false
  vim.bo[buf].modifiable = false
  vim.bo[buf].filetype = "neoquest_forge"

  local lay = calc_layout()
  local win = vim.api.nvim_open_win(buf, true, {
    relative = "editor",
    width = lay.w,
    height = lay.h,
    row = lay.row,
    col = lay.col,
    style = "minimal",
    border = "rounded",
    title = " NeoQuest :: The Forge ",
    title_pos = "center",
  })
  vim.wo[win].wrap = false
  vim.wo[win].cursorline = false
  vim.wo[win].number = false
  vim.wo[win].relativenumber = false
  vim.wo[win].signcolumn = "no"

  local view, prev_view = "tree", "tree"
  local sel_track, cur_track, cur_stage = 1, 1, 1
  local scroll = 0
  local show_hint, show_solution = false, false
  local notice, notice_hl = nil, "NeoQuestForgeHint"
  local attempt, review_box = nil, nil
  local review_token = 0
  local closed = false
  local aug = vim.api.nvim_create_augroup("NeoQuestForge_" .. tostring(buf), { clear = true })

  local function is_valid_win()
    return win and vim.api.nvim_win_is_valid(win) and buf and vim.api.nvim_buf_is_valid(buf)
  end

  local function get_task(t, s)
    local labs = engine.labs or {}
    local tr = labs[t] or labs[TRACKS[t].name]
    return tr and tr.tasks[s] or nil
  end

  local function is_mastered(t, s)
    return forge.mastered[task_key(t, s)] == true
  end

  local function cleared_count(t)
    local n = 0
    for s = 1, 3 do
      if is_mastered(t, s) then n = n + 1 end
    end
    return n
  end

  local function is_boss_defeated(t)
    return cleared_count(t) >= 3
  end

  local function is_track_unlocked(t)
    for _, req in ipairs(TRACKS[t].req) do
      if not is_boss_defeated(req) then return false end
    end
    return true
  end

  local function is_stage_unlocked(t, s)
    if not is_track_unlocked(t) then return false end
    if s <= 1 then return true end
    return is_mastered(t, s - 1)
  end

  local function trophy_count()
    local n = 0
    for i = 1, #TRACKS do
      if forge.trophies[tostring(i)] then n = n + 1 end
    end
    return n
  end

  local function ensure_srs(key, today)
    local rec = forge.srs[key]
    if type(rec) ~= "table" then
      rec = { step = 1, interval = INTERVALS[1], due_day = today + INTERVALS[1], last_day = today }
      forge.srs[key] = rec
    end
    return rec
  end

  local function due_queue(today)
    local q = {}
    for t = 1, #TRACKS do
      for s = 1, 3 do
        if is_mastered(t, s) then
          local rec = ensure_srs(task_key(t, s), today)
          if (rec.due_day or 0) <= today then
            q[#q + 1] = { track = t, stage = s, due_day = rec.due_day or 0 }
          end
        end
      end
    end
    table.sort(q, function(a, b)
      if a.due_day ~= b.due_day then return a.due_day < b.due_day end
      if a.track ~= b.track then return a.track < b.track end
      return a.stage < b.stage
    end)
    return q
  end

  local function persist(pass)
    if type(save) == "function" then
      local ok, res = pcall(save, state, pass)
      if not ok or res == false then
        state.unsaved = true
      end
    end
  end

  local render

  local function reset_task_ui()
    show_hint = false
    show_solution = false
    attempt = nil
    review_box = nil
    notice = nil
    scroll = 0
    review_token = review_token + 1
  end

  local function enter_task(t, s, mode)
    cur_track, cur_stage = t, s
    view = mode
    reset_task_ui()
    render()
  end

  local function enter_track(t)
    if not is_track_unlocked(t) then
      scroll = 0
      local reqs = {}
      for _, r in ipairs(TRACKS[t].req) do
        reqs[#reqs + 1] = "#" .. r .. " " .. TRACKS[r].name
      end
      notice = "Locked: defeat " .. table.concat(reqs, " & ") .. " first."
      notice_hl = "NeoQuestForgeErr"
      render()
      return
    end
    local stage = 1
    for s = 1, 3 do
      if not is_mastered(t, s) then
        stage = s
        break
      end
    end
    enter_task(t, stage, "battle")
  end

  local function open_review_queue()
    local q = due_queue(local_day())
    if #q == 0 then
      scroll = 0
      notice = "No mastered tasks are due for review today."
      notice_hl = "NeoQuestForgeHint"
      render()
      return
    end
    enter_task(q[1].track, q[1].stage, "review")
  end

  local function next_review_card()
    local q = due_queue(local_day())
    if #q == 0 then
      view = "tree"
      reset_task_ui()
      notice = "All due reviews complete!"
      notice_hl = "NeoQuestForgeOk"
      render()
      return
    end
    local pick = q[1]
    for i, item in ipairs(q) do
      if item.track == cur_track and item.stage == cur_stage and q[i + 1] then
        pick = q[i + 1]
        break
      end
    end
    enter_task(pick.track, pick.stage, "review")
  end

  local function submit_code()
    local task = get_task(cur_track, cur_stage)
    if not task then return end
    local ok_in, expr = pcall(vim.fn.input, "return ")
    vim.api.nvim_echo({{""}}, false, {})
    if ok_in and type(expr) == "string" and #expr > 180 then
      notice, notice_hl = "Use at most 180 bytes.", "NeoQuestForgeErr"
      render()
      return
    end
    if not ok_in or type(expr) ~= "string" or vim.trim(expr) == "" then
      notice = "Input cancelled or empty."
      notice_hl = "NeoQuestForgeMuted"
      render()
      return
    end
    local ok_chk, pass, fb = pcall(engine.check, task, expr)
    if not ok_chk then
      pass, fb = false, "Engine error: " .. tostring(pass)
    end
    pass = pass == true
    fb = tostring(fb or (pass and "All tests passed." or "Counterexample failed."))

    review_token = review_token + 1
    review_box = nil
    attempt = { expr = expr, pass = pass, feedback = fb }

    local today = local_day()
    local key = task_key(cur_track, cur_stage)
    local already = is_mastered(cur_track, cur_stage)
    local changed = false

    if pass and not already then
      forge.mastered[key] = true
      state.xp = state.xp + 50
      forge.srs[key] = { step = 1, interval = INTERVALS[1], due_day = today + INTERVALS[1], last_day = today }
      local msg = "Stage mastered! +50 XP. Boss HP -1."
      if is_boss_defeated(cur_track) and not forge.trophies[tostring(cur_track)] then
        forge.trophies[tostring(cur_track)] = TRACKS[cur_track].trophy
        msg = msg .. " Boss defeated! Trophy: " .. TRACKS[cur_track].trophy .. "!"
      elseif cur_stage < 3 then
        msg = msg .. " Stage " .. (cur_stage + 1) .. " unlocked ([n])."
      end
      notice, notice_hl, changed = msg, "NeoQuestForgeOk", true
    elseif pass and already then
      local rec = ensure_srs(key, today)
      if today >= (rec.due_day or 0) and rec.last_day ~= today then
        rec.step = math.min(#INTERVALS, (rec.step or 1) + 1)
        rec.interval = INTERVALS[rec.step]
        rec.due_day = today + rec.interval
        rec.last_day = today
        notice = "Review passed! Next due in " .. rec.interval .. "d."
        notice_hl, changed = "NeoQuestForgeOk", true
      else
        local rem = math.max(0, (rec.due_day or today) - today)
        notice = "Practice pass (SRS unchanged; due in " .. rem .. "d)."
        notice_hl = "NeoQuestForgeHint"
      end
    elseif (not pass) and already then
      local rec = ensure_srs(key, today)
      rec.step = 1
      rec.interval = INTERVALS[1]
      rec.due_day = today + INTERVALS[1]
      rec.last_day = today
      notice = "Missed review — SRS reset to 1 day. Retry freely!"
      notice_hl, changed = "NeoQuestForgeErr", true
    else
      notice = "Not quite — inspect counterexample and retry (<CR>/e) or [h] hint."
      notice_hl = "NeoQuestForgeErr"
    end

    if pass or changed then persist(pass) end
    scroll = 0
    render()
  end

  local function request_review()
    if review_box and review_box.pending then return end
    local task = get_task(cur_track, cur_stage)
    if not task then return end
    if not attempt then
      notice = "Submit an attempt (<CR>/e) before requesting Local AI review."
      notice_hl = "NeoQuestForgeWarn"
      render()
      return
    end
    if type(review) ~= "function" then
      notice = "Local AI review is unavailable in this session."
      notice_hl = "NeoQuestForgeMuted"
      render()
      return
    end
    review_token = review_token + 1
    local tok = review_token
    review_box = { pending = true, text = "Requesting Local AI review..." }
    render()

    local function on_reply(reply)
      local function apply()
        if closed or tok ~= review_token or not is_valid_win() then return end
        local text = type(reply) == "string" and reply or tostring(reply or "")
        scroll = math.huge
        review_box = { pending = false, text = text ~= "" and text or "(Empty review response)" }
        render()
      end
      if vim.in_fast_event() then vim.schedule(apply) else apply() end
    end

    local ok, err = pcall(review, task, attempt.expr, attempt.feedback, on_reply)
    if not ok and tok == review_token and not closed then
      review_box = { pending = false, text = "Review error: " .. tostring(err) }
      render()
    end
  end

  local function build_tree(w, due_n)
    local out = {}
    out[#out + 1] = { text = " SKILL TREE   /   Clear 3 stages to collect each trophy", hl = "NeoQuestForgeAccent" }
    out[#out + 1] = { text = "  [1 Python] --+--> [2 Data Structures] --> [3 Algorithms] --+", hl = "NeoQuestForgeMuted" }
    out[#out + 1] = { text = "               |                                             +--> [5 AI]", hl = "NeoQuestForgeMuted" }
    out[#out + 1] = { text = "               +--> [4 Systems] -----------------------------+", hl = "NeoQuestForgeMuted" }
    out[#out + 1] = { text = "", hl = nil }

    for i, tr in ipairs(TRACKS) do
      local unlocked = is_track_unlocked(i)
      local clr = cleared_count(i)
      local hp = 3 - clr
      local status, hl
      if clr >= 3 then
        status = "CLEARED* | " .. (forge.trophies[tostring(i)] or tr.trophy)
        hl = "NeoQuestForgeOk"
      elseif unlocked then
        status = string.format("HP:[%s%s] %d/3", string.rep("#", hp), string.rep(".", clr), clr)
        hl = "NeoQuestForgeBoss"
      else
        local reqs = {}
        for _, r in ipairs(tr.req) do reqs[#reqs + 1] = "#" .. r end
        status = "LOCKED (Beat " .. table.concat(reqs, "&") .. ")"
        hl = "NeoQuestForgeMuted"
      end
      local mark = (i == sel_track) and ">" or " "
      local line = string.format("%s [%d] %-17s | %-15s | %s", mark, i, tr.name, tr.boss, status)
      out[#out + 1] = { text = line:sub(1, w), hl = (i == sel_track) and "NeoQuestForgeSel" or hl }
    end

    out[#out + 1] = { text = "", hl = nil }
    local trophies = {}
    for i = 1, #TRACKS do
      if forge.trophies[tostring(i)] then trophies[#trophies + 1] = forge.trophies[tostring(i)] end
    end
    wrap_text(#trophies > 0 and table.concat(trophies, ", ") or "None yet — defeat a boss!", w, " Trophies: ", "NeoQuestForgeCode", out)
    local next_tip = due_n > 0
      and ("Press [r] for " .. due_n .. " due spaced review(s), or <CR> to enter [" .. sel_track .. "] " .. TRACKS[sel_track].name .. ".")
      or ("Press <CR> to challenge " .. TRACKS[sel_track].boss .. " ([" .. sel_track .. "] " .. TRACKS[sel_track].name .. ").")
    wrap_text(next_tip, w, " Next: ", "NeoQuestForgeHint", out)
    if notice then table.insert(out, 2, { text = " ! " .. notice, hl = notice_hl }) end
    return out
  end

  local function build_task(w, due_n)
    local out = {}
    local tr = TRACKS[cur_track]
    local task = get_task(cur_track, cur_stage)
    if not task then
      out[#out + 1] = { text = " Task not found in neoquest.lab_engine.", hl = "NeoQuestForgeErr" }
      return out
    end
    local clr = cleared_count(cur_track)
    local hp = 3 - clr
    local pills = {}
    for s = 1, 3 do
      local tag = is_mastered(cur_track, s) and "OK" or (is_stage_unlocked(cur_track, s) and ".." or "LK")
      pills[#pills + 1] = (s == cur_stage and ">" or " ") .. "[" .. s .. ":" .. tag .. "]"
    end
    local hdr = string.format(" %s (%s)  HP:[%s%s]  %s", tr.boss, tr.name, string.rep("#", hp), string.rep(".", clr), table.concat(pills, " "))
    out[#out + 1] = { text = hdr:sub(1, w), hl = "NeoQuestForgeBoss" }

    local mode_tag = view == "review" and (" [SPACED REVIEW - " .. due_n .. " due]")
      or (is_mastered(cur_track, cur_stage) and " [MASTERED - Replay]" or " [Stage " .. cur_stage .. "/3]")
    wrap_text((task.title or "Exercise") .. mode_tag, w, " Task: ", "NeoQuestForgeAccent", out)
    if task.signature then wrap_text(task.signature, w, " Sig:  ", "NeoQuestForgeCode", out) end
    if type(task.tests) == "table" then
      out[#out + 1] = { text = " Tests: " .. #task.tests .. " cases (+50 XP first clear)", hl = "NeoQuestForgeMuted" }
    end
    out[#out + 1] = { text = "", hl = nil }
    wrap_text(task.brief or "", w, " ", nil, out)

    if is_mastered(cur_track, cur_stage) then
      local today = local_day()
      local rec = ensure_srs(task_key(cur_track, cur_stage), today)
      local delta = (rec.due_day or today) - today
      local due_s = delta <= 0 and "DUE TODAY" or ("due in " .. delta .. "d")
      out[#out + 1] = { text = string.format(" SRS: interval %dd | %s", rec.interval or 1, due_s), hl = "NeoQuestForgeMuted" }
    end

    if notice then
      out[#out + 1] = { text = "", hl = nil }
      wrap_text(notice, w, " > ", notice_hl, out)
    end
    if attempt then
      out[#out + 1] = { text = "", hl = nil }
      wrap_text(attempt.expr, w, " Your Expr: ", "NeoQuestForgeCode", out)
      local prefix = attempt.pass and " PASS: " or " FAIL: "
      wrap_text(attempt.feedback, w, prefix, attempt.pass and "NeoQuestForgeOk" or "NeoQuestForgeErr", out)
    end
    if show_hint and task.hint then
      out[#out + 1] = { text = "", hl = nil }
      wrap_text(task.hint, w, " Hint: ", "NeoQuestForgeHint", out)
    end
    if show_solution and task.solution then
      out[#out + 1] = { text = "", hl = nil }
      wrap_text(task.solution, w, " Solution: ", "NeoQuestForgeCode", out)
    end
    if review_box then
      out[#out + 1] = { text = "", hl = nil }
      wrap_text(review_box.text, w, " > ", review_box.pending and "NeoQuestForgeMuted" or "NeoQuestForgeReview", out)
    end
    out[#out + 1] = { text = "", hl = nil }
    local tip = not attempt
      and "Press <CR>/e to enter Python expression, [h] hint, [g] grammar."
      or (view == "review" and "Press [n] next due, [c] Local AI review, <CR>/e retry, [b] tree."
        or "Press [c] Local AI review, [n] next stage, <CR>/e retry, [b] tree.")
    if attempt and attempt.pass and cur_stage == 3 and view == "battle" then
      tip = "Boss defeated. Press n to return to the tree or c for local AI feedback."
    end
    wrap_text(tip, w, " Next: ", "NeoQuestForgeMuted", out)
    return out
  end

  local function build_grammar(w)
    local out = {}
    out[#out + 1] = { text = " PYTHON EXPRESSION GRAMMAR GUIDE (Scroll: j/k)", hl = "NeoQuestForgeAccent" }
    out[#out + 1] = { text = "", hl = nil }
    for _, item in ipairs(GRAMMAR) do
      wrap_text(item[2], w, string.format(" %-13s: ", item[1]), "NeoQuestForgeCode", out)
    end
    out[#out + 1] = { text = "", hl = nil }
    wrap_text("Press [g], [b], or <Esc> to return to your Forge session.", w, " Next: ", "NeoQuestForgeHint", out)
    return out
  end

  render = function()
    if closed or not is_valid_win() then return end
    local w = vim.api.nvim_win_get_width(win)
    local h = vim.api.nvim_win_get_height(win)
    local due_n = #due_queue(local_day())

    local header = {
      {
        text = string.format(" THE FORGE | XP:%d | Trophies:%d/5 | Due:%d", state.xp, trophy_count(), due_n):sub(1, w),
        hl = "NeoQuestForgeTitle",
      },
    }
    if state.corrupt or state.unsaved then
      local why = (state.corrupt and state.unsaved) and "CORRUPT & UNSAVED"
        or (state.corrupt and "CORRUPT STATE" or "UNSAVED CHANGES")
      header[#header + 1] = { text = (" [!] WARNING: " .. why .. " - progress may not persist!"):sub(1, w), hl = "NeoQuestForgeWarn" }
    end
    header[#header + 1] = { text = string.rep("-", w), hl = "NeoQuestForgeMuted" }

    local keys_line = view == "tree"
      and string.format(" [j/k,1-5] Track  [<CR>] Battle  [r] Review(%d)  [g] Guide  [q] Close", due_n)
      or (view == "grammar"
        and " [j/k] Scroll  [g/b/<Esc>] Back  [q] Close"
        or " Enter:Code h:Hint c:Local AI n/p:Stage g:Guide S:Answer b:Tree q:Close")
    local footer = {
      { text = string.rep("-", w), hl = "NeoQuestForgeMuted" },
      { text = keys_line:sub(1, w), hl = "NeoQuestForgeTitle" },
    }

    local body = view == "tree" and build_tree(w, due_n)
      or (view == "grammar" and build_grammar(w) or build_task(w, due_n))

    local body_h = math.max(1, h - #header - #footer)
    local max_scroll = math.max(0, #body - body_h)
    if scroll > max_scroll then scroll = max_scroll end
    if scroll < 0 then scroll = 0 end
    if max_scroll > 0 then
      local ind = string.format(" [scroll %d-%d/%d] ", scroll + 1, math.min(#body, scroll + body_h), #body)
      footer[1].text = (string.rep("-", math.max(0, w - #ind)) .. ind):sub(1, w)
    end

    local lines, hls = {}, {}
    local function push(entry)
      lines[#lines + 1] = entry.text
      hls[#lines] = entry.hl or false
    end
    for _, e in ipairs(header) do push(e) end
    for i = 1, body_h do
      push(body[scroll + i] or { text = "", hl = nil })
    end
    for _, e in ipairs(footer) do push(e) end

    vim.bo[buf].modifiable = true
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
    for idx, hl in ipairs(hls) do
      if hl then vim.api.nvim_buf_add_highlight(buf, ns, hl, idx - 1, 0, -1) end
    end
    vim.bo[buf].modifiable = false
  end

  local function close()
    if closed then return end
    closed = true
    review_token = review_token + 1
    pcall(vim.api.nvim_del_augroup_by_id, aug)
    if win and vim.api.nvim_win_is_valid(win) then
      pcall(vim.api.nvim_win_close, win, true)
    end
    if prev_win and vim.api.nvim_win_is_valid(prev_win) then
      pcall(vim.api.nvim_set_current_win, prev_win)
    end
  end

  vim.api.nvim_create_autocmd("VimResized", {
    group = aug,
    callback = function()
      if closed or not is_valid_win() then return end
      local nl = calc_layout()
      pcall(vim.api.nvim_win_set_config, win, { relative = "editor", width = nl.w, height = nl.h, row = nl.row, col = nl.col })
      render()
    end,
  })

  vim.api.nvim_create_autocmd("WinClosed", {
    group = aug,
    pattern = tostring(win),
    callback = function()
      closed = true
      review_token = review_token + 1
      pcall(vim.api.nvim_del_augroup_by_id, aug)
      if prev_win and vim.api.nvim_win_is_valid(prev_win) then
        pcall(vim.api.nvim_set_current_win, prev_win)
      end
    end,
  })

  local function map(lhs, fn)
    vim.keymap.set("n", lhs, fn, { buffer = buf, nowait = true, silent = true })
  end

  local function go_back()
    if view == "grammar" then
      view, scroll = prev_view, 0
      render()
    elseif view == "battle" or view == "review" then
      view = "tree"
      reset_task_ui()
      render()
    else
      close()
    end
  end

  map("q", close)
  map("<Esc>", go_back)
  map("b", go_back)
  map("g", function()
    if view == "grammar" then
      view, scroll = prev_view, 0
    else
      prev_view, view, scroll = view, "grammar", 0
    end
    render()
  end)
  map("j", function()
    if view == "tree" then sel_track, notice = (sel_track % #TRACKS) + 1, nil else scroll = scroll + 1 end
    render()
  end)
  map("<Down>", function()
    if view == "tree" then sel_track, notice = (sel_track % #TRACKS) + 1, nil else scroll = scroll + 1 end
    render()
  end)
  map("k", function()
    if view == "tree" then sel_track, notice = ((sel_track - 2) % #TRACKS) + 1, nil else scroll = math.max(0, scroll - 1) end
    render()
  end)
  map("<Up>", function()
    if view == "tree" then sel_track, notice = ((sel_track - 2) % #TRACKS) + 1, nil else scroll = math.max(0, scroll - 1) end
    render()
  end)
  map("<C-d>", function() scroll = scroll + 6; render() end)
  map("<C-u>", function() scroll = math.max(0, scroll - 6); render() end)
  map("<CR>", function()
    if view == "tree" then enter_track(sel_track)
    elseif view == "battle" or view == "review" then submit_code() end
  end)
  map("l", function() if view == "tree" then enter_track(sel_track) end end)
  map("e", function() if view == "battle" or view == "review" then submit_code() end end)
  map("r", function() if view == "tree" then open_review_queue() end end)
  map("h", function()
    if view == "battle" or view == "review" then show_hint = not show_hint; scroll = show_hint and math.huge or 0; render() end
  end)
  map("S", function()
    if view == "battle" or view == "review" then show_solution = not show_solution; scroll = show_solution and math.huge or 0; render() end
  end)
  map("c", function() if view == "battle" or view == "review" then request_review() end end)
  map("n", function()
    if view == "review" then
      next_review_card()
    elseif view == "battle" then
      if cur_stage == 3 and is_boss_defeated(cur_track) then
        go_back()
      elseif cur_stage < 3 and is_stage_unlocked(cur_track, cur_stage + 1) then
        enter_task(cur_track, cur_stage + 1, "battle")
      else
        notice = cur_stage >= 3 and "Already on final stage of this boss." or "Master this stage first to unlock the next!"
        notice_hl = "NeoQuestForgeMuted"
        render()
      end
    end
  end)
  map("]", function()
    if view == "review" then next_review_card()
    elseif view == "battle" and cur_stage < 3 and is_stage_unlocked(cur_track, cur_stage + 1) then
      enter_task(cur_track, cur_stage + 1, "battle")
    end
  end)
  map("p", function()
    if view == "battle" and cur_stage > 1 then enter_task(cur_track, cur_stage - 1, "battle") end
  end)
  map("[", function()
    if view == "battle" and cur_stage > 1 then enter_task(cur_track, cur_stage - 1, "battle") end
  end)
  for i = 1, 5 do
    map(tostring(i), function()
      if view == "tree" then
        sel_track, notice = i, nil
        render()
      elseif view == "battle" and i <= 3 then
        if is_stage_unlocked(cur_track, i) then
          enter_task(cur_track, i, "battle")
        else
          notice, notice_hl = "Stage " .. i .. " locked — master Stage " .. (i - 1) .. " first.", "NeoQuestForgeErr"
          render()
        end
      end
    end)
  end

  render()
  return { buf = buf, win = win, close = close }
end

return M
