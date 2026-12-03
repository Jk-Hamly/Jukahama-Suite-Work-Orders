local addonName, ns = ...
local Jukahama = Jukahama

local L = Jukahama.L
local Protocol = ns.Protocol
local Style = Jukahama.Style
local Spellbook = Style.Spellbook
local Cards = ns.Cards
local GetTypeName, GetSubtypeName = Cards.GetTypeName, Cards.GetSubtypeName

-- The book's page for posting work orders: on the left, the form, which starts from the item
-- wanted (not the profession): searched for across every profession, or browsed by its type and
-- subtype and then picked; then who brings the materials (the crafter's come with their cost on
-- top of the commission), the commission, and a note. On the right, the player's own work orders,
-- each opening a menu: the crafters' offers for it, accepted or declined there, a whisper to the
-- crafter, ending an agreement, and removing it. The profession is the one whose recipe makes the
-- item.
local PostPage = { title = L["Post work orders"] }
ns.Pages = ns.Pages or {}
ns.Pages.post = PostPage

local searchPanel, typeDropdown, subtypeDropdown, itemDropdown
-- The item chosen's card (Cards.CreateItem), and the line asking for one.
local chosenItem, chosenEmpty
local customerBox, crafterBox, plusCostText
-- The faction's wax seal (hidden until a work order is posted from the page on show) and its
-- stamp, played as one posts.
local seal, sealStamp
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

-- Shows the item chosen on its card: in a bag slot, its name, type and profession beside it, and
-- under them the materials it needs; or asks for one.
local function ShowChosen()
  local isChosen = recipe ~= 0
  chosenEmpty:SetShown(not isChosen)
  if isChosen then
    chosenItem:ShowRecipe(recipe, ns.PROFESSION_NAMES[profession] or "")
  else
    chosenItem:SetShown(false)
  end
  UpdatePostButton()
end

-- Chooses an item (from the search or the dropdowns), and shows its type and subtype in the
-- dropdowns.
local function ChooseItem(item)
  recipe, profession = item.recipe, item.profession
  chosenClass, chosenSubclass = item.class, item.subclass
  ShowChosen()
  if typeDropdown:IsVisible() then
    typeDropdown:GenerateMenu()
    subtypeDropdown:GenerateMenu()
    itemDropdown:GenerateMenu()
  end
end

-- Fills matches with the items whose names hold the search's text, across every profession.
local function FindItems(text, matches)
  text = strtrim(text):lower()
  if text == "" then
    return
  end
  for _, item in ipairs(GetItems()) do
    if item.lowerName:find(text, 1, true) then
      matches[#matches + 1] = item
    end
  end
end

-- Returns a suggestion's text: the item's icon and name, and the profession that makes it on the
-- right.
local function DescribeItem(item)
  return item.name, ns.PROFESSION_NAMES[item.profession], select(2, ns.GetRecipeLook(item.recipe))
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
  Cards.Stamp(seal, sealStamp)
end

-- Opens a whisper to a player; the player writes it.
local function WhisperTo(name)
  ChatFrameUtil.SendTell(Ambiguate(name, "none"))
end

-- Builds the menu for one of the player's work orders: while it is open, each crafter's offer
-- (accepted, declined, or talked over by whisper); once agreed, the crafter's whisper and ending
-- the agreement; and removing it, once done or no longer wanted.
local function GenerateOwnPostMenu(_, root, post)
  root:CreateTitle(ns.GetPostName(post))
  if post.taker then
    local taker = Ambiguate(post.taker, "none")
    root:CreateTitle(L["Agreed with %s for %s"]:format(taker,
      Style:FormatMoneyFull(post.agreedFee or post.fee)))
    root:CreateButton(L["Whisper %s"]:format(taker), function()
      WhisperTo(post.taker)
    end)
    root:CreateButton(L["End the agreement"], function()
      ns.Comms:ReleaseOrder(post.id)
    end)
  else
    for _, offer in ipairs(ns.Board:GetOffers(post.id)) do
      local sender = offer.sender
      local submenu = root:CreateButton(L["%s offers %s"]:format(Ambiguate(sender, "none"),
        Style:FormatMoneyFull(offer.fee)))
      submenu:CreateButton(L["Accept"], function()
        ns.Comms:AcceptOffer(post.id, sender)
      end)
      submenu:CreateButton(L["Decline"], function()
        ns.Comms:DeclineOffer(post.id, sender)
      end)
      submenu:CreateButton(L["Whisper"], function()
        WhisperTo(sender)
      end)
    end
  end
  root:CreateDivider()
  root:CreateButton(L["Remove"], function()
    ns.Board:RemoveOwnPost(post.id)
  end)
end

-- Returns what a work order of the player's has come to: who it is agreed with, or how many
-- offers wait for an answer; nil for none.
local function GetDealText(post)
  if post.taker then
    return L["Agreed with %s"]:format(Ambiguate(post.taker, "none"))
  end
  local count = #ns.Board:GetOffers(post.id)
  return count > 0 and L["%d offers: click to answer"]:format(count) or nil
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
  local deal = GetDealText(post)
  Style:SetSpellbookEntry(row, ns.GetPostIcon(post), ns.GetPostName(post),
    deal and L["%s, %s"]:format(ns.GetFeeLine(post), deal) or ns.GetFeeLine(post), true)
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

-- Builds the form on the left page: the heading, then a card each for searching, browsing, the
-- agreement (materials, commission, note) and the item chosen; under them the faction's wax seal
-- and a large Post button.
local function CreateForm(left)
  local metrics = Style.WorkOrders
  local padding = metrics.FORM_CARD_PADDING
  local inner = metrics.FORM_CARD_INNER_WIDTH
  local _, line = Style:AddSpellbookHeading(left, L["Post a work order"])

  -- Searching every profession's items: the map's search bar, its suggestions dropping over the
  -- cards below; closed as the page hides.
  local searchCard, offset = Cards.Create(left, L["Search"])
  local card = searchCard
  searchPanel = Style:CreateSuggestionSearch(card, padding, L["Search every craftable item"],
    FindItems, DescribeItem, ChooseItem)
  searchPanel:SetPoint("TOPLEFT", padding, -offset)
  searchPanel:SetPoint("RIGHT", -padding, 0)
  searchPanel:SetFrameLevel(left:GetFrameLevel() + metrics.SEARCH_FRAME_LEVEL)
  card:SetHeight(offset + searchPanel:GetHeight() + padding)
  left:HookScript("OnHide", function()
    searchPanel:Close()
  end)

  -- Browsing by type and subtype, then picking the item: three dropdowns in a row.
  local browseCard
  browseCard, offset = Cards.Create(left, L["Browse"])
  card = browseCard
  local third = (inner - 2 * Style.Layout.SPACING) / 3
  typeDropdown = CreateBrowseDropdown(card, third, GetTypeText, GenerateTypeMenu)
  typeDropdown:SetPoint("TOPLEFT", padding, -offset)
  subtypeDropdown = CreateBrowseDropdown(card, third, GetSubtypeText, GenerateSubtypeMenu)
  subtypeDropdown:SetPoint("LEFT", typeDropdown, "RIGHT", Style.Layout.SPACING, 0)
  itemDropdown = CreateBrowseDropdown(card, third, GetItemText, GenerateItemMenu)
  itemDropdown:SetPoint("LEFT", subtypeDropdown, "RIGHT", Style.Layout.SPACING, 0)
  -- The three share the search bar's width (the card's, less its padding) as the card is sized.
  card:SetScript("OnSizeChanged", function(_, width)
    local share = (width - 2 * padding - 2 * Style.Layout.SPACING) / 3
    typeDropdown:SetWidth(share)
    subtypeDropdown:SetWidth(share)
    itemDropdown:SetWidth(share)
  end)
  -- Only as tall as its row of dropdowns.
  card:SetHeight(offset + typeDropdown:GetHeight() + padding)

  -- The item chosen: in a bag slot, with its name, type and profession beside it, and under them
  -- the materials it needs, a line each; or a line asking for one.
  local chosenCard
  chosenCard, offset = Cards.Create(left, L["Selected Item"])
  card = chosenCard
  chosenItem = Cards.CreateItem(card, offset)
  chosenEmpty = Style:CreateSpellbookText(card, Spellbook.FONT_DETAIL)
  chosenEmpty:SetPoint("TOPLEFT", padding, -offset)
  chosenEmpty:SetPoint("RIGHT", -padding, 0)
  chosenEmpty:SetText(L["Search for an item or browse to choose one."])

  -- The agreement: who brings the materials, the commission, and a note.
  local agreementCard
  agreementCard, offset = Cards.Create(left, L["Agreement"])
  card = agreementCard
  -- As far under the card's title as the item chosen is under its own.
  offset = offset + metrics.CONTENT_GAP
  local label = AddLabel(card, L["Materials"], offset)
  customerBox = Style:CreateCheckbox(card, L["Client provided"])
  customerBox:SetPoint("LEFT", label, "LEFT", metrics.LABEL_WIDTH, 0)
  customerBox:SetScript("OnClick", function()
    SetCrafterMaterials(false)
  end)
  crafterBox = Style:CreateCheckbox(card, L["Crafter provided"])
  crafterBox:SetPoint("LEFT", customerBox, "LEFT", metrics.FORM_CHECK_COLUMN, 0)
  crafterBox:SetScript("OnClick", function()
    SetCrafterMaterials(true)
  end)
  offset = offset + metrics.FORM_ROW_HEIGHT

  -- The commission: gold, silver and copper, each with its coin.
  label = AddLabel(card, L["Commission"], offset)
  -- The commission's and note's boxes start where the ticks' art does: their own art reaches
  -- left of them, the ticks' starts inside theirs.
  local boxStart = metrics.LABEL_WIDTH + Style.Options.EDIT_BOX_ART_INSET + Style.Checkbox.ART_INSET
  -- The coins' boxes span the note's box under them.
  feeInput = Style:CreateMoneyInput(card, "Jukahama_WorkOrdersOrderFee", inner - boxStart)
  feeInput:SetPoint("LEFT", label, "LEFT", boxStart, 0)
  plusCostText = Style:CreateSpellbookText(card, Spellbook.FONT_DETAIL)
  -- The coins' boxes fill the row, so the note sits at the card's top right, by its title.
  plusCostText:SetPoint("TOPRIGHT", card, "TOPRIGHT", -padding, -padding)
  plusCostText:SetText(L["+ materials' cost"])
  offset = offset + metrics.FORM_ROW_HEIGHT

  label = AddLabel(card, L["Note"], offset)
  noteBox = Style:CreateEditBox(card, inner - boxStart)
  noteBox:SetPoint("LEFT", label, "LEFT", boxStart, 0)
  noteBox:SetMaxBytes(Protocol.MAX_NOTE_BYTES)

  -- At the page's foot: a large Post button in its middle, and the faction's wax seal in the
  -- page's bottom-left corner.
  postButton = Style:CreateButton(left, L["Post Work Order"])
  postButton:SetSize(metrics.POST_BUTTON_WIDTH, metrics.POST_BUTTON_HEIGHT)
  postButton:SetNormalFontObject(metrics.POST_BUTTON_FONT)
  postButton:SetHighlightFontObject(metrics.POST_BUTTON_FONT)
  postButton:SetDisabledFontObject(metrics.POST_BUTTON_DISABLED_FONT)
  -- In the page's middle, level with the seal's centre.
  postButton:SetPoint("CENTER", left, "BOTTOM", 0, metrics.SEAL_SIZE / 2)
  postButton:SetScript("OnClick", OnPostClick)
  seal, sealStamp = Cards.CreateSeal(left, "BOTTOMLEFT")

  -- Searching, browsing and the agreement under the heading, at their own heights; the item
  -- chosen fills the room down to just above the seal.
  local cardGap = metrics.FORM_CARD_GAP
  searchCard:SetPoint("TOPLEFT", line, "BOTTOMLEFT", 0, -cardGap)
  browseCard:SetPoint("TOPLEFT", searchCard, "BOTTOMLEFT", 0, -cardGap)
  agreementCard:SetPoint("TOPLEFT", browseCard, "BOTTOMLEFT", 0, -cardGap)
  chosenCard:SetPoint("TOPLEFT", agreementCard, "BOTTOMLEFT", 0, -cardGap)
  chosenCard:SetPoint("BOTTOM", left, "BOTTOM", 0, metrics.SEAL_SIZE + cardGap)
  for _, formCard in ipairs({ searchCard, browseCard, chosenCard, agreementCard }) do
    formCard:SetPoint("RIGHT", left, "RIGHT")
  end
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
  -- Again, so material names that were still loading show.
  ShowChosen()
end

-- Fills the page as it shows (the window's first update).
function PostPage:Show()
  -- A fresh form: the seal waits for the next work order posted.
  seal:Hide()
  SetCrafterMaterials(isCrafterMaterials)
  ShowChosen()
  self:Refresh()
end
