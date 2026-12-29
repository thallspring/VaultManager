-- Request history: kept for a year, grouped by month (this month open) or by member (folded)
local M = dofile((arg[0]:match("^(.*[/\\])") or "") .. "wowmock.lua")
local function say(...) io.write(table.concat({...}, " "), "\n") end
local function check(label, cond) say(cond and "  OK  " or "  FAIL", label) end
local VM = M.load(arg[1], { "Core.lua", "Prices.lua", "Notify.lua", "BankScanner.lua", "Comms.lua", "Ledger.lua", "Fulfillment.lua", "Delivery.lua", "Needs.lua", "Ranking.lua", "Minimap.lua", "UI.lua", "NeedsUI.lua", "DebtsUI.lua" })
M.fire("ADDON_LOADED", "VaultManager"); M.fire("PLAYER_LOGIN"); M.fire("PLAYER_ENTERING_WORLD", true, false); M.advance(6)
local officer = true
VM.IsOfficer = function() return officer end
local DAY, now = 86400, time()
local function add(id, who, days, gold)
    VM.db.requests[id] = { id = id, requester = who, itemID = 14047, itemName = "Runecloth", itemLink = M.items[14047].link, count = 5, tab = 1,
        status = "REJECTED", approvedBy = "Raidboss Lead", createdAt = now - days * DAY, updatedAt = now - days * DAY, completedAt = now - days * DAY,
        isGoldRequest = gold, goldAmount = gold and 170000 or nil, reason = gold and string.rep("long reason ", 20) or nil }
end
add("NOW1", "Mango Tidecaller", 0, true); add("NOW2", "Raidboss Lead", 0)
add("OLD1", "Mango Tidecaller", 45); add("OLD2", "Mango Tidecaller", 200); add("ANCIENT", "Mango Tidecaller", 400)
VM.Fulfillment:PruneOldRequests()
check("kept for a year, older ones removed", VM.db.requests.OLD2 ~= nil and VM.db.requests.ANCIENT == nil)

VM.UI:Toggle(); VM.UI:SelectTab(2); M.advance(1)
local panel = _G["VaultManagerMainFrame"].panels[2]
local scroll = panel.scroll
local function groups() local t = {} for _, h in ipairs(scroll.histHeaders) do if h:IsShown() then t[#t + 1] = h end end return t end
local function rows() local t = {} for _, r in ipairs(scroll.rows) do if r:IsShown() then t[#t + 1] = r.reqData.id end end table.sort(t) return table.concat(t, ",") end
check("closed history shows no groups", #groups() == 0 and rows() == "")
local hdr = scroll.secHeaders.HISTORY
hdr:GetScript("OnClick")(hdr)
local g = groups()
check("by month: this month open, earlier ones folded", #g == 3 and g[1].groupKey == date("%Y-%m", now) and g[1].isOpen and not g[2].isOpen and not g[3].isOpen and rows() == "NOW1,NOW2")
check("the reason is cut, price without empty silver", scroll.rows[1].info:GetText():find("17g", 1, true) or scroll.rows[2].info:GetText():find("17g", 1, true))
g[2]:GetScript("OnClick")(g[2])
check("a click opens an earlier month", rows() == "NOW1,NOW2,OLD1")
g = groups(); g[1]:GetScript("OnClick")(g[1])
check("this month can be folded", rows() == "OLD1")

hdr.sortBtn:GetScript("OnClick")(hdr.sortBtn)
local menu = _G["VaultManagerChoiceMenu"]
menu.buttons[2]:GetScript("OnClick")(menu.buttons[2])
g = groups()
check("by member: one folded line each, by name", #g == 2 and rows() == "" and g[1].groupKey == "M:Mango Tidecaller" and g[2].groupKey == "M:Raidboss Lead" and g[1].text:GetText():find("(3)", 1, true))
g[1]:GetScript("OnClick")(g[1])
check("a click shows the member's requests", rows() == "NOW1,OLD1,OLD2")
VM.UI:RefreshRequests()
check("stays open after a refresh", rows() == "NOW1,OLD1,OLD2")

-- A member sees their own history, and only the last month of others
officer = false
VM.UI:RefreshRequests()
local others = scroll.secHeaders.OTHERS
others:GetScript("OnClick")(others)
check("members: others' requests of the last month only", rows() == "NOW1,NOW2")
check("no errors", #M.errors == 0)
M.dumpErrors("history")
