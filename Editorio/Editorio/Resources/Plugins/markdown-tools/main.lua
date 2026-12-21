-- The headings of a Markdown text, without what looks like one inside a code block.
local function headings(source)
  local result, fence = {}, nil
  for _, line in text.lines(source) do
    local mark = regex.find(line, "^ {0,3}(`{3,}|~{3,})(.*)$")
    if fence then
      local closes = mark and mark[1]:sub(1, 1) == fence:sub(1, 1) and #mark[1] >= #fence
      if closes and text.trim(mark[2]) == "" then
        fence = nil
      end
    elseif mark then
      fence = mark[1]
    else
      local found = regex.find(line, "^ {0,3}(#{1,6})[ \\t]+(.*?)(?:[ \\t]+#+)?[ \\t]*$")
      if found and found[2] ~= "" then
        table.insert(result, { level = #found[1], title = found[2] })
      end
    end
  end
  return result
end

-- The same anchors that GitHub and Editorio's preview use.
local function slug(title, used)
  local name = regex.replace(title, "!?\\[([^\\]]*)\\]\\([^)]*\\)", "$1")
  name = regex.replace(text.lower(name), "[^\\p{L}\\p{M}\\p{N} _-]", ""):gsub(" ", "-")
  local count = used[name] or 0
  used[name] = count + 1
  return count == 0 and name or name .. "-" .. count
end

editorio.command({
  title = "Insert Table of Contents",
  run = function(editor)
    local list = headings(editor:text())
    if #list == 0 then
      editorio.message("This document has no headings.")
      return
    end
    local top = 6
    for _, heading in list do
      top = math.min(top, heading.level)
    end
    local used, result = {}, {}
    for _, heading in list do
      local title = regex.replace(heading.title, "!?\\[([^\\]]*)\\]\\([^)]*\\)", "$1")
      local indent = string.rep("  ", heading.level - top)
      table.insert(result, indent .. "- [" .. title .. "](#" .. slug(heading.title, used) .. ")")
    end
    editor:insert(table.concat(result, "\n") .. "\n")
  end,
})

editorio.command({
  title = "Insert Table",
  run = function(editor)
    local size = editorio.ask("How many columns and rows?", "3 x 2")
    if not size then
      return
    end
    local found = regex.find(size, "(\\d+)\\D+(\\d+)")
    local columns = found and math.clamp(tonumber(found[1]), 1, 50)
    local rows = found and math.clamp(tonumber(found[2]), 1, 500)
    if not columns then
      editorio.message("Write two numbers, for example 3 x 2.")
      return
    end
    local names = {}
    for index = 1, columns do
      names[index] = "Column " .. index
    end
    local result = {
      "| " .. table.concat(names, " | ") .. " |",
      "|" .. string.rep(" --- |", columns),
    }
    for _ = 1, rows do
      table.insert(result, "|" .. string.rep("  |", columns))
    end
    editor:insert(table.concat(result, "\n") .. "\n")
  end,
})

-- Splits a table row at each bar that is not escaped.
local function cells(line)
  local row = regex.replace(text.trim(line), "^\\|", "")
  local result, cell, escaped = {}, "", false
  for index = 1, #row do
    local character = row:sub(index, index)
    if character == "|" and not escaped then
      table.insert(result, text.trim(cell))
      cell = ""
    else
      cell ..= character
    end
    escaped = character == "\\" and not escaped
  end
  if text.trim(cell) ~= "" then
    table.insert(result, text.trim(cell))
  end
  return result
end

local function is_rule(line)
  return regex.find(line, "^\\s*\\|?\\s*:?-+:?\\s*(\\|\\s*:?-+:?\\s*)*\\|?\\s*$") ~= nil
end

local function align(block)
  local rows, widths = {}, {}
  for index, line in block do
    rows[index] = cells(line)
    for column, cell in rows[index] do
      widths[column] = math.max(widths[column] or 3, index == 2 and 3 or text.width(cell))
    end
  end
  local result = {}
  for index, row in rows do
    local parts = {}
    for column, width in widths do
      local cell = row[column] or ""
      if index == 2 then
        local left, right = cell:sub(1, 1) == ":", #cell > 1 and cell:sub(-1) == ":"
        local dashes = string.rep("-", width - (left and 1 or 0) - (right and 1 or 0))
        parts[column] = (left and ":" or "") .. dashes .. (right and ":" or "")
      else
        parts[column] = cell .. string.rep(" ", width - text.width(cell))
      end
    end
    result[index] = "| " .. table.concat(parts, " | ") .. " |"
  end
  return result
end

editorio.command({
  title = "Line Up Table Columns",
  run = function(editor)
    local count = 0
    editor:change_lines(function(list)
      local result, index, fence = {}, 1, false
      while index <= #list do
        if regex.find(list[index], "^ {0,3}(```|~~~)") then
          fence = not fence
        end
        local rule = list[index + 1]
        if not fence and rule and rule:find("|", 1, true) and list[index]:find("|", 1, true) and is_rule(rule) then
          local block = {}
          while index <= #list and list[index]:find("|", 1, true) do
            table.insert(block, list[index])
            index += 1
          end
          table.move(align(block), 1, #block, #result + 1, result)
          count += 1
        else
          table.insert(result, list[index])
          index += 1
        end
      end
      return result
    end)
    editorio.message(count == 0 and "No table found." or count == 1 and "1 table lined up." or count .. " tables lined up.")
  end,
})

editorio.command({
  title = "Insert Date",
  run = function(editor)
    editor:insert(os.date("%Y-%m-%d"))
  end,
})
