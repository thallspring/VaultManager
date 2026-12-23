-- A promoted member must stay in the roster while the client reports their entry incompletely
local M = dofile((arg[0]:match("^(.*[/\\])") or "") .. "wowmock.lua")
local function say(...) io.write(table.concat({...}, " "), "\n") end
local function check(label, cond) say(cond and "  OK  " or "  FAIL", label) end
local VM = M.load(arg[1], { "Core.lua", "Prices.lua", "Notify.lua", "BankScanner.lua", "Comms.lua", "Ledger.lua", "Fulfillment.lua", "Delivery.lua", "Ranking.lua", "Minimap.lua", "UI.lua" })
local requests = 0
_G.C_GuildInfo.GuildRoster = function() requests = requests + 1 end
M.fire("ADDON_LOADED", "VaultManager"); M.fire("PLAYER_LOGIN"); M.fire("PLAYER_ENTERING_WORLD", true, false); M.advance(6)
M.roster[#M.roster + 1] = { "Kaiju Noy", "Initiate", 4, 60, "Mage", "", "", "", true, 0, "MAGE" }
VM:UpdateRosterCache()
local mango = M.roster[2]
local function entryOf(name)
    for _, e in ipairs(VM:GetRosterHierarchy(true)) do if e.name == name then return e end end
end
check("member before the promotion", entryOf("Mango Tidecaller").rankIndex == 3)

-- New rank name is there, the rank number is not
mango[2], mango[3] = "Raid Leader", nil
local e = entryOf("Mango Tidecaller")
check("promoted member without rank number is not Legacy", e and not e.isLegacy)
check("rank is taken from the new rank name", e and e.rankIndex == 2)
mango[2] = nil
e = entryOf("Mango Tidecaller")
check("no rank data at all: the last known rank is kept", e and not e.isLegacy and e.rankIndex == 2)

-- The entry itself is missing although the member count includes it
M.advance(11); requests = 0
mango[1] = nil
e = entryOf("Mango Tidecaller")
check("missing entry in an incomplete roster is not Legacy", e and not e.isLegacy and e.rankIndex == 2)
check("level is kept too", VM:GetMemberLevel("Mango Tidecaller") == 60)
check("the roster is requested again, once", requests == 1)
entryOf("Mango Tidecaller")
check("no repeated requests within 10 seconds", requests == 1)
SlashCmdList["VAULTMANAGER"]("diag")
check("diag names the member", table.concat(M.prints, "\n"):find("Mango Tidecaller", 1, true) ~= nil)

-- The client reports a guild change: ask the server for the current roster
M.advance(11); requests = 0
M.fire("GUILD_ROSTER_UPDATE", true)
check("roster requested after a guild change", requests == 1)
M.fire("GUILD_ROSTER_UPDATE", false)
check("the answer does not trigger a new request", requests == 1)
M.roster[2] = { "Mango Tidecaller", "Raid Leader", 2, 60, "Shaman", "", "", "", true, 0, "SHAMAN" }
M.fire("GUILD_ROSTER_UPDATE", false); M.advance(1)
check("promoted rank after the update", VM:GetMemberRankIndex("Mango Tidecaller") == 2)

-- Someone who really left becomes a former member as before
table.remove(M.roster, 2)
VM:UpdateRosterCache()
check("a member who left is Legacy", VM:IsLegacyMember("Mango Tidecaller"))
M.dumpErrors("final")
