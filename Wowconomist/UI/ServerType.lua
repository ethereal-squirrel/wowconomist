-- Forever server type (PvE / PvE-RP / PvP / PvP-RP). Each type has its own auction house, so prices
-- are scoped by it. The client does not report the type: known server ids are detected (DB.KnownServerType); otherwise each character picks it once; the choice
-- is remembered per GUID server id and applied automatically to other characters on the same id.
local _, ns = ...
local Skin = ns.Skin

local ServerType = {}
ns.ServerType = ServerType

function ServerType:Enable()
	local sid = ns.Compat.ServerID()
	local listed = ns.DB.KnownServerType(sid)
	if not ns.DB:NeedsServerType() then
		local current = ns.DB:ServerType()
		if listed and current and current ~= listed then
			ns.WC:Print(string.format("This character is set to %s, but its server is listed as %s. Change it in /wc settings if that's wrong.", current, listed))
		end
		return
	end
	if listed then
		ns.DB:SetServerType(listed)
		ns.WC:Print(string.format("Server type: %s (detected from the server). Prices are kept under %s.", listed, ns.DB:ScopeKey()))
		return
	end
	local known = sid and ns.DB.global.serverTypes[sid]
	if known then
		ns.DB:SetServerType(known)
		ns.WC:Print(string.format("Server type set to %s (same server id as a character you set before). Change it in /wc settings if wrong.", known))
		return
	end
	C_Timer.After(3, function()
		self:Prompt()
	end)
end

function ServerType:Choose(serverType)
	local had = ns.DB:ServerType()
	ns.DB:SetServerType(serverType)
	ns.WC:Print(string.format("Server type: %s. Prices are now kept under %s.", serverType, ns.DB:ScopeKey()))
	if had and had ~= serverType then
		ns.WC:Print("Prices from your previous choice stay under that type.")
	end
	if self.frame then
		self.frame:Hide()
	end
end

function ServerType:Prompt()
	if not self.frame then
		local f = Skin:Window("WowconomistServerTypeFrame", 380, 150, "Wowconomist")
		f:SetFrameStrata("DIALOG")
		local text = Skin:Text(f, "normal")
		text:SetPoint("TOPLEFT", 20, -44)
		text:SetPoint("TOPRIGHT", -20, -44)
		text:SetJustifyH("CENTER")
		text:SetText("Which server type is this character on?\nEach type has its own auction house prices.")
		local x = 20
		for _, t in ipairs(ns.DB.SERVER_TYPES) do
			local b = Skin:Button(f, t[2], 80, 24)
			b:SetPoint("BOTTOMLEFT", x, 22)
			b:SetScript("OnClick", function()
				ns.Compat.SafeCall("server type", ServerType.Choose, ServerType, t[1])
			end)
			x = x + 86
		end
		self.frame = f
	end
	self.frame:Show()
end
