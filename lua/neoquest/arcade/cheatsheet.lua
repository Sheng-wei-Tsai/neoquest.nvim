-- Prints every command the Arcade chapters teach, as plain text of 80 columns or less.
-- Run by `neoquest cheatsheet`: nvim -u NONE -i NONE -n -l lua/neoquest/arcade/cheatsheet.lua
-- It is in lua/ because the installer copies only the launcher from scripts/.
local fn = vim.fn
local root = fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h:h:h')
package.path = root .. '/lua/?.lua;' .. root .. '/lua/?/init.lua;' .. package.path

local WIDTH = 80
local INDENT = 7  -- under the lesson name
local KEYS = 14   -- the column for commands; longer lists get their own lines

local function wrap(words, sep, width)
  local rows = { '' }
  for _, word in ipairs(words) do
    local longer = rows[#rows] == '' and word or rows[#rows] .. sep .. word
    if rows[#rows] ~= '' and fn.strdisplaywidth(longer) > width then
      rows[#rows + 1] = word
    else
      rows[#rows] = longer
    end
  end
  return rows
end

local out = { 'NeoQuest cheat sheet' }
local pad = string.rep(' ', INDENT)
for _, chapter in ipairs(require('neoquest.arcade.chapters').list) do
  vim.list_extend(out, { '', string.format('Chapter %d: %s', chapter.id, chapter.name) })
  for _, ls in ipairs(chapter.lessons) do
    vim.list_extend(out, { '', string.format('  %s  %s', ls.id, ls.name) })
    local keys = wrap(ls.skills, '  ', WIDTH - INDENT)
    local desc = wrap(vim.split(ls.desc, '%s+', { trimempty = true }), ' ', WIDTH - INDENT - KEYS)
    if #keys == 1 and fn.strdisplaywidth(keys[1]) <= KEYS - 2 then
      desc[1] = keys[1] .. string.rep(' ', KEYS - fn.strdisplaywidth(keys[1])) .. desc[1]
    else
      for _, row in ipairs(keys) do out[#out + 1] = pad .. row end
      desc[1] = string.rep(' ', KEYS) .. desc[1]
    end
    out[#out + 1] = pad .. desc[1]
    for i = 2, #desc do out[#out + 1] = pad .. string.rep(' ', KEYS) .. desc[i] end
  end
end
-- A full disk must not look like success.
if not (io.stdout:write(table.concat(out, '\n') .. '\n') and io.stdout:flush()) then os.exit(1) end
