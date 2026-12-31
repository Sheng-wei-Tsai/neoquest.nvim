-- A player who has cleared all 34 lessons can still start a Duel.
-- Run via make test-arcade with an isolated user data directory.
assert(vim.env.NQ_TEST_HOME and vim.env.NQ_TEST_HOME == vim.env.XDG_DATA_HOME,
  'Run via make test-arcade with isolated NQ_TEST_HOME == XDG_DATA_HOME')

local fn = vim.fn
local home = vim.env.NQ_TEST_HOME
local game = home .. '/game'
fn.mkdir(game .. '/link/internal/deck', 'p')
fn.system({ 'cp', '-R', 'lua', game .. '/lua' })
assert(vim.v.shell_error == 0)
fn.system({ 'cp', 'link/internal/deck/deck.json', game .. '/link/internal/deck/deck.json' })
assert(vim.v.shell_error == 0)

-- Chapters 2 to 8 with 29 lessons between them, next to the real Chapter 1
local n = 5
for id = 2, 8 do
  local lessons = {}
  for i = 1, (id == 8 and 5 or 4) do
    n = n + 1
    lessons[i] = string.format("{ id = '%d.%d', name = 'L', skills = { 'x' }, reps = {} }", id, i)
  end
  fn.writefile({ string.format("return { id = %d, name = 'C', lessons = { %s }, boss = { id = 'boss%d', name = 'B' } }",
    id, table.concat(lessons, ', '), id) }, string.format('%s/lua/neoquest/arcade/chapters/ch%02d.lua', game, id))
end
assert(n == 34)

-- Stands in for the Go helper: goes online and keeps what the game sends
local log = home .. '/sent.jsonl'
fn.writefile({
  '#!/bin/sh',
  'read -r target',
  [[printf '%s\n' '{"t":"link","status":"online","rtt_ms":3}']],
  'while IFS= read -r line; do printf \'%s\\n\' "$line" >> "$NQ_SENT"; done',
}, home .. '/fake-link')
fn.setfperm(home .. '/fake-link', 'rwxr-xr-x')
vim.env.NQ_SENT = log
vim.env.NEOQUEST_LINK_BIN = home .. '/fake-link'
vim.env.NEOQUEST_ROOT = nil

vim.opt.runtimepath:prepend(game)
local chapters = require('neoquest.arcade.chapters')
local store = require('neoquest.arcade.store')
local duel = require('neoquest.arcade.duel')
assert(#chapters.lessons == 34)
for _, ls in ipairs(chapters.lessons) do store.save_round({ lesson = ls.id, ms = 1000, keys = 10 }) end

local in_deck = {}
for _, rep in pairs(assert(duel.load_deck())) do in_deck[rep.lesson] = true end
local want = {}
for _, ls in ipairs(chapters.lessons) do
  if in_deck[ls.id] then want[#want + 1] = ls.id end
end

local function sent_lessons()
  vim.o.columns, vim.o.lines = 80, 24
  assert(duel.open({ url = 'ws://127.0.0.1:8787/v1/duel', nick = 'Ann', no_standalone_quit = true }))
  vim.api.nvim_feedkeys('1', 'mx', false)
  local hello
  vim.wait(5000, function()
    for _, line in ipairs(fn.filereadable(log) == 1 and fn.readfile(log) or {}) do
      local ok, msg = pcall(vim.json.decode, line)
      if ok and msg.t == 'hello' then hello = msg end
    end
    return hello ~= nil
  end, 20)
  duel.close()
  fn.delete(log)
  assert(hello, 'the game never said hello')
  return hello.cleared
end

local sent = sent_lessons()
assert(vim.deep_equal(sent, want), 'only lessons in the deck may be sent, got ' .. vim.inspect(sent))
assert(#sent <= 16, 'the helper refuses more than 16 lessons, got ' .. #sent)

-- A new player still brings the two starter lessons
vim.uv = vim.uv or vim.loop
vim.uv.fs_unlink(store.path())
sent = sent_lessons()
assert(vim.deep_equal(sent, { '1.1', '1.2' }), 'a new player brings the starters, got ' .. vim.inspect(sent))
print('PASS duel lessons: 34 cleared lessons send only the ' .. #want .. ' in the deck')
