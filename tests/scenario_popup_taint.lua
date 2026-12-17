-- Popup data must be passed to StaticPopup_Show, never written onto Blizzard's shared popup frames
-- (writing dialog.data from addon code taints them; Blizzard actions in those popups are then blocked)
local M = dofile((arg[0]:match("^(.*[/\\])") or "") .. "wowmock.lua")
local function say(...) io.write(table.concat({...}, " "), "\n") end
local function check(label, cond) say(cond and "  OK  " or "  FAIL", label) end
local root = arg[1] or "."
local offenders = {}
for _, f in ipairs({ "Core.lua", "Prices.lua", "Notify.lua", "BankScanner.lua", "Comms.lua", "Ledger.lua", "Fulfillment.lua", "Delivery.lua", "Needs.lua", "NeedsUI.lua", "Ranking.lua", "Minimap.lua", "UI.lua" }) do
    local h = io.open(root .. "/" .. f, "r")
    if h then
        local n = 0
        for line in h:lines() do
            n = n + 1
            if line:find("[%w_]%.data%s*=[^=]") and not line:find("^%s*%-%-") then table.insert(offenders, f .. ":" .. n) end
        end
        h:close()
    end
end
check("no addon code writes .data onto popup frames" .. (#offenders > 0 and (" (" .. table.concat(offenders, ", ") .. ")") or ""), #offenders == 0)

local VM = M.load(root, { "Core.lua", "Prices.lua", "Notify.lua", "BankScanner.lua", "Comms.lua", "Ledger.lua", "Fulfillment.lua", "Delivery.lua", "Ranking.lua", "Minimap.lua", "UI.lua" })
M.fire("ADDON_LOADED", "VaultManager"); M.fire("PLAYER_LOGIN"); M.fire("PLAYER_ENTERING_WORLD", true, false); M.advance(6)
VM.db.requests.ROWN = { id = "ROWN", requester = VM:GetPlayerName(), itemName = "Recipe", count = 1, status = "FULFILLED", quotedTotalPrice = 50000 }
M.lastPopup = nil
VM.Fulfillment.GetOwedAmount = function() return 50000 end
VM.Fulfillment:OfferOwnPayment("ROWN")
local p = M.lastPopup
check("pay-own popup gets its request through StaticPopup_Show", p ~= nil and (p.which == "VAULTMANAGER_PAY_OWN" and p.data and p.data.reqID == "ROWN"))
M.lastPopup = nil
local oldMoney = _G.GetMoney
_G.GetMoney = function() return 100 end
VM.Fulfillment:OfferOwnPayment("ROWN")
check("no pay popup without enough gold in the bags", M.lastPopup == nil)
_G.GetMoney = oldMoney
M.dumpErrors("final")
