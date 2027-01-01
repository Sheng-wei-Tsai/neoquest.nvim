-- Chapter 5 content: the first night of Ines at the harbor station. Signs, tickets and timetables
-- are wrong, and the night train leaves at 23:40. lua/neoquest/arcade/chapters/init.lua describes
-- the format. Every lesson is ten pairs of exercises, and a round plays one of each pair in order.
-- So a pair is one moment told in two ways, with the same par.
local chapter = {
  id = 5,
  name = 'The Night Train',
  lessons = {
    -- Nine o'clock. Ines walks along the tracks and repairs the signs. Every line is a track, and
    -- every sign on it is a station.
    {
      id = '5.1', name = 'Find the Station',
      desc = 'Jump to a letter with f or back with F. t and T stop just before it, ; repeats.',
      skills = { 'f', 'F', 't', 'T', ';' }, goal_seconds = 60, goal_keys = 51,
      reps = {
        { lines = { 'Each line is a track. Ines rides to station Q:', 'Pier - Market - Mill - Q - Zoo' }, cursor = { 2, 0 },
          solution = 'fQ', goal = { cursor = { 2, 23 } }, par = 2, skill = 'f',
          coach = 'f and a letter jumps straight to it. Press f, then Q.' },
        { lines = { 'Each sign is a station. Ines rides to station X:', 'Zoo - School - Tower - X - Pier' }, cursor = { 2, 0 },
          solution = 'fX', goal = { cursor = { 2, 23 } }, par = 2, skill = 'f',
          coach = 'f and a letter jumps straight to it. Press f, then X.' },

        { lines = { 'One sign is wrong. This is the way to the Beach:', 'Track 4 to the Bxach and the Hills' }, cursor = { 2, 0 },
          solution = 'fxre', goal = { lines = { 'One sign is wrong. This is the way to the Beach:', 'Track 4 to the Beach and the Hills' } }, par = 4, skill = 'f',
          coach = 'fx jumps to the x. Then r and e repair it.' },
        { lines = { 'One sign is wrong. This is the way to the Market:', 'Track 7 to the Mqrket and the Mill' }, cursor = { 2, 0 },
          solution = 'fqra', goal = { lines = { 'One sign is wrong. This is the way to the Market:', 'Track 7 to the Market and the Mill' } }, par = 4, skill = 'f',
          coach = 'fq jumps to the q. Then r and a repair it.' },

        { lines = { 'This is platform 2. Its sign lost the number:', 'Platform ? for trains to the city and the sea' }, cursor = { 2, 44 },
          solution = 'F?r2', goal = { lines = { 'This is platform 2. Its sign lost the number:', 'Platform 2 for trains to the city and the sea' } }, par = 4, skill = 'F',
          coach = 'F jumps back. F? finds the ?, then r and 2.' },
        { lines = { 'The clock lost a number. It is 21:05 now:', '2?:05 is the time at the harbor station' }, cursor = { 2, 38 },
          solution = 'F?r1', goal = { lines = { 'The clock lost a number. It is 21:05 now:', '21:05 is the time at the harbor station' } }, par = 4, skill = 'F',
          coach = 'F jumps back. F? finds the ?, then r and 1.' },

        { lines = { 'The night train moved to track 4:', 'Train 3 on track 3: all aboard' }, cursor = { 2, 0 },
          solution = 't:r4', goal = { lines = { 'The night train moved to track 4:', 'Train 3 on track 4: all aboard' } }, par = 4, skill = 't',
          coach = 't stops one step before. t: lands left of the colon.' },
        { lines = { 'The milk train has 6 cars tonight:', 'Train 9, cars 9: milk for the farms' }, cursor = { 2, 0 },
          solution = 't:r6', goal = { lines = { 'The milk train has 6 cars tonight:', 'Train 9, cars 6: milk for the farms' } }, par = 4, skill = 't',
          coach = 't stops one step before. t: lands left of the colon.' },

        { lines = { 'Kids put two stars on the sign. Take them off:', 'Night train to *Pier Street and Mill* Road' }, cursor = { 2, 0 },
          solution = 'f*x;x', goal = { lines = { 'Kids put two stars on the sign. Take them off:', 'Night train to Pier Street and Mill Road' } }, par = 5, skill = ';',
          coach = 'f*x for the first. ; repeats the jump, x again.' },
        { lines = { 'Somebody put two + on the sign. Take them off:', 'The last train to +the hills and the+ farms' }, cursor = { 2, 0 },
          solution = 'f+x;x', goal = { lines = { 'Somebody put two + on the sign. Take them off:', 'The last train to the hills and the farms' } }, par = 5, skill = ';',
          coach = 'f+x for the first. ; repeats the jump, x again.' },

        { lines = { '-- bell 1 rings 5 times', 'ring(bell = 1, loud = 1, times = 1)' }, cursor = { 1, 0 },
          solution = 'jt)r5', goal = { lines = { '-- bell 1 rings 5 times', 'ring(bell = 1, loud = 1, times = 5)' } }, par = 5, skill = 't',
          coach = 'Go down with j. t) stops just before the ).' },
        { lines = { '-- lamp 2 waits 7 seconds', 'blink(lamp = 2, red = 2, wait = 2)' }, cursor = { 1, 0 },
          solution = 'jt)r7', goal = { lines = { '-- lamp 2 waits 7 seconds', 'blink(lamp = 2, red = 2, wait = 7)' } }, par = 5, skill = 't',
          coach = 'Go down with j. t) stops just before the ).' },

        { lines = { 'The sea train is number 6 now:', 'Sea train #4: 4 cars, 4 doors and 4 beds' }, cursor = { 2, 39 },
          solution = 'T#r6', goal = { lines = { 'The sea train is number 6 now:', 'Sea train #6: 4 cars, 4 doors and 4 beds' } }, par = 4, skill = 'T',
          coach = 'T jumps back and stops just after the #.' },
        { lines = { 'The mail train is number 7 now:', 'Mail train #3: 3 cars, 3 lamps and 3 bells' }, cursor = { 2, 41 },
          solution = 'T#r7', goal = { lines = { 'The mail train is number 7 now:', 'Mail train #7: 3 cars, 3 lamps and 3 bells' } }, par = 4, skill = 'T',
          coach = 'T jumps back and stops just after the #.' },

        { lines = { 'open_gate(1, "Market", lamp = true)', '-- this is gate 4, not gate 1' }, cursor = { 2, 28 },
          solution = 'kF1r4', goal = { lines = { 'open_gate(4, "Market", lamp = true)', '-- this is gate 4, not gate 1' } }, par = 5, skill = 'F',
          coach = 'Go up with k. Then jump back to the number with F.' },
        { lines = { 'close_door(7, "Mill", bell = true)', '-- this is door 2, not door 7' }, cursor = { 2, 28 },
          solution = 'kF7r2', goal = { lines = { 'close_door(2, "Mill", bell = true)', '-- this is door 2, not door 7' } }, par = 5, skill = 'F',
          coach = 'Go up with k. Then jump back to the number with F.' },

        { lines = { 'Car 8 has 5 doors now:', '(3 doors, 3 lamps and 3 beds in car 3)' }, cursor = { 2, 12 },
          solution = 'T(r5t)r8', goal = { lines = { 'Car 8 has 5 doors now:', '(5 doors, 3 lamps and 3 beds in car 8)' } }, par = 8, skill = 'T',
          coach = 'One number is after the (, one is before the ).' },
        { lines = { 'Track 7 has 2 lamps now:', '(4 lamps, 4 signs and 4 benches on track 4)' }, cursor = { 2, 12 },
          solution = 'T(r2t)r7', goal = { lines = { 'Track 7 has 2 lamps now:', '(2 lamps, 4 signs and 4 benches on track 7)' } }, par = 8, skill = 'T',
          coach = 'One number is after the (, one is before the ).' },

        { lines = { 'A web address has - and never _:', 'harbor.example/the_last_night_train' }, cursor = { 2, 0 },
          solution = 'f_r-;r-;r-', goal = { lines = { 'A web address has - and never _:', 'harbor.example/the-last-night-train' } }, par = 10, skill = ';',
          coach = 'Find the first _ with f and the others with ;.' },
        { lines = { 'This link is broken. It needs - and not _:', 'harbor.example/a_bed_with_window' }, cursor = { 2, 0 },
          solution = 'f_r-;r-;r-', goal = { lines = { 'This link is broken. It needs - and not _:', 'harbor.example/a-bed-with-window' } }, par = 10, skill = ';',
          coach = 'Find the first _ with f and the others with ;.' },
      },
    },

    -- Ten o'clock. A long queue at the ticket window. Everybody talks too much for a small ticket.
    {
      id = '5.2', name = 'Wrong Tickets',
      desc = 'Delete up to a letter with dt, or with the letter with df. ct and cf change it.',
      skills = { 'df', 'dt', 'cf', 'ct' }, goal_seconds = 70, goal_keys = 60,
      reps = {
        { lines = { 'Bo wants no extras on his ticket:', 'One to the sea with cake and tea, please' }, cursor = { 2, 14 },
          solution = 'dt,', goal = { lines = { 'Bo wants no extras on his ticket:', 'One to the sea, please' } }, par = 3, skill = 'dt',
          coach = 'dt, deletes up to the comma. The comma stays.' },
        { lines = { 'Runa does not come back today:', 'One to the hills and back on Monday, please' }, cursor = { 2, 16 },
          solution = 'dt,', goal = { lines = { 'Runa does not come back today:', 'One to the hills, please' } }, par = 3, skill = 'dt',
          coach = 'dt, deletes up to the comma. The comma stays.' },

        { lines = { 'The note in ( ) is only for Ines. Cut it:', 'Two tickets (he asked ten times) to the mill' }, cursor = { 2, 11 },
          solution = 'df)', goal = { lines = { 'The note in ( ) is only for Ines. Cut it:', 'Two tickets to the mill' } }, par = 3, skill = 'df',
          coach = 'df) deletes up to the ) and takes it, too.' },
        { lines = { 'The note in ( ) is not for the ticket. Cut it:', 'One ticket (she has a cat) to the farm' }, cursor = { 2, 10 },
          solution = 'df)', goal = { lines = { 'The note in ( ) is not for the ticket. Cut it:', 'One ticket to the farm' } }, par = 3, skill = 'df',
          coach = 'df) deletes up to the ) and takes it, too.' },

        { lines = { 'Lin wants to see the sea, not the farm:', 'One to the big old farm, please' }, cursor = { 2, 11 },
          solution = 'ct,sea<Esc>', goal = { lines = { 'Lin wants to see the sea, not the farm:', 'One to the sea, please' } }, par = 7, skill = 'ct',
          coach = 'ct, changes all up to the comma. Type "sea".' },
        { lines = { 'Omar wants to sleep in a bed, not on a seat:', 'One small hard seat, please' }, cursor = { 2, 4 },
          solution = 'ct,bed<Esc>', goal = { lines = { 'Omar wants to sleep in a bed, not on a seat:', 'One bed, please' } }, par = 7, skill = 'ct',
          coach = 'ct, changes all up to the comma. Type "bed".' },

        { lines = { 'A child pays 6 coins:', 'Child: (ask the boss first) coins' }, cursor = { 2, 7 },
          solution = 'cf)6<Esc>', goal = { lines = { 'A child pays 6 coins:', 'Child: 6 coins' } }, par = 5, skill = 'cf',
          coach = 'cf) changes the ), too. Type 6, then <Esc>.' },
        { lines = { 'A dog pays 2 coins:', 'Dog: (does it need a seat?) coins' }, cursor = { 2, 5 },
          solution = 'cf)2<Esc>', goal = { lines = { 'A dog pays 2 coins:', 'Dog: 2 coins' } }, par = 5, skill = 'cf',
          coach = 'cf) changes the ), too. Type 2, then <Esc>.' },

        { lines = { '-- the cheap ticket: only the place, no extras', 'new ticket(sea, window, table, bed)' }, cursor = { 2, 0 },
          solution = 'f,dt)', goal = { lines = { '-- the cheap ticket: only the place, no extras', 'new ticket(sea)' } }, par = 5, skill = 'dt',
          coach = 'Jump to the first comma. Then dt) keeps the ).' },
        { lines = { '-- a dog needs no extras, only the place', 'new ticket(zoo, pillow, lamp, tea)' }, cursor = { 2, 0 },
          solution = 'f,dt)', goal = { lines = { '-- a dog needs no extras, only the place', 'new ticket(zoo)' } }, par = 5, skill = 'dt',
          coach = 'Jump to the first comma. Then dt) keeps the ).' },

        { lines = { 'The printer adds its name in < >. Cut it:', '<Old Printer No. 9>One to the hills' }, cursor = { 1, 0 },
          solution = 'jdf>', goal = { lines = { 'The printer adds its name in < >. Cut it:', 'One to the hills' } }, par = 4, skill = 'df',
          coach = 'Go down with j. Then delete the name and its >.' },
        { lines = { 'The printer loves its own name. Cut it:', '<I am Print Star 3000>Two to the farm' }, cursor = { 1, 0 },
          solution = 'jdf>', goal = { lines = { 'The printer loves its own name. Cut it:', 'Two to the farm' } }, par = 4, skill = 'df',
          coach = 'Go down with j. Then delete the name and its >.' },

        { lines = { 'Nura is hungry. Put her near the food:', 'Seat 4, by the old loud door: Nura' }, cursor = { 2, 0 },
          solution = 'foct:food<Esc>', goal = { lines = { 'Nura is hungry. Put her near the food:', 'Seat 4, by the food: Nura' } }, par = 10, skill = 'ct',
          coach = 'Jump to "old". Then change up to the colon.' },
        { lines = { 'Gus wants to sleep. Put him near the beds:', 'Seat 9, at the very loud door: Gus' }, cursor = { 2, 0 },
          solution = 'fvct:beds<Esc>', goal = { lines = { 'Gus wants to sleep. Put him near the beds:', 'Seat 9, at the beds: Gus' } }, par = 10, skill = 'ct',
          coach = 'Jump to "very". Then change up to the colon.' },

        { lines = { 'A boy changed his mind. Now he wants to go home:', 'Ticket (to the moon, no, home)' }, cursor = { 2, 25 },
          solution = 'dT(', goal = { lines = { 'A boy changed his mind. Now he wants to go home:', 'Ticket (home)' } }, par = 3, skill = 'dt',
          coach = 'd works with T, too. It deletes back to the (.' },
        { lines = { 'A girl changed her mind. Now she wants the zoo:', 'Ticket (to a star, no, zoo)' }, cursor = { 2, 23 },
          solution = 'dT(', goal = { lines = { 'A girl changed her mind. Now she wants the zoo:', 'Ticket (zoo)' } }, par = 3, skill = 'dt',
          coach = 'd works with T, too. It deletes back to the (.' },

        { lines = { 'Fill in the blanks. Bo sits in car 5:', 'Good evening, <first name>, please go to car <number>.' }, cursor = { 2, 0 },
          solution = 'f<cf>Bo<Esc>f<cf>5<Esc>', goal = { lines = { 'Fill in the blanks. Bo sits in car 5:', 'Good evening, Bo, please go to car 5.' } }, par = 15, skill = 'cf', task = 'Fill in both blanks',
          coach = 'f< finds a blank. cf> fills it.' },
        { lines = { 'Fill in the blanks. Gate 12 opens at 9:', 'The train waits at gate <gate number>. Be there at <time>.' }, cursor = { 2, 0 },
          solution = 'f<cf>12<Esc>f<cf>9<Esc>', goal = { lines = { 'Fill in the blanks. Gate 12 opens at 9:', 'The train waits at gate 12. Be there at 9.' } }, par = 15, skill = 'cf', task = 'Fill in both blanks',
          coach = 'f< finds a blank. cf> fills it.' },

        { lines = { 'The band has seats in car 5, not in car 3:', 'Car 3: Lin, Omar, Bo, Mia; no dogs', 'Car 5: no dogs' }, cursor = { 2, 6 },
          solution = 'df;jP', goal = { lines = { 'The band has seats in car 5, not in car 3:', 'Car 3: no dogs', 'Car 5: Lin, Omar, Bo, Mia; no dogs' } }, par = 5, skill = 'df', task = 'Move the band to car 5',
          coach = 'Cut up to the ; and paste it one line lower with P.' },
        { lines = { 'Runa and Gus sit in car 4, not in car 2:', 'Car 2: Runa, Gus, 90 papers; no cake', 'Car 4: no cake' }, cursor = { 2, 6 },
          solution = 'df;jP', goal = { lines = { 'Runa and Gus sit in car 4, not in car 2:', 'Car 2: no cake', 'Car 4: Runa, Gus, 90 papers; no cake' } }, par = 5, skill = 'df', task = 'Move Runa, Gus and the papers to car 4',
          coach = 'Cut up to the ; and paste it one line lower with P.' },
      },
    },

    -- Half past eleven. The train is here. Ines checks it from the engine to the last car.
    {
      id = '5.3', name = 'End to End',
      desc = 'Go to the end of a line with $, to its start with 0, to its first letter with ^',
      skills = { '0', '^', '$' }, goal_seconds = 35, goal_keys = 28,
      reps = {
        { lines = { 'The red lamp R hangs at the end of the train:', 'engine--mail--seats--beds--R' }, cursor = { 2, 0 },
          solution = '$', goal = { cursor = { 2, 27 } }, par = 1, skill = '$',
          coach = '$ jumps to the end of the line.' },
        { lines = { 'The cat C sleeps at the end of the train:', 'engine--mail--seats--tea--C' }, cursor = { 2, 0 },
          solution = '$', goal = { cursor = { 2, 26 } }, par = 1, skill = '$',
          coach = '$ jumps to the end of the line.' },

        { lines = { 'The first letter is wrong. It is the Night train:', 'Light train to the hills, track 4' }, cursor = { 2, 32 },
          solution = '0rN', goal = { lines = { 'The first letter is wrong. It is the Night train:', 'Night train to the hills, track 4' } }, par = 3, skill = '0',
          coach = '0 jumps to the start of the line. Then r and N.' },
        { lines = { 'The first letter is wrong. It is the Mail train:', 'Nail train to the farms, track 2' }, cursor = { 2, 31 },
          solution = '0rM', goal = { lines = { 'The first letter is wrong. It is the Mail train:', 'Mail train to the farms, track 2' } }, par = 3, skill = '0',
          coach = '0 jumps to the start of the line. Then r and M.' },

        { lines = { '-- this should say stop', 'if bell.rings then', '    atop(train, 4, "pier")', 'end' }, cursor = { 3, 25 },
          solution = '^rs', goal = { lines = { '-- this should say stop', 'if bell.rings then', '    stop(train, 4, "pier")', 'end' } }, par = 3, skill = '^',
          coach = '^ jumps to the first letter. 0 stops before the space.' },
        { lines = { '-- this should say ring', 'if train.late then', '    sing(bell, 3, "loud")', 'end' }, cursor = { 3, 24 },
          solution = '^rr', goal = { lines = { '-- this should say ring', 'if train.late then', '    ring(bell, 3, "loud")', 'end' } }, par = 3, skill = '^',
          coach = '^ jumps to the first letter. 0 stops before the space.' },

        { lines = { 'This is not a question. It needs a "!":', 'All aboard the night train?' }, cursor = { 2, 0 },
          solution = '$r!', goal = { lines = { 'This is not a question. It needs a "!":', 'All aboard the night train!' } }, par = 3, skill = '$',
          coach = 'Go to the end with $. Then r and !.' },
        { lines = { 'Ines is very sure about this. It needs a "!":', 'Mind the gap at the door?' }, cursor = { 2, 0 },
          solution = '$r!', goal = { lines = { 'Ines is very sure about this. It needs a "!":', 'Mind the gap at the door!' } }, par = 3, skill = '$',
          coach = 'Go to the end with $. Then r and !.' },

        { lines = { 'Bo fell asleep on the keys:', 'zzz zzzz zz Car 1: quiet, please' }, cursor = { 2, 12 },
          solution = 'd0', goal = { lines = { 'Bo fell asleep on the keys:', 'Car 1: quiet, please' } }, par = 2, skill = '0',
          coach = 'd0 deletes back to the start of the line.' },
        { lines = { 'Bo fell asleep on the keys:', 'zz zzz zzzzz Car 6: tea and cake' }, cursor = { 2, 13 },
          solution = 'd0', goal = { lines = { 'Bo fell asleep on the keys:', 'Car 6: tea and cake' } }, par = 2, skill = '0',
          coach = 'd0 deletes back to the start of the line.' },

        { lines = { 'It is time now. Cut the note:', 'if train.ready then', '    -- not yet: ring_bell(4)', '    open_gate()', 'end' }, cursor = { 3, 16 },
          solution = 'd^', goal = { lines = { 'It is time now. Cut the note:', 'if train.ready then', '    ring_bell(4)', '    open_gate()', 'end' } }, par = 2, skill = '^',
          coach = 'd^ deletes back to the first letter, not the space.' },
        { lines = { 'The cars are here now. Cut the note:', 'for car in train:', '    # not today: light_up(car)', '    count(car)' }, cursor = { 3, 17 },
          solution = 'd^', goal = { lines = { 'The cars are here now. Cut the note:', 'for car in train:', '    light_up(car)', '    count(car)' } }, par = 2, skill = '^',
          coach = 'd^ deletes back to the first sign, not the space.' },

        { lines = { 'The engine pulls, so it goes first:', '[seats]=[beds]=[engine]=' }, cursor = { 2, 15 },
          solution = 'D0P', goal = { lines = { 'The engine pulls, so it goes first:', '[engine]=[seats]=[beds]=' } }, par = 3, skill = '0',
          coach = 'Cut it with D. Go to the start and paste it with P.' },
        { lines = { 'The snow plow cleans the track, so it goes first:', '[mail]=[tea]=[plow]=' }, cursor = { 2, 13 },
          solution = 'D0P', goal = { lines = { 'The snow plow cleans the track, so it goes first:', '[plow]=[mail]=[tea]=' } }, par = 3, skill = '0',
          coach = 'Cut it with D. Go to the start and paste it with P.' },

        { lines = { 'The ! is at the wrong end:', '!The night train leaves at 23:40' }, cursor = { 2, 0 },
          solution = 'x$p', goal = { lines = { 'The ! is at the wrong end:', 'The night train leaves at 23:40!' } }, par = 3, skill = '$',
          coach = 'Cut it with x. Go to the other end and paste it.' },
        { lines = { 'The ? is at the wrong end:', '?Is this the train to the sea' }, cursor = { 2, 0 },
          solution = 'x$p', goal = { lines = { 'The ? is at the wrong end:', 'Is this the train to the sea?' } }, par = 3, skill = '$',
          coach = 'Cut it with x. Go to the other end and paste it.' },

        { lines = { '-- first stop, then open', 'steps = {', '    "open the doors","stop the train",', '}' }, cursor = { 3, 21 },
          solution = 'D^P', goal = { lines = { '-- first stop, then open', 'steps = {', '    "stop the train","open the doors",', '}' } }, par = 3, skill = '^', task = 'Put the two steps in the right order',
          coach = 'Cut with D. Go to the first sign and paste with P.' },
        { lines = { '-- first the lamps, then the whistle', 'steps = {', '    "blow the whistle","light the lamps",', '}' }, cursor = { 3, 23 },
          solution = 'D^P', goal = { lines = { '-- first the lamps, then the whistle', 'steps = {', '    "light the lamps","blow the whistle",', '}' } }, par = 3, skill = '^', task = 'Put the two steps in the right order',
          coach = 'Cut with D. Go to the first sign and paste with P.' },

        { lines = { 'Bo sleeps again. And this is not a question:', 'zzz zz zzz The night train leaves now?' }, cursor = { 2, 11 },
          solution = 'd0$r!', goal = { lines = { 'Bo sleeps again. And this is not a question:', 'The night train leaves now!' } }, par = 5, skill = '0', task = 'Repair both ends of the line',
          coach = 'Clean the start with d0. Then repair the end.' },
        { lines = { 'Bo sleeps again. And Ines is not asking:', 'zz zzzz zz Good night, harbor, good night?' }, cursor = { 2, 11 },
          solution = 'd0$r!', goal = { lines = { 'Bo sleeps again. And Ines is not asking:', 'Good night, harbor, good night!' } }, par = 5, skill = '0', task = 'Repair both ends of the line',
          coach = 'Clean the start with d0. Then repair the end.' },
      },
    },
  },
}

-- Something else waits on the track: a train with legs. Its feet leave a # on the signs, it sits
-- between the letters as <o o o>, and at last it has to turn around and go.
-- Seven pairs for each phase. A phase takes at most seven exercises, so no pair comes up twice.
local BOSS_REPS = {
  -- phase 1: find its footprints
  {
    { lines = { 'It stepped on the P of Pier:', 'Track 4 to the old #ier' }, cursor = { 2, 0 },
      solution = 'f#rP', goal = { lines = { 'It stepped on the P of Pier:', 'Track 4 to the old Pier' } }, par = 4, skill = 'f',
      coach = 'Its feet leave a #. Jump to it with f#.' },
    { lines = { 'It stepped on the M of Mill:', 'Track 6 to the old #ill' }, cursor = { 2, 0 },
      solution = 'f#rM', goal = { lines = { 'It stepped on the M of Mill:', 'Track 6 to the old Mill' } }, par = 4, skill = 'f',
      coach = 'Its feet leave a #. Jump to it with f#.' },

    { lines = { 'It stepped on the t of train:', 'The night #rain to the hills and the sea' }, cursor = { 2, 39 },
      solution = 'F#rt', goal = { lines = { 'It stepped on the t of train:', 'The night train to the hills and the sea' } }, par = 4, skill = 'F',
      coach = 'The # is behind you. Jump back with F#.' },
    { lines = { 'It stepped on the s of seat:', 'The last #eat in car 5 is for Nura now' }, cursor = { 2, 37 },
      solution = 'F#rs', goal = { lines = { 'It stepped on the s of seat:', 'The last seat in car 5 is for Nura now' } }, par = 4, skill = 'F',
      coach = 'The # is behind you. Jump back with F#.' },

    { lines = { 'It bent a number. This is car 6:', 'Seats 9 and 99 (car 9) are free' }, cursor = { 2, 0 },
      solution = 't)r6', goal = { lines = { 'It bent a number. This is car 6:', 'Seats 9 and 99 (car 6) are free' } }, par = 4, skill = 't',
      coach = 'The number is just before the ). Use t.' },
    { lines = { 'It bent a number. This is gate 8:', 'Train 3, track 33 (gate 3) at nine' }, cursor = { 2, 0 },
      solution = 't)r8', goal = { lines = { 'It bent a number. This is gate 8:', 'Train 3, track 33 (gate 8) at nine' } }, par = 4, skill = 't',
      coach = 'The number is just before the ). Use t.' },

    { lines = { 'It left two footprints. Take both # off:', 'Night train to the #farms and the# hills' }, cursor = { 2, 0 },
      solution = 'f#x;x', goal = { lines = { 'It left two footprints. Take both # off:', 'Night train to the farms and the hills' } }, par = 5, skill = 'f',
      coach = 'f# and x. Then ; finds the other one.' },
    { lines = { 'It left two footprints. Take both # off:', 'Hot tea in the #station and the# park' }, cursor = { 2, 0 },
      solution = 'f#x;x', goal = { lines = { 'It left two footprints. Take both # off:', 'Hot tea in the station and the park' } }, par = 5, skill = 'f',
      coach = 'f# and x. Then ; finds the other one.' },

    { lines = { 'It bent a number. This is train #7:', 'Train #2: 2 cars, 22 seats and 2 beds' }, cursor = { 2, 36 },
      solution = 'T#r7', goal = { lines = { 'It bent a number. This is train #7:', 'Train #7: 2 cars, 22 seats and 2 beds' } }, par = 4, skill = 'T',
      coach = 'The number is just after the #. Jump back with T.' },
    { lines = { 'It bent a number. This is track #1:', 'Track #5: 5 lamps, 55 bolts and 5 bells' }, cursor = { 2, 38 },
      solution = 'T#r1', goal = { lines = { 'It bent a number. This is track #1:', 'Track #1: 5 lamps, 55 bolts and 5 bells' } }, par = 4, skill = 'T',
      coach = 'The number is just after the #. Jump back with T.' },

    { lines = { 'go(track = 1, legs = "many", loud = "yes")', '-- careful: it runs on track 5' }, cursor = { 2, 29 },
      solution = 'kF1r5', goal = { lines = { 'go(track = 5, legs = "many", loud = "yes")', '-- careful: it runs on track 5' } }, par = 5, skill = 'F',
      coach = 'Go up with k. Then jump back to the number with F.' },
    { lines = { 'run(track = 8, boots = "wet", tea = "no")', '-- careful: it runs on track 2' }, cursor = { 2, 29 },
      solution = 'kF8r2', goal = { lines = { 'run(track = 2, boots = "wet", tea = "no")', '-- careful: it runs on track 2' } }, par = 5, skill = 'F',
      coach = 'Go up with k. Then jump back to the number with F.' },

    { lines = { 'It has 8 legs on track 9:', '(3 legs, 33 boots and 3 hats on track 3)' }, cursor = { 2, 12 },
      solution = 'T(r8t)r9', goal = { lines = { 'It has 8 legs on track 9:', '(8 legs, 33 boots and 3 hats on track 9)' } }, par = 8, skill = 'T',
      coach = 'One number is after the (, one is before the ).' },
    { lines = { 'It ate 5 lamps and 6 bells:', '(2 lamps, 22 bolts, 2 signs; bells: 2)' }, cursor = { 2, 13 },
      solution = 'T(r5t)r6', goal = { lines = { 'It ate 5 lamps and 6 bells:', '(5 lamps, 22 bolts, 2 signs; bells: 6)' } }, par = 8, skill = 'T',
      coach = 'One number is after the (, one is before the ).' },
  },
  -- phase 2: cut it out of the text, and its lies too
  {
    { lines = { 'It sits on the sign. Cut it out:', 'Platform 3 <o o o o o> to the sea' }, cursor = { 2, 10 },
      solution = 'df>', goal = { lines = { 'It sits on the sign. Cut it out:', 'Platform 3 to the sea' } }, par = 3, skill = 'df',
      coach = 'df> deletes all of it, from here to the >.' },
    { lines = { 'It sits on the sign. Cut it out:', 'Car 6 <o o o o o> has free beds' }, cursor = { 2, 5 },
      solution = 'df>', goal = { lines = { 'It sits on the sign. Cut it out:', 'Car 6 has free beds' } }, par = 3, skill = 'df',
      coach = 'df> deletes all of it, from here to the >.' },

    { lines = { 'It writes about its feet. Cut that:', 'Mind the gap and my hundred feet, please' }, cursor = { 2, 12 },
      solution = 'dt,', goal = { lines = { 'It writes about its feet. Cut that:', 'Mind the gap, please' } }, par = 3, skill = 'dt',
      coach = 'Delete up to the comma with dt. The comma stays.' },
    { lines = { 'It writes about its boots. Cut that:', 'Take your bag and polish my boots, please' }, cursor = { 2, 13 },
      solution = 'dt,', goal = { lines = { 'It writes about its boots. Cut that:', 'Take your bag, please' } }, par = 3, skill = 'dt',
      coach = 'Delete up to the comma with dt. The comma stays.' },

    { lines = { 'It lies! This train goes to the sea:', 'To the deep dark hole, all aboard' }, cursor = { 2, 7 },
      solution = 'ct,sea<Esc>', goal = { lines = { 'It lies! This train goes to the sea:', 'To the sea, all aboard' } }, par = 7, skill = 'ct',
      coach = 'Change up to the comma with ct. Type "sea".' },
    { lines = { 'It lies! You may bring a cat:', 'Bring a very old door, please' }, cursor = { 2, 8 },
      solution = 'ct,cat<Esc>', goal = { lines = { 'It lies! You may bring a cat:', 'Bring a cat, please' } }, par = 7, skill = 'ct',
      coach = 'Change up to the comma with ct. Type "cat".' },

    { lines = { 'It hides inside a word. Cut it out:', 'Night tra<o o o o>in to the hills' }, cursor = { 2, 0 },
      solution = 'f<df>', goal = { lines = { 'It hides inside a word. Cut it out:', 'Night train to the hills' } }, par = 5, skill = 'df',
      coach = 'Jump to its head with f<. Then use df>.' },
    { lines = { 'It hides inside a word. Cut it out:', 'Fish mar<o o o o>ket, track 2' }, cursor = { 2, 0 },
      solution = 'f<df>', goal = { lines = { 'It hides inside a word. Cut it out:', 'Fish market, track 2' } }, par = 5, skill = 'df',
      coach = 'Jump to its head with f<. Then use df>.' },

    { lines = { '-- one foot is enough: only the first', 'local f = feet(left, right, left, right)' }, cursor = { 2, 0 },
      solution = 'f,dt)', goal = { lines = { '-- one foot is enough: only the first', 'local f = feet(left)' } }, par = 5, skill = 'dt',
      coach = 'Jump to the first comma. Then delete up to the ).' },
    { lines = { '-- one boot is enough: only the first', 'local b = boots(wide, old, wet, red)' }, cursor = { 2, 0 },
      solution = 'f,dt)', goal = { lines = { '-- one boot is enough: only the first', 'local b = boots(wide)' } }, par = 5, skill = 'dt',
      coach = 'Jump to the first comma. Then delete up to the ).' },

    { lines = { 'It lies! Our train is fast:', 'The train is cold, old and slow: track 4' }, cursor = { 2, 0 },
      solution = 'fcct:fast<Esc>', goal = { lines = { 'It lies! Our train is fast:', 'The train is fast: track 4' } }, par = 10, skill = 'ct',
      coach = 'Jump to "cold". Change up to the colon.' },
    { lines = { 'It lies! Our beds are soft:', 'The beds are old, wet and full: car 6' }, cursor = { 2, 0 },
      solution = 'foct:soft<Esc>', goal = { lines = { 'It lies! Our beds are soft:', 'The beds are soft: car 6' } }, par = 10, skill = 'ct',
      coach = 'Jump to "old". Change up to the colon.' },

    { lines = { 'It sits on two lines. Cut it out of both:', 'Tra<o o o>in 4 to the pier', 'Is the last night tr<o o o o>ain late?' }, cursor = { 2, 0 },
      solution = 'f<df>jf<df>', goal = { lines = { 'It sits on two lines. Cut it out of both:', 'Train 4 to the pier', 'Is the last night train late?' } }, par = 11, skill = 'df',
      coach = 'f< and df>. Go down and do it again.' },
    { lines = { 'It sits on two lines. Cut it out of both:', 'Be<o o o>ds in car 2', 'Find hot milk and t<o o o o>ea in car 4' }, cursor = { 2, 0 },
      solution = 'f<df>jf<df>', goal = { lines = { 'It sits on two lines. Cut it out of both:', 'Beds in car 2', 'Find hot milk and tea in car 4' } }, par = 11, skill = 'df',
      coach = 'f< and df>. Go down and do it again.' },
  },
  -- phase 3: hold it at both ends. The coach is hidden here.
  {
    { lines = { 'This is not a question. Shout it with a "!":', 'Get off the track right now?' }, cursor = { 2, 0 },
      solution = '$r!', goal = { lines = { 'This is not a question. Shout it with a "!":', 'Get off the track right now!' } }, par = 3, skill = '$',
      coach = 'Go to the end with $. Then r and !.' },
    { lines = { 'You are not asking. Shout it with a "!":', 'Go away, you big iron thing?' }, cursor = { 2, 0 },
      solution = '$r!', goal = { lines = { 'You are not asking. Shout it with a "!":', 'Go away, you big iron thing!' } }, par = 3, skill = '$',
      coach = 'Go to the end with $. Then r and !.' },

    { lines = { 'Its feet stand at the start of the line:', '# # # # Night train, track 4' }, cursor = { 2, 8 },
      solution = 'd0', goal = { lines = { 'Its feet stand at the start of the line:', 'Night train, track 4' } }, par = 2, skill = '0',
      coach = 'Delete back to the start with d0.' },
    { lines = { 'Its feet stand at the start of the line:', '# # # # # Mail train, track 2' }, cursor = { 2, 10 },
      solution = 'd0', goal = { lines = { 'Its feet stand at the start of the line:', 'Mail train, track 2' } }, par = 2, skill = '0',
      coach = 'Delete back to the start with d0.' },

    { lines = { '-- it stepped on the s of stop', 'if track.shakes then', '    #top(train, 4, "now")', 'end' }, cursor = { 3, 24 },
      solution = '^rs', goal = { lines = { '-- it stepped on the s of stop', 'if track.shakes then', '    stop(train, 4, "now")', 'end' } }, par = 3, skill = '^',
      coach = 'Go to the first sign of the text with ^.' },
    { lines = { '-- it stepped on the l of lock', 'if legs.near then', '    #ock(gate, 6, "fast")', 'end' }, cursor = { 3, 24 },
      solution = '^rl', goal = { lines = { '-- it stepped on the l of lock', 'if legs.near then', '    lock(gate, 6, "fast")', 'end' } }, par = 3, skill = '^',
      coach = 'Go to the first sign of the text with ^.' },

    { lines = { 'Turn it around! Its head @ goes to the end:', '@=o=o=o=o=o=o=' }, cursor = { 2, 7 },
      solution = '0x$p', goal = { lines = { 'Turn it around! Its head @ goes to the end:', '=o=o=o=o=o=o=@' } }, par = 4, skill = '$', task = 'Move the head @ to the end',
      coach = 'Cut the head with 0x. Paste it at the end.' },
    { lines = { 'Turn it around! Its tail ~ goes to the start:', '=o=o=o=o=o=o=~' }, cursor = { 2, 6 },
      solution = '$x0P', goal = { lines = { 'Turn it around! Its tail ~ goes to the start:', '~=o=o=o=o=o=o=' } }, par = 4, skill = '0', task = 'Move the tail ~ to the start',
      coach = 'Cut the tail with $x. Paste it at the start with P.' },

    { lines = { 'It is here! Cut the note:', 'if legs.near then', '    -- not yet: ring_bell()', '    close_gate()', 'end' }, cursor = { 3, 16 },
      solution = 'd^', goal = { lines = { 'It is here! Cut the note:', 'if legs.near then', '    ring_bell()', '    close_gate()', 'end' } }, par = 2, skill = '^',
      coach = 'Delete back to the first sign with d^.' },
    { lines = { 'It is here! Cut the note:', 'for leg in legs:', '    # too scary: tickle(leg)', '    run()' }, cursor = { 3, 17 },
      solution = 'd^', goal = { lines = { 'It is here! Cut the note:', 'for leg in legs:', '    tickle(leg)', '    run()' } }, par = 2, skill = '^',
      coach = 'Delete back to the first sign with d^.' },

    { lines = { '-- it mixed up the steps: first bell, then gate', 'steps = {', '    "shut the gate","ring the bell",', '}' }, cursor = { 3, 20 },
      solution = 'D^P', goal = { lines = { '-- it mixed up the steps: first bell, then gate', 'steps = {', '    "ring the bell","shut the gate",', '}' } }, par = 3, skill = '^', task = 'Put the bell before the gate',
      coach = 'Cut with D. Go to the first sign and paste with P.' },
    { lines = { '-- it mixed up the steps: take the lamp, then run', 'steps = {', '    "run to the gate","take the lamp",', '}' }, cursor = { 3, 22 },
      solution = 'D^P', goal = { lines = { '-- it mixed up the steps: take the lamp, then run', 'steps = {', '    "take the lamp","run to the gate",', '}' } }, par = 3, skill = '^', task = 'Put the lamp before the run',
      coach = 'Cut with D. Go to the first sign and paste with P.' },

    { lines = { 'One last push! Cut it out and shout the rest:', 'The tr<o o o>ack is free?' }, cursor = { 2, 0 },
      solution = 'f<df>$r!', goal = { lines = { 'One last push! Cut it out and shout the rest:', 'The track is free!' } }, par = 8, skill = '$', task = 'Cut it out and put a "!" at the end',
      coach = 'f< and df>. Then repair the end of the line.' },
    { lines = { 'One last push! Cut it out and shout the rest:', 'The night tra<o o o>in leaves?' }, cursor = { 2, 0 },
      solution = 'f<df>$r!', goal = { lines = { 'One last push! Cut it out and shout the rest:', 'The night train leaves!' } }, par = 8, skill = '$', task = 'Cut it out and put a "!" at the end',
      coach = 'f< and df>. Then repair the end of the line.' },
  },
}

-- Small troubles of a night at the station: a bag nobody wants, a tired signal, and steam.
chapter.enemies = {
  {
    name = 'Lost Bag',
    idle = {
      [[     .--.     ]],
      [[  .=-'--'-=.  ]],
      [[  |#| oo |#|  ]],
      [[  |#|_--_|#|  ]],
    },
    hurt = {
      [[  *  .--.  *  ]],
      [[  .=-'--'-=.  ]],
      [[ *|#| >< |#|* ]],
      [[  |#|_()_|#|  ]],
    },
    ko = {
      [[  +  K.O.  +  ]],
      [[  \=-'--'-=/  ]],
      [[ ~ )_&~%_( ~  ]],
      [[  |#|_xx_|#|% ]],
    },
  },
  {
    name = 'Sleepy Signal',
    idle = {
      [[    .--.====> ]],
      [[    |oO|      ]],
      [[    |__|      ]],
      [[    _||_      ]],
    },
    hurt = {
      [[ *  .--.==  * ]],
      [[    |><| \\   ]],
      [[    |()|  v   ]],
      [[ *  _||_    * ]],
    },
    ko = {
      [[  +  K.O.  +  ]],
      [[              ]],
      [[ |   .----.   ]],
      [[_|===|_xx_|==>]],
    },
  },
  {
    name = 'Steam Puff',
    idle = {
      [[    .-~~-.    ]],
      [[  .( o  o ).  ]],
      [[ (    ..    ) ]],
      [[  `~-.__.-~'  ]],
    },
    hurt = {
      [[ *  .-~~-.  * ]],
      [[ ~.( >  < ).~ ]],
      [[ (    OO    ) ]],
      [[ *`~-.  .-~'* ]],
    },
    ko = {
      [[  ~  K.O.  ~  ]],
      [[ .-~.    .~-. ]],
      [[(  x )  ( x  )]],
      [[ `~-'  . `-~' ]],
    },
  },
}

chapter.boss = {
  id = 'boss5',
  name = 'Iron Centipede',
  hp = 200,
  phases = { 130, 65 },
  phase_skills = {
    { label = 'f F t T', skills = { 'f', 'F', 't', 'T' }, desc = 'Weak: f F t T (find its footprints)' },
    { label = 'df dt ct', skills = { 'df', 'dt', 'ct' }, desc = 'Weak: df dt ct (cut it out of the text)' },
    { label = '0 ^ $', skills = { '0', '^', '$' }, desc = 'Weak: 0 ^ $ (hold it at both ends)' },
  },
  attack = 'HUNDRED BOOTS',
  art = {
    idle = {
      [[ \_/  ___  ___  ]],
      [[(o o)|[_]||[_]|>]],
      [[(_=_)|___||___| ]],
      [[ /|\ /|\ /|\ /|\]],
    },
    hurt = {
      [[*\_/  ___* ___ *]],
      [[(x x)|[_]||[_]|>]],
      [[(_O_)|___||___| ]],
      [[*\|/ /|\ \|/ /|\]],
    },
    phase = {
      [[!\_/!~___~~___~!]],
      [[(@ @)|[#]||[#]|>]],
      [[(VVV)|###||###| ]],
      [[//|\\/|\\//|\//|]],
    },
  },
  reps = BOSS_REPS,
}

return chapter
