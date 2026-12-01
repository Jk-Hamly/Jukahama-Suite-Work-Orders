local addonName, ns = ...
local Jukahama = Jukahama

local L = Jukahama.L
local Module = ns.module

-- Adds this module's page to the suite's control window: where work orders are shared, and the
-- window's position.
function Module:RegisterOptionsPage()
  local Options = Jukahama.Options

  -- Returns a function reading one setting, so its control follows a profile change.
  local function Get(key)
    return function()
      return self.db[key]
    end
  end

  -- Changes where posts are shared, and joins or leaves the realm's channel to match.
  local function SetSharing(key, value)
    self.db[key] = value
    ns.Comms:ApplySettings()
  end

  -- Builds the page the first time it is shown.
  local function BuildPage(panel)
    local layout = Options:CreateLayout(panel)
    Options:AddHeading(layout, L["Work Orders"], "HEADING")
    Options:AddDescription(layout, L["Post and fulfil crafting work orders with other players. "
      .. "Open them with /juka orders."])
    Options:AddHeading(layout, L["Sharing"], "HEADER")
    Options:AddCheckbox(layout, L["Share on the realm"], Get("shareOnRealm"), function(box)
      SetSharing("shareOnRealm", box:GetChecked())
    end, L["Joins a hidden chat channel, so every player on the realm with this module sees "
      .. "your posts and you see theirs."])
    Options:AddCheckbox(layout, L["Share in the guild"], Get("shareInGuild"), function(box)
      SetSharing("shareInGuild", box:GetChecked())
    end, L["Sends your posts to your guild, and shows your guild's."])
    Options:AddHeading(layout, L["Position"], "HEADER")
    Options:AddButton(layout, L["Reset window position"], function()
      self:ResetLayout()
    end, L["Puts the work orders window back in the middle of the screen."])
  end

  Options:RegisterPage(self.name, L["Work Orders"], BuildPage,
    Jukahama.Style.Options.NAV_ICONS.workOrders)
end
