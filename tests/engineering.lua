-- Run only through make test-engineering with a disposable data directory.
assert(vim.env.NQ_TEST_HOME and vim.env.NQ_TEST_HOME == vim.env.XDG_DATA_HOME)
local fn = vim.fn
local path = fn.stdpath('data') .. '/neoquest_learn.json'
assert(fn.filereadable(path) == 0)
local function read() return vim.json.decode(fn.readfile(path)[1]) end
local function press(s)
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(s,true,false,true),'xt',false)
end
local function screen() return table.concat(vim.api.nvim_buf_get_lines(0,0,-1,false),'\n') end
local function see(s) assert(screen():find(s,1,true),s..' missing\n'..screen()) end
vim.opt.runtimepath:prepend(fn.getcwd())
vim.cmd('runtime plugin/neoquest.lua')
local function open() vim.cmd('NeoQuest learn') end
local orig = vim.api.nvim_get_current_buf()
vim.api.nvim_buf_set_lines(orig,0,-1,false,{'preserve my notes'})
vim.o.columns, vim.o.lines = 80, 24
local lessons = require('neoquest.lessons')
local answers = vim.split('2,elif,for,return,assert,3,pop,get,set,1,3,//,2,1,in,2,1,3412,3,1,2,3,not,1,2143',',')
local function solve(i)
  local a=answers[i]
  press(tonumber(a) and a or '<CR>'..a..'<CR>')
  see('WHY IT WORKS')
end
vim.cmd('NeoQuest')
see('New to Vim')
press('v')
see('Press j')
press(':q!<CR>')
see('Try again')
press('jkhl')
see('Reach the star')
press('<BS>jkhlljx')
see('Press i')
press('i')
see('cas into cats')
press('t<Esc>:q<Esc>')
see('Press :')
press(':q!<CR>')
see('Ready for your first quest')
press('<CR>')
see('New to Vim')
assert(fn.filereadable(path)==0)
press('e')
press('vjkhlljxit<Esc>:q!<CR>')
see('press c to start')
press('Q')
print('PASS Vim basics, retry, restart, simulated quit and both menus')
see('Journey:')
open()
press('mj<CR>')
see('Locked!')
press('hc1')
see('HINT')
assert(read().xp == 0 and read().mistakes == 1)
assert(#lessons == #answers)
local relics = {}
for i,l in ipairs(lessons) do
  assert(l.brief and l.question and l.hint and l.why and not relics[l.relic])
  relics[l.relic]=true
  press("<C-u>")
  see(('LESSON %02d/25'):format(i))
  if i==2 then
    see("    state = 'down'")
    press('<CR><Esc>')
    assert(read().mistakes==1)
    press('<CR>os.exit()<CR>')
    assert(read().mistakes==2 and read().xp==100)
  end
  if l.steps then
    press('11<BS>1234')
    see('Not quite')
    assert(not read().completed[tostring(i)])
  end
  solve(i)
  assert(read().completed[tostring(i)])
  if i<25 then press('n') end
end
local xp = 4*100+21*125
assert(read().xp==xp and read().streak==1)
press('r')
solve(25)
assert(read().xp==xp)
press('g')
see('Crown of Gated')
press('Q')
assert(vim.api.nvim_get_current_buf()==orig and vim.api.nvim_get_current_line()=='preserve my notes')
print('PASS 25 levels, hints, locks, code input, relics, editor restoration')
local function daily()
  press('d')
  for _=1,3 do
    local i = assert(tonumber(screen():match('#(%d%d)')))
    solve(i)
    press('n')
  end
end
open()
see('25/25')
daily()
daily()
assert(read().xp==xp+75)
press('Q')
for _,gap in ipairs({1,4}) do
  local st=read()
  st.last_day=os.date('%Y-%m-%d',os.time()-gap*86400)
  fn.writefile({vim.json.encode(st)},path)
  open()
  press('c')
  solve(25)
  assert(read().streak==(gap==1 and 2 or 1))
  press('Q')
end
print('PASS daily replay, XP cap, streak rollover and gap')
open()
fn.writefile({'newer session'},path)
press('c')
solve(25)
see('READ ONLY')
press('Q')
open()
see('READ ONLY')
press('c2Q')
assert(fn.readfile(path)[1]=='newer session')
print('PASS changed and damaged saves preserved')
