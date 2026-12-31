-- Static checks: environment, libraries, API existence, event registration, namespace dumps.
local _, ns = ...
local Compat = ns.Compat
local Report = ns.Report
local S_ = Compat.S

-- Classic-only names: absence is expected on Forever and reported as INFO, not MISSING.
local LEGACY = {
	QueryAuctionItems = true, GetAuctionItemInfo = true, CanSendAuctionQuery = true, PostAuction = true,
	StartAuction = true, GetItemInfo = true, GetContainerItemInfo = true, GetTradeSkillInfo = true,
	GetCraftInfo = true, GetMerchantItemInfo = true, GetCoinTextureString = true, CRAFT_SHOW = true,
}

local Static = {}
ns.Static = Static

-- Section -> list of dotted API paths. Presence is checked with Compat.Resolve.
local APIS = {
	["API: Auction House"] = {
		"C_AuctionHouse.ReplicateItems", "C_AuctionHouse.GetNumReplicateItems", "C_AuctionHouse.GetReplicateItemInfo",
		"C_AuctionHouse.GetReplicateItemLink", "C_AuctionHouse.GetReplicateItemTimeLeft",
		"C_AuctionHouse.SendBrowseQuery", "C_AuctionHouse.GetBrowseResults", "C_AuctionHouse.HasFullBrowseResults",
		"C_AuctionHouse.SendSearchQuery", "C_AuctionHouse.SendSellSearchQuery",
		"C_AuctionHouse.GetNumCommoditySearchResults", "C_AuctionHouse.GetCommoditySearchResultInfo",
		"C_AuctionHouse.GetNumItemSearchResults", "C_AuctionHouse.GetItemSearchResultInfo",
		"C_AuctionHouse.PostItem", "C_AuctionHouse.PostCommodity", "C_AuctionHouse.ConfirmPostItem",
		"C_AuctionHouse.ConfirmPostCommodity", "C_AuctionHouse.CalculateItemDeposit", "C_AuctionHouse.CalculateCommodityDeposit",
		"C_AuctionHouse.StartCommoditiesPurchase", "C_AuctionHouse.ConfirmCommoditiesPurchase",
		"C_AuctionHouse.CancelCommoditiesPurchase", "C_AuctionHouse.PlaceBid", "C_AuctionHouse.CancelAuction",
		"C_AuctionHouse.CanCancelAuction", "C_AuctionHouse.GetCancelCost", "C_AuctionHouse.QueryOwnedAuctions",
		"C_AuctionHouse.GetNumOwnedAuctions", "C_AuctionHouse.GetOwnedAuctionInfo", "C_AuctionHouse.MakeItemKey",
		"C_AuctionHouse.GetItemKeyFromItem", "C_AuctionHouse.GetItemKeyInfo", "C_AuctionHouse.GetItemCommodityStatus",
		"C_AuctionHouse.IsThrottledMessageSystemReady", "C_AuctionHouse.GetAvailablePostCount",
		"C_AuctionHouse.GetQuoteDurationRemaining",
		-- legacy globals (expected missing on a Mainline client)
		"QueryAuctionItems", "GetAuctionItemInfo", "CanSendAuctionQuery", "PostAuction", "StartAuction",
	},
	["API: Items & Bags"] = {
		"C_Item.GetItemInfo", "C_Item.GetItemInfoInstant", "C_Item.RequestLoadItemDataByID",
		"C_Item.IsItemDataCachedByID", "C_Item.GetItemCount", "C_Item.IsBound", "C_Item.GetItemLink",
		"C_Item.GetDetailedItemLevelInfo", "Item.CreateFromItemID", "ItemLocation.CreateFromBagAndSlot",
		"C_Container.GetContainerItemInfo", "C_Container.GetContainerNumSlots", "C_Container.GetContainerItemLink",
		"C_Container.UseContainerItem", "C_Container.PickupContainerItem", "C_Container.SplitContainerItem",
		"C_Bank", "C_Bank.FetchPurchasedBankTabData",
		"GetItemInfo", "GetContainerItemInfo",
	},
	["API: Tooltips"] = {
		"TooltipDataProcessor", "TooltipDataProcessor.AddTooltipPostCall", "Enum.TooltipDataType.Item",
		"C_TooltipInfo.GetItemByID", "C_TooltipInfo.GetBagItem", "C_TooltipInfo.GetHyperlink",
		"GameTooltip", "ItemRefTooltip", "hooksecurefunc",
	},
	["API: Trade Skills"] = {
		"C_TradeSkillUI.GetFilteredRecipeIDs", "C_TradeSkillUI.GetAllRecipeIDs", "C_TradeSkillUI.GetRecipeInfo",
		"C_TradeSkillUI.GetRecipeSchematic", "C_TradeSkillUI.GetBaseProfessionInfo", "C_TradeSkillUI.GetChildProfessionInfo",
		"C_TradeSkillUI.GetProfessionSpells", "C_TradeSkillUI.GetAllProfessionTradeSkillLines",
		"C_TradeSkillUI.GetProfessionInfoBySkillLineID", "C_TradeSkillUI.GetRecipeOutputItemData",
		"C_TradeSkillUI.GetCraftableCount", "C_TradeSkillUI.GetRecipeCooldown", "C_TradeSkillUI.IsRecipeProfessionLearned",
		"C_TradeSkillUI.GetShowUnlearned", "C_TradeSkillUI.SetShowUnlearned", "C_TradeSkillUI.OpenTradeSkill",
		"C_TradeSkillUI.IsTradeSkillReady", "GetProfessions", "GetProfessionInfo",
		"GetTradeSkillInfo", "GetCraftInfo",
	},
	["API: Mail"] = {
		"C_Mail.HasInboxMoney", "C_Mail.CanCheckInbox", "C_Mail.SetOpeningAll", "C_Mail.IsCommandPending",
		"GetInboxNumItems", "GetInboxHeaderInfo", "GetInboxInvoiceInfo", "GetInboxItem", "GetInboxItemLink",
		"TakeInboxMoney", "TakeInboxItem", "AutoLootMailItem", "CheckInbox", "DeleteInboxItem",
	},
	["API: Loot & Money"] = {
		"GetMoney", "GetNumLootItems", "GetLootSlotInfo", "GetLootSlotLink", "GetLootSlotType", "GetLootSourceInfo",
		"LootSlot", "GetLootInfo", "C_Loot", "C_CurrencyInfo.GetCoinTextureString", "GetCoinTextureString",
		"C_Spell.GetSpellName", "C_Spell.GetSpellInfo",
	},
	["API: Merchant"] = {
		"C_MerchantFrame.GetItemInfo", "C_MerchantFrame.GetNumJunkItems", "C_MerchantFrame.SellAllJunkItems",
		"C_MerchantFrame.IsMerchantItemRefundable", "GetMerchantNumItems", "GetMerchantItemLink", "GetMerchantItemID",
		"BuyMerchantItem", "GetRepairAllCost", "RepairAllItems", "CanMerchantRepair", "GetMerchantItemInfo",
	},
	["API: Comms & Misc"] = {
		"C_ChatInfo.SendAddonMessage", "C_ChatInfo.RegisterAddonMessagePrefix", "C_ChatInfo.IsAddonMessagePrefixRegistered",
		"C_Timer.After", "C_Timer.NewTicker", "C_Timer.NewTimer",
		"C_AddOns.IsAddOnLoaded", "C_AddOns.LoadAddOn", "C_AddOns.GetAddOnMetadata",
		"C_EncodingUtil", "C_EncodingUtil.CompressString", "C_EncodingUtil.SerializeCBOR",
		"Settings.RegisterCanvasLayoutCategory", "Settings.RegisterAddOnCategory", "Settings.RegisterVerticalLayoutCategory",
		"C_PlayerInteractionManager.IsInteractingWithNpcOfType", "Enum.PlayerInteractionType",
		"issecretvalue", "canaccessvalue", "ChatFrameUtil.AddMessageEventFilter", "ChatFrame_AddMessageEventFilter",
		"ScrollUtil", "CreateScrollBoxListLinearView", "CreateDataProvider", "Menu.ModifyMenu", "MenuUtil",
		"IsInGuild", "IsInInstance", "InCombatLockdown", "GetNormalizedRealmName", "UnitFactionGroup",
		"C_Map.GetBestMapForUnit", "debugprofilestop",
	},
}

local EVENTS = {
	-- AH
	"AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED", "REPLICATE_ITEM_LIST_UPDATE", "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED",
	"COMMODITY_SEARCH_RESULTS_UPDATED", "ITEM_SEARCH_RESULTS_UPDATED", "OWNED_AUCTIONS_UPDATED",
	"AUCTION_HOUSE_AUCTION_CREATED", "AUCTION_CANCELED", "COMMODITY_PRICE_UPDATED", "COMMODITY_PRICE_UNAVAILABLE",
	"COMMODITY_PURCHASE_SUCCEEDED", "COMMODITY_PURCHASE_FAILED", "AUCTION_HOUSE_PURCHASE_COMPLETED",
	"AUCTION_HOUSE_THROTTLED_SYSTEM_READY", "AUCTION_HOUSE_NEW_BID_RECEIVED",
	-- interaction / money
	"PLAYER_INTERACTION_MANAGER_FRAME_SHOW", "PLAYER_INTERACTION_MANAGER_FRAME_HIDE", "PLAYER_MONEY",
	"MERCHANT_SHOW", "MERCHANT_CLOSED", "TRADE_SHOW", "TRADE_CLOSED", "TRADE_MONEY_CHANGED", "TRADE_ACCEPT_UPDATE",
	"QUEST_TURNED_IN", "QUEST_LOOT_RECEIVED", "BANKFRAME_OPENED", "BANKFRAME_CLOSED",
	-- loot
	"LOOT_READY", "LOOT_OPENED", "LOOT_SLOT_CLEARED", "LOOT_CLOSED", "CHAT_MSG_LOOT", "CHAT_MSG_MONEY",
	"CHAT_MSG_SYSTEM", "BAG_UPDATE_DELAYED", "UNIT_SPELLCAST_SUCCEEDED", "SHOW_LOOT_TOAST",
	-- items
	"GET_ITEM_INFO_RECEIVED", "ITEM_DATA_LOAD_RESULT",
	-- mail
	"MAIL_SHOW", "MAIL_CLOSED", "MAIL_INBOX_UPDATE", "MAIL_SUCCESS", "MAIL_FAILED", "UPDATE_PENDING_MAIL",
	-- trade skills
	"TRADE_SKILL_SHOW", "TRADE_SKILL_CLOSE", "TRADE_SKILL_LIST_UPDATE", "TRADE_SKILL_DATA_SOURCE_CHANGED",
	"NEW_RECIPE_LEARNED", "SKILL_LINES_CHANGED", "CRAFT_SHOW",
	-- misc
	"CHAT_MSG_ADDON", "ADDON_ACTION_BLOCKED", "ADDON_ACTION_FORBIDDEN", "UI_ERROR_MESSAGE", "UI_INFO_MESSAGE",
	"ZONE_CHANGED_NEW_AREA", "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED", "GUILD_ROSTER_UPDATE",
}

-- Namespaces whose full function list we dump, so the design can use real names.
local NAMESPACES = {
	"C_AuctionHouse", "C_TradeSkillUI", "C_TooltipInfo", "C_Mail", "C_Item", "C_Container", "C_MerchantFrame",
	"C_Timer", "C_EncodingUtil", "C_PlayerInteractionManager", "C_ChatInfo", "C_Bank", "C_Loot", "C_CraftingOrders",
}

local LIBS = {
	"LibStub", "CallbackHandler-1.0", "AceAddon-3.0", "AceEvent-3.0", "AceTimer-3.0", "AceDB-3.0",
	"AceConsole-3.0", "AceSerializer-3.0", "AceComm-3.0", "LibDeflate",
}

local function environment()
	local S = "Environment"
	Report:ResetSection(S)
	local version, build, date, iface = GetBuildInfo()
	Report:Set(S, "GetBuildInfo", Report.INFO, string.format("%s / %s / %s / %s", tostring(version), tostring(build), tostring(date), tostring(iface)))
	Report:Set(S, "WOW_PROJECT_ID", Report.INFO, string.format(
		"%s (MAINLINE=%s, CAMELOT=%s, CLASSIC=%s)",
		tostring(_G.WOW_PROJECT_ID), tostring(_G.WOW_PROJECT_MAINLINE), tostring(_G.WOW_PROJECT_CAMELOT), tostring(_G.WOW_PROJECT_CLASSIC)
	))
	Report:Set(S, "Locale", Report.INFO, GetLocale())
	local faction = UnitFactionGroup("player")
	Report:Set(S, "Price scope key", Report.INFO, ns.DB:ScopeKey())
	Report:Set(S, "Player name forms", Report.INFO, string.format(
		"UnitName='%s' GetUnitName(full)='%s' PlayerFullName='%s'",
		S_(UnitName("player")), S_(GetUnitName and GetUnitName("player", true)), S_(Compat.PlayerFullName())))
	local fullName, fullRealm = UnitFullName("player")
	local guid = UnitGUID("player")
	local guidServer = guid and not Compat.IsSecret(guid) and string.match(guid, "^Player%-(%d+)%-") or "?"
	Report:Set(S, "Realm name sources", Report.INFO, string.format(
		"GetNormalizedRealmName='%s' GetRealmName='%s' UnitFullName realm='%s' GetRealmID=%s GUID server id=%s",
		S_(GetNormalizedRealmName and GetNormalizedRealmName()), S_(GetRealmName()), S_(fullRealm),
		S_(GetRealmID and GetRealmID()), S_(guidServer)))
	local connected = GetAutoCompleteRealms and GetAutoCompleteRealms()
	Report:Set(S, "Connected realms", Report.INFO, type(connected) == "table" and (#connected .. ": " .. table.concat(connected, ", ")) or S_(connected))
	local _, class = UnitClass("player")
	Report:Set(S, "Character", Report.INFO, string.format("level %d %s", UnitLevel("player"), tostring(class)))
	if GetProfessions then
		local names = {}
		for _, idx in ipairs({ GetProfessions() }) do
			if idx and GetProfessionInfo then
				local name, _, rank, maxRank, _, _, skillLine = GetProfessionInfo(idx)
				names[#names + 1] = string.format("%s %s/%s (skillLine %s)", tostring(name), tostring(rank), tostring(maxRank), tostring(skillLine))
			end
		end
		Report:Set(S, "Professions", Report.INFO, #names > 0 and table.concat(names, "; ") or "none")
	end
	if _G.AUCTION_DURATION_ONE then
		Report:Set(S, "AH duration labels", Report.INFO, string.format("%s / %s / %s", tostring(_G.AUCTION_DURATION_ONE), tostring(_G.AUCTION_DURATION_TWO), tostring(_G.AUCTION_DURATION_THREE)))
	end
	local uiAddons = {}
	for _, name in ipairs({ "Blizzard_AuctionHouseUI", "Blizzard_Professions", "Blizzard_TradeSkillUI", "Blizzard_CraftUI" }) do
		local exists = C_AddOns and C_AddOns.DoesAddOnExist and C_AddOns.DoesAddOnExist(name)
		local loaded = C_AddOns and C_AddOns.IsAddOnLoaded and C_AddOns.IsAddOnLoaded(name)
		uiAddons[#uiAddons + 1] = string.format("%s exists=%s loaded=%s", name, tostring(exists), tostring(loaded))
	end
	Report:Set(S, "Blizzard UI addons", Report.INFO, table.concat(uiAddons, "; "))
end

local function libraries()
	local S = "Libraries"
	Report:ResetSection(S)
	for _, name in ipairs(LIBS) do
		if name == "LibStub" then
			Report:Set(S, name, _G.LibStub and Report.OK or Report.MISSING, _G.LibStub and ("minor " .. tostring(_G.LibStub.minor)) or nil)
		else
			local lib, minor = LibStub:GetLibrary(name, true)
			Report:Set(S, name, lib and Report.OK or Report.MISSING, lib and ("minor " .. tostring(minor)) or nil)
		end
	end
	-- Round-trip serializer + compressor (the guild-sync and history-compression path).
	local ok, detail = pcall(function()
		local Ser = LibStub("AceSerializer-3.0")
		local LD = LibStub("LibDeflate")
		local payload = { a = 1, b = "two", c = { 3, 4, 5 } }
		local s = Ser:Serialize(payload)
		local packed = LD:EncodeForWoWAddonChannel(LD:CompressDeflate(s))
		local back = LD:DecompressDeflate(LD:DecodeForWoWAddonChannel(packed))
		local ok2, out = Ser:Deserialize(back)
		assert(ok2 and out.b == "two" and out.c[3] == 5, "round trip mismatch")
		return string.format("serialized %d bytes, packed %d bytes", #s, #packed)
	end)
	Report:Set(S, "Serialize+Deflate round trip", ok and Report.OK or Report.FAIL, detail)
	if C_EncodingUtil and C_EncodingUtil.CompressString then
		local ok3, res = pcall(function()
			local c = C_EncodingUtil.CompressString(string.rep("wowconomist ", 50))
			return "compressed 600 -> " .. #c .. " bytes"
		end)
		Report:Set(S, "C_EncodingUtil.CompressString", ok3 and Report.OK or Report.FAIL, res)
	end
end

local function apis()
	for section, list in pairs(APIS) do
		Report:ResetSection(section)
		for _, path in ipairs(list) do
			local v = Compat.Resolve(path)
			local legacy = LEGACY[path]
			if v ~= nil then
				Report:Set(section, path, Report.OK, type(v) ~= "function" and type(v) or nil)
			else
				Report:Set(section, path, legacy and Report.INFO or Report.MISSING, legacy and "legacy, absent (expected)" or nil)
			end
		end
	end
end

local function events()
	local S = "Events"
	Report:ResetSection(S)
	local f = CreateFrame("Frame")
	for _, ev in ipairs(EVENTS) do
		local ok, err = Compat.SafeRegister(f, ev)
		if ok then
			Report:Set(S, ev, Report.OK)
		elseif LEGACY[ev] then
			Report:Set(S, ev, Report.INFO, "legacy, absent (expected)")
		else
			Report:Set(S, ev, Report.MISSING, err:sub(1, 80))
		end
	end
	f:UnregisterAllEvents()
end

local function namespaces()
	local S = "Namespaces"
	Report:ResetSection(S)
	for _, ns_ in ipairs(NAMESPACES) do
		local t = _G[ns_]
		if type(t) == "table" then
			local names = Compat.SortedKeys(t)
			Report:Set(S, ns_, Report.INFO, string.format("(%d) %s", #names, table.concat(names, ", ")))
		else
			Report:Set(S, ns_, Report.MISSING)
		end
	end
end

-- Looks for anything that reveals the Forever server type (PvE / PvE-RP / PvP / PvP-RP), so the
-- per-character choice can become automatic. None of these revealed it on build 71619.
local SAFE_TYPE_GETTERS = {
	"GetRealmID", "GetNativeRealmID", "GetServerExpansionLevel", "IsOnTournamentRealm",
	"C_PlayerInfo.IsPlayerInRPE", "C_GameRules.GetCurrentEventRealmQueues",
}

local function serverType()
	local S = "Server type"
	Report:ResetSection(S)
	Report:Set(S, "Chosen for this character", Report.INFO, S_(ns.DB:ServerType() or "not set"))
	Report:Set(S, "GUID server id", Report.INFO, S_(Compat.ServerID()))
	local learned = {}
	for sid, t in pairs(ns.DB.global.serverTypes or {}) do
		learned[#learned + 1] = sid .. "=" .. t
	end
	table.sort(learned)
	Report:Set(S, "Learned server ids", Report.INFO, #learned > 0 and table.concat(learned, ", ") or "none")
	for _, cvar in ipairs({ "realmName", "realmList", "portal", "lastSelectedRealm", "realmType" }) do
		local ok, v = pcall(GetCVar, cvar)
		Report:Set(S, "CVar " .. cvar, Report.INFO, ok and S_(v) or "error")
	end
	if C_PvP and C_PvP.IsWarModeDesired then
		Report:Set(S, "War mode desired", Report.INFO, S_(C_PvP.IsWarModeDesired()))
	end
	-- A fixed list of getters already shown to be safe to call. Never call functions found by a
	-- name scan: some are restricted to Blizzard's UI and trigger the "blocked action" popup.
	for _, path in ipairs(SAFE_TYPE_GETTERS) do
		local fn = Compat.Resolve(path)
		if type(fn) == "function" then
			local ok, a, b = pcall(fn)
			Report:Set(S, path .. "()", Report.INFO, ok and (S_(a) .. (b ~= nil and (" | " .. S_(b)) or "")) or "error")
		end
	end
end

function Static:Run()
	environment()
	serverType()
	libraries()
	apis()
	events()
	namespaces()
end
