-- Notices window parts: For you (own tasks), Officer to-do, News (shown once); separate popup settings
local M = dofile((arg[0]:match("^(.*[/\\])") or "") .. "wowmock.lua")
local function say(...) io.write(table.concat({...}, " "), "\n") end
local function check(label, cond) say(cond and "  OK  " or "  FAIL", label) end
local VM = M.load(arg[1], { "Core.lua", "Prices.lua", "Notify.lua", "BankScanner.lua", "Comms.lua", "Ledger.lua", "Fulfillment.lua", "Delivery.lua", "Needs.lua", "Ranking.lua", "Minimap.lua", "UI.lua" })
M.fire("ADDON_LOADED", "VaultManager"); M.fire("PLAYER_LOGIN"); M.fire("PLAYER_ENTERING_WORLD", true, false); M.advance(10)
local N = VM.Notices
local function frameShown() return _G.VaultManagerNoticeFrame ~= nil and _G.VaultManagerNoticeFrame:IsShown() == true end
local function hasTask(list, pat) for _, t in ipairs(list) do if t.text:find(pat, 1, true) then return true end end return false end
N:Clear(); N:Hide()
VM.db.requests = {}
N:CheckTasks(); M.advance(1); N:Hide()
check("no tasks without requests", #N:GetTasks().mine == 0 and #N:GetTasks().officer == 0)

local me = VM:GetPlayerName()
-- A member's request waits for approval: officer to-do, popup in a rest area
VM.db.requests["R1"] = { id = "R1", status = "PENDING", requester = "Mango Tidecaller", itemName = "Runecloth", count = 20, createdAt = time() }
N:CheckTasks(); M.advance(1)
check("officer sees pending requests", hasTask(N:GetTasks().officer, "1 request is waiting for approval"))
check("new officer task pops up the window", frameShown())
N:Hide()
N:CheckTasks(); M.advance(1)
check("known task does not pop up again", not frameShown())
check("task stays until done", hasTask(N:GetTasks().officer, "waiting for approval"))
VM.db.requests["R1"].status = "APPROVED"
N:CheckTasks(); M.advance(1); N:Hide()
check("approved request becomes a withdraw task", hasTask(N:GetTasks().officer, "1 approved request to withdraw"))
check("pending task gone when approved", not hasTask(N:GetTasks().officer, "waiting for approval"))

-- Officer popups off: officer task counted, no popup
VM.db.uiPrefs.officerPopups = false
VM.db.requests["R2"] = { id = "R2", status = "PENDING", requester = "Mango Tidecaller", itemName = "Silk", count = 5, createdAt = time() }
N:CheckTasks(); M.advance(1)
check("officer popups off: no popup for officer tasks", not frameShown())
check("officer task still counted on the button", N:GetAttentionCount() >= 2)
VM:Notify("New request from Mango", { officer = true }); M.advance(1)
check("officer popups off: no popup for officer news", not frameShown())

-- Own approved request (member part) still pops up
VM.db.requests["R3"] = { id = "R3", status = "APPROVED", requester = me, itemName = "Mooncloth", count = 1, createdAt = time() }
N:CheckTasks(); M.advance(1)
check("own approved request under For you", hasTask(N:GetTasks().mine, "Your request 1x Mooncloth is approved"))
check("own task pops up with member popups on", frameShown())
N:Hide()
VM.db.requests["R3"].status = "PREPARED"; VM.db.requests["R3"].preparedBy = "Raidboss Lead"
N:InvalidateTasks()
check("prepared request names the officer", hasTask(N:GetTasks().mine, "Raidboss Lead has it for you"))
VM.db.requests["R3"].status = "DELIVERED"
N:CheckTasks(); M.advance(1)
check("own task gone once delivered", not hasTask(N:GetTasks().mine, "Mooncloth"))
VM.db.uiPrefs.officerPopups = true

-- Member popups off: only indicators
VM.db.uiPrefs.noticePopups = false
VM.db.requests["R4"] = { id = "R4", status = "APPROVED", requester = me, itemName = "Felcloth", count = 2, createdAt = time() }
N:CheckTasks(); M.advance(1)
check("member popups off: no popup for own task", not frameShown())
check("minimap ! shows open tasks", _G.VaultManagerMinimapButton and _G.VaultManagerMinimapButton.noticeMark:IsShown() == true)
VM.db.uiPrefs.noticePopups = true

-- News shown once: read news never pops up again, stays in the history
N:Clear()
VM:Notify("Bank news"); M.advance(1)
check("news pops up", frameShown())
N:Hide()
N:CheckTasks(); M.advance(1)
check("read news does not pop up again", not frameShown() and N:GetNews()[1].read == true)

-- "New request" news goes away once the request is handled, also for notices stored by older versions
N:Clear()
VM.db.requests["R5"] = { id = "R5", status = "PENDING", requester = "Mango Tidecaller", itemName = "Silk", count = 3, createdAt = time() }
VM:Notify("New request from Mango: 3x Silk", { key = "req:R5", officer = true, noPopup = true })
VM:Notify("New request from Raidboss: 1x Wool", { key = "req:GONE", officer = true, noPopup = true })
check("only the open request is news", #N:GetNews() == 1 and N:GetNews()[1].key == "req:R5" and N:GetUnreadCount() == 1)
for _, st in ipairs({ "APPROVED", "REJECTED", "FULFILLED" }) do
    VM.db.requests["R5"].status = st
    check("handled request is no longer news: " .. st, #N:GetNews() == 0 and N:GetUnreadCount() == 0)
end
VM.db.requests["R5"] = nil
VM.db.needOffers = VM.db.needOffers or {}
VM.db.needOffers["O1"] = { id = "O1", needId = "none", status = "OFFERED", member = "Mango Tidecaller", count = 5 }
VM:Notify("Mango offers 5x Silk", { key = "noffer:O1", officer = true, noPopup = true })
check("open offer is news", #N:GetNews() == 1)
VM.db.needOffers["O1"].status = "DONE"
check("handled offer is no longer news", #N:GetNews() == 0)
VM.db.needs = VM.db.needs or {}
VM.db.needs["ND1"] = { id = "ND1", itemID = 14047, itemName = "Silk", count = 5, status = "OPEN" }
VM.db.needOffers["O1"].needId, VM.db.needOffers["O1"].status, VM.db.needOffers["O1"].payoutReq = "ND1", "DELIVERED", ""
local due = VM.Needs:GetOfficerActionCount()
VM.db.needOffers["O1"].payoutReq = "REQ1"
check("a payout that is due counts as an officer task", due == 1 and VM.Needs:GetOfficerActionCount() == 0)
VM.db.needOffers["O1"], VM.db.needs["ND1"] = nil, nil
N:Clear(); VM:Notify("Bank news", { noPopup = true })

-- A non-officer does not see officer news or officer tasks
VM:Notify("Officer only news", { officer = true, noPopup = true })
local oldOff = VM.IsOfficer
VM.IsOfficer = function() return false end
N:InvalidateTasks()
check("member: no officer tasks", #N:GetTasks().officer == 0)
check("member: officer news hidden", N:GetNews()[1].text ~= "Officer only news")
VM.IsOfficer = oldOff

-- Window shows the three parts and the settings hint
N:Show()
check("settings hint at the bottom", _G.VaultManagerNoticeFrame.hint:GetText():find("Settings > Messages", 1, true) ~= nil)
N:Hide()

-- Bank expanded: news once
VM.db.inventory.numTabs = 3
N:CheckBankTabs()
local before = #N:GetList()
VM.db.inventory.numTabs = 4
N:CheckBankTabs()
check("new bank tab becomes news", #N:GetList() == before + 1 and N:GetList()[1].text:find("new tab", 1, true) ~= nil)
N:CheckBankTabs()
check("new tab news only once", #N:GetList() == before + 1)

-- Pending reset for the Guild Master
local oldGM = VM.IsGuildMaster
VM.IsGuildMaster = function() return true end
VM.db.pendingReset = { by = "Thallock Dotcom", at = time() }
N:InvalidateTasks()
check("reset approval task for the Guild Master", hasTask(N:GetTasks().officer, "reset requested by Thallock Dotcom"))
VM.IsGuildMaster = oldGM
VM.db.pendingReset = nil
M.dumpErrors("final")
