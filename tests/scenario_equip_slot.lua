-- Newer clients mark items that are not worn as "INVTYPE_NON_EQUIP_IGNORE": they must not become Gear,
-- also when synced from such a client, and categories cached from that are worked out again
local M = dofile((arg[0]:match("^(.*[/\\])") or "") .. "wowmock.lua")
local function say(...) io.write(table.concat({...}, " "), "\n") end
local function check(label, cond) say(cond and "  OK  " or "  FAIL", label) end
-- Client with only C_Item.GetItemInfo, modern equip slot values
local function ModernInfo(id)
    if type(id) == "string" then id = tonumber(id:match("item:(%d+)")) end
    local it = M.items[tonumber(id)]
    if not it then return nil end
    local worn = (tonumber(id) == 19146)
    return it.name, it.link, 2, 60, 60, worn and "Armor" or (it.type or "Trade Goods"), "Cloth", it.stack or 1,
        worn and "INVTYPE_WAIST" or "INVTYPE_NON_EQUIP_IGNORE", "icon", it.sell or 100, 4, 1
end
_G.GetItemInfo = nil
_G.C_Item = _G.C_Item or {}
_G.C_Item.GetItemInfo = ModernInfo
local VM = M.load(arg[1], { "Core.lua", "Prices.lua", "Notify.lua", "BankScanner.lua", "Comms.lua", "Ledger.lua", "Fulfillment.lua", "Delivery.lua", "Ranking.lua", "Minimap.lua", "UI.lua" })
M.fire("ADDON_LOADED", "VaultManager"); M.fire("PLAYER_LOGIN"); M.fire("PLAYER_ENTERING_WORLD", true, false); M.advance(6)
local function recv(msg, sender) M.fire("CHAT_MSG_ADDON", "VMGR_V1", msg .. "|Test Guild", "GUILD", sender) end

-- A category cached by an older build ("Gear" for Runecloth) is worked out again
VM.db.itemCats = { [14047] = "Gear" }
VM.db.itemCatsVersion = nil

-- 1) Own scan at the bank
M.bank.open = true; GuildBankFrame:Hide(); GuildBankFrame:Show(); M.advance(6)
VM.UI:Toggle(); VM.UI:SelectTab(1); M.advance(2)
local cloth = VM.db.inventory.tabs[1].items[14047]
local belt = VM.db.inventory.tabs[1].items[19146]
check("scan stores no equip slot for items that are not worn", cloth and cloth.equipSlot == nil)
check("runecloth is not Gear", cloth and cloth.cachedCategory == "Crafting Mats")
check("belt is Gear", belt and belt.cachedCategory == "Gear")
check("stale cached category replaced", VM.db.itemCats[14047] == "Crafting Mats")
VM.BankScanner:SetBankOpen(false, "test"); GuildBankFrame:Hide(); M.advance(1)

-- 2) Synced from a client that sent the modern value
VM.db.itemCats = {}
local ts = VM.db.inventory.lastScan + 100
M.epoch = M.epoch + 3600
recv(string.format("INV_META|%d|Mahia|1000|1|1|2", ts), "Mahia Healz")
recv(string.format("INV_TAB|%d|1|Tab 1|icon|1", ts), "Mahia Healz")
recv(string.format("INV_ITEM|%d|1|14047|20|Runecloth||icon|400|Trade Goods|INVTYPE_NON_EQUIP_IGNORE", ts), "Mahia Healz")
recv(string.format("INV_ITEM|%d|1|19146|1|Devout Belt||icon|5000|Armor|INVTYPE_WAIST", ts), "Mahia Healz")
_G.C_Item.GetItemInfo = function() return nil end   -- no item info on this client yet
VM.UI:RefreshAll(); M.advance(2)
local c2 = VM.db.inventory.tabs[1].items[14047]
check("synced: no equip slot kept", c2 and c2.equipSlot == nil)
check("synced runecloth is not Gear", c2 and c2.cachedCategory ~= "Gear")
_G.C_Item.GetItemInfo = ModernInfo
M.dumpErrors("final")
