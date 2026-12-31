-- Sample chapter for the tests only. The real Chapter 2 is lua/neoquest/arcade/chapters/ch02.lua.
return {
  id = 2,
  name = 'Sample Stack',
  lessons = {
    {
      id = '2.1', name = 'Copy a Line', desc = 'Copy with yy and paste with p',
      skills = { 'yy', 'p' }, goal_seconds = 20, goal_keys = 33,
      reps = {
        { lines = { 'one', 'two' }, cursor = { 1, 0 }, solution = 'yyp', skill = 'yy',
          goal = { lines = { 'one', 'one', 'two' } }, par = 3,
          coach = 'yy copies the line. p puts it below.' },
        { lines = { 'red', 'blue' }, cursor = { 2, 0 }, solution = 'yyp', skill = 'p',
          goal = { lines = { 'red', 'blue', 'blue' } }, par = 3,
          coach = 'yy copies the line. p puts it below.' },
        { lines = { 'oak', 'elm', 'ash' }, cursor = { 1, 0 }, solution = 'jyyp', skill = 'yy',
          goal = { lines = { 'oak', 'elm', 'elm', 'ash' } }, par = 4,
          coach = 'Go down with j. Then yy and p copy the line.' },
      },
    },
    {
      id = '2.2', name = 'Drop a Line', desc = 'Delete a line with dd',
      skills = { 'dd' }, goal_seconds = 20, goal_keys = 25,
      reps = {
        { lines = { 'keep', 'drop' }, cursor = { 2, 0 }, solution = 'dd', skill = 'dd',
          goal = { lines = { 'keep' } }, par = 2, coach = 'dd deletes the line.' },
        { lines = { 'keep', 'drop', 'stay' }, cursor = { 1, 0 }, solution = 'jdd', skill = 'dd',
          goal = { lines = { 'keep', 'stay' } }, par = 3, coach = 'Go down with j. Then dd deletes the line.' },
      },
    },
  },
  boss = {
    id = 'boss2',
    name = 'Paper Golem',
    hp = 90,
    phases = { 60, 30 },
    phase_skills = {
      { label = 'yy', skills = { 'yy' }, desc = 'Weak: yy (copy a page)' },
      { label = 'p', skills = { 'p' }, desc = 'Weak: p (paste a page)' },
      { label = 'dd', skills = { 'dd' }, desc = 'Weak: dd (tear a page)' },
    },
    art = {
      idle = { '  [========]    ', '  [ o    o ]    ', '  [  ----  ]    ', '  [________]    ' },
      hurt = { '* [========] *  ', '  [ x    x ]    ', '  [  ////  ]    ', '* [________] *  ' },
      phase = { '! [========] !  ', '  [ *    * ]    ', '  [  ====  ]    ', '! [________] !  ' },
    },
  },
}
