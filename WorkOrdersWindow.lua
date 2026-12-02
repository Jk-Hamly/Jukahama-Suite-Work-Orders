local addonName, ns = ...
local Jukahama = Jukahama

local L = Jukahama.L
local Module = ns.module
local Protocol = ns.Protocol
local Style = Jukahama.Style

-- The work orders window: the core's book window (Book.lua), as the Warband Journal's, with four
-- pages chosen by its side tabs: posting work orders and finding services (a customer's), posting
-- services and fulfilling work orders (a crafter's); the posting pages are WorkOrdersPostPage.lua,
-- the browsing ones WorkOrdersFulfilPage.lua. Shared here: how a post is named and described.
local Window = {}
ns.Window = Window
ns.Pages = ns.Pages or {}

local book
-- The pages in the side tabs' order, top to bottom.
-- A customer's two (post orders, find services), then a crafter's two (post services, fulfil).
local PAGE_ORDER = { "post", "find", "services", "fulfil" }

-- Returns a post's name: its recipe's, or for a service of a whole profession, the profession
-- and how many recipes of it its crafter knows (knownCount, or the post's known recipes).
function ns.GetPostName(post, knownCount)
  if post.recipe ~= 0 then
    return (ns.GetRecipeLook(post.recipe)) or L["Recipe %d"]:format(post.recipe)
  end
  local profession = ns.PROFESSION_NAMES[post.profession] or ""
  local count = knownCount or post.known and #post.known
  if count and count > 0 then
    return L["%s (%d recipes)"]:format(profession, count)
  end
  return L["%s (any recipe)"]:format(profession)
end

-- Returns a post's icon: the item its recipe makes (or the recipe's own), else its profession's.
function ns.GetPostIcon(post)
  return post.recipe ~= 0 and select(2, ns.GetRecipeLook(post.recipe))
    or Jukahama.Style.WorkOrders.PROFESSION_ICONS[post.profession]
end

-- Returns a post's fee as shown: gold, silver and copper, with "+ materials" when their cost
-- comes on top.
function ns.GetFeeText(post)
  local _, _, isPlusCost = Protocol.ReadMaterials(post.materials)
  local fee = Style:FormatMoneyFull(post.fee)
  return isPlusCost and L["%s + materials"]:format(fee) or fee
end

-- Returns who brings a post's materials, in short.
function ns.GetMaterialsShortText(post)
  local isCustomer, isCrafter = Protocol.ReadMaterials(post.materials)
  return isCustomer and isCrafter and L["Either's materials"]
    or isCustomer and L["Customer's materials"] or L["Crafter's materials"]
end

-- Returns a post's second line: who brings the materials, and its fee.
function ns.GetFeeLine(post)
  return L["%s, %s"]:format(ns.GetMaterialsShortText(post), ns.GetFeeText(post))
end

-- Items whose names the game was asked to load (item ID -> true), until each arrives, and those
-- it could not load (never asked again, so a missing item cannot refresh the page every frame).
local loadingItems = {}
local failedItems = {}

-- An item asked for arrived: shows its name on the page on show (on the next frame, once for a
-- burst), and stops listening once none is awaited.
local function OnItemLoaded(_, _, itemID, success)
  if loadingItems[itemID] then
    loadingItems[itemID] = nil
    failedItems[itemID] = not success or nil
    if next(loadingItems) == nil then
      Jukahama.Events:Unregister(Window, "ITEM_DATA_LOAD_RESULT")
    end
    Window:QueueRefresh()
  end
end

-- Returns an item's name, or, while the game has not loaded it yet, a placeholder: the game is
-- asked for it, and the page on show is refreshed once it arrives.
function ns.GetItemName(itemID)
  local name = C_Item.GetItemNameByID(itemID)
  if name then
    return name
  end
  if failedItems[itemID] then
    return L["Item %s"]:format(itemID)
  end
  if not loadingItems[itemID] then
    if next(loadingItems) == nil then
      Jukahama.Events:Register(Window, "ITEM_DATA_LOAD_RESULT", OnItemLoaded)
    end
    loadingItems[itemID] = true
    C_Item.RequestLoadItemDataByID(itemID)
  end
  return L["(loading)"]
end

-- Returns where posts are shared.
function ns.GetSharingText()
  local settings = Module.db
  local onRealm = settings.shareOnRealm and ns.Comms:IsOnRealm()
  local inGuild = settings.shareInGuild and IsInGuild()
  return onRealm and inGuild and L["Shared on the realm and in the guild"]
    or onRealm and L["Shared on the realm"] or inGuild and L["Shared in the guild"]
    or L["Not shared"]
end

-- Builds the window on first open.
local function CreateBook()
  local icons = Jukahama.Style.WorkOrders.TAB_ICONS
  for _, key in ipairs(PAGE_ORDER) do
    ns.Pages[key].icon = icons[key]
  end
  book = Jukahama.Book:Create({
    name = "Jukahama_WorkOrdersFrame",
    title = L["Work Orders"],
    soundKind = "MENU",
    displayName = "Work Orders",
    layout = Module.db.layout,
    pages = ns.Pages,
    order = PAGE_ORDER,
  })
end

-- Refreshes the page on show on the next frame (posts came or changed), once however many changes
-- come in one frame.
local isRefreshQueued = false
local function RefreshShownPage()
  isRefreshQueued = false
  local key = book and book:GetShownPage()
  if key then
    ns.Pages[key]:Refresh()
  end
end

function Window:QueueRefresh()
  if isRefreshQueued or not (book and book:GetShownPage()) then
    return
  end
  isRefreshQueued = true
  C_Timer.After(0, RefreshShownPage)
end

-- Opens the window on a page ("post", "find", "services" or "fulfil"; the last one shown
-- without it).
function Module:OpenWindow(pageKey)
  local start = debugprofilestop()
  local isFirst = not book
  if isFirst then
    CreateBook()
  end
  book:Open(pageKey)
  Jukahama:Debug(("Work Orders: opened in %.1f ms%s"):format(debugprofilestop() - start,
    isFirst and " (built the window)" or ""))
end

-- Opens the window, or closes it when open.
function Module:ToggleWindow()
  if book and book.window:IsShown() then
    book.window:Hide()
  else
    self:OpenWindow()
  end
end

-- Moves the window to its saved place again (after a profile change).
function Module:ApplyLayout()
  if book then
    Jukahama.Movers:Apply(book.window)
  end
end

-- Puts the window back where it opens by default.
function Module:ResetLayout()
  if book then
    Jukahama.Movers:Reset(book.window, self.defaults.layout)
  else
    for key, value in pairs(self.defaults.layout) do
      self.db.layout[key] = value
    end
  end
end
