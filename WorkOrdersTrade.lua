local addonName, ns = ...
local Jukahama = Jukahama

-- Closes the player's work orders as fulfilled: while one is agreed with a crafter, follows the
-- game's trade window and, once a trade with that crafter is done in which the crafted item came
-- to the player (an enchant: was put on the player's item, in the slot that is not traded), the
-- work order is removed as fulfilled. Only reads the trade; never puts anything in it or accepts
-- it. The events are followed only while a work order is agreed.
local Trade = {}
ns.Trade = Trade

-- The trade window's traded slots, and the slot whose item is not traded (enchanted there).
local TRADED_SLOTS = 6
local ENCHANT_SLOT = 7
-- Seconds after the trade window closes before the bags are counted (the item lands a moment
-- after).
local SETTLE_SECONDS = 2

local isFollowing = false
-- The open trade, once its partner is found to be the crafter of an agreed work order: { id,
-- itemID and count (of the item in the bags then) for a made item, or isEnchant; isSeen, set once
-- the item (or the enchant) shows in the trade and never cleared while it lasts }. Made afresh
-- for each trade, so the order the game's events come in as a trade ends cannot lose it.
local trade
-- An enchant trade just closed, waiting a moment for the game's word that it completed.
local closedEnchant

-- Returns a name with its spaces and hyphens taken out, in lower case (a WoW Forever name has
-- two words, sent as "Name-Word" and shown as "Name Word").
local function Squash(name)
  return (name:gsub("[%s%-]", "")):lower()
end

-- True when a work order's taker (as the game reported them in a message) is the trade's partner
-- (name and realm as UnitName gives them; no realm for one of the player's).
-- UNVERIFIED: the form UnitName("NPC") gives a WoW Forever two-word name in a trade.
local function IsPartner(taker, name, realm)
  local squashedTaker, squashedName = Squash(taker), Squash(name)
  return squashedTaker == squashedName
    or squashedTaker == squashedName .. Squash(realm or GetNormalizedRealmName() or "")
end

-- Finds the agreed work order of the trade's partner, once per trade: what to look for in the
-- trade, and how many of the made item the bags hold before it.
local function FindPartnerOrder()
  local name, realm = UnitName("NPC")
  if not name then
    return
  end
  for _, post in ipairs(ns.Board:GetAgreedPosts()) do
    local row = IsPartner(post.taker, name, realm) and ns.GetRecipeRow(post.recipe)
    if row then
      local itemID = row[3]
      trade = itemID == 0 and { id = post.id, isEnchant = true }
        or { id = post.id, itemID = itemID, count = C_Item.GetItemCount(itemID) }
      return
    end
  end
end

-- Notes when the made item shows among the partner's slots, or an enchant on the player's item
-- kept in their untraded slot.
local function LookForItem()
  if trade.isEnchant then
    trade.isSeen = trade.isSeen or select(5, GetTradePlayerItemInfo(ENCHANT_SLOT)) ~= nil
    return
  end
  for slot = 1, TRADED_SLOTS do
    if select(7, GetTradeTargetItemInfo(slot)) == trade.itemID then
      trade.isSeen = true
      return
    end
  end
end

-- Closes a work order as fulfilled.
local function Fulfil(id)
  Jukahama:Debug(("Work Orders: work order %d fulfilled in a trade"):format(id))
  ns.Board:RemoveOwnPost(id)
end

-- A trade opened: a new one, looked at afresh.
local function OnTradeShow()
  trade = nil
  FindPartnerOrder()
  if trade then
    LookForItem()
  end
end

-- What the trade holds changed (or an accept): looks for the partner's work order (agreed while
-- the trade was open) and its item.
local function OnTradeChanged()
  if not trade then
    FindPartnerOrder()
  end
  if trade then
    LookForItem()
  end
end

-- The trade window closed: a made item counts as come once more of it is in the bags (a
-- cancelled trade brings none); an enchant waits a moment for the game's word that the trade is
-- complete, which may come after the close.
local function OnTradeClosed()
  local done = trade
  trade = nil
  if not done or not done.isSeen then
    return
  end
  if done.isEnchant then
    closedEnchant = done
    C_Timer.After(SETTLE_SECONDS, function()
      if closedEnchant == done then
        closedEnchant = nil
      end
    end)
    return
  end
  C_Timer.After(SETTLE_SECONDS, function()
    if C_Item.GetItemCount(done.itemID) > done.count then
      Fulfil(done.id)
    end
  end)
end

-- The game says a trade is complete: an enchant seen in it is done. A made item waits for the
-- bags (OnTradeClosed).
-- UNVERIFIED: that WoW Forever sends ERR_TRADE_COMPLETE as an info message as a trade completes.
local function OnInfoMessage(_, _, _, message)
  if not ERR_TRADE_COMPLETE or message ~= ERR_TRADE_COMPLETE then
    return
  end
  local done = closedEnchant or trade
  if done and done.isEnchant and done.isSeen then
    closedEnchant = nil
    if trade == done then
      trade = nil
    end
    Fulfil(done.id)
  end
end

local EVENTS = { "TRADE_PLAYER_ITEM_CHANGED", "TRADE_TARGET_ITEM_CHANGED", "TRADE_ACCEPT_UPDATE" }

-- Starts once the world has loaded (the character's record needs their realm): follows trades when
-- a work order was left agreed last session.
function Trade:Enable()
  Jukahama.Events:Register(Trade, "PLAYER_ENTERING_WORLD", function()
    Jukahama.Events:Unregister(Trade, "PLAYER_ENTERING_WORLD")
    Trade:Update()
  end)
end

-- Follows trades while a work order is agreed, and stops when none is.
function Trade:Update()
  local isNeeded = #ns.Board:GetAgreedPosts() > 0
  if isNeeded == isFollowing then
    return
  end
  isFollowing = isNeeded
  local Events = Jukahama.Events
  for _, event in ipairs(EVENTS) do
    if isNeeded then
      Events:Register(Trade, event, OnTradeChanged)
    else
      Events:Unregister(Trade, event)
    end
  end
  if isNeeded then
    Events:Register(Trade, "TRADE_SHOW", OnTradeShow)
    Events:Register(Trade, "TRADE_CLOSED", OnTradeClosed)
    Events:Register(Trade, "UI_INFO_MESSAGE", OnInfoMessage)
  else
    Events:Unregister(Trade, "TRADE_SHOW")
    Events:Unregister(Trade, "TRADE_CLOSED")
    Events:Unregister(Trade, "UI_INFO_MESSAGE")
    trade, closedEnchant = nil, nil
  end
end
