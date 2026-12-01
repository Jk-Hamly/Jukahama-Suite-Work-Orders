local addonName, ns = ...
local Jukahama = Jukahama

-- Works out which recipes the playing character knows, profession by profession, so their
-- services carry every recipe they know, with nothing for the player to do: at login and whenever
-- their professions change, each recipe of each profession they have is asked of the game (a
-- learned recipe is a spell they know); a recipe learned is added as it is learned. Should the
-- game not answer that way for a profession (nothing known of one the player has, while every
-- profession starts with recipes), what its window shows is read instead, as it opens. Each check
-- runs over a few frames, and what it finds is kept in the character's account-wide record.
local Known = {}
ns.Known = Known

-- Recipes checked per frame; how long after login, and after the professions change, the check
-- waits (so the game has the character's spells, and a burst of changes checks once).
local RECIPES_PER_FRAME = 100
local LOGIN_DELAY = 5
local CHANGE_DELAY = 1

-- The professions the last check found (skill line -> true), to tell when they change.
local checkedProfessions = {}
-- True while a check waits to start or runs, and when the profession window's next list update
-- should be read.
local isCheckQueued, isChecking, wantsWindowRead = false, false, false

-- True when two sets of professions hold the same ones.
local function IsSameSet(a, b)
  for key in pairs(a) do
    if not b[key] then
      return false
    end
  end
  for key in pairs(b) do
    if not a[key] then
      return false
    end
  end
  return true
end

-- Asks the game about every recipe of each of the player's professions, a few each frame, then
-- records what each knows; one where nothing reads as known is left to its window.
local function CheckAll()
  isCheckQueued = false
  if isChecking then
    return
  end
  isChecking = true
  local learned = ns.GetPlayerProfessions()
  checkedProfessions = learned
  local professions = {}
  for profession in pairs(learned) do
    professions[#professions + 1] = profession
  end
  local professionIndex, rowIndex, found = 1, 1, {}
  local function Step()
    local profession = professions[professionIndex]
    if not profession then
      isChecking = false
      return
    end
    local rows = ns.RECIPES[profession] or {}
    for i = rowIndex, math.min(rowIndex + RECIPES_PER_FRAME - 1, #rows) do
      -- UNVERIFIED: that WoW Forever reports a learned recipe as a spell the player knows.
      if C_SpellBook.IsSpellKnown(rows[i][1]) then
        found[rows[i][1]] = true
      end
    end
    rowIndex = rowIndex + RECIPES_PER_FRAME
    if rowIndex > #rows then
      if next(found) then
        ns.Board:SetKnown(profession, found)
      else
        Jukahama:Debug(("Work Orders: no %s recipe read as known; its window will be read")
          :format(ns.PROFESSION_NAMES[profession] or tostring(profession)))
      end
      professionIndex, rowIndex, found = professionIndex + 1, 1, {}
    end
    C_Timer.After(0, Step)
  end
  Step()
end

-- Queues a check after delay seconds, once however many ask for one.
local function QueueCheck(delay)
  if not isCheckQueued then
    isCheckQueued = true
    C_Timer.After(delay, CheckAll)
  end
end

-- Checks once the world has loaded at login.
local function OnEnteringWorld(owner)
  Jukahama.Events:Unregister(owner, "PLAYER_ENTERING_WORLD")
  QueueCheck(LOGIN_DELAY)
end

-- The character's skills changed (often only a skill's rank): checks again only when the
-- professions themselves changed.
local function OnSkillLinesChanged()
  if not IsSameSet(checkedProfessions, ns.GetPlayerProfessions()) then
    QueueCheck(CHANGE_DELAY)
  end
end

-- A recipe was learned: adds it at once to its profession's known recipes.
local function OnRecipeLearned(_, _, recipe)
  local row = recipe and ns.GetRecipeRow(recipe)
  if row then
    for profession in pairs(ns.PROFESSIONS) do
      if ns.IsRecipe(profession, recipe) then
        ns.Board:AddKnown(profession, recipe)
      end
    end
  end
end

-- Returns the profession whose window is open, as the recipe data names it, or nil for none or
-- another player's or a guild's.
local function GetOpenProfession()
  if not C_TradeSkillUI.IsTradeSkillReady() or C_TradeSkillUI.IsTradeSkillLinked()
      or C_TradeSkillUI.IsTradeSkillGuild() or C_TradeSkillUI.IsTradeSkillGuildMember() then
    return nil
  end
  local info = C_TradeSkillUI.GetBaseProfessionInfo()
  -- UNVERIFIED: that Forever's professionID (or its parent's) is the profession's skill line
  -- (333 for Enchanting), as the recipe data keys them.
  local profession = info and info.professionID
  if profession and ns.PROFESSIONS[profession] then
    return profession
  end
  profession = info and info.parentProfessionID
  return profession and ns.PROFESSIONS[profession] and profession or nil
end

-- Reads the open profession window's recipes a few at a time, then records the learned ones:
-- the way back when the game does not answer the check above.
local function ReadWindow()
  local profession = GetOpenProfession()
  if not profession then
    return
  end
  local rows, learned, index = ns.RECIPES[profession], {}, 1
  local function Step()
    -- The window closed, or another profession opened: the next opening reads again.
    if GetOpenProfession() ~= profession then
      return
    end
    for i = index, math.min(index + RECIPES_PER_FRAME - 1, #rows) do
      local info = C_TradeSkillUI.GetRecipeInfo(rows[i][1])
      if info and info.learned then
        learned[rows[i][1]] = true
      end
    end
    index = index + RECIPES_PER_FRAME
    if index <= #rows then
      C_Timer.After(0, Step)
    elseif next(learned) then
      ns.Board:SetKnown(profession, learned)
    end
  end
  Step()
end

-- The profession window opened: reads it on its next list update, once per opening.
local function OnWindowShow()
  wantsWindowRead = true
end

local function OnListUpdate()
  if wantsWindowRead then
    wantsWindowRead = false
    C_Timer.After(0, ReadWindow)
  end
end

-- Starts following the character's professions and recipes.
function Known:Enable()
  Jukahama.Events:Register(Known, "PLAYER_ENTERING_WORLD", OnEnteringWorld)
  Jukahama.Events:Register(Known, "SKILL_LINES_CHANGED", OnSkillLinesChanged)
  Jukahama.Events:Register(Known, "NEW_RECIPE_LEARNED", OnRecipeLearned)
  Jukahama.Events:Register(Known, "TRADE_SKILL_SHOW", OnWindowShow)
  Jukahama.Events:Register(Known, "TRADE_SKILL_LIST_UPDATE", OnListUpdate)
end
