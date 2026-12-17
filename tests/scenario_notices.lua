-- Notices: important messages go to a list (per character) that pops up after combat
local M = dofile((arg[0]:match("^(.*[/\\])") or "") .. "wowmock.lua")
local function say(...) io.write(table.concat({...}, " "), "\n") end
local function check(label, cond) say(cond and "  OK  " or "  FAIL", label) end
local VM = M.load(arg[1], { "Core.lua", "Prices.lua", "Notify.lua", "BankScanner.lua", "Comms.lua", "Ledger.lua", "Fulfillment.lua", "Delivery.lua", "Ranking.lua", "Minimap.lua", "UI.lua" })
M.fire("ADDON_LOADED", "VaultManager"); M.fire("PLAYER_LOGIN"); M.fire("PLAYER_ENTERING_WORLD", true, false); M.advance(10)
local N = VM.Notices
local inCombat = false
_G.InCombatLockdown = function() return inCombat end
local function frameShown() return _G.VaultManagerNoticeFrame ~= nil and _G.VaultManagerNoticeFrame:IsShown() == true end
local function printed(s) for _, p in ipairs(M.prints) do if p:find(s, 1, true) then return true end end return false end
N:Clear()

VM:Notify("First notice", { key = "a" }); M.advance(1)
check("notice stored unread", #N:GetList() == 1 and N:GetUnreadCount() == 1)
check("short chat line printed", printed("First notice"))
check("popup shown", frameShown())
VM.UI:Toggle(); M.advance(1)
check("main window button shows the unread count", VM.UI.noticeBtn and VM.UI.noticeBtn.label:GetText() == "Notices (1)")
N:Hide()
check("closing marks notices read", N:GetUnreadCount() == 0 and VM.UI.noticeBtn.label:GetText() == "Notices")

VM:Notify("First notice, updated", { key = "a" }); M.advance(1)
check("same key replaces the earlier notice", #N:GetList() == 1 and N:GetList()[1].text == "First notice, updated" and N:GetUnreadCount() == 1)
VM:Notify("Second notice", { key = "b" }); M.advance(1)
check("other key adds a notice, newest first", #N:GetList() == 2 and N:GetList()[1].text == "Second notice")
N:Hide()

-- Combat: wait for the end of combat
inCombat = true
VM:Notify("During combat"); M.advance(1)
check("no popup during combat", not frameShown())
inCombat = false
M.fire("PLAYER_REGEN_ENABLED"); M.advance(1)
check("popup after combat", frameShown())
N:Hide()

-- Popups switched off: kept in the list only
VM.db.uiPrefs.noticePopups = false
VM:Notify("Quiet notice"); M.advance(1)
check("no popup when switched off, still listed", not frameShown() and N:GetList()[1].text == "Quiet notice")
VM.db.uiPrefs.noticePopups = true

-- At most 50, and per character
for i = 1, 60 do VM:Notify("Bulk " .. i, { noPopup = true }) end
check("list keeps the newest 50", #N:GetList() == 50 and N:GetList()[1].text == "Bulk 60")
local mine = #N:GetList()
local oldName = M.playerName
M.playerName = "Mango"
check("another character has its own list", #N:GetList() == 0)
M.playerName = oldName
check("own list unchanged", #N:GetList() == mine)

-- A member's request update arrives as a notice
N:Clear()
local me = VM:GetPlayerName()
VM.Delivery:OnRequestUpdated({ id = "RN1", status = "PENDING", requester = me },
    { id = "RN1", status = "APPROVED", requester = me, approvedBy = "Raidboss", itemName = "Runecloth", count = 20, updatedAt = time() })
M.advance(1)
check("request approval becomes a notice", #N:GetList() == 1 and N:GetList()[1].text:find("approved") ~= nil)
check("/vm notices toggles the window", (function()
    N:Hide(); SlashCmdList["VAULTMANAGER"]("notices"); return frameShown()
end)())
M.dumpErrors("final")
