local function show(editor)
  local goal = editorio.storage.get("goal", 0)
  if goal == 0 then
    editorio.status(nil)
    return
  end
  local count = text.words(editor:text())
  editorio.status(count >= goal and "Goal reached: " .. count .. " words" or count .. " of " .. goal .. " words")
end

editorio.command({
  title = "Set Writing Goal…",
  run = function(editor)
    local answer = editorio.ask("How many words do you want to write? 0 removes the goal.", editorio.storage.get("goal", 500))
    if not answer then
      return
    end
    local goal = tonumber(text.trim(answer))
    if not goal or not (goal >= 0 and goal <= 10000000) then
      editorio.message("Write a number, for example 500.")
      return
    end
    editorio.storage.set("goal", math.floor(goal))
    show(editor)
  end,
})

editorio.on("open", show)
editorio.on("change", show)
