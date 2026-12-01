local addonName, ns = ...
local Jukahama = Jukahama

local L = Jukahama.L
local Module = ns.module
local Protocol = ns.Protocol

-- The work orders window: the core's book window (Book.lua), as the Warband Journal's, with two
-- pages chosen by its side tabs: posting work orders (WorkOrdersPostPage.lua) and fulfilling
-- them (WorkOrdersFulfilPage.lua). Shared here: how a post is named and described.
local Window = {}
ns.Window = Window
ns.Pages = ns.Pages or {}

local book
-- The pages in the side tabs' order, top to bottom.
local PAGE_ORDER = { "post", "fulfil" }

-- Returns a post's name: its recipe's, or for a service of a whole profession, the profession.
function ns.GetPostName(post)
  if post.recipe ~= 0 then
    return (ns.GetRecipeLook(post.recipe)) or L["Recipe %d"]:format(post.recipe)
  end
  return L["%s (any recipe)"]:format(ns.PROFESSION_NAMES[post.profession] or "")
end

-- Returns a post's icon: the item its recipe makes (or the recipe's own), else its profession's.
function ns.GetPostIcon(post)
  return post.recipe ~= 0 and select(2, ns.GetRecipeLook(post.recipe))
    or Jukahama.Style.WorkOrders.PROFESSION_ICONS[post.profession]
end

-- Returns what a post is: "Order: Enchanting".
function ns.GetPostKindText(post)
  return L["%s: %s"]:format(post.kind == Protocol.ORDER and L["Order"] or L["Service"],
    ns.PROFESSION_NAMES[post.profession] or "")
end

-- Returns who brings a post's materials, as shown.
function ns.GetMaterialsText(post)
  return post.materials == Protocol.CUSTOMER_MATERIALS and L["The customer brings the materials"]
    or L["The crafter brings the materials"]
end

-- Returns how many have claimed one of the player's posts.
function ns.CountClaims(post)
  local count = 0
  for _ in pairs(ns.Board:GetClaims(post.id) or {}) do
    count = count + 1
  end
  return count
end

-- Returns a post's status for the player: who it went to, the claims on their own, or their claim
-- on another's.
function ns.GetStatusText(sender, post, isOwn)
  if post.taker then
    return L["Taken by %s"]:format(Ambiguate(post.taker, "none"))
  end
  if isOwn then
    local count = ns.CountClaims(post)
    return count > 0 and L["%d want it"]:format(count) or L["Open"]
  end
  local claim = ns.Board:GetOwnClaim(sender, post.id)
  return claim == "waiting" and L["Asked"] or claim == "accepted" and L["Accepted"]
    or claim == "declined" and L["Declined"] or L["Open"]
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

-- Opens the window on a page ("post" or "fulfil"; the last one shown without it).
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
