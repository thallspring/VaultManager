-- Member status set by hand: officers mark a member Legacy or Active, shared with the guild
local M = dofile((arg[0]:match("^(.*[/\\])") or "") .. "wowmock.lua")
local function say(...) io.write(table.concat({...}, " "), "\n") end
local function check(label, cond) say(cond and "  OK  " or "  FAIL", label) end
local VM = M.load(arg[1], { "Core.lua", "Prices.lua", "Notify.lua", "BankScanner.lua", "Comms.lua", "Ledger.lua", "Fulfillment.lua", "Delivery.lua", "Ranking.lua", "Minimap.lua", "UI.lua" })
M.fire("ADDON_LOADED", "VaultManager"); M.fire("PLAYER_LOGIN"); M.fire("PLAYER_ENTERING_WORLD", true, false); M.advance(6)
local function recv(msg, sender) M.fire("CHAT_MSG_ADDON", "VMGR_V1", msg .. "|Test Guild", "GUILD", sender) end
local function sentWith(prefix) for _, s in ipairs(M.sent) do if s:sub(1, #prefix) == prefix then return s end end end
local function entryOf(name)
    for _, e in ipairs(VM:GetRosterHierarchy(true)) do if e.name == name then return e end end
end
local MS, NAME = VM.MemberStatus, "Mango Tidecaller"
local isOfficer = true
VM.IsOfficer = function() return isOfficer end
VM.IsOfficerName = function(_, n) return n ~= nil and n:find("Raidboss") ~= nil end
VM:UpdateRosterCache()
local rank = entryOf(NAME).rankIndex

-- Marked Legacy although the guild list has the member
isOfficer = false
check("a member cannot set a status", not MS:Set(NAME, "L") and not VM:IsLegacyMember(NAME))
isOfficer = true
M.sent = {}
check("officer marks Legacy", MS:Set(NAME, "L"))
M.advance(3)
check("the mark is sent to the guild", (sentWith("MSTAT|p|") or ""):find(NAME .. ":L:", 1, true) ~= nil)
check("shown as Legacy", entryOf(NAME).isLegacy and VM:IsLegacyMember("Mango"))
VM:UpdateRosterCache()
check("a roster update does not undo it", entryOf(NAME).isLegacy)
check("rights still follow the guild list", not VM:IsMissingFromRoster(NAME) and VM:GetMemberRankIndex(NAME) == rank)
local listed = false
for _, n in ipairs(VM:GetGuildRosterNames(false)) do if n == NAME then listed = true end end
check("left out of the list of active members", not listed)
MS:Set(NAME, nil)
check("Automatic: the guild list decides again", not entryOf(NAME).isLegacy and entryOf(NAME).rankIndex == rank)

-- Missing from a complete guild list, marked Active
local saved
for i, r in ipairs(M.roster) do if r[1] == NAME then saved = table.remove(M.roster, i) break end end
VM:UpdateRosterCache()
check("missing member is Legacy by itself", VM:IsLegacyMember(NAME))
MS:Set(NAME, "A")
local e = entryOf(NAME)
check("marked Active: back under the last known rank", e and not e.isLegacy and e.rankIndex == rank)
check("a missing officer's withdrawal is still released", VM.Fulfillment:IsPreparerGone({ preparedBy = NAME }) == true)
VM.db.lastRanks[NAME] = nil; VM.db.memberStatus[NAME].rank = -1
e = entryOf(NAME)
check("no known rank: own heading, not Legacy", e and not e.isLegacy and e.rankName == "Rank unknown")

-- Roster rows: Status button for officers, menu sets the state
VM.UI:Toggle(); VM.UI:SelectTab(5); M.advance(1)
local panel = _G["VaultManagerMainFrame"].panels[5]
local function rowOf(name)
    panel.searchBox:SetText(name); panel.searchBox:GetScript("OnTextChanged")(panel.searchBox); M.advance(1)
    VM.UI:RefreshRoster()
    for _, r in ipairs(panel.treeScroll.rows) do if r:IsShown() and r.charName == name then return r end end
end
local row = rowOf(NAME)
check("row shows the mark and the button", row and row.label:GetText():find("Set by hand", 1, true) and row.statusBtn:IsShown())
row.statusBtn:GetScript("OnEnter")(row.statusBtn); row.statusBtn:GetScript("OnLeave")(row.statusBtn)
row.statusBtn:GetScript("OnClick")(row.statusBtn)
local menu = _G.VaultManagerChoiceMenu
menu.buttons[2]:GetScript("OnClick")(menu.buttons[2])
check("menu: Legacy", MS:Get(NAME) == "L")
isOfficer = false
row = rowOf(NAME)
check("members see no Status button", row and not row.statusBtn:IsShown())
isOfficer = true

-- Receiving: only officers, newest wins
local now = VM:ServerNow() + 50
recv(string.format("MSTAT|p|%s:A:3:%d:Raidboss Lead", NAME, now), "Kaiju Noy")
check("a member's mark is ignored", MS:Get(NAME) == "L")
recv(string.format("MSTAT|p|%s:A:3:%d:Raidboss Lead", NAME, now), "Raidboss Lead")
check("an officer's mark is accepted", MS:Get(NAME) == "A" and entryOf(NAME).rankIndex == 3)
recv(string.format("MSTAT|p|%s:L:3:%d:Raidboss Lead", NAME, now - 20), "Raidboss Lead")
check("an older mark is ignored", MS:Get(NAME) == "A")
MS:Set(NAME, "L")
check("a local change wins over a mark from a clock ahead", MS:Get(NAME) == "L" and VM.db.memberStatus[NAME].at > now)

-- Catch-up after login
M.advance(5); M.sent = {}
recv("HELLO|9|1|0|0|0|0|0|2.0.4||0|0|0|0", "Kaiju Noy"); M.advance(12)
check("an officer answers a peer with older marks", (sentWith("MSTAT|r|") or ""):find(NAME .. ":L:", 1, true) ~= nil)
M.advance(20); M.sent = {}
recv("HELLO|9|1|0|0|0|0|0|2.0.4||0|0|0|0", "Kaiju Noy")
recv(string.format("MSTAT|r|%s:L:3:%d:Raidboss Lead", NAME, MS:GetMaxTs()), "Raidboss Lead"); M.advance(12)
check("no second answer when another officer already did", sentWith("MSTAT|r|") == nil)
M.advance(20); M.sent = {}
isOfficer = false
recv("HELLO|9|1|0|0|0|0|0|2.0.4||0|0|0|0", "Kaiju Noy"); M.advance(12)
check("members do not answer", sentWith("MSTAT|") == nil)
M.advance(40); M.epoch = M.epoch + 60; M.sent = {}
recv("HELLO|9|1|0|0|0|0|0|2.0.4||0|0|0|" .. (MS:GetMaxTs() + 5), "Raidboss Lead"); M.advance(8)
check("a newer list at an officer: ask with an own HELLO", sentWith("HELLO|") ~= nil)
isOfficer = true

-- A long list is split into messages that fit
for i = 1, 30 do VM.db.memberStatus["Longcharactername Number" .. i] = { state = "L", rank = 3, at = now + i, by = "Raidboss Lead" } end
M.sent = {}
MS:Set(NAME, nil); M.advance(60)
local n, fits = 0, true
for _, s in ipairs(M.sent) do
    if s:sub(1, 6) == "MSTAT|" then
        for _ in s:gmatch(":%d+:Raidboss Lead") do n = n + 1 end
        if #s > 255 then fits = false end
    end
end
check("long list complete and within 255 bytes", fits and n >= 30)

-- A guild-wide data reset keeps the marks, like alt links
VM:WipeGuildData()
check("marks survive a data reset", MS:Get("Longcharactername Number1") == "L")
M.dumpErrors("final")
