-- Run via make test-arcade with an isolated user data directory.
assert(vim.env.NQ_TEST_HOME and vim.env.NQ_TEST_HOME == vim.env.XDG_DATA_HOME,
  'Run via make test-arcade with isolated NQ_TEST_HOME == XDG_DATA_HOME')
vim.opt.runtimepath:prepend(vim.fn.getcwd())
vim.cmd('runtime plugin/neoquest.lua')

print('PASS arcade test harness baseline')
