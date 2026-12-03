local addonName, ns = ...
local Jukahama = Jukahama

local L = Jukahama.L
local Style = Jukahama.Style
local Spellbook = Style.Spellbook

-- The book's cards, shared by its pages (the work order form's, the browsing pages' right page):
-- a faint panel with a thin ink border and its title; and an item card's contents, the item in a
-- bag slot with its name and two lines beside it, and under them the materials its recipe needs
-- in a grid. Also the names of the recipe data's item types.
local Cards = {}
ns.Cards = Cards

-- An enchant's type in the recipe data, and the gear slots enchants go on (inventory types), by
-- name.
Cards.ENCHANT_CLASS = -1
local SLOT_NAMES = {
  [0] = L["Other"], [1] = L["Head"], [2] = L["Neck"], [3] = L["Shoulder"], [5] = L["Chest"],
  [6] = L["Waist"], [7] = L["Legs"], [8] = L["Feet"], [9] = L["Wrist"], [10] = L["Hands"],
  [11] = L["Finger"], [13] = L["Weapon"], [14] = L["Shield"], [15] = L["Ranged"], [16] = L["Back"],
  [17] = L["Two-handed weapon"], [23] = L["Off hand"],
}

-- Returns a type's name (an item class, or enchants), and a subtype's within it.
function Cards.GetTypeName(itemClass)
  return itemClass == Cards.ENCHANT_CLASS and L["Enchants"] or C_Item.GetItemClassInfo(itemClass)
    or L["Other"]
end

function Cards.GetSubtypeName(itemClass, subclass)
  if itemClass == Cards.ENCHANT_CLASS then
    return SLOT_NAMES[subclass] or L["Other"]
  end
  return C_Item.GetItemSubClassInfo(itemClass, subclass) or L["Other"]
end

-- Makes a card: a faint panel with a thin ink border and its title (placed by its page); returns
-- it and how far down its content starts.
function Cards.Create(parent, title)
  local metrics = Style.WorkOrders
  local card = CreateFrame("Frame", nil, parent)
  card:SetHeight(metrics.FORM_CARD_HEIGHT)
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
  card.heading = Style:CreateSpellbookText(card, Spellbook.FONT_NAME)
  card.heading:SetPoint("TOPLEFT", metrics.FORM_CARD_PADDING, -metrics.FORM_CARD_PADDING)
  card.heading:SetText(title)
  return card, metrics.FORM_CARD_PADDING + metrics.FORM_CARD_TITLE_HEIGHT
end

-- Shows the item's tooltip beside its slot (an enchant's spell for one with no item).
local function ShowSlotTooltip(slot)
  GameTooltip:SetOwner(slot, "ANCHOR_RIGHT")
  if slot.itemID then
    GameTooltip:SetItemByID(slot.itemID)
  elseif slot.spellID then
    GameTooltip:SetSpellByID(slot.spellID)
  else
    return
  end
  GameTooltip:Show()
end

-- Shows a material's item tooltip beside it.
local function ShowMaterialTooltip(hover)
  GameTooltip:SetOwner(hover, "ANCHOR_RIGHT")
  GameTooltip:SetItemByID(hover.itemID)
  GameTooltip:Show()
end

local ItemCard = {}

-- Returns the material line at index, made the first time a recipe needs that many: the
-- material's icon, its name, and its count after it in a smaller font.
function ItemCard:GetMaterialLine(index)
  local line = self.materialLines[index]
  if not line then
    local metrics = Style.WorkOrders
    local card = self.card
    line = { icon = card:CreateTexture(nil, "ARTWORK") }
    line.icon:SetSize(metrics.MATERIAL_ICON_SIZE, metrics.MATERIAL_ICON_SIZE)
    line.name = Style:CreateSpellbookText(card, Spellbook.FONT_DETAIL)
    line.name:SetPoint("LEFT", line.icon, "RIGHT", Style.Layout.SPACING, 0)
    line.name:SetWordWrap(false)
    line.count = card:CreateFontString(nil, "ARTWORK", metrics.ROW_ASIDE_FONT)
    line.count:SetTextColor(unpack(metrics.ROW_ASIDE_COLOR))
    line.count:SetPoint("BOTTOMLEFT", line.name, "BOTTOMRIGHT", Style.Layout.SPACING, 0)
    -- The pointer over the material (its icon to its count) shows the item's tooltip.
    line.hover = CreateFrame("Frame", nil, card)
    line.hover:SetPoint("TOPLEFT", line.icon, "TOPLEFT")
    line.hover:SetPoint("BOTTOMLEFT", line.icon, "BOTTOMLEFT")
    line.hover:SetPoint("RIGHT", line.count, "RIGHT")
    line.hover:EnableMouse(true)
    line.hover:SetScript("OnEnter", ShowMaterialTooltip)
    line.hover:SetScript("OnLeave", GameTooltip_Hide)
    self.materialLines[index] = line
  end
  return line
end

-- Shows the materials a recipe needs (its data row; nil for none) in a grid under their heading,
-- row by row (Style.WorkOrders.MATERIAL_COLUMNS across), each its icon, name, then its count; a
-- name too long for its column is cut short. Hides the cells left from a recipe needing more.
function ItemCard:ShowMaterials(row)
  local metrics = Style.WorkOrders
  local columns = metrics.MATERIAL_COLUMNS
  local columnWidth = (self.card:GetWidth() - 2 * metrics.FORM_CARD_PADDING) / columns
  local rowHeight = metrics.MATERIAL_ICON_SIZE + metrics.CHOSEN_LINE_GAP
  local shown = 0
  self.materialRows = 0
  for itemID, count in (row and row[4] or ""):gmatch("(%d+):(%d+)") do
    shown = shown + 1
    local line = self:GetMaterialLine(shown)
    local column, gridRow = (shown - 1) % columns, math.floor((shown - 1) / columns)
    self.materialRows = gridRow + 1
    line.icon:ClearAllPoints()
    line.icon:SetPoint("TOPLEFT", self.materialsHeading, "BOTTOMLEFT", column * columnWidth,
      -(metrics.MATERIALS_LIST_GAP + gridRow * rowHeight))
    line.hover.itemID = tonumber(itemID)
    line.icon:SetTexture(C_Item.GetItemIconByID(tonumber(itemID)))
    line.count:SetText(L["x%s"]:format(count))
    -- The name takes what the icon and count leave of the column.
    line.name:SetWidth(0)
    line.name:SetText(ns.GetItemName(tonumber(itemID)))
    local room = columnWidth - metrics.MATERIAL_ICON_SIZE - 3 * Style.Layout.SPACING
      - line.count:GetStringWidth()
    if line.name:GetStringWidth() > room then
      line.name:SetWidth(room)
    end
    for _, region in pairs(line) do
      region:Show()
    end
  end
  for i = shown + 1, #self.materialLines do
    for _, region in pairs(self.materialLines[i]) do
      region:Hide()
    end
  end
end

-- Shows a recipe's item: in the slot (with its quality's border; an enchant, which makes no item,
-- its spell's icon), its name, type and subtype, and a second line (the profession), and under
-- them the materials it needs.
function ItemCard:ShowRecipe(recipe, secondLine)
  local row = ns.GetRecipeRow(recipe)
  local slot = self.slot
  slot.itemID = row and row[3] ~= 0 and row[3] or nil
  slot.spellID = recipe
  if slot.itemID then
    slot:SetItem(slot.itemID)
  else
    slot:Reset()
    slot:SetItemButtonTexture(select(2, ns.GetRecipeLook(recipe)))
  end
  self.name:SetText(ns.GetRecipeLook(recipe) or L["Recipe %d"]:format(recipe))
  local itemClass, subclass = row and row[5] or 0, row and row[6] or 0
  self.firstLine:SetText(L["%s - %s"]:format(Cards.GetTypeName(itemClass),
    Cards.GetSubtypeName(itemClass, subclass)))
  self.secondLine:SetText(secondLine)
  self.materialsHeading:Show()
  self:ShowMaterials(row)
  self:SetShown(true)
end

-- Shows an icon in the slot (no item, no tooltip), a name and two lines, and no materials.
function ItemCard:ShowLines(icon, name, firstLine, secondLine)
  local slot = self.slot
  slot.itemID, slot.spellID = nil, nil
  slot:Reset()
  slot:SetItemButtonTexture(icon)
  self.name:SetText(name)
  self.firstLine:SetText(firstLine)
  self.secondLine:SetText(secondLine)
  self:SetShown(true)
  self.materialsHeading:Hide()
  self:ShowMaterials(nil)
end

-- Returns how tall the card must be for what it shows: the slot, and under it the materials'
-- heading and their rows when it shows any; as much room under its content as above it.
function ItemCard:GetFittedHeight()
  local metrics = Style.WorkOrders
  local height = self.offset + 2 * metrics.CONTENT_GAP
    + self.slot:GetHeight() * metrics.CHOSEN_SLOT_SCALE + metrics.FORM_CARD_PADDING
  if self.materialsHeading:IsShown() then
    height = height + metrics.MATERIALS_GAP + self.materialsHeading:GetStringHeight()
      + metrics.MATERIALS_LIST_GAP
      + self.materialRows * (metrics.MATERIAL_ICON_SIZE + metrics.CHOSEN_LINE_GAP)
  end
  return height
end

-- Shows or hides the slot and its lines (hiding them hides the materials too).
function ItemCard:SetShown(isShown)
  for _, region in ipairs({ self.slot, self.name, self.firstLine, self.secondLine }) do
    region:SetShown(isShown)
  end
  if not isShown then
    self.materialsHeading:Hide()
    self:ShowMaterials(nil)
  end
end

-- Fills a card (made by Cards.Create, its content starting offset down) with an item's slot, its
-- name and two lines beside it, and a materials heading under them for the grid; returns them,
-- empty until a ShowRecipe or ShowLines.
function Cards.CreateItem(card, offset)
  local metrics = Style.WorkOrders
  local padding = metrics.FORM_CARD_PADDING
  local item = setmetatable({ card = card, offset = offset, materialLines = {}, materialRows = 0 },
    { __index = ItemCard })
  -- A bag slot holding the item, highlighted as under the pointer in a bag; its tooltip on hover.
  -- Scaled up to be as tall as the three lines beside it; its offset is in its own scale.
  local slot = CreateFrame("ItemButton", nil, card)
  slot:SetScale(metrics.CHOSEN_SLOT_SCALE)
  slot:SetPoint("TOPLEFT", card, "TOPLEFT", padding / metrics.CHOSEN_SLOT_SCALE,
    -(offset + metrics.CONTENT_GAP) / metrics.CHOSEN_SLOT_SCALE)
  slot:LockHighlight()
  slot:SetScript("OnEnter", ShowSlotTooltip)
  slot:SetScript("OnLeave", GameTooltip_Hide)
  item.slot = slot
  item.name = Style:CreateSpellbookText(card, Spellbook.FONT_NAME)
  item.name:SetPoint("TOPLEFT", slot, "TOPRIGHT", Spellbook.ENTRY_TEXT_GAP, 0)
  item.name:SetPoint("RIGHT", -padding, 0)
  item.name:SetWordWrap(false)
  local above = item.name
  for _, key in ipairs({ "firstLine", "secondLine" }) do
    local text = card:CreateFontString(nil, "ARTWORK", metrics.ROW_ASIDE_FONT)
    text:SetTextColor(unpack(metrics.ROW_ASIDE_COLOR))
    text:SetPoint("TOPLEFT", above, "BOTTOMLEFT", 0, -metrics.CHOSEN_LINE_GAP)
    item[key] = text
    above = text
  end
  item.materialsHeading = Style:CreateSpellbookText(card, Spellbook.FONT_NAME)
  item.materialsHeading:SetPoint("TOPLEFT", slot, "BOTTOMLEFT", 0, -metrics.MATERIALS_GAP)
  item.materialsHeading:SetText(L["Materials"])
  item:SetShown(false)
  return item
end

-- Makes the faction's wax seal on a page, hidden until shown, and its stamp: it drops in large
-- and faint, and lands with the stamp's sound. corner: "BOTTOMLEFT" or "BOTTOMRIGHT" of the page
-- (tilted the other way on the right). Returns the seal (nil art for a faction with none) and
-- its stamp.
function Cards.CreateSeal(page, corner)
  local metrics = Style.WorkOrders
  local seal = page:CreateTexture(nil, "ARTWORK")
  seal:Hide()
  local isRight = corner == "BOTTOMRIGHT"
  local size = isRight and metrics.OFFER_SEAL_SIZE or metrics.SEAL_SIZE
  seal:SetSize(size, size)
  seal:SetPoint(corner, page, corner, isRight and -metrics.SEAL_OFFSET_X or metrics.SEAL_OFFSET_X,
    0)
  seal:SetRotation(isRight and -metrics.SEAL_ROTATION or metrics.SEAL_ROTATION)
  seal:SetTexture(metrics.FACTION_SEALS[UnitFactionGroup("player")])
  local stamp = seal:CreateAnimationGroup()
  local drop = stamp:CreateAnimation("Scale")
  drop:SetScaleFrom(metrics.SEAL_STAMP_SCALE, metrics.SEAL_STAMP_SCALE)
  drop:SetScaleTo(1, 1)
  drop:SetDuration(metrics.SEAL_STAMP_SECONDS)
  drop:SetSmoothing("IN")
  local fade = stamp:CreateAnimation("Alpha")
  fade:SetFromAlpha(0)
  fade:SetToAlpha(1)
  fade:SetDuration(metrics.SEAL_STAMP_SECONDS)
  stamp:SetScript("OnFinished", function()
    C_Sound.PlaySound(Style.ClickSounds.STAMP)
    C_Sound.PlaySound(Style.ClickSounds.STAMP_CONFIRM)
  end)
  return seal, stamp
end

-- Presses a seal onto its page (only a faction with a seal has one).
function Cards.Stamp(seal, stamp)
  if seal:GetTexture() then
    stamp:Stop()
    seal:Show()
    stamp:Play()
  end
end
