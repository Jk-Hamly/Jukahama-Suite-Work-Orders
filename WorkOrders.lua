local addonName, ns = ...
local Jukahama = Jukahama

local L = Jukahama.L

-- Work orders between players: a customer posts an order for a recipe (who brings the
-- materials, the fee offered), a crafter posts a service (a recipe or a whole profession, and the
-- fee asked). A crafter offers to craft a work order (for its commission or their own price), and
-- the customer accepts or declines; once a trade with the crafter agreed with brings the crafted
-- item, the work order closes as fulfilled (WorkOrdersTrade.lua). Posts travel between players'
-- addons on a hidden channel of the realm and the guild (WorkOrdersComms.lua), and show only while
-- their poster is online. The window is the core's book (WorkOrdersWindow.lua), with pages for
-- posting and for browsing. No addon can hold gold or materials: they change hands in the game's
-- trade window, on the two players' word, and nothing here fills a trade, whispers or invites for
-- them.
local defaults = {
  enabled = true,
  -- Where posts are shared: the realm's hidden work orders channel, and the guild.
  shareOnRealm = true,
  shareInGuild = true,
  -- Where the window was dragged to; until then it opens in the middle of the screen.
  layout = { isPlaced = false, point = "CENTER", relativePoint = "CENTER", x = 0, y = 0 },
}

local Module = Jukahama:RegisterModule("WorkOrders", {
  defaults = defaults,
  -- Each character's own posts ("Name-Realm" -> { revision, nextID, posts }), kept between
  -- sessions and announced while that character plays.
  global = { characters = {} },
})
ns.module = Module

-- The professions a work order can be for, by skill line, with their names.
ns.PROFESSION_NAMES = {
  [129] = L["First Aid"], [164] = L["Blacksmithing"], [165] = L["Leatherworking"],
  [171] = L["Alchemy"], [182] = L["Herbalism"], [185] = L["Cooking"], [186] = L["Mining"],
  [197] = L["Tailoring"], [202] = L["Engineering"], [333] = L["Enchanting"],
  [356] = L["Fishing"], [393] = L["Skinning"], [755] = L["Jewelcrafting"],
  [773] = L["Inscription"],
}
-- The gathering professions (Herbalism, Mining, Skinning) and Fishing: no services are offered
-- for them.
ns.NO_SERVICE_PROFESSIONS = { [182] = true, [186] = true, [393] = true, [356] = true }
-- The professions the recipe data has, and recipe spell ID -> its row ({ spell, lowest skill,
-- item made, reagents }) and its profession; made on first use.
ns.PROFESSIONS = {}
local recipeRows, recipeProfessions

-- Indexes the recipe data the first time a recipe is looked up.
local function IndexRecipes()
  recipeRows, recipeProfessions = {}, {}
  for profession, rows in pairs(ns.RECIPES or {}) do
    for _, row in ipairs(rows) do
      recipeRows[row[1]] = row
      recipeProfessions[row[1]] = profession
    end
  end
end

-- True when a recipe (its spell ID) is one of a profession's.
function ns.IsRecipe(profession, recipe)
  if not recipeRows then
    IndexRecipes()
  end
  return recipeProfessions[recipe] == profession
end

-- Returns a recipe's data row, or nil.
function ns.GetRecipeRow(recipe)
  if not recipeRows then
    IndexRecipes()
  end
  return recipeRows[recipe]
end

-- Returns a recipe's name (the game's, in the player's language) and icon (the item it makes, or
-- the spell's own for an enchant); the name is nil until the game has the spell.
function ns.GetRecipeLook(recipe)
  local row = ns.GetRecipeRow(recipe)
  local icon = row and row[3] ~= 0 and C_Item.GetItemIconByID(row[3])
  return C_Spell.GetSpellName(recipe), icon or C_Spell.GetSpellTexture(recipe)
end

-- Returns the professions the playing character has learned that work orders know (skill line ->
-- true), read as Forever's profession book reads them: GetProfessions' primary and secondary
-- professions, each one's skill line GetProfessionInfo's seventh value.
function ns.GetPlayerProfessions()
  local professions = {}
  for _, index in pairs({ GetProfessions() }) do
    local skillLine = select(7, GetProfessionInfo(index))
    if skillLine and ns.PROFESSIONS[skillLine] then
      professions[skillLine] = true
    end
  end
  return professions
end

-- Returns the player's "Name-Realm", as the game reports senders.
function ns.GetPlayerKey()
  local name, realm = UnitFullName("player")
  return name .. "-" .. (realm or GetNormalizedRealmName())
end

-- Returns the playing character's own posts' record, made the first time.
function ns.GetOwnRecord()
  local characters = Module.global.characters
  local key = ns.GetPlayerKey()
  local record = characters[key]
  if not record then
    record = { revision = 0, nextID = 1, posts = {} }
    characters[key] = record
  end
  return record
end

-- Opens or closes the window ("/juka orders"), runs the transport check ("/juka orders test"),
-- or, for testing alone, lets the player offer on their own work orders this session and answer
-- the offer themselves ("/juka orders self", again to stop).
local function OnCommand(rest)
  if rest == "test" then
    ns.Comms:RunSelfTest()
  elseif rest == "self" then
    ns.allowSelfOffers = not ns.allowSelfOffers
    Jukahama:Print(ns.allowSelfOffers
      and L["Work orders: you can offer on your own work orders (for testing) until you log out."]
      or L["Work orders: offers on your own work orders are off."])
    ns.Window:QueueRefresh()
  else
    Module:ToggleWindow()
  end
end

function Module:OnInitialize()
  -- Always on (CLAUDE.md section 7): there is no switch, so this undoes one set before.
  self.db.enabled = true
  for profession in pairs(ns.RECIPES or {}) do
    ns.PROFESSIONS[profession] = true
  end
  self:RegisterOptionsPage()
end

function Module:OnEnable()
  Jukahama:RegisterCommand("orders", L["Open the work orders; 'test' checks that work orders "
    .. "reach other players; 'self' lets you offer on your own work orders, for testing."],
    OnCommand)
  ns.Comms:Enable()
  ns.Known:Enable()
  ns.Trade:Enable()
end

-- Re-applies the window's settings and where posts are shared after a profile change.
function Module:OnProfileChanged()
  self.db.enabled = true
  self:ApplyLayout()
  ns.Comms:ApplySettings()
end
