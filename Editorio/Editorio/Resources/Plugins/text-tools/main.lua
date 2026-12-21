-- Each command works on the selected lines, or on the whole document when nothing is selected.

local function lines(title, change)
  editorio.command({
    title = title,
    run = function(editor)
      editor:change_lines(change)
    end,
  })
end

lines("Sort Lines", text.sort)

lines("Sort Lines in Reverse", function(list)
  return text.sort(list, true)
end)

lines("Reverse Lines", function(list)
  local result = table.create(#list)
  for index = #list, 1, -1 do
    table.insert(result, list[index])
  end
  return result
end)

lines("Shuffle Lines", function(list)
  for index = #list, 2, -1 do
    local other = math.random(index)
    list[index], list[other] = list[other], list[index]
  end
  return list
end)

lines("Remove Duplicate Lines", function(list)
  local seen, result = {}, {}
  for _, line in list do
    if not seen[line] then
      seen[line] = true
      table.insert(result, line)
    end
  end
  editorio.message((#list - #result) .. " removed.")
  return result
end)

lines("Remove Empty Lines", function(list)
  local result = {}
  for _, line in list do
    if text.trim(line) ~= "" then
      table.insert(result, line)
    end
  end
  return result
end)

lines("Trim Trailing Spaces", function(list)
  for index, line in list do
    list[index] = text.trim_end(line)
  end
  return list
end)

lines("Number Lines", function(list)
  for index, line in list do
    list[index] = index .. ". " .. line
  end
  return list
end)

lines("Join Lines", function(list)
  local result = {}
  for _, line in list do
    line = text.trim(line)
    if line ~= "" then
      table.insert(result, line)
    end
  end
  return { table.concat(result, " ") }
end)

-- These work on the selected text itself.

local function selection(title, change)
  editorio.command({
    title = title,
    run = function(editor)
      if editor:selection().text == "" then
        editorio.message("Select some text first.")
        return
      end
      editor:replace_selections(change)
    end,
  })
end

-- "someText here" gives { "some", "Text", "here" }.
local function words(value)
  value = regex.replace(value, "(\\p{Ll}|\\d)(\\p{Lu})", "$1 $2")
  local result = {}
  for _, word in regex.all(value, "[\\p{L}\\p{M}\\p{N}]+") do
    table.insert(result, text.lower(word.text))
  end
  return result
end

selection("Change to Upper Case", function(value) return text.upper(value) end)
selection("Change to Lower Case", function(value) return text.lower(value) end)
selection("Change to Title Case", function(value) return text.title(value) end)

selection("Change to camelCase", function(value)
  local list = words(value)
  for index = 2, #list do
    list[index] = text.title(list[index])
  end
  return table.concat(list)
end)

selection("Change to snake_case", function(value) return table.concat(words(value), "_") end)
selection("Change to kebab-case", function(value) return table.concat(words(value), "-") end)
