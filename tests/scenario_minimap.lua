-- Minimap button: placed on the minimap rim, but left alone once a minimap addon groups it
local M = dofile((arg[0]:match("^(.*[/\\])") or "") .. "wowmock.lua")
local function say(...) io.write(table.concat({...}, " "), "\n") end
local function check(label, cond) say(cond and "  OK  " or "  FAIL", label) end
local VM = M.load(arg[1], { "Core.lua", "Prices.lua", "Notify.lua", "BankScanner.lua", "Comms.lua", "Ledger.lua", "Fulfillment.lua", "Delivery.lua", "Ranking.lua", "Minimap.lua", "UI.lua" })
M.fire("ADDON_LOADED", "VaultManager"); M.fire("PLAYER_LOGIN"); M.fire("PLAYER_ENTERING_WORLD", true, false); M.advance(6)

local btn = _G.VaultManagerMinimapButton
local _, rel = btn:GetPoint(1)
check("button created on the minimap rim", btn ~= nil and btn:GetParent() == Minimap and rel == Minimap)

-- A minimap addon groups the button into its own flyout
local flyout = CreateFrame("Frame", "TestFlyout", UIParent)
btn:SetParent(flyout); btn:ClearAllPoints(); btn:SetPoint("TOPLEFT", flyout, "TOPLEFT", 4, -4)
M.fire("GUILD_ROSTER_UPDATE"); M.fire("PLAYER_ENTERING_WORLD", false, true)
local onSize = Minimap:GetScript("OnSizeChanged"); if onSize then onSize(Minimap) end
VM.Minimap:SyncVisibility()
_, rel = btn:GetPoint(1)
check("grouped button is not pulled back to the minimap", btn:GetNumPoints() == 1 and rel == flyout)

-- Re-anchored to another frame while still parented to the minimap: also left alone
btn:SetParent(Minimap); btn:ClearAllPoints(); btn:SetPoint("CENTER", flyout, "CENTER", 0, 0)
M.fire("GUILD_ROSTER_UPDATE")
_, rel = btn:GetPoint(1)
check("re-anchored button keeps the addon's position", rel == flyout)

-- Without a minimap addon a roster update keeps it on the rim
btn:ClearAllPoints(); btn:SetPoint("CENTER", Minimap, "CENTER", 0, 0)
M.fire("GUILD_ROSTER_UPDATE")
_, rel = btn:GetPoint(1)
check("own button still follows the minimap", rel == Minimap)
M.dumpErrors("final")
