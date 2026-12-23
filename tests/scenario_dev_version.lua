-- Dev builds: never announced as a newer version (members are not told to update to an unreleased build)
local M = dofile((arg[0]:match("^(.*[/\\])") or "") .. "wowmock.lua")
local function say(...) io.write(table.concat({...}, " "), "\n") end
local function check(label, cond) say(cond and "  OK  " or "  FAIL", label) end
local VM = M.load(arg[1], { "Core.lua", "Prices.lua", "Notify.lua", "BankScanner.lua", "Comms.lua", "Ledger.lua", "Fulfillment.lua", "Delivery.lua", "Needs.lua", "Ranking.lua", "Minimap.lua", "UI.lua" })
M.fire("ADDON_LOADED", "VaultManager"); M.fire("PLAYER_LOGIN"); M.fire("PLAYER_ENTERING_WORLD", true, false); M.advance(6)
local function recv(msg, sender) M.fire("CHAT_MSG_ADDON", "VMGR_V1", msg .. "|Test Guild", "GUILD", sender) end
local function sentWith(prefix) for _, m in ipairs(M.sent) do if m:sub(1, #prefix) == prefix then return m end end end

-- 1) A dev build sends no addon version, only its build tag
VM.BUILD = "9.9.9-dev.1 (test)"
M.sent = {}
VM.Comms.lastVersionSentAt = nil
VM.Comms:SendHello(); VM.Comms:SendVersion(); M.advance(5)
local hello, ver = sentWith("HELLO|"), sentWith("VER|")
local hp = {}; for f in (hello or ""):gmatch("([^|]*)") do table.insert(hp, f) end
check("dev HELLO has an empty version and the build", hello ~= nil and hello:find("||9.9.9-dev.1|", 1, true) ~= nil)
check("dev VER has an empty version and the build", ver ~= nil and ver:find("||9.9.9-dev.1|", 1, true) ~= nil)
VM.BUILD = nil
M.sent = {}
VM.Comms.lastVersionSentAt = nil
VM.Comms:SendVersion(); M.advance(5)
local rel = sentWith("VER|")
check("release VER carries the version", rel ~= nil and rel:find("|" .. VM:GetAddonVersion() .. "|", 1, true) ~= nil)

-- 2) A peer on a newer dev build (older clients send a version with it): no update notice
VM.newerVersionAvailable = nil
VM.Comms.notifiedNewVersion = nil
local before = #M.prints
recv("HELLO|9|1|0|0|0|0|0|99.0.0|99.0.0-dev.3|0|0|0", "Raidboss Lead"); M.advance(3)
local told = false
for i = before + 1, #M.prints do if tostring(M.prints[i]):find("newer version", 1, true) then told = true end end
check("no notice for a dev build", not told and not VM.newerVersionAvailable)

-- 3) A newer release still gives the notice
recv("HELLO|9|1|0|0|0|0|0|99.0.0||0|0|0", "Kaiju Noy"); M.advance(3)
told = false
for i = before + 1, #M.prints do if tostring(M.prints[i]):find("newer version", 1, true) then told = true end end
check("notice for a newer release", told and VM.newerVersionAvailable == true)

-- 4) Members & Versions shows the dev peer as a dev build
local devP
for _, p in ipairs(VM.Comms:GetPeerStatusList()) do if p.build and p.name:find("Sortestorm", 1, true) then devP = p end end
recv("VER|9|1||2.0.3-dev.9|0|0|0", "Sortestorm Thecarnage"); M.advance(1)
for _, p in ipairs(VM.Comms:GetPeerStatusList()) do if p.build and p.name:find("Sortestorm", 1, true) then devP = p end end
check("dev peer listed as dev build", devP and devP.versionState == "dev")
M.dumpErrors("final")
