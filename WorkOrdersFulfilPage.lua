local addonName, ns = ...
local Jukahama = Jukahama

local L = Jukahama.L
local Protocol = ns.Protocol
local Style = Jukahama.Style
local Spellbook = Style.Spellbook
local Cards = ns.Cards

-- The book's two browsing pages, made from one pattern: fulfilling work orders (crafters take the
-- orders of the players online) and finding services (customers find the crafters online and the
-- recipes they know). On the left, the posts of that kind, searched (a service also by the names
-- of its known recipes) and filtered by profession; on the right, the chosen post in full on
-- cards: its item (in a bag slot, with an order's materials), its agreement (poster, materials,
-- note, then the client's offer and for an order the crafter's own: the commission accepted, or
-- their own price), and for a service its known recipes; with a button to whisper its poster,
-- and for an order the faction's wax seal in the page's bottom-right corner (stamped as an offer
-- is sent); the cards sit under the page's heading (Request, Service). A work order agreed with
-- another crafter is not listed. The player's own posts of the page's kind are listed too, marked
-- as theirs, so they see them as others do.
ns.Pages = ns.Pages or {}

-- The services' fee ranges the filter offers, in copper (each from min to max, both kept; none
-- for no bound): any fee, free, and from under a gold to over fifty.
local COPPER_PER_GOLD = 10000
local FEE_RANGES = {
  { label = L["Any fee"] },
  { label = L["Free"], max = 0 },
  { label = L["Under 1 gold"], min = 1, max = COPPER_PER_GOLD - 1 },
  { label = L["1 to 10 gold"], min = COPPER_PER_GOLD, max = 10 * COPPER_PER_GOLD },
  { label = L["10 to 50 gold"], min = 10 * COPPER_PER_GOLD + 1, max = 50 * COPPER_PER_GOLD },
  { label = L["Over 50 gold"], min = 50 * COPPER_PER_GOLD + 1 },
}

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

-- Post -> its known recipes' names in lower case ({ recipe, name } each), worked out once per
-- post for searching (kept here, not on the post: the player's own posts are saved data).
local knownNames = setmetatable({}, { __mode = "k" })

-- Returns a post's known recipes (a list of recipe IDs): another's as it came, the player's own
-- from what they know; nil when none were shared.
local function GetKnownList(post, isOwn)
  if not isOwn then
    return post.known
  end
  local known = ns.Board:GetKnown(post.profession)
  if not known then
    return nil
  end
  local list = {}
  for recipe in pairs(known) do
    list[#list + 1] = recipe
  end
  return list
end

-- Returns a service's known recipes with their names in lower case, for searching.
local function GetKnownNames(post, isOwn)
  local names = knownNames[post]
  if not names then
    names = {}
    for _, recipe in ipairs(GetKnownList(post, isOwn) or {}) do
      local recipeName = ns.GetRecipeLook(recipe)
      if recipeName then
        names[#names + 1] = { recipe = recipe, name = recipeName:lower() }
      end
    end
    knownNames[post] = names
  end
  return names
end

-- Searches a post for text (lower case; "" for no search). Returns whether it is found, and for
-- a service found by its recipes alone, those recipes (recipe -> true) and how many: a service is
-- found by its profession's name (all of it) or by the known recipes whose names hold the text;
-- an order by its recipe's name or its profession's.
local function SearchPost(post, isOwn, text)
  if text == "" then
    return true
  end
  local professionName = (ns.PROFESSION_NAMES[post.profession] or ""):lower()
  if professionName:find(text, 1, true) then
    return true
  end
  if post.kind ~= Protocol.SERVICE then
    return ns.GetPostName(post):lower():find(text, 1, true) ~= nil
  end
  local matches, count = {}, 0
  for _, known in ipairs(GetKnownNames(post, isOwn)) do
    if known.name:find(text, 1, true) then
      matches[known.recipe] = true
      count = count + 1
    end
  end
  return count > 0, count > 0 and matches or nil, count
end

-- Returns a service's known recipes as list rows, by name (only those of matches, recipe ->
-- true, when given: the ones a search found).
local function GetRecipeRows(post, isOwn, matches)
  local rows = {}
  for _, recipe in ipairs(GetKnownList(post, isOwn) or {}) do
    if not matches or matches[recipe] then
      local name, icon = ns.GetRecipeLook(recipe)
      rows[#rows + 1] = { icon = icon, text = name or L["Recipe %d"]:format(recipe) }
    end
  end
  table.sort(rows, function(a, b)
    return a.text < b.text
  end)
  return rows
end

-- Fills a pooled row of the detail's list: an icon and a line, in the book's ink.
local function InitializeDetailRow(row, entry)
  local metrics = Style.WorkOrders
  if not row.label then
    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(metrics.RECIPE_ICON_SIZE, metrics.RECIPE_ICON_SIZE)
    row.icon:SetPoint("LEFT")
    row.label = Style:CreateSpellbookText(row, Spellbook.FONT_DETAIL)
    row.label:SetPoint("LEFT", row.icon, "RIGHT", Style.Layout.SPACING, 0)
    row.label:SetPoint("RIGHT")
    row.label:SetWordWrap(false)
  end
  row.icon:SetTexture(entry.icon)
  row.label:SetText(entry.text)
end

-- Makes a browsing page for one kind of post. texts: the tab's title, the list's heading, the
-- search box's hint, and the line shown while no post is chosen; isOwnProfessionsOnly: shows only
-- posts (and filter ticks) of the professions the player has learned.
local function CreateBrowsePage(kind, texts, isOwnProfessionsOnly)
  local page = { title = texts.title }
  local search, postList, emptyText, noPostsText, filterDropdown, refreshButton
  local detail = {}
  local isOrders = kind == Protocol.ORDER
  -- Defined with the cards, used as each post shows: lays the agreement's cards out for the post.
  local FitAgreementCard
  -- The chosen post, by its poster and ID, and whether it is the player's own; and the search's
  -- text (lower case) as last listed.
  local chosenSender, chosenID, isChosenOwn
  local searchText = ""
  -- The professions the filter hides (skill line -> true; none at first), this session; for
  -- services, also the fee range shown (an index of FEE_RANGES) and whose materials.
  local hiddenProfessions = {}
  local feeRange = 1
  local materialsShown = { customer = true, crafter = true }

  -- True when the player knows the recipe an order asks for, so they can fulfil it.
  local function CanCraft(post)
    local known = ns.Board:GetKnown(post.profession)
    return known ~= nil and known[post.recipe] == true
  end

  -- True when a service's fee and materials pass the filter (an order always does).
  local function PassesServiceFilter(post)
    if kind ~= Protocol.SERVICE then
      return true
    end
    local range = FEE_RANGES[feeRange]
    if range.min and post.fee < range.min or range.max and post.fee > range.max then
      return false
    end
    local isCustomer, isCrafter = Protocol.ReadMaterials(post.materials)
    return materialsShown.customer and isCustomer or materialsShown.crafter and isCrafter
  end

  -- True when the page lists a profession: of the player's own where it shows only those
  -- (learned), and none of gathering or Fishing for services (no services are offered for them).
  local function IsListed(profession, learned)
    if kind == Protocol.SERVICE and ns.NO_SERVICE_PROFESSIONS[profession] then
      return false
    end
    return not learned or learned[profession] == true
  end

  -- Returns the chosen post while its poster is still on the board, else nil.
  local function GetChosenPost()
    if isChosenOwn then
      return ns.Board:GetOwnPost(chosenID)
    end
    return chosenSender and ns.Board:GetPost(chosenSender, chosenID)
  end

  -- Returns where the player's offer for the chosen work order stands: "agreed" (its poster
  -- accepted it, or it is agreed with the player), "taken" (agreed with another crafter), "sent",
  -- "declined", or nil before any offer; and the offer ({ fee, state }), if any.
  local function GetDealState(post)
    local offer = ns.Board:GetSentOffer(chosenSender, chosenID)
    if post.taker then
      return ns.Comms:IsPlayer(post.taker) and "agreed" or "taken", offer
    end
    return offer and offer.state, offer
  end

  -- Shows where the player's offer for a work order stands (under their offer), and lets them
  -- offer while it is open.
  local function ShowOffer(post)
    local state, offer = GetDealState(post)
    local poster = Ambiguate(chosenSender, "none")
    local fee = Style:FormatMoneyFull(offer and offer.fee or post.fee)
    -- Nothing to say before any offer: the buttons under the cards say it.
    local text = ""
    if state == "agreed" and not offer then
      -- After a reload, or agreed before this session: the price offered is not known here.
      text = L["%s accepted your offer. Trade them the item; the work order closes once they "
        .. "have it."]:format(poster)
    elseif state == "agreed" then
      text = L["%s accepted your offer of %s. Trade them the item; the work order closes once "
        .. "they have it."]:format(poster, fee)
    elseif state == "taken" then
      text = L["%s agreed this work order with another crafter."]:format(poster)
    elseif state == "sent" then
      text = L["Offer sent: %s. Waiting for %s to answer."]:format(fee, poster)
    elseif state == "declined" then
      text = L["%s declined your offer of %s. You can offer again."]:format(poster, fee)
    end
    detail.offerStatus:SetText(text)
    local canOffer = state ~= "agreed" and state ~= "taken"
    detail.acceptButton:SetEnabled(canOffer)
    detail.offerButton:SetEnabled(canOffer)
  end

  -- Shows the chosen post on the right page, or a line asking to choose one.
  local function ShowDetail()
    local post = GetChosenPost()
    detail.frame:SetShown(post ~= nil)
    emptyText:SetShown(post == nil)
    if not post then
      return
    end
    local known = GetKnownList(post, isChosenOwn)
    local professionName = ns.PROFESSION_NAMES[post.profession] or ""
    -- The item: an order's in its slot with its materials; a service's recipe, or its whole
    -- profession, with how many recipes it knows.
    if isOrders then
      detail.item:ShowRecipe(post.recipe, professionName)
    else
      detail.item:ShowLines(ns.GetPostIcon(post), ns.GetPostName(post, known and #known),
        professionName, known and L["%d recipes"]:format(#known) or L["Recipes not shared"])
    end
    detail.itemCard:SetHeight(detail.item:GetFittedHeight())
    -- The agreement: who posted it, who brings the materials, the note, and the fee.
    local values = detail.values
    values.poster:SetText(isChosenOwn and L["You"] or Ambiguate(chosenSender, "none"))
    values.materials:SetText(ns.GetMaterialsShortText(post))
    values.fee:SetText(ns.GetFeeText(post))
    values.note:SetText(post.note ~= "" and post.note or L["None"])
    if isOrders then
      -- One's own work order takes no offer, but while testing (/juka orders self).
      local canOffer = not isChosenOwn or ns.allowSelfOffers
      if canOffer then
        ShowOffer(post)
      end
      FitAgreementCard(canOffer)
      -- The seal always sits in the page's corner (a faction with one); an offer stamps it.
      if detail.seal:GetTexture() then
        detail.seal:Show()
      end
    else
      -- While a search found the service by some of its recipes, only those are listed.
      local _, matches = SearchPost(post, isChosenOwn, searchText)
      local rows = GetRecipeRows(post, isChosenOwn, matches)
      detail.listCard.heading:SetText(not known and L["Recipes provided: not shared"]
        or matches and L["Recipes provided (%d/%d)"]:format(#rows, #known)
        or L["Recipes provided (%d)"]:format(#rows))
      Style:SetListEntries(detail.list, rows)
      FitAgreementCard(false)
    end
    -- No one to whisper or offer to about one's own post.
    detail.whisper:SetShown(not isChosenOwn)
    detail.ownText:SetShown(isChosenOwn == true)
    detail.whisper:SetText(L["Whisper %s"]:format(Ambiguate(chosenSender, "none")))
  end

  -- Marks the chosen post's row.
  local function UpdateHighlight(row)
    Style:SetRowSelected(row, row.entry ~= nil and row.entry.sender == chosenSender
      and row.entry.post.id == chosenID and row.entry.isOwn == isChosenOwn)
  end

  -- Chooses a clicked post.
  local function OnPostClick(row)
    chosenSender, chosenID, isChosenOwn = row.entry.sender, row.entry.post.id, row.entry.isOwn
    postList:ForEachFrame(UpdateHighlight)
    -- The price box starts at the order's own commission, or the price the player offered.
    if isOrders then
      local offer = ns.Board:GetSentOffer(chosenSender, chosenID)
      MoneyInputFrame_SetCopper(detail.feeInput, offer and offer.fee or row.entry.post.fee)
    end
    ShowDetail()
  end

  -- Fills a pooled row: a spellbook entry whose first line is its title (a service's profession,
  -- an order's recipe) with a smaller, lighter word after it (how many recipes the service knows,
  -- the order's profession), and whose second line is the poster, who brings the materials, and
  -- the fee.
  local function InitializePostRow(row, entry)
    local metrics = Style.WorkOrders
    if not row.isSetUp then
      row.isSetUp = true
      row:RegisterForClicks("LeftButtonUp")
      row:SetScript("OnClick", OnPostClick)
      Style:SetUpRowHighlight(row)
    end
    row.entry = entry
    local post = entry.post
    Style:SetSpellbookEntry(row, ns.GetPostIcon(post), entry.title,
      L["%s, %s"]:format(entry.isOwn and L["You"] or Ambiguate(entry.sender, "none"),
        ns.GetFeeLine(post)), true)
    if not row.aside then
      row.aside = row:CreateFontString(nil, "ARTWORK", metrics.ROW_ASIDE_FONT)
      row.aside:SetTextColor(unpack(metrics.ROW_ASIDE_COLOR))
      row.aside:SetWordWrap(false)
    end
    -- Just after the title's own text (the title's frame reaches the row's right edge).
    row.aside:ClearAllPoints()
    row.aside:SetPoint("BOTTOMLEFT", row.name, "BOTTOMLEFT",
      row.name:GetStringWidth() + Style.Layout.SPACING, 0)
    row.aside:SetText(entry.aside)
    UpdateHighlight(row)
  end

  -- Lists the posts of this kind the filter and search let through, each an entry of its own.
  function page:Refresh()
    local entries = {}
    local text = search:GetText():lower()
    searchText = text
    local learned = isOwnProfessionsOnly and ns.GetPlayerProfessions()
    -- Adds a post when the filter and search let it through.
    local function Consider(sender, post, isOwn)
      -- A work order agreed with another crafter is no longer open to them.
      if post.kind == kind and not hiddenProfessions[post.profession]
          and (isOwn or not post.taker or ns.Comms:IsPlayer(post.taker))
          and IsListed(post.profession, learned) and PassesServiceFilter(post)
          and (not isOwnProfessionsOnly or CanCraft(post)) then
        local isFound, matches, matchCount = SearchPost(post, isOwn, text)
        if isFound then
          local known = GetKnownList(post, isOwn)
          local name = ns.GetPostName(post, known and #known)
          -- A service shows its profession and how many recipes it knows (of those, how many the
          -- search found); an order its recipe and profession.
          local professionName = ns.PROFESSION_NAMES[post.profession] or ""
          local title, aside = name, professionName
          if post.kind == Protocol.SERVICE then
            title = professionName
            aside = matches and L["%d of %d recipes"]:format(matchCount, #known)
              or known and L["%d recipes"]:format(#known) or ""
          end
          entries[#entries + 1] = { sender = sender, post = post, name = name, isOwn = isOwn,
            title = title, aside = aside }
        end
      end
    end
    ns.Board:ForEachPost(Consider)
    local playerKey = ns.GetPlayerKey()
    for _, post in ipairs(ns.Board:GetOwnPosts()) do
      Consider(playerKey, post, true)
    end
    table.sort(entries, function(a, b)
      return a.name < b.name
    end)
    Style:SetListEntries(postList, entries)
    noPostsText:SetShown(#entries == 0)
    ShowDetail()
  end

  -- Returns the filter's text: every profession, or how many of them are shown.
  local function GetFilterText()
    local learned = isOwnProfessionsOnly and ns.GetPlayerProfessions()
    local total, shown = 0, 0
    for profession in pairs(ns.PROFESSIONS) do
      if IsListed(profession, learned) then
        total = total + 1
        shown = shown + (hiddenProfessions[profession] and 0 or 1)
      end
    end
    return shown == total and L["All professions"]
      or L["%d of %d professions"]:format(shown, total)
  end

  -- Returns the fee dropdown's text: the range chosen.
  local function GetFeeText()
    return FEE_RANGES[feeRange].label
  end

  -- Returns the materials dropdown's text: whose materials are shown.
  local function GetMaterialsFilterText()
    if materialsShown.customer and materialsShown.crafter then
      return L["Any materials"]
    end
    return materialsShown.customer and L["Customer provided"]
      or materialsShown.crafter and L["Crafter provided"] or L["No materials"]
  end

  -- The filter menu: a tick per profession shown, and ticking them all or none at once.
  local function IsProfessionShown(profession)
    return not hiddenProfessions[profession]
  end
  local function ToggleProfession(profession)
    hiddenProfessions[profession] = not hiddenProfessions[profession] or nil
    page:Refresh()
  end
  -- The fee range and materials choices (services only).
  local function IsFeeRange(index) return feeRange == index end
  local function SelectFeeRange(index)
    feeRange = index
    page:Refresh()
  end
  local function IsMaterialsShown(key) return materialsShown[key] end
  local function ToggleMaterials(key)
    materialsShown[key] = not materialsShown[key]
    page:Refresh()
  end

  -- Adds the profession ticks, with ticking them all or none at once, to a menu.
  local function AddProfessionChoices(root)
    root:CreateButton(L["Show all"], function()
      wipe(hiddenProfessions)
      page:Refresh()
      -- The menu closes with the click; its text follows the ticks.
      C_Timer.After(0, page.UpdateFilterText)
    end)
    root:CreateButton(L["Hide all"], function()
      for profession in pairs(ns.PROFESSIONS) do
        hiddenProfessions[profession] = true
      end
      page:Refresh()
      C_Timer.After(0, page.UpdateFilterText)
    end)
    root:CreateDivider()
    local learned = isOwnProfessionsOnly and ns.GetPlayerProfessions()
    for _, profession in ipairs(GetProfessionsByName()) do
      if IsListed(profession, learned) then
        root:CreateCheckbox(ns.PROFESSION_NAMES[profession], IsProfessionShown, ToggleProfession,
          profession)
      end
    end
  end

  -- The menus: the profession ticks, and for services the fee range and whose materials.
  local function GenerateFilterMenu(_, root)
    AddProfessionChoices(root)
  end
  local function GenerateFeeMenu(_, root)
    for index, range in ipairs(FEE_RANGES) do
      root:CreateRadio(range.label, IsFeeRange, SelectFeeRange, index)
    end
  end
  local function GenerateMaterialsMenu(_, root)
    root:CreateCheckbox(L["Customer provided"], IsMaterialsShown, ToggleMaterials, "customer")
    root:CreateCheckbox(L["Crafter provided"], IsMaterialsShown, ToggleMaterials, "crafter")
  end

  -- Makes one of the services' filter dropdowns, with its text and menu.
  local function CreateFilterDropdown(left, readText, generator)
    local dropdown = Style:CreateDropdown(left, Style.WorkOrders.SERVICE_FILTER_WIDTH)
    dropdown:SetSelectionText(readText)
    dropdown:SetDefaultText(readText())
    dropdown:SetupMenu(generator)
    return dropdown
  end

  -- Opens a whisper to the chosen post's poster; the player writes it.
  local function OnWhisperClick()
    if chosenSender then
      ChatFrameUtil.SendTell(Ambiguate(chosenSender, "none"))
    end
  end

  -- Offers to craft the chosen work order for a fee, and presses the seal on the page.
  local function SendOffer(fee)
    local post = GetChosenPost()
    if not post or isChosenOwn and not ns.allowSelfOffers then
      return
    end
    ns.Comms:SendOffer(chosenSender, chosenID, math.min(fee, Protocol.MAX_FEE))
    Cards.Stamp(detail.seal, detail.sealStamp)
  end

  local function OnAcceptClick()
    local post = GetChosenPost()
    if post then
      SendOffer(post.fee)
    end
  end

  local function OnOfferClick()
    SendOffer(MoneyInputFrame_GetCopper(detail.feeInput))
  end

  -- Places a region at a height down a card, from its left padding to its right (right: false
  -- for a label or a button, which keeps its width).
  local function PlaceInCard(card, region, offset, isToRight)
    local padding = Style.WorkOrders.FORM_CARD_PADDING
    region:ClearAllPoints()
    region:SetPoint("TOPLEFT", card, "TOPLEFT", padding, -offset)
    if isToRight then
      region:SetPoint("RIGHT", card, "RIGHT", -padding, 0)
    end
  end

  -- Adds a label to a card (placed by FitAgreementCard); returns it.
  local function AddAgreementLabel(parent, text)
    local label = Style:CreateSpellbookText(parent, Spellbook.FONT_DETAIL)
    label:SetWidth(Style.WorkOrders.LABEL_WIDTH)
    label:SetText(text)
    return label
  end

  -- Adds a label and its value beside it to the agreement's card; returns both.
  local function AddAgreementRow(parent, text)
    local metrics = Style.WorkOrders
    local label = AddAgreementLabel(parent, text)
    local value = Style:CreateSpellbookText(parent, Spellbook.FONT_DETAIL)
    value:SetPoint("TOPLEFT", label, "TOPRIGHT")
    value:SetPoint("RIGHT", detail.agreementCard, "RIGHT", -metrics.FORM_CARD_PADDING, 0)
    return label, value
  end

  -- Adds a button to a card (placed by FitAgreementCard), as wide as the Whisper button.
  local function AddCardButton(card, text, onClick)
    local button = Style:CreateButton(card, text)
    button:SetWidth(Style.WorkOrders.WHISPER_BUTTON_WIDTH)
    button:SetScript("OnClick", onClick)
    return button
  end

  -- Builds the agreement's card: who posted it, whose materials and the note; then the client's
  -- offer (the commission; a service's fee) and, for a work order, the button accepting it.
  -- Laid out as each post shows (FitAgreementCard).
  local function CreateAgreementCard(frame)
    local metrics = Style.WorkOrders
    local card = Cards.Create(frame, L["Agreement"])
    detail.agreementCard = card
    local labels, values = {}, {}
    detail.labels, detail.values = labels, values
    for _, row in ipairs({ { "poster", L["Posted by"] }, { "materials", L["Materials"] },
        { "note", L["Note"] }, { "fee", isOrders and L["Client offer"] or L["Fee"] } }) do
      labels[row[1]], values[row[1]] = AddAgreementRow(card, row[2])
    end
    values.poster:SetWordWrap(false)
    values.note:SetMaxLines(metrics.DETAIL_NOTE_LINES)
    if isOrders then
      detail.acceptButton = AddCardButton(card, L["Accept commission"], OnAcceptClick)
    end
    return card
  end

  -- Builds a work order's counter offer card: the player's own price, the button offering it,
  -- and where their offer stands (hidden together on their own work order).
  local function CreateCounterCard(frame)
    local metrics = Style.WorkOrders
    local padding = metrics.FORM_CARD_PADDING
    local card = Cards.Create(frame, L["Counter offer"])
    detail.counterCard = card
    detail.labels.price = AddAgreementLabel(card, L["Your offer"])
    local boxStart = metrics.LABEL_WIDTH + Style.Options.EDIT_BOX_ART_INSET
    detail.feeInput = Style:CreateMoneyInput(card, "Jukahama_WorkOrdersOfferFee")
    detail.feeInput:SetPoint("LEFT", detail.labels.price, "LEFT", boxStart, 0)
    -- The price boxes reach the card's right edge, following its width.
    card:SetScript("OnSizeChanged", function(_, width)
      Style:SetMoneyInputWidth(detail.feeInput, width - 2 * padding - boxStart)
    end)
    detail.offerButton = AddCardButton(card, L["Respond with offer"], OnOfferClick)
    detail.offerStatus = Style:CreateSpellbookText(card, Spellbook.FONT_DETAIL)
    return card
  end

  -- Lays the cards out down their rows: the agreement's note as many lines as it takes, a gap
  -- before the client's offer, and the accept button and the counter offer card (its state only
  -- once there is one) only where the player can offer; Whisper centred in the space under the
  -- last card shown, in line with the cards' buttons.
  function FitAgreementCard(canOffer)
    local metrics = Style.WorkOrders
    local labels, values = detail.labels, detail.values
    local row = metrics.DETAIL_ROW_HEIGHT
    local top = metrics.FORM_CARD_PADDING + metrics.FORM_CARD_TITLE_HEIGHT + metrics.CONTENT_GAP
    local card = detail.agreementCard
    local offset = top
    for _, key in ipairs({ "poster", "materials", "note" }) do
      PlaceInCard(card, labels[key], offset)
      offset = offset + (key == "note"
        and math.max(row, values.note:GetStringHeight() + metrics.CHOSEN_LINE_GAP) or row)
    end
    offset = offset + metrics.DETAIL_SECTION_GAP
    PlaceInCard(card, labels.fee, offset)
    offset = offset + row
    if not isOrders then
      card:SetHeight(offset + metrics.CONTENT_GAP + metrics.FORM_CARD_PADDING)
      return
    end
    detail.acceptButton:SetShown(canOffer == true)
    detail.counterCard:SetShown(canOffer == true)
    if canOffer then
      offset = offset + metrics.CONTENT_GAP
      PlaceInCard(card, detail.acceptButton, offset)
      offset = offset + Style.Button.HEIGHT
    end
    card:SetHeight(offset + metrics.CONTENT_GAP + metrics.FORM_CARD_PADDING)
    local last = card
    if canOffer then
      last = detail.counterCard
      -- The price boxes are taller than a line: their row takes a form row, the label centred.
      offset = top + (metrics.FORM_ROW_HEIGHT - row) / 2
      PlaceInCard(last, labels.price, offset)
      offset = top + metrics.FORM_ROW_HEIGHT + metrics.CONTENT_GAP
      PlaceInCard(last, detail.offerButton, offset)
      offset = offset + Style.Button.HEIGHT
      local status = detail.offerStatus
      if status:GetText() and status:GetText() ~= "" then
        offset = offset + metrics.CONTENT_GAP
        PlaceInCard(last, status, offset, true)
        offset = offset + status:GetStringHeight()
      end
      last:SetHeight(offset + metrics.CONTENT_GAP + metrics.FORM_CARD_PADDING)
    end
    detail.whisperSpace:SetPoint("TOPLEFT", last, "BOTTOMLEFT")
  end

  -- Builds a service's recipes card: the crafter's known recipes in a list filling it.
  local function CreateRecipesCard(frame)
    local metrics = Style.WorkOrders
    local padding = metrics.FORM_CARD_PADDING
    local card, offset = Cards.Create(frame, L["Recipes provided"])
    local view
    detail.list, view = Style:CreateScrollList(card, metrics.RECIPE_ROW_HEIGHT)
    detail.list:SetPoint("TOPLEFT", padding, -(offset + metrics.CONTENT_GAP))
    detail.list:SetPoint("BOTTOMRIGHT", -(padding + Style.Layout.SCROLLBAR_GAP), padding)
    view:SetElementInitializer("Frame", InitializeDetailRow)
    detail.listCard = card
    return card
  end

  -- Builds the right page's detail: the item's card and the agreement's, then an order's counter
  -- offer card or a service's recipes card, under one another; for an order the Whisper button
  -- under the cards and the faction's wax seal in the bottom-right corner; for a service the
  -- Whisper button at the page's foot.
  local function CreateDetail(right, below)
    local metrics = Style.WorkOrders
    local frame = CreateFrame("Frame", nil, right)
    frame:SetAllPoints()
    detail.frame = frame
    local itemCard, offset = Cards.Create(frame, isOrders and L["Work order"] or L["Service"])
    -- As tall as what it shows (ShowDetail), so the cards under it get the rest.
    detail.itemCard = itemCard
    detail.item = Cards.CreateItem(itemCard, offset)
    local agreementCard = CreateAgreementCard(frame)
    -- Under them a work order's counter offer, or a service's recipes.
    local lastCard = isOrders and CreateCounterCard(frame) or CreateRecipesCard(frame)
    local cardGap = metrics.FORM_CARD_GAP
    itemCard:SetPoint("TOPLEFT", below, "BOTTOMLEFT", 0, -cardGap)
    agreementCard:SetPoint("TOPLEFT", itemCard, "BOTTOMLEFT", 0, -cardGap)
    itemCard:SetPoint("RIGHT", frame, "RIGHT")
    agreementCard:SetPoint("RIGHT", frame, "RIGHT")
    lastCard:SetPoint("TOPLEFT", agreementCard, "BOTTOMLEFT", 0, -cardGap)
    lastCard:SetPoint("RIGHT", frame, "RIGHT")

    -- Talking it over with its poster: for an order in the space under the cards (its top set by
    -- FitAgreementCard); for a service in the corner, the recipes reaching down to it.
    local whisper = Style:CreateButton(frame, L["Whisper"])
    whisper:SetWidth(metrics.WHISPER_BUTTON_WIDTH)
    if isOrders then
      detail.whisperSpace = CreateFrame("Frame", nil, frame)
      detail.whisperSpace:SetPoint("BOTTOMRIGHT")
      whisper:SetPoint("LEFT", detail.whisperSpace, "LEFT", metrics.FORM_CARD_PADDING, 0)
    else
      whisper:SetPoint("BOTTOMLEFT")
      lastCard:SetPoint("BOTTOM", whisper, "TOP", 0, cardGap)
    end
    whisper:SetScript("OnClick", OnWhisperClick)
    detail.whisper = whisper
    detail.ownText = Style:CreateSpellbookText(frame, Spellbook.FONT_DETAIL)
    detail.ownText:SetPoint("LEFT", whisper, "LEFT")
    detail.ownText:SetText(L["This is your post: others see it like this."])
    if isOrders then
      detail.seal, detail.sealStamp = Cards.CreateSeal(frame, "BOTTOMRIGHT")
    end
  end

  -- Enables the refresh button once the last refresh is far enough behind (both browsing pages
  -- share it), checking again when that will be.
  local function UpdateRefreshButton()
    local wait = ns.Comms:GetRefreshWait()
    refreshButton:SetEnabled(wait == 0)
    if wait > 0 then
      C_Timer.After(wait, UpdateRefreshButton)
    end
  end

  -- Asks everyone online for their posts again.
  local function OnRefreshClick()
    ns.Comms:Refresh()
    UpdateRefreshButton()
  end

  -- Builds the page's two halves.
  function page:Create(frame)
    local left, right = Style:CreateSpellbookPages(frame)
    local heading, line = Style:AddSpellbookHeading(left, texts.heading)
    local listRight = -Style.Layout.SCROLLBAR_GAP + Spellbook.SCROLLBAR_SHIFT
    -- What the search sits under: the heading's line, or for services the filters' row.
    local above = line
    if kind == Protocol.SERVICE then
      -- Services: three dropdowns in a row above the search (professions, fee, materials).
      filterDropdown = CreateFilterDropdown(left, GetFilterText, GenerateFilterMenu)
      filterDropdown:SetPoint("TOPLEFT", line, "BOTTOMLEFT", 0, -Spellbook.HEADING_GAP)
      local feeDropdown = CreateFilterDropdown(left, GetFeeText, GenerateFeeMenu)
      feeDropdown:SetPoint("LEFT", filterDropdown, "RIGHT", Style.Layout.SPACING, 0)
      local materialsDropdown = CreateFilterDropdown(left, GetMaterialsFilterText,
        GenerateMaterialsMenu)
      materialsDropdown:SetPoint("LEFT", feeDropdown, "RIGHT", Style.Layout.SPACING, 0)
      above = filterDropdown
    else
      -- On the page's corner: the heading's line hangs from its title, so anchoring the menu to
      -- that line would make a loop.
      filterDropdown = Style:CreateDropdown(left, Style.WorkOrders.FILTER_WIDTH)
      filterDropdown:SetPoint("TOPRIGHT")
      filterDropdown:SetSelectionText(GetFilterText)
      filterDropdown:SetDefaultText(L["No professions"])
      filterDropdown:SetupMenu(GenerateFilterMenu)
      heading:SetPoint("RIGHT", filterDropdown, "LEFT", -Style.Layout.SPACING, 0)
    end
    search = Style:CreateSearchBox(left)
    search:SetPoint("TOPLEFT", above, "BOTTOMLEFT", Style.Toolbar.SEARCH_INSET,
      -Spellbook.HEADING_GAP)
    -- The refresh button right of the search, at the list's right edge.
    local refreshSize = Style.WorkOrders.REFRESH_SIZE
    search:SetPoint("RIGHT", left, "RIGHT", listRight - refreshSize - Style.Layout.SPACING, 0)
    refreshButton = CreateFrame("Button", nil, left, Style.Templates.REFRESH_BUTTON)
    refreshButton:SetSize(refreshSize, refreshSize)
    refreshButton:SetPoint("LEFT", search, "RIGHT", Style.Layout.SPACING, 0)
    refreshButton:SetScript("OnClick", OnRefreshClick)
    refreshButton:HookScript("OnEnter", function(button)
      GameTooltip:SetOwner(button, "ANCHOR_RIGHT")
      GameTooltip_SetTitle(GameTooltip, L["Refresh"])
      GameTooltip_AddNormalLine(GameTooltip, L["Asks everyone online for their posts again. "
        .. "It can be used once every %d seconds."]:format(ns.Comms.REFRESH_SECONDS), true)
      GameTooltip:Show()
    end)
    refreshButton:HookScript("OnLeave", GameTooltip_Hide)
    search.Instructions:SetText(texts.searchHint)
    search:HookScript("OnTextChanged", function()
      page:Refresh()
    end)
    local view
    postList, view = Style:CreateScrollList(left, Spellbook.ENTRY_HEIGHT)
    postList:SetPoint("TOPLEFT", search, "BOTTOMLEFT", -Style.Toolbar.SEARCH_INSET,
      -Spellbook.HEADING_GAP)
    postList:SetPoint("BOTTOMRIGHT", listRight, 0)
    view:SetElementInitializer("Button", InitializePostRow)
    noPostsText = Style:CreateSpellbookText(left, Spellbook.FONT_DETAIL)
    noPostsText:SetPoint("TOPLEFT", postList, "TOPLEFT")
    noPostsText:SetPoint("RIGHT", postList, "RIGHT")
    noPostsText:SetText(texts.noPosts)

    -- The right page's heading, the chosen post's cards under it.
    local _, detailLine = Style:AddSpellbookHeading(right, texts.detailHeading)
    CreateDetail(right, detailLine)
    emptyText = Style:CreateSpellbookText(right, Spellbook.FONT_NAME)
    emptyText:SetPoint("TOPLEFT", detailLine, "BOTTOMLEFT", 0, -Spellbook.HEADING_GAP)
    emptyText:SetPoint("RIGHT")
    emptyText:SetText(texts.empty)
  end

  -- Writes the filter's text again (Show all, Hide all, or a profession learned since), once the
  -- dropdown shows and no menu of its is open.
  function page.UpdateFilterText()
    if filterDropdown:IsVisible() and not filterDropdown:IsMenuOpen() then
      filterDropdown:GenerateMenu()
    end
  end

  -- Fills the page as it shows (the window's first update).
  function page:Show()
    self:Refresh()
    UpdateRefreshButton()
    self.UpdateFilterText()
  end

  return page
end

ns.Pages.fulfil = CreateBrowsePage(Protocol.ORDER, { title = L["Fulfil work orders"],
  heading = L["Work orders"], detailHeading = L["Request"], searchHint = L["Search work orders"],
  empty = L["Choose a work order on the left page to see it in full."],
  noPosts = L["No work orders you can craft from players online."] }, true)
ns.Pages.find = CreateBrowsePage(Protocol.SERVICE, { title = L["Find services"],
  heading = L["Find services"], detailHeading = L["Service"],
  searchHint = L["Search services and their recipes"],
  empty = L["Choose a service on the left page to see the crafter's recipes."],
  noPosts = L["No services from players online."] })
