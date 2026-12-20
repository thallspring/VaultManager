-- Guild pays: an officer books a member's item request as a guild expense (Raid or Member category),
-- before approval or after delivery; a payment recorded by mistake is removed
local M = dofile((arg[0]:match("^(.*[/\\])") or "") .. "wowmock.lua")
local function say(...) io.write(table.concat({...}, " "), "\n") end
local function check(label, cond) say(cond and "  OK  " or "  FAIL", label) end
local VM = M.load(arg[1], { "Core.lua", "Prices.lua", "Notify.lua", "BankScanner.lua", "Comms.lua", "Ledger.lua", "Fulfillment.lua", "Delivery.lua", "Ranking.lua", "Minimap.lua", "UI.lua" })
M.fire("ADDON_LOADED", "VaultManager"); M.fire("PLAYER_LOGIN"); M.fire("PLAYER_ENTERING_WORLD", true, false); M.advance(6)
VM.db.epochAt = 0
local me = VM:GetPlayerName()
local link = M.items[19146].link
local t = time() - 600

local function group(name)
    for _, g in pairs(VM.Ledger:GetAggregatedByMain(false, "ALL")) do if g.mainName == name then return g end end
end

-- 1) Delivered in a trade, officer clicked Paid although the guild should pay
VM.db.requests.GP1 = { id = "GP1", requester = "Mango Tidecaller", itemID = 19146, itemLink = link, itemName = "Repair Bot", count = 2, tab = 1,
    status = "FULFILLED", completedMethod = "TRADE", completedAt = t, createdAt = t - 60, updatedAt = t, quotedTotalPrice = 100000,
    priceMode = "PERCENT", pricePercent = 50, preparedBy = me }
VM.db.ledger.CH_GP1 = { id = "CH_GP1", type = "OUT", player = "Mango Tidecaller", rawSender = me, itemID = 19146, itemLink = link,
    itemName = "Repair Bot", count = 2, unitPriceAtTime = 100000, chargedTotalPrice = 100000, chargedUnitPrice = 50000, timestamp = t, updatedAt = t,
    source = "REQUEST", fulfillmentId = "GP1", priceMode = "PERCENT", pricePercent = 50 }
VM.Ledger:InvalidateRequestIndex()
VM.Fulfillment:MarkDebtPaid("GP1")
check("Paid recorded: officer holds the gold", VM.Ledger:GetHeldCash(me) == 100000)
check("Guild pays offered", VM.Fulfillment:CanSetGuildPays(VM.db.requests.GP1))
check("recorded payment shown in the popup", VM.Fulfillment:GetRecordedPayments(VM.db.requests.GP1) == 100000)

M.sent = {}
VM.Fulfillment:SetGuildPays("GP1", "RAID")
local r = VM.db.requests.GP1
local ch = VM.db.ledger.CH_GP1
check("request marked guild pays (Raid)", VM.Fulfillment:IsGuildPays(r) and r.guildCategory == "RAID" and r.quotedTotalPrice == 0)
check("charge on the member is 0g", ch.chargedTotalPrice == 0 and ch.chargedUnitPrice == 0 and ch.guildCategory == "RAID")
check("mistaken payment removed", VM.Fulfillment:GetRecordedPayments(r) == 0)
check("officer holds nothing", VM.Ledger:GetHeldCash(me) == 0)
check("nothing owed", VM.Fulfillment:GetOwedAmount(r) == 0)
check("not offered again", not VM.Fulfillment:CanSetGuildPays(r))
local mg = group("Mango Tidecaller")
check("member nets to 0g", mg and ((mg.totalInValue or 0) - (mg.totalOutValue or 0)) == 0)
local gg = group("GUILD")
local sub
for _, tx in ipairs(gg and gg.transactions or {}) do if tx.id == "DERIVED_SUB_CH_GP1" then sub = tx end end
local full = VM.Ledger:GetFullItemValue(ch)
check("full value booked on GUILD as a Raid expense", sub and sub.guildCategory == "RAID" and sub.derivedValue == full and full > 0)
M.advance(10)
local txSent, reqSent = false, false
for _, m in ipairs(M.sent) do
    local msg = type(m) == "table" and (m.msg or m[2] or m.text) or tostring(m)
    msg = tostring(msg)
    if msg:find("^TX|CH_GP1|") and msg:find("|RAID|") then txSent = true end
    if msg:find("^REQ|GP1|") and msg:find("RAID") then reqSent = true end
end
check("charge change and request synced", txSent and reqSent)

-- 2) Chosen before approval: approval keeps it, the delivery charge is 0g in the Member category
VM.db.tabRules[1] = { mode = "PERCENT", percent = 50, updatedAt = 1 }
VM.db.requests.GP2 = { id = "GP2", requester = "Mango Tidecaller", itemID = 19146, itemLink = link, itemName = "Repair Bot", count = 1, tab = 1,
    status = "PENDING", createdAt = t, updatedAt = t, priceMode = "PERCENT", pricePercent = 50, priceAtRequest = 100000, quotedTotalPrice = 50000 }
VM.Fulfillment:SetGuildPays("GP2", "MEMBER")
VM.Fulfillment:ApproveRequest("GP2")
local r2 = VM.db.requests.GP2
check("approval keeps guild pays", r2.status == "APPROVED" and r2.guildCategory == "MEMBER" and r2.pricePercent == 0 and r2.quotedTotalPrice == 0)
check("member owes nothing", VM.Fulfillment:GetExpectedMemberPayment(r2) == 0)
local ch2 = VM.Ledger:RecordFulfillment(r2, me)
check("delivery charge 0g with the category", ch2.chargedTotalPrice == 0 and ch2.guildCategory == "MEMBER")
check("expense category from the charge", VM.Ledger:GetGuildPaysCategory(ch2) == "MEMBER")

-- 3) Old delivered history is not offered
VM.db.requests.GP3 = { id = "GP3", requester = "Mango Tidecaller", itemID = 19146, itemLink = link, itemName = "Repair Bot", count = 1, tab = 1,
    status = "FULFILLED", completedMethod = "MANUAL", completedAt = time() - 30 * 86400, createdAt = time() - 31 * 86400, updatedAt = time() - 30 * 86400,
    quotedTotalPrice = 0, priceMode = "PERCENT", pricePercent = 50 }
check("old paid delivery not offered", not VM.Fulfillment:CanSetGuildPays(VM.db.requests.GP3))
check("gold requests not offered", not VM.Fulfillment:CanSetGuildPays({ id = "G", isGoldRequest = true, status = "PENDING" }))

VM.UI:Toggle(); VM.UI:SelectTab(2); VM.UI:SelectTab(3); M.advance(1)
M.dumpErrors("final")
