local addonName, ns = ...
local Jukahama = Jukahama

local L = Jukahama.L
local Protocol = ns.Protocol
local Style = Jukahama.Style
local Spellbook = Style.Spellbook

-- The book's fulfilling page: on the left, the posts of the players online (orders to take,
-- services to ask for), searched and filtered; on the right, the chosen post in full (its
-- materials, note and status), with buttons to take it or ask for it, and to whisper its poster.
local FulfilPage = { title = L["Fulfil work orders"] }
ns.Pages = ns.Pages or {}
ns.Pages.fulfil = FulfilPage

-- The most materials a recipe takes (the game's reagent slots).
local MAX_REAGENTS = 8

local search, filterDropdown, postList, emptyText
local detail = {}
-- The chosen post, by its poster and ID.
local chosenSender, chosenID
-- What the filter shows (this session).
local filters = { orders = true, services = true, profession = nil }

-- True when the filter and search let a post through.
local function IsShown(post, name, text)
  if post.kind == Protocol.ORDER and not filters.orders
      or post.kind == Protocol.SERVICE and not filters.services then
    return false
  end
  if filters.profession and post.profession ~= filters.profession then
    return false
  end
  return text == "" or name:lower():find(text, 1, true) ~= nil
end

-- Returns the chosen post while its poster is still on the board, else nil.
local function GetChosenPost()
  return chosenSender and ns.Board:GetPost(chosenSender, chosenID)
end

-- Shows the chosen post on the right page, or a line asking to choose one.
local function ShowDetail()
  local post = GetChosenPost()
  detail.frame:SetShown(post ~= nil)
  emptyText:SetShown(post == nil)
  if not post then
    return
  end
  local name = ns.GetPostName(post)
  detail.title:SetText(name)
  detail.icon:SetTexture(ns.GetPostIcon(post))
  detail.kind:SetText(ns.GetPostKindText(post))
  detail.from:SetText(L["From: %s"]:format(Ambiguate(chosenSender, "none")))
  detail.fee:SetText(L["Fee: %s"]:format(Style:FormatMoney(post.fee)))
  detail.materials:SetText(ns.GetMaterialsText(post))
  local row = post.recipe ~= 0 and ns.GetRecipeRow(post.recipe)
  local index = 0
  for itemID, count in (row and row[4] or ""):gmatch("(%d+):(%d+)") do
    index = index + 1
    local line = detail.reagents[index]
    if line then
      local itemName = C_Item.GetItemNameByID(tonumber(itemID)) or L["Item %s"]:format(itemID)
      line:SetText(L["%s x%s"]:format(itemName, count))
      line:Show()
    end
  end
  for i = index + 1, MAX_REAGENTS do
    detail.reagents[i]:Hide()
  end
  detail.note:SetText(post.note)
  detail.status:SetText(ns.GetStatusText(chosenSender, post, false))
  local claim = ns.Board:GetOwnClaim(chosenSender, post.id)
  detail.action:SetText(post.kind == Protocol.ORDER and L["Take order"] or L["Ask for it"])
  detail.action:SetEnabled(not post.taker and claim ~= "waiting" and claim ~= "accepted")
end

-- Marks the chosen post's row.
local function UpdateHighlight(row)
  Style:SetRowSelected(row, row.entry ~= nil and row.entry.sender == chosenSender
    and row.entry.post.id == chosenID)
end

-- Chooses a clicked post.
local function OnPostClick(row)
  chosenSender, chosenID = row.entry.sender, row.entry.post.id
  postList:ForEachFrame(UpdateHighlight)
  ShowDetail()
end

-- Fills a pooled row: a spellbook entry with the post's kind, fee and poster; one taken is faded.
local function InitializePostRow(row, entry)
  if not row.isSetUp then
    row.isSetUp = true
    row:RegisterForClicks("LeftButtonUp")
    row:SetScript("OnClick", OnPostClick)
    Style:SetUpRowHighlight(row)
  end
  row.entry = entry
  local post = entry.post
  Style:SetSpellbookEntry(row, ns.GetPostIcon(post), entry.name,
    L["%s, %s, %s"]:format(ns.GetPostKindText(post), Style:FormatMoney(post.fee),
      Ambiguate(entry.sender, "none")), post.taker == nil)
  UpdateHighlight(row)
end

-- Lists the posts the filter and search let through, each an entry of its own.
function FulfilPage:Refresh()
  local entries = {}
  local text = search:GetText():lower()
  ns.Board:ForEachPost(function(sender, post)
    local name = ns.GetPostName(post)
    if IsShown(post, name, text) then
      entries[#entries + 1] = { sender = sender, post = post, name = name }
    end
  end)
  table.sort(entries, function(a, b)
    return a.name < b.name
  end)
  Style:SetListEntries(postList, entries)
  ShowDetail()
end

-- The filter menu: orders, services, and a profession.
local function IsFilterOn(key) return filters[key] end
local function ToggleFilter(key)
  filters[key] = not filters[key]
  FulfilPage:Refresh()
end
local function IsProfession(profession) return filters.profession == profession end
local function SelectProfession(profession)
  filters.profession = profession
  FulfilPage:Refresh()
end
local function GenerateFilterMenu(_, root)
  root:CreateCheckbox(L["Orders"], IsFilterOn, ToggleFilter, "orders")
  root:CreateCheckbox(L["Services"], IsFilterOn, ToggleFilter, "services")
  root:CreateDivider()
  root:CreateRadio(L["All professions"], IsProfession, SelectProfession, nil)
  local professions = {}
  for profession in pairs(ns.PROFESSIONS) do
    professions[#professions + 1] = profession
  end
  table.sort(professions, function(a, b)
    return ns.PROFESSION_NAMES[a] < ns.PROFESSION_NAMES[b]
  end)
  for _, profession in ipairs(professions) do
    root:CreateRadio(ns.PROFESSION_NAMES[profession], IsProfession, SelectProfession, profession)
  end
end

-- Takes the chosen order, or asks for the chosen service.
local function OnActionClick()
  local post = GetChosenPost()
  if post then
    ns.Comms:Claim(chosenSender, post.id)
  end
end

-- Opens a whisper to the chosen post's poster; the player writes it.
local function OnWhisperClick()
  if chosenSender then
    ChatFrameUtil.SendTell(Ambiguate(chosenSender, "none"))
  end
end

-- Builds the right page's detail: the post's name and icon, its lines, and its buttons.
local function CreateDetail(right)
  local frame = CreateFrame("Frame", nil, right)
  frame:SetAllPoints()
  detail.frame = frame
  local icon = Style:CreateSpellbookIcon(frame)
  icon:SetPoint("TOPLEFT")
  detail.icon = icon
  local title = Style:CreateSpellbookText(frame, Spellbook.FONT_TITLE)
  title:SetPoint("LEFT", icon, "RIGHT", Spellbook.ENTRY_TEXT_GAP, 0)
  title:SetPoint("RIGHT")
  title:SetWordWrap(false)
  detail.title = title
  local previous = icon
  -- Adds a line of text under the one before.
  local function AddLine(font)
    local line = Style:CreateSpellbookText(frame, font or Spellbook.FONT_DETAIL)
    line:SetPoint("TOPLEFT", previous, "BOTTOMLEFT", 0, -Spellbook.HEADING_GAP)
    line:SetPoint("RIGHT", frame, "RIGHT")
    previous = line
    return line
  end
  detail.kind = AddLine(Spellbook.FONT_NAME)
  detail.from = AddLine()
  detail.fee = AddLine()
  detail.materials = AddLine()
  detail.reagents = {}
  for i = 1, MAX_REAGENTS do
    detail.reagents[i] = AddLine()
  end
  detail.note = AddLine()
  detail.status = AddLine(Spellbook.FONT_NAME)

  local action = Style:CreateButton(frame, L["Take order"])
  Style:FitButtonToLabels(action, L["Take order"], L["Ask for it"])
  action:SetPoint("BOTTOMLEFT")
  action:SetScript("OnClick", OnActionClick)
  detail.action = action
  local whisper = Style:CreateButton(frame, L["Whisper"])
  whisper:SetPoint("LEFT", action, "RIGHT", Style.Layout.SPACING, 0)
  whisper:SetScript("OnClick", OnWhisperClick)
end

-- Builds the page's two halves.
function FulfilPage:Create(page)
  local left, right = Style:CreateSpellbookPages(page)
  local heading, line = Style:AddSpellbookHeading(left, L["Work orders"])
  local listRight = -Style.Layout.SCROLLBAR_GAP + Spellbook.SCROLLBAR_SHIFT
  filterDropdown = Style:CreateDropdown(left, Style.WorkOrders.FILTER_WIDTH)
  filterDropdown:SetPoint("BOTTOMRIGHT", line, "TOPRIGHT", 0, Spellbook.HEADING_GAP)
  filterDropdown:SetDefaultText(L["Filter"])
  filterDropdown:SetupMenu(GenerateFilterMenu)
  search = Style:CreateSearchBox(left)
  search:SetPoint("TOPLEFT", line, "BOTTOMLEFT", Style.Toolbar.SEARCH_INSET, -Spellbook.HEADING_GAP)
  search:SetPoint("RIGHT", left, "RIGHT", listRight, 0)
  search:HookScript("OnTextChanged", function()
    FulfilPage:Refresh()
  end)
  local view
  postList, view = Style:CreateScrollList(left, Spellbook.ENTRY_HEIGHT)
  postList:SetPoint("TOPLEFT", search, "BOTTOMLEFT", -Style.Toolbar.SEARCH_INSET,
    -Spellbook.HEADING_GAP)
  postList:SetPoint("BOTTOMRIGHT", listRight, 0)
  view:SetElementInitializer("Button", InitializePostRow)
  heading:SetPoint("RIGHT", filterDropdown, "LEFT", -Style.Layout.SPACING, 0)

  CreateDetail(right)
  emptyText = Style:CreateSpellbookText(right, Spellbook.FONT_NAME)
  emptyText:SetPoint("TOPLEFT")
  emptyText:SetPoint("RIGHT")
  emptyText:SetText(L["Choose a work order on the left page to see it in full."])
end

-- Fills the page as it shows (the window's first update).
function FulfilPage:Show()
  self:Refresh()
end
