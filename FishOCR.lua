-- FishOCR
-- Displays fishing event messages in a fixed, OCR-friendly frame.
-- Position is configurable as a fraction of screen width/height (0.0 to 1.0).
-- Vanilla 1.12 compatible (Turtle WoW)

local DEFAULTS = { xFrac = 0.5, yFrac = 0.7, width = 240, height = 30 }

FishOCRDB = FishOCRDB or {}
for k, v in pairs(DEFAULTS) do
    if FishOCRDB[k] == nil then FishOCRDB[k] = v end
end

local FADE_DURATION = 3.0  -- seconds before the frame fades out

-- Maps phrase patterns to OCR tokens (case-insensitive match)
local FISH_PATTERNS = {
    { pattern = "no fish are hooked",           token = "MISS"   },
    { pattern = "your fish got away",           token = "ESCAPE" },
    { pattern = "must have a fishing pole",     token = "NOPOLE" },
    { pattern = "no fishing pole equipped",     token = "NOPOLE" },
    { pattern = "you receive loot",             token = "LOOT"   },
    { pattern = "you perform fishing",          token = "FISHING"},
    { pattern = "didn't land in fishable",      token = "LAND"   },
    -- Fishing Buddy lure feedback (order matters: specific before substrings)
    { pattern = "lure already applied",         token = "LURE_OLD" },
    { pattern = "applied lure",                 token = "LURE_NEW" },
    { pattern = "no lure found in bags",        token = "NOLURE" },
}

local function getFishingToken(msg)
    if not msg then return nil end
    local lower = string.lower(msg)
    for _, entry in ipairs(FISH_PATTERNS) do
        if string.find(lower, entry.pattern) then
            local token = entry.token
            if token == "LURE_OLD" then
                local hasLure, expirationMs = GetWeaponEnchantInfo()
                if hasLure and expirationMs then
                    token = string.format("LURE_OLD-%03d", math.floor(expirationMs / 1000))
                end
            end
            return token
        end
    end
    return nil
end

------------------------------------------------------------------------
-- Vanilla-compatible timer (no C_Timer)
------------------------------------------------------------------------

local function newTimer(delay, callback)
    local t = CreateFrame("Frame")
    local elapsed = 0
    t:SetScript("OnUpdate", function()
        elapsed = elapsed + arg1
        if elapsed >= delay then
            t:SetScript("OnUpdate", nil)
            callback()
        end
    end)
    return t
end

local function cancelTimer(t)
    if t then
        t:SetScript("OnUpdate", nil)
    end
end

------------------------------------------------------------------------
-- Frame construction
------------------------------------------------------------------------

local frame = CreateFrame("Frame", "FishOCRFrame", UIParent)
frame:SetWidth(FishOCRDB.width)
frame:SetHeight(FishOCRDB.height)
frame:SetFrameStrata("HIGH")

-- Fully opaque black background (vanilla: SetTexture accepts r,g,b,a)
local bg = frame:CreateTexture(nil, "BACKGROUND")
bg:SetAllPoints(frame)
bg:SetTexture(0, 0, 0, 1)

-- White text, no outline, clean for OCR
local label = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
label:SetAllPoints(frame)
label:SetJustifyH("CENTER")
label:SetJustifyV("MIDDLE")
label:SetTextColor(1, 1, 1, 1)
label:SetFont("Fonts\\FRIZQT__.TTF", 16, "")

frame:Hide()

local fadeTimer = nil
local debugMode = false
local enabled = true
local calibrating = false

local function positionFrame()
    local sw = GetScreenWidth()
    local sh = GetScreenHeight()
    local db = FishOCRDB
    frame:SetWidth(db.width)
    frame:SetHeight(db.height)
    frame:ClearAllPoints()
    frame:SetPoint("CENTER", UIParent, "BOTTOMLEFT",
        sw * db.xFrac,
        sh * (1 - db.yFrac)
    )
end

local function showMessage(msg)
    if not enabled then return end
    calibrating = false
    positionFrame()
    label:SetText(msg)
    frame:SetAlpha(1)
    frame:Show()

    cancelTimer(fadeTimer)
    fadeTimer = newTimer(FADE_DURATION, function()
        UIFrameFadeOut(frame, 0.5, 1, 0)
        fadeTimer = newTimer(0.6, function()
            frame:Hide()
            fadeTimer = nil
        end)
    end)
end

------------------------------------------------------------------------
-- Hook UIErrorsFrame to catch messages that bypass the event system
------------------------------------------------------------------------

local origErrorsAddMessage = UIErrorsFrame.AddMessage
UIErrorsFrame.AddMessage = function(self, msg, r, g, b, id)
    if debugMode then
        DEFAULT_CHAT_FRAME:AddMessage("|cffff9900FishOCR ERRORS|r " .. tostring(msg))
    end
    local token = getFishingToken(msg)
    if token then showMessage(token) end
    return origErrorsAddMessage(self, msg, r, g, b, id)
end

-- Hook all chat frames to catch messages regardless of which frame they go to
local function hookChatFrame(cf)
    local orig = cf.AddMessage
    cf.AddMessage = function(self, msg, r, g, b, id)
        if msg and not string.find(msg, "FishOCR") then
            if debugMode then
                orig(DEFAULT_CHAT_FRAME, "|cffff9900FishOCR CHAT|r " .. tostring(msg))
            end
            local token = getFishingToken(msg)
            if token then showMessage(token) end
        end
        return orig(self, msg, r, g, b, id)
    end
end

for i = 1, 7 do
    local cf = getglobal("ChatFrame" .. i)
    if cf then hookChatFrame(cf) end
end

------------------------------------------------------------------------
-- Event handling
-- Vanilla UI_ERROR_MESSAGE fires as (message) — just arg1
------------------------------------------------------------------------

local events = CreateFrame("Frame")
events:RegisterEvent("CHAT_MSG_SYSTEM")
events:RegisterEvent("CHAT_MSG_COMBAT_MISC_INFO")
events:RegisterEvent("CHAT_MSG_LOOT")
events:RegisterEvent("CHAT_MSG_COMBAT_SELF_MISSES")
events:RegisterEvent("CHAT_MSG_SPELL_SELF_DAMAGE")
events:RegisterEvent("UI_ERROR_MESSAGE")
events:RegisterEvent("ADDON_LOADED")

-- Vanilla 1.12: OnEvent receives no arguments; event name and args are globals
events:SetScript("OnEvent", function()
    if event == "ADDON_LOADED" and arg1 == "FishOCR" then
        FishOCRDB = FishOCRDB or {}
        for k, v in pairs(DEFAULTS) do
            if FishOCRDB[k] == nil then FishOCRDB[k] = v end
        end
        positionFrame()
        return
    end

    if debugMode and event ~= "ADDON_LOADED" then
        DEFAULT_CHAT_FRAME:AddMessage("|cffff9900FishOCR DEBUG|r [" .. tostring(event) .. "] " .. tostring(arg1))
    end

    local token = getFishingToken(arg1)
    if token then showMessage(token) end
end)

------------------------------------------------------------------------
-- Slash commands:  /focr x y [width height]
--   /focr debug   toggle debug logging
------------------------------------------------------------------------

SLASH_FOCR1 = "/focr"
SlashCmdList["FOCR"] = function(args)
    if args == "debug" then
        debugMode = not debugMode
        DEFAULT_CHAT_FRAME:AddMessage("|cff00ff00FishOCR|r debug " .. (debugMode and "ON" or "OFF"))
        return
    end

    if args == "enable" then
        enabled = true
        DEFAULT_CHAT_FRAME:AddMessage("|cff00ff00FishOCR|r enabled")
        return
    end

    if args == "disable" then
        enabled = false
        cancelTimer(fadeTimer)
        frame:Hide()
        DEFAULT_CHAT_FRAME:AddMessage("|cff00ff00FishOCR|r disabled")
        return
    end

    if args == "calibrate" then
        calibrating = not calibrating
        if calibrating then
            positionFrame()
            label:SetText("LURE_OLD-999")
            frame:SetAlpha(1)
            frame:Show()
            cancelTimer(fadeTimer)
            fadeTimer = nil
        else
            frame:Hide()
        end
        DEFAULT_CHAT_FRAME:AddMessage("|cff00ff00FishOCR|r calibrate " .. (calibrating and "ON" or "OFF"))
        return
    end

    if args == "reset" then
        for k, v in pairs(DEFAULTS) do FishOCRDB[k] = v end
        positionFrame()
        showMessage("RESET")
        DEFAULT_CHAT_FRAME:AddMessage("|cff00ff00FishOCR|r reset to defaults")
        return
    end

    local parts = {}
    for v in string.gmatch(args, "%S+") do
        table.insert(parts, tonumber(v))
    end

    local x, y, w, h = parts[1], parts[2], parts[3], parts[4]

    if not x or not y then
        DEFAULT_CHAT_FRAME:AddMessage(
            "|cff00ff00FishOCR|r  /focr <x> <y> [width] [height]" ..
            "\n  x/y = screen fraction 0.0-1.0  (e.g. 0.5 0.7)" ..
            "\n  Current: x=" .. FishOCRDB.xFrac ..
                      " y=" .. FishOCRDB.yFrac ..
                      " w=" .. FishOCRDB.width ..
                      " h=" .. FishOCRDB.height
        )
        return
    end

    FishOCRDB.xFrac  = math.max(0, math.min(1, x))
    FishOCRDB.yFrac  = math.max(0, math.min(1, y))
    if w then FishOCRDB.width  = math.max(50, w) end
    if h then FishOCRDB.height = math.max(20, h) end

    positionFrame()
    showMessage("FishOCR positioned here")
    DEFAULT_CHAT_FRAME:AddMessage(
        "|cff00ff00FishOCR|r saved: x=" .. FishOCRDB.xFrac ..
        " y=" .. FishOCRDB.yFrac ..
        " w=" .. FishOCRDB.width ..
        " h=" .. FishOCRDB.height
    )
end
