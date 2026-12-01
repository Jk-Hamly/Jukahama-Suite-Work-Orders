local addonName, ns = ...
local Jukahama = Jukahama

local L = Jukahama.L
local Protocol = ns.Protocol
local Style = Jukahama.Style
local Spellbook = Style.Spellbook

-- The book's posting page: on the left, the form posting an order (a customer's: a recipe, who
-- brings the materials, the fee offered) or a service (a crafter's: a recipe or the whole
-- profession, the fee asked); on the right, the player's own posts, each opening a menu to
-- answer who asked for it, give it back to no one, or remove it.
local PostPage = { title = L["Post work orders"] }
ns.Pages = ns.Pages or {}
ns.Pages.post = PostPage

local COPPER_PER_GOLD, COPPER_PER_SILVER = 10000, 100

local kindDropdown, professionDropdown, materialsDropdown, search, recipeBox
local goldBox, silverBox, noteBox, postButton, ownList, sharingText
-- What is being posted: its kind, profession, recipe (0: any, for a service) and materials.
local kind, profession, recipe, materials = Protocol.ORDER, nil, 0, Protocol.CUSTOMER_MATERIALS
-- Each profession's recipes ({ recipe, name, icon }, by name, made once per profession).
local recipeLists = {}

-- Returns the professions in name order.
local function GetProfessionsByName()
  local list = {}
  for skillLine in pairs(ns.PROFESSIONS) do
    list[#list + 1] = skillLine
  end
  table.sort(list, function(a, b)
    return ns.PROFESSION_NAMES[a] < ns.PROFESSION_NAMES[b]
  end)
  return list
end

-- Returns a profession's recipes, by name, made the first time.
local function GetRecipeList(skillLine)
  local list = recipeLists[skillLine]
  if not list then
    list = {}
    for _, row in ipairs(ns.RECIPES[skillLine] or {}) do
      local name, icon = ns.GetRecipeLook(row[1])
      list[#list + 1] = { recipe = row[1], name = name or L["Recipe %d"]:format(row[1]),
        icon = icon }
    end
    table.sort(list, function(a, b)
      return a.name < b.name
    end)
    recipeLists[skillLine] = list
  end
  return list
end

-- Lets the Post button work once the post has what it needs.
local function UpdatePostButton()
  postButton:SetEnabled(profession ~= nil and (recipe ~= 0 or kind == Protocol.SERVICE))
end

-- Shows the profession's recipes the search lets through; a service may offer them all.
local function FillRecipes()
  local entries = {}
  if kind == Protocol.SERVICE and profession then
    entries[1] = { recipe = 0, name = L["Any recipe of the profession"],
      icon = Style.WorkOrders.PROFESSION_ICONS[profession] }
  end
  local text = search:GetText():lower()
  for _, entry in ipairs(profession and GetRecipeList(profession) or {}) do
    if text == "" or entry.name:lower():find(text, 1, true) then
      entries[#entries + 1] = entry
    end
  end
  Style:SetListEntries(recipeBox, entries)
end

-- Marks the chosen recipe's row.
local function UpdateRecipeHighlight(row)
  Style:SetRowSelected(row, row.entry ~= nil and row.entry.recipe == recipe)
end

-- Chooses a clicked recipe.
local function OnRecipeClick(row)
  recipe = row.entry.recipe
  recipeBox:ForEachFrame(UpdateRecipeHighlight)
  UpdatePostButton()
end

-- Fills a pooled recipe row: its icon and name, in the book's ink.
local function InitializeRecipeRow(row, entry)
  local metrics = Style.WorkOrders
  if not row.label then
    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(metrics.RECIPE_ICON_SIZE, metrics.RECIPE_ICON_SIZE)
    row.icon:SetPoint("LEFT", Style.Layout.SPACING, 0)
    row.label = Style:CreateSpellbookText(row, Spellbook.FONT_DETAIL)
    row.label:SetPoint("LEFT", row.icon, "RIGHT", Style.Layout.SPACING, 0)
    row.label:SetPoint("RIGHT", -Style.Layout.SPACING, 0)
    row.label:SetWordWrap(false)
    row:RegisterForClicks("LeftButtonUp")
    row:SetScript("OnClick", OnRecipeClick)
    Style:SetUpRowHighlight(row)
  end
  row.entry = entry
  row.icon:SetTexture(entry.icon)
  row.label:SetText(entry.name)
  UpdateRecipeHighlight(row)
end

-- The kind, profession and materials menus.
local function IsKind(value) return kind == value end
local function SelectKind(value)
  kind, recipe = value, 0
  FillRecipes()
  UpdatePostButton()
end
local function GenerateKindMenu(_, root)
  root:CreateRadio(L["An order: I want it crafted"], IsKind, SelectKind, Protocol.ORDER)
  root:CreateRadio(L["A service: I craft it for others"], IsKind, SelectKind, Protocol.SERVICE)
end

local function IsProfession(skillLine) return profession == skillLine end
local function SelectProfession(skillLine)
  profession, recipe = skillLine, 0
  FillRecipes()
  UpdatePostButton()
end
local function GenerateProfessionMenu(_, root)
  for _, skillLine in ipairs(GetProfessionsByName()) do
    root:CreateRadio(ns.PROFESSION_NAMES[skillLine], IsProfession, SelectProfession, skillLine)
  end
end

local function IsMaterials(value) return materials == value end
local function SelectMaterials(value) materials = value end
local function GenerateMaterialsMenu(_, root)
  root:CreateRadio(L["The customer brings the materials"], IsMaterials, SelectMaterials,
    Protocol.CUSTOMER_MATERIALS)
  root:CreateRadio(L["The crafter brings the materials"], IsMaterials, SelectMaterials,
    Protocol.CRAFTER_MATERIALS)
end

-- Posts what the form holds, and clears the fee and note for the next.
local function OnPostClick()
  local fee = (tonumber(goldBox:GetText()) or 0) * COPPER_PER_GOLD
    + (tonumber(silverBox:GetText()) or 0) * COPPER_PER_SILVER
  local isAdded = ns.Board:AddOwnPost({ kind = kind, profession = profession, recipe = recipe,
    materials = materials, fee = math.min(fee, Protocol.MAX_FEE), note = noteBox:GetText() })
  if not isAdded then
    Jukahama:Print(L["You have the most work orders allowed (%d); remove one first."]
      :format(Protocol.MAX_POSTS))
    return
  end
  goldBox:SetText("")
  silverBox:SetText("")
  noteBox:SetText("")
end

-- Builds the menu for one of the player's posts: each who asked (accept, decline, whisper),
-- opening it to others again, and removing it.
local function GenerateOwnPostMenu(_, root, post)
  root:CreateTitle(ns.GetPostName(post))
  local hasClaims = false
  for claimant in pairs(ns.Board:GetClaims(post.id) or {}) do
    hasClaims = true
    local submenu = root:CreateButton(Ambiguate(claimant, "none"))
    submenu:CreateButton(L["Accept"], function()
      ns.Comms:Answer(claimant, post.id, true)
      -- An order goes to one crafter; a service stays open to other customers.
      if post.kind == Protocol.ORDER then
        ns.Board:SetTaker(post.id, claimant)
      end
    end)
    submenu:CreateButton(L["Decline"], function()
      ns.Comms:Answer(claimant, post.id, false)
    end)
    submenu:CreateButton(L["Whisper"], function()
      ChatFrameUtil.SendTell(Ambiguate(claimant, "none"))
    end)
  end
  if not hasClaims then
    root:CreateTitle(L["No one has asked yet"])
  end
  root:CreateDivider()
  if post.taker then
    root:CreateButton(L["Open it to others again"], function()
      ns.Board:SetTaker(post.id, nil)
    end)
  end
  root:CreateButton(L["Remove (done or no longer wanted)"], function()
    ns.Board:RemoveOwnPost(post.id)
  end)
end

-- Opens a clicked post's menu.
local function OnOwnPostClick(row)
  MenuUtil.CreateContextMenu(row, GenerateOwnPostMenu, row.post)
end

-- Fills a pooled row of the player's posts: a spellbook entry with its kind, fee and status.
local function InitializeOwnRow(row, post)
  if not row.isSetUp then
    row.isSetUp = true
    row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    row:SetScript("OnClick", OnOwnPostClick)
    Style:SetUpRowHighlight(row)
  end
  row.post = post
  Style:SetSpellbookEntry(row, ns.GetPostIcon(post), ns.GetPostName(post),
    L["%s, %s, %s"]:format(ns.GetPostKindText(post), Style:FormatMoney(post.fee),
      ns.GetStatusText(nil, post, true)), post.taker == nil)
end

-- Adds a label to the form at a height down its page.
local function AddLabel(area, text, offset)
  local label = Style:CreateSpellbookText(area, Spellbook.FONT_DETAIL)
  label:SetPoint("TOPLEFT", 0, -offset)
  label:SetWidth(Style.WorkOrders.LABEL_WIDTH)
  label:SetText(text)
  return label
end

-- Builds the form on the left page, from the heading down.
local function CreateForm(left)
  local metrics = Style.WorkOrders
  local gap, controlX = metrics.ROW_GAP, metrics.LABEL_WIDTH
  local heading, line = Style:AddSpellbookHeading(left, L["Post a work order"])
  local offset = heading:GetStringHeight() + Spellbook.HEADING_GAP + Spellbook.DIVIDER_HEIGHT + gap

  local label = AddLabel(left, L["Post"], offset)
  kindDropdown = Style:CreateDropdown(left, metrics.CONTROL_WIDTH)
  kindDropdown:SetPoint("LEFT", label, "LEFT", controlX, 0)
  kindDropdown:SetupMenu(GenerateKindMenu)
  offset = offset + kindDropdown:GetHeight() + gap

  label = AddLabel(left, L["Profession"], offset)
  professionDropdown = Style:CreateDropdown(left, metrics.CONTROL_WIDTH)
  professionDropdown:SetPoint("LEFT", label, "LEFT", controlX, 0)
  professionDropdown:SetDefaultText(L["Choose a profession"])
  professionDropdown:SetupMenu(GenerateProfessionMenu)
  offset = offset + professionDropdown:GetHeight() + gap

  label = AddLabel(left, L["Recipe"], offset)
  search = Style:CreateSearchBox(left)
  search:SetPoint("LEFT", label, "LEFT", controlX + Style.Toolbar.SEARCH_INSET, 0)
  search:SetWidth(metrics.CONTROL_WIDTH - Style.Toolbar.SEARCH_INSET)
  search:HookScript("OnTextChanged", FillRecipes)
  offset = offset + search:GetHeight() + gap
  local view
  recipeBox, view = Style:CreateScrollList(left, metrics.RECIPE_ROW_HEIGHT)
  recipeBox:SetPoint("TOPLEFT", controlX, -offset)
  recipeBox:SetSize(metrics.CONTROL_WIDTH - Style.Layout.SCROLLBAR_GAP, metrics.RECIPE_LIST_HEIGHT)
  view:SetElementInitializer("Button", InitializeRecipeRow)
  offset = offset + metrics.RECIPE_LIST_HEIGHT + gap

  label = AddLabel(left, L["Materials"], offset)
  materialsDropdown = Style:CreateDropdown(left, metrics.CONTROL_WIDTH)
  materialsDropdown:SetPoint("LEFT", label, "LEFT", controlX, 0)
  materialsDropdown:SetupMenu(GenerateMaterialsMenu)
  offset = offset + materialsDropdown:GetHeight() + gap

  label = AddLabel(left, L["Fee"], offset)
  goldBox = Style:CreateNumberBox(left, metrics.GOLD_BOX_WIDTH)
  goldBox:SetPoint("LEFT", label, "LEFT", controlX, 0)
  local goldLabel = Style:CreateSpellbookText(left, Spellbook.FONT_DETAIL)
  goldLabel:SetPoint("LEFT", goldBox, "RIGHT", Style.Layout.SPACING, 0)
  goldLabel:SetText(L["gold"])
  silverBox = Style:CreateNumberBox(left, metrics.SILVER_BOX_WIDTH)
  silverBox:SetPoint("LEFT", goldLabel, "RIGHT", Style.Layout.SPACING, 0)
  silverBox:SetMaxLetters(2)
  local silverLabel = Style:CreateSpellbookText(left, Spellbook.FONT_DETAIL)
  silverLabel:SetPoint("LEFT", silverBox, "RIGHT", Style.Layout.SPACING, 0)
  silverLabel:SetText(L["silver"])
  offset = offset + goldBox:GetHeight() + gap

  label = AddLabel(left, L["Note"], offset)
  noteBox = Style:CreateEditBox(left, metrics.CONTROL_WIDTH)
  noteBox:SetPoint("LEFT", label, "LEFT", controlX, 0)
  noteBox:SetMaxBytes(Protocol.MAX_NOTE_BYTES)
  offset = offset + noteBox:GetHeight() + gap

  postButton = Style:CreateButton(left, L["Post"])
  postButton:SetPoint("TOPLEFT", controlX, -offset)
  postButton:SetScript("OnClick", OnPostClick)
  return line
end

-- Builds the page's two halves.
function PostPage:Create(page)
  local left, right = Style:CreateSpellbookPages(page)
  CreateForm(left)

  local _, line = Style:AddSpellbookHeading(right, L["Your posts"])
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
end

-- Shows the player's posts as they are now, and where they are shared.
function PostPage:Refresh()
  local posts = {}
  for i, post in ipairs(ns.Board:GetOwnPosts()) do
    posts[i] = post
  end
  Style:SetListEntries(ownList, posts)
  sharingText:SetText(ns.GetSharingText())
  UpdatePostButton()
end

-- Fills the page as it shows (the window's first update).
function PostPage:Show()
  FillRecipes()
  self:Refresh()
end
