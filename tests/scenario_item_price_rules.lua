-- Item price rules: officers set a member price per item (0/25/50/75% of AH) for every tab
local M = dofile((arg[0]:match("^(.*[/\\])") or "") .. "wowmock.lua")
local function say(...) io.write(table.concat({...}, " "), "\n") end
local function check(label, cond) say(cond and "  OK  " or "  FAIL", label) end
local VM = M.load(arg[1], { "Core.lua", "Prices.lua", "Notify.lua", "BankScanner.lua", "Comms.lua", "Ledger.lua", "Fulfillment.lua", "Delivery.lua", "Ranking.lua", "Minimap.lua", "UI.lua" })
M.fire("ADDON_LOADED", "VaultManager"); M.fire("PLAYER_LOGIN"); M.fire("PLAYER_ENTERING_WORLD", true, false); M.advance(6)
local function recv(msg, sender) M.fire("CHAT_MSG_ADDON", "VMGR_V1", msg .. "|Test Guild", "GUILD", sender) end
local function sentWith(prefix) for _, s in ipairs(M.sent) do if s:sub(1, #prefix) == prefix then return s end end end
local IR, B = VM.ItemRules, VM.Prices.ToB36
local RUNE, BELT = 14047, 19146
M.bank.open = true
M.fire("GUILDBANKBAGSLOTS_CHANGED"); M.fire("GUILDBANKLOG_UPDATE"); M.advance(5)
VM.db.tabRules[1] = { mode = "PERCENT", percent = 50, updatedAt = 1 }
VM.db.sharedPrices[RUNE] = { p = 90000, at = time() - 60, by = "Raidboss Lead" }
VM:InvalidatePriceCache()

check("0% costs nothing (no 1g minimum)", VM:CalculateMemberTotalPrice(90000, 20, { mode = "PERCENT", percent = 0 }) == 0)
check("25% of AH", VM:CalculateMemberTotalPrice(90000, 20, { mode = "PERCENT", percent = 25 }) == 450000)
check("no item rule: tab rule applies", VM:GetEffectivePriceRule(1, RUNE).mode == "PERCENT" and VM:GetEffectivePriceRule(1, RUNE).percent == 50 and not VM:GetEffectivePriceRule(1, RUNE).item)

-- Officer sets the item free: synced, used in every tab
M.sent = {}
check("officer sets a rule", IR:Set(RUNE, 0))
M.advance(3)
check("rule sent to the guild", sentWith("IRULE|p|" .. B(RUNE) .. ":1:") ~= nil)
check("item rule wins over the tab rule", VM:GetEffectivePriceRule(1, RUNE).percent == 0 and VM:GetEffectivePriceRule(1, RUNE).item == true)
VM.db.tabRules[2] = { mode = "FREE", percent = 50, updatedAt = 1 }
check("item rule also applies in another tab", VM:GetEffectivePriceRule(2, RUNE).percent == 0)
VM.db.tabRules[3] = { mode = "LOCKED", percent = 50, updatedAt = 1 }
check("a locked tab stays locked", VM:GetEffectivePriceRule(3, RUNE).mode == "LOCKED")
check("invalid percent refused", not IR:Set(RUNE, 40) and IR:Get(RUNE) == 0)

-- Request for the free item: quoted 0, kept at approval; the guild pays the value
local req = VM.Fulfillment:CreateRequest(1, RUNE, 5)
check("request quotes 0 for a free item", req and req.quotedTotalPrice == 0 and req.priceMode == "PERCENT" and req.pricePercent == 0)
-- Rule changed before approval: the new price counts
IR:Set(RUNE, 25)
VM.Fulfillment:ApproveRequest(req.id)
check("approval uses the current item price (5x 9g at 25% = 11.25g, rounded to 11g)", req.pricePercent == 25 and req.quotedTotalPrice == 110000)
-- Approved requests keep their locked price
IR:Set(RUNE, 75)
check("approved request keeps its price", req.quotedTotalPrice == 110000)
local tx = { type = "OUT", priceMode = "PERCENT", pricePercent = 0, chargedTotalPrice = 0, unitPriceAtTime = 90000, count = 5, itemID = RUNE }
check("ledger: member is charged 0 at 0%", VM.Ledger:GetTransactionValue(tx) == 0)

-- Back to the tab rule
IR:Set(RUNE, nil)
check("tab default again", VM:GetEffectivePriceRule(1, RUNE).percent == 50 and not VM:GetEffectivePriceRule(1, RUNE).item)

-- Receiving: only officers' rules count, newest wins
local now = time()
local oldIsOffName = VM.IsOfficerName
VM.IsOfficerName = function(self, n) return n ~= nil and n:find("Raidboss") ~= nil end
recv(string.format("IRULE|p|%s:%s:%s", B(BELT), B(1), B(now)), "Mango Tidecaller")
check("member's rule ignored", IR:Get(BELT) == nil)
recv(string.format("IRULE|p|%s:%s:%s", B(BELT), B(26), B(now)), "Raidboss Lead")
check("officer's rule accepted", IR:Get(BELT) == 25)
recv(string.format("IRULE|p|%s:%s:%s", B(BELT), B(1), B(now - 100)), "Raidboss Lead")
check("older rule ignored", IR:Get(BELT) == 25)
recv(string.format("IRULE|p|%s:0:%s", B(BELT), B(now + 10)), "Raidboss Lead")
check("newer 'tab default' removes the rule", IR:Get(BELT) == nil)
VM.IsOfficerName = oldIsOffName

-- Members cannot set rules
local oldOff = VM.IsOfficer
VM.IsOfficer = function() return false end
check("member cannot set a rule", not IR:Set(RUNE, 0))
VM.IsOfficer = oldOff

-- A peer with older rules (HELLO field 13) gets an answer
M.sent = {}
IR:OnPeerHello(0); M.advance(10)
check("answer to a peer with older rules", sentWith("IRULE|r|") ~= nil)
VM.Comms:SendHello()
M.advance(3)
local hello = sentWith("HELLO|")
check("HELLO carries the newest rule time (field 13)", hello ~= nil and select(2, hello:gsub("|", "|")) >= 13)

-- Vault row: officers get a visible % button that opens the price menu
VM.UI:Toggle(); VM.UI:SelectTab(1); M.advance(1)
local panel = _G["VaultManagerMainFrame"].panels[1]
VM.UI:RefreshInventory(); M.advance(1)
local runeRow
for _, r in ipairs(panel.scroll.rows or {}) do if r:IsShown() and r.itemData and r.itemData.itemID == RUNE then runeRow = r end end
if not runeRow then
    -- categories start collapsed: expand all and look again
    if panel.toggleAllBtn then panel.toggleAllBtn:GetScript("OnClick")(panel.toggleAllBtn) end
    VM.UI:RefreshInventory(); M.advance(1)
    for _, r in ipairs(panel.scroll.rows or {}) do if r:IsShown() and r.itemData and r.itemData.itemID == RUNE then runeRow = r end end
end
check("vault row found", runeRow ~= nil)
if runeRow then
    check("officer sees the % button", runeRow.priceBtn:IsShown() == true)
    runeRow.priceBtn:GetScript("OnClick")(runeRow.priceBtn)
    local menu = _G["VaultManagerChoiceMenu"]
    check("price menu opens", menu and menu:IsShown() == true)
    menu.buttons[2]:GetScript("OnClick")(menu.buttons[2])   -- 0% (free)
    check("menu sets the item free", IR:Get(RUNE) == 0)
    VM.UI:RefreshInventory()
    check("row shows Free", (runeRow.priceText:GetText() or ""):find("Free", 1, true) ~= nil)
    VM.IsOfficer = function() return false end
    VM.UI:RefreshInventory()
    check("member sees no % button and no marker", runeRow.priceBtn:IsShown() == false and not (runeRow.priceText:GetText() or ""):find("+", 1, true))
    VM.IsOfficer = oldOff
end
M.dumpErrors("final")
