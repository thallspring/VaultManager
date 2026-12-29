-- Cash on Delivery is opt-in: gold must never be left in Send Money for a member who has to pay
local M = dofile((arg[0]:match("^(.*[/\\])") or "") .. "wowmock.lua")
local function say(...) io.write(table.concat({...}, " "), "\n") end
local function check(label, cond) say(cond and "  OK  " or "  FAIL", label) end
local VM = M.load(arg[1], { "Core.lua", "Prices.lua", "Notify.lua", "BankScanner.lua", "Comms.lua", "Ledger.lua", "Fulfillment.lua", "Delivery.lua", "Ranking.lua", "Minimap.lua", "UI.lua" })
M.fire("ADDON_LOADED", "VaultManager"); M.fire("PLAYER_LOGIN"); M.fire("PLAYER_ENTERING_WORLD", true, false); M.advance(6)
local F = VM.Fulfillment
local function printed(text)
    for _, p in ipairs(M.prints) do if p:find(text, 1, true) then return true end end
    return false
end
local function bodyHas(text) return (SendMailBodyEditBox:GetText() or ""):find(text, 1, true) ~= nil end
local function prepared(id)
    for _, o in ipairs({ "C", "D" }) do VM.db.requests[o] = nil end
    VM.db.requests[id] = { id = id, requester = "Mango Tidecaller", itemID = 14047, itemName = "Runecloth", itemLink = M.items[14047].link,
        count = 20, tab = 1, status = "PREPARED", preparedBy = VM:GetPlayerName(), preparedAt = M.epoch, createdAt = M.epoch, updatedAt = M.epoch,
        priceMode = "PERCENT", pricePercent = 50, priceAtRequest = 47000, quotedUnitPrice = 23500, quotedTotalPrice = 470000 }
    M.bags[0][10] = { id = 14047, count = 20 }
    M.mail = { items = {}, money = 0 }; M.prints = {}
end
M.fire("MAIL_SHOW"); MailFrame:Show()

-- 1) Default (off): item attached, no gold, mail sent, member owes it
prepared("A")
F:PopulateMailFor("Mango Tidecaller"); M.advance(2)
check("CoD is off by default", F:UsesCod() == false)
check("item attached", M.mail.items[1] ~= nil)
check("no amount in the money field", M.mail.money == 0 and GetSendMailCOD() == 0 and GetSendMailMoney() == 0)
check("officer told what is owed", printed("owes"))
check("mail says what each item costs and what is owed", bodyHas("20x Runecloth: 47g") and bodyHas("You owe 47g for this mail") and not bodyHas("in total"))
_G.SendMail("Mango Tidecaller", "x", ""); M.advance(2)
local a = VM.db.requests.A
check("mail completed the request", a.status == "FULFILLED" and a.completedMethod == "MAIL")
check("shown as owed, not as awaiting CoD", F:GetPaymentState(a) == "OWES")
check("counts in what the member owes", F:GetOutstandingFor("Mango Tidecaller") == 470000)
F:RecordDeliveryPayments("Mango Tidecaller", 470000, "TRADE", {})
check("a later trade pays it", F:GetOwedAmount(a) == 0)

-- 2) On and working: amount entered as CoD
VM.db.uiPrefs.useCod = true
prepared("B")
F:PopulateMailFor("Mango Tidecaller"); M.advance(2)
check("CoD on: no debt text left from the last mail", not bodyHas("You owe"))
check("CoD on: amount is Cash on Delivery", GetSendMailCOD() == 470000)
_G.SendMail("Mango Tidecaller", "x", ""); M.advance(2)
check("CoD on: awaiting payment, not debt", F:GetPaymentState(VM.db.requests.B) == "AWAITING_COD" and F:GetOutstandingFor("Mango Tidecaller") == 0)

-- 3) On, but the client refuses CoD (button disabled, or it falls back to Send Money)
prepared("C"); SendMailCODButton:Disable()
F:PopulateMailFor("Mango Tidecaller"); M.advance(2)
check("CoD button disabled: no gold filled in", M.mail.money == 0)
check("CoD refused: the mail says what is owed", bodyHas("You owe 47g for this mail"))
check("officer warned", printed("Cash on Delivery is not available"))
SendMailCODButton:Enable()
prepared("D")
local real = SendMailCODButton.SetChecked
rawset(SendMailCODButton, "SetChecked", function(self, v) real(self, false); if v then SendMailSendMoneyButton:SetChecked(true) end end)
F:PopulateMailFor("Mango Tidecaller"); M.advance(2)
check("fallback to Send Money: no gold filled in", M.mail.money == 0 and GetSendMailMoney() == 0)
rawset(SendMailCODButton, "SetChecked", nil)
-- the mail window switches back a moment later
prepared("E")
F:PopulateMailFor("Mango Tidecaller"); M.advance(3)
check("amount stays while CoD is selected", GetSendMailCOD() == 470000)
SendMailCODButton:SetChecked(false); SendMailSendMoneyButton:SetChecked(true); M.advance(1)
check("late switch to Send Money: amount removed", M.mail.money == 0)

-- 4) Gold requests still send gold
VM.db.requests = {}
VM.db.requests.G = { id = "G", requester = "Mango Tidecaller", isGoldRequest = true, goldAmount = 50000, status = "PREPARED", preparedBy = VM:GetPlayerName(), createdAt = M.epoch, updatedAt = M.epoch }
M.mail = { items = {}, money = 0 }
F:PopulateMailFor("Mango Tidecaller"); M.advance(1)
check("gold request fills Send Money", GetSendMailMoney() == 50000)
M.dumpErrors("final")

-- 4) Text in the mail: older debt, the officer's own words, no text field
VM.db.uiPrefs.useCod = false
VM.db.requests.E = nil
prepared("F"); SendMailBodyEditBox:SetText("Hi, enjoy!")
local realOutstanding = F.GetOutstandingFor
F.GetOutstandingFor = function() return 100000 end
F:PopulateMailFor("Mango Tidecaller"); M.advance(2)
check("own text is kept", bodyHas("Hi, enjoy!"))
check("older debt gives a total", bodyHas("you owe 57g in total") and bodyHas("exactly 57g"))
M.mail = { items = {}, money = 0 }; M.bags[0][10] = { id = 14047, count = 20 }
F:PopulateMailFor("Mango Tidecaller"); M.advance(2)
check("filled again: written once", select(2, SendMailBodyEditBox:GetText():gsub("Guild Bank delivery", "")) == 1)
F.GetOutstandingFor = realOutstanding
local many = {}
for i = 1, 12 do many[i] = VM.db.requests.F end
check("a full mail fits in the 500 characters of a mail", #F:BuildOwedMailText(5640000, "Mango Tidecaller", many) <= 500)
_G.SendMailBodyEditBox = nil
M.mail = { items = {}, money = 0 }; M.bags[0][10] = { id = 14047, count = 20 }
F:PopulateMailFor("Mango Tidecaller"); M.advance(2)
check("no text field: the subject carries the amount", (SendMailSubjectEditBox:GetText() or ""):find("you owe 47g", 1, true) ~= nil and #SendMailSubjectEditBox:GetText() <= 64)
