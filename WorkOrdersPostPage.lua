local addonName, ns = ...
local Jukahama = Jukahama

local L = Jukahama.L
local Protocol = ns.Protocol
local Style = Jukahama.Style
local Spellbook = Style.Spellbook

-- The book's page for posting work orders: on the left, the form, which starts from the item
-- wanted (not the profession): searched for across every profession, or browsed by its type and
-- subtype and then picked; then who brings the materials (the crafter's come with their cost on
-- top of the commission), the commission, and a note. On the right, the player's own work orders,
-- each opening a menu to remove it. Players settle a work order between them by whisper; the
-- profession is the one whose recipe makes the item.
local PostPage = { title = L["Post work orders"] }
ns.Pages = ns.Pages or {}
ns.Pages.post = PostPage

-- An enchant's type in the recipe data, and the gear slots enchants go on (inventory types), by
-- name.
local ENCHANT_CLASS = -1
local SLOT_NAMES = {
  [0] = L["Other"], [1] = L["Head"], [2] = L["Neck"], [3] = L["Shoulder"], [5] = L["Chest"],
  [6] = L["Waist"], [7] = L["Legs"], [8] = L["Feet"], [9] = L["Wrist"], [10] = L["Hands"],
  [11] = L["Finger"], [13] = L["Weapon"], [14] = L["Shield"], [15] = L["Ranged"], [16] = L["Back"],
  [17] = L["Two-handed weapon"], [23] = L["Off hand"],
}

local search, resultsBox, searchHint, typeDropdown, subtypeDropdown, itemDropdown
local chosenIcon, chosenName, chosenAside, customerBox, crafterBox, plusCostText
local feeInput, noteBox, postButton, ownList, sharingText, emptyText
-- What is being posted: the recipe chosen (0 for none) with its profession, the type and subtype
-- browsed, and who brings the materials.
local recipe, profession = 0, nil
local chosenClass, chosenSubclass
local isCrafterMaterials = false
-- Every recipe as an item to ask for ({ recipe, profession, class, subclass, name, lowerName }),
-- by name, made the first time the page shows.
local items

-- Returns every recipe as an item to ask for, by name, made the first time.
local function GetItems()
  if not items then
    items = {}
    for skillLine, rows in pairs(ns.RECIPES or {}) do
      for _, row in ipairs(rows) do
        local name = C_Spell.GetSpellName(row[1]) or L["Recipe %d"]:format(row[1])
        items[#items + 1] = { recipe = row[1], profession = skillLine, class = row[5] or 0,
          subclass = row[6] or 0, name = name, lowerName = name:lower() }
      end
    end
    table.sort(items, function(a, b)
      return a.name < b.name
    end)
  end
  return items
end

-- Returns a type's name (an item class, or enchants), and a subtype's within it.
local function GetTypeName(itemClass)
  return itemClass == ENCHANT_CLASS and L["Enchants"] or C_Item.GetItemClassInfo(itemClass)
    or L["Other"]
end

local function GetSubtypeName(itemClass, subclass)
  if itemClass == ENCHANT_CLASS then
    return SLOT_NAMES[subclass] or L["Other"]
  end
  return C_Item.GetItemSubClassInfo(itemClass, subclass) or L["Other"]
end

-- Calls fn(class, subclass) for every recipe in the data; cheap, as no name is looked up (the
-- items' names wait until a search or the item menu needs them).
local function ForEachRecipeKind(fn)
  for _, rows in pairs(ns.RECIPES or {}) do
    for _, row in ipairs(rows) do
      fn(row[5] or 0, row[6] or 0)
    end
  end
end

-- Returns the types the items have, by name, and the subtypes of one type, by name.
local function GetTypes()
  local seen, list = {}, {}
  ForEachRecipeKind(function(itemClass)
    if not seen[itemClass] then
      seen[itemClass] = true
      list[#list + 1] = itemClass
    end
  end)
  table.sort(list, function(a, b)
    return GetTypeName(a) < GetTypeName(b)
  end)
  return list
end

local function GetSubtypes(itemClass)
  local seen, list = {}, {}
  ForEachRecipeKind(function(kindClass, subclass)
    if kindClass == itemClass and not seen[subclass] then
      seen[subclass] = true
      list[#list + 1] = subclass
    end
  end)
  table.sort(list, function(a, b)
    return GetSubtypeName(itemClass, a) < GetSubtypeName(itemClass, b)
  end)
  return list
end

-- Lets the Post button work once an item is chosen.
local function UpdatePostButton()
  postButton:SetEnabled(recipe ~= 0)
end

-- Shows the item chosen (its icon, name and the profession that makes it), or asks for one.
local function ShowChosen()
  if recipe == 0 then
    chosenIcon:Hide()
    chosenName:SetText(L["No item chosen yet"])
    chosenAside:SetText("")
  else
    chosenIcon:SetTexture(select(2, ns.GetRecipeLook(recipe)))
    chosenIcon:Show()
    chosenName:SetText(ns.GetRecipeLook(recipe) or L["Recipe %d"]:format(recipe))
    chosenAside:SetText(ns.PROFESSION_NAMES[profession] or "")
  end
  UpdatePostButton()
end

-- Marks the chosen item's search result.
local function UpdateResultHighlight(row)
  Style:SetRowSelected(row, row.entry ~= nil and row.entry.recipe == recipe)
end

-- Chooses an item (from the search or the dropdowns), and shows its type and subtype in the
-- dropdowns.
local function ChooseItem(item)
  recipe, profession = item.recipe, item.profession
  chosenClass, chosenSubclass = item.class, item.subclass
  resultsBox:ForEachFrame(UpdateResultHighlight)
  ShowChosen()
  if typeDropdown:IsVisible() then
    typeDropdown:GenerateMenu()
    subtypeDropdown:GenerateMenu()
    itemDropdown:GenerateMenu()
  end
end

-- Lists the items whose names hold the search's text, across every profession.
local function FillResults()
  local text = search:GetText():lower()
  local entries = {}
  if text ~= "" then
    for _, item in ipairs(GetItems()) do
      if item.lowerName:find(text, 1, true) then
        entries[#entries + 1] = item
      end
    end
  end
  Style:SetListEntries(resultsBox, entries)
  searchHint:SetShown(text == "")
end

-- Chooses a clicked search result.
local function OnResultClick(row)
  ChooseItem(row.entry)
end

-- Fills a pooled search result: the item's icon, name, and its profession beside it.
local function InitializeResultRow(row, entry)
  local metrics = Style.WorkOrders
  if not row.label then
    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(metrics.RECIPE_ICON_SIZE, metrics.RECIPE_ICON_SIZE)
    row.icon:SetPoint("LEFT", Style.Layout.SPACING, 0)
    row.label = Style:CreateSpellbookText(row, Spellbook.FONT_DETAIL)
    row.label:SetPoint("LEFT", row.icon, "RIGHT", Style.Layout.SPACING, 0)
    row.label:SetWordWrap(false)
    row.aside = row:CreateFontString(nil, "ARTWORK", metrics.ROW_ASIDE_FONT)
    row.aside:SetTextColor(unpack(metrics.ROW_ASIDE_COLOR))
    row.aside:SetPoint("LEFT", row.label, "RIGHT", Style.Layout.SPACING, 0)
    row:RegisterForClicks("LeftButtonUp")
    row:SetScript("OnClick", OnResultClick)
    Style:SetUpRowHighlight(row)
  end
  row.entry = entry
  -- The icon as the row shows, so a long list of results costs nothing more.
  row.icon:SetTexture(select(2, ns.GetRecipeLook(entry.recipe)))
  row.label:SetText(entry.name)
  row.aside:SetText(ns.PROFESSION_NAMES[entry.profession] or "")
  UpdateResultHighlight(row)
end

-- The type, subtype and item dropdowns: a type chosen lists its subtypes, a subtype its items.
local function IsType(itemClass) return chosenClass == itemClass end
local function SelectType(itemClass)
  chosenClass, chosenSubclass = itemClass, nil
  subtypeDropdown:GenerateMenu()
  itemDropdown:GenerateMenu()
end
local function GenerateTypeMenu(_, root)
  for _, itemClass in ipairs(GetTypes()) do
    root:CreateRadio(GetTypeName(itemClass), IsType, SelectType, itemClass)
  end
end

local function IsSubtype(subclass) return chosenSubclass == subclass end
local function SelectSubtype(subclass)
  chosenSubclass = subclass
  itemDropdown:GenerateMenu()
end
local function GenerateSubtypeMenu(_, root)
  if not chosenClass then
    root:CreateTitle(L["Choose a type first"])
    return
  end
  for _, subclass in ipairs(GetSubtypes(chosenClass)) do
    root:CreateRadio(GetSubtypeName(chosenClass, subclass), IsSubtype, SelectSubtype, subclass)
  end
end

local function IsItem(item) return recipe == item.recipe end
local function GenerateItemMenu(_, root)
  if not chosenClass or not chosenSubclass then
    root:CreateTitle(L["Choose a type and subtype first"])
    return
  end
  -- A long list scrolls, so the menu stays on the screen.
  root:SetScrollMode(Style.WorkOrders.ITEM_MENU_HEIGHT)
  for _, item in ipairs(GetItems()) do
    if item.class == chosenClass and item.subclass == chosenSubclass then
      root:CreateRadio(L["%s (%s)"]:format(item.name, ns.PROFESSION_NAMES[item.profession] or ""),
        IsItem, ChooseItem, item)
    end
  end
end

-- The dropdowns' texts: the type, subtype and item chosen, or what to choose.
local function GetTypeText()
  return chosenClass and GetTypeName(chosenClass) or L["Type"]
end
local function GetSubtypeText()
  return chosenClass and chosenSubclass and GetSubtypeName(chosenClass, chosenSubclass)
    or L["Subtype"]
end
local function GetItemText()
  return recipe ~= 0 and (ns.GetRecipeLook(recipe) or L["Recipe %d"]:format(recipe))
    or L["Item"]
end

-- Who brings the materials: one tick or the other; the crafter's come with their cost on top.
local function SetCrafterMaterials(isCrafter)
  isCrafterMaterials = isCrafter
  customerBox:SetChecked(not isCrafter)
  crafterBox:SetChecked(isCrafter)
  plusCostText:SetShown(isCrafter)
end

-- Posts what the form holds, and clears the commission and note for the next.
local function OnPostClick()
  local fee = math.min(MoneyInputFrame_GetCopper(feeInput), Protocol.MAX_FEE)
  local isAdded = ns.Board:AddOwnPost({ kind = Protocol.ORDER, profession = profession,
    recipe = recipe, materials = Protocol.MaterialsCode(not isCrafterMaterials, isCrafterMaterials,
      isCrafterMaterials), fee = fee, note = noteBox:GetText() })
  if not isAdded then
    Jukahama:Print(L["You have the most posts allowed (%d); remove one first."]
      :format(Protocol.MAX_POSTS))
    return
  end
  MoneyInputFrame_ResetMoney(feeInput)
  noteBox:SetText("")
end

-- Builds the menu for one of the player's work orders: removing it, once done or no longer
-- wanted.
local function GenerateOwnPostMenu(_, root, post)
  root:CreateTitle(ns.GetPostName(post))
  root:CreateButton(L["Remove"], function()
    ns.Board:RemoveOwnPost(post.id)
  end)
end

local function OnOwnPostClick(row)
  MenuUtil.CreateContextMenu(row, GenerateOwnPostMenu, row.post)
end

-- Fills a pooled row of the player's work orders: a spellbook entry with who brings the
-- materials and the commission; a click opens its menu.
local function InitializeOwnRow(row, post)
  if not row.isSetUp then
    row.isSetUp = true
    row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    row:SetScript("OnClick", OnOwnPostClick)
    Style:SetUpRowHighlight(row)
  end
  row.post = post
  Style:SetSpellbookEntry(row, ns.GetPostIcon(post), ns.GetPostName(post), ns.GetFeeLine(post),
    true)
end

-- Adds a label at the left of a card's row, at a height down the card.
local function AddLabel(card, text, offset)
  local metrics = Style.WorkOrders
  local label = Style:CreateSpellbookText(card, Spellbook.FONT_DETAIL)
  label:SetPoint("TOPLEFT", metrics.FORM_CARD_PADDING, -offset)
  label:SetWidth(metrics.LABEL_WIDTH)
  label:SetText(text)
  return label
end

-- Makes one of the browsing dropdowns, with its text and menu.
local function CreateBrowseDropdown(area, width, readText, generator)
  local dropdown = Style:CreateDropdown(area, width)
  dropdown:SetSelectionText(readText)
  dropdown:SetDefaultText(readText())
  dropdown:SetupMenu(generator)
  return dropdown
end

-- Makes one of the form's cards under above (or the page's top), across the page: a faint panel
-- with a thin ink border and its title; returns it and how far down its content starts. Its height is set once its
-- content is in (FinishCard).
local function CreateFormCard(left, above, title)
  local metrics = Style.WorkOrders
  local card = CreateFrame("Frame", nil, left)
  card:SetPoint("TOPLEFT", above, "BOTTOMLEFT", 0, -metrics.FORM_CARD_GAP)
  card:SetPoint("RIGHT", left, "RIGHT")
  local tint = card:CreateTexture(nil, "BACKGROUND")
  tint:SetAllPoints()
  tint:SetColorTexture(unpack(metrics.FORM_CARD_TINT))
  -- A line along each edge, inside the card.
  local size = metrics.FORM_CARD_BORDER_SIZE
  for _, edge in ipairs({ { "TOPLEFT", "TOPRIGHT", nil, size }, { "BOTTOMLEFT", "BOTTOMRIGHT", nil,
      size }, { "TOPLEFT", "BOTTOMLEFT", size }, { "TOPRIGHT", "BOTTOMRIGHT", size } }) do
    local border = card:CreateTexture(nil, "BORDER")
    border:SetColorTexture(unpack(metrics.FORM_CARD_BORDER_COLOR))
    border:SetPoint(edge[1])
    border:SetPoint(edge[2])
    if edge[3] then
      border:SetWidth(edge[3])
    else
      border:SetHeight(edge[4])
    end
  end
  local heading = Style:CreateSpellbookText(card, Spellbook.FONT_NAME)
  heading:SetPoint("TOPLEFT", metrics.FORM_CARD_PADDING, -metrics.FORM_CARD_PADDING)
  heading:SetText(title)
  return card, metrics.FORM_CARD_PADDING + metrics.FORM_CARD_TITLE_HEIGHT
end

-- Sizes a card to its content (which ends offset down it).
local function FinishCard(card, offset)
  card:SetHeight(offset + Style.WorkOrders.FORM_CARD_PADDING)
end

-- Builds the form on the left page: the heading, then a card each for searching, browsing, and
-- the order's details (materials, commission, note); under them the faction's wax seal beside
-- the item chosen and a large Post button.
local function CreateForm(left)
  local metrics = Style.WorkOrders
  local gap, padding = metrics.ROW_GAP, metrics.FORM_CARD_PADDING
  local inner = metrics.FORM_CARD_INNER_WIDTH
  local _, line = Style:AddSpellbookHeading(left, L["Post a work order"])

  -- Searching every profession's items.
  local card, offset = CreateFormCard(left, line, L["Search"])
  search = Style:CreateSearchBox(card)
  search:SetPoint("TOPLEFT", padding + Style.Toolbar.SEARCH_INSET, -offset)
  search:SetPoint("RIGHT", -padding, 0)
  search.Instructions:SetText(L["Search every craftable item"])
  search:HookScript("OnTextChanged", FillResults)
  offset = offset + search:GetHeight() + gap
  local view
  resultsBox, view = Style:CreateScrollList(card, metrics.RECIPE_ROW_HEIGHT)
  resultsBox:SetPoint("TOPLEFT", padding, -offset)
  resultsBox:SetPoint("RIGHT", -padding - Style.Layout.SCROLLBAR_GAP, 0)
  resultsBox:SetHeight(metrics.RESULTS_HEIGHT)
  view:SetElementInitializer("Button", InitializeResultRow)
  searchHint = Style:CreateSpellbookText(card, Spellbook.FONT_DETAIL)
  searchHint:SetPoint("TOPLEFT", resultsBox, "TOPLEFT", Style.Layout.SPACING, 0)
  searchHint:SetPoint("RIGHT", resultsBox, "RIGHT")
  searchHint:SetText(L["Type an item's name, or browse for it below."])
  FinishCard(card, offset + metrics.RESULTS_HEIGHT)

  -- Browsing by type and subtype, then picking the item.
  card, offset = CreateFormCard(left, card, L["Browse"])
  local half = (inner - Style.Layout.SPACING) / 2
  typeDropdown = CreateBrowseDropdown(card, half, GetTypeText, GenerateTypeMenu)
  typeDropdown:SetPoint("TOPLEFT", padding, -offset)
  subtypeDropdown = CreateBrowseDropdown(card, half, GetSubtypeText, GenerateSubtypeMenu)
  subtypeDropdown:SetPoint("LEFT", typeDropdown, "RIGHT", Style.Layout.SPACING, 0)
  offset = offset + typeDropdown:GetHeight() + gap
  itemDropdown = CreateBrowseDropdown(card, inner, GetItemText, GenerateItemMenu)
  itemDropdown:SetPoint("TOPLEFT", padding, -offset)
  FinishCard(card, offset + itemDropdown:GetHeight())

  -- The order's details: who brings the materials, the commission, and a note.
  card, offset = CreateFormCard(left, card, L["Details"])
  local label = AddLabel(card, L["Materials"], offset)
  customerBox = Style:CreateCheckbox(card, L["I bring them"])
  customerBox:SetPoint("LEFT", label, "LEFT", metrics.LABEL_WIDTH, 0)
  customerBox:SetScript("OnClick", function()
    SetCrafterMaterials(false)
  end)
  crafterBox = Style:CreateCheckbox(card, L["The crafter brings them"])
  crafterBox:SetPoint("LEFT", customerBox, "LEFT", metrics.FORM_CHECK_COLUMN, 0)
  crafterBox:SetScript("OnClick", function()
    SetCrafterMaterials(true)
  end)
  offset = offset + metrics.CARD_ROW_HEIGHT

  -- The commission: gold, silver and copper, each with its coin.
  label = AddLabel(card, L["Commission"], offset)
  feeInput = Style:CreateMoneyInput(card, "Jukahama_WorkOrdersOrderFee")
  feeInput:SetPoint("LEFT", label, "LEFT", metrics.LABEL_WIDTH, 0)
  plusCostText = Style:CreateSpellbookText(card, Spellbook.FONT_DETAIL)
  plusCostText:SetPoint("LEFT", feeInput, "RIGHT", metrics.CARD_COST_OFFSET, 0)
  plusCostText:SetText(L["+ materials' cost"])
  offset = offset + metrics.CARD_ROW_HEIGHT

  label = AddLabel(card, L["Note"], offset)
  noteBox = Style:CreateEditBox(card, inner - metrics.LABEL_WIDTH)
  noteBox:SetPoint("LEFT", label, "LEFT", metrics.LABEL_WIDTH, 0)
  noteBox:SetMaxBytes(Protocol.MAX_NOTE_BYTES)
  FinishCard(card, offset + noteBox:GetHeight())

  -- At the page's foot: a large Post button in its middle, the item chosen in a large font midway
  -- between it and the cards, and the faction's wax seal in the page's bottom-left corner.
  postButton = Style:CreateButton(left, L["Post"])
  postButton:SetSize(metrics.POST_BUTTON_WIDTH, metrics.POST_BUTTON_HEIGHT)
  postButton:SetNormalFontObject(metrics.POST_BUTTON_FONT)
  postButton:SetHighlightFontObject(metrics.POST_BUTTON_FONT)
  postButton:SetDisabledFontObject(metrics.POST_BUTTON_DISABLED_FONT)
  postButton:SetPoint("BOTTOM", left, "BOTTOM", 0, metrics.POST_BUTTON_BOTTOM)
  postButton:SetScript("OnClick", OnPostClick)
  local seal = left:CreateTexture(nil, "ARTWORK")
  seal:SetSize(metrics.SEAL_SIZE, metrics.SEAL_SIZE)
  seal:SetPoint("BOTTOMLEFT", left, "BOTTOMLEFT")
  local sealFile = metrics.FACTION_SEALS[UnitFactionGroup("player")]
  if sealFile then
    seal:SetTexture(sealFile)
  else
    seal:Hide()
  end
  -- The room between the last card and the button, which the item chosen is centred in.
  local chosenArea = CreateFrame("Frame", nil, left)
  chosenArea:SetPoint("TOP", card, "BOTTOM")
  chosenArea:SetPoint("BOTTOM", postButton, "TOP")
  chosenArea:SetPoint("LEFT", left, "LEFT")
  chosenArea:SetPoint("RIGHT", left, "RIGHT")
  chosenName = Style:CreateSpellbookText(left, Spellbook.FONT_TITLE)
  chosenName:SetPoint("CENTER", chosenArea, "CENTER")
  chosenIcon = left:CreateTexture(nil, "ARTWORK")
  chosenIcon:SetSize(metrics.CHOSEN_ICON_SIZE, metrics.CHOSEN_ICON_SIZE)
  chosenIcon:SetPoint("RIGHT", chosenName, "LEFT", -Style.Layout.SPACING, 0)
  chosenAside = left:CreateFontString(nil, "ARTWORK", metrics.DETAIL_ASIDE_FONT)
  chosenAside:SetTextColor(unpack(metrics.ROW_ASIDE_COLOR))
  chosenAside:SetPoint("BOTTOMLEFT", chosenName, "BOTTOMRIGHT", Style.Layout.SPACING, 0)
end

-- Builds the page's two halves.
function PostPage:Create(frame)
  local left, right = Style:CreateSpellbookPages(frame)
  CreateForm(left)

  local _, line = Style:AddSpellbookHeading(right, L["Your work orders"])
  local listRight = -Style.Layout.SCROLLBAR_GAP + Spellbook.SCROLLBAR_SHIFT
  sharingText = Style:CreateSpellbookText(right, Spellbook.FONT_DETAIL)
  sharingText:SetPoint("BOTTOMLEFT")
  sharingText:SetPoint("RIGHT")
  local view
  ownList, view = Style:CreateScrollList(right, Spellbook.ENTRY_HEIGHT)
  ownList:SetPoint("TOPLEFT", line, "BOTTOMLEFT", 0, -Spellbook.HEADING_GAP)
  ownList:SetPoint("RIGHT", right, "RIGHT", listRight, 0)
  ownList:SetPoint("BOTTOM", sharingText, "TOP", 0, Spellbook.HEADING_GAP)
  view:SetElementInitializer("Button", InitializeOwnRow)
  -- Shown while the list is empty, so the page says what goes there.
  emptyText = Style:CreateSpellbookText(right, Spellbook.FONT_DETAIL)
  emptyText:SetPoint("TOPLEFT", line, "BOTTOMLEFT", 0, -Spellbook.HEADING_GAP)
  emptyText:SetPoint("RIGHT")
  emptyText:SetText(L["Work orders you post show here. Click one to remove it once it is done."])
end

-- Shows the player's work orders as they are now, and where they are shared.
function PostPage:Refresh()
  local posts = {}
  for _, post in ipairs(ns.Board:GetOwnPosts()) do
    if post.kind == Protocol.ORDER then
      posts[#posts + 1] = post
    end
  end
  Style:SetListEntries(ownList, posts)
  emptyText:SetShown(#posts == 0)
  sharingText:SetText(ns.GetSharingText())
  UpdatePostButton()
end

-- Fills the page as it shows (the window's first update).
function PostPage:Show()
  FillResults()
  SetCrafterMaterials(isCrafterMaterials)
  ShowChosen()
  self:Refresh()
end
