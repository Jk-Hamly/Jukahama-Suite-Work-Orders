local addonName, ns = ...
local Jukahama = Jukahama

local L = Jukahama.L
local Protocol = ns.Protocol
local Style = Jukahama.Style
local Spellbook = Style.Spellbook

-- The book's two browsing pages, made from one pattern: fulfilling work orders (crafters take the
-- orders of the players online) and finding services (customers find the crafters online and the
-- recipes they know). On the left, the posts of that kind, searched (a service also by the names
-- of its known recipes) and filtered by profession; on the right, the chosen post in full (an
-- order's materials, a service's known recipes, its note), with a button to whisper its poster:
-- the players settle it between them. The player's own posts of the page's kind are listed too,
-- marked as theirs, so they see them as others do.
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

-- Returns the rows under a post's heading: an order's materials (each item and how many), or a
-- service's known recipes, by name (only those of matches, recipe -> true, when given: the ones
-- a search found).
local function GetDetailRows(post, isOwn, matches)
  local rows = {}
  if post.kind == Protocol.SERVICE then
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
  local data = post.recipe ~= 0 and ns.GetRecipeRow(post.recipe)
  for itemID, count in (data and data[4] or ""):gmatch("(%d+):(%d+)") do
    local id = tonumber(itemID)
    rows[#rows + 1] = { icon = C_Item.GetItemIconByID(id),
      text = L["%s x%s"]:format(C_Item.GetItemNameByID(id) or L["Item %s"]:format(itemID), count) }
  end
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
  local search, postList, emptyText, noPostsText, filterDropdown
  local detail = {}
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
    -- Its title: a service's profession with how many recipes it knows beside it, an order's
    -- recipe with its profession.
    detail.icon:SetTexture(ns.GetPostIcon(post))
    if kind == Protocol.SERVICE then
      detail.title:SetText(professionName)
      detail.aside:SetText(known and L["%d recipes"]:format(#known) or "")
    else
      detail.title:SetText(ns.GetPostName(post))
      detail.aside:SetText(professionName)
    end
    detail.aside:ClearAllPoints()
    detail.aside:SetPoint("BOTTOMLEFT", detail.title, "BOTTOMLEFT",
      detail.title:GetStringWidth() + Style.Layout.SPACING, 0)
    -- Then who posted it, who brings the materials and the fee, on one line; and its note.
    detail.info:SetText(L["%s, %s"]:format(isChosenOwn and L["You"]
      or Ambiguate(chosenSender, "none"), ns.GetFeeLine(post)))
    detail.note:SetText(post.note)
    -- While a search found the service by some of its recipes, only those are listed.
    local _, matches = SearchPost(post, isChosenOwn, searchText)
    local rows = GetDetailRows(post, isChosenOwn, matches)
    if kind == Protocol.SERVICE then
      detail.listHeading:SetText(not known and L["Recipes provided: not shared"]
        or matches and L["Recipes provided (%d/%d)"]:format(#rows, #known)
        or L["Recipes provided (%d)"]:format(#rows))
    else
      detail.listHeading:SetText(L["Materials needed"])
    end
    Style:SetListEntries(detail.list, rows)
    -- No one to whisper about one's own post.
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
      if post.kind == kind and not hiddenProfessions[post.profession]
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

  -- Builds the right page's detail: the post's name and icon, its lines, the list of its
  -- materials or recipes, and its buttons.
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
    -- The smaller, lighter word just after the title (placed as each post shows).
    detail.aside = frame:CreateFontString(nil, "ARTWORK", Style.WorkOrders.DETAIL_ASIDE_FONT)
    detail.aside:SetTextColor(unpack(Style.WorkOrders.ROW_ASIDE_COLOR))
    detail.aside:SetWordWrap(false)
    local previous = icon
    -- Adds a line of text gap below the one before.
    local function AddLine(font, gap)
      local line = Style:CreateSpellbookText(frame, font or Spellbook.FONT_DETAIL)
      line:SetPoint("TOPLEFT", previous, "BOTTOMLEFT", 0, -gap)
      line:SetPoint("RIGHT", frame, "RIGHT")
      previous = line
      return line
    end
    local metrics = Style.WorkOrders
    detail.info = AddLine(nil, metrics.DETAIL_TITLE_GAP)
    detail.note = AddLine(nil, metrics.DETAIL_LINE_GAP)
    detail.listHeading = AddLine(Spellbook.FONT_NAME, metrics.DETAIL_SECTION_GAP)

    -- The one thing to do with a post: talk it over with its poster.
    local whisper = Style:CreateButton(frame, L["Whisper"])
    whisper:SetWidth(Style.WorkOrders.WHISPER_BUTTON_WIDTH)
    whisper:SetPoint("BOTTOMLEFT")
    whisper:SetScript("OnClick", OnWhisperClick)
    detail.whisper = whisper
    detail.ownText = Style:CreateSpellbookText(frame, Spellbook.FONT_DETAIL)
    detail.ownText:SetPoint("LEFT", whisper, "LEFT")
    detail.ownText:SetText(L["This is your post: others see it like this."])

    local view
    detail.list, view = Style:CreateScrollList(frame, Style.WorkOrders.RECIPE_ROW_HEIGHT)
    detail.list:SetPoint("TOPLEFT", detail.listHeading, "BOTTOMLEFT", 0,
      -Style.WorkOrders.DETAIL_LIST_GAP)
    detail.list:SetPoint("RIGHT", frame, "RIGHT", -Style.Layout.SCROLLBAR_GAP
      + Spellbook.SCROLLBAR_SHIFT, 0)
    detail.list:SetPoint("BOTTOM", whisper, "TOP", 0, Spellbook.HEADING_GAP)
    view:SetElementInitializer("Frame", InitializeDetailRow)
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
    search:SetPoint("RIGHT", left, "RIGHT", listRight, 0)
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

    CreateDetail(right)
    emptyText = Style:CreateSpellbookText(right, Spellbook.FONT_NAME)
    emptyText:SetPoint("TOPLEFT")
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
    self.UpdateFilterText()
  end

  return page
end

ns.Pages.fulfil = CreateBrowsePage(Protocol.ORDER, { title = L["Fulfil work orders"],
  heading = L["Work orders"], searchHint = L["Search work orders"],
  empty = L["Choose a work order on the left page to see it in full."],
  noPosts = L["No work orders you can craft from players online."] }, true)
ns.Pages.find = CreateBrowsePage(Protocol.SERVICE, { title = L["Find services"],
  heading = L["Find services"], searchHint = L["Search services and their recipes"],
  empty = L["Choose a service on the left page to see the crafter's recipes."],
  noPosts = L["No services from players online."] })
