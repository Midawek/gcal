# GCAL: GMod Compliant Armature Layer

### Developer Documentation :3

GCAL, short for Garry's Mod Compliant Armature Layer, is an offhand animation library for the left hand, the right hand and both hands. It works on top of any supported SWEP. It's a drop-in replacement for VManip with full backwards compatibility. The full feature set is listed in the Workshop description.

## Contents

1. [Overview](#1-overview)
2. [Getting started](#2-getting-started)
3. [Registering animations](#3-registering-animations)
4. [Playback and tracks](#4-playback-and-tracks)
5. [Runtime query API](#5-runtime-query-api)
6. [Hooks reference](#6-hooks-reference)
7. [Thirdperson (TPIK)](#7-thirdperson-tpik)
8. [Camera bone (cambone)](#8-camera-bone-cambone)
9. [Weapon-base strategies](#9-weapon-base-strategies)
10. [Multiplayer and networking](#10-multiplayer-and-networking)
11. [Migrating from VManip and VMLegs](#11-migrating-from-vmanip-and-vmlegs)
12. [Debugging](#12-debugging)
13. [Convar reference](#13-convar-reference)
14. [Integrations](#14-integrations)
15. [Deprecated and removed fields](#15-deprecated-and-removed-fields)
16. [API index](#16-api-index)

Every API table uses these realms: **client** (only defined clientside), **server** (only serverside) and **shared** (defined on both). On the server, track getters always return their "inactive" value, because tracks only exist on clients.

---

## 1. Overview

An addon registers an **animation** once, then asks GCAL to play it on a named **track**. For every playing track GCAL owns a hidden **gesture model**. Once per frame GCAL advances its cycle, reads the animated bones from it and writes them onto the viewmodel, the hands entity or, in thirdperson, the player model.

### Terms

The rest of this document uses these words with exactly these meanings.

| Term | Meaning |
| :--- | :------ |
| Animation | A registered name plus its data, from `GCAL:RegisterAnim`. Stored normalized in `GCAL.Anims[name]`, which is the same table as `VManip.Anims` and `VMLegs.Anims`. |
| Native animation | An animation registered through `GCAL:Register*`. The debug HUD labels it `gcal`. |
| Legacy animation | An animation registered through the VManip shim (`legacy = true`). The debug HUD labels it `legacy`. See [Native vs legacy](#native-vs-legacy-animations). |
| Track | A runtime slot, named by any string called the track ID. Tracks play at the same time. Starting an animation on a busy track replaces the old one, unless the old one can't be interrupted ([Interrupting and queueing](#interrupting-and-queueing)). Runtime state is stored in `GCAL.ActiveTracks[trackID]` ([track table](#the-track-table)), on the client only. |
| Queued animation | At most one animation name per track, waiting in `GCAL.QueuedAnims[trackID]` for the track to be free. |
| Gesture model | The hidden `ClientsideModel` of the registered `model`. GCAL reads the animated bones from it and draws it in firstperson, so props authored into it are visible. `GCAL:GetGestureModel(trackID)` returns it. |
| Camera model | A second hidden copy of the model, used only to read the cambone attachment ([8](#8-camera-bone-cambone)). |
| TPIK model | A separate gesture model playing the thirdperson `sequence` from `GCAL:RegisterTPIKOptions`. Without one, thirdperson reads the gesture model. Section [7](#7-thirdperson-tpik) calls whichever of the two thirdperson reads the "animated model". |
| Prop clone | A visible copy of the registered model drawn on the player's hand in thirdperson ([Prop clone](#prop-clone)). |
| Target entity | The entity GCAL writes arm bones to: the viewmodel if it has any target bone, otherwise the player's hands entity. Weapon-base strategies can override this ([9](#9-weapon-base-strategies)). |
| Blend (`lerpVal`) | How far a track is from the weapon pose: **1 = weapon pose** (the animation has no effect), **0 = full animation**. It's the same convention as VManip's `VMatrixlerp`. "Blending in" moves it toward 0, and "blending out" moves it back toward 1. `GCAL:GetLerp(trackID)` returns it. |
| TPIK options | Thirdperson-only settings from `GCAL:RegisterTPIKOptions`, stored in `GCAL.TPIKOptions[name]`. |

### Lifecycle

1. Your addon calls `GCAL:RegisterAnim(name, data)` during clientside initialization.
2. Your addon calls `GCAL:Play(name, trackID)` when gameplay wants the animation.
3. GCAL creates the gesture model and, when enabled, a camera model, a prop clone and a TPIK model. It resolves the sequence and stores the track in `GCAL.ActiveTracks`.
4. Once per frame a shared updater starts queued animations and advances every track: cycle, blend, sounds, hold and segment state. `Think` and the render hooks drive the updater, and a `FrameNumber()` check guards it. The render hooks only draw the result, so drawing both firstperson and thirdperson can't speed an animation up or skip short clips.
5. In the viewmodel pass (`PreDrawPlayerHands` / `PostDrawViewModel`) GCAL places the gesture model, draws it, and blends its bone matrices into the target entity's.
6. When the animation finishes, is stopped, or is replaced, GCAL removes its models and fires the stop hooks.

### Firstperson vs thirdperson

Firstperson is a direct bone copy and blend from the gesture model onto the target entity. It is the primary, most stable path.

Thirdperson reuses the same track timing. It does not run a second copy of the animation. By default GCAL's TPIK solves each arm with a two-bone IK chain that uses the player model's own bone lengths. The animated hand becomes a target, the elbow bends the way the animation's elbow does, and GCAL copies twist and finger poses from the animation. A prop clone renders addon props on the player's hand. Player models and weapon bases differ, so thirdperson often needs its own tuning. Keep regular data in `RegisterAnim` and put thirdperson-only tuning in `GCAL:RegisterTPIKOptions`. Section [7](#7-thirdperson-tpik) has the details.

### Native vs legacy animations

Native addons use `GCAL:RegisterAnim`, `GCAL:Play`, track IDs and GCAL hooks. The `VManip` / `VMLegs` shim keeps old addons working. VManip registrations become legacy animations on the `legacy_left_arm` track, with tolerant sequence lookup, VManip flip handling, VManip's start checks and the VManip globals synced every frame. VMLegs registrations play on the `legs` track and aren't legacy animations ([What the shim does](#what-the-shim-does)). Legacy animations get no TPIK, `gun_mode`, `blend_weight` or easing, to encourage porting. New code should not depend on `VManip.*` globals such as `VManip.VMGesture` or `VManip.Cycle`. Section [11](#11-migrating-from-vmanip-and-vmlegs) covers porting.

---

## 2. Getting started

### Load order and realm

GCAL loads from `lua/autorun/gcal_init.lua` on both realms.

| Realm | Loaded files | What you can do there |
| :---- | :----------- | :-------------------- |
| client | lerp, core (with tpik), menu, compat, mp, legs, debug | Register, play, query, render, strategies, menu, hooks. |
| server | lerp, core, compat, mp | Tell clients to play or stop ([10](#10-multiplayer-and-networking)) and relay multiplayer sync. Registration works but is only stored, and nothing plays. |

`lua/autorun/aaa_gcal_shim.lua` runs before almost everything else and creates the `GCAL` table and stub `VManip`/`VMLegs` tables. That way GCAL keeps VManip registrations made before it loads and imports them later. Because the `GCAL` table can exist before GCAL itself has loaded, check for a function rather than the table:

```lua
-- lua/autorun/client/myaddon_gcal.lua
if not GCAL or not GCAL.RegisterAnim then return end

GCAL:RegisterSecondHandAnim("myaddon_ping", {
    model = "myaddon/c_ping.mdl",
    sequence = "ping",
    addon_name = "My Addon"
})
```

Files in `lua/autorun/client/` run after the shared `lua/autorun/` files, so GCAL is ready by then. If your file can run earlier, register from a hook you control, for example `InitPostEntity`. Register once, never every frame.

### Register

```lua
GCAL:RegisterSecondHandAnim("myaddon_ping", {
    model = "myaddon/c_ping.mdl", -- relative to models/ (a leading "models/" is stripped)
    sequence = "ping",
    lerp_peak = 0.5,              -- seconds after start before blending back out
    easing_in = "OutCubic",
    easing_out = "OutQuad"
})
```

`GCAL:RegisterAnim(name, data)` and the hand helpers return `true` on success and `false` when `name` isn't a string or `data` isn't a table. Like VManip, `RegisterAnim` also accepts an extra leading argument. When the first argument isn't a string, it uses the next two as `name, data`. GCAL normalizes `data` in place, so keep your own copy if you reuse the table. Section [15](#15-deprecated-and-removed-fields) describes how GCAL handles renamed and removed fields.

Re-registering a name that is currently playing re-applies the new data to the running track, which helps when hot-reloading. It doesn't change everything:

- `model` and `sequence` aren't resolved again, and skin and bodygroups aren't re-applied to models that already exist.
- A blend-out that is already scheduled keeps its time. A new `lerp_peak` only applies from the next re-arm ([Blending and easing](#field-reference)).
- `holdtime` only applies if the track had none.

If `thirdperson` or `cambone` changed, the track restarts from the beginning instead. `GCALTrackStopped`, `on_start` and `GCALTrackStarted` fire again, `on_finish` and `on_interrupt` don't, and the track keeps its queued animation. The restart is a full `GCAL:Play`, so it can fail and leave the track stopped. For example, it can return `"blocked"` mid-reload, or the animation can be disabled in the menu. GCAL detects these two changes by comparing the running track's data with the new table, so re-registering the same table after editing them in place never restarts the track. The track also restarts when [whether it uses TPIK](#7-thirdperson-tpik) would now be decided differently, or when its [TPIK `sequence`](#options-reference) was added, removed or renamed.

### Play from the client

```lua
GCAL:Play("myaddon_ping")                 -- on the animation's registered track (left_arm here)
GCAL:Play("myaddon_ping", "myaddon_slot") -- on an explicit track
GCAL:PlaySecondHand("myaddon_ping")       -- always on left_arm unless you pass a track
```

| `GCAL:Play` returns | When |
| :------------------ | :--- |
| `true` | The animation started. |
| `true` | It was queued because the track holds a `can_interrupt = false` animation ([Interrupting and queueing](#interrupting-and-queueing)). |
| `true` | The player disabled it in the GCAL menu. Nothing plays and `GCALAnimSuppressed` fires. |
| `false, "not_found"` | Not registered, or `name` isn't a string. |
| `false, "no_model"` | No `model`, or the model failed to load. |
| `false, "no_sequence"` | The sequence can't be found on the model. |
| `false, "blocked"` | A legacy animation failed VManip's [start checks](#what-the-shim-does), `VManipPrePlayAnim` returned `false`, or a weapon-base strategy's `prePlayAnim` did. A busy track is one of the start checks, so legacy animations never queue here. It's worth retrying later. |
| `false, "replaced"` | Something else claimed the track while the old animation was being replaced. See [Callbacks](#callbacks). |

The checks run in this order: menu, registry, `model` field, legacy start checks, `VManipPrePlayAnim`, the queue, then loading the model and resolving the sequence. So on a track busy with a `can_interrupt = false` animation, an animation whose model fails to load is still queued and returns `true`. The failure only shows when the queue plays it. If resolving the sequence or setting up thirdperson raises any other Lua error, GCAL removes the half-built models and re-raises the error without its original stack trace. GCAL doesn't catch errors elsewhere in setup. On the server `GCAL:Play` returns something else. See [Play from the server](#play-from-the-server).

To avoid restarting a long gesture, check the track first. For actions that should replace themselves, call `GCAL:Play` again on the same track.

```lua
if not GCAL:IsTrackActive("left_arm") then
    GCAL:Play("myaddon_ping")
end
```

### Play from the server

```lua
GCAL:Play("myaddon_ping", nil, ply)        -- recipients: a player, a table of players or a CRecipientFilter
GCAL:Play(ply, "myaddon_ping", "left_arm") -- recipients first also works (on the client the first argument is ignored)
GCAL:Play("myaddon_ping")                  -- no recipients: broadcast
```

The server only sends a net message. It returns `true` for any name without checking the registry, and `false` without a name, so register the animation on the clients. See [10](#10-multiplayer-and-networking) for stopping tracks from the server and for a SWEP example.

### Recommended naming

Every addon and every imported VManip animation shares one registry, so use stable, namespaced names. They also keep debug output and the menu readable:

```lua
GCAL:RegisterSecondHandAnim("myaddon_tablet_open", { ... })
GCAL:RegisterSecondHandAnim("myaddon_tablet_close", { ... })
GCAL:RegisterSecondHandAnim("myaddon_tablet_press", { ... })
```

Avoid generic names like `open`, `use`, or `idle` unless the animation is internal and cannot conflict. GCAL stores menu preferences in cookies keyed by the name. The key replaces every character outside `[A-Za-z0-9_]` with `_`, so `my.anim` and `my_anim` share their settings.

---

## 3. Registering animations

### Hand helpers and aliases

```lua
GCAL:RegisterHandAnim("myaddon_left_press", "left", { model = "myaddon/c_left_press.mdl" })
GCAL:RegisterSecondHandAnim("myaddon_offhand_press", { model = "myaddon/c_left_press.mdl" })   -- hand = "left"
GCAL:RegisterRightHandAnim("myaddon_right_press", { model = "myaddon/c_right_press.mdl" })     -- hand = "right"
GCAL:RegisterBothHandsAnim("myaddon_two_hand_panel", { model = "myaddon/c_two_hand_panel.mdl" }) -- hand = "both"
```

Each helper overwrites `data.hand` and calls `GCAL:RegisterAnim`. All of them are shared.

| Hand | Accepted values | Default `bones` | Default track |
| :--- | :-------------- | :-------------- | :------------ |
| Left / second / offhand | `left`, `left_arm`, `l`, `second`, `second_hand`, `secondhand`, `offhand`, and any unrecognized value | `GCAL.GROUPS.LEFT_ARM` | `left_arm` |
| Right | `right`, `right_arm`, `r` | `GCAL.GROUPS.RIGHT_ARM` | `right_arm` |
| Both | `both`, `both_hands`, `bothhands`, `both_arms`, `dual` | `GCAL.GROUPS.BOTH_ARMS` | `both_arms` |

Matching is case-insensitive. The `GCAL.GROUPS` lists hold the ValveBiped upper arm, forearm, hand, wrist, ulna and finger bones for each side. `BOTH_ARMS` is the left list followed by the right list. GCAL shares these lists by reference and never copies them. An animation registered with a hand alias stores the shared `GCAL.GROUPS` list as its `bones`, so editing `anim.bones` or the result of `GetHandBones` in place changes that group for every animation. Pass your own table instead.

| Function | Realm | Returns |
| :------- | :---- | :------ |
| `GCAL:NormalizeHand(hand)` | shared | `"left"`, `"right"` or `"both"`. |
| `GCAL:GetHandBones(hand)` | shared | The matching `GCAL.GROUPS` list. |
| `GCAL:GetHandTrack(hand)` | shared | `"left_arm"`, `"right_arm"` or `"both_arms"`. |

**Target hand vs source hand.** `hand` picks the viewmodel bones GCAL writes to. `source_hand` picks the bones it reads from your model. Use `source_hand` to drive the right hand from a left-authored sequence:

```lua
GCAL:RegisterRightHandAnim("myaddon_scanner_ping_right", {
    model = "myaddon/c_scanner.mdl",
    sequence = "scanner_ping",
    source_hand = "left"
})
```

Bones are paired by index: `source_bones[k]` drives `bones[k]`. In firstperson GCAL reads a source bone named `ValveBiped.Bip01_L_Ulna` from the gesture model's `L_Forearm`. It reads `R_Ulna` as-is.

Custom bone lists work the same way:

```lua
GCAL:RegisterRightHandAnim("myaddon_trigger_finger", {
    model = "myaddon/c_trigger.mdl",
    bones = { "ValveBiped.Bip01_R_Finger1", "ValveBiped.Bip01_R_Finger11", "ValveBiped.Bip01_R_Finger12" }
    -- source_bones defaults to the same list
})
```

### Field reference

**Model and sequence**

| Field | Type | Default | Description |
| :---- | :--- | :------ | :---------- |
| `model` | string | **required** | Model containing the sequence, relative to `models/`. A leading `models/` (lowercase) is stripped. |
| `sequence` | string | animation name | Sequence to play. GCAL looks up the animation name first, then `sequence`, then a case-insensitive match of either, so a model sequence named like the animation wins. |
| `model_scale` | number | 1 | Scale of the gesture model. Under legacy flip it is negative, so the model is mirrored. The TPIK model and prop clone use it too. |
| `model_skin` | number | | Skin of the gesture model, copied to the prop clone. |
| `model_bodygroups` | table | | `{ [bodygroupID] = value, ... }` for the gesture model, copied to the prop clone. |

**Timing**

| Field | Type | Default | Description |
| :---- | :--- | :------ | :---------- |
| `speed` | number | 1 | Cycles per second. Like VManip, GCAL advances the cycle by `FrameTime() * speed * gcal_playback_speed`, so at `speed = 1` the whole sequence takes one second whatever its authored length. Use `speed = 1 / authoredSeconds` to play at the authored rate. |
| `startcycle` | number | 0 | Cycle to start at (0 to 1). |
| `loop` | bool | false | Wraps the cycle and never blends out. `GCAL:QuitHolding(trackID)` ends the loop on the next update. The cycle stops wrapping, and the track stops once the cycle has reached 1 **and** the blend-out has finished. The blend-out still starts `lerp_peak` after the last wrap, so it may already be due at the release, or the cycle may run past 1 while it finishes. `GCAL:StopTrack` cuts the loop at once. |
| `holdtime` | number | | Seconds after start at which the cycle freezes until `GCAL:QuitHolding` ([Holding](#holding)). The blend stays where it is while held. |
| `preventquit` | bool | false | `GCAL:QuitHolding(trackID)` without an animation name won't release this hold or loop. `QuitHolding(trackID, name)` still does. |
| `segmented` | bool | false | Segment mode, see [Segments](#segments). |
| `duration` | number | | Only the legacy pose-only fallback reads it, for a `legacy` model reporting zero sequences. There it sets the reported duration. Without it the fallback uses `holdtime`, then `lerp_peak`, then 1. Normal animations report the sequence duration. |

**Blending and easing**

A track [blends](#terms) in until `lerp_peak`, then blends back out. A non-looping, non-segmented track ends the moment its cycle reaches 1, so keep `lerp_peak` plus the blend-out shorter than the clip or the arm snaps back.

| Field | Type | Default | Description |
| :---- | :--- | :------ | :---------- |
| `lerp_peak` | number | 0.5 | Seconds after start at which the blend-out begins. Compared against `CurTime()` and not scaled by `speed` or `gcal_playback_speed`. Re-armed on every loop, when the last segment starts, and after a hold release (`lerp_peak - holdtime` from the release). |
| `lerp_speed_in` / `lerp_speed_out` | number | 1 | Blend rate. A full blend takes `1 / (7 * lerp_speed)` seconds (about 0.14 s at 1). |
| `ease_in_time` / `ease_out_time` | number | | Blend durations in seconds. They override `lerp_speed_in` / `lerp_speed_out`. A value of 0 or less is ignored. |
| `easing_in` / `easing_out` | string | `"Legacy"` | Easing used while blending in / out. Ignored on the `legacy_left_arm` track. |
| `lerp_curve` | number | 1 | Exponent of the `Legacy` easing (`t ^ lerp_curve`). Applies to whichever side is still `Legacy`. |
| `blend_weight` | number | 1 | Caps how strongly the animation overrides the pose (0 to 1), in firstperson, `gun_mode` and TPIK. Ignored on the `legacy_left_arm` track. |

Easing names: `Linear`, `InQuad`, `OutQuad`, `InOutQuad`, `InCubic`, `OutCubic`, `InOutCubic`, `OutElastic` (overshoots, good for snappy or bouncy moves) and `Legacy` (VManip's power curve). The functions are in `GCAL.Lerp` (shared) and have the signature `fn(t, b, c, d)`, where `b` is the start value, `c` the change and `d` the duration. `GCAL.Lerp.Get(name)` returns one. Names are case-sensitive, and an unknown or misspelled name becomes `OutQuad` without a warning. GCAL calls them as `fn(lerpVal, 0, 1, 1)`. The exception is `Legacy(t, a, b, power)`, whose 4th argument is the exponent. GCAL calls it as `Legacy(lerpVal, 0, 1, lerp_curve)`.

```lua
GCAL:RegisterSecondHandAnim("myaddon_snap_wave", {
    model = "myaddon/c_wave.mdl",
    ease_in_time = 0.25,      -- 0.25 s to blend in
    ease_out_time = 0.4,      -- 0.4 s to blend out
    easing_in = "OutElastic", -- springy entry
    easing_out = "InOutQuad",
    lerp_peak = 0.8,
    blend_weight = 0.85       -- never fully override the weapon pose
})
```

**Bones and tracks**

| Field | Type | Default | Description |
| :---- | :--- | :------ | :---------- |
| `hand` | string | `"left"` | Target hand, see the alias table. Aliases: `arm`, `bone_group`. Unknown values mean left. |
| `bones` | table/string | from `hand` | Target bone names, or a hand alias such as `"right"`. |
| `source_hand` | string | | Hand to read in the gesture model. Alias: `source_arm`. |
| `source_bones` | table/string | `bones` | Source bone names or a hand alias, paired by index with `bones`. |
| `group_name` | string | from `hand` | Default track. `track` and `track_id` are aliases and take precedence, in the order `track`, `track_id`, `group_name`. |
| `addon_name` | string | see text | Group label in the menu's animation and toggle lists. Aliases: `addon`, `source_addon`. Defaults to the file name for registrations made while GCAL imports a `vmanip/anims` file, `"Legacy VManip"` for other `VManip:RegisterAnim` calls, `"Legacy VMLegs"` for other `VMLegs:RegisterAnim` calls, otherwise `"GCAL"`. |

**Sound**

| Field | Type | Default | Description |
| :---- | :--- | :------ | :---------- |
| `sounds` | table | | `{ [path] = seconds }` after track start, replayed each loop. Played on the local player (`CHAN_AUTO`) at `gcal_sound_pitch`. A custom sound set in the menu replaces every path. If `sounds` is empty, the custom sound plays at start and again on every loop. `gcal_mute_sounds` mutes them. Sounds that come due while muted are skipped, not played on unmute. |
| `sound_volume` | number | 1 | Volume, 0 to 1. A value above 1 warns, becomes `sound_level` if that isn't set, and the volume is 1. |
| `sound_level` | number | 75 | Sound level (attenuation). |
| `sound_flags` | number | 0 | `SND_*` flags. |

```lua
GCAL:RegisterSecondHandAnim("myaddon_radio_click", {
    model = "myaddon/c_radio.mdl",
    sequence = "click",
    sounds = {
        ["myaddon/radio_on.wav"] = 0.1,   -- 0.1 s after start
        ["myaddon/radio_beep.wav"] = 0.45
    },
    sound_volume = 0.6,
    sound_level = 60
})
```

Sound times are real seconds after start (`CurTime()`), not cycle positions, so they don't follow `speed` or `gcal_playback_speed`.

**Camera** (see [8](#8-camera-bone-cambone))

| Field | Type | Default | Description |
| :---- | :--- | :------ | :---------- |
| `cambone` | bool | nil | `false` opts this animation out and skips its camera model. `nil` and `true` both follow `gcal_cambone`. The convar turns cambone off for every animation. |
| `cam_ang` | Angle | `Angle(-79.75, 0, -90)` | Rest angle of the camera attachment. |
| `cam_angint` | table | `{ 1, 1, 1 }` | Per-axis intensity `{ pitch, yaw, roll }`. |

**Gun**

| Field | Type | Default | Description |
| :---- | :--- | :------ | :---------- |
| `gun_mode` | string/bool | off | `"follow"` (also `true`, `"hand"`, `"1"`) carries weapon bones parented to the animated arm bones with them, so the gun stays in the grip. If nothing is carried and the animation drives `ValveBiped.Bip01_R_Hand`, every non-arm viewmodel bone moves rigidly with the right hand instead. `"animated"` (also `"anim"`, `"animation"`, `"2"`) copies the gun bone or bones from the gesture model and carries the rest of the gun with them. Any other value is off. Firstperson only. Ignored for legacy animations, on the `legacy_left_arm` track and while the weapon [reports a reload](#reload-handling). |
| `gun_bones` | string/table | auto | For `"animated"`: a bone name, a list, or a map `{ ["gesture model bone"] = "viewmodel bone" }`. When omitted GCAL uses the first of `ValveBiped.weapon_bone`, `weapon_bone`, `Weapon`, `weapon`, `tag_weapon`, `j_gun`, `v_weapon` found in both models. With no match it behaves like `"follow"`. |

```lua
-- Both hands lift the gun and tilt it: the gun bone comes from the animation model.
GCAL:RegisterBothHandsAnim("myaddon_inspect", {
    model = "myaddon/c_inspect.mdl",
    sequence = "inspect",
    gun_mode = "animated",
    gun_bones = { ["gun_root"] = "ValveBiped.weapon_bone" }
})

-- Right hand checks the chamber; the gun simply follows the hand.
GCAL:RegisterRightHandAnim("myaddon_chamber_check", {
    model = "myaddon/c_chamber.mdl",
    gun_mode = "follow"
})
```

The debug HUD shows the result with the number of bones moved, for example `gun animated, 12 bones`, `gun animated (no gun bone matched, following hand), 9 bones` or `gun follow [rigid], 40 bones`.

**Behaviour**

| Field | Type | Default | Description |
| :---- | :--- | :------ | :---------- |
| `can_interrupt` | bool | true | `false` makes `GCAL:Play` on the busy track queue instead of replacing. |
| `on_start`, `on_finish`, `on_interrupt` | function | | Callbacks, see [Callbacks](#callbacks). |
| `block_code` | bool | false | Marks the animation as a code blocker while it plays, see [block_code](#blocking-your-own-code-block_code). |
| `block_code_scope` | string | | Scope for `block_code`. Without one it blocks every scope. |
| `thirdperson` | bool | true | `false` disables TPIK and multiplayer sync for this animation. |
| `local_only` | bool | false | Never sent to other players. |
| `locktoply` | bool | false | Places the gesture model at the eye position and angles instead of the viewmodel's. On `legacy_left_arm` the gesture model is always at the eye. There `locktoply` instead pushes the pitch and roll 25% further past the eye angles, away from the viewmodel angles, like VManip. |
| `assurepos` | bool | false | On `legacy_left_arm`, places the gesture model at the eye with the viewmodel's angles and parents it to the viewmodel. GCAL places it again on weapon switch. On other tracks it acts like `locktoply`. |
| `legacy` | bool | false | VManip mode, set by the shim. |

`legacy = true` enables VManip flip handling, eye-placed gesture models, VManip's start checks ([11](#11-migrating-from-vmanip-and-vmlegs)) and `VManipPreActCheck`. It also enables tolerant sequence resolution, which tries the lowercase name, normalized and partial name matches, a `c_vmanip<name>` model filename and the model's only sequence. For models reporting zero sequences, it uses a surrogate, which is another registered animation with a matching name, or a pose-only fallback. It disables TPIK and `gun_mode`.

### Model authoring guidelines

GCAL expects a model under `models/` with a sequence it can resolve: a regular c_arms-style model, a VManip-style animation model, or your own animation model containing the bones GCAL should read.

- Use ValveBiped arm bone names where possible (`ValveBiped.Bip01_L_UpperArm`, `ValveBiped.Bip01_L_Forearm`, `ValveBiped.Bip01_L_Hand`, fingers).
- Make sure the model contains the bones implied by `source_bones` / `source_hand`, and the viewmodel or hands contain `bones`.
- Put props inside the animation model. GCAL draws the gesture model in firstperson, and it makes the thirdperson prop clone from the same registered model, never from GCAL's own models.
- Give the model an attachment if you want cambone. GCAL uses the first one.
- Author for VManip timing: one cycle per second at `speed = 1`.
- Use `sequence` when the animation name doesn't match the model's sequence.
- If the firstperson sequence is a poor thirdperson pose, add `GCAL:RegisterTPIKOptions(name, { sequence = "..." })` instead of changing the firstperson registration.
- Keep one motion per animation name. Several registrations can share a model with different `sequence` values:

```lua
local MODEL = "myaddon/c_shared_tools.mdl"

GCAL:RegisterSecondHandAnim("myaddon_tool_raise", { model = MODEL, sequence = "tool_raise", addon_name = "My Addon" })
GCAL:RegisterSecondHandAnim("myaddon_tool_press", { model = MODEL, sequence = "tool_press", addon_name = "My Addon" })
```

---

## 4. Playback and tracks

### Standard and custom tracks

| Track | Used by |
| :---- | :------ |
| `left_arm` | Native left / second-hand animations. |
| `right_arm` | Native right-hand animations. |
| `both_arms` | Native both-hands animations. |
| `legacy_left_arm` | Legacy animations. Anything played here uses the VManip renderer: left-arm bones with flip handling, the `Legacy` blend curve only (no `easing_in` / `easing_out`, no `blend_weight`), and no `gun_mode`. A native animation played here is retargeted and culled for a flipped weapon but not mirrored, so it can render inside out. |
| `legs` | VMLegs animations. Drawn separately, with no arm bones, TPIK, cambone or sync. |
| any other string | Custom tracks. |

```lua
GCAL:Play("myaddon_watch_check", "left_arm")
GCAL:PlayHand("myaddon_hand_signal", "right") -- right_arm, both play at once
```

`GCAL:PlayHand(name, hand, trackID)` plays on `trackID` or the hand's standard track, ignoring the animation's registered track. `GCAL:PlaySecondHand(name, trackID)` is `PlayHand(name, "left", trackID)`. Both are shared. On the server they broadcast.

- Use `left_arm`, `right_arm` or `both_arms` for normal hand animations.
- Use a custom track when an animation is logically independent of the normal hand slot, and share it between mutually exclusive animations of one subsystem.
- Tracks are runtime slots, not event IDs. Don't create a new track every time you play something.
- Two tracks writing the same bones (for example `left_arm` and `legacy_left_arm`) overlap. Avoid it.
- While the local player is dead, every frame update stops every track and clears every queue, including `VManip.QueuedAnim`. Legacy animations refuse to start while dead, but `GCAL:Play` doesn't check for native animations. It starts the track, returns `true` and fires `on_start`, `GCALTrackStarted` and the multiplayer start. The next update stops it again.

```lua
GCAL:RegisterSecondHandAnim("myaddon_scanner_insert", {
    model = "myaddon/c_scanner.mdl",
    sequence = "scanner_insert",
    track = "myaddon_scanner",
    on_interrupt = function(trackID, oldAnim, newAnim)
        print(oldAnim .. " was interrupted by " .. newAnim)
    end
})

GCAL:RegisterSecondHandAnim("myaddon_scanner_remove", {
    model = "myaddon/c_scanner.mdl",
    sequence = "scanner_remove",
    track = "myaddon_scanner"
})

GCAL:Play("myaddon_scanner_insert") -- plays on myaddon_scanner
```

If `myaddon_scanner_remove` starts while `myaddon_scanner_insert` is still playing, GCAL replaces the old one and runs its `on_interrupt`. Other tracks keep playing.

### Control functions

| Function | Realm | Returns | Description |
| :------- | :---- | :------ | :---------- |
| `GCAL:StopTrack(trackID, keepQueue)` | client | | Removes the track and fires the stop hooks. Drops its queued animation unless `keepQueue` is true. On `legacy_left_arm` this includes `VManip.QueuedAnim`. |
| `GCAL:StopAllTracks()` | client | | Stops every track and clears every queue, including `VManip.QueuedAnim`. |
| `GCAL:QueueAnim(name, trackID)` | client | bool | `false` if `name` isn't registered. See [Interrupting and queueing](#interrupting-and-queueing). |
| `GCAL:QuitHolding(trackID, animToStop)` | client | bool | See [Holding](#holding). |
| `GCAL:PlaySegment(trackID, sequence, lastSegment, sounds)` | client | bool | See [Segments](#segments). |
| `GCAL:SetCycle(trackID, cycle)` | shared | bool | Jumps to `cycle` and continues from there. Returns `false` when the track isn't active. Not clamped, so 1 or more ends a non-looping, non-segmented track on the next update. |

`QueueAnim`, `QuitHolding` and `PlaySegment` don't exist on the server. Calling them there errors.

The server versions of `StopTrack` / `StopAllTracks` take recipients instead ([10](#10-multiplayer-and-networking)). In shared code, `GCAL:StopTrack(id, ply)` therefore means "keep the queue" on the client and "send to `ply`" on the server. Guard it with `if SERVER`.

### Interrupting and queueing

`GCAL:QueueAnim(name, trackID)` stores one animation per track and plays it as soon as the track is free, at the start of the next frame update. `trackID` defaults to the animation's registered track. A second `QueueAnim` on the same track overwrites the first. When the playing animation has `can_interrupt = false`, `GCAL:Play` on its track queues the new animation and returns `true`, once the legacy checks and `VManipPrePlayAnim` have passed. A queued animation leaves the queue just before GCAL plays it, so if that `GCAL:Play` fails, for example with `"blocked"` or `"no_sequence"`, the animation is gone. Stopping a track with `GCAL:StopTrack`, `GCAL:StopAllTracks` or `gcal_stop` also drops its queued animation. A natural finish or a replacement keeps it. The legacy queue slot follows its own rules ([What the shim does](#what-the-shim-does)).

```lua
local MODEL = "myaddon/c_tablet.mdl"

GCAL:RegisterSecondHandAnim("myaddon_tablet_open", {
    model = MODEL,
    sequence = "open",
    can_interrupt = false, -- Play on this track queues while it runs
    on_finish = function(trackID, animName, track)
        if GCAL.QueuedAnims[trackID] then return end -- a close was requested meanwhile, let it play
        GCAL:Play("myaddon_tablet_idle", trackID)
    end
})

GCAL:RegisterSecondHandAnim("myaddon_tablet_idle", { model = MODEL, sequence = "idle", loop = true })
GCAL:RegisterSecondHandAnim("myaddon_tablet_close", { model = MODEL, sequence = "close" })

GCAL:Play("myaddon_tablet_open")
GCAL:Play("myaddon_tablet_close") -- queued, plays when tablet_open finishes
```

### Holding

```lua
GCAL:RegisterSecondHandAnim("myaddon_radio_hold", {
    model = "myaddon/c_radio.mdl",
    holdtime = 0.35
})

GCAL:Play("myaddon_radio_hold")
-- later:
GCAL:QuitHolding("left_arm")                       -- releases unless the animation has preventquit
GCAL:QuitHolding("left_arm", "myaddon_radio_hold") -- releases only that animation, even with preventquit
```

`QuitHolding` runs `GCALPreHoldQuit` first. Return `false` from that hook to block the release. `QuitHolding` returns `true` when the release is accepted or the track was already released, and fires `GCALHoldQuit` once. It returns `false` when the track isn't active, a hook blocked it, `preventquit` applies, or `animToStop` names another animation. A release also ends a [`loop`](#field-reference). On a segmented track it marks the current segment as the last without re-arming the blend-out, so a blend-out that is already due starts at once. GCAL syncs releases to other players ([Thirdperson sync](#thirdperson-sync)).

This hold-while-key-is-down pattern goes in a clientside file, and players bind it with `bind b +myaddon_radio`:

```lua
concommand.Add("+myaddon_radio", function()
    GCAL:Play("myaddon_radio_hold")
end)

concommand.Add("-myaddon_radio", function()
    GCAL:QuitHolding("left_arm", "myaddon_radio_hold")
end)
```

### Segments

A `segmented` animation stays blended in across several sequences of its model. When a segment's cycle reaches 1, GCAL fires `GCALSegmentFinish`. It also fires for the registered sequence, with `segment = nil`, and for the last segment, with `lastSegment = true`. Answer with `GCAL:PlaySegment(trackID, sequence, lastSegment, sounds)`. After the last segment ends and the blend-out completes, the track stops. Until you answer, the track stays active and blended in, with its cycle running past 1, for as long as it takes. Only the copies on other players' screens expire after 30 seconds ([limits](#thirdperson-sync)).

```lua
GCAL:RegisterSecondHandAnim("myaddon_tool", {
    model = "myaddon/c_tool.mdl",
    sequence = "tool_start",
    segmented = true
})

hook.Add("GCALSegmentFinish", "MyAddon_Tool", function(trackID, animName, segment, lastSegment, segmentCount)
    if animName ~= "myaddon_tool" or lastSegment then return end

    if segmentCount == 0 then -- the first sequence ("tool_start") just finished
        GCAL:PlaySegment(trackID, "tool_loop", false, { ["myaddon/tool_whirr.wav"] = 0 })
    else
        GCAL:PlaySegment(trackID, "tool_end", true)
    end
end)
```

`PlaySegment` returns `false` unless the track is segmented, its current segment has finished, the last segment hasn't been played yet, and the sequence exists on the gesture model. `sounds` is `{ [path] = seconds }`, timed from the segment start in real seconds like the animation's [`sounds`](#field-reference). The same mute and menu-override rules apply. GCAL plays them with timers and skips them if the track changed or the player died. `GCALPrePlaySegment` can block it. Each successful call increments `segmentCount`. [`QuitHolding`](#holding) also ends a segmented track. GCAL syncs segment changes to other players ([Thirdperson sync](#thirdperson-sync)).

### Callbacks

| Field | Signature | When |
| :---- | :-------- | :--- |
| `on_start` | `fn(trackID, animName, track)` | After the track is active, after `GCALCodeBlockStarted`, before `GCALTrackStarted`. |
| `on_finish` | `fn(trackID, animName, track)` | After a natural finish, not after `StopTrack` or replacement. The track has already stopped, its models are removed and `GCALTrackStopped` has fired. Calling `GCAL:Play` from here chains animations. |
| `on_interrupt` | `fn(trackID, oldAnimName, newAnimName)` | When another `GCAL:Play` replaces it on the same track, before the old track is stopped. Runs at most once per track. |

GCAL prints errors inside callbacks with a stack trace, and playback continues.

Something can start a new animation on the same track while the old one is being replaced, for example an `on_interrupt` that calls `GCAL:Play` on its own track, or a `GCALTrackStopped` listener that restarts an idle. That new animation keeps the track, and the outer `GCAL:Play` cleans up and returns `false, "replaced"`.

### Blocking your own code (block_code)

`block_code` doesn't pause Lua. It exposes a check that cooperating code runs so it can stop itself while the animation plays:

```lua
GCAL:RegisterSecondHandAnim("myaddon_insert_battery", {
    model = "myaddon/c_battery.mdl",
    sequence = "insert",
    block_code = true,
    block_code_scope = "myaddon_battery"
})

hook.Add("Think", "MyAddon_BatteryThink", function()
    if GCAL:IsCodeBlocked("myaddon_battery") then return end

    -- Regular battery logic, resumes after the insert animation.
end)
```

- `GCAL:IsCodeBlocked(scope)` returns `true, track` when an active `block_code` track matches, otherwise `false, nil`. A track matches when its scope equals `scope` or when it has no scope, because a track without a scope blocks every scope. A nil `scope` matches any blocker.
- `GCAL:GetCodeBlockers(scope)` returns `{ [trackID] = track }` for every matching track.
- `GCALCodeBlockStarted` / `GCALCodeBlockStopped` fire when a blocker starts and stops.

### Recipes

Conditions and delays belong in your own code:

```lua
local ply = LocalPlayer()
if IsValid(ply) and ply:GetVelocity():Length() < 5 then -- only while standing still
    timer.Simple(0.2, function() GCAL:Play("myaddon_binoculars") end)
end
```

React to playback progress by polling the cycle:

```lua
hook.Add("Think", "MyAddon_ReloadClick", function()
    local track = GCAL:GetTrack("left_arm")
    if not track or track.name ~= "myaddon_reload" then return end

    if track.cycle >= 0.5 and not track.myClickPlayed then
        track.myClickPlayed = true
        LocalPlayer():EmitSound("weapons/reload_click.wav")
    end
end)
```

Run something when any track of yours ends, however it ended:

```lua
hook.Add("GCALTrackStopped", "MyAddon_TabletClosed", function(trackID, animName, track)
    if animName == "myaddon_tablet_idle" then
        MyAddon.TabletOpen = false
    end
end)
```

---

## 5. Runtime query API

Every getter is safe to call when the track isn't active, so you can poll from `Think` without guards. Tracks only exist on the client. On the server the shared getters return the "inactive" value.

| Function | Realm | Returns |
| :------- | :---- | :------ |
| `GCAL:GetAnim(name)` | shared | Registered (normalized) data, or nil. |
| `GCAL:GetAnimationNames()` | shared | List of registered animation names (unsorted). |
| `GCAL:GetTPIKOptions(name)` | shared | Registered TPIK options, or nil. |
| `GCAL:GetTrack(trackID)` | shared | Runtime [track table](#the-track-table), or nil. Read it, but don't restructure it. |
| `GCAL:GetActiveTrackIDs()` | shared | List of active track IDs. |
| `GCAL:IsTrackActive(trackID)` | shared | `true` while the track exists with a valid model. |
| `GCAL:GetCurrentAnim(trackID)` | shared | Animation name, or nil. |
| `GCAL:GetCycle(trackID)` | shared | Cycle, or 0 when inactive. Usually 0 to 1, but not clamped, so it runs past 1 while a segmented track waits for its next segment and during a final blend-out. |
| `GCAL:SetCycle(trackID, cycle)` | shared | See [Control functions](#control-functions). |
| `GCAL:GetLerp(trackID)` | shared | The [blend](#terms). Returns 0 (full animation) when inactive, so pair it with `IsTrackActive`. |
| `GCAL:IsLooping(trackID)` | shared | `true` while the track loops. `false` from the first update after a `QuitHolding`. |
| `GCAL:GetTrackDuration(trackID)` | shared | The sequence's authored duration in seconds, or nil. It isn't the playback length (see `speed`). For a legacy pose-only track, it's the fallback [`duration`](#field-reference). On a segmented track it stays the registered sequence's duration, because `PlaySegment` doesn't update it. |
| `GCAL:IsSegmented(trackID)` | shared | `true` / `false`. |
| `GCAL:GetCurrentSegment(trackID)` | shared | Sequence of the current segment, or nil before the first `PlaySegment`. |
| `GCAL:GetSegmentCount(trackID)` | shared | Segments played through `PlaySegment` (0 when inactive). |
| `GCAL:IsPreventQuit(trackID)` | shared | `true` / `false`. |
| `GCAL:GetGunMode(trackID)` | client | `"follow"`, `"animated"` or nil. |
| `GCAL:IsCodeBlocked(scope)` | shared | `true, track` or `false, nil`. |
| `GCAL:GetCodeBlockers(scope)` | shared | `{ [trackID] = track }`. |
| `GCAL:GetGestureModel(trackID)` | shared | The gesture model, or nil. |
| `GCAL:GetCamModel(trackID)` | shared | The camera model, or nil. |
| `GCAL:GetTPIKModel(trackID)` | shared | The TPIK model, or nil. GCAL creates it when a TPIK track starts and its TPIK options set a `sequence`, whether or not the view is in thirdperson right now. This includes a `sequence` that isn't found and falls back to the firstperson sequence. |
| `GCAL:GetAllGestureModels()` | shared | `{ [trackID] = model }` for every active track except `legs`. |
| `GCAL:IsThirdPersonEnabled()` | client | Whether `gcal_thirdperson` is on and GCAL hasn't turned TPIK off internally. |
| `GCAL:IsLegacyBlendActive()` | shared | Whether `legacy_left_arm` is active and its blend is below 1. This is what the original VManip's `IsActive()` meant. GCAL's shim `VManip:IsActive()` doesn't check the blend. |
| `GCAL:IsAnimEnabled(name)` / `GCAL:IsAnimSuppressed(name)` | client | Whether the player enabled / disabled the animation in the menu. |
| `GCAL:IsAnimTPIKEnabled(name)` | client | Whether the player left TPIK on for the animation. |
| `GCAL:GetAnimSoundOverride(name)` | client | Custom sound path set in the menu, or nil. |
| `GCAL:GetWeaponBaseStrategy(ply, weapon)` | client | Matching strategy table, or nil. |
| `GCAL:GetThirdPersonRenderMethod(ply, weapon, strategy)` | client | `"arc9_tpik"`, `"mwb_tpik"`, `"normal"`, or whatever a strategy's `thirdPersonMethod` returned. |
| `GCAL:IsDynaBaseAvailable()` | shared | Whether DynaBase is installed. |

### The track table

`GCAL:GetTrack(trackID)` returns the live table. Fields worth reading:

| Field | Description |
| :---- | :---------- |
| `name`, `data` | Animation name and its registered data. |
| `cycle`, `lerpVal` | Current cycle and [blend](#terms). |
| `duration`, `speed` | Authored sequence duration and the animation's `speed`. |
| `seqID`, `sequenceName` | Resolved firstperson sequence. |
| `startTime` | `CurTime()` at start, reset on every loop. |
| `realStartTime` | `CurTime()` when the track was created, not reset on loop. |
| `model`, `camModel`, `tpikModel`, `thirdpersonModel` | Gesture, camera, TPIK and prop-clone models (each may be nil). |
| `attachment` | `{ Pos, Ang }` of the camera attachment (cambone only). |
| `camboneEnabled`, `camAng`, `camAngInt` | The animation's `cambone` (true unless set to false), `cam_ang` and `cam_angint`, with defaults filled in. |
| `loop`, `holdTime`, `gestureOnHold`, `holdQuit` | Loop flag, absolute hold time, "frozen right now", "released". |
| `segmented`, `curSegment`, `segmentCount`, `lastSegment`, `segmentFinished` | Segment state. |
| `thirdperson` | Whether TPIK runs for this track. |
| `blockCode`, `blockCodeScope`, `preventQuit`, `canInterrupt`, `gunMode` | Normalized behaviour flags. |
| `debugBoneCount`, `debugTargetEntity` | Bones written last frame and the entity they went to. |

You can add your own prefixed fields, like `track.myClickPlayed` above. They disappear with the track.

### Animation adjustments

Players can offset each animation from the menu by right-clicking it and choosing "Edit offsets/TPIK...". GCAL stores the values in cookies named `gcal_anim_adjust_<name>.<field>`, with `<name>` sanitized as in [Recommended naming](#recommended-naming), and adds them to the global convars. Values under the older `gcal_anim_adjust_<name>_<field>` key move to the new key the first time they are read. All of these are client-only.

| Function | Realm | Description |
| :------- | :---- | :---------- |
| `GCAL:GetAnimationAdjustmentValue(name, field)` | client | Stored per-animation value, or 0 when unset or for an unknown field. |
| `GCAL:SetAnimationAdjustmentValue(name, field, value)` | client | Stores and persists a value. A value of 0 deletes the cookie. |
| `GCAL:ClearAnimationAdjustment(name)` | client | Resets every field of the animation. |
| `GCAL:GetAnimationAdjustment(name)` | client | Combined convar and per-animation table `{ pos, ang, tpik, option_add, isZero }`, cached until a convar or value changes. This is GCAL's cached table, so treat it as read-only. |
| `GCAL:ApplyAnimationAdjustment(name, pos, ang)` | client | Returns `pos, ang` with the firstperson adjustment applied. The offset runs along `ang`'s forward, right and up. |
| `GCAL:GetTPIKAdjustment(name)` | client | `{ pos, ang, target_radius_add, smoothing_add }`. |
| `GCAL:GetTPIKOptionAdd(name, option)` | client | Additive for `clone_offset_x/y/z`, `target_radius` or `smoothing`. |
| `GCAL:AnimationAdjustmentCookieKey(name, field)` | client | The cookie key used for a field. |

| Field | Convar it adds to | Menu editor |
| :---- | :---------------- | :---------- |
| `pos_x/y/z`, `ang_p/y/r` | `gcal_anim_offset_*`, `gcal_anim_angle_*` | yes |
| `tpik_pos_x/y/z`, `tpik_ang_p/y/r` | `gcal_tpik_offset_*`, `gcal_tpik_angle_*` | yes |
| `tpik_target_radius_add`, `tpik_smoothing_add` | `gcal_tpik_target_radius_add`, `gcal_tpik_smoothing_add` | yes |
| `clone_offset_x/y/z` | `gcal_clone_offset_*` | no, API only |

Unknown fields are ignored.

```lua
-- Writes the player's own setting (the same cookie the menu edits), so it overrides their choice:
GCAL:SetAnimationAdjustmentValue("myaddon_ping", "pos_x", 1.5)        -- 1.5 units forward
GCAL:SetAnimationAdjustmentValue("myaddon_ping", "clone_offset_z", -1) -- thirdperson prop 1 unit down

local adj = GCAL:GetAnimationAdjustment("myaddon_ping")
print(adj.pos, adj.option_add.clone_offset_z) -- includes the global convars

GCAL:ClearAnimationAdjustment("myaddon_ping")
```

### Advanced

| Function | Realm | Description |
| :------- | :---- | :---------- |
| `GCAL:BuildWeaponRenderContext(ply, weapon, vm, handsEnt)` | client | `{ strategy, strategy_id, ply, weapon, vm, handsEnt }`, with `vm` already replaced by the strategy's `resolveViewModel` or a `VManipVMEntity` result. `strategy_id` is `"normal"` without a strategy and `"hook"` when a `VManipVMEntity` listener supplied the entity. |
| `GCAL:ResolveArmTarget(context, targetBones)` | client | Entity to write arm bones to, from the strategy's `resolveArmTarget`, else from `FindArmTarget`. |
| `GCAL:FindArmTarget(vm, handsEnt, targetBones)` | client | `vm` if it has any target bone, else `handsEnt` if it does, else `vm`. |
| `GCAL:NormalizeGunMode(mode)` | shared | `"follow"`, `"animated"` or nil. |
| `GCAL:PrepareAnimData(data, hand, name)` | shared | The normalization `RegisterAnim` runs (deprecations, hand, bones, track, sounds, gun mode). Mutates and returns `data`. |
| `GCAL:WarnDeprecated(animName, key, message)` | shared | Prints one `[GCAL] Deprecated:` warning per animation and key, with the calling file and line. Usable for your own fields. |
| `GCAL:AddDebugEvent(text, color)` | shared (no-op on server) | Adds a line to the debug HUD's event list, which keeps the last 32. The same text and color again within 12 seconds raises that line's count instead. |
| `GCAL.GetTrackBlendFactor(track, t, curve)` | client | The eased, `blend_weight`-capped factor GCAL uses for a blend value `t`. Note the `.` call. |
| `GCAL.Menu.OpenFrame()` / `GCAL.Menu.Refresh()` | client | Open the GCAL window / rebuild it if open. |
| `GCAL.Menu.RefreshLists()` / `GCAL.Menu.RefreshActions()` | client | Rebuild only the animation and toggle lists / only the actions list, if the window is open. |

---

## 6. Hooks reference

Every hook GCAL fires runs on the client. Return nothing unless the table says a return value means something, because `hook.Run` stops at the first listener that returns a value.

### GCAL hooks

| Hook | Arguments | When |
| :--- | :-------- | :--- |
| `GCALTrackStarted` | `trackID, animName, track` | After a track starts (after `on_start`). |
| `GCALTrackStopped` | `trackID, animName, track` | After a track stops for any reason: a finish, `StopTrack`, replacement, death, or a [re-registration restart](#register). |
| `GCALAnimSuppressed` | `name, trackID` | `GCAL:Play` skipped an animation the player disabled. `trackID` is what was passed and may be nil. |
| `GCALCodeBlockStarted` / `GCALCodeBlockStopped` | `trackID, animName, track, scope` | A `block_code` track starts / stops, or re-registration turns `block_code` on / off for a running track. |
| `GCALPreHoldQuit` | `trackID, animName, animToStop` | `GCAL:QuitHolding`. Return `false` to block. Not run by `VManip:QuitHolding`. |
| `GCALHoldQuit` | `trackID, animName, animToStop` | A hold release was accepted (also from `VManip:QuitHolding`). Fires once per track. |
| `GCALSegmentFinish` | `trackID, animName, segment, lastSegment, segmentCount` | A segment reached the end of its cycle. Also fires for the registered sequence, with `segment = nil` ([Segments](#segments)). |
| `GCALPrePlaySegment` | `trackID, animName, sequence, lastSegment` | `GCAL:PlaySegment`, also when called by `VManip:PlaySegment`, where it runs after `VManipPrePlaySegment`. Return `false` to block. |
| `GCALPlaySegment` | `trackID, animName, sequence, lastSegment` | After a segment starts. When `VManip:PlaySegment` called it, it fires before `VManipPlaySegment`. |
| `GCALMWBTPIKPostSolve` | `weapon, ply` | Client only. Right after MWB TPIK solved a player, for any player ([MWB TPIK](#mwb-tpik)). |

### VManip-compatible hooks GCAL fires

| Hook | Arguments | When |
| :--- | :-------- | :--- |
| `VManipPrePlayAnim` | `name` | Every `GCAL:Play` on any track that gets past the menu, registry, model and legacy start checks ([order](#play-from-the-client)). Not run for other players' synced tracks. Return `false` to block. Strategy `prePlayAnim` callbacks run through it. |
| `VManipPostPlayAnim` | `name` | Only on `legacy_left_arm`, on the first frame the [blend](#terms) drops below 1, or at the natural finish if it never did. |
| `VManipPreActCheck` | `name, vm` | Legacy animations only, before the reload checks. Return `true` to skip them. Strategy `preActCheck` callbacks run through it. |
| `VManipPreRemove` | `name` | Before `legacy_left_arm` is removed by `VManip:Remove()`, a natural finish or death. Not on replacement or `GCAL:StopTrack`. |
| `VManipRemove` | none | After `legacy_left_arm` stops and after `GCALTrackStopped`. |
| `VManipSegmentFinish` | `name, segment, lastSegment, segmentCount` | Any track, together with `GCALSegmentFinish`. |
| `VManipPreHoldQuit` | `name, animToStop` | `VManip:QuitHolding` only. Return `false` to block. |
| `VManipHoldQuit` | `name, animToStop` | `VManip:QuitHolding` was accepted. Fires on every accepted call, even if the track was already released. |
| `VManipPrePlaySegment` | `name, sequence, lastSegment` | `VManip:PlaySegment` only, before `GCALPrePlaySegment`. Return `false` to block. |
| `VManipPlaySegment` | `name, sequence, lastSegment` | After `VManip:PlaySegment`, after `GCALPlaySegment`. |
| `VManipVMEntity` | `ply, weapon` | When GCAL builds the render context, if the matching strategy has no `resolveViewModel` or no strategy matches, and something listens. A listener is another addon's hook or `GAMEMODE.VManipVMEntity`, which GCAL checks once per second. Only the first strategy whose `detect` passes counts, even if a later one has `resolveViewModel`. Return an entity to render against instead of the viewmodel. |

```lua
-- Block every native and legacy animation while sprinting:
hook.Add("VManipPrePlayAnim", "MyAddon_NoAnimsWhileSprinting", function(name)
    local ply = LocalPlayer()
    if IsValid(ply) and ply:IsSprinting() then return false end
end)

-- Tell the player why nothing happened:
hook.Add("GCALAnimSuppressed", "MyAddon_Suppressed", function(name)
    if string.StartsWith(name, "myaddon_") then
        notification.AddLegacy("This animation is disabled in the GCAL menu.", NOTIFY_HINT, 3)
    end
end)
```

### Hooks GCAL listens to

Check these when debugging conflicts. Don't remove them unless you replace what they do.

| Hook | Identifier | Realm | Purpose |
| :--- | :--------- | :---- | :------ |
| `Think` | `GCAL_ThinkUpdateTracks` | client | Advances tracks when nothing renders. |
| `PreDrawPlayerHands` | `GCAL_RenderHands` | client | Firstperson arm pass. |
| `PostDrawViewModel` | `VManip` | client | Firstperson arm pass. The name must stay `VManip`, because MW Base calls it directly. |
| `PreDrawViewModel` | `GCAL_GunBones` | client | `gun_mode`. |
| `PreDrawViewModels` | `GCAL_RenderLegs` | client | VMLegs. |
| `NeedsDepthPass` | `GCAL_VManipCamAttachment` | client | Reads the cambone attachment each frame. |
| `CalcView` | `GCAL_VManipCam` | client | Applies cambone. |
| `PrePlayerDraw` / `PostPlayerDraw` | `GCAL_RenderThirdPerson` / `GCAL_RenderThirdPersonModels` | client | Local TPIK and prop clone. |
| `PrePlayerDraw` / `PostPlayerDraw` | `GCAL_MP_RenderThirdPerson` / `GCAL_MP_RenderThirdPersonModels` | client | Other players' TPIK and prop clones. |
| `ARC9_TPIK_PostSolve` | `GCAL_ARC9TPIKSolveFrame` | client | Records the frame ARC9 last solved a weapon ([ARC9](#arc9)). |
| `ARC9_TPIK_PostSolve` | `GCAL_RenderARC9ThirdPerson` / `GCAL_MP_RenderARC9ThirdPerson` | client | Local / other players' TPIK on top of ARC9's. |
| `GCALMWBTPIKPostSolve` | `GCAL_RenderMWBThirdPerson` / `GCAL_MP_RenderMWBThirdPerson` | client | Local / other players' TPIK on top of MWB TPIK's. |
| `StartCommand` / `TFA_PreReload` | `GCAL_VManipPreventReload` / `GCAL_VManipPreventTFAReload` | client | Block reloads while a legacy animation is visible ([Reload handling](#reload-handling)). |
| `HUDPaint` | `GCAL_DebugHUD` | client | Debug HUD ([12](#12-debugging)). |
| `GCALTrackStarted`, `GCALTrackStopped`, `GCALHoldQuit`, `GCALPlaySegment` | `GCAL_MP_Announce` | client | Sends your tracks to the server for [thirdperson sync](#thirdperson-sync). Removing these breaks sync with no warning. |
| `Think` | `GCAL_MP_UpdateRemote` | client | Advances and expires other players' tracks. |
| `EntityRemoved` | `GCAL_MP_Cleanup` | client | Drops a leaving player's tracks. |
| `GCALTrackStarted` / `GCALTrackStopped` | `GCAL_MenuTracks` | client | Refreshes the menu's track list. |
| `VManipPrePlayAnim` | `GCAL_Compat_StrategyPrePlay` | client | Runs strategy `prePlayAnim` ([9](#9-weapon-base-strategies)). |
| `VManipPreActCheck` | `GCAL_Compat_StrategyActCheck` | client | Runs strategy `preActCheck`. |
| `VManipVMEntity` | `GCAL_Compat_StrategyVMEntity` | client | Answers for other addons with strategy `resolveViewModel`. GCAL looks this identifier up by name to ignore its own answer, so don't rename it. |
| `VManipLegsVMEntity` | `GCAL_Compat_StrategyLegsVMEntity` | client | Strategy `resolveLegsViewModel`. GCAL itself never runs this hook. |
| `InitLoadAnimations` / `PreLoadAnimations` | `GCAL_DynaBase_RegisterSources` / `GCAL_DynaBase_PreLoad` | shared | [DynaBase](#dynabase) sources. |
| `InitPostEntity` | `GCAL_DynaBase_LateRegister` | shared | Registers DynaBase sources added late. |
| `InitPostEntity` | `GCAL_ImportLegacy_Late` | shared | Rescans `vmanip/anims` ([What the shim does](#what-the-shim-does)). |
| `OnLuaError` | `GCAL_UnhandledException` | shared | Error summaries ([12](#12-debugging)). |

---

## 7. Thirdperson (TPIK)

When the local player is drawn in thirdperson (`ShouldDrawLocalPlayer()` or another view entity) and `gcal_thirdperson` is on (the default), GCAL projects active arm tracks onto the player model. GCAL decides whether a track uses TPIK when the track starts, and again when its animation is re-registered. Re-registering restarts the track if the answer changed ([Register](#register)). A track uses TPIK when `gcal_thirdperson` is on, the animation doesn't set `thirdperson = false` and isn't a legacy animation, and the player hasn't turned TPIK off for it on the "TPIK" tab of the menu's TOGGLES section. Rendering also checks `gcal_thirdperson` every frame, so turning it off stops TPIK at once. Turning it on doesn't affect tracks that are already running. The local player must be alive. The `legs` track never uses TPIK.

### How it works

Each frame, for each TPIK track:

1. GCAL places the animated model at the player's eye with the eye angles, scaled by `model_scale`. The animated model is the TPIK model, or the gesture model when there is no TPIK model.
2. GCAL captures the player's own pose for `Spine4` and both arms.
3. The anchor offset is the difference between the player's and the animated model's upper arms. With IK it is the average of both sides. With the direct method it uses the first side found, left before right.
4. The animated model's hand plus the anchor offset becomes the hand target, clamped per axis to `Spine4 ± target_radius`. `offset_x/y/z`, `gcal_tpik_offset_*` and the per-animation TPIK adjustment are added after the clamp, so they can push past it. `gcal_tpik_angle_*` and the per-animation angle are added to the hand's angles. A `scale_bones` `Hand` entry scales the target's distance from the player's own hand.
5. GCAL smooths the target, the hand angles and the elbow direction relative to `Spine4`, using `smoothing`, so hands don't trail behind a moving player.
6. The track's [blend](#terms), eased and clamped to 0..1, moves the target, the hand angles and the elbow direction toward the player's own pose. `blend_per_bone` overrides the blend per bone, and `lock_bones` forces it to 1.
7. A two-bone IK solve places the upper arm, forearm and hand using the player model's own bone lengths, so the arm never stretches or detaches. The elbow bends the way the animation's elbow does, falling back to the player's elbow and then to down and outward. If the target is out of reach, the arm points at it fully extended.
8. Upper arm and forearm twist come from the animation. Fingers and other mapped children are copied relative to their parent bone. Unmapped children, such as helper bones and finger tips, follow their parent. GCAL caches the result for the frame and writes it to the player model, then positions the prop clone.

An arm is solved with IK only when its `UpperArm`, `Forearm` and `Hand` are all mapped, neither `UpperArm` nor `Forearm` is in `lock_bones`, and both arm segments of the player model are at least 0.01 units long. Other mapped bones, or every bone when `ik = false` or `gcal_tpik_ik 0`, use the direct method. The direct method copies each bone from the animated model with the anchor offset and clamp, then offsets it, adjusts its angles, scales it by `scale_bones`, smooths it and blends it per bone. The direct method uses the eased blend without the 0..1 clamp, so an overshooting easing such as `OutElastic` can push those bones past the player's pose.

TPIK works with any player model that has the ValveBiped arm bones, plus `Spine4` for the clamp and smoothing. During a reload GCAL leaves the local player's thirdperson arms alone and hides the prop clone ([Reload handling](#reload-handling)).

### Options reference

```lua
GCAL:RegisterTPIKOptions("myaddon_radio_hold", {
    sequence = "radio_hold_thirdperson",
    ik = true,
    model = true,
    model_bone = "ValveBiped.Bip01_L_Hand",
    model_max_distance = 32,
    hide_materials = { "extra_sleeve" },
    keep_materials = { "tablet_screen" },
    target_radius = 38,
    smoothing = 18,
    offset_x = 0, -- forward/back
    offset_y = 0, -- right/left
    offset_z = 0  -- up/down
})
```

`GCAL:RegisterTPIKOptions(name, options)` (shared) returns `false` without a `name` or when `options` isn't a table. Otherwise it returns `true` and replaces any options previously registered for that name. It doesn't need the animation to exist yet. GCAL stores a deep copy, so changing your table afterwards has no effect.

- Unknown keys print an error with a stack trace and are dropped. Renamed and removed keys print a one-time deprecation warning ([15](#15-deprecated-and-removed-fields)).
- Values are coerced: numbers through `tonumber` (0 on failure), bools through `tobool`, strings through `tostring`.
- Table-valued keys aren't checked. A string passed as `lock_bones`, `scale_bones` or `blend_per_bone` is accepted and then errors while the track renders, so always pass tables there.
- If both `sequence` and one of its aliases are given, the alias is dropped.
- Assigning `GCAL.TPIKOptions[name] = { ... }` directly skips all of this.

A track keeps the options it had when it started, refreshed when its animation is re-registered. A track that started with no options at all looks them up every frame, so options registered later apply at once. Bone rules and material hiding are the exception, because GCAL sets them up once per track. Re-registering after adding, removing or renaming the `sequence` option restarts the track, so the arms and the prop clone both switch to the new sequence.

| Key | Type | Default | Description |
| :-- | :--- | :------ | :---------- |
| `sequence` | string | firstperson sequence | Thirdperson-only sequence. Falls back to the firstperson one if not found. Aliases: `anim`, `animation`. The prop clone follows it too. |
| `ik` | bool | true | Solves the arms with two-bone IK. `false` uses the direct bone copy. |
| `model` | bool | true | Enables the prop clone. `false` disables it. |
| `model_bone` | string | | Only this bone of the model counts for the distance check. |
| `model_max_distance` | number | 32 | Hides the clone when its nearest hitbox center or bone is farther than this from the player's hand. That is the left hand if GCAL wrote it, otherwise the right. With neither, the check is skipped. If `model_bone` isn't found, every bone counts. 0 disables the check. |
| `hide_materials` | table/string | | Extra material-name substrings (case-insensitive) to hide on the clone. |
| `keep_materials` | table/string | | Material-name substrings to keep visible. They override auto-hiding and `hide_materials`. |
| `target_radius` | number | 38 | Half-size of the clamp box around `Spine4`. |
| `smoothing` | number | 18 | Smoothing speed, clamped to 0..60. 0 disables smoothing. |
| `offset_x` / `offset_y` / `offset_z` | number | 0 | Forward / right / up offset in eye-angle space, after the clamp. |
| `blend_per_bone` | table | | `{ [nameSubstring] = blend }`: fixed [blend](#terms) for matching bones, where 0 is full animation and 1 is the player's pose. GCAL doesn't clamp it, so values outside 0..1 overshoot. Replaces the track's blend in and out for those bones. |
| `lock_bones` | table | | Bone-name substrings kept at the player's pose. Locking a `Hand` keeps the IK target at the player's hand. Locking an `UpperArm` or `Forearm` turns IK off for that arm. |
| `scale_bones` | table | | `{ [nameSubstring] = scale }`: scales each matching bone's distance from the player's pose. An arm solved with IK only uses the `Hand` entry, which scales the target. Its fingers ignore `scale_bones` and smoothing. Other mapped bones and arms using the direct method use the entry matching their own name. |
| `model_offset` | table | | `{ [boneName] = Vector(x, y, z) }`: world-space offset per prop-clone bone. |
| `clone_offset_x` / `clone_offset_y` / `clone_offset_z` | number | 0 | Forward / right / up offset of the whole prop clone, in eye-angle space. |

Bone rules match by plain substring of the player bone name. When several `scale_bones` or `blend_per_bone` keys match one bone, which one wins is undefined, so keep keys distinct.

```lua
GCAL:RegisterTPIKOptions("myaddon_spray", {
    sequence = "spray_tp",
    lock_bones = { "Finger" },                             -- fingers keep the player's pose
    scale_bones = { ["Hand"] = 0.8, ["UpperArm"] = 1.1 },  -- hand closer to the body (UpperArm only matters with ik = false)
    blend_per_bone = { ["Forearm"] = 0.3 }                 -- forearm twist stays 70% animated
})
```

A typical tuning loop for an animation that looks wrong in thirdperson:

```lua
GCAL:RegisterTPIKOptions("myaddon_salute", {
    target_radius = 30, -- hand stays closer to the chest
    smoothing = 25,     -- a bit snappier
    offset_z = 2,       -- lift the hand 2 units
    blend_per_bone = { ["L_Hand"] = 0.2 }
})
GCAL:RegisterAnim("myaddon_salute", GCAL:GetAnim("myaddon_salute")) -- refresh a playing track
```

### Prop clone

The prop clone is a second clientside model of the registered model. It plays the TPIK sequence and renders addon props, such as spray cans and tablets, on the player. Each frame it copies the animated model's pose, shifted so its hand lands on the player's solved hand, then adds `clone_offset_*`, `gcal_clone_offset_*`, the per-animation clone adjustment and `model_offset`. With `gcal_tpik_clone_rotate 1` GCAL also rotates it with the solved hand instead of only moving it. It uses the animation's `model_scale`, `model_skin` and `model_bodygroups`.

GCAL hides materials whose names look like viewmodel arms (`c_arm`, `/arms`, `_arms`, `arm_`, `forearm`, `/hands`, `_hands`, `hand_`, `glove`, `sleeve`, `player_shared`). If nothing would be left visible, GCAL restores the auto-hidden materials. If `hide_materials` alone hides everything, GCAL doesn't draw the clone.

```lua
GCAL:RegisterTPIKOptions("myaddon_tablet", {
    clone_offset_x = 1,                                               -- whole prop 1 unit forward
    model_offset = { ["ValveBiped.Bip01_L_Hand"] = Vector(0, 0, -2) } -- and this bone 2 units down
})
```

### ARC9

On an ARC9 weapon whose `ARC9_TPIK_PostSolve` hook fired this frame or the previous one, the render method is `arc9_tpik`. GCAL waits for that hook and overlays its tracks on ARC9's pose, for the local player and for other players. ARC9 only fires it from native TPIK (`ARC9.TPIK.NativeExtensionPoints`). ARC9 skips the solve in many cases, for example with `arc9_tpik` off, `NoTPIK`, in a vehicle, while taunting, at the lowest LOD, or when `Hook_BlockTPIK` or `ARC9_TPIK_PreSolve` blocks it. Everywhere else the method is `normal`, which is GCAL's own pass in `PrePlayerDraw`. When ARC9 stops solving, GCAL takes over within two frames. A strategy chooses the method with `thirdPersonMethod` ([9](#9-weapon-base-strategies)).

### MWB TPIK

On MW Base weapons with [MWB] Third Person Inverse Kinematics installed, the render method is `mwb_tpik` whenever `MWBTPIK.ShouldRun(ply, weapon)` is true, for the local player and for other players. MWB TPIK keeps the gun in the player's hands. GCAL overlays its tracks on MWB TPIK's pose, as with `arc9_tpik`. Otherwise the method is `normal`.

MWB TPIK turns itself off while GCAL has a thirdperson track. The first time the `mwbase` strategy picks a method, GCAL wraps `MWBTPIK.IsBlocked` to hide `GCAL.IsThirdPersonEnabled` for the length of the call, which turns that check off. GCAL also wraps `MWBTPIK.Solve` to fire [`GCALMWBTPIKPostSolve`](#gcal-hooks) after every solve. GCAL redoes both wraps after a Lua refresh of MWB TPIK. GCAL's pass for that player then always runs after MWB TPIK's, whatever the method, so GCAL's arm bones always override MWB TPIK's.

### Global tuning

`gcal_tpik_offset_x/y/z`, `gcal_tpik_angle_p/y/r`, `gcal_tpik_target_radius_add`, `gcal_tpik_smoothing_add` and `gcal_clone_offset_x/y/z`, plus the per-animation adjustments ([5](#animation-adjustments)), are added on top of the registered options. `gcal_anim_offset_*` and `gcal_anim_angle_*` only affect firstperson.

Other players' animations are covered in [10](#10-multiplayer-and-networking).

---

## 8. Camera bone (cambone)

GCAL can drive the local player's firstperson view from the first attachment of the animation's model, as VManip's camera bone does. It is on by default for every animation whose model has an attachment. VMLegs animations opt out.

When a track starts with `gcal_cambone` on and the animation's `cambone` isn't `false`, GCAL creates a hidden camera model (`camModel`) at the world origin that plays the same sequence. Turning the convar on later doesn't add a camera model to a running track. Each frame, while the track's blend is below 1, GCAL reads that model's first attachment into `track.attachment`. GCAL's `CalcView` listener acts in firstperson, when the view entity is the player and some track's blend is below 1. It first runs `hook.Run("CalcView")` again, which returns the first listener's view or the gamemode's, as usual. It then passes the result through the cambone handlers for each track with an attachment. If another addon's `CalcView` listener runs before `GCAL_VManipCam` and returns a view, GCAL's listener never runs and cambone does nothing. A track keeps its last `attachment` after it blends out. It still goes through the handlers while some other track is below 1, so handlers must scale by `1 - lerpVal`. The default handler, `"vmanip"` at priority 0, adds `(attachment.Ang - cam_ang) * cam_angint * (1 - lerpVal)` to the view angles.

```lua
GCAL:RegisterAnim("myaddon_look", {
    model = "myaddon/c_look.mdl",
    cam_ang = Angle(-79.75, 0, -90), -- rest angle of the camera attachment
    cam_angint = { 1, 1, 1 }         -- pitch, yaw, roll intensity
})

GCAL:RegisterSecondHandAnim("myaddon_calm_ping", {
    model = "myaddon/c_ping.mdl",
    cambone = false -- never moves the view, no camera model is created
})
```

`cambone = true` behaves like leaving it unset. `gcal_cambone 0` disables cambone for every animation. The menu's "Cambone" toggle, under SETTINGS, switches the convar. The fields are listed in [3](#3-registering-animations).

To find the right `cam_ang` for a new model, print the attachment and use the first value printed, which is the rest pose. The attachment only updates in firstperson while the blend is below 1, so later lines repeat the last value:

```lua
hook.Add("Think", "MyAddon_PrintCamAng", function()
    local track = GCAL:GetTrack("left_arm")
    if track and track.attachment then print(track.attachment.Ang) end
end)
```

### Custom cambone handlers

`GCAL:RegisterCamBoneHandler(id, priority, fn)` (shared, only used clientside) adds a handler. All handlers run in priority order for every track with an attachment, lower priority first and ties sorted by id. Each handler receives the previous handler's output. Registering an existing id replaces it. `GCAL:RemoveCamBoneHandler(id)` removes it. Both return `true` or `false`. They return `false` for a missing id or function, or for an unknown id on removal. Replacing or removing `"vmanip"` changes cambone for every addon.

```text
fn(id, track, ply, origin, angles, fov, attachment, camAng, camAngInt, lerpVal, handler)
  -> origin, angles, fov
```

| Argument | Description |
| :------- | :---------- |
| `id` | The handler's id. |
| `track` | Runtime track (`name`, `camModel`, `attachment`, `lerpVal`, ...). |
| `ply` | The local player. |
| `origin`, `angles`, `fov` | View so far. Always return all three, modified or not. |
| `attachment` | `{ Pos, Ang }` of the camera attachment. Never nil when handlers run. |
| `camAng`, `camAngInt` | The track's `cam_ang` and `cam_angint`. |
| `lerpVal` | The track's [blend](#terms). Scale your effect by `1 - lerpVal` so it fades with the animation. |
| `handler` | The handler's table `{ id, priority, fn }`. |

To give one animation its own camera response, zero its `cam_angint` so the default handler adds nothing for it, then handle it yourself:

```lua
GCAL:RegisterAnim("myaddon_recoil", {
    model = "myaddon/c_recoil.mdl",
    cam_angint = { 0, 0, 0 } -- the default "vmanip" handler adds nothing for this animation
})

GCAL:RegisterCamBoneHandler("myaddon_recoil", 10,
    function(id, track, ply, origin, angles, fov, attachment, camAng, camAngInt, lerpVal)
        if track.name ~= "myaddon_recoil" then return origin, angles, fov end

        local delta = attachment.Ang - camAng
        local weight = 1 - lerpVal
        return origin, Angle(
            angles.p + delta.p * 0.5 * weight, -- dampened pitch
            angles.y + delta.y * 2.0 * weight, -- amplified yaw
            angles.r + delta.r * weight
        ), fov
    end)
```

`GCAL:ComputeCamBoneView(track, ply, origin, angles, fov)` (shared) runs the handler chain for one track and returns `origin, angles, fov`. GCAL's `CalcView` hook uses it.

---

## 9. Weapon-base strategies

GCAL keeps special weapon-base behaviour in clientside strategies instead of one-off checks in the renderer. GCAL checks them in order and uses the first whose `detect` returns true. It caches the result per weapon for 0.5 s of `RealTime()`. The built-in order is `tfa`, `arccw`, `arc9`, `mwbase`. New strategies are appended. Registering an existing id replaces it in place. With no match GCAL uses the regular viewmodel and hands entity, unless another addon answers [`VManipVMEntity`](#vmanip-compatible-hooks-gcal-fires). GCAL also asks `VManipVMEntity` when the matching strategy has no `resolveViewModel`.

| Function | Realm | Returns |
| :------- | :---- | :------ |
| `GCAL:RegisterWeaponBaseStrategy(id, strategy)` | client | `false` without an id or a `detect` function, otherwise `true`. Sets `strategy.id`. |
| `GCAL:GetWeaponBaseStrategy(ply, weapon)` | client | Matching strategy, or nil. |
| `GCAL:GetThirdPersonRenderMethod(ply, weapon, strategy)` | client | Method string, `"normal"` by default. |

| Strategy | Detection | Behaviour |
| :------- | :-------- | :-------- |
| `tfa` | `weapon.IsTFAWeapon` | Owner's viewmodel. |
| `arccw` | `weapon.ArcCW` | Owner's viewmodel. Blocks every GCAL animation while `GetNWBool("reloading")`. Legacy reload checks are skipped while the crosshair is drawn or the viewmodel cycle is past 0.99. |
| `arc9` | `weapon.ARC9`, `weapon.ARC9Weapon`, `Base == "arc9_base"`, or `DoTPIK` + `GetWM` functions | Owner's viewmodel. Blocks animations while `GetReloading()`. Thirdperson method `arc9_tpik` when available ([7](#7-thirdperson-tpik)). |
| `mwbase` | valid `weapon.m_ViewModel`, or a weapon based on `mg_base` | Renders against `weapon.m_ViewModel` when it exists (older MW Base). Blocks animations while `GetIsReloading()` or `HasFlag("Reloading")`. Thirdperson method `mwb_tpik` when MWB TPIK runs ([7](#mwb-tpik)). |

For every strategy, `GCAL:FindArmTarget` picks the arm target unless the strategy sets `resolveArmTarget`. It picks the viewmodel when the viewmodel has any target bone, otherwise the hands entity. Reloads get extra handling for every weapon, strategy or not ([Reload handling](#reload-handling)).

```lua
if CLIENT then
    GCAL:RegisterWeaponBaseStrategy("examplebase", {
        detect = function(ply, weapon)
            return IsValid(weapon) and weapon.ExampleBase
        end,

        resolveViewModel = function(ply, weapon, vm, handsEnt, context)
            return IsValid(weapon.ExampleViewModel) and weapon.ExampleViewModel or vm
        end,

        resolveArmTarget = function(ply, weapon, vm, handsEnt, targetBones, context)
            return GCAL:FindArmTarget(vm, handsEnt, targetBones)
        end,

        prePlayAnim = function(ply, weapon, animName, strategy)
            if weapon.GetIsReloading and weapon:GetIsReloading() then return false end
        end,

        preActCheck = function(ply, weapon, animName, vm, strategy)
            if IsValid(vm) and vm:GetCycle() > 0.99 then return true end
        end,

        thirdPersonMethod = function(ply, weapon, strategy)
            return "normal"
        end
    })
end
```

| Callback | Called | Return |
| :------- | :----- | :----- |
| `detect(ply, weapon)` | **Required.** Strategy lookup. | Truthy if the strategy handles this weapon. |
| `resolveViewModel(ply, weapon, vm, handsEnt, context)` | Each frame, building the render context. | Entity to render against. An invalid entity keeps `vm`. When present, `VManipVMEntity` listeners aren't consulted. When GCAL calls it to answer another addon's `VManipVMEntity`, `handsEnt` is nil and the strategy table is passed in place of `context`, so check `context` before reading render-context fields. |
| `resolveArmTarget(ply, weapon, vm, handsEnt, targetBones, context)` | Per track, per frame (cached per bone list for the frame). | Entity to write arm bones to. An invalid entity falls back to `FindArmTarget`. |
| `prePlayAnim(ply, weapon, animName, strategy)` | Every `GCAL:Play` that reaches [`VManipPrePlayAnim`](#vmanip-compatible-hooks-gcal-fires), through that hook, with the local player's active weapon. | `false` blocks the animation, native and legacy alike. |
| `preActCheck(ply, weapon, animName, vm, strategy)` | Legacy animations only, through `VManipPreActCheck`. | `true` skips the reload checks. |
| `thirdPersonMethod(ply, weapon, strategy)` | Thirdperson rendering. | `"arc9_tpik"`, `"mwb_tpik"` or `"normal"`. Any other value renders like `"normal"`. Only return `"arc9_tpik"` when ARC9 fires `ARC9_TPIK_PostSolve` for that weapon, and `"mwb_tpik"` when `GCALMWBTPIKPostSolve` fires for it, or nothing renders. |

Omit callbacks you don't need. The built-ins also define `resolveLegsViewModel`, but it is only reachable through a `VManipLegsVMEntity` hook that GCAL itself never runs, so legs don't use strategies. Registering a strategy resets the detection cache, so a replaced strategy applies at once.

A smaller strategy that only blocks animations during an action of your own base:

```lua
GCAL:RegisterWeaponBaseStrategy("mybase", {
    detect = function(ply, weapon) return weapon.Base == "mybase_gun" end,
    prePlayAnim = function(ply, weapon) if weapon:GetInspecting() then return false end end
})
```

### Reload handling

Separately from strategies, GCAL handles reloads for every weapon:

- While a legacy animation is visible, meaning the `legacy_left_arm` [blend](#terms) is below 1, GCAL strips `IN_RELOAD` whenever the local player isn't drawn (firstperson or another view entity) and returns `"no"` from `TFA_PreReload`.
- While the local player's weapon has a `GetStatus` function that returns 5, GCAL writes no arm or gun bones for the local player, in firstperson or thirdperson, and hides their prop clone. 5 is TFA's reload status, and any base that reports it counts. Other players' synced tracks are still posed during their reloads.
- Legacy animations refuse to start during a reload ([start checks](#what-the-shim-does)). Native animations don't run those checks, but the built-in `arccw`, `arc9` and `mwbase` strategies still block them during their reloads.

---

## 10. Multiplayer and networking

### Server API

The server doesn't play animations. It tells clients to play them.

| Function | Realm | Description |
| :------- | :---- | :---------- |
| `GCAL:Play(name, trackID, recipients)` | server | Clients run `GCAL:Play(name, trackID)`. `recipients` is a player, a table of players or a `CRecipientFilter`, and nil broadcasts. Returns `true`, or `false` without a name. |
| `GCAL:Play(ply_or_filter, name, trackID)` | server | Same, with recipients first. |
| `GCAL:StopTrack(trackID, recipients)` | server | Clients stop `trackID` (every track when nil). |
| `GCAL:StopAllTracks(recipients)` | server | Clients stop every track. |
| `GCAL:PlayHand(name, hand, trackID)` / `GCAL:PlaySecondHand(name, trackID)` | shared | On the server these broadcast. They take no recipients. |

The animation must be registered on the clients ([Play from the server](#play-from-the-server)). The legacy `VManip_SimplePlay` and `VManip_StopHold` net messages still work for old server code. `VManip_SimplePlay` takes an animation name string and runs `VManip:PlayAnim`. `VManip_StopHold` takes an animation name string or `""` and runs `VManip:QuitHolding`.

| Net message | Direction | Payload |
| :---------- | :-------- | :------ |
| `GCAL_Play` | server to client | `string name`, `string trackID` (`""` = registered track) |
| `GCAL_Stop` | server to client | `string trackID` (`""` = `StopAllTracks`, which also clears every queue) |
| `GCAL_MP_Sync` | both | Thirdperson sync, internal. |
| `VManip_SimplePlay`, `VManip_StopHold` | server to client | Legacy. |

**SWEP example.** In singleplayer, SWEP attack functions only run on the server. In multiplayer the client predicts them. Cover both:

```lua
function SWEP:SecondaryAttack()
    self:SetNextSecondaryFire(CurTime() + 1)

    if game.SinglePlayer() then
        if SERVER then GCAL:Play("myaddon_ping", nil, self:GetOwner()) end
    elseif CLIENT and IsFirstTimePredicted() then
        GCAL:Play("myaddon_ping")
    end
end
```

From a server-only event, such as a button entity or a gamemode round start:

```lua
hook.Add("PlayerUse", "MyAddon_ButtonPress", function(ply, ent)
    if ent:GetClass() ~= "myaddon_button" or (ply.MyAddonNextPress or 0) > CurTime() then return end
    ply.MyAddonNextPress = CurTime() + 1
    GCAL:Play("myaddon_press", "left_arm", ply)
end)

GCAL:StopAllTracks(player.GetAll()) -- e.g. on round restart
```

### Thirdperson sync

When a track other than `legs` starts on a client and its animation doesn't set `thirdperson = false` or `local_only`, GCAL tells the server. The server relays the start to the players in the sender's PVS. If nobody is in the PVS, or the start is rate-limited, the server drops the start. When it drops a start for a track ID that was already active for the sender, the server sends everyone else a stop for it. Segment changes also go to the sender's PVS, and the server drops them when nobody is in it. Stops and hold releases go to every other player. The server relays a hold release at most once per start. Sync doesn't depend on the sender's own `gcal_thirdperson` or menu TPIK toggle. `local_only` tracks never send anything, and nothing is sent in singleplayer.

A receiving client builds its own copy of the track and renders it on that player through the normal TPIK path when:

- its `gcal_mp_tpik` is on (default 1), whatever its own `gcal_thirdperson` is;
- the animation is registered there with a model, not `thirdperson = false` or `local_only`, enabled in its menu, with TPIK left on;
- the sender is alive, isn't dormant and is within 2000 units. The receiver skips a start for a dormant or distant player and also removes any copy already playing on that track ID. Rendering pauses while a sender is dormant or distant.

The receiver applies a segment change only when its model has that sequence and its copy is segmented and not already on its last segment. A copy plays at the receiver's own `gcal_playback_speed` and with the `speed` registered on the receiver. It also uses the receiver's TPIK options and the receiver's own [adjustments](#animation-adjustments) for that animation, so call `GCAL:RegisterTPIKOptions` from a shared file, or every client sees the animation differently. The receiver removes copies when the sender dies or leaves, or when the receiver turns `gcal_mp_tpik` off.

GCAL replicates only the thirdperson pose and the prop clone. It doesn't replicate firstperson, cambone, sounds or gun mode. Legacy animations never sync.

| Limit | Value |
| :---- | :---- |
| Remote tracks per player (receiver) | 4 (further starts are ignored) |
| Remote track lifetime | 120 s from when the receiver created it, loops included. The timer doesn't count while waiting for the next segment or during the final blend-out of a segmented or looping copy. A plain copy ends when its cycle reaches 1. |
| Waiting for the next segment | 30 s, then the remote track is dropped |
| Track ID and animation name length | 1 to 96 bytes, checked by the server only. For a segment change, the limit applies to the sequence name. |
| Starts and segment changes per sender (server) | bursts of 20, refilling 10 per second. Stops and hold releases aren't limited. |
| Track starts per sender (server) | bursts of 4, refilling 1 per second. A start needs a token from both buckets. A start rejected by the 20/10 bucket still uses a start token. |
| Tracks the server remembers per sender | 8. The server rejects further new track IDs. A slot frees on stop or after 120 s. |

---

## 11. Migrating from VManip and VMLegs

If your addon uses VManip, it keeps working without changes. When you're ready, port it file by file. The shim stays in GCAL.

### What the shim does

- `VManip:RegisterAnim(name, data)` registers a legacy animation on `legacy_left_arm`. It copies only `model`, `sequence`, `lerp_peak` (0.5), `lerp_speed_in` (1), `lerp_speed_out` (1), `lerp_curve` (1), `speed` (1), `startcycle` (0), `loop`, `holdtime`, `sounds`, `preventquit`, `block_code`, `block_code_scope`, `locktoply`, `assurepos`, `cam_ang`, `cam_angint`, `segmented` and `addon_name` / `addon`. It forces left-arm bones, `Legacy` easing, `legacy = true` and `thirdperson = false`.
- If a native (non-legacy) animation with the same name is already registered, `VManip:RegisterAnim` is ignored. A native port therefore wins over the old `vmanip/anims` file, as long as it registers first or re-registers later.
- GCAL sends `lua/vmanip/anims/*.lua` from every addon to clients with `AddCSLuaFile` and includes it on the client only, like VManip did. GCAL scans the folder again 0.1 s after `InitPostEntity`. `addon_name` defaults to the file name.
- `aaa_gcal_shim.lua` holds registrations made before GCAL loads, and they're imported once GCAL loads.
- `VManip:PlayAnim(name)` plays on `legacy_left_arm`. Like VManip, a legacy animation refuses to start while its track is busy, in a vehicle, when dead, when the view entity isn't the player, without a weapon, with the `duel` hold type, while the weapon [reports a reload](#reload-handling) (`GetStatus() == 5`) or during a viewmodel reload (`ACT_VM_RELOAD` with cycle between 0 and 0.99). `VManipPreActCheck` can skip the two reload checks.
- `VManip:QueueAnim` has its own queue slot, `VManip.QueuedAnim`, which plays when `legacy_left_arm` is free. GCAL drops the queued animation in thirdperson, when the view entity isn't the player, on death, on an explicit stop, when `VManip:QuitHolding(name)` names it, and as soon as `VManip:PlayAnim` returns anything other than `"blocked"`. That last case includes the animation playing, being disabled in the menu, or being unable to play at all. [`gcal_stop`](#commands) has an exception to the explicit stop. GCAL keeps the queued animation while start checks block it. GCAL leaves it alone when the real VManip has replaced the `VManip` global. `VManip:PlayAnim` returns the same reason as `GCAL:Play` as its second value.
- The VManip globals (`VManip.VMGesture`, `VMCam`, `Cam_Ang`, `Cam_AngInt`, `CurGesture`, `CurGestureData`, `VMatrixlerp`, `Cycle`, `Attachment`, `HoldQuit`, `Segmented`, ...) and the old `vmatrixpeakinfo`, `VManip_modelname`, `vmanipholdtime` globals are synced from that track every frame and reset when it stops. For MW Base, `VManip()` is callable and `Entity:VManip(matrix)` exists.
- Legacy flip handling picks the target arm from the weapon's `ViewModelFlipDefault`. When `ViewModelFlipDefault ~= ViewModelFlip`, GCAL mirrors the gesture model. Native tracks keep their registered hand and aren't remapped. The compat layer and the strategies include Chen's patch behaviour for flipped viewmodels, player legs and TFA/ArcCW/MW Base.
- `VMLegs:RegisterAnim(name, data)` registers `"legs_" .. name` on the `legs` track. It copies only `model`, `speed`, `forwardboost` (0), `upwardboost` (0) and `addon_name` / `addon`. It forces `sequence = name`, `thirdperson = false` and `cambone = false`.
- `VMLegs:PlayAnim(name)` plays that animation and builds the player-legs model, which is your player model bonemerged to the animation with the upper body hidden. It refuses while a legs animation is active or in thirdperson. `GCAL:Play("legs_" .. name, "legs")` is not equivalent, because it plays the animation model without player legs. Keep using `VMLegs:PlayAnim` for legs. Unlike `VManip:PlayAnim`, it returns only `true` / `false`, without a reason.
- `VManip.Anims`, `VMLegs.Anims` and `VManip.ActiveTracks` are the same tables as `GCAL.Anims` and `GCAL.ActiveTracks`, so old code that iterates them also sees native animations, other tracks and `legs_` entries.
- `VManip:PlayAnim(name)` always plays on `legacy_left_arm`, even when `name` is now a native animation. After you port only the registration, old `PlayAnim` calls still put it on the legacy track. There it gets the legacy [reload block](#reload-handling) and globals sync, but not the legacy start checks. `GCAL:IsTrackActive("left_arm")` stays false. Port the calls too.

### API mapping

`t` is the track ID: `"left_arm"` (or your own track) for native animations, `"legacy_left_arm"` for legacy animations.

| VManip / VMLegs | GCAL native |
| :-------------- | :---------- |
| `VManip:RegisterAnim(name, data)` | `GCAL:RegisterSecondHandAnim(name, data)` with an explicit `sequence` |
| `VManip:PlayAnim(name)` | `GCAL:Play(name)` |
| `VManip:IsActive()` | `GCAL:IsTrackActive(t)`. For the original VManip's blend < 1 check, use `GCAL:IsTrackActive(t) and GCAL:GetLerp(t) < 1`, or `GCAL:IsLegacyBlendActive()` for `legacy_left_arm`. |
| `VMLegs:IsActive()` | `GCAL:IsTrackActive("legs")` |
| `VMLegs:GetAnim(name)` | `GCAL:GetAnim("legs_" .. name)` |
| `VManip:IsValid()` | `GCAL:IsTrackActive(t)` |
| `VManip:Remove()`, `VManip:Reset()` (`.` or `:` both work) | `GCAL:StopTrack(t)` (also drops the queued animation) |
| `VMLegs:Remove()`, `VMLegs:Reset()` | `GCAL:StopTrack("legs")` |
| `VManip:GetVMGesture()`, `VManip.VMGesture` | `GCAL:GetGestureModel(t)` |
| `VManip.VMCam` | `GCAL:GetCamModel(t)` |
| `VManip.Cam_Ang`, `VManip.Cam_AngInt` | `cam_ang`, `cam_angint` registration fields |
| `VManip.Attachment` | `GCAL:GetTrack(t).attachment` |
| `VManip:GetCurrentAnim()`, `VManip.CurGesture` | `GCAL:GetCurrentAnim(t)` |
| `VManip:GetCycle()`, `VManip:SetCycle(c)`, `VManip.Cycle` | `GCAL:GetCycle(t)`, `GCAL:SetCycle(t, c)` |
| `VManip:GetLerp()`, `VManip.VMatrixlerp` | `GCAL:GetLerp(t)` |
| `VManip:IsSegmented()`, `GetCurrentSegment()`, `GetSegmentCount()`, `IsPreventQuit()` | Same names on `GCAL` with `(t)` |
| `VManip:QueueAnim(name)` | `GCAL:QueueAnim(name, t)` |
| `VManip:QuitHolding(anim)` | `GCAL:QuitHolding(t, anim)` |
| `VManip:PlaySegment(seq, last, sounds)` | `GCAL:PlaySegment(t, seq, last, sounds)` |
| `VManip:GetAnim(name)` | `GCAL:GetAnim(name)` |
| `VManipPostPlayAnim` | `GCALTrackStarted`, which fires at start, not when the blend begins |
| `VManipRemove` | `GCALTrackStopped` |
| `VManipSegmentFinish`, `VManipPrePlaySegment`, `VManipPlaySegment` | `GCALSegmentFinish`, `GCALPrePlaySegment`, `GCALPlaySegment` (track ID first) |
| `VManipPreHoldQuit`, `VManipHoldQuit` | `GCALPreHoldQuit`, `GCALHoldQuit` (track ID first). `VManip:QuitHolding` fires `GCALHoldQuit` but not `GCALPreHoldQuit`. |
| `VManipPreRemove` | No native equivalent. `GCALTrackStopped` fires after the track is gone. |
| `VManip_StopHold` net message from the server | No native server call. Keep the net message to release a hold from the server. |
| `VManipPrePlayAnim` | Unchanged. It fires for native animations too |
| `VManip_SimplePlay` net message from the server | Server `GCAL:Play(name, t, recipients)` |
| `VMLegs:PlayAnim(name)` | Keep it. No native call builds the player legs |
| `VMLegs:GetCurrentAnim()` | `GCAL:GetCurrentAnim("legs")` (keeps the `legs_` prefix) |

### Porting example

```lua
-- VManip
VManip:RegisterAnim("myaddon_grab", { model = "c_vmanip_grab.mdl", lerp_peak = 0.5 })
VManip:PlayAnim("myaddon_grab")
local gestureModel = VManip.VMGesture
local lerp = VManip.VMatrixlerp

-- GCAL
GCAL:RegisterSecondHandAnim("myaddon_grab", {
    model = "c_vmanip_grab.mdl",
    sequence = "grab", -- be explicit: native lookup isn't tolerant
    lerp_peak = 0.5
})
GCAL:Play("myaddon_grab")
local gestureModel = GCAL:GetGestureModel("left_arm")
local lerp = GCAL:GetLerp("left_arm")

-- Optional, now possible: thirdperson tuning
GCAL:RegisterTPIKOptions("myaddon_grab", { sequence = "grab_tp", target_radius = 35, smoothing = 20 })
```

To support both GCAL and plain VManip during the transition:

```lua
if GCAL and GCAL.RegisterAnim then
    GCAL:RegisterSecondHandAnim("myaddon_grab", { model = "c_vmanip_grab.mdl", sequence = "grab" })
elseif VManip then
    VManip:RegisterAnim("myaddon_grab", { model = "c_vmanip_grab.mdl", lerp_peak = 0.5 })
end

local function PlayGrab()
    if GCAL and GCAL.Play then return GCAL:Play("myaddon_grab") end
    if VManip then return VManip:PlayAnim("myaddon_grab") end
end
```

After porting:

- Remove any `legacy = true` and pass `sequence` explicitly.
- Use a native track instead of sharing `legacy_left_arm`.
- Native animations don't block reloads and skip VManip's start checks. If you relied on that, use a strategy `prePlayAnim`, `VManipPrePlayAnim`, `block_code` or your own checks.
- Put thirdperson tweaks in `GCAL:RegisterTPIKOptions`, not in `VManip.*` globals.

---

## 12. Debugging

### Debug HUD

`gcal_debug 1` shows the debug HUD on the left of the screen and logs GCAL's events to the console. Console lines start with `[GCAL]`. Failures print in red, warnings in orange, and step-by-step details, such as the sequence names GCAL tried, in grey.

The HUD uses the menu's colours and fonts and follows `gcal_pride`. Its cards are translucent and its text has a shadow, so the game stays visible behind it. It stacks these cards:

- The header's pills show the weapon class, the matched strategy (`base default` when none), `flipped` in legacy flip mode, `muted` when `gcal_mute_sounds` is on, and the playback speed when it isn't 1, such as `speed x1.50`.
- Each active track gets a card, sorted by track ID. The title shows the track ID, the animation and a `gcal` or `legacy` pill. Below it:
  - the model, and the resolved sequence with its index, a red `not found`, or `pose only` for a pose-only legacy model;
  - the TPIK sequence when it differs;
  - the cycle bar, with the time to the end of the clip, `held`, `looping` or `waiting for segment`, and the playback speed when it isn't 1. A tick in the accent colour marks where the blend-out starts, and an orange tick marks where the hold starts;
  - the blend bar, which fills as the animation blends in, with the [blend](#terms) value (`lerpVal`), the phase (`in`, `out`, `hold`, `loop` or `segment`), the time left until the blend-out, and `blend_weight` when it isn't 1;
  - bones moved, sounds played, segment, hold and gun mode;
  - pills for the track's state. `tp <solver> · <mode>` means GCAL solved the track in thirdperson this frame. The solver is `gcal` for GCAL's own pass, or `arc9_tpik` or `mwb_tpik` ([7](#7-thirdperson-tpik)), and the mode is `ik`, `ik+direct` or `direct`. `tp idle` means the track uses TPIK but wasn't drawn in thirdperson this frame, and `tp, no prop clone` means its prop clone couldn't be created. The other pills are `cambone` (or `cambone, no attachment`), `no interrupt`, `prevent quit`, `blocks <scope>` and `queued <name>`.
- The events card shows up to 8 events from the past 12 seconds, failures in red and warnings and deprecations in orange. An event that repeats within 12 seconds moves to the top and shows a count, such as `×3`. Add your own with `GCAL:AddDebugEvent(text, color)`.

When the cards don't fit the screen height, every track card shrinks to one line with its blend bar. The header counts tracks that still don't fit as `+N more tracks`.

GCAL also listens for unhandled Lua errors from its own files and from known conflicting addons. It prints a short `[GCAL]` summary with the first Lua frames. On the client, it also shows one notification at most every 5 seconds. Full details stay in the console.

### Commands

All commands are clientside. On the server, `gcal_menu_open` only prints a hint.

| Command | Description |
| :------ | :---------- |
| `gcal_list_anims` | Lists registered animations with their default track. Legacy animations print in orange. |
| `gcal_play <animation> [track]` | Plays a registered animation and reports whether it started or was queued, or why it failed. Refuses animations disabled in the menu. Autocompletes names. |
| `gcal_stop [track]` | Stops one track and drops its queued animation, or stops every track and clears `GCAL.QueuedAnims`. Without a track, `VManip.QueuedAnim` is only cleared if `legacy_left_arm` was playing. Autocompletes active tracks. |
| `gcal_debug_sequences <animation>` | Lists the model's sequences, checks the one the animation uses (`sequence` or its name), warns about zero-sequence models and suggests case fixes. Autocompletes names. |
| `gcal_debug_sequences <model.mdl> [sequence]` | Same for any model, without registering an animation. |
| `gcal_debug_track [track]` | Prints a track in sections. Track has the state, blend, code blocking, arm target and gun mode. Thirdperson has the solver, mode, root bone and prop clone. Weapon has the strategy and flip state. Bones lists the matched bone pairs and the position offset of the first three. Defaults to `legacy_left_arm`. Native animations play on `left_arm` or their own track, so pass it. Autocompletes active tracks. |
| `gcal_menu_open` | Opens the GCAL menu. It also opens from the "GCAL" icon on the C-menu desktop. |

### Troubleshooting checklist

If an animation does not play:

- Run `gcal_list_anims` and confirm the animation is registered on the client.
- Run `gcal_debug_sequences <animation>` and confirm the model exposes the sequence you expect.
- Check whether the player disabled it in the menu (`GCALAnimSuppressed`) or a weapon-base strategy blocks it, for example during a reload.
- If the track is held by a `can_interrupt = false` animation, the new one was queued.
- Legacy animations refuse to start while `legacy_left_arm` is busy, and in the other cases listed under [start checks](#what-the-shim-does).
- After porting, a native registration replaces a legacy one with the same name, and later `VManip:RegisterAnim` calls for that name are ignored. If the legacy version still plays, shown as `legacy` on the HUD, the names don't match exactly.
- Enable `gcal_debug 1` and read the recent events.

If the hand does not move:

- Confirm the model contains the source bones GCAL reads and the viewmodel or hands contain the target bones (the HUD's `bones` count).
- Try explicit `hand`, `source_hand`, `bones` or `source_bones` values instead of relying on defaults.
- Use `gcal_debug_track <track>` to inspect the weapon-base strategy, target entity and matched bones.
- A weapon that [reports a reload](#reload-handling) gets no arm bones.

If the timing is off:

- The cycle runs at `speed` cycles per second, not at the sequence's authored rate.
- `lerp_peak`, `holdtime` and sound times are in real seconds and don't follow `speed` or `gcal_playback_speed`.
- If the arm snaps back at the end, `lerp_peak` plus the blend-out is longer than the clip.

If thirdperson looks wrong:

- Verify firstperson first. TPIK reads the same animation.
- Add a TPIK `sequence` if the firstperson sequence is a poor thirdperson pose.
- Tune `target_radius`, `smoothing`, `offset_x/y/z`, `model_offset` and `clone_offset_x/y/z`, or use the menu's per-animation TPIK sliders.
- Compare `ik = false` / `gcal_tpik_ik 0` with the IK solve. The HUD's `tp` pill and `gcal_debug_track` show the mode (`ik`, `ik+direct` or `direct`).
- Set `model = false` to separate the arm copy from the prop clone.
- Use `model_bone` and `model_max_distance` when a prop vanishes or drifts away from the hand. `gcal_debug_track` shows the measured distance.
- The player model needs ValveBiped arm bones and `Spine4`.

---

## 13. Convar reference

All convars are clientside and saved (`FCVAR_ARCHIVE`, not userinfo). The Lua handle column names the `ConVar` object GCAL keeps, so you can read them without `GetConVar`.

| Convar | Default | Lua handle | Description |
| :----- | :------ | :--------- | :---------- |
| `gcal_debug` | 0 | `GCAL.Debug` | Debug HUD and console logging. |
| `gcal_thirdperson` | 1 | `GCAL.ThirdPerson` | Project GCAL tracks onto the local player in thirdperson. See [7](#7-thirdperson-tpik) for when it's checked. |
| `gcal_mp_tpik` | 1 | `GCAL.MPEnabled` | Receive and render other players' TPIK animations. |
| `gcal_cambone` | 1 | `GCAL.CamBone` | Camera bone for all animations. |
| `gcal_playback_speed` | 1 | `GCAL.PlaybackSpeed` | Global cycle speed multiplier (menu slider 0.1 to 3). |
| `gcal_mute_sounds` | 0 | `GCAL.MuteSounds` | Mutes animation sounds. |
| `gcal_sound_pitch` | 100 | `GCAL.SoundPitch` | Animation sound pitch (menu presets 75, 100, 140). |
| `gcal_anim_offset_x/y/z` | 0 | `GCAL.AnimationOffsetX/Y/Z` | Firstperson forward / right / up offset of the gesture model (menu -20 to 20). |
| `gcal_anim_angle_p/y/r` | 0 | `GCAL.AnimationAngleP/Y/R` | Firstperson angle offset of the gesture model (menu -45 to 45). |
| `gcal_tpik_ik` | 1 | `GCAL.TPIKUseIK` | Two-bone IK for thirdperson arms. 0 uses the direct bone copy for every animation. |
| `gcal_tpik_offset_x/y/z` | 0 | `GCAL.TPIKOffsetX/Y/Z` | Thirdperson offset, applied after the clamp (menu -20 to 20). |
| `gcal_tpik_angle_p/y/r` | 0 | `GCAL.TPIKAngleP/Y/R` | Added to the IK hand's angles, or to every directly copied bone's angles (menu -45 to 45). |
| `gcal_tpik_target_radius_add` | 0 | `GCAL.TPIKTargetRadiusAdd` | Added to `target_radius`. Negative tightens, positive loosens (menu -38 to 80). |
| `gcal_tpik_smoothing_add` | 0 | `GCAL.TPIKSmoothingAdd` | Added to `smoothing`. The result is clamped between 0 and 60 (menu -18 to 42). |
| `gcal_tpik_clone_rotate` | 0 | `GCAL.TPIKCloneRotate` | Rotate the thirdperson prop clone with the solved hand instead of only moving it (menu "Rotate TPIK props", beta). |
| `gcal_clone_offset_x/y/z` | 0 | `GCAL.CloneOffsetX/Y/Z` | Offset of the thirdperson prop clone. Not in the menu. |
| `gcal_menu_keep_open` | 1 | | Keeps the menu window open after releasing the context menu key. |
| `gcal_conflict_popup` | 1 | | Shows the conflicting-addon popup at startup. |
| `gcal_pride` | 0 | | Hidden pride theme for the menu, plus a chat greeting at startup. |

---

## 14. Integrations

### DynaBase

GCAL has optional support for the [wOS] DynaBase Dynamic Animation Manager. DynaBase doesn't need to be installed. GCAL queues sources and registers them only when `wOS.DynaBase` and `WOS_DYNABASE` exist.

DynaBase mounts are player-model animation sources, not GCAL's firstperson arm animations. Use them when your addon also ships player animation mount models that should appear in DynaBase's animation manager. Call these from a shared file so both realms know the source.

| Function | Realm | Returns |
| :------- | :---- | :------ |
| `GCAL:RegisterDynaBaseSource(data)` | shared | `false` without `data` or a `name`, otherwise `true`. |
| `GCAL:RegisterDynaBaseMount(name, models)` | shared | Same. It builds `data` from `models`. |
| `GCAL:IsDynaBaseAvailable()` | shared | Whether DynaBase is installed. |

| `data` key | Description |
| :--------- | :---------- |
| `name` (or `Name`) | **Required.** Source name shown in DynaBase. Re-registering a name always replaces the stored source. Once DynaBase has registered it, the new name and type aren't sent to DynaBase again, but new model paths are still used when DynaBase loads animations. |
| `type` (or `Type`) | DynaBase source type. Defaults to `WOS_DYNABASE.REANIMATION`. |
| `male`, `female`, `zombie` | Mount model per gender: a path, or a list of paths. Capitalized keys work too. GCAL includes every path in a list, but passes the list itself to DynaBase's `RegisterSource`. |
| `shared` | Used for every gender that has no entry of its own. |
| `models` (or `Models`) | `{ [WOS_DYNABASE.MALE] = path, ... }` keyed by DynaBase's gender constants. It wins over the keys above when loading. |

```lua
GCAL:RegisterDynaBaseSource({
    name = "My Addon Reanimations",
    type = WOS_DYNABASE and WOS_DYNABASE.REANIMATION,
    male = "models/player/myaddon/m_player_mount.mdl",
    female = "models/player/myaddon/f_player_mount.mdl",
    zombie = "models/player/myaddon/z_player_mount.mdl"
})
```

GCAL registers the source during DynaBase's `InitLoadAnimations` hook, and again 0.25 s after `InitPostEntity` for sources added late. It includes the right model with `IncludeModel` during `PreLoadAnimations`. For a simpler declaration, use `GCAL:RegisterDynaBaseMount` with `shared` for every gender, or with arrays when one gender needs several models:

```lua
GCAL:RegisterDynaBaseMount("My Shared Animation Mount", {
    shared = "models/player/myaddon/shared_mount.mdl"
})

GCAL:RegisterDynaBaseMount("My Layered Mount", {
    male = {
        "models/player/myaddon/m_base_mount.mdl",
        "models/player/myaddon/m_extra_mount.mdl"
    },
    female = "models/player/myaddon/f_base_mount.mdl"
})
```

Use `GCAL:IsDynaBaseAvailable()` to branch when DynaBase is installed.

### Registering conflicting Workshop addons

If your addon is incompatible with GCAL, register its Workshop ID clientside so GCAL warns players who mount both:

```lua
-- lua/autorun/client/myaddon_gcal_conflict.lua
if GCAL and GCAL.RegisterConflictingWorkshopAddon then
    GCAL:RegisterConflictingWorkshopAddon("1234567890", "My Addon")
end
```

`GCAL:RegisterConflictingWorkshopAddon(workshopID, label)` (client) takes the Steam Workshop item ID, as a string or number, and the name shown in GCAL's warning. The name defaults to `"Workshop addon <id>"`. GCAL ignores an empty ID. GCAL checks mounted Workshop addons one second after it loads, so register at load time, not from a later hook. Use a file in `lua/autorun/client/`, because the function only exists once GCAL has loaded and the shim doesn't stub it. A shared autorun file that runs before GCAL would call nil ([Load order and realm](#load-order-and-realm)). GCAL also detects the legacy `autorun/client/cl_vmanip.lua` file and uses the list to attribute Lua errors. The built-in list covers VManip (Base), Chen's VManip Patch, VManip (Base) Remix 2024, VManip (Fix_and_function), Vmanip Base with knockdown, Vmanip +, Vmanip (Lite), Chuck's Weaponry 2.0 and VManip Legs Fix. Players can turn the popup off with `gcal_conflict_popup 0`.

---

## 15. Deprecated and removed fields

Registering with any of these still works. GCAL prints one `[GCAL] Deprecated:` console warning per animation and key and adds it to the debug HUD's events. The warning names the file and line that registered the animation.

### Animation fields

**Renamed.** The old name still works for now. If both are set, the new one wins.

| Old | New |
| :-- | :-- |
| `onstart`, `OnStart` | `on_start` |
| `onfinish`, `OnFinish` | `on_finish` |
| `oninterrupt`, `OnInterrupt` | `on_interrupt` |
| `easeintime` / `easeouttime` | `ease_in_time` / `ease_out_time` |
| `soundvolume`, `soundlevel`, `soundflags` | `sound_volume`, `sound_level`, `sound_flags` |
| `blendweight` | `blend_weight` |
| `modelscale`, `modelskin`, `modelbodygroups` | `model_scale`, `model_skin`, `model_bodygroups` |
| `gunmode`, `gunbones` | `gun_mode`, `gun_bones` |
| `bonegroup` | `bone_group` (or `hand`) |
| `thirdperson_model`, `thirdperson_model_bone`, `thirdperson_model_max_distance`, `thirdperson_hide_materials`, `thirdperson_keep_materials`, `thirdperson_target_radius`, `thirdperson_smoothing` | The same key without the prefix, in `GCAL:RegisterTPIKOptions`. GCAL moves them there automatically. Options already registered for the animation win. |

`sound_volume` used to double as the sound level (default 75). It is now a volume from 0 to 1. See [`sound_volume`](#field-reference) for how GCAL handles old values above 1.

**Removed.** GCAL ignores these fields and strips them from the data. Do this instead:

| Field (and spellings) | Replacement |
| :-------------------- | :---------- |
| `on_cycle` (`oncycle`, `OnCycle`) | Poll `GCAL:GetCycle(trackID)` from a `Think` hook. |
| `delay_start` (`delaystart`) | `timer.Simple(delay, function() GCAL:Play(name) end)` |
| `play_condition` (`playcondition`, `condition`) | Check your condition before calling `GCAL:Play`, or return `false` from `VManipPrePlayAnim`. |
| `screen_shake` (`screenshake`) | Call `util.ScreenShake` from `on_start`. |
| `blend_mode` (`blendmode`) | None. Only `"normal"` was ever implemented. |
| `disable_pred` | None. It never had an effect. |
| `viewmodel_fov` (`vm_fov`, `fov`) | Change the FOV from your own `CalcView` hook while `GCAL:IsTrackActive(trackID)`, scaled by `1 - GCAL:GetLerp(trackID)`. `GetLerp` returns 0 when the track is inactive, which would mean full effect. |
| `viewmodel_offset` (`vm_offset`) | Offset the viewmodel from your own `CalcViewModelView` hook. |

Because removed names are stripped, don't use `condition` or `fov` as custom fields of your own on animation data.

### TPIK options

| Key | Status |
| :-- | :----- |
| `thirdperson_model`, `thirdperson_model_bone`, `thirdperson_model_max_distance`, `thirdperson_hide_materials`, `thirdperson_keep_materials`, `thirdperson_target_radius`, `thirdperson_smoothing` | Renamed to the key without the `thirdperson_` prefix. |
| `ignore_bones` | Renamed to `lock_bones`. Both keep the bone at the player's pose. List entries are merged. |
| `blend_strength` | Removed. Use `blend_weight` on the animation. |
| `blend_curve` | Removed. Use `lerp_curve` or `easing_in` / `easing_out` on the animation. |
| `distance_fade`, `fade_start`, `fade_end` | Removed. Remote players already stop rendering past 2000 units. |
| `pole_source`, `pole_native` | Removed. The current IK solver takes the elbow direction from the animation and falls back to the player's pose. There is no pole option. |
| `model_skin`, `model_bodygroups`, `model_material`, `render_mode`, `render_fx`, `offset_relative_to`, `offset_space`, `angular_offset_x/y/z`, `update_rate`, `interpolate`, `force_update` | Removed. They were accepted but never implemented. Use the animation's `model_skin` / `model_bodygroups`, which the prop clone copies. |

---

## 16. API index

This table lists every public `GCAL` function by realm. Methods use `:`. `GCAL.Lerp.*`, `GCAL.GetTrackBlendFactor` and `GCAL.Menu.*` use `.`.

| Function | Realm | Section |
| :------- | :---- | :------ |
| `RegisterAnim`, `RegisterHandAnim`, `RegisterSecondHandAnim`, `RegisterRightHandAnim`, `RegisterBothHandsAnim` | shared | [3](#3-registering-animations) |
| `NormalizeHand`, `GetHandBones`, `GetHandTrack`, `PrepareAnimData`, `NormalizeGunMode` | shared | [3](#3-registering-animations), [5](#advanced) |
| `RegisterTPIKOptions`, `GetTPIKOptions` | shared | [7](#7-thirdperson-tpik) |
| `Play(name, trackID)`, `StopTrack(trackID, keepQueue)`, `StopAllTracks()` | client | [4](#4-playback-and-tracks) |
| `Play(name, trackID, recipients)`, `StopTrack(trackID, recipients)`, `StopAllTracks(recipients)` | server | [10](#10-multiplayer-and-networking) |
| `PlayHand`, `PlaySecondHand` | shared | [4](#4-playback-and-tracks) |
| `QueueAnim`, `QuitHolding`, `PlaySegment` | client | [4](#4-playback-and-tracks) |
| `GetAnim`, `GetAnimationNames`, `GetTrack`, `GetActiveTrackIDs`, `IsTrackActive`, `GetCurrentAnim`, `GetCycle`, `SetCycle`, `GetLerp`, `IsLooping`, `GetTrackDuration`, `IsSegmented`, `GetCurrentSegment`, `GetSegmentCount`, `IsPreventQuit`, `IsCodeBlocked`, `GetCodeBlockers`, `GetGestureModel`, `GetCamModel`, `GetTPIKModel`, `GetAllGestureModels`, `IsLegacyBlendActive` | shared | [5](#5-runtime-query-api) |
| `GetGunMode`, `IsThirdPersonEnabled`, `IsAnimEnabled`, `IsAnimSuppressed`, `IsAnimTPIKEnabled`, `GetAnimSoundOverride` | client | [5](#5-runtime-query-api) |
| `GetAnimationAdjustmentValue`, `SetAnimationAdjustmentValue`, `ClearAnimationAdjustment`, `GetAnimationAdjustment`, `ApplyAnimationAdjustment`, `GetTPIKAdjustment`, `GetTPIKOptionAdd`, `AnimationAdjustmentCookieKey` | client | [5](#animation-adjustments) |
| `RegisterCamBoneHandler`, `RemoveCamBoneHandler`, `ComputeCamBoneView` | shared | [8](#8-camera-bone-cambone) |
| `RegisterWeaponBaseStrategy`, `GetWeaponBaseStrategy`, `GetThirdPersonRenderMethod`, `BuildWeaponRenderContext`, `ResolveArmTarget`, `FindArmTarget` | client | [9](#9-weapon-base-strategies), [5](#advanced) |
| `WarnDeprecated`, `AddDebugEvent` | shared | [5](#advanced) |
| `GCAL.Lerp.<Name>`, `GCAL.Lerp.Get` | shared | [3](#3-registering-animations) |
| `GCAL.GetTrackBlendFactor`, `GCAL.Menu.OpenFrame`, `GCAL.Menu.Refresh`, `GCAL.Menu.RefreshLists`, `GCAL.Menu.RefreshActions` | client | [5](#advanced) |
| `RegisterDynaBaseSource`, `RegisterDynaBaseMount`, `IsDynaBaseAvailable` | shared | [14](#dynabase) |
| `RegisterConflictingWorkshopAddon` | client | [14](#registering-conflicting-workshop-addons) |

Tables you may read: `GCAL.Anims`, `GCAL.ActiveTracks`, `GCAL.QueuedAnims`, `GCAL.TPIKOptions`, `GCAL.GROUPS`, `GCAL.WeaponBaseStrategies` (client), `GCAL.CamBoneHandlers`, `GCAL.ImportedFiles` (imported `vmanip/anims` paths), `GCAL.DebugEvents`, `GCAL.MPRemoteTracks` (client, `{ [ply] = { [trackID] = track } }`). Everything else on `GCAL` (`MPInternal`, `DebugInternal`, `InstallTPIK`, `Legs`, `DynaBase`, `CurrentRegistrationSource`, `InvalidateAdjustmentCache`, `VManipPlayAnim`, `CamBoneHandlerOrder`, `AnimationAdjustments`, `InternalThirdPersonEnabled`, the other `GCAL.Menu` functions and helpers, ...) is internal and may change.

---

If you're seeking help, please use the discussions on the addon page. Happy coding! :3
