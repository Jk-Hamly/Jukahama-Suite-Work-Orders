local addonName, ns = ...
local Jukahama = Jukahama

local L = Jukahama.L
local Protocol = ns.Protocol
local Style = Jukahama.Style
local Spellbook = Style.Spellbook

-- The book's page for posting services: on the left, a card for each crafting profession the
-- player has learned (gathering and Fishing have none), with who may bring the materials
-- (customer, crafter, or either; the materials' cost comes on top of the fee whenever the crafter
-- may bring them), the fee (gold, silver and copper), a note, and a Post switch; on the right, the
-- services live now. A card's settings are kept for the character between sessions;
-- switched on, its service goes live (carrying every recipe of the profession the player knows),
-- changes to it while live update it, and switched off it goes. Players settle a service by
-- whisper.
local ServicesPage = { title = L["Post services"] }
ns.Pages = ns.Pages or {}
ns.Pages.services = ServicesPage

local cardHolder, noProfessionText, liveList, noLiveText, sharingText
-- Profession -> its card, made the first time it shows.
local cards = {}

-- Returns the professions in name order.
local function GetProfessionsByName()
  local list = {}
  for profession in pairs(ns.PROFESSIONS) do
    list[#list + 1] = profession
  end
  table.sort(list, function(a, b)
    return ns.PROFESSION_NAMES[a] < ns.PROFESSION_NAMES[b]
  end)
  return list
end

-- Returns a profession's card settings, kept in the character's record: who may bring the
-- materials, the fee, and the note.
local function GetDraft(profession)
  local record = ns.GetOwnRecord()
  record.serviceDrafts = record.serviceDrafts or {}
  local draft = record.serviceDrafts[profession]
  if not draft then
    draft = { customer = true, crafter = false, fee = 0, note = "" }
    record.serviceDrafts[profession] = draft
  end
  return draft
end

-- Returns the service a draft posts: its materials code (with the materials' cost on top of the
-- fee whenever the crafter may bring them), fee and note.
local function GetServiceFields(draft)
  return Protocol.MaterialsCode(draft.customer, draft.crafter, draft.crafter),
    math.min(draft.fee, Protocol.MAX_FEE), Protocol.CleanNote(draft.note)
end

-- A card's settings changed: kept, and sent out again while its service is live; the fee shows
-- "+ materials' cost" while the crafter may bring them.
local function OnDraftChanged(card)
  card.plusCost:SetShown(card.draft.crafter)
  local post = ns.Board:GetOwnService(card.profession)
  if post then
    local materials, fee, note = GetServiceFields(card.draft)
    ns.Board:UpdateOwnPost(post.id, materials, fee, note)
  end
end

-- Switches a card's service on (live) or off.
local function SetLive(card, isLive)
  local post = ns.Board:GetOwnService(card.profession)
  if isLive and not post then
    local materials, fee, note = GetServiceFields(card.draft)
    if not ns.Board:AddOwnPost({ kind = Protocol.SERVICE, profession = card.profession,
        recipe = 0, materials = materials, fee = fee, note = note }) then
      card.post:SetChecked(false)
      Jukahama:Print(L["You have the most posts allowed (%d); remove one first."]
        :format(Protocol.MAX_POSTS))
    end
  elseif not isLive and post then
    ns.Board:RemoveOwnPost(post.id)
  end
end

-- The materials ticks: at least one stays ticked (unticking the last one ticks it back).
local function OnMaterialsClick(box)
  local card = box.card
  card.draft[box.key] = box:GetChecked()
  if not card.draft.customer and not card.draft.crafter then
    card.draft[box.key] = true
    box:SetChecked(true)
    return
  end
  OnDraftChanged(card)
end

-- Adds a label at the left of a card's row, at a height down the card.
local function AddRowLabel(card, text, offset)
  local label = Style:CreateSpellbookText(card, Spellbook.FONT_DETAIL)
  label:SetPoint("TOPLEFT", 0, -offset)
  label:SetWidth(Style.WorkOrders.CARD_LABEL_WIDTH)
  label:SetText(text)
  return label
end

-- Makes a profession's card: one line with its icon, name and known recipes and the Post switch,
-- then a row each for the materials, the fee and the note, and a line under it; four cards (the
-- most crafting professions a character has) fit the page.
local function CreateCard(profession)
  local metrics = Style.WorkOrders
  local card = CreateFrame("Frame", nil, cardHolder)
  card:SetHeight(metrics.CARD_HEIGHT)
  card.profession = profession
  card.draft = GetDraft(profession)

  -- Post: the service is live while ticked.
  card.post = Style:CreateCheckbox(card, L["Post"])
  card.post:SetPoint("TOPRIGHT", -card.post.Text:GetStringWidth() - Style.Layout.SPACING, 0)

  local icon = card:CreateTexture(nil, "ARTWORK")
  icon:SetSize(metrics.CARD_ICON_SIZE, metrics.CARD_ICON_SIZE)
  icon:SetPoint("TOPLEFT", 0, -(metrics.CARD_TITLE_HEIGHT - metrics.CARD_ICON_SIZE) / 2)
  icon:SetTexture(metrics.PROFESSION_ICONS[profession])
  local name = Style:CreateSpellbookText(card, Spellbook.FONT_NAME)
  name:SetPoint("LEFT", icon, "RIGHT", Style.Layout.SPACING, 0)
  name:SetText(ns.PROFESSION_NAMES[profession])
  card.known = Style:CreateSpellbookText(card, Spellbook.FONT_DETAIL)
  card.known:SetPoint("BOTTOMLEFT", name, "BOTTOMRIGHT", Style.Layout.SPACING, 0)
  card.post:SetScript("OnClick", function(box)
    SetLive(card, box:GetChecked())
  end)

  local offset = metrics.CARD_HEADER_HEIGHT
  local label = AddRowLabel(card, L["Materials"], offset)
  card.customer = Style:CreateCheckbox(card, L["Customer provided"])
  card.customer:SetPoint("LEFT", label, "LEFT", metrics.CARD_LABEL_WIDTH, 0)
  card.crafter = Style:CreateCheckbox(card, L["Crafter provided"])
  card.crafter:SetPoint("LEFT", card.customer, "LEFT", metrics.CARD_CHECK_COLUMN, 0)
  for key, box in pairs({ customer = card.customer, crafter = card.crafter }) do
    box.card, box.key = card, key
    box:SetScript("OnClick", OnMaterialsClick)
  end
  offset = offset + metrics.CARD_ROW_HEIGHT

  label = AddRowLabel(card, L["Fee"], offset)
  -- Gold, silver and copper, each with its coin.
  card.fee = Style:CreateMoneyInput(card, "Jukahama_WorkOrdersServiceFee" .. profession)
  card.fee:SetPoint("LEFT", label, "LEFT", metrics.CARD_LABEL_WIDTH, 0)
  MoneyInputFrame_SetOnValueChangedFunc(card.fee, function()
    card.draft.fee = MoneyInputFrame_GetCopper(card.fee)
    if not card.isFilling then
      OnDraftChanged(card)
    end
  end)
  -- When the crafter may bring the materials, their cost comes on top of the fee by itself.
  card.plusCost = Style:CreateSpellbookText(card, Spellbook.FONT_DETAIL)
  card.plusCost:SetPoint("LEFT", card.fee, "RIGHT", metrics.CARD_COST_OFFSET, 0)
  card.plusCost:SetText(L["+ materials' cost"])
  offset = offset + metrics.CARD_ROW_HEIGHT

  label = AddRowLabel(card, L["Note"], offset)
  card.note = Style:CreateEditBox(card, metrics.CARD_NOTE_WIDTH)
  card.note:SetPoint("LEFT", label, "LEFT", metrics.CARD_LABEL_WIDTH, 0)
  card.note:SetMaxBytes(Protocol.MAX_NOTE_BYTES)
  -- Kept as typed; a live service is sent again once the note is left (Enter, Escape, a click).
  card.note:HookScript("OnTextChanged", function(box)
    card.draft.note = box:GetText()
  end)
  card.note:HookScript("OnEditFocusLost", function()
    OnDraftChanged(card)
  end)

  local line = card:CreateTexture(nil, "ARTWORK")
  line:SetAtlas(Spellbook.DIVIDER_ATLAS)
  line:SetHeight(Spellbook.DIVIDER_HEIGHT)
  line:SetPoint("BOTTOMLEFT")
  line:SetPoint("BOTTOMRIGHT")
  return card
end

-- Writes a card's settings into its controls, and whether its service is live.
local function FillCard(card)
  local draft = card.draft
  card.isFilling = true
  card.customer:SetChecked(draft.customer)
  card.crafter:SetChecked(draft.crafter)
  MoneyInputFrame_SetCopper(card.fee, draft.fee)
  card.plusCost:SetShown(draft.crafter)
  card.note:SetText(draft.note)
  card.isFilling = false
  card.post:SetChecked(ns.Board:GetOwnService(card.profession) ~= nil)
end

-- Shows the recipes of its profession a card's service carries.
local function ShowKnown(card)
  local count = ns.Board:CountKnown(card.profession)
  card.known:SetText(count > 0 and L["%d recipes known"]:format(count)
    or L["No recipes found yet"])
end

-- Lays out a card for each crafting profession the player has learned, top to bottom (none for
-- gathering or Fishing).
local function LayOutCards()
  local learned = ns.GetPlayerProfessions()
  for profession in pairs(ns.NO_SERVICE_PROFESSIONS) do
    learned[profession] = nil
  end
  local metrics = Style.WorkOrders
  local offset = 0
  for profession, card in pairs(cards) do
    card:SetShown(learned[profession] == true)
  end
  for _, profession in ipairs(GetProfessionsByName()) do
    if learned[profession] then
      local card = cards[profession]
      if not card then
        card = CreateCard(profession)
        cards[profession] = card
      end
      card:ClearAllPoints()
      card:SetPoint("TOPLEFT", 0, -offset)
      card:SetPoint("RIGHT")
      FillCard(card)
      ShowKnown(card)
      card:Show()
      offset = offset + metrics.CARD_HEIGHT + metrics.CARD_GAP
    end
  end
  cardHolder:SetHeight(math.max(1, offset))
  noProfessionText:SetShown(offset == 0)
end

-- Builds the menu for a live service: taking it down.
local function GenerateLiveMenu(_, root, post)
  root:CreateTitle(ns.GetPostName(post, ns.Board:CountKnown(post.profession)))
  root:CreateButton(L["Stop posting"], function()
    ns.Board:RemoveOwnPost(post.id)
  end)
end

local function OnLiveClick(row)
  MenuUtil.CreateContextMenu(row, GenerateLiveMenu, row.post)
end

-- Fills a pooled row of the live services: a spellbook entry with its fee and materials.
local function InitializeLiveRow(row, post)
  if not row.isSetUp then
    row.isSetUp = true
    row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    row:SetScript("OnClick", OnLiveClick)
    Style:SetUpRowHighlight(row)
  end
  row.post = post
  Style:SetSpellbookEntry(row, ns.GetPostIcon(post),
    L["%s   %s"]:format(ns.GetPostName(post, ns.Board:CountKnown(post.profession)), L["Live"]),
    ns.GetFeeLine(post), true)
end

-- Builds the page's two halves.
function ServicesPage:Create(frame)
  local left, right = Style:CreateSpellbookPages(frame)
  local _, line = Style:AddSpellbookHeading(left, L["Your professions"])
  local scrollFrame
  scrollFrame, cardHolder = Style:CreateScrollFrame(left)
  scrollFrame:SetPoint("TOPLEFT", line, "BOTTOMLEFT", 0, -Spellbook.HEADING_GAP)
  scrollFrame:SetPoint("BOTTOMRIGHT", Spellbook.SCROLLBAR_SHIFT, 0)
  noProfessionText = Style:CreateSpellbookText(left, Spellbook.FONT_DETAIL)
  noProfessionText:SetPoint("TOPLEFT", line, "BOTTOMLEFT", 0, -Spellbook.HEADING_GAP)
  noProfessionText:SetPoint("RIGHT")
  noProfessionText:SetText(L["Learn a crafting profession to offer your crafting here."])

  local _, rightLine = Style:AddSpellbookHeading(right, L["Live services"])
  sharingText = Style:CreateSpellbookText(right, Spellbook.FONT_DETAIL)
  sharingText:SetPoint("BOTTOMLEFT")
  sharingText:SetPoint("RIGHT")
  local view
  liveList, view = Style:CreateScrollList(right, Spellbook.ENTRY_HEIGHT)
  liveList:SetPoint("TOPLEFT", rightLine, "BOTTOMLEFT", 0, -Spellbook.HEADING_GAP)
  liveList:SetPoint("RIGHT", right, "RIGHT", -Style.Layout.SCROLLBAR_GAP + Spellbook.SCROLLBAR_SHIFT,
    0)
  liveList:SetPoint("BOTTOM", sharingText, "TOP", 0, Spellbook.HEADING_GAP)
  view:SetElementInitializer("Button", InitializeLiveRow)
  noLiveText = Style:CreateSpellbookText(right, Spellbook.FONT_DETAIL)
  noLiveText:SetPoint("TOPLEFT", rightLine, "BOTTOMLEFT", 0, -Spellbook.HEADING_GAP)
  noLiveText:SetPoint("RIGHT")
  noLiveText:SetText(L["Tick Post on a profession's card to offer it to other players."])
end

-- Shows the live services, each card's Post switch and known recipes, and where they are
-- shared; the cards' other settings are left as the player is typing them.
function ServicesPage:Refresh()
  local live = {}
  for _, post in ipairs(ns.Board:GetOwnPosts()) do
    if post.kind == Protocol.SERVICE then
      live[#live + 1] = post
    end
  end
  Style:SetListEntries(liveList, live)
  noLiveText:SetShown(#live == 0)
  sharingText:SetText(ns.GetSharingText())
  for profession, card in pairs(cards) do
    card.post:SetChecked(ns.Board:GetOwnService(profession) ~= nil)
    ShowKnown(card)
  end
end

-- Fills the page as it shows (the window's first update).
function ServicesPage:Show()
  LayOutCards()
  self:Refresh()
end
