-- Minimap button and data broker feed (LibDataBroker + LibDBIcon).
local _, ns = ...

local Minimap = {}
ns.Minimap = Minimap

function Minimap:Enable()
	local LDB = LibStub("LibDataBroker-1.1", true)
	local icon = LibStub("LibDBIcon-1.0", true)
	if not LDB then
		return
	end
	self.obj = LDB:NewDataObject("Wowconomist", {
		type = "data source",
		text = "Wowconomist",
		icon = "Interface\\Icons\\INV_Misc_Coin_02",
		OnClick = function(_, button)
			if button == "RightButton" then
				ns.HUD:Toggle()
			elseif IsShiftKeyDown() then
				ns.MainFrame:Open("Settings")
			else
				ns.MainFrame:Toggle()
			end
		end,
		OnTooltipShow = function(tt)
			tt:AddLine("Wowconomist")
			local s = ns.Sessions:Active()
			if s then
				local t = ns.Sessions:Totals(s)
				tt:AddDoubleLine("Session", ns.Money.Format(t.total, { short = true }), 1, 1, 1, 1, 1, 1)
				tt:AddDoubleLine("Per hour", ns.Money.Format(t.perHour, { short = true }), 1, 1, 1, 1, 1, 1)
			end
			tt:AddDoubleLine("Prices", tostring(ns.PriceDB:Count()) .. " items", 1, 1, 1, 1, 1, 1)
			tt:AddLine(ns.Scanner:StatusText(), 0.7, 0.7, 0.7, true)
			tt:AddLine(" ")
			tt:AddLine("|cffffffffClick|r open window   |cffffffffRight-click|r session window", 0.6, 0.6, 0.6)
			tt:AddLine("|cffffffffShift-click|r settings", 0.6, 0.6, 0.6)
		end,
	})
	if icon then
		icon:Register("Wowconomist", self.obj, ns.DB.profile.minimap)
		self.icon = icon
	end
end

function Minimap:Apply()
	if not self.icon then
		return
	end
	if ns.DB.profile.minimap.hide then
		self.icon:Hide("Wowconomist")
	else
		self.icon:Show("Wowconomist")
	end
end
