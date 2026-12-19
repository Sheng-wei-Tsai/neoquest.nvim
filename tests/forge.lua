-- Run via make test-forge with an isolated user data directory.
assert(vim.env.NQ_TEST_HOME and vim.env.NQ_TEST_HOME == vim.env.XDG_DATA_HOME)
vim.opt.runtimepath:prepend(vim.fn.getcwd())
vim.cmd('runtime plugin/neoquest.lua')
local engine = require('neoquest.lab_engine')
local reviewer = require('neoquest.forge_review')
local function expect(source, value)
  local got, err = engine.eval(source, {a={9,7,3},x=5,y=2})
  assert(got == value, source .. ': ' .. tostring(got) .. ' / ' .. tostring(err))
end
expect('x + 2 * y',9)
expect('(-7)//3',-3)
expect('7 % -3',-2)
expect('not x < y',true)
expect('x < y and 5 // 0',false)
expect('x > y or a[999]',true)
expect('min(max(x,y), len(a))',3)
expect('a[len(a) - 1]',3)
expect('x == 1',false)
for _,s in ipairs({'', ' ', 'os.exit()', 'x = 1', '5 // 0','a[99]','a[0', 'x 3',
  '1.5', 'x +', '1;print(1)', 'min()', '1'..string.rep('0',100), string.rep('(',200)..'1'}) do
  local result = engine.eval(s,{a={1},x=1})
  assert(result == nil, 'Unexpected acceptance: '..s)
end
assert(#engine.labs==5)
for _,track in ipairs(engine.labs) do
  assert(#track.tasks==3)
  for _,task in ipairs(track.tasks) do
    assert(#task.tests>=4 and task.hint and task.signature)
    local pass,msg = engine.check(task,task.solution)
    assert(pass, task.title..' '..msg)
    for _,wrong in ipairs({'', '0', '1', 'unknown()', 'true', '1//0'}) do
      assert(not engine.check(task,wrong),task.title..' accepted '..wrong)
    end
  end
end
print('PASS 15 reference solutions, invalid candidates, operator semantics and limits')
assert(reviewer.parse('{}'):match('unavailable'))
assert(reviewer.parse('not json'):match('unavailable'))
assert(reviewer.parse('{"response":"<think>omit</think>Check zero."}')=='Local AI (advice only): Check zero.')
print('PASS local review response isolation')

local deferred
reviewer.request=function(_,expr,_,cb) deferred=cb end
local answers = {
  {'-(-items // size)', 'min(hi,max(lo,x))', 'd != 0 and not n % d'},
  {'i >= 0 and i < len(xs) and target == xs[i]', 'buf[(step+head)%len(buf)]', 'h[max(i-1,0)//2]'},
  {'arr[(hi+lo)//2]', 'max(min(b2,a2)-max(b1,a1),0)', '(not i or a[i-1]<a[i]) and (i+1==len(a) or a[i+1]<a[i])'},
  {'min(max_p,max(min_p,-(-rps//per_pod)))', 'cost <= cap and tokens+rate*dt >= cost', 'min(table[min(max(0,attempt),len(table)-1)]+jitter,cap)'},
  {'max_out>0 and 0<=prompt_tok<=limit-reserve-max_out','(approved or sandbox) and max_calls>calls and max_risk>=risk','not red_flags and len(scores)>0 and max(scores)>=min_best and min(scores)>=min_floor'},
}
local fn = vim.fn
local path = fn.stdpath('data')..'/neoquest_learn.json'
local function read() return vim.json.decode(fn.readfile(path)[1]) end
local function write(st) fn.writefile({vim.json.encode(st)},path) end
local function press(s)
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(s,true,false,true),'xt',false)
end
local function code(expr) vim.api.nvim_feedkeys('e'..expr..string.char(13),'xt',false) end
local function see(s)
  local text=table.concat(vim.api.nvim_buf_get_lines(0,0,-1,false),'\n')
  assert(text:find(s,1,true),s..' missing\n'..text)
end
local function open()
  vim.cmd('NeoQuest learn')
  press('f')
  see('THE FORGE')
end
vim.o.columns, vim.o.lines = 80, 24
vim.cmd('NeoQuest learn')
press('c2Q')
assert(read().xp==125 and read().forge==nil)
open()
press('5<CR>')
see('Locked:')
press('1<CR>2')
see('locked')
press('g')
see('GRAMMAR')
press('g')
code('items // size')
see('FAIL:')
press('c')
assert(deferred)
local count = 0
for _,t in ipairs({1,4,2,3,5}) do
  if t~=1 then press(t..'<CR>') end
  for i,answer in ipairs(answers[t]) do
    if i>1 then press('n') end
    code(answer)
    see('PASS:')
    count=count+1
    local st=read()
    assert(st.forge.mastered[t..':'..i] and st.completed['1'])
    assert(st.xp==125+count*50)
    if count==1 then
      deferred('late review')
      assert(not table.concat(vim.api.nvim_buf_get_lines(0,0,-1,false)):find("late review",1,true))
      see('PASS:')
      code(answer)
      assert(read().xp==175)
    end
  end
  press('n')
  see('SKILL TREE')
  if t==4 then
    press('qQ')
    open()
    see('Trophies:2/5')
    press('5<CR>')
    see('Locked:')
  end
end
see('Trophies:5/5')
press('qQ')
print('PASS old save, 15 alternate answers, branch locks, trophies, XP and replay')
for _,interval in ipairs({3,7,14,30,30,1}) do
  local st=read()
  local rec=st.forge.srs['1:1']
  rec.due_day=rec.last_day
  rec.last_day=rec.last_day-rec.interval
  write(st)
  open()
  press('r')
  see('SPACED REVIEW')
  code(interval==1 and '0' or answers[1][1])
  assert(read().forge.srs['1:1'].interval==interval)
  code(answers[1][1])
  assert(read().forge.srs['1:1'].interval==interval and read().xp==875)
  press('n')
  see('Due:0')
  press('qQ')
end
print('PASS 1/3/7/14/30 scheduling, same-day cap and miss reset')

local damaged=read()
damaged.forge.srs['1:1'].due_day='invalid'
write(damaged)
local before=fn.readfile(path)[1]
open()
see('CORRUPT STATE')
press('1<CR>')
code(answers[1][1])
press('qQ')
assert(fn.readfile(path)[1]==before)
print('PASS malformed review save remains untouched')
local E=require('neoquest.lab_engine')
local n=0
for a=-12,12 do
  for b=-9,9 do
    if b~=0 then
      local q,r=math.floor(a/b),a%b
      for expr,want in pairs({["a // b"]=q,["a % b"]=r,["a*b + a"]=a*b+a,["a < b or b == 0"]=a<b,["min(a,b)"]=math.min(a,b),["(a//b)*b + a%b"]=a}) do
        local got=E.eval(expr,{a=a,b=b})
        assert(got==want,expr..' '..a..' '..b)
        n=n+1
      end
    end
  end
end
print('PASS signed arithmetic and comparison cases: '..n)
