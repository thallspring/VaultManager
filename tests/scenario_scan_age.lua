-- Header scan age: server time, days for old scans, one short line with details in the tooltip
local M = dofile((arg[0]:match("^(.*[/\\])") or "") .. "wowmock.lua")
local function say(...) io.write(table.concat({...}, " "), "\n") end
local function check(label, cond) say(cond and "  OK  " or "  FAIL", label) end
local VM = M.load(arg[1], { "Core.lua", "Prices.lua", "Notify.lua", "BankScanner.lua", "Comms.lua", "Ledger.lua", "Fulfillment.lua", "Delivery.lua", "Ranking.lua", "Minimap.lua", "UI.lua" })
M.fire("ADDON_LOADED", "VaultManager"); M.fire("PLAYER_LOGIN"); M.fire("PLAYER_ENTERING_WORLD", true, false); M.advance(6)
check("minutes", VM:FormatAgo(125) == "2m")
check("hours", VM:FormatAgo(3 * 3600 + 12 * 60) == "3h 12m")
check("days", VM:FormatAgo(158 * 3600 + 53 * 60) == "6d 14h")
-- PC clock 3 days ahead of the server: the age must follow the server clock
local serverNow = time()
_G.GetServerTime = function() return serverNow end
local realTime = time
_G.time = function(t) if t then return realTime(t) end return serverNow + 3 * 86400 end
VM.db.inventory.lastScan = serverNow - 600
VM.db.inventory.lastScanBy = "Mango Tidecaller"
VM.db.inventory.lastSyncedFrom = "Raidboss Lead"
VM.UI:Toggle(); VM.UI:RefreshAll()
local mf = _G.VaultManagerMainFrame
local txt = mf.scanInfo:GetText() or ""
check("age from server time (10m, not 3 days)", txt:find("10m", 1, true) ~= nil and txt:find("%dd ") == nil)
check("short single line", txt:find("by", 1, true) == nil)
check("tooltip names scanner and relay", (mf.scanInfoTip or ""):find("Mango Tidecaller", 1, true) and (mf.scanInfoTip or ""):find("Raidboss Lead", 1, true))
_G.time = realTime
M.dumpErrors("final")
