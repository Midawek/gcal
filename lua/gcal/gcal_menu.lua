if not CLIENT then return end

GCAL = GCAL or {}
GCAL.Menu = GCAL.Menu or {}

GCAL.Menu.Loaded = true

local keepOpenConVar = CreateClientConVar("gcal_menu_keep_open", "1", true, false,
    "Keep the GCAL desktop window open after releasing the context menu key.")
local prideConVar = CreateClientConVar("gcal_pride", "0", true, false, "Enable GCAL's hidden pride theme.")

GCAL.Menu.DisabledAnims = GCAL.Menu.DisabledAnims or {}
GCAL.Menu.DisabledTPIK = GCAL.Menu.DisabledTPIK or {}
GCAL.Menu.CollapsedAddonGroups = GCAL.Menu.CollapsedAddonGroups or {}
GCAL.Menu.SoundOverrides = GCAL.Menu.SoundOverrides or {}
GCAL.Menu.AnimSearch = GCAL.Menu.AnimSearch or ""

local buildCache

local function SortedAnimNames()
    if buildCache and buildCache.names then return buildCache.names end
    local names = {}

    for name in pairs(GCAL.Anims or {}) do
        names[#names + 1] = name
    end

    table.sort(names, function(a, b)
        return string.lower(tostring(a)) < string.lower(tostring(b))
    end)

    if buildCache then buildCache.names = names end
    return names
end

local function TrackCount()
    return table.Count(GCAL.ActiveTracks or {})
end

local function FirstTrackName()
    for id, track in pairs(GCAL.ActiveTracks or {}) do
        return tostring(id), track and tostring(track.name or "unknown") or "unknown"
    end

    return nil, nil
end

local function AnimCookieKey(prefix, name)
    return prefix .. string.gsub(tostring(name), "[^%w_]", "_")
end

local function CachedAnimFlag(cache, prefix, name)
    if type(name) ~= "string" then
        return true
    end

    if cache[name] ~= nil then
        return not cache[name]
    end

    local enabled = cookie.GetNumber(AnimCookieKey(prefix, name), 1) ~= 0

    cache[name] = not enabled
    return enabled
end

local function StoreAnimFlag(cache, prefix, name, enabled)
    cache[name] = not enabled

    local key = AnimCookieKey(prefix, name)
    if enabled then
        cookie.Delete(key)
    else
        cookie.Set(key, "0")
    end
end

local function AnimEnabled(name)
    return CachedAnimFlag(GCAL.Menu.DisabledAnims, "gcal_anim_enabled_", name)
end

function GCAL:IsAnimEnabled(name)
    return AnimEnabled(name)
end

function GCAL:IsAnimSuppressed(name)
    return not AnimEnabled(name)
end

local function AnimTPIKEnabled(name)
    return CachedAnimFlag(GCAL.Menu.DisabledTPIK, "gcal_anim_tpik_enabled_", name)
end

function GCAL:IsAnimTPIKEnabled(name)
    return AnimTPIKEnabled(name)
end

local function SetAnimTPIKEnabled(name, enabled)
    StoreAnimFlag(GCAL.Menu.DisabledTPIK, "gcal_anim_tpik_enabled_", name, enabled)
end

local function SetGroupTPIKEnabled(names, enabled)
    for _, name in ipairs(names) do
        SetAnimTPIKEnabled(name, enabled)
    end
end

local function AnimSoundOverride(name)
    if type(name) ~= "string" then
        return nil
    end

    if GCAL.Menu.SoundOverrides[name] ~= nil then
        return GCAL.Menu.SoundOverrides[name] ~= "" and GCAL.Menu.SoundOverrides[name] or nil
    end

    local value = cookie.GetString(AnimCookieKey("gcal_anim_sound_", name), "")

    GCAL.Menu.SoundOverrides[name] = value
    return value ~= "" and value or nil
end

function GCAL:GetAnimSoundOverride(name)
    return AnimSoundOverride(name)
end

local function SetAnimSoundOverride(name, soundPath)
    soundPath = string.Trim(tostring(soundPath or ""))
    GCAL.Menu.SoundOverrides[name] = soundPath

    local key = AnimCookieKey("gcal_anim_sound_", name)
    if soundPath == "" then
        cookie.Delete(key)
    else
        cookie.Set(key, soundPath)
    end
end

local function SetAnimEnabled(name, enabled)
    StoreAnimFlag(GCAL.Menu.DisabledAnims, "gcal_anim_enabled_", name, enabled)

    if not enabled then
        for _, id in ipairs(GCAL:GetActiveTrackIDs()) do
            local track = GCAL.ActiveTracks[id]
            if track and track.name == name then
                GCAL:StopTrack(id, true)
            end
        end
    end
end

local function SetAllAnimsEnabled(enabled)
    for _, name in ipairs(SortedAnimNames()) do
        SetAnimEnabled(name, enabled)
    end
end

local function SetGroupEnabled(names, enabled)
    for _, name in ipairs(names) do
        SetAnimEnabled(name, enabled)
    end
end

local function AnimSearchQuery()
    if buildCache and buildCache.query then return buildCache.query end
    local query = string.Trim(string.lower(tostring(GCAL.Menu.AnimSearch or "")))
    if buildCache then buildCache.query = query end
    return query
end

local function AnimMatchesSearch(name, anim, addonName)
    local query = AnimSearchQuery()
    if query == "" then return true end

    local haystack = string.lower(table.concat({
        tostring(name or ""),
        tostring(addonName or ""),
        tostring(anim and anim.model or ""),
        tostring(anim and anim.sequence or "")
    }, " "))

    return string.find(haystack, query, 1, true) ~= nil
end

local function AnimAddonName(anim)
    return tostring(anim and (anim.addon_name or anim.addon or anim.source_addon) or "Other")
end

local function SortedAnimGroups()
    if buildCache and buildCache.groupNames then return buildCache.groupNames, buildCache.groups end
    local groups = {}

    for _, name in ipairs(SortedAnimNames()) do
        local anim = GCAL.Anims[name] or {}
        local addonName = AnimAddonName(anim)

        groups[addonName] = groups[addonName] or {}
        groups[addonName][#groups[addonName] + 1] = name
    end

    local names = {}
    for addonName in pairs(groups) do
        names[#names + 1] = addonName
    end

    table.sort(names, function(a, b)
        return string.lower(a) < string.lower(b)
    end)

    if buildCache then buildCache.groupNames, buildCache.groups = names, groups end
    return names, groups
end

local function MatchedGroupAnims(groupAnims, addonName)
    local matchedAnims = {}
    for _, name in ipairs(groupAnims) do
        local anim = GCAL.Anims[name] or {}
        if AnimMatchesSearch(name, anim, addonName) then
            matchedAnims[#matchedAnims + 1] = name
        end
    end

    return matchedAnims
end

local function GroupHasLegacyAnim(names)
    for _, name in ipairs(names) do
        local anim = GCAL.Anims[name]
        if anim and anim.legacy then return true end
    end

    return false
end

local function WithoutLegacyAnims(names)
    local kept = {}
    for _, name in ipairs(names) do
        local anim = GCAL.Anims[name]
        if not (anim and anim.legacy) then
            kept[#kept + 1] = name
        end
    end

    return kept
end

local function DebugEnabled()
    return GCAL.Debug:GetBool()
end

local function KeepOpenEnabled()
    return keepOpenConVar:GetBool()
end

local function ConflictPopupEnabled()
    local conflictPopupConVar = GetConVar("gcal_conflict_popup")
    return conflictPopupConVar == nil or conflictPopupConVar:GetBool()
end

local function ThirdPersonEnabled()
    return GCAL:IsThirdPersonEnabled()
end

local function PlaybackSpeed()
    return GCAL.PlaybackSpeed:GetFloat()
end

local function SoundsMuted()
    return GCAL.MuteSounds:GetBool()
end

local function SoundPitch()
    return GCAL.SoundPitch:GetInt()
end

local pitchPresets = {
    {value = 75, label = "deep"},
    {value = 100, label = "normal"},
    {value = 140, label = "squeaky"}
}

local function NearestPresetIndex(values, current, key)
    local best = 1
    local bestDistance = math.huge

    for i, value in ipairs(values) do
        local compare = key and value[key] or value
        local distance = math.abs(compare - current)
        if distance < bestDistance then
            best = i
            bestDistance = distance
        end
    end

    return best
end

local function NextPresetIndex(values, current, key)
    return NearestPresetIndex(values, current, key) % #values + 1
end

local function CurrentPitchLabel()
    return pitchPresets[NearestPresetIndex(pitchPresets, SoundPitch(), "value")].label
end

local adjustmentFields = {
    {key = "pos_x", convar = "gcal_anim_offset_x", label = "Offset X", min = -20, max = 20, decimals = 2},
    {key = "pos_y", convar = "gcal_anim_offset_y", label = "Offset Y", min = -20, max = 20, decimals = 2},
    {key = "pos_z", convar = "gcal_anim_offset_z", label = "Offset Z", min = -20, max = 20, decimals = 2},
    {key = "ang_p", convar = "gcal_anim_angle_p", label = "Pitch", min = -45, max = 45, decimals = 1},
    {key = "ang_y", convar = "gcal_anim_angle_y", label = "Yaw", min = -45, max = 45, decimals = 1},
    {key = "ang_r", convar = "gcal_anim_angle_r", label = "Roll", min = -45, max = 45, decimals = 1}
}

local tpikAdjustmentFields = {
    {key = "tpik_pos_x", convar = "gcal_tpik_offset_x", label = "TPIK Offset X", min = -20, max = 20, decimals = 2},
    {key = "tpik_pos_y", convar = "gcal_tpik_offset_y", label = "TPIK Offset Y", min = -20, max = 20, decimals = 2},
    {key = "tpik_pos_z", convar = "gcal_tpik_offset_z", label = "TPIK Offset Z", min = -20, max = 20, decimals = 2},
    {key = "tpik_ang_p", convar = "gcal_tpik_angle_p", label = "TPIK Pitch", min = -45, max = 45, decimals = 1},
    {key = "tpik_ang_y", convar = "gcal_tpik_angle_y", label = "TPIK Yaw", min = -45, max = 45, decimals = 1},
    {key = "tpik_ang_r", convar = "gcal_tpik_angle_r", label = "TPIK Roll", min = -45, max = 45, decimals = 1},
    {key = "tpik_target_radius_add", convar = "gcal_tpik_target_radius_add", label = "TPIK Target Radius +/-",
        min = -38, max = 80, decimals = 1},
    {key = "tpik_smoothing_add", convar = "gcal_tpik_smoothing_add", label = "TPIK Smoothing +/-",
        min = -18, max = 42, decimals = 1}
}

local adjustmentFieldGroups = {
    {title = "VIEWMODEL", fields = adjustmentFields,
        tooltip = "Global adjustment applied to every GCAL firstperson animation."},
    {title = "THIRDPERSON TPIK", fields = tpikAdjustmentFields,
        tooltip = "Global adjustment applied to GCAL thirdperson TPIK solving."}
}

local function EachAdjustmentField(callback)
    for _, group in ipairs(adjustmentFieldGroups) do
        for _, field in ipairs(group.fields) do
            callback(field, group)
        end
    end
end

local function GlobalAdjustmentValue(field)
    local convar = GetConVar(field.convar)
    return convar and convar:GetFloat() or 0
end

local function SetGlobalAdjustmentValue(field, value)
    RunConsoleCommand(field.convar, tostring(math.Round(tonumber(value) or 0, field.decimals)))
end

local function ResetGlobalAdjustments()
    EachAdjustmentField(function(field)
        RunConsoleCommand(field.convar, "0")
    end)
end

local function LocalAdjustmentValue(name, field)
    return GCAL:GetAnimationAdjustmentValue(name, field.key)
end

local cloneAdjustmentKeys = {"clone_offset_x", "clone_offset_y", "clone_offset_z"}

local function HasLocalAdjustments(name)
    for _, group in ipairs(adjustmentFieldGroups) do
        for _, field in ipairs(group.fields) do
            if math.abs(LocalAdjustmentValue(name, field)) > 0.001 then
                return true
            end
        end
    end

    for _, key in ipairs(cloneAdjustmentKeys) do
        if math.abs(GCAL:GetAnimationAdjustmentValue(name, key)) > 0.001 then
            return true
        end
    end

    return false
end

local PANEL_PAD = 16
local ROW_TALL = 30
local ROW_GAP = 4

surface.CreateFont("GCAL.Menu.Title", {
    font = "Coolvetica",
    size = 26,
    weight = 500,
    extended = true
})

surface.CreateFont("GCAL.Menu.Subtitle", {
    font = "Roboto",
    size = 14,
    weight = 700,
    extended = true
})

surface.CreateFont("GCAL.Menu.Body", {
    font = "Roboto",
    size = 15,
    weight = 500,
    extended = true
})

surface.CreateFont("GCAL.Menu.Small", {
    font = "Roboto",
    size = 13,
    weight = 700,
    extended = true
})

local colBg = Color(14, 16, 21, 242)
local colPanel = Color(22, 25, 32, 248)
local colPanelSoft = Color(30, 35, 44, 238)
local colColumn = Color(19, 22, 28, 205)
local colHeader = Color(27, 33, 41, 245)
local colLine = Color(110, 126, 148, 78)
local colText = Color(239, 243, 248)
local colMuted = Color(151, 163, 177)
local colAccent = Color(102, 207, 177)
local colWarn = Color(241, 181, 103)
local colBad = Color(236, 116, 121)
local colFrame = Color(10, 12, 16, 252)
local colEmpty = Color(28, 33, 43, 210)
local logoMaterial = Material("gcal/logo", "smooth")
local prideLogoMaterial = Material("gcal/pridelogo", "smooth")
local defaultAccent = Color(102, 207, 177)
local prideColors = {
    Color(228, 3, 3),
    Color(255, 140, 0),
    Color(255, 237, 0),
    Color(0, 128, 38),
    Color(0, 77, 255),
    Color(117, 7, 135)
}

GCAL.Menu.LedFrac = GCAL.Menu.LedFrac or {}
GCAL.Menu.CollapsedSections = GCAL.Menu.CollapsedSections or {}

local function Alpha(color, alpha)
    return Color(color.r, color.g, color.b, alpha)
end

local alphaScratch = Color(255, 255, 255, 255)
local lerpScratch = Color(255, 255, 255, 255)

local function AlphaTmp(color, alpha)
    alphaScratch.r = color.r
    alphaScratch.g = color.g
    alphaScratch.b = color.b
    alphaScratch.a = alpha
    return alphaScratch
end

local colPanelSoftDim = Alpha(colPanelSoft, 150)
local colMutedSoft = Alpha(colMuted, 200)
local colCloseIdle = Color(255, 255, 255, 8)
local colHoverWash = Color(255, 255, 255, 255)
local colScrollTrack = Color(255, 255, 255, 6)

local function LerpColor(t, from, to)
    lerpScratch.r = Lerp(t, from.r, to.r)
    lerpScratch.g = Lerp(t, from.g, to.g)
    lerpScratch.b = Lerp(t, from.b, to.b)
    lerpScratch.a = Lerp(t, from.a or 255, to.a or 255)
    return lerpScratch
end

local function Smooth(current, target, speed)
    return Lerp(math.min(FrameTime() * speed, 1), current, target)
end

local function FitText(text, font, maxWidth)
    surface.SetFont(font)
    if surface.GetTextSize(text) <= maxWidth then return text end

    for len = #text - 1, 1, -1 do
        local nextByte = string.byte(text, len + 1)
        if nextByte < 0x80 or nextByte >= 0xC0 then
            local candidate = string.sub(text, 1, len) .. "..."
            if surface.GetTextSize(candidate) <= maxWidth then
                return candidate
            end
        end
    end

    return "..."
end

local function PrideEnabled()
    return prideConVar:GetBool()
end

local prideScratch = Color(255, 255, 255, 255)

local function PrideGradientColor(fraction)
    fraction = fraction % 1

    local scaled = fraction * #prideColors
    local index = math.floor(scaled) + 1
    local blend = scaled - math.floor(scaled)
    local from = prideColors[index]
    local to = prideColors[index % #prideColors + 1]

    prideScratch.r = Lerp(blend, from.r, to.r)
    prideScratch.g = Lerp(blend, from.g, to.g)
    prideScratch.b = Lerp(blend, from.b, to.b)
    return prideScratch
end

local function PaintPrideLine(x, y, width, height)
    if not PrideEnabled() then
        surface.SetDrawColor(colAccent.r, colAccent.g, colAccent.b, 120)
        surface.DrawRect(x, y, width, height)
        return
    end

    local phase = (RealTime() * 0.12) % 1
    local sliceWidth = 4
    for sliceX = 0, width - 1, sliceWidth do
        local color = PrideGradientColor((sliceX / math.max(width, 1) + phase) % 1)
        surface.SetDrawColor(color)
        surface.DrawRect(x + sliceX, y, math.min(sliceWidth, width - sliceX), height)
    end
end

local function DrawPrideTitle(panel, text, font, x, y, fallbackColor)
    if not PrideEnabled() then
        draw.SimpleText(text, font, x, y, fallbackColor, TEXT_ALIGN_LEFT, TEXT_ALIGN_TOP)
        return
    end

    surface.SetFont(font)
    local textWidth, textHeight = surface.GetTextSize(text)
    local screenX, screenY = x, y
    if panel then screenX, screenY = panel:LocalToScreen(x, y) end
    local stripeWidth = 6
    local phase = (RealTime() * 0.12) % 1

    for stripeX = 0, textWidth - 1, stripeWidth do
        local color = PrideGradientColor((stripeX / math.max(textWidth - 1, 1) + phase) % 1)
        render.SetScissorRect(
            screenX + stripeX,
            screenY,
            math.min(screenX + stripeX + stripeWidth, screenX + textWidth),
            screenY + textHeight,
            true
        )
        draw.SimpleText(text, font, x, y, color, TEXT_ALIGN_LEFT, TEXT_ALIGN_TOP)
    end

    render.SetScissorRect(0, 0, 0, 0, false)
end

local accentFrame = -1
local function UpdateMenuAccent()
    local frame = FrameNumber()
    if accentFrame == frame then return end
    accentFrame = frame

    if PrideEnabled() then
        local rainbow = HSVToColor((RealTime() * 55) % 360, 0.72, 1)
        colAccent.r = rainbow.r
        colAccent.g = rainbow.g
        colAccent.b = rainbow.b
        return
    end

    colAccent.r = defaultAccent.r
    colAccent.g = defaultAccent.g
    colAccent.b = defaultAccent.b
end

local function PaintPill(x, y, w, h, color, text)
    draw.RoundedBox(5, x, y, w, h, AlphaTmp(color, 26))
    surface.SetDrawColor(color.r, color.g, color.b, 150)
    surface.DrawOutlinedRect(x, y, w, h, 1)
    draw.SimpleText(text, "GCAL.Menu.Small", x + w * 0.5, y + h * 0.5 - 1, color, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
end

local function DrawHeaderLogo(x, glow)
    local activeLogoMaterial = PrideEnabled() and prideLogoMaterial or logoMaterial
    if activeLogoMaterial:IsError() then return x end

    local logoAspect = activeLogoMaterial:Width() / math.max(activeLogoMaterial:Height(), 1)
    local logoMaxWidth = 112
    local logoMaxHeight = 58
    local logoWidth = math.min(logoMaxWidth, logoMaxHeight * logoAspect)
    local logoHeight = logoWidth / math.max(logoAspect, 0.01)
    local logoY = 15 + (logoMaxHeight - logoHeight) * 0.5

    surface.SetMaterial(activeLogoMaterial)
    if glow and PrideEnabled() then
        surface.SetDrawColor(colAccent.r, colAccent.g, colAccent.b, 24)
        surface.DrawTexturedRect(x - 2, logoY - 2, logoWidth + 4, logoHeight + 4)
    end
    surface.SetDrawColor(255, 255, 255, PrideEnabled() and 245 or 235)
    surface.DrawTexturedRect(x, logoY, logoWidth, logoHeight)

    return x + logoWidth + 14
end

local chevronBase = {{0, 0}, {0, 0}, {0, 0}}
local chevronPoly = {{x = 0, y = 0}, {x = 0, y = 0}, {x = 0, y = 0}}

local function DrawChevron(cx, cy, size, openFrac, color)
    local angle = math.rad(-90 * (1 - openFrac))
    local c, s = math.cos(angle), math.sin(angle)
    local top = -size * 0.4

    chevronBase[1][1], chevronBase[1][2] = -size, top
    chevronBase[2][1], chevronBase[2][2] = size, top
    chevronBase[3][1], chevronBase[3][2] = 0, size * 0.6

    for i = 1, 3 do
        local point = chevronBase[i]
        local out = chevronPoly[i]
        out.x = cx + point[1] * c - point[2] * s
        out.y = cy + point[1] * s + point[2] * c
    end

    draw.NoTexture()
    surface.SetDrawColor(color)
    surface.DrawPoly(chevronPoly)
end

local function PaintLed(x, y, tall, color, frac)
    surface.SetDrawColor(colMuted.r, colMuted.g, colMuted.b, 50 + 90 * (1 - frac))
    surface.DrawOutlinedRect(x, y, 3, tall, 1)
    if frac <= 0.01 then return end

    draw.RoundedBox(3, x - 2, y - 2, 7, tall + 4, AlphaTmp(color, 40 * frac))
    local fillTall = math.max(1, math.Round(tall * frac))
    draw.RoundedBox(1, x, y + tall - fillTall, 3, fillTall, AlphaTmp(color, 235))
end

GCAL.Menu.Style = {
    frame = colFrame,
    panel = colPanel,
    line = colLine,
    text = colText,
    muted = colMuted,
    accent = colAccent,
    warn = colWarn,
    bad = colBad,
    titleFont = "GCAL.Menu.Title",
    subtitleFont = "GCAL.Menu.Subtitle",
    bodyFont = "GCAL.Menu.Body",
    smallFont = "GCAL.Menu.Small",
    AlphaTmp = AlphaTmp,
    FitText = FitText,
    PrideEnabled = PrideEnabled,
    UpdateAccent = UpdateMenuAccent,
    PaintPill = PaintPill,
    PaintPrideLine = PaintPrideLine,
    DrawPrideTitle = DrawPrideTitle,
    LogoMaterial = function()
        if PrideEnabled() then return prideLogoMaterial end
        return logoMaterial
    end
}

local activeNamesFrame = -1
local activeNames = {}

local function AnimIsActive(name)
    local frame = FrameNumber()
    if frame ~= activeNamesFrame then
        activeNamesFrame = frame
        activeNames = {}

        for _, track in pairs(GCAL.ActiveTracks or {}) do
            if track and track.name then
                activeNames[track.name] = true
            end
        end
    end

    return activeNames[name] == true
end

local function PaintButton(self, w, h)
    local dt = FrameTime()
    local static = self.GCALStatic
    local hovered = not static and self:IsHovered()

    self.GCALHover = Smooth(self.GCALHover or (hovered and 1 or 0), hovered and 1 or 0, 12)
    self.GCALPress = math.max(self:IsDown() and 0.5 or 0, (self.GCALPress or 0) - dt * 4)

    local accentColor = self.GCALAccent
    local hover = self.GCALHover
    local tint = math.min(hover + self.GCALPress, 1)
    local strength = 0.45 + self.GCALPress * 0.2

    if static then
        draw.RoundedBox(5, 0, 0, w, h, colPanelSoftDim)
        surface.SetDrawColor(accentColor.r, accentColor.g, accentColor.b, 48)
    else
        local bg = self.GCALBgColor
        if not bg then
            bg = Color(0, 0, 0, 225)
            self.GCALBgColor = bg
        end
        bg.r = Lerp(tint, colPanelSoft.r, accentColor.r * strength)
        bg.g = Lerp(tint, colPanelSoft.g, accentColor.g * strength)
        bg.b = Lerp(tint, colPanelSoft.b, accentColor.b * strength)
        draw.RoundedBox(5, 0, 0, w, h, bg)
        surface.SetDrawColor(accentColor.r, accentColor.g, accentColor.b, 50 + tint * 90)
    end
    surface.DrawOutlinedRect(0, 0, w, h, 1)

    local barX, barY, barTall = 8 + self.GCALIndent, 7, h - 14
    local textColor = static and colMuted or (self.GCALTextColor or colText)

    if self.GCALLed ~= nil then
        local cache = GCAL.Menu.LedFrac
        local key = self.GCALLedKey
        local current = (key and cache[key]) or self.GCALLedFrac or self.GCALLed
        current = math.Approach(current, self.GCALLed, dt * 6)
        self.GCALLedFrac = current
        if key then cache[key] = current end

        PaintLed(barX, barY, barTall, accentColor, current)
        textColor = LerpColor(0.35 + 0.65 * current, colMuted, textColor)
    else
        local live = self.GCALLive and self.GCALLive() or false
        self.GCALLiveFrac = math.Approach(self.GCALLiveFrac or (live and 1 or 0), live and 1 or 0, dt * 5)
        local liveFrac = self.GCALLiveFrac

        if liveFrac > 0.01 then
            draw.RoundedBox(3, barX - 2, barY - 2, 7, barTall + 4, AlphaTmp(accentColor, 50 * liveFrac))
        end

        local barColor = self.GCALBarColor
        if not barColor then
            barColor = Color(0, 0, 0, 255)
            self.GCALBarColor = barColor
        end
        barColor.r, barColor.g, barColor.b = accentColor.r, accentColor.g, accentColor.b
        barColor.a = static and 110 or math.min(160 + hover * 60 + liveFrac * 35, 255)
        draw.RoundedBox(2, barX, barY, 3, barTall, barColor)
    end

    local right = w - 10

    if self.GCALChevron ~= nil then
        DrawChevron(right - 4, h * 0.5, 4, self.GCALChevron, colMuted)
        right = right - 18
    end

    if self.GCALTag then
        if self.GCALTagWideSource ~= self.GCALTag then
            surface.SetFont("GCAL.Menu.Small")
            self.GCALTagWideSource = self.GCALTag
            self.GCALTagWide = surface.GetTextSize(self.GCALTag) + 12
        end
        local tagWide = self.GCALTagWide
        PaintPill(right - tagWide, math.floor((h - 18) * 0.5), tagWide, 18, self.GCALTagColor or colWarn, self.GCALTag)
        right = right - tagWide - 8
    end

    if self.GCALValue and self.GCALValue ~= "" then
        if self.GCALValueWideSource ~= self.GCALValue then
            surface.SetFont("GCAL.Menu.Small")
            self.GCALValueWideSource = self.GCALValue
            self.GCALValueWide = surface.GetTextSize(self.GCALValue)
        end
        local valueWide = self.GCALValueWide
        draw.SimpleText(self.GCALValue, "GCAL.Menu.Small", right, h * 0.5 - 1, self.GCALValueColor or colMuted,
            TEXT_ALIGN_RIGHT, TEXT_ALIGN_CENTER)
        right = right - valueWide - 8
    end

    local textX = 19 + self.GCALIndent
    local maxWide = right - textX
    if self.GCALFitWide ~= maxWide or self.GCALFitSource ~= self.GCALText then
        self.GCALFitWide = maxWide
        self.GCALFitSource = self.GCALText
        self.GCALFitText = FitText(self.GCALText, "GCAL.Menu.Body", maxWide)
    end

    draw.SimpleText(self.GCALFitText, "GCAL.Menu.Body", textX, h * 0.5 - 1, textColor,
        TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)
end

local function MakeButton(parent, text, accent, click, indent)
    local btn = vgui.Create("DButton", parent)
    btn:SetTall(ROW_TALL)
    btn:SetText("")
    btn.GCALText = text
    btn.GCALAccent = accent or colAccent
    btn.GCALIndent = indent or 0

    btn.DoClick = function(self)
        if not click then return end

        surface.PlaySound("ui/buttonclickrelease.wav")
        self.GCALPress = 1
        click(self)
    end

    btn.Paint = PaintButton

    return btn
end

local function MakeToggle(parent, key, text, isOn, click, accent, indent)
    local btn = MakeButton(parent, text, accent, click, indent)
    btn.GCALLedKey = key and ("led:" .. key) or nil

    if isOn == true then
        btn.GCALLed = 1
    elseif isOn == false or isOn == nil then
        btn.GCALLed = 0
    else
        btn.GCALLed = math.Clamp(tonumber(isOn) or 0, 0, 1)
    end

    return btn
end

local function MakeStaticRow(parent, text, accent)
    local row = MakeButton(parent, text, accent or colMuted)
    row.GCALStatic = true
    row:SetCursor("arrow")

    return row
end

local function MakeEmptyNotice(parent, text, tall, fill)
    local empty = vgui.Create("DPanel", parent)
    empty:Dock(TOP)
    empty:SetTall(tall)
    empty.Paint = function(_, w, h)
        draw.RoundedBox(6, 0, 0, w, h, fill)
        surface.SetDrawColor(colLine)
        surface.DrawOutlinedRect(0, 0, w, h, 1)
        draw.SimpleText(text, "GCAL.Menu.Body", 14, h * 0.5 - 1, colMuted, TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)
    end

    return empty
end

local function StyleScrollBar(scroll)
    local bar = scroll:GetVBar()
    bar:SetWide(5)
    if bar.SetHideButtons then bar:SetHideButtons(true) end
    bar.Paint = function(_, w, h)
        draw.RoundedBox(3, 0, 0, w, h, colScrollTrack)
    end
    bar.btnUp.Paint = function() end
    bar.btnDown.Paint = function() end
    bar.btnGrip.Paint = function(self, w, h)
        local hot = self:IsHovered() or bar.Dragging
        self.GCALHover = Smooth(self.GCALHover or 0, hot and 1 or 0, 12)
        draw.RoundedBox(3, 0, 0, w, h, AlphaTmp(colAccent, 115 + 100 * self.GCALHover))
    end
end

local function StyleTextEntry(entry, placeholder)
    entry:SetTall(ROW_TALL)
    entry:SetFont("GCAL.Menu.Body")
    entry:SetTextColor(colText)
    if placeholder then entry:SetPlaceholderText(placeholder) end
    entry:SetPlaceholderColor(colMuted)
    entry:SetCursorColor(colAccent)
    entry:SetHighlightColor(Alpha(colAccent, 90))

    entry.Paint = function(self, w, h)
        local focused = self:HasFocus()
        self.GCALFocus = Smooth(self.GCALFocus or 0, focused and 1 or 0, 12)

        draw.RoundedBox(5, 0, 0, w, h, colPanelSoft)
        surface.SetDrawColor(LerpColor(self.GCALFocus, colLine, AlphaTmp(colAccent, 170)))
        surface.DrawOutlinedRect(0, 0, w, h, 1)

        local text = self:GetText()
        local hint = self:GetPlaceholderText()
        if (not text or text == "") and hint and hint ~= "" then
            self:SetText(hint)
            self:DrawTextEntryText(colMuted, AlphaTmp(colAccent, 90), colAccent)
            self:SetText("")
            return
        end

        self:DrawTextEntryText(colText, AlphaTmp(colAccent, 90), colAccent)
    end

    return entry
end

local function StyleCloseButton(btn)
    btn:SetText("")
    btn.Paint = function(self, w, h)
        self.GCALHover = Smooth(self.GCALHover or 0, self:IsHovered() and 1 or 0, 14)
        local hover = self.GCALHover

        draw.RoundedBox(4, 2, 2, w - 4, h - 4, LerpColor(hover, colCloseIdle, AlphaTmp(colBad, 70)))

        local cx, cy = math.floor(w * 0.5), math.floor(h * 0.5)
        surface.SetDrawColor(LerpColor(hover, colMuted, colBad))
        surface.DrawLine(cx - 4, cy - 4, cx + 5, cy + 5)
        surface.DrawLine(cx + 4, cy - 4, cx - 5, cy + 5)
    end
end

local function StyleFrame(frame, headerTall)
    if frame.SetTitle then frame:SetTitle("") end
    if frame.SetPaintShadow then frame:SetPaintShadow(false) end

    for _, key in ipairs({"btnMaxim", "btnMinim"}) do
        local btn = frame[key]
        if IsValid(btn) then
            btn:SetVisible(false)
            btn:SetEnabled(false)
        end
    end

    if IsValid(frame.btnClose) then
        StyleCloseButton(frame.btnClose)
    end

    frame.GCALHeaderTall = headerTall
    frame.Paint = function(self, w, h)
        UpdateMenuAccent()

        if self.GCALBlurStart then
            Derma_DrawBackgroundBlur(self, self.GCALBlurStart)
        end

        draw.RoundedBox(7, 0, 0, w, h, colFrame)
        draw.RoundedBox(6, 1, 1, w - 2, h - 2, colPanel)

        local header = self.GCALHeaderTall
        if header then
            draw.RoundedBoxEx(6, 1, 1, w - 2, header - 1, colHeader, true, true, false, false)
            surface.SetDrawColor(colLine)
            surface.DrawLine(PANEL_PAD, header, w - PANEL_PAD, header)
        end

        PaintPrideLine(10, 0, w - 20, PrideEnabled() and 3 or 1)
        surface.SetDrawColor(colLine)
        surface.DrawOutlinedRect(0, 0, w, h, 1)

        if self.GCALPaintHeader then
            self:GCALPaintHeader(w)
        end
    end
end

local function StyleMenu(menu)
    menu:SetMinimumWidth(190)
    menu.Paint = function(_, w, h)
        UpdateMenuAccent()
        draw.RoundedBox(5, 0, 0, w, h, colFrame)
        draw.RoundedBox(4, 1, 1, w - 2, h - 2, colPanel)
        surface.SetDrawColor(colLine)
        surface.DrawOutlinedRect(0, 0, w, h, 1)
    end

    for _, child in ipairs(menu:GetCanvas():GetChildren()) do
        if child.SetIsCheckable then
            child:SetFont("GCAL.Menu.Body")
            child:SetTextColor(colText)

            local basePerformLayout = child.PerformLayout
            child.PerformLayout = function(self, w, h)
                basePerformLayout(self, w, h)
                self:SetTall(ROW_TALL - 4)
                self:SetTextInset(19, 0)
            end

            child.Paint = function(self, w, h)
                local accent = self.GCALAccent or colAccent
                self.GCALHover = Smooth(self.GCALHover or 0, self:IsHovered() and 1 or 0, 14)

                if self.GCALHover > 0.01 then
                    draw.RoundedBox(4, 3, 1, w - 6, h - 2, AlphaTmp(accent, 55 * self.GCALHover))
                end
                draw.RoundedBox(2, 8, 7, 3, h - 14, AlphaTmp(accent, 90 + 130 * self.GCALHover))
            end
        else
            child:SetTall(9)
            child.Paint = function(_, w, h)
                surface.SetDrawColor(colLine)
                surface.DrawRect(8, math.floor(h * 0.5), w - 16, 1)
            end
        end
    end

    return menu
end

local function MakeSlider(parent, label, minValue, maxValue, decimals, value, changed, defaultValue)
    defaultValue = defaultValue or 0

    local slider = vgui.Create("DNumSlider", parent)
    slider:SetTall(ROW_TALL + 2)
    slider:SetText(label)
    slider:SetMin(minValue)
    slider:SetMax(maxValue)
    slider:SetDecimals(decimals)
    slider:SetValue(value)
    slider:DockPadding(19, 0, 6, 0)
    slider.Label:SetFont("GCAL.Menu.Body")
    slider.Label:SetTextColor(colText)

    local area = slider.TextArea
    area:SetWide(54)
    area:DockMargin(6, 6, 0, 6)
    area:SetFont("GCAL.Menu.Small")
    area:SetTextColor(colText)
    area:SetCursorColor(colAccent)
    area:SetHighlightColor(Alpha(colAccent, 90))
    area.Paint = function(self, w, h)
        local focused = self:HasFocus()
        self.GCALFocus = Smooth(self.GCALFocus or 0, focused and 1 or 0, 12)

        draw.RoundedBox(4, 0, 0, w, h, colBg)
        surface.SetDrawColor(LerpColor(self.GCALFocus, colLine, AlphaTmp(colAccent, 170)))
        surface.DrawOutlinedRect(0, 0, w, h, 1)
        self:DrawTextEntryText(colText, AlphaTmp(colAccent, 90), colAccent)
    end

    local track = slider.Slider
    local knob = track.Knob
    knob:SetSize(10, 16)

    local range = math.max(maxValue - minValue, 0.0001)
    local anchor = (minValue <= 0 and maxValue >= 0) and 0 or minValue
    local anchorFrac = (anchor - minValue) / range

    track.Paint = function(self, w, h)
        local knobWide = knob:GetWide()
        local left, right = knobWide * 0.5, w - knobWide * 0.5
        local y = math.floor(h * 0.5) - 1
        local knobX = knob:GetX() + knobWide * 0.5
        local anchorX = left + anchorFrac * (right - left)

        draw.RoundedBox(1, left, y, right - left, 2, colLine)

        if anchorFrac > 0 and anchorFrac < 1 then
            surface.SetDrawColor(colLine)
            surface.DrawRect(math.floor(anchorX), y - 3, 1, 8)
        end

        local fromX, toX = math.min(anchorX, knobX), math.max(anchorX, knobX)
        if toX - fromX >= 1 then
            draw.RoundedBox(1, fromX, y, toX - fromX, 2, AlphaTmp(colAccent, 210))
        end
    end

    knob.Paint = function(self, w, h)
        local hot = self:IsHovered() or self:IsDown() or track:IsEditing()
        self.GCALHover = Smooth(self.GCALHover or 0, hot and 1 or 0, 14)

        draw.RoundedBox(4, 0, 0, w, h, LerpColor(self.GCALHover, AlphaTmp(colAccent, 205), colAccent))
        surface.SetDrawColor(colPanel.r, colPanel.g, colPanel.b, 170)
        surface.DrawRect(math.floor(w * 0.5) - 1, 4, 2, h - 8)
    end

    slider.Paint = function(self, w, h)
        local modified = math.abs((tonumber(self:GetValue()) or 0) - defaultValue) > 0.001
        local target = modified and 1 or 0
        self.GCALLed = math.Approach(self.GCALLed or target, target, FrameTime() * 6)

        draw.RoundedBox(5, 0, 0, w, h, colPanelSoftDim)
        surface.SetDrawColor(colAccent.r, colAccent.g, colAccent.b, 30 + 40 * self.GCALLed)
        surface.DrawOutlinedRect(0, 0, w, h, 1)
        PaintLed(8, 8, h - 16, colAccent, self.GCALLed)
    end

    slider.OnValueChanged = function(_, newValue)
        changed(newValue)
    end

    return slider
end

local function PaintSectionTitle(w, h, title, font, color, detail, rightInset)
    if isfunction(detail) then detail = detail() end
    surface.SetFont(font)
    local titleWide = surface.GetTextSize(title)
    draw.SimpleText(title, font, 0, h * 0.5 - 1, color, TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)

    local lineEnd = w - rightInset
    if detail and detail ~= "" then
        surface.SetFont("GCAL.Menu.Small")
        local detailWide = surface.GetTextSize(detail)
        draw.SimpleText(detail, "GCAL.Menu.Small", lineEnd, h * 0.5 - 1, colMuted, TEXT_ALIGN_RIGHT, TEXT_ALIGN_CENTER)
        lineEnd = lineEnd - detailWide - 10
    end

    if lineEnd > titleWide + 10 then
        surface.SetDrawColor(colLine)
        surface.DrawLine(titleWide + 10, math.floor(h * 0.5), lineEnd, math.floor(h * 0.5))
    end
end

local function MakeSection(parent, title, key, detail)
    if not key then
        local section = vgui.Create("DPanel", parent)
        section:Dock(TOP)
        section:DockMargin(0, 0, 0, 6)
        section:SetTall(24)
        section.Paint = function(_, w, h)
            PaintSectionTitle(w, h, title, "GCAL.Menu.Subtitle", colMuted, detail, 0)
        end

        return parent
    end

    local collapsed = GCAL.Menu.CollapsedSections

    local header = vgui.Create("DButton", parent)
    header:Dock(TOP)
    header:DockMargin(0, 0, 0, 6)
    header:SetTall(24)
    header:SetText("")

    local body = vgui.Create("DPanel", parent)
    body:Dock(TOP)
    body:SetTall(0)
    body:SetPaintBackground(false)
    body.GCALOpen = collapsed[key] and 0 or 1

    header.DoClick = function()
        surface.PlaySound("ui/buttonclickrelease.wav")
        collapsed[key] = not collapsed[key] or nil
    end

    header.Paint = function(self, w, h)
        self.GCALHover = Smooth(self.GCALHover or 0, self:IsHovered() and 1 or 0, 12)
        local color = LerpColor(self.GCALHover, colMuted, colText)

        PaintSectionTitle(w, h, title, "GCAL.Menu.Subtitle", color, detail, 18)
        DrawChevron(w - 6, h * 0.5, 4, body.GCALOpen, color)
    end

    body.Think = function(self)
        local target = collapsed[key] and 0 or 1
        if self.GCALOpen ~= target then
            self.GCALOpen = math.Approach(self.GCALOpen, target, FrameTime() * 6)
        end

        local contentTall = 0
        for _, child in ipairs(self:GetChildren()) do
            if child:IsVisible() then
                local _, top, _, bottom = child:GetDockMargin()
                contentTall = contentTall + child:GetTall() + top + bottom
            end
        end

        local open = self.GCALOpen
        local tall = math.Round(contentTall * open * open * (3 - 2 * open))
        if tall ~= self:GetTall() then
            self:SetTall(tall)
            self:InvalidateParent()
        end
    end

    return body
end

local function MakeSubheader(parent, title)
    local row = vgui.Create("DPanel", parent)
    row:Dock(TOP)
    row:DockMargin(0, 2, 0, ROW_GAP)
    row:SetTall(18)
    row.Paint = function(_, w, h)
        PaintSectionTitle(w, h, title, "GCAL.Menu.Small", colMutedSoft, nil, 0)
    end

    return row
end

GCAL.Menu.Colors = {
    Bg = colBg,
    Panel = colPanel,
    PanelSoft = colPanelSoft,
    Header = colHeader,
    Frame = colFrame,
    Line = colLine,
    Text = colText,
    Muted = colMuted,
    Accent = colAccent,
    Warn = colWarn,
    Bad = colBad
}
GCAL.Menu.RowTall = ROW_TALL
GCAL.Menu.RowGap = ROW_GAP
GCAL.Menu.PrideEnabled = PrideEnabled
GCAL.Menu.UpdateAccent = UpdateMenuAccent
GCAL.Menu.PaintPrideLine = PaintPrideLine
GCAL.Menu.DrawPrideTitle = DrawPrideTitle
GCAL.Menu.DrawHeaderLogo = DrawHeaderLogo
GCAL.Menu.PaintPill = PaintPill
GCAL.Menu.PaintLed = PaintLed
GCAL.Menu.MakeButton = MakeButton
GCAL.Menu.MakeToggle = MakeToggle
GCAL.Menu.StyleFrame = StyleFrame
GCAL.Menu.StyleScrollBar = StyleScrollBar

local function OpenStringRequest(title, subtitle, hint, default, onSubmit)
    local frame = vgui.Create("DFrame")
    frame:SetSize(480, 200)
    frame:Center()
    frame:MakePopup()
    frame:SetSizable(false)
    StyleFrame(frame, 64)
    frame:DockPadding(PANEL_PAD, 64 + 12, PANEL_PAD, PANEL_PAD)

    local fittedTitle = FitText(title, "GCAL.Menu.Title", 480 - PANEL_PAD * 2 - 36)
    frame.GCALPaintHeader = function(self)
        DrawPrideTitle(self, fittedTitle, "GCAL.Menu.Title", PANEL_PAD, 10, colText)
        draw.SimpleText(subtitle, "GCAL.Menu.Subtitle", PANEL_PAD + 1, 40, colMuted, TEXT_ALIGN_LEFT, TEXT_ALIGN_TOP)
    end

    local label = vgui.Create("DLabel", frame)
    label:Dock(TOP)
    label:DockMargin(1, 0, 0, 6)
    label:SetTall(18)
    label:SetFont("GCAL.Menu.Small")
    label:SetTextColor(colMuted)
    label:SetText(hint)

    local entry = StyleTextEntry(vgui.Create("DTextEntry", frame))
    entry:Dock(TOP)
    entry:SetText(default or "")
    entry:RequestFocus()
    entry:SelectAllText(true)

    local function Submit()
        local value = entry:GetValue()
        frame:Close()
        onSubmit(value)
    end
    entry.OnEnter = Submit

    local buttons = vgui.Create("DPanel", frame)
    buttons:Dock(BOTTOM)
    buttons:SetTall(ROW_TALL)
    buttons:SetPaintBackground(false)

    local saveButton = MakeButton(buttons, "Save", colAccent, Submit)
    saveButton:Dock(LEFT)
    saveButton:DockMargin(0, 0, 4, 0)

    local cancelButton = MakeButton(buttons, "Cancel", colMuted, function()
        frame:Close()
    end)
    cancelButton:Dock(FILL)

    buttons.PerformLayout = function(_, w)
        saveButton:SetWide(math.floor((w - 4) * 0.5))
    end

    return frame
end

local function MakeAdjustmentSliders(parent, fields, name)
    for _, field in ipairs(fields) do
        local slider = MakeSlider(parent, field.label, field.min, field.max, field.decimals,
            LocalAdjustmentValue(name, field), function(value)
                GCAL:SetAnimationAdjustmentValue(name, field.key, math.Round(tonumber(value) or 0, field.decimals))
            end)
        slider:Dock(TOP)
        slider:DockMargin(0, 0, 0, ROW_GAP)
    end
end

local function OpenAnimationAdjustmentEditor(name, label, x, y)
    local frame = GCAL.Menu.AdjustmentEditor
    if IsValid(frame) then
        if frame.GCALAnimName == name then
            frame:MakePopup()
            frame:MoveToFront()
            return
        end

        frame:Remove()
    end

    local frameWide, frameTall = 460, 600

    frame = vgui.Create("DFrame")
    GCAL.Menu.AdjustmentEditor = frame
    frame.GCALAnimName = name
    frame:SetSize(frameWide, frameTall)
    if x and y then
        frame:SetPos(x, y)
    else
        frame:Center()
    end
    frame:MakePopup()
    StyleFrame(frame, 64)
    frame:DockPadding(PANEL_PAD, 64 + 12, PANEL_PAD, PANEL_PAD)
    frame.OnRemove = function()
        timer.Simple(0, GCAL.Menu.RefreshLists)
    end

    local fittedLabel = FitText(label, "GCAL.Menu.Title", frameWide - PANEL_PAD * 2 - 36)
    frame.GCALPaintHeader = function(self, w)
        DrawPrideTitle(self, fittedLabel, "GCAL.Menu.Title", PANEL_PAD, 10, colText)
        draw.SimpleText("Per-animation offsets and TPIK", "GCAL.Menu.Subtitle", PANEL_PAD + 1, 40, colMuted,
            TEXT_ALIGN_LEFT, TEXT_ALIGN_TOP)

        local modified = HasLocalAdjustments(name)
        local pillText = modified and "modified" or "default"
        surface.SetFont("GCAL.Menu.Small")
        local pillWide = surface.GetTextSize(pillText) + 14
        PaintPill(w - PANEL_PAD - pillWide, 37, pillWide, 20, modified and colAccent or colMuted, pillText)
    end

    local resetButton = MakeButton(frame, "Reset this animation", colWarn, function()
        GCAL:ClearAnimationAdjustment(name)

        local frameX, frameY = frame:GetPos()
        GCAL.Menu.AdjustmentEditor = nil
        frame:Close()
        timer.Simple(0, function()
            OpenAnimationAdjustmentEditor(name, label, frameX, frameY)
        end)
    end)
    resetButton:Dock(BOTTOM)
    resetButton:DockMargin(0, 8, 0, 0)

    local scroll = vgui.Create("DScrollPanel", frame)
    scroll:Dock(FILL)
    scroll:GetCanvas():DockPadding(0, 0, 6, 0)
    StyleScrollBar(scroll)

    for index, group in ipairs(adjustmentFieldGroups) do
        local body = MakeSection(scroll, group.title, "editor_" .. index)
        MakeAdjustmentSliders(body, group.fields, name)
    end
end

function GCAL.Menu.DetachWindow(window)
    if not IsValid(window) then return end

    local icon = window.GCALIcon
    if IsValid(icon) and icon.Window == window then
        icon.Window = nil
    end

    local x, y = window:GetPos()
    window:SetParent(vgui.GetWorldPanel())
    window:SetPos(x, y)
    window:SetVisible(true)
    window:SetMouseInputEnabled(true)
    window:SetKeyboardInputEnabled(true)

    if window.MakePopup then
        window:MakePopup()
    end
end

function GCAL.Menu.BuildWindow(window)
    if not IsValid(window) then return end

    if window.SetSizable then window:SetSizable(true) end
    if window.SetMinWidth then window:SetMinWidth(760) end
    if window.SetMinHeight then window:SetMinHeight(430) end
    StyleFrame(window)

    if IsValid(window.GCALContent) then
        window.GCALContent:Remove()
    end

    local panel = vgui.Create("DPanel", window)
    window.GCALContent = panel
    GCAL.Menu.Panel = panel
    panel.GCALWindow = window
    panel:Dock(FILL)
    panel:SetMouseInputEnabled(true)

    panel.Paint = function(_, w, h)
        draw.RoundedBox(0, 0, 0, w, h, colBg)
        draw.RoundedBox(0, 1, 1, w - 2, h - 2, colPanel)
        draw.RoundedBox(0, 1, 1, w - 2, 92, colHeader)
        surface.SetDrawColor(colLine)
        surface.DrawOutlinedRect(0, 0, w, h, 1)
        surface.DrawLine(PANEL_PAD, 92, w - PANEL_PAD, 92)

        local titleX = DrawHeaderLogo(PANEL_PAD, true)

        DrawPrideTitle(panel, "Garry's Mod Compliant Armature Layer", "GCAL.Menu.Title", titleX, 15, colText)
        draw.SimpleText("Modern and modular offhand animation library", "GCAL.Menu.Subtitle", titleX + 1, 47,
            colMuted, TEXT_ALIGN_LEFT, TEXT_ALIGN_TOP)

        local count = TrackCount()
        PaintPill(w - 118, 18, 92, 22, count > 0 and colAccent or colMuted, tostring(count) .. " active")

        local id, name = FirstTrackName()
        local status = id and (id .. " / " .. name) or "idle, ready"
        draw.SimpleText(status, "GCAL.Menu.Small", titleX + 1, 70, id and colAccent or colMuted,
            TEXT_ALIGN_LEFT, TEXT_ALIGN_TOP)
    end

    local searchEntry = StyleTextEntry(vgui.Create("DTextEntry", panel), "Search animations")
    panel.SearchEntry = searchEntry
    searchEntry:SetText(GCAL.Menu.AnimSearch or "")
    searchEntry:SetUpdateOnType(true)
    searchEntry:SetTooltip("Filter animations by name, addon, model, or sequence.")
    searchEntry.OnValueChange = function(_, value)
        GCAL.Menu.AnimSearch = value or ""
        timer.Create("GCAL_MenuSearch", 0.15, 1, function()
            if IsValid(searchEntry) then
                GCAL.Menu.RefreshLists()
            end
        end)
    end

    local columns = vgui.Create("DPanel", panel)
    columns:Dock(FILL)
    columns:DockMargin(PANEL_PAD, 108, PANEL_PAD, PANEL_PAD)
    columns:SetPaintBackground(false)

    panel.PerformLayout = function(_, w)
        if IsValid(searchEntry) then
            local searchWide = math.min(300, math.max(210, w * 0.34))
            searchEntry:SetSize(searchWide, ROW_TALL)
            searchEntry:SetPos(w - searchWide - PANEL_PAD - 118, 58)
        end
    end

    local columnHolders = {}
    columns.PerformLayout = function(self)
        local columnWidth = math.max(160, math.floor((self:GetWide() - 20) / 3))

        for _, holder in ipairs(columnHolders) do
            if IsValid(holder) then
                holder:SetWide(columnWidth)
            end
        end
    end

    local function MakeColumn(name, rightMargin)
        local holder = vgui.Create("DPanel", columns)
        holder:Dock(LEFT)
        holder:DockMargin(0, 0, rightMargin or 0, 0)
        holder:SetWide(160)
        holder.Paint = function(_, w, h)
            draw.RoundedBox(6, 0, 0, w, h, colColumn)
            surface.SetDrawColor(colLine)
            surface.DrawOutlinedRect(0, 0, w, h, 1)
        end
        columnHolders[#columnHolders + 1] = holder

        local scroll = vgui.Create("DScrollPanel", holder)
        panel[name] = scroll
        scroll:Dock(FILL)
        scroll:DockMargin(10, 10, 6, 10)
        scroll:GetCanvas():DockPadding(0, 0, 4, 0)
        StyleScrollBar(scroll)

        return scroll
    end

    MakeColumn("ActionsScroll", 10)
    MakeColumn("ToggleScroll", 10)
    MakeColumn("AnimsScroll", 0)

    GCAL.Menu.Refresh()
    return panel
end

local function OpenAnimContextMenu(name, label)
    local menu = DermaMenu()

    menu:AddOption("Edit offsets/TPIK...", function()
        OpenAnimationAdjustmentEditor(name, label)
    end)

    if HasLocalAdjustments(name) then
        local resetOption = menu:AddOption("Reset offsets/TPIK", function()
            GCAL:ClearAnimationAdjustment(name)

            local editor = GCAL.Menu.AdjustmentEditor
            if IsValid(editor) and editor.GCALAnimName == name then
                local editorX, editorY = editor:GetPos()
                GCAL.Menu.AdjustmentEditor = nil
                editor:Close()
                timer.Simple(0, function()
                    OpenAnimationAdjustmentEditor(name, label, editorX, editorY)
                end)
            end

            notification.AddLegacy("GCAL offsets reset for " .. label, NOTIFY_GENERIC, 2)
            GCAL.Menu.RefreshLists()
        end)
        resetOption.GCALAccent = colWarn
    end

    menu:AddSpacer()
    menu:AddOption("Set custom sound...", function()
        OpenStringRequest("Custom sound", label, "Sound path, e.g. buttons/button14.wav. Leave empty to clear.",
            AnimSoundOverride(name) or "", function(value)
                SetAnimSoundOverride(name, value)
                local cleared = string.Trim(tostring(value or "")) == ""
                notification.AddLegacy("GCAL custom sound " .. (cleared and "cleared" or "set") .. " for " .. label,
                    NOTIFY_GENERIC, 2)
                GCAL.Menu.RefreshLists()
            end)
    end)

    if AnimSoundOverride(name) then
        local clearOption = menu:AddOption("Clear custom sound", function()
            SetAnimSoundOverride(name, "")
            notification.AddLegacy("GCAL custom sound cleared for " .. label, NOTIFY_GENERIC, 2)
            GCAL.Menu.RefreshLists()
        end)
        clearOption.GCALAccent = colWarn
    end

    StyleMenu(menu)
    menu:Open()
end

local function BuildAnimList(scroll)
    local total = #SortedAnimNames()
    if total == 0 then
        MakeSection(scroll, "ANIMS")
        MakeEmptyNotice(scroll, "No animations registered yet.", 56, colPanelSoft)
        return
    end

    local groupNames, groups = SortedAnimGroups()
    local matchedByGroup = {}
    local shown = 0

    for _, addonName in ipairs(groupNames) do
        local matched = MatchedGroupAnims(groups[addonName], addonName)
        matchedByGroup[addonName] = matched
        shown = shown + #matched
    end

    MakeSection(scroll, "ANIMS", nil, AnimSearchQuery() ~= "" and (shown .. "/" .. total) or tostring(total))

    for _, addonName in ipairs(groupNames) do
        local matchedAnims = matchedByGroup[addonName]
        if #matchedAnims == 0 then continue end

        local hasLegacy = GroupHasLegacyAnim(matchedAnims)
        local groupRow = MakeStaticRow(scroll, addonName, hasLegacy and colWarn or colMuted)
        groupRow:Dock(TOP)
        groupRow:DockMargin(0, 0, 0, ROW_GAP)
        groupRow:SetTooltip("Addon group")
        groupRow.GCALValue = tostring(#matchedAnims)
        if hasLegacy then groupRow.GCALTag = "LEGACY" end

        for _, name in ipairs(matchedAnims) do
            local anim = GCAL.Anims[name] or {}
            local label = tostring(name)
            local enabled = AnimEnabled(name)
            local accent = enabled and (anim.legacy and colWarn or colAccent) or colMuted

            local btn = MakeButton(scroll, label, accent, function()
                if not AnimEnabled(name) then
                    notification.AddLegacy("GCAL animation disabled: " .. label, NOTIFY_ERROR, 2)
                    return
                end

                if GCAL:Play(name, anim.legacy and "legacy_left_arm" or nil) then
                    notification.AddLegacy("GCAL played " .. label, NOTIFY_GENERIC, 2)
                else
                    notification.AddLegacy("GCAL could not play " .. label, NOTIFY_ERROR, 3)
                end
            end, 14)

            btn:Dock(TOP)
            btn:DockMargin(10, 0, 0, ROW_GAP)
            btn.GCALLive = function()
                return AnimIsActive(name)
            end

            local soundOverride = AnimSoundOverride(name)
            local adjusted = HasLocalAdjustments(name)
            local markers = {}

            if not enabled then
                btn.GCALTextColor = colMuted
                markers[#markers + 1] = "off"
            end
            if adjusted then markers[#markers + 1] = "adj" end
            if soundOverride then markers[#markers + 1] = "snd" end
            btn.GCALValue = table.concat(markers, "  ")

            local tooltip = enabled and (anim.model and ("Model: models/" .. anim.model) or "No model specified")
                or "Enable this animation in the Toggles column"
            if soundOverride then
                tooltip = tooltip .. "\nCustom sound: " .. soundOverride
            end
            if adjusted then
                tooltip = tooltip .. "\nCustom offsets/TPIK active."
            end
            tooltip = tooltip .. "\nRight-click for sound and adjustment options."
            btn:SetTooltip(tooltip)

            btn.DoRightClick = function()
                OpenAnimContextMenu(name, label)
            end
        end
    end

    if shown == 0 then
        MakeEmptyNotice(scroll, "No animations match the search.", 44, colEmpty)
    end
end

local function BuildToggleAnimList(scroll, mode, isOn)
    local tpikMode = mode == "tpik"

    if #SortedAnimNames() == 0 then
        MakeEmptyNotice(scroll, "No animations registered yet.", 56, colPanelSoft)
        return
    end

    local groupNames, groups = SortedAnimGroups()
    local shown = 0
    local animTooltip = tpikMode
        and "Toggle thirdperson TPIK for this animation. The animation itself keeps playing in firstperson. "
            .. "Right-click the addon row to collapse it."
        or "Toggle this animation. Right-click the addon row to collapse it."

    for _, addonName in ipairs(groupNames) do
        local matchedAnims = MatchedGroupAnims(groups[addonName], addonName)
        if tpikMode then
            matchedAnims = WithoutLegacyAnims(matchedAnims)
        end
        if #matchedAnims == 0 then continue end

        local enabledCount = 0
        for _, name in ipairs(matchedAnims) do
            if isOn(name) then enabledCount = enabledCount + 1 end
        end

        local allEnabled = enabledCount == #matchedAnims
        local collapsed = GCAL.Menu.CollapsedAddonGroups[addonName] == true

        local groupButton = MakeToggle(scroll, "grp:" .. mode .. ":" .. addonName, addonName,
            enabledCount / #matchedAnims, function()
                if tpikMode then
                    SetGroupTPIKEnabled(matchedAnims, not allEnabled)
                else
                    SetGroupEnabled(matchedAnims, not allEnabled)
                end
                notification.AddLegacy("GCAL " .. (tpikMode and "TPIK " or "") .. (allEnabled and "disabled " or "enabled ")
                    .. #matchedAnims .. " animations in " .. addonName, NOTIFY_GENERIC, 2)
                timer.Simple(0, GCAL.Menu.RefreshLists)
            end)
        groupButton:Dock(TOP)
        groupButton:DockMargin(0, 0, 0, collapsed and 6 or ROW_GAP)
        groupButton:SetTooltip("Toggle every animation from this addon. Right-click to collapse.")
        groupButton.GCALValue = enabledCount .. "/" .. #matchedAnims
        groupButton.GCALChevron = collapsed and 0 or 1
        if GroupHasLegacyAnim(matchedAnims) then groupButton.GCALTag = "LEGACY" end

        groupButton.DoRightClick = function()
            GCAL.Menu.CollapsedAddonGroups[addonName] = not collapsed
            timer.Simple(0, GCAL.Menu.RefreshLists)
        end

        if not collapsed then
            for _, name in ipairs(matchedAnims) do
                local label = tostring(name)

                local btn = MakeToggle(scroll, mode .. ":" .. label, label, isOn(name), function()
                    if tpikMode then
                        SetAnimTPIKEnabled(name, not AnimTPIKEnabled(name))
                    else
                        SetAnimEnabled(name, not AnimEnabled(name))
                    end
                    notification.AddLegacy("GCAL " .. (tpikMode and "TPIK " or "")
                        .. (isOn(name) and "enabled " or "disabled ") .. label, NOTIFY_GENERIC, 2)
                    timer.Simple(0, GCAL.Menu.RefreshLists)
                end, colAccent, 14)

                btn:Dock(TOP)
                btn:DockMargin(10, 0, 0, ROW_GAP)
                btn:SetTooltip(animTooltip)
                shown = shown + 1
            end
        else
            shown = shown + #matchedAnims
        end
    end

    if shown == 0 then
        MakeEmptyNotice(scroll, "No animations match the search.", 44, colEmpty)
    end
end

local function BuildTracks(parent)
    if TrackCount() == 0 then
        MakeEmptyNotice(parent, "No active GCAL tracks.", 44, colEmpty)
        return
    end

    for id, track in pairs(GCAL.ActiveTracks or {}) do
        local text = tostring(id) .. "  /  " .. tostring(track.name or "unknown")
        local btn = MakeButton(parent, text, colBad, function()
            GCAL:StopTrack(id)
        end)

        btn:Dock(TOP)
        btn:DockMargin(0, 0, 0, ROW_GAP)
        btn:SetTooltip("Stop this track")
        btn.GCALValue = "stop"
    end
end

local function AddActionButton(parent, text, accent, click, tooltip)
    local btn = MakeButton(parent, text, accent, click)
    btn:Dock(TOP)
    btn:DockMargin(0, 0, 0, ROW_GAP)
    if tooltip then
        btn:SetTooltip(tooltip)
    end

    return btn
end

local function AddSettingToggle(parent, key, text, isOn, onToggle, tooltip)
    local btn = MakeToggle(parent, "set:" .. key, text, isOn(), function()
        onToggle(not isOn())
        timer.Simple(0, GCAL.Menu.RefreshActions)
    end)
    btn:Dock(TOP)
    btn:DockMargin(0, 0, 0, ROW_GAP)
    if tooltip then
        btn:SetTooltip(tooltip)
    end

    return btn
end

local function ConVarToggle(convar)
    return function(on)
        RunConsoleCommand(convar, on and "1" or "0")
    end
end

local function BuildActions(panel)
    local actions = panel.ActionsScroll

    local settings = MakeSection(actions, "SETTINGS", "settings")

    AddSettingToggle(settings, "debug", "Debug HUD", DebugEnabled, ConVarToggle("gcal_debug"))

    AddSettingToggle(settings, "keep_open", "Keep open after C", KeepOpenEnabled, function(on)
        RunConsoleCommand("gcal_menu_keep_open", on and "1" or "0")

        local window = IsValid(panel.GCALWindow) and panel.GCALWindow or panel:GetParent()
        timer.Simple(0, function()
            if KeepOpenEnabled() then
                GCAL.Menu.DetachWindow(window)
            end
        end)
    end, "When enabled, click the GCAL icon once and release C.")

    AddSettingToggle(settings, "conflict_popup", "Conflict popup", ConflictPopupEnabled,
        ConVarToggle("gcal_conflict_popup"),
        "Toggle the startup conflict warning popup. Console: gcal_conflict_popup 0/1.")

    if GCAL.InternalThirdPersonEnabled then
        local tpikToggle = AddSettingToggle(settings, "thirdperson", "Thirdperson TPIK", ThirdPersonEnabled,
            ConVarToggle("gcal_thirdperson"),
            "Applies active GCAL arm tracks to the local player model in thirdperson. "
                .. "This is still in beta and may not work as expected.")
        tpikToggle.GCALTag = "BETA"

        local rotateToggle = AddSettingToggle(settings, "tpik_clone_rotate", "Rotate TPIK props",
            function() return GCAL.TPIKCloneRotate:GetBool() end, ConVarToggle("gcal_tpik_clone_rotate"),
            "Turns thirdperson props with the solved hand instead of only moving them. "
                .. "Console: gcal_tpik_clone_rotate 0/1.")
        rotateToggle.GCALTag = "BETA"

        local mpConVar = GetConVar("gcal_mp_tpik")
        if mpConVar then
            AddSettingToggle(settings, "mp_tpik", "Others' TPIK", function() return mpConVar:GetBool() end,
                ConVarToggle("gcal_mp_tpik"),
                "Shows other players' GCAL arm animations on their models in multiplayer. "
                    .. "Console: gcal_mp_tpik 0/1.")
        end
    end

    AddSettingToggle(settings, "cambone", "Cambone", function() return GCAL.CamBone:GetBool() end,
        ConVarToggle("gcal_cambone"),
        "Lets animation attachments drive the first-person view angles (VManip-style camera bone). "
            .. "Console: gcal_cambone 0/1.")

    local bulk = MakeSection(actions, "ANIMATIONS", "bulk")

    AddActionButton(bulk, "Stop all animations", colBad, function()
        GCAL:StopAllTracks()
    end)

    AddActionButton(bulk, "Enable all animations", colAccent, function()
        SetAllAnimsEnabled(true)
        GCAL.Menu.RefreshLists()
    end)

    AddActionButton(bulk, "Disable all animations", colWarn, function()
        SetAllAnimsEnabled(false)
        GCAL.Menu.RefreshLists()
    end)

    local playground = MakeSection(actions, "PLAYGROUND", "playground")

    local speedSlider = MakeSlider(playground, "Playback speed", 0.1, 3, 2, PlaybackSpeed(), function(value)
        RunConsoleCommand("gcal_playback_speed", tostring(math.Round(value, 2)))
    end, 1)
    speedSlider:Dock(TOP)
    speedSlider:DockMargin(0, 0, 0, ROW_GAP)
    speedSlider:SetTooltip("Adjust global playback speed from 0.1x to 3.0x.")

    AddSettingToggle(playground, "sounds", "Gesture sounds", function() return not SoundsMuted() end, function(on)
        RunConsoleCommand("gcal_mute_sounds", on and "0" or "1")
    end, "Toggle sounds emitted by GCAL animations.")

    local pitchButton = AddActionButton(playground, "Sound pitch", colAccent, function()
        local nextIndex = NextPresetIndex(pitchPresets, SoundPitch(), "value")
        RunConsoleCommand("gcal_sound_pitch", tostring(pitchPresets[nextIndex].value))
        timer.Simple(0, GCAL.Menu.RefreshActions)
    end, "Cycle animation sound pitch between deep, normal, and squeaky.")
    pitchButton.GCALValue = CurrentPitchLabel()
    pitchButton.GCALValueColor = colAccent

    AddActionButton(playground, "Reset playground", colMuted, function()
        RunConsoleCommand("gcal_playback_speed", "1")
        RunConsoleCommand("gcal_mute_sounds", "0")
        RunConsoleCommand("gcal_sound_pitch", "100")
        timer.Simple(0, GCAL.Menu.RefreshActions)
    end, "Restore normal playback speed and sound settings.")

    local adjust = MakeSection(actions, "ADJUST", "adjust")

    for _, group in ipairs(adjustmentFieldGroups) do
        MakeSubheader(adjust, group.title)

        for _, field in ipairs(group.fields) do
            local slider = MakeSlider(adjust, field.label, field.min, field.max, field.decimals,
                GlobalAdjustmentValue(field), function(value)
                    SetGlobalAdjustmentValue(field, value)
                end)
            slider:Dock(TOP)
            slider:DockMargin(0, 0, 0, ROW_GAP)
            slider:SetTooltip(group.tooltip or "Global adjustment applied to GCAL animations.")
        end
    end

    AddActionButton(adjust, "Reset global adjustments", colMuted, function()
        ResetGlobalAdjustments()
        timer.Simple(0, GCAL.Menu.RefreshActions)
    end)

    local tracks = MakeSection(actions, "TRACKS", "tracks", function()
        local count = TrackCount()
        return count > 0 and tostring(count) or nil
    end)
    panel.TracksBody = tracks
    BuildTracks(tracks)
end

local function RefreshTracks()
    GCAL.Menu.TracksRefreshQueued = nil
    local panel = GCAL.Menu.Panel
    if not IsValid(panel) or not IsValid(panel.TracksBody) then return end
    panel.TracksBody:Clear()
    BuildTracks(panel.TracksBody)
end

local function QueueTracksRefresh()
    if GCAL.Menu.TracksRefreshQueued or not IsValid(GCAL.Menu.Panel) then return end
    GCAL.Menu.TracksRefreshQueued = true
    timer.Simple(0, RefreshTracks)
end

hook.Add("GCALTrackStarted", "GCAL_MenuTracks", QueueTracksRefresh)
hook.Add("GCALTrackStopped", "GCAL_MenuTracks", QueueTracksRefresh)

local function BuildToggleTabs(parent)
    local current = GCAL.Menu.ToggleTab or "anims"

    local bar = vgui.Create("DPanel", parent)
    bar:Dock(TOP)
    bar:DockMargin(0, 0, 0, 8)
    bar:SetTall(28)
    bar:DockPadding(2, 2, 2, 2)
    bar.Paint = function(_, w, h)
        draw.RoundedBox(5, 0, 0, w, h, colPanelSoftDim)
        surface.SetDrawColor(colLine)
        surface.DrawOutlinedRect(0, 0, w, h, 1)
    end

    local tabs = {}
    local function MakeTab(text, mode, tooltip)
        local active = current == mode

        local tab = vgui.Create("DButton", bar)
        tab:Dock(LEFT)
        tab:SetText("")
        tab:SetTooltip(tooltip)
        tab.Paint = function(self, w, h)
            self.GCALHover = Smooth(self.GCALHover or 0, self:IsHovered() and 1 or 0, 12)

            if active then
                draw.RoundedBox(4, 0, 0, w, h, AlphaTmp(colAccent, 60))
                surface.SetDrawColor(colAccent.r, colAccent.g, colAccent.b, 150)
                surface.DrawOutlinedRect(0, 0, w, h, 1)
            elseif self.GCALHover > 0.01 then
                colHoverWash.a = 10 * self.GCALHover
                draw.RoundedBox(4, 0, 0, w, h, colHoverWash)
            end

            draw.SimpleText(text, "GCAL.Menu.Small", w * 0.5, h * 0.5 - 1,
                active and colText or LerpColor(self.GCALHover, colMuted, colText),
                TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
        end
        tab.DoClick = function()
            if active then return end

            surface.PlaySound("ui/buttonclickrelease.wav")
            GCAL.Menu.ToggleTab = mode
            timer.Simple(0, GCAL.Menu.RefreshLists)
        end

        tabs[#tabs + 1] = tab
    end

    MakeTab("Animations", "anims", "Enable or disable whole animations.")
    MakeTab("TPIK", "tpik", "Turn thirdperson TPIK off for an animation without disabling the animation itself.")

    bar.PerformLayout = function(_, w)
        local inner = w - 4
        local half = math.floor(inner * 0.5)
        tabs[1]:SetWide(half)
        tabs[2]:SetWide(inner - half)
    end
end

local function BuildToggleColumn(scroll)
    local mode = GCAL.Menu.ToggleTab == "tpik" and "tpik" or "anims"
    local isOn = mode == "tpik" and AnimTPIKEnabled or AnimEnabled

    local names = SortedAnimNames()
    if mode == "tpik" then
        names = WithoutLegacyAnims(names)
    end

    local onCount = 0
    for _, name in ipairs(names) do
        if isOn(name) then onCount = onCount + 1 end
    end

    MakeSection(scroll, "TOGGLES", nil, #names > 0 and (onCount .. "/" .. #names .. " on") or nil)
    BuildToggleTabs(scroll)
    BuildToggleAnimList(scroll, mode, isOn)
end

local function BuildLists(panel)
    panel.ToggleScroll:Clear()
    panel.AnimsScroll:Clear()
    buildCache = {}
    xpcall(function()
        BuildToggleColumn(panel.ToggleScroll)
        BuildAnimList(panel.AnimsScroll)
    end, ErrorNoHaltWithStack)
    buildCache = nil
end

function GCAL.Menu.RefreshLists()
    local panel = GCAL.Menu.Panel
    if not IsValid(panel) or not IsValid(panel.ToggleScroll) or not IsValid(panel.AnimsScroll) then return end
    BuildLists(panel)
end

function GCAL.Menu.RefreshActions()
    local panel = GCAL.Menu.Panel
    if not IsValid(panel) or not IsValid(panel.ActionsScroll) then return end
    panel.ActionsScroll:Clear()
    BuildActions(panel)
end

function GCAL.Menu.Refresh()
    local panel = GCAL.Menu.Panel
    if not IsValid(panel) then return end
    if not IsValid(panel.ActionsScroll) or not IsValid(panel.ToggleScroll) or not IsValid(panel.AnimsScroll) then
        return
    end

    panel.ActionsScroll:Clear()
    BuildActions(panel)
    BuildLists(panel)
end

function GCAL.Menu.OpenFrame()
    local existing = IsValid(GCAL.Menu.Panel) and GCAL.Menu.Panel.GCALWindow
    if IsValid(existing) then
        GCAL.Menu.DetachWindow(existing)
        existing:MoveToFront()
        return existing
    end

    local frame = vgui.Create("DFrame")
    frame:SetSize(980, 640)
    frame:Center()
    frame:MakePopup()

    GCAL.Menu.BuildWindow(frame)
    return frame
end

function GCAL.Menu.RegisterDesktopIcon()
    list.Set("DesktopWindows", "GCAL_Menu", {
        title = "GCAL",
        icon = "gcal/squarelogo",
        width = 980,
        height = 640,
        onewindow = true,
        init = function(icon, window)
            local existing = IsValid(GCAL.Menu.Panel) and GCAL.Menu.Panel.GCALWindow
            if IsValid(existing) and existing ~= window then
                window:Remove()
                GCAL.Menu.DetachWindow(existing)
                existing:MoveToFront()
                return
            end

            window.GCALIcon = icon
            GCAL.Menu.BuildWindow(window)

            if KeepOpenEnabled() then
                timer.Simple(0, function()
                    GCAL.Menu.DetachWindow(window)
                end)
            end
        end
    })
end

GCAL.Menu.RegisterDesktopIcon()
timer.Simple(0, GCAL.Menu.RegisterDesktopIcon)

concommand.Add("gcal_menu_open", function()
    GCAL.Menu.OpenFrame()
end)

MsgC(Color(93, 210, 180), "[GCAL] Context menu desktop icon loaded. Hold C and open GCAL from the icon strip.\n")
