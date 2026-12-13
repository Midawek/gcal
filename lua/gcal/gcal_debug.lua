if not CLIENT then return end

local I = GCAL.DebugInternal
local S = GCAL.Menu.Style

local HUD_X = 24
local HUD_MARGIN = 16
local CARD_WIDTH = 340
local CARD_GAP = 8
local CARD_PAD = 12
local LABEL_WIDTH = 64
local TITLE_TALL = 22
local LINE_TALL = 18
local BAR_TALL = 20
local PILL_TALL = 18
local PILL_GAP = 4
local EVENT_TALL = 17
local EVENT_ROWS = 8
local HEADER_TALL = 34

local muted = Color(196, 205, 216)
local shadow = Color(0, 0, 0, 200)
local pillBacking = Color(S.frame.r, S.frame.g, S.frame.b, 170)

local function SolverName(method)
    if method == "normal" then return "gcal" end
    return tostring(method)
end

local function YesNo(value)
    if value then return "yes" end
    return "no"
end

local function Seconds(value)
    return string.format("%.2f s", value)
end

local function Text(text, font, x, y, color, align)
    draw.SimpleText(text, font, x + 1, y + 1, shadow, align)
    draw.SimpleText(text, font, x, y, color, align)
end

local function PaintPill(x, y, w, h, color, text)
    draw.RoundedBox(5, x, y, w, h, pillBacking)
    S.PaintPill(x, y, w, h, color, text)
end

local function EventColor(event)
    if event.color then return event.color end
    if event.level == "fail" then return S.bad end
    if event.level == "warn" then return S.warn end
    return S.text
end

local function TrackPhase(track, now)
    if track.gestureOnHold then return "hold", S.warn end
    if track.segmented and not track.lastSegment then return "segment", S.warn end
    if track.loop then return "loop", S.accent end
    if now < (track.lerpPeakTime or 0) then return "in", S.accent end
    return "out", muted
end

local function TrackSpeed(track)
    return (track.speed or 1) * GCAL.PlaybackSpeed:GetFloat()
end

local function HoldPending(track, now)
    return track.holdTime ~= nil and not track.gestureOnHold and not track.gesturePastHold and not track.holdQuit
        and track.holdTime > now
end

local function CycleMarkers(track, now)
    local markers = {}
    local cycle = track.cycle or 0
    local speed = TrackSpeed(track)
    local holdPending = HoldPending(track, now)

    if holdPending then
        local holdCycle = cycle + (track.holdTime - now) * speed
        if holdCycle <= 1 then markers[#markers + 1] = { frac = holdCycle, color = S.warn } end
    end

    local peak = track.lerpPeakTime or 0
    local blendsOut = not track.loop and not track.gestureOnHold and (not track.segmented or track.lastSegment)
    if blendsOut and peak > now and not (holdPending and peak >= track.holdTime) then
        local peakCycle = cycle + (peak - now) * speed
        if peakCycle <= 1 then markers[#markers + 1] = { frac = peakCycle, color = S.accent } end
    end

    return markers
end

local function CycleText(track)
    local cycle = track.cycle or 0
    local speed = TrackSpeed(track)
    local parts = { string.format("cycle %.2f", cycle) }

    if track.gestureOnHold then
        parts[#parts + 1] = "held"
    elseif track.loop then
        parts[#parts + 1] = "looping"
    elseif track.segmented and not track.lastSegment and cycle >= 1 then
        parts[#parts + 1] = "waiting for segment"
    elseif speed > 0 then
        parts[#parts + 1] = Seconds(math.max(1 - cycle, 0) / speed) .. " to end"
    end

    if speed ~= 1 then parts[#parts + 1] = string.format("x%.2f", speed) end
    return table.concat(parts, "  ·  ")
end

local function BlendText(track, now, phase)
    local parts = { string.format("blend %.2f", track.lerpVal or 1), phase }

    local peak = track.lerpPeakTime or 0
    if phase == "in" and peak > now and not HoldPending(track, now) then
        parts[#parts + 1] = "out in " .. Seconds(peak - now)
    end
    if track.blendWeight and track.blendWeight ~= 1 then
        parts[#parts + 1] = string.format("weight %.2f", track.blendWeight)
    end
    return table.concat(parts, "  ·  ")
end

local function ThirdPersonPill(track, frame)
    if not track.thirdperson then return nil end
    if not IsValid(track.thirdpersonModel) then return { text = "tp, no prop clone", color = S.warn } end

    local solved = track.thirdpersonSolveFrame and track.thirdpersonSolveFrame >= frame - 1
    if not solved then return { text = "tp idle", color = muted } end

    local text = "tp " .. SolverName(track.debugThirdPersonHost)
    if track.debugThirdPersonMode then text = text .. " · " .. track.debugThirdPersonMode end
    return { text = text, color = S.accent }
end

local function TrackPills(trackID, track, frame)
    local pills = {}
    local function Add(cond, text, color)
        if cond then pills[#pills + 1] = { text = text, color = color } end
    end

    local tp = ThirdPersonPill(track, frame)
    if tp then pills[#pills + 1] = tp end
    if IsValid(track.camModel) then
        if track.attachment then
            Add(true, "cambone", S.accent)
        else
            Add(true, "cambone, no attachment", S.warn)
        end
    end
    Add(track.canInterrupt == false, "no interrupt", S.warn)
    Add(track.preventQuit, "prevent quit", S.warn)
    Add(track.blockCode, "blocks " .. tostring(track.blockCodeScope or "all code"), S.warn)
    Add(GCAL.QueuedAnims[trackID] ~= nil, "queued " .. tostring(GCAL.QueuedAnims[trackID]), muted)
    return pills
end

local function TrackInfo(track, data)
    local info = { "bones " .. tostring(track.debugBoneCount or 0) }
    if data.sounds and next(data.sounds) then
        info[#info + 1] = "sounds " .. table.Count(track.soundsPlayed or {}) .. "/" .. table.Count(data.sounds)
    end
    if track.segmented then
        local segment = "segment " .. tostring((track.segmentCount or 0) + 1)
        if track.lastSegment then segment = segment .. ", last" end
        info[#info + 1] = segment
    end
    if track.holdTimeData then
        local hold = "hold " .. Seconds(track.holdTimeData)
        if track.holdQuit then hold = hold .. ", released" end
        info[#info + 1] = hold
    end
    if track.debugGunMode then
        info[#info + 1] = "gun " .. tostring(track.debugGunMode) .. ", " .. tostring(track.debugGunBoneCount or 0) .. " bones"
    end
    return table.concat(info, "  ·  ")
end

local function SequenceText(track)
    if track.poseOnlyLegacy then return "pose only, the model has no sequences", S.warn end
    if track.seqID == nil or track.seqID == -1 then return "not found", S.bad end
    return tostring(track.sequenceName) .. "  #" .. tostring(track.seqID), S.text
end

local function LayoutPills(pills, x, y, width, paint)
    if #pills == 0 then return 0 end

    surface.SetFont(S.smallFont)
    local px, py = x, y
    for _, pill in ipairs(pills) do
        local w = surface.GetTextSize(pill.text) + 14
        if px > x and px + w > x + width then
            px = x
            py = py + PILL_TALL + PILL_GAP
        end
        if paint then PaintPill(px, py, w, PILL_TALL, pill.color, pill.text) end
        px = px + w + PILL_GAP
    end
    return py - y + PILL_TALL + PILL_GAP
end

local function BuildTrackCard(trackID, track, now, frame, compact)
    local data = track.data or {}
    local legacy = data.legacy == true
    local phase, phaseColor = TrackPhase(track, now)
    local card = { kind = "track", trackID = trackID, track = track, legacy = legacy, compact = compact }

    card.rows = {}
    if not compact then
        local modelPath = data.model or (IsValid(track.model) and track.model:GetModel()) or "none"
        local modelColor = S.text
        if not IsValid(track.model) then modelColor = S.bad end
        card.rows[#card.rows + 1] = { kind = "field", label = "model", value = tostring(modelPath), color = modelColor }

        local seqText, seqColor = SequenceText(track)
        card.rows[#card.rows + 1] = { kind = "field", label = "sequence", value = seqText, color = seqColor }
        if track.tpikSequenceName and track.tpikSequenceName ~= track.sequenceName then
            card.rows[#card.rows + 1] = { kind = "field", label = "tpik seq",
                value = tostring(track.tpikSequenceName) .. "  #" .. tostring(track.tpikSeqID), color = S.text }
        end

        card.rows[#card.rows + 1] = { kind = "bar", frac = math.Clamp(track.cycle or 0, 0, 1), color = S.text,
            text = CycleText(track), textColor = S.text, markers = CycleMarkers(track, now) }
        card.rows[#card.rows + 1] = { kind = "bar", frac = 1 - math.Clamp(track.lerpVal or 1, 0, 1), color = S.accent,
            text = BlendText(track, now, phase), textColor = phaseColor }
        card.rows[#card.rows + 1] = { kind = "field", label = "", value = TrackInfo(track, data), color = muted }
        card.pills = TrackPills(trackID, track, frame)
    end
    card.phase, card.phaseColor = phase, phaseColor
    return card
end

local function CardHeight(card)
    if card.kind == "header" then
        local h = CARD_PAD + HEADER_TALL + LayoutPills(card.pills, 0, 0, CARD_WIDTH - CARD_PAD * 2, false)
        if card.note then h = h + LINE_TALL end
        return h + CARD_PAD - PILL_GAP
    end
    if card.kind == "events" then
        return CARD_PAD * 2 + TITLE_TALL + #card.events * EVENT_TALL
    end
    if card.compact then return CARD_PAD * 2 + TITLE_TALL - 4 end

    local h = CARD_PAD * 2 + TITLE_TALL
    for _, row in ipairs(card.rows) do
        if row.kind == "bar" then
            h = h + BAR_TALL
        else
            h = h + LINE_TALL
        end
    end
    local pills = LayoutPills(card.pills, 0, 0, CARD_WIDTH - CARD_PAD * 2 - 8, false)
    if pills > 0 then h = h + 4 + pills - PILL_GAP end
    return h
end

local cardFill = Color(S.panel.r, S.panel.g, S.panel.b, 165)

local function PaintCardFrame(x, y, h, prideLine)
    draw.RoundedBox(7, x, y, CARD_WIDTH, h, cardFill)
    if prideLine then S.PaintPrideLine(x + 10, y, CARD_WIDTH - 20, S.PrideEnabled() and 3 or 1) end
    surface.SetDrawColor(S.line)
    surface.DrawOutlinedRect(x, y, CARD_WIDTH, h, 1)
end

local function PaintBar(x, y, width, frac, color, markers)
    draw.RoundedBox(2, x, y, width, 4, S.AlphaTmp(S.text, 40))
    if frac > 0 then
        draw.RoundedBox(2, x, y, math.max(4, math.floor(width * frac)), 4, S.AlphaTmp(color, 220))
    end
    if markers then
        for _, marker in ipairs(markers) do
            surface.SetDrawColor(marker.color)
            surface.DrawRect(x + math.floor(width * math.Clamp(marker.frac, 0, 1)), y - 3, 1, 10)
        end
    end
end

local function PaintHeader(card, x, y, h)
    PaintCardFrame(x, y, h, true)
    local cx, cy = x + CARD_PAD, y + CARD_PAD

    local logo = S.LogoMaterial()
    if not logo:IsError() then
        local aspect = logo:Width() / math.max(logo:Height(), 1)
        local logoTall = 24
        local logoWide = math.min(64, logoTall * aspect)
        logoTall = logoWide / math.max(aspect, 0.01)
        surface.SetMaterial(logo)
        surface.SetDrawColor(255, 255, 255, 235)
        surface.DrawTexturedRect(cx, cy + (26 - logoTall) * 0.5, logoWide, logoTall)
        cx = cx + logoWide + 10
    end
    draw.SimpleText("Debug", S.titleFont, cx + 1, cy - 1, shadow)
    S.DrawPrideTitle(nil, "Debug", S.titleFont, cx, cy - 2, S.text)

    cy = y + CARD_PAD + HEADER_TALL
    cy = cy + LayoutPills(card.pills, x + CARD_PAD, cy, CARD_WIDTH - CARD_PAD * 2, true)
    if card.note then Text(card.note, S.bodyFont, x + CARD_PAD, cy, muted) end
end

local function PaintTrack(card, x, y, h)
    PaintCardFrame(x, y, h, false)
    local track = card.track
    local accent = S.accent
    if card.legacy then accent = S.warn end
    draw.RoundedBox(2, x + 8, y + 9, 3, h - 18, S.AlphaTmp(accent, 220))

    local cx, cy = x + CARD_PAD + 6, y + CARD_PAD
    local width = CARD_WIDTH - CARD_PAD * 2 - 6

    surface.SetFont(S.subtitleFont)
    local idWide = surface.GetTextSize(tostring(card.trackID))
    Text(tostring(card.trackID), S.subtitleFont, cx, cy + 1, S.text)

    if card.compact then
        local barWide = 56
        local right = x + CARD_WIDTH - CARD_PAD
        local stateText = string.format("%.2f %s", track.lerpVal or 1, card.phase)
        surface.SetFont(S.smallFont)
        local stateWide = surface.GetTextSize(stateText)
        Text(stateText, S.smallFont, right, cy + 2, card.phaseColor, TEXT_ALIGN_RIGHT)
        PaintBar(right - stateWide - 8 - barWide, cy + 8, barWide, 1 - math.Clamp(track.lerpVal or 1, 0, 1), S.accent)
        local nameRoom = right - stateWide - barWide - 24 - (cx + idWide + 8)
        Text(S.FitText(tostring(track.name or "?"), S.bodyFont, nameRoom), S.bodyFont, cx + idWide + 8, cy, muted)
        return
    end

    local kind = "gcal"
    local kindColor = S.accent
    if card.legacy then kind, kindColor = "legacy", S.warn end
    surface.SetFont(S.smallFont)
    local kindWide = surface.GetTextSize(kind) + 14
    PaintPill(x + CARD_WIDTH - CARD_PAD - kindWide, cy, kindWide, PILL_TALL, kindColor, kind)

    local nameRoom = width - idWide - 8 - kindWide - 8
    Text(S.FitText(tostring(track.name or "?"), S.bodyFont, nameRoom), S.bodyFont, cx + idWide + 8, cy, muted)
    cy = cy + TITLE_TALL

    for _, row in ipairs(card.rows) do
        if row.kind == "bar" then
            PaintBar(cx, cy + 7, 88, row.frac, row.color, row.markers)
            Text(S.FitText(row.text, S.smallFont, width - 98), S.smallFont, cx + 98, cy + 2, row.textColor)
            cy = cy + BAR_TALL
        else
            local valueX = cx + LABEL_WIDTH
            if row.label == "" then
                valueX = cx
            else
                Text(row.label, S.smallFont, cx, cy + 2, muted)
            end
            local valueFont = S.bodyFont
            if row.label == "" then valueFont = S.smallFont end
            Text(S.FitText(row.value, valueFont, cx + width - valueX), valueFont, valueX, cy, row.color)
            cy = cy + LINE_TALL
        end
    end

    LayoutPills(card.pills, cx, cy + 4, width - 2, true)
end

local function PaintEvents(card, x, y, h, real)
    PaintCardFrame(x, y, h, false)
    local cx, cy = x + CARD_PAD, y + CARD_PAD
    Text("Events", S.subtitleFont, cx, cy + 1, S.text)
    cy = cy + TITLE_TALL

    for _, event in ipairs(card.events) do
        Text(Seconds(real - event.time), S.smallFont, cx + 40, cy + 2, muted, TEXT_ALIGN_RIGHT)
        local text = event.text
        if event.count > 1 then text = text .. "  ×" .. event.count end
        Text(S.FitText(text, S.smallFont, CARD_WIDTH - CARD_PAD * 2 - 48), S.smallFont, cx + 48, cy + 2, EventColor(event))
        cy = cy + EVENT_TALL
    end
end

local hudTrackIDs = {}

local function BuildHeader(ply, weapon, trackCount)
    local header = { kind = "header", pills = {} }
    local pills = header.pills

    if IsValid(weapon) then
        local strategy = GCAL:GetWeaponBaseStrategy(ply, weapon)
        pills[#pills + 1] = { text = weapon:GetClass(), color = S.text }
        pills[#pills + 1] = { text = "base " .. tostring(strategy and strategy.id or "default"), color = muted }
        if I.GetLegacyFlipState(weapon).flipmode then pills[#pills + 1] = { text = "flipped", color = S.warn } end
    else
        pills[#pills + 1] = { text = "no weapon", color = muted }
    end

    if GCAL.MuteSounds:GetBool() then pills[#pills + 1] = { text = "muted", color = S.warn } end
    local speed = GCAL.PlaybackSpeed:GetFloat()
    if speed ~= 1 then pills[#pills + 1] = { text = string.format("speed x%.2f", speed), color = S.warn } end

    if trackCount == 0 then header.note = "No active tracks" end
    return header
end

local function BuildEvents(real)
    local events = GCAL.DebugEvents
    local shown = {}
    for i = #events, 1, -1 do
        local event = events[i]
        if real - event.time > I.EventSeconds or #shown >= EVENT_ROWS then break end
        shown[#shown + 1] = event
    end
    if #shown == 0 then return nil end
    return { kind = "events", events = shown }
end

local function StackHeight(cards)
    local total = 0
    for _, card in ipairs(cards) do
        total = total + CardHeight(card)
    end
    return total + CARD_GAP * math.max(#cards - 1, 0)
end

hook.Add("HUDPaint", "GCAL_DebugHUD", function()
    if not GCAL.Debug:GetBool() then return end
    S.UpdateAccent()

    local now = CurTime()
    local real = RealTime()
    local frame = FrameNumber()
    local ply = LocalPlayer()
    local weapon = IsValid(ply) and ply:GetActiveWeapon() or nil

    local ids = I.SnapshotTrackIDs(hudTrackIDs)
    table.sort(ids, function(a, b) return tostring(a) < tostring(b) end)

    local header = BuildHeader(ply, weapon, #ids)
    local events = BuildEvents(real)
    local available = ScrH() - HUD_MARGIN * 2

    local function Build(compact, limit)
        local cards = { header }
        for i = 1, math.min(#ids, limit) do
            local track = GCAL.ActiveTracks[ids[i]]
            if track then cards[#cards + 1] = BuildTrackCard(ids[i], track, now, frame, compact) end
        end
        if events then cards[#cards + 1] = events end
        return cards
    end

    local cards = Build(false, #ids)
    if StackHeight(cards) > available then
        local limit = #ids
        cards = Build(true, limit)
        while limit > 0 and StackHeight(cards) > available do
            limit = limit - 1
            header.note = "+" .. (#ids - limit) .. " more tracks"
            cards = Build(true, limit)
        end
    end

    local y = math.max(HUD_MARGIN, math.floor(ScrH() * 0.5 - StackHeight(cards) * 0.5))
    for _, card in ipairs(cards) do
        local h = CardHeight(card)
        if card.kind == "header" then
            PaintHeader(card, HUD_X, y, h)
        elseif card.kind == "events" then
            PaintEvents(card, HUD_X, y, h, real)
        else
            PaintTrack(card, HUD_X, y, h)
        end
        y = y + h + CARD_GAP
    end
end)

local function Say(color, text)
    MsgC(S.accent, "[GCAL] ", color, text, "\n")
end

local function Section(title)
    MsgC(S.text, "\n  " .. title .. "\n")
end

local function Field(label, value, color, width)
    width = width or 18
    MsgC(S.muted, "    " .. label .. string.rep(" ", math.max(width - #label, 1)), color or S.text, tostring(value), "\n")
end

concommand.Add("gcal_list_anims", function()
    local names = {}
    local width = 0
    for name in pairs(GCAL.Anims or {}) do
        names[#names + 1] = tostring(name)
        width = math.max(width, #tostring(name))
    end
    table.sort(names)

    Say(S.text, #names .. " registered animations")
    for _, name in ipairs(names) do
        local anim = GCAL.Anims[name] or {}
        local color = S.text
        if anim.legacy then color = S.warn end
        MsgC(color, "    " .. name .. string.rep(" ", width - #name + 2), S.muted,
            "track " .. tostring(anim.group_name or "default"), "\n")
    end
end, nil, "List every registered GCAL animation and its track.")

local function AnimAutocomplete(command, args)
    local needle = string.lower(string.Trim(args or ""))
    local matches = {}

    for name in pairs(GCAL.Anims or {}) do
        name = tostring(name)
        if needle == "" or string.StartsWith(string.lower(name), needle) then
            matches[#matches + 1] = command .. " " .. name
        end
    end

    table.sort(matches)
    return matches
end

local function TrackAutocomplete(command, args)
    local needle = string.lower(string.Trim(args or ""))
    local matches = {}

    for trackID in pairs(GCAL.ActiveTracks) do
        trackID = tostring(trackID)
        if needle == "" or string.StartsWith(string.lower(trackID), needle) then
            matches[#matches + 1] = command .. " " .. trackID
        end
    end

    table.sort(matches)
    return matches
end

concommand.Add("gcal_play", function(_, _, args)
    local name = args[1]
    local trackID = args[2]

    if not name or name == "" then
        Say(S.warn, "Usage: gcal_play <animation> [track]")
        return
    end

    local anim = GCAL.Anims[name]
    if not anim then
        Say(S.bad, "'" .. name .. "' isn't registered")
        return
    end

    if GCAL.IsAnimEnabled and not GCAL:IsAnimEnabled(name) then
        Say(S.warn, "'" .. name .. "' is disabled in the GCAL menu")
        return
    end

    local ok, reason = GCAL:Play(name, trackID)
    local resolved = trackID or anim.group_name or "default"
    if not ok then
        Say(S.bad, "Couldn't play '" .. name .. "': " .. tostring(reason))
        return
    end

    local active = GCAL.ActiveTracks[resolved]
    if active and active.name == name then
        Say(S.text, "Playing '" .. name .. "' on '" .. resolved .. "'")
    else
        Say(S.text, "Queued '" .. name .. "' on '" .. resolved .. "'")
    end
end, AnimAutocomplete, "Play a registered GCAL animation. Usage: gcal_play <animation> [track]")

concommand.Add("gcal_debug_sequences", function(_, _, args)
    local target = args[1]
    if not target or target == "" then
        Say(S.warn, "Usage: gcal_debug_sequences <animation> | <model.mdl> [sequence]")
        return
    end

    local modelPath, sequenceName
    local anim = GCAL.Anims[target]
    if anim then
        if not anim.model then
            Say(S.bad, "'" .. target .. "' has no model")
            return
        end
        modelPath = anim.model
        sequenceName = anim.sequence or target
        Say(S.text, "Sequences of '" .. target .. "'")
        Field("Explicit sequence", anim.sequence or "none")
    elseif string.EndsWith(string.lower(target), ".mdl") then
        modelPath = target
        sequenceName = args[2]
        Say(S.text, "Sequences of " .. target)
    else
        Say(S.bad, "'" .. target .. "' isn't a registered animation or a .mdl path")
        return
    end

    local normalizedPath = I.NormalizeModelPath(modelPath)
    Field("Model", normalizedPath)

    local model = ClientsideModel(normalizedPath, RENDERGROUP_BOTH)
    if not IsValid(model) then
        Say(S.bad, "Couldn't create " .. normalizedPath .. ". Check that garrysmod/" .. normalizedPath .. " exists.")
        return
    end

    model:SetNoDraw(true)
    model:SetupBones()

    local sequenceList = model.GetSequenceList and (model:GetSequenceList() or {}) or {}
    Section("Sequences (" .. #sequenceList .. ")")

    if #sequenceList == 0 then
        Say(S.warn, "The model has no sequences. It's a prop or ragdoll without animations, it didn't finish loading,"
            .. " or its .vvd or .vtx files are missing.")
        model:Remove()
        return
    end

    for i, name in ipairs(sequenceList) do
        MsgC(S.muted, string.format("    %4d  ", i), S.text, tostring(name), "\n")
    end

    if sequenceName and sequenceName ~= "" then
        MsgC("\n")
        local seqID = model:LookupSequence(sequenceName)
        if seqID ~= -1 then
            Say(S.text, string.format("Found '%s' as #%d, %.2f seconds long", sequenceName, seqID,
                model:SequenceDuration(seqID)))
        else
            Say(S.bad, "'" .. sequenceName .. "' isn't on the model")
            local lowerTarget = string.lower(sequenceName)
            for _, name in ipairs(sequenceList) do
                if string.lower(name) == lowerTarget then
                    Say(S.warn, "'" .. name .. "' matches without case. Fix the case in the registration.")
                end
            end
        end
    end

    model:Remove()
end, AnimAutocomplete,
    "Print the sequences of a registered animation's model, or of any model. "
        .. "Usage: gcal_debug_sequences <animation> | <model.mdl> [sequence]")

concommand.Add("gcal_debug_track", function(_, _, args)
    local trackID = args[1] or "legacy_left_arm"
    local track = GCAL.ActiveTracks[trackID]

    if not track then
        Say(S.warn, "'" .. tostring(trackID) .. "' isn't active")
        return
    end

    local frame = FrameNumber()
    local data = track.data or {}
    Say(S.text, "Track " .. tostring(trackID) .. ": " .. tostring(track.name))

    Section("Track")
    Field("Kind", data.legacy and "legacy" or "native")
    Field("Model", data.model or "none")
    local seqText, seqColor = SequenceText(track)
    Field("Sequence", seqText, seqColor)
    Field("Cycle", string.format("%.4f", track.cycle or 0))
    Field("Blend", string.format("%.4f", track.lerpVal or 1))
    if track.blockCode then
        Field("Blocks code", track.blockCodeScope and ("scope " .. tostring(track.blockCodeScope)) or "every scope")
    else
        Field("Blocks code", "no")
    end
    Field("Last arm target", track.debugTargetEntity or "none")
    Field("Bones moved", track.debugBoneCount or 0)
    Field("Gun mode", track.debugGunMode or "off")
    Field("Gun bones moved", track.debugGunBoneCount or 0)

    Section("Thirdperson")
    Field("Uses TPIK", YesNo(track.thirdperson))
    if track.thirdperson then
        if track.debugThirdPersonHost then
            Field("Solver", SolverName(track.debugThirdPersonHost))
        else
            Field("Solver", "not rendered yet", S.muted)
        end
        local solved = track.thirdpersonSolveFrame and track.thirdpersonSolveFrame >= frame - 1
        Field("Solved this frame", YesNo(solved))
        Field("Mode", track.debugThirdPersonMode or "not solved yet")
        Field("Root bone", track.debugThirdPersonRootBone or "not cached")
        if IsValid(track.thirdpersonModel) then
            Field("Prop clone", track.debugThirdPersonModel or tostring(track.thirdpersonModel))
            Field("Visible materials", YesNo(track.thirdpersonModelHasVisibleMaterials))
            Field("Ready frame", track.thirdpersonModelReadyFrame or "none")
            Field("Drawn frame", track.debugThirdPersonModelDrawFrame or "none")
            if track.debugThirdPersonModelDistance then
                Field("Hand distance", string.format("%.1f units", track.debugThirdPersonModelDistance))
            end
        else
            Field("Prop clone", "none", S.warn)
        end
    end

    local ply = LocalPlayer()
    local weapon = IsValid(ply) and ply:GetActiveWeapon() or nil
    local vm = IsValid(ply) and ply:GetViewModel() or nil
    local handsEnt = IsValid(ply) and ply:GetHands() or nil
    local renderContext = GCAL:BuildWeaponRenderContext(ply, weapon, vm, handsEnt)
    vm = renderContext.vm

    Section("Weapon")
    Field("Strategy", renderContext.strategy_id)
    local flip = I.GetLegacyFlipState(weapon)
    if IsValid(weapon) then
        Field("Class", weapon:GetClass())
        Field("Flip default", YesNo(flip.lefty))
        Field("Flip now", YesNo(flip.flippedNow))
        Field("Legacy flip", YesNo(flip.flipmode))
        Field("Legacy side", flip.targetSide)
    else
        Field("Class", "none", S.muted)
    end

    if not IsValid(vm) then
        MsgC("\n")
        Say(S.warn, "No viewmodel, so bones can't be compared")
        return
    end

    vm:SetupBones()
    if IsValid(handsEnt) then handsEnt:SetupBones() end
    if IsValid(track.model) then track.model:SetupBones() end

    local targetBones = track.bones or {}
    if data.legacy then targetBones = flip.targetBones end

    local targetEnt = GCAL:ResolveArmTarget(renderContext, targetBones)
    if not IsValid(targetEnt) then
        MsgC("\n")
        Say(S.warn, "No arm target entity, so bones can't be compared")
        return
    end

    local pairsFound = {}
    for k, boneName in ipairs(track.bones or {}) do
        local targetBoneName = boneName
        if data.legacy then targetBoneName = flip.targetBones[k] or boneName end
        local targetBone = targetEnt:LookupBone(targetBoneName)
        local sourceBoneName = track.sourceBones and track.sourceBones[k] or boneName
        if sourceBoneName == I.ULNA_L then sourceBoneName = I.FOREARM_L end
        local modelBone = IsValid(track.model) and track.model:LookupBone(sourceBoneName) or nil
        if targetBone ~= nil and targetBone >= 0 and modelBone ~= nil and modelBone >= 0 then
            pairsFound[#pairsFound + 1] = { target = targetBoneName, targetBone = targetBone,
                source = sourceBoneName, sourceBone = modelBone }
        end
    end

    Section("Bones (" .. #pairsFound .. " of " .. #(track.bones or {}) .. " matched on " .. tostring(targetEnt) .. ")")
    for i, pair in ipairs(pairsFound) do
        MsgC(S.text, "    " .. pair.target, S.muted, "  from  ", S.text, pair.source, "\n")
        if i <= 3 then
            local targetMatrix = targetEnt:GetBoneMatrix(pair.targetBone)
            local sourceMatrix = track.model:GetBoneMatrix(pair.sourceBone)
            if targetMatrix and sourceMatrix then
                local delta = sourceMatrix:GetTranslation() - targetMatrix:GetTranslation()
                MsgC(S.muted, string.format("      offset %.3f, %.3f, %.3f\n", delta.x, delta.y, delta.z))
            end
        end
    end
end, TrackAutocomplete, "Print the state of an active GCAL track. Usage: gcal_debug_track [track]")

concommand.Add("gcal_stop", function(_, _, args)
    local trackID = args[1]

    if trackID and trackID ~= "" then
        local active = GCAL.ActiveTracks[trackID] ~= nil
        local queued = GCAL.QueuedAnims[trackID] ~= nil
        GCAL:StopTrack(trackID)
        if active then
            Say(S.text, "Stopped '" .. trackID .. "'")
        elseif queued then
            Say(S.text, "Cleared the queue of '" .. trackID .. "'")
        else
            Say(S.warn, "'" .. trackID .. "' isn't active")
        end
        return
    end

    local stopped = 0
    for _, activeTrackID in ipairs(GCAL:GetActiveTrackIDs()) do
        GCAL:StopTrack(activeTrackID)
        stopped = stopped + 1
    end
    table.Empty(GCAL.QueuedAnims)

    if stopped == 1 then
        Say(S.text, "Stopped 1 track")
    else
        Say(S.text, "Stopped " .. stopped .. " tracks")
    end
end, TrackAutocomplete, "Stop one GCAL track, or every active track when no track is given. Usage: gcal_stop [track]")
