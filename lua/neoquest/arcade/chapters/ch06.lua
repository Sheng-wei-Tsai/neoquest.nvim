-- Chapter 6 content: Sela dives to the wreck of the Marigold. The fog horn is broken, and the noon
-- ferry needs the bell of the wreck to find the harbor. lua/neoquest/arcade/chapters/init.lua
-- describes the format. Every lesson is ten pairs of exercises, and a round plays one of each pair
-- in order. So a pair is one moment told in two ways, with the same par.
--
-- Here the texts are long, and several exercises share one. In the texts about the sea and the
-- ship, the line number is the number of meters. An exercise that changes a text is made from the
-- finished one with the two helpers below, and its goal is the finished text.

-- The text with more lines in it. The first of them becomes line row.
local function with(text, row, ...)
  local out = vim.list_slice(text, 1, row - 1)
  vim.list_extend(out, { ... })
  return vim.list_extend(out, text, row)
end

-- The text with other lines in some places: { [row] = line }
local function changed(text, lines)
  local out = vim.list_slice(text)
  for row, line in pairs(lines) do out[row] = line end
  return out
end

-- ------------------------------------------------------------------------
-- Texts for 6.1: the way down
-- ------------------------------------------------------------------------
local NOTE = {
  'Good morning, Sela! It is Runa from the paper.',
  'The fog horn broke last night. Now it only says "pff".',
  'The ferry comes at noon, and there is thick fog.',
  'It needs a loud bell, or it will not find the harbor.',
  'Gus knows one! It sank with the Marigold.',
  'That was sixty years ago, just outside the harbor.',
  'The Marigold had a crew of five and one goat.',
  'All five came home in a small boat. So did the goat.',
  'They saved the soup pot, too. Nura still cooks in it.',
  'But nobody saved the bell.',
  'Gus says you could hear it on both sides of the bay.',
  'The wreck lies on the sea floor, 24 meters down.',
  'Pim has a boat and a rope of 24 meters.',
  'There is a ribbon on the rope every 4 meters.',
  'Maybe the bell hangs at the front of the ship.',
  'Maybe at the back. Gus was very small then.',
  'Please take a good lamp. It is dark down there.',
  'Be up before noon. The ferry passes over the wreck.',
  'Omar wants to ring the bell first. Say no.',
  'Thank you! Runa',
}

local LOG = {
  '06:40 Fog. Pim cannot see the end of the boat.',
  '06:45 The fog horn is broken. It only says "pff".',
  '06:50 The noon ferry needs a sound to find the harbor.',
  '06:55 Sela will get the bell from the old wreck.',
  '07:00 Radio check: Sela says hello.',
  '07:05 Sela packs a lamp, a knife and a hook.',
  '07:10 Nura brings a pot of soup for the crew.',
  '07:15 Pim tries the soup. All of it.',
  '07:20 Radio check: Pim says sorry about the soup.',
  '07:25 The boat leaves the pier, very slowly.',
  '07:30 A gull sits down on the boat. It stays.',
  '07:35 Here it is! The wreck is right below us.',
  '07:40 Radio check: loud and clear.',
  '07:45 Pim drops the rope. It is 24 meters long.',
  '07:50 Omar calls. He wants to ring the bell first.',
  '07:55 Sela says no.',
  '08:00 Radio check: the gull says something, too.',
  '08:05 Sela cleans her mask.',
  '08:10 Sela sits on the side of the boat.',
  '08:15 Three, two, one.',
  '08:20 Splash! Sela is in the water.',
}

-- One line for each meter, with a ribbon every 4 meters. So <C-d> goes from ribbon to ribbon.
local SEA = {
  'The boat. Pim holds the rope and waves.',
  'Soft gray light. The fog stays up there.',
  'A paper cup. Sela puts it in her bag.',
  'Small silver fish, hundreds of them.',
  'A red ribbon on the rope.',
  'The water gets cold here.',
  'A jellyfish. Do not touch it!',
  'The boat is only a small shadow now.',
  'A blue ribbon on the rope.',
  'An old shoe swims by. No, it is a fish.',
  'It is quiet. Only bubbles.',
  'A drum stick. Omar will be happy.',
  'A white ribbon on the rope.',
  'Time to turn on the lamp.',
  'A crab sits on the rope. It looks angry.',
  'Black water. The lamp shows three meters of it.',
  'A yellow ribbon on the rope.',
  'Something big turns around and swims away.',
  'The top of a mast!',
  'A sail, full of holes and fish.',
  'A green ribbon on the rope.',
  'The deck of the Marigold.',
  'Sand, stones and one more shoe.',
  'The sea floor. The rope ends here.',
}

local BAG = {
  'Pim packed this bag for Sela:',
  'a lamp',
  'a second lamp',
  'a knife',
  'a strong hook',
  'twenty meters of rope',
  'a bag of air for the bell',
  'a board to write on',
  'a pen that works under water',
  'a plan of the ship',
  'a map of the reefs',
  'a clock',
  'warm gloves',
  'a whistle',
  'a small mirror',
  'a spare mask',
  'two spare straps',
  'a photo of Pim, for luck',
}

local STEPS = {
  'Check your air.',
  'Turn on the second lamp.',
  'Tie the rope to the deck.',
  'Say hello to the crab. Be polite.',
  'Look for the bell at the back of the ship.',
  'Look under the big wheel.',
  'Look in the kitchen.',
  'Look behind the piano.',
  'Look at the front of the ship.',
  'Ask the crab. It knows this ship.',
  'Cut the bell free with the knife.',
  'Put the bell on the hook.',
  'Fill the bag with air, so the bell gets light.',
  'Take a photo for Runa.',
  'Pick up one shoe for Pim.',
  'Take the rope off the deck.',
  'Wave to the crab and go home.',
  'Most important: be up before noon!',
}

local BOARD = {
  'Today. I am at the back of the ship.',
  'The crab says hello. I think.',
  'The ship lies flat on the sand.',
  'It is longer than I thought: 30 meters.',
  'There is no bell at the back.',
  'There is a hook for one, but it is empty.',
  'The wheel still turns.',
  'The captain had a nice chair.',
  'I can see a long way with the new lamp.',
  'Most of what I see is fish.',
  'The plan has one line for each meter.',
  'Pim has the same plan on the boat.',
  'So Pim can call a number, and I go there.',
  'My air is fine.',
  'My feet are cold.',
  'Next: along the ship, meter by meter.',
}

-- ------------------------------------------------------------------------
-- Texts for 6.2: along the ship
-- ------------------------------------------------------------------------
-- One line for each meter of the ship
local SHIP = {
  'The back of the ship. A crab lives here now.',
  'The big wheel. It still turns.',
  'The captain\'s chair, full of sand.',
  'A round window. A fish looks out.',
  'The captain\'s room. The door is open.',
  'A bed. An eel is asleep in it.',
  'A desk with a bottle of ink.',
  'Stairs down to the kitchen.',
  'The kitchen. The soup pot is missing.',
  'Forty spoons and no forks.',
  'A long table. Shrimps sit around it.',
  'The bed of the goat. Her name was Duchess.',
  'A hole in the deck. Do not fall in.',
  'The big mast.',
  'A fishing net. Stay away from it!',
  'A box of lamps. One of them still works!',
  'A box of tea. It is very weak tea now.',
  'A piano. Nobody knows why.',
  'Half of a small boat.',
  'Rope, rope and more rope.',
  'The second mast, broken in two.',
  'A cupboard full of plates. Not one is broken.',
  'An anchor, as tall as Pim.',
  'A box of shoes. So they come from here!',
  'The room of the crew. Five beds.',
  'A card game. Someone was winning.',
  'A locked door. No, it is only stuck.',
  'A dark room. Something shines in here.',
  'The bell! It is green and very big.',
  'The front of the ship. A wooden goat looks out.',
}

local BOOK = {
  'The Book of the Marigold',
  'The crew: line 9',
  'The goat: line 15',
  'The bell: line 20',
  'The soup: line 26',
  'The last day: line 31',
  '',
  'Please do not get this book wet.',
  'The crew',
  'Captain Rose Marlow never got lost. Not once.',
  'Old Ben, Young Ben and Ben did the work.',
  'Tilly cooked.',
  'Nobody was the boss of the goat.',
  '',
  'The goat',
  'Duchess came on board to eat the old rope.',
  'She ate the new rope, too.',
  'She slept in a bed. Young Ben slept on the floor.',
  '',
  'The bell',
  'It was made for a tower, but the tower fell down.',
  'In fog we ring it ten times.',
  'It is so loud that fish turn around.',
  'We keep it at the front, one meter from the end.',
  '',
  'The soup',
  'Fish, onions, potatoes and a lot of pepper.',
  'Never ask Tilly what else is in it.',
  'The goat likes it. The goat likes everything.',
  '',
  'The last day',
  'Fog. A rock. A big noise.',
  'We all sit in the small boat and eat soup.',
  'Goodbye, Marigold. You were a good ship.',
}

local PUMP = {
  '-- The air pump on the Little Soup',
  'pump = "on"',
  'speed = "slow"',
  'sound = "put put put"',
  'smell = "bad"',
  'hose = "yellow"',
  'hose_length = "40 meters"',
  'hose_holes = "none"',
  'filter = "clean"',
  'filter_check = "every day"',
  'oil = "fresh"',
  'oil_check = "every week"',
  'water = "none"',
  'air = "cold"',
  'air_smell = "nice"',
  'air_left = "three hours"',
  'alarm = "loud"',
  'alarm_light = "red"',
  'alarm_test = "passed"',
  'handle = "down"',
  'lid = "closed"',
  'seat = "no seat, please stand"',
  'gull = "do not feed"',
  'owner = "Pim"',
  'helper = "nobody yet"',
}

local RADIO = {
  '08:30 Sela is on the deck. She sees a crab.',
  '08:35 Pim opens the plan. It is upside down.',
  '08:40 Pim turns the plan around.',
  '08:45 Sela tries the big wheel. The ship stays here.',
  '08:50 Sela looks into the captain\'s room.',
  '08:55 The eel wakes up. Sela leaves the room.',
  '09:00 Radio check: all is well.',
  '09:05 Sela counts the spoons for Lin. Forty!',
  '09:10 Pim wants to know about the forks.',
  '09:15 There are no forks.',
  '09:20 Sela finds the bed of the goat.',
  '09:25 Pim cries a little.',
  '09:30 Radio check: all is well again.',
  '09:35 Sela takes a lamp from the box. It works!',
  '09:40 Sela plays one note on the piano.',
  '09:45 A hundred fish swim away.',
  '09:50 Nura calls. She makes new soup.',
  '09:55 Sela climbs over the second mast.',
  '10:00 Radio check: Sela is at the crew room.',
  '10:05 The door is stuck. Sela pushes.',
  '10:10 The door is open!',
  '10:15 Something shines in the dark.',
  '10:20 The bell! Sela has found the bell!',
  '10:25 Pim dances. The boat moves a lot.',
  '10:30 Now it has to come up. The ferry comes at noon.',
}
local SOUP = '----- soup break -----'

-- ------------------------------------------------------------------------
-- Texts for 6.3: the way home. Between two reefs there is open water, an empty line.
-- ------------------------------------------------------------------------
local ROUTE = {
  'The wreck',
  'The bell is on the hook. It is as heavy as Omar.',
  'Check your air. Check your lamp. Go!',
  '',
  'Cabbage Reef',
  'It looks like a garden and smells like fish.',
  'Small shrimps clean your hands for free.',
  'Stay on the left side.',
  '',
  'The Long Wall',
  'Swim along the wall, not over it.',
  'An old eel lives in the third hole.',
  'Be nice to her. She is the boss here.',
  'The water pulls you to the south.',
  '',
  'Spoon Reef',
  'Loud Spoons lost a box of spoons here.',
  'They shine, so you will see it.',
  '',
  'The Sand Road',
  'Flat and easy. Rest for three minutes.',
  'Pim waits above you with the boat and the rope.',
  'Leave the shoes where they are.',
  '',
  'The ladder',
  'The bell goes first, then you.',
  'Be there before noon!',
}

local WATCH = {
  '[clock]',
  'start = "08:20"',
  'ferry = "12:00"',
  '',
  '[lamp]',
  'light = "white"',
  'hours = "4"',
  'spare = "one, from the wreck"',
  '',
  '[air]',
  'left = "half"',
  'alarm = "loud"',
  'helper = "Pim"',
  'voice = "calm"',
  '',
  '[bell]',
  'metal = "bronze"',
  'weight = "one Omar"',
  '',
  '[stops]',
  'first = "Spoon Reef"',
  'second = "The Sand Road"',
  'minutes = "3"',
  '',
  '[boat]',
  'name = "Little Soup"',
  'color = "orange"',
}

local RULES = {
  'If your air gets low:',
  '\tstop and look up',
  '\ttell Pim',
  '\tswim to the ladder',
  '',
  'If your lamp goes out:',
  '\tdo not swim',
  '\tcount to ten',
  '\tfind the rope',
  '',
  'If a big fish comes:',
  '\tturn your lamp away',
  '\tstay near the reef',
  '\tdo not say "dinner"',
  '',
  'If you hear the ferry:',
  '\tgo down, not up',
  '\thold the bell',
  '\twait',
}

local SONG = {
  'Lin wrote a song for the bell.',
  '',
  'The fog is thick, the sea is wide,',
  'the ferry cannot see the side.',
  '',
  'Ring, ring, old Marigold,',
  'bring them in, bring them in!',
  '',
  'The soup is hot, the lamps are lit,',
  'there is a chair where you can sit.',
  '',
  'Ring, ring, old Marigold,',
  'bring them in, bring them in!',
  '',
  'The night was long, the bell was deep,',
  'and sixty years it was asleep.',
}
local REFRAIN = { '', 'Ring, ring, old Marigold,', 'bring them in, bring them in!' }

local CALLS = {
  'What Pim says on the radio:',
  '',
  'Good morning, ferry! How is the fog?',
  'Our horn is broken.',
  '',
  'Please go slowly.',
  'Listen for a bell.',
  '',
  'Ferry, this is Pim again.',
  'The bell is on its way.',
  '',
  'Please go slowly.',
  'Listen for a bell.',
  '',
  'Ferry, this is still Pim.',
  'The bell is at Spoon Reef now.',
}
local PLEASE = { '', 'Please go slowly.', 'Listen for a bell.' }

local LETTER = {
  'Dear Pim,',
  'I am at the Sand Road with the bell.',
  'I rest for three minutes.',
  '',
  'My lamp is not as bright as before.',
  'The spare lamp went out, too.',
  '',
  'It is strange. I see a small light in front of me.',
  'It dances a little. It is very pretty.',
  '',
  'I will take a closer look.',
  'Sela',
}

-- ------------------------------------------------------------------------
-- Texts for the boss
-- ------------------------------------------------------------------------
-- The rope again, one line for each meter. Pim hung a lamp at every ribbon for the way up.
local DARK = {
  'The boat. Pim pulls the rope. It does not move.',
  'Gray light. It is almost half past eleven.',
  'The silver fish hide under the boat.',
  'A shadow. It was not here this morning.',
  'Lamp 1 is out. It is still warm.',
  'Who eats light?',
  'Two round eyes. Now they are gone.',
  'Cold water, and no colors at all.',
  'Lamp 2 is out. There are teeth marks on it.',
  'The jellyfish hides behind the rope.',
  'Bubbles. They are not from Sela.',
  'A tail, as wide as a door.',
  'Lamp 3 is out. Somebody licked it.',
  'The angry crab is back. Now it looks afraid.',
  '',
  'That was a meter of pure black water.',
  'Lamp 4 is out. Something burps.',
  'Teeth. A lot of teeth.',
  'A small light dances. Do not follow it!',
  'It is not a lamp. It is part of a fish.',
  'Lamp 5 is out. Now it is really dark.',
  'The Lantern Angler opens its mouth.',
  'The bell shines a little. It is still here.',
  'Sela stands on the sand and holds the rope.',
}

local TRICKS = {
  'How to get past a Lantern Angler:',
  'Turn off your own lamp.',
  'Hold the rope with one hand.',
  'Hold the bell with the other hand.',
  'Do not look at the dancing light!',
  'Do not say "nice fish". It is not nice.',
  'Count the ribbons with your fingers.',
  'Stay away from the teeth.',
  '',
  'When it is very near:',
  'Think of soup.',
  'Close your eyes.',
  'Ring the bell as hard as you can!',
}

-- The light board on the boat: one line for each lamp
local LIGHTS = {
  'ladder = "on"',
  'mast = "on"',
  'kitchen = "on"',
  'engine = "on"',
  'red_ribbon = "on"',
  'soup_pot = "on"',
  'gull = "on"',
  'boat_name = "on"',
  'blue_ribbon = "on"',
  'rope = "on"',
  'bubbles = "on"',
  'jellyfish = "on"',
  'white_ribbon = "on"',
  'crab = "on"',
  'long_wall = "on"',
  'spoon_reef = "on"',
  'yellow_ribbon = "on"',
  'sand_road = "on"',
  'big_mast = "on"',
  'piano = "on"',
  'green_ribbon = "on"',
  'deck = "on"',
  'bell = "on"',
  'shoe_box = "on"',
  'sea_floor = "on"',
  'exit = "on"',
}

local FISH = {
  'The Lantern Angler',
  'It is as long as the Little Soup.',
  'It eats light: lamps, stars, birthday candles.',
  '',
  'Its lamp',
  'It hangs in front of its mouth.',
  'This is the only light that it never eats.',
  '',
  'Its teeth',
  'There are about ninety.',
  'Nobody counted twice.',
  'Some of them glow.',
  '',
  'Its ears',
  'They are very good. Too good.',
  'It hates loud music.',
  'It stayed away for a year after the first show.',
  '',
  'Its bed',
  'It sleeps in a hole under the wreck.',
  'It wakes up when someone turns on a lamp.',
  '',
  'The way out',
  'Ring the bell.',
  'Ring it again.',
  'Swim!',
}

local RING = {
  'How to ring in the dark',
  '',
  'Hit the bell with the knife.',
  'DONG!',
  'Count to three.',
  '',
  'The fish shuts its eyes.',
  'Swim up to the next ribbon.',
  '',
  'The fish comes back.',
  'It is not happy.',
  'So do it all again:',
}
local AGAIN = { '', 'Hit the bell with the knife.', 'DONG!', 'Count to three.' }

local NOON = {
  '11:48 DONG! The Angler shuts its eyes.',
  '11:50 DONG! It spits out all five lamps.',
  '',
  '11:52 There is light from the sand to the boat.',
  '11:54 Sela is up! The gull says hello.',
  '',
  '11:56 The bell hangs on the pier.',
  '11:58 Omar may ring it. He is the loudest.',
  '',
  '12:00 DONG! The ferry turns and finds the harbor.',
  '12:05 Nura has soup for everyone.',
}

local chapter = {
  id = 6,
  name = 'The Deep Dive',
  lessons = {
    -- Morning. Sela reads why the town needs her, jumps in and follows the rope to the sea floor.
    {
      id = '6.1', name = 'Down the Rope',
      desc = 'gg goes to the first line, G to the last. <C-d> sinks 4 lines, <C-u> rises 4.',
      skills = { 'gg', 'G', '<C-d>', '<C-u>' }, goal_seconds = 33, goal_keys = 23,
      reps = {
        { lines = NOTE, cursor = { 1, 0 }, solution = '<C-d>', goal = { cursor = { 5, 0 } }, par = 1, skill = '<C-d>',
          coach = '<C-d> goes down 4 lines, half a screen.' },
        { lines = LOG, cursor = { 1, 0 }, solution = '<C-d>', goal = { cursor = { 5, 0 } }, par = 1, skill = '<C-d>',
          coach = '<C-d> goes down 4 lines, half a screen.' },

        { lines = NOTE, cursor = { 5, 0 }, solution = 'G', goal = { cursor = { 20, 0 } }, par = 1, skill = 'G',
          coach = 'G goes to the last line. Who wrote this?' },
        { lines = LOG, cursor = { 5, 0 }, solution = 'G', goal = { cursor = { 21, 0 } }, par = 1, skill = 'G',
          coach = 'G goes to the last line. Is Sela in the water?' },

        { lines = SEA, cursor = { 1, 0 }, solution = '<C-d><C-d>', goal = { cursor = { 9, 0 } }, par = 2, skill = '<C-d>',
          coach = 'Two times <C-d>: 8 meters down.' },
        { lines = SEA, cursor = { 5, 0 }, solution = '<C-d><C-d>', goal = { cursor = { 13, 0 } }, par = 2, skill = '<C-d>',
          coach = 'Sink two ribbons: two times <C-d>.' },

        { lines = SEA, cursor = { 13, 0 }, solution = '<C-u>', goal = { cursor = { 9, 0 } }, par = 1, skill = '<C-u>',
          coach = 'Too fast! <C-u> goes up 4 lines.' },
        { lines = SEA, cursor = { 17, 0 }, solution = '<C-u>', goal = { cursor = { 13, 0 } }, par = 1, skill = '<C-u>',
          coach = 'Do your ears hurt? <C-u> goes up 4 lines.' },

        { lines = SEA, cursor = { 9, 0 }, solution = 'G', goal = { cursor = { 24, 0 } }, par = 1, skill = 'G',
          coach = 'All the way down to the sea floor with G.' },
        { lines = SEA, cursor = { 13, 0 }, solution = 'G', goal = { cursor = { 24, 0 } }, par = 1, skill = 'G',
          coach = 'All the way down to the sea floor with G.' },

        { lines = SEA, cursor = { 24, 0 }, solution = 'gg', goal = { cursor = { 1, 0 } }, par = 2, skill = 'gg',
          coach = 'The bag is still on the boat! gg goes to line 1.' },
        { lines = SEA, cursor = { 22, 0 }, solution = 'gg', goal = { cursor = { 1, 0 } }, par = 2, skill = 'gg',
          coach = 'The hook is still on the boat! gg goes to line 1.' },

        { lines = SEA, cursor = { 24, 0 }, solution = 'gg<C-d>', goal = { cursor = { 5, 0 } }, par = 3, skill = 'gg',
          coach = 'The bag fell to 5 meters. Go to the top, then <C-d>.' },
        { lines = SEA, cursor = { 1, 0 }, solution = 'G<C-u><C-u>', goal = { cursor = { 16, 0 } }, par = 3, skill = '<C-u>',
          coach = 'Down again! To the bottom, then up two times.' },

        { lines = with(BAG, 5, 'a hair dryer (Pim, why?)'), cursor = { 1, 0 }, solution = '<C-d>dd', par = 3, goal = { lines = BAG }, skill = '<C-d>',
          coach = 'Go down half a screen. Then delete the line.' },
        { lines = with(BAG, 8, 'a cake on a plate (Pim, why?)'), cursor = { 12, 0 }, solution = '<C-u>dd', par = 3, goal = { lines = BAG }, skill = '<C-u>',
          coach = 'Go up half a screen. Then delete the line.' },

        { lines = STEPS, cursor = { 9, 0 }, solution = 'ggyyGp', par = 6, goal = { lines = with(STEPS, 19, STEPS[1]) }, skill = 'G',
          task = 'Check your air again at the very end',
          coach = 'Copy the first line. Paste it after the last one.' },
        { lines = STEPS, cursor = { 9, 0 }, solution = 'GyyggP', par = 6, goal = { lines = with(STEPS, 1, STEPS[18]) }, skill = 'gg',
          task = 'The last line is important. Put it on top, too',
          coach = 'Copy the last line. Paste it above the first one.' },

        { lines = with(BOARD, 1, 'Yesterday. Shopping:', 'bread', 'onions for Nura', 'cat food (we have no cat)'), cursor = { 4, 0 },
          solution = 'dgg', par = 3, goal = { lines = BOARD }, skill = 'gg',
          task = 'The notes from yesterday can go',
          coach = 'd works with gg: from here to the first line.' },
        { lines = with(BOARD, 17, 'Pim on the radio: la la la', 'Pim: is this thing on?', 'Pim: la la laaa', 'Pim: oh. It is on.'), cursor = { 13, 0 },
          solution = '<C-d>dG', par = 3, goal = { lines = BOARD }, skill = 'G',
          task = 'Pim sings at the end. Cut his four lines',
          coach = 'd works with G: from here to the last line.' },
      },
    },

    -- On the ship. Sela has the same plan as Pim, so Pim calls a number and she goes there.
    {
      id = '6.2', name = 'Meter by Meter',
      desc = 'A number and G go to that line: 5G to line 5, 12G to line 12',
      skills = { '5G' }, goal_seconds = 65, goal_keys = 47,
      reps = {
        { lines = SHIP, cursor = { 1, 0 }, solution = '7G', goal = { cursor = { 7, 0 } }, par = 2, skill = '5G',
          coach = '"Go to meter 7!" says Pim. 7G goes to line 7.' },
        { lines = SHIP, cursor = { 1, 0 }, solution = '8G', goal = { cursor = { 8, 0 } }, par = 2, skill = '5G',
          coach = '"Go to meter 8!" says Pim. 8G goes to line 8.' },

        { lines = SHIP, cursor = { 2, 0 }, solution = '16G', goal = { cursor = { 16, 0 } }, par = 3, skill = '5G',
          coach = 'Pim calls 16. Type the number, then G.' },
        { lines = SHIP, cursor = { 2, 0 }, solution = '18G', goal = { cursor = { 18, 0 } }, par = 3, skill = '5G',
          coach = 'Pim calls 18. Type the number, then G.' },

        { lines = SHIP, cursor = { 30, 0 }, solution = '12G', goal = { cursor = { 12, 0 } }, par = 3, skill = '5G',
          coach = '12G also goes up. Only the number counts.' },
        { lines = SHIP, cursor = { 30, 0 }, solution = '10G', goal = { cursor = { 10, 0 } }, par = 3, skill = '5G',
          coach = '10G also goes up. Only the number counts.' },

        { lines = SHIP, cursor = { 23, 0 }, solution = '3G', goal = { cursor = { 3, 0 } }, par = 2, skill = '5G',
          coach = 'Did Pim say 3? Back to line 3, then.' },
        { lines = SHIP, cursor = { 26, 0 }, solution = '6G', goal = { cursor = { 6, 0 } }, par = 2, skill = '5G',
          coach = 'Did Pim say 6? Back to line 6, then.' },

        { lines = with(SHIP, 17, 'A bus stop. Pim, did you draw this?'), cursor = { 3, 0 }, solution = '17Gdd', par = 5, goal = { lines = SHIP }, skill = '5G',
          coach = 'Ships have no bus stop. Go there and delete it.' },
        { lines = with(SHIP, 21, 'A shark with a hat. Pim, did you draw this?'), cursor = { 3, 0 }, solution = '21Gdd', par = 5, goal = { lines = SHIP }, skill = '5G',
          coach = 'No shark has a hat. Go there and delete it.' },

        { lines = BOOK, cursor = { 1, 0 }, solution = '20G', goal = { cursor = { 20, 0 } }, par = 3, skill = '5G',
          task = 'Open the page about the bell',
          coach = 'The list at the top says where the bell page is.' },
        { lines = BOOK, cursor = { 1, 0 }, solution = '26G', goal = { cursor = { 26, 0 } }, par = 3, skill = '5G',
          task = 'Open the page about the soup',
          coach = 'The list at the top says where the soup page is.' },

        { lines = changed(PUMP, { [1] = '-- ERROR on line 14: the air must be cold', [14] = 'air = "hot and wet"' }), cursor = { 1, 0 },
          solution = '14Gci"cold<Esc>', par = 11, goal = { lines = changed(PUMP, { [1] = '-- ERROR on line 14: the air must be cold' }) }, skill = '5G',
          coach = 'Go to the line in the message. Use ci".' },
        { lines = changed(PUMP, { [1] = '-- ERROR on line 17: the alarm must be loud', [17] = 'alarm = "shy"' }), cursor = { 1, 0 },
          solution = '17Gci"loud<Esc>', par = 11, goal = { lines = changed(PUMP, { [1] = '-- ERROR on line 17: the alarm must be loud' }) }, skill = '5G',
          coach = 'Go to the line in the message. Use ci".' },

        { lines = with(PUMP, 7, '-- old: hose_length = "2 meters"', '-- old: hose_holes = "two"', '-- old: hose_holes = "three"'), cursor = { 9, 0 },
          solution = 'd7G', par = 3, goal = { lines = PUMP }, skill = '5G',
          coach = 'd works with 7G: from here up to line 7.' },
        { lines = with(PUMP, 6, '-- old: smell = "fish"', '-- old: smell = "old fish"', '-- old: smell = "very old fish"', '-- old: hose = "pink"'), cursor = { 9, 0 },
          solution = 'd6G', par = 3, goal = { lines = PUMP }, skill = '5G',
          coach = 'd works with 6G: from here up to line 6.' },

        { lines = with(with(RADIO, 6, 'noise: krrrk'), 21, 'noise: krrrk krrrk'), cursor = { 1, 0 },
          solution = '21Gdd6Gdd', par = 9, goal = { lines = RADIO }, skill = '5G',
          task = 'Delete the two lines of noise',
          coach = 'Start with the lower one. Do you see why?' },
        { lines = with(with(RADIO, 8, 'noise: fssssh'), 24, 'noise: fsh fsh'), cursor = { 1, 0 },
          solution = '24Gdd8Gdd', par = 9, goal = { lines = RADIO }, skill = '5G',
          task = 'Delete the two lines of noise',
          coach = 'Start with the lower one. Do you see why?' },

        { lines = with(RADIO, 3, SOUP), cursor = { 3, 0 }, solution = 'yy20GP', par = 6, goal = { lines = with(with(RADIO, 3, SOUP), 20, SOUP) }, skill = '5G',
          task = 'Pim wants one more soup break, as line 20',
          coach = 'Copy it. P on line 20 makes it the new line 20.' },
        { lines = with(RADIO, 23, SOUP), cursor = { 23, 0 }, solution = 'yy11GP', par = 6, goal = { lines = with(with(RADIO, 23, SOUP), 11, SOUP) }, skill = '5G',
          task = 'Pim wants one more soup break, as line 11',
          coach = 'Copy it. P on line 11 makes it the new line 11.' },
      },
    },

    -- The bell is too heavy to lift at the wreck. So Sela takes it from reef to reef, to a place where
    -- Pim can wait with the boat. Then her lamp gets weak.
    {
      id = '6.3', name = 'Reef to Reef',
      desc = '} goes to the next empty line, { to the one before. So you jump over whole blocks.',
      skills = { '{', '}' }, goal_seconds = 34, goal_keys = 23,
      reps = {
        { lines = ROUTE, cursor = { 1, 0 }, solution = '}', goal = { cursor = { 4, 0 } }, par = 1, skill = '}',
          coach = '} goes to the next empty line: open water.' },
        { lines = WATCH, cursor = { 1, 0 }, solution = '}', goal = { cursor = { 4, 0 } }, par = 1, skill = '}',
          coach = '} goes to the next empty line, after the block.' },

        { lines = ROUTE, cursor = { 14, 0 }, solution = '{', goal = { cursor = { 9, 0 } }, par = 1, skill = '{',
          coach = '{ goes back to the empty line before.' },
        { lines = WATCH, cursor = { 14, 0 }, solution = '{', goal = { cursor = { 9, 0 } }, par = 1, skill = '{',
          coach = '{ goes back to the empty line before.' },

        { lines = ROUTE, cursor = { 5, 0 }, solution = '}}', goal = { cursor = { 15, 0 } }, par = 2, skill = '}',
          coach = 'Pass two reefs: } and } again.' },
        { lines = WATCH, cursor = { 5, 0 }, solution = '}}', goal = { cursor = { 15, 0 } }, par = 2, skill = '}',
          coach = 'Pass two blocks: } and } again.' },

        { lines = ROUTE, cursor = { 10, 0 }, solution = '}j', goal = { cursor = { 16, 0 } }, par = 2, skill = '}',
          coach = 'To the name of the next reef: } and one down.' },
        { lines = WATCH, cursor = { 10, 0 }, solution = '}j', goal = { cursor = { 16, 0 } }, par = 2, skill = '}',
          coach = 'To the name of the next block: } and one down.' },

        { lines = ROUTE, cursor = { 27, 0 }, solution = '3{', goal = { cursor = { 15, 0 } }, par = 2, skill = '{',
          coach = 'A number works here, too: three times back.' },
        { lines = WATCH, cursor = { 23, 0 }, solution = '3{', goal = { cursor = { 9, 0 } }, par = 2, skill = '{',
          coach = 'A number works here, too: three times back.' },

        { lines = with(ROUTE, 9, '', 'Ice Cream Reef', 'Closed in winter.', 'Closed in summer, too.'), cursor = { 9, 0 },
          solution = 'd}', par = 2, goal = { lines = ROUTE }, skill = '}',
          coach = 'From the empty line, d} cuts the block below.' },
        { lines = with(WATCH, 15, '', '[party]', 'music = "very loud"', 'guests = "all the fish"'), cursor = { 19, 0 },
          solution = 'd{', par = 2, goal = { lines = WATCH }, skill = '{',
          coach = 'From the empty line, d{ cuts the block above.' },

        { lines = with(ROUTE, 15, '', 'Pizza Reef', 'There is no pizza.', 'Pim made this up.'), cursor = { 10, 0 },
          solution = '}d}', par = 3, goal = { lines = ROUTE }, skill = '}',
          coach = 'Jump to the empty line first. Then cut with d}.' },
        { lines = with(WATCH, 9, '', '[disco]', 'light = "pink and green"', 'dance = "yes"'), cursor = { 17, 0 },
          solution = '{d{', par = 3, goal = { lines = WATCH }, skill = '{',
          coach = 'Jump to the empty line first. Then cut with d{.' },

        { lines = changed(RULES, { [7] = 'do not swim', [8] = 'count to ten', [9] = 'find the rope' }), cursor = { 7, 0 },
          solution = '>}', par = 2, goal = { lines = RULES }, skill = '}',
          coach = '> works with }: the rest of the block moves right.' },
        { lines = changed(RULES, { [11] = '\tIf a big fish comes:', [12] = '\t\tturn your lamp away', [13] = '\t\tstay near the reef', [14] = '\t\tdo not say "dinner"' }), cursor = { 15, 0 },
          solution = '<{', par = 2, goal = { lines = RULES }, skill = '{',
          coach = '< works with {: the block above moves left.' },

        { lines = SONG, cursor = { 5, 0 }, solution = 'y}Gp', par = 4, goal = { lines = with(SONG, 17, unpack(REFRAIN)) }, skill = '}',
          task = 'Lin sings "Ring, ring" at the end, too',
          coach = 'Copy the block below you. Paste it at the end.' },
        { lines = CALLS, cursor = { 14, 0 }, solution = 'y{Gp', par = 4, goal = { lines = with(CALLS, 17, unpack(PLEASE)) }, skill = '{',
          task = 'Pim says "Please go slowly" at the end, too',
          coach = 'Copy the block above you. Paste it at the end.' },

        { lines = with(LETTER, 1, 'Dear crab,', 'thank you for your help.', 'You can keep the shoes.', ''), cursor = { 7, 0 },
          solution = '{dgg', par = 4, goal = { lines = LETTER }, skill = '{',
          task = 'Only the letter to Pim stays on the board',
          coach = 'Go to the empty line. Cut from there to line 1.' },
        { lines = with(LETTER, 13, '', 'Dear eel,', 'I am sorry that I woke you up.', 'It is a nice bed.'), cursor = { 8, 0 },
          solution = '}}dG', par = 4, goal = { lines = LETTER }, skill = '}',
          task = 'Only the letter to Pim stays on the board',
          coach = 'Two blocks down. Cut from there to the end.' },
      },
    },
  },
}

-- The boss eats the lamps on the rope, then the lamps on the board of the boat. At the end it
-- writes its own lines into the texts, and Sela rings the bell.
-- Seven pairs for each phase. A phase takes at most seven exercises, so no pair comes up twice.
local BOSS_REPS = {
  -- phase 1: find the way along the rope in the dark
  {
    { lines = DARK, cursor = { 5, 0 }, solution = 'G', goal = { cursor = { 24, 0 } }, par = 1, skill = 'G',
      coach = 'Sela is on the sea floor. Go down to her with G.' },
    { lines = DARK, cursor = { 9, 0 }, solution = 'G', goal = { cursor = { 24, 0 } }, par = 1, skill = 'G',
      coach = 'Sela is on the sea floor. Go down to her with G.' },

    { lines = DARK, cursor = { 21, 0 }, solution = '<C-u>', goal = { cursor = { 17, 0 } }, par = 1, skill = '<C-u>',
      coach = 'Feel your way up to lamp 4 with <C-u>.' },
    { lines = DARK, cursor = { 17, 0 }, solution = '<C-u>', goal = { cursor = { 13, 0 } }, par = 1, skill = '<C-u>',
      coach = 'Feel your way up to lamp 3 with <C-u>.' },

    { lines = DARK, cursor = { 1, 0 }, solution = '<C-d><C-d>', goal = { cursor = { 9, 0 } }, par = 2, skill = '<C-d>',
      coach = 'Pim looks for lamp 2. Two times <C-d>.' },
    { lines = DARK, cursor = { 5, 0 }, solution = '<C-d><C-d>', goal = { cursor = { 13, 0 } }, par = 2, skill = '<C-d>',
      coach = 'Pim looks for lamp 3. Two times <C-d>.' },

    { lines = DARK, cursor = { 22, 0 }, solution = 'gg', goal = { cursor = { 1, 0 } }, par = 2, skill = 'gg',
      coach = 'It opens its mouth! Go to the boat with gg.' },
    { lines = DARK, cursor = { 18, 0 }, solution = 'gg', goal = { cursor = { 1, 0 } }, par = 2, skill = 'gg',
      coach = 'So many teeth! Go to the boat with gg.' },

    { lines = DARK, cursor = { 1, 0 }, solution = 'G<C-u>', goal = { cursor = { 20, 0 } }, par = 2, skill = '<C-u>',
      coach = 'To the bottom, then half a screen up.' },
    { lines = DARK, cursor = { 9, 0 }, solution = 'G<C-u>', goal = { cursor = { 20, 0 } }, par = 2, skill = '<C-u>',
      coach = 'To the bottom, then half a screen up.' },

    { lines = TRICKS, cursor = { 5, 0 }, solution = 'yyGp', par = 4, goal = { lines = with(TRICKS, 14, TRICKS[5]) }, skill = 'G',
      coach = 'Say it again at the end: yy, then G and p.' },
    { lines = TRICKS, cursor = { 13, 0 }, solution = 'yyggP', par = 5, goal = { lines = with(TRICKS, 1, TRICKS[13]) }, skill = 'gg',
      coach = 'This is the best trick. Copy it to the very top.' },

    { lines = with(TRICKS, 14, 'Glub. Turn on a lamp.', 'Glub. Turn on two lamps.', 'Glub. Come closer.', 'Glub glub.'), cursor = { 14, 0 },
      solution = 'dG', par = 2, goal = { lines = TRICKS }, skill = 'G',
      coach = 'The fish wrote this. Cut to the last line.' },
    { lines = with(TRICKS, 1, 'Glub. I am a nice lamp.', 'Glub. Come and see me.', 'Glub. Bring more lamps.', 'Glub glub.'), cursor = { 4, 0 },
      solution = 'dgg', par = 3, goal = { lines = TRICKS }, skill = 'gg',
      coach = 'The fish wrote this. Cut to the first line.' },
  },
  -- phase 2: one line for each lamp, so a number finds every lamp
  {
    { lines = LIGHTS, cursor = { 22, 0 }, solution = '6G', goal = { cursor = { 6, 0 } }, par = 2, skill = '5G',
      coach = 'Save the lamp at the soup pot with 6G.' },
    { lines = LIGHTS, cursor = { 24, 0 }, solution = '3G', goal = { cursor = { 3, 0 } }, par = 2, skill = '5G',
      coach = 'Save the lamp in the kitchen with 3G.' },

    { lines = LIGHTS, cursor = { 1, 0 }, solution = '14G', goal = { cursor = { 14, 0 } }, par = 3, skill = '5G',
      coach = 'The crab needs light. Number, then G.' },
    { lines = LIGHTS, cursor = { 1, 0 }, solution = '16G', goal = { cursor = { 16, 0 } }, par = 3, skill = '5G',
      coach = 'The reef needs light. Number, then G.' },

    { lines = LIGHTS, cursor = { 26, 0 }, solution = '12G', goal = { cursor = { 12, 0 } }, par = 3, skill = '5G',
      coach = 'It swims up! Follow it with a number and G.' },
    { lines = LIGHTS, cursor = { 26, 0 }, solution = '11G', goal = { cursor = { 11, 0 } }, par = 3, skill = '5G',
      coach = 'It swims up! Follow it with a number and G.' },

    { lines = with(LIGHTS, 15, 'mouth = "open"'), cursor = { 2, 0 }, solution = '15Gdd', par = 5, goal = { lines = LIGHTS }, skill = '5G',
      coach = 'That is no lamp! Go there and delete it.' },
    { lines = with(LIGHTS, 18, 'dinner = "soon"'), cursor = { 2, 0 }, solution = '18Gdd', par = 5, goal = { lines = LIGHTS }, skill = '5G',
      coach = 'That is no lamp! Go there and delete it.' },

    { lines = changed(LIGHTS, { [20] = 'piano = "eaten"' }), cursor = { 1, 0 }, solution = '20Gci"on<Esc>', par = 9, goal = { lines = LIGHTS }, skill = '5G',
      coach = 'It ate a lamp. Turn it on again.' },
    { lines = changed(LIGHTS, { [21] = 'green_ribbon = "eaten"' }), cursor = { 1, 0 }, solution = '21Gci"on<Esc>', par = 9, goal = { lines = LIGHTS }, skill = '5G',
      coach = 'It ate a lamp. Turn it on again.' },

    { lines = with(LIGHTS, 7, 'glub = "yum"', 'glub_glub = "yum yum"', 'burp = "sorry"'), cursor = { 9, 0 },
      solution = 'd7G', par = 3, goal = { lines = LIGHTS }, skill = '5G',
      coach = 'The fish wrote this. Cut up to line 7.' },
    { lines = with(LIGHTS, 5, 'teeth_1 = "sharp"', 'teeth_2 = "sharp"', 'teeth_3 = "very sharp"'), cursor = { 7, 0 },
      solution = 'd5G', par = 3, goal = { lines = LIGHTS }, skill = '5G',
      coach = 'The fish wrote this. Cut up to line 5.' },

    { lines = changed(LIGHTS, { [7] = 'gull = "eaten"', [19] = 'big_mast = "eaten"' }), cursor = { 7, 0 },
      solution = 'ci"on<Esc>19Gci"on<Esc>', par = 15, goal = { lines = LIGHTS }, skill = '5G',
      coach = 'It ate two. Turn both on again.' },
    { lines = with(with(LIGHTS, 8, 'tail = "fast"'), 22, 'stomach = "empty"'), cursor = { 1, 0 },
      solution = '22Gdd8Gdd', par = 9, goal = { lines = LIGHTS }, skill = '5G',
      coach = 'Two lines are no lamps. Start with the lower one.' },
  },
  -- phase 3: cut the fish out of every text and ring the bell. The coach is hidden here.
  {
    { lines = FISH, cursor = { 9, 0 }, solution = '}', goal = { cursor = { 13, 0 } }, par = 1, skill = '}',
      coach = 'Get away from its teeth with }.' },
    { lines = FISH, cursor = { 12, 0 }, solution = '{', goal = { cursor = { 8, 0 } }, par = 1, skill = '{',
      coach = 'Get away from its teeth with {.' },

    { lines = FISH, cursor = { 5, 0 }, solution = '3}', goal = { cursor = { 18, 0 } }, par = 2, skill = '}',
      coach = 'Jump over three blocks: a number, then }.' },
    { lines = FISH, cursor = { 21, 0 }, solution = '3{', goal = { cursor = { 8, 0 } }, par = 2, skill = '{',
      coach = 'Jump back over three blocks: a number, then {.' },

    { lines = with(FISH, 8, '', 'Its dinner', 'You.', 'Glub glub.'), cursor = { 8, 0 }, solution = 'd}', par = 2, goal = { lines = FISH }, skill = '}',
      task = 'The fish wrote "Its dinner". Cut that block',
      coach = 'You are on the empty line above it. Use d}.' },
    { lines = with(FISH, 13, '', 'Its friends', 'You, if you bring a lamp.', 'Glub glub.'), cursor = { 17, 0 }, solution = 'd{', par = 2, goal = { lines = FISH }, skill = '{',
      task = 'The fish wrote "Its friends". Cut that block',
      coach = 'You are on the empty line below it. Use d{.' },

    { lines = with(FISH, 18, '', 'Its wishes', 'More lamps.', 'A bigger mouth.'), cursor = { 14, 0 }, solution = '}d}', par = 3, goal = { lines = FISH }, skill = '}',
      task = 'The fish wrote "Its wishes". Cut that block',
      coach = 'Jump to the empty line. Then use d}.' },
    { lines = with(FISH, 4, '', 'Its good heart', 'It is a nice fish.', 'Turn on your lamp.'), cursor = { 11, 0 }, solution = '{d{', par = 3, goal = { lines = FISH }, skill = '{',
      task = 'The fish wrote "Its good heart". Cut that block',
      coach = 'Jump to the empty line. Then use d{.' },

    { lines = with(FISH, 1, 'The Lovely Lamp Fish', 'It is small and eats only grass.', 'Turn on your lamp and say hello.', ''), cursor = { 7, 0 },
      solution = '{dgg', par = 4, goal = { lines = FISH }, skill = '{',
      task = 'Cut the first block. It is a lie',
      coach = 'Back to the empty line. Then cut to line 1.' },
    { lines = with(FISH, 27, '', 'A better way out', 'My mouth.', 'Glub glub.'), cursor = { 5, 0 }, solution = 'G{dG', par = 4, goal = { lines = FISH }, skill = '{',
      task = 'Cut the last block. It is a trap',
      coach = 'Go to the end, back over the block, then cut.' },

    { lines = RING, cursor = { 2, 0 }, solution = 'y}Gp', par = 4, goal = { lines = with(RING, 13, unpack(AGAIN)) }, skill = '}',
      task = 'Ring again! Copy the first block to the end',
      coach = 'Copy the block below you. Paste it at the end.' },
    { lines = changed(RULES, { [12] = 'turn your lamp away', [13] = 'stay near the reef', [14] = 'do not say "dinner"' }), cursor = { 12, 0 },
      solution = '>}', par = 2, goal = { lines = RULES }, skill = '}',
      task = 'The fish pushed three lines. Push them back',
      coach = '> works with }: the rest of the block moves right.' },

    { lines = with(with(NOON, 12, '12:10 Glub! I will be back!'), 3, '', '11:51 Glub! Turn on a lamp!'), cursor = { 1, 0 },
      solution = '}d}Gdd', par = 6, goal = { lines = NOON }, skill = '}',
      task = 'No more "Glub!" Cut both lines',
      coach = '} and d} for the block. Then the last line.' },
    { lines = with(with(NOON, 12, '12:10 Glub! I will be back!'), 6, '', '11:55 Glub! Stay with me!'), cursor = { 9, 0 },
      solution = '{d{Gdd', par = 6, goal = { lines = NOON }, skill = '{',
      task = 'No more "Glub!" Cut both lines',
      coach = '{ and d{ for the block. Then the last line.' },
  },
}

-- Three swimmers that Sela meets on the way: a jellyfish with a bad temper, a fish full of air,
-- and a boot that thinks it is a fish.
chapter.enemies = {
  {
    name = 'Sour Jelly',
    idle = {
      [[    .-""-.    ]],
      [[   ( o  o )   ]],
      [[   '~~--~~'   ]],
      [[    ) )( (    ]],
    },
    hurt = {
      [[ *  .-""-.  * ]],
      [[   ( >  < )   ]],
      [[   '~~()~~'   ]],
      [[ *  ( )( )  * ]],
    },
    ko = {
      [[  +  K.O.  +  ]],
      [[    ) )( (    ]],
      [[   .~~--~~.   ]],
      [[   (_x__x_)   ]],
    },
  },
  {
    name = 'Puffed Puffer',
    idle = {
      [[   .\|/\|/.   ]],
      [[><( o    o )  ]],
      [[><(   <>   )  ]],
      [[   '/|\/|\'   ]],
    },
    hurt = {
      [[ * \\|/\|// * ]],
      [[><( >    < )  ]],
      [[><(   ()   )  ]],
      [[ * //|\/|\\ * ]],
    },
    ko = {
      [[  +  K.O.  +  ]],
      [[       . o O  ]],
      [[   _.,_,._,.  ]],
      [[><(_x_<>_x_)  ]],
    },
  },
  {
    name = 'Lost Boot',
    idle = {
      [[   |=====|    ]],
      [[   | o o |    ]],
      [[   |  -  '--. ]],
      [[   |_/\/\___) ]],
    },
    hurt = {
      [[ * |==/==|  * ]],
      [[   | > < |    ]],
      [[   |  O  '--. ]],
      [[ * |_\/\/___)*]],
    },
    ko = {
      [[  +  K.O.  +  ]],
      [[         .--. ]],
      [[ |=|-----'  | ]],
      [[ |=|_x_x_-__) ]],
    },
  },
}

chapter.boss = {
  id = 'boss6',
  name = 'Lantern Angler',
  hp = 200,
  phases = { 130, 65 },
  phase_skills = {
    { label = 'gg G <C-d> <C-u>', skills = { 'gg', 'G', '<C-d>', '<C-u>' }, desc = 'Weak: gg G <C-d> <C-u> (feel the rope)' },
    { label = '5G', skills = { '5G' }, desc = 'Weak: 5G (save the lamps)' },
    { label = '{ } and all', skills = { '{', '}', 'gg', 'G', '5G' }, desc = 'Weak: { } gg G 5G (ring the bell)' },
  },
  attack = 'LIGHTS OUT',
  art = {
    idle = {
      [[ (*)---._       ]],
      [[   .---' `--. /|]],
      [[  /VVVV  (o) X |]],
      [[  \AAAA_____/ \|]],
    },
    hurt = {
      [[*( )-*-._     * ]],
      [[   .---' `--. /|]],
      [[  /VVVV  (x) X |]],
      [[ *\ AAA_____/*\|]],
    },
    phase = {
      [[!(@)===._     !!]],
      [[   .-^-' `^-. /|]],
      [[  /VVVV  (@) X |]],
      [[ <  WWWW____/ \|]],
    },
  },
  reps = BOSS_REPS,
}

return chapter
