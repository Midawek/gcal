# GCAL: GMod Compliant Armature Layer

### Developer Documentation :3

GCAL (short for Garry's Mod Compliant Armature Layer) is a offhand (left hand , right hand, and two hands) animation library on top of any supported sweps. It's a drop-in replacement for VManip with full backwards compatibility. Full feature set is available on the workshop description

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

**Realm legend** used in every API table: **client** (only defined clientside), **server** (only serverside), **shared** (defined on both; track getters always return their "inactive" value on the server, because tracks only exist on clients).

---

## 1. Overview

An addon registers animation data once, then asks GCAL to play it on a named **track**. For every playing track GCAL owns a hidden clientside model, advances its cycle once per rendered frame, reads the animated bones from it and writes them onto the viewmodel, the hands entity, or (in thirdperson) the player model.

| Piece | What it is |
| :---- | :--------- |
| `GCAL.Anims[name]` | Registry of normalized data from `GCAL:RegisterAnim`. Shared with `VManip.Anims` and `VMLegs.Anims`. |
| `GCAL.ActiveTracks[trackID]` | Runtime state of each playing track ([track table](#the-track-table)). Client only. |
| `GCAL.QueuedAnims[trackID]` | One queued animation name per track. |
| `GCAL.TPIKOptions[name]` | Thirdperson-only settings from `GCAL:RegisterTPIKOptions`. |
| Source model | Hidden `ClientsideModel` of the registered `model`. GCAL reads the animated bones from it and draws it in firstperson (so props authored into it are visible). |
| Target entity | The entity GCAL writes bones to: the viewmodel if it has any target bone, otherwise the player's hands entity. Weapon-base strategies can override this. |
| Track ID | A runtime slot (any string). Different tracks play at the same time; starting an animation on a busy track replaces the old one (unless it can't be interrupted, see [4](#4-playback-and-tracks)). |

### Lifecycle

1. Your addon calls `GCAL:RegisterAnim(name, data)` during clientside initialization.
2. Your addon calls `GCAL:Play(name, trackID)` when gameplay wants the gesture.
3. GCAL creates the source model (plus a camera model and, in thirdperson, TPIK copies), resolves the sequence and stores the track in `GCAL.ActiveTracks`.
4. Once per frame a shared updater (driven from `Think` and the render hooks, guarded by `FrameNumber()`) starts queued animations and advances every track: cycle, blend, sounds, hold and segment state. The render hooks only draw the result, so drawing both firstperson and thirdperson can't speed an animation up or skip short clips.
5. In the viewmodel pass (`PreDrawPlayerHands` / `PostDrawViewModel`) GCAL places the source model, draws it, and blends its bone matrices into the target's.
6. When the animation finishes, is stopped, or is replaced, GCAL removes its models and fires the stop hooks.

### Firstperson vs thirdperson

Firstperson is a direct bone copy/blend from the source model onto the viewmodel or hands. It is the primary, most stable path.

Thirdperson reuses the same track timing; it does not run a second copy of the animation. By default GCAL's TPIK solves each arm with a two-bone IK chain that uses the player model's own bone lengths: the animated hand becomes a target (anchored at the shoulders, clamped to a box around `Spine4`, smoothed), the elbow bends the way the animation's elbow does, and twist and finger poses are copied from the animation. `ik = false` or `gcal_tpik_ik 0` switch to a direct per-bone copy. A clone of the registered model renders addon props on the player's hand. Player models and weapon bases differ, so thirdperson often needs its own tuning: keep regular data in `RegisterAnim`, and put thirdperson-only tuning in `GCAL:RegisterTPIKOptions` ([7](#7-thirdperson-tpik)).

### Native GCAL vs VManip compatibility

Native addons use `GCAL:RegisterAnim`, `GCAL:Play`, track IDs and GCAL hooks. The `VManip`/`VMLegs` shim keeps old addons working: their animations are registered with `legacy = true` and play on the `legacy_left_arm` track, with tolerant sequence lookup, VManip flip handling, VManip's start checks and the VManip globals synced every frame. Legacy animations get no TPIK, `gun_mode` or `blend_weight`, to encourage porting. New code should not depend on `VManip.*` globals such as `VManip.VMGesture` or `VManip.Cycle`. Section [11](#11-migrating-from-vmanip-and-vmlegs) covers porting.

---

## 2. Getting started

### Load order and realm

GCAL loads from `lua/autorun/gcal_init.lua` on both realms.

| Realm | Loaded files | What you can do there |
| :---- | :----------- | :-------------------- |
| client | lerp, core (+ tpik), menu, compat, mp, legs | Register, play, query, render, strategies, menu, hooks. |
| server | lerp, core, compat, mp | Tell clients to play or stop ([10](#10-multiplayer-and-networking)), relay multiplayer sync. Registration works but is only stored, nothing plays. |

`lua/autorun/aaa_gcal_shim.lua` runs before almost everything else and creates the `GCAL` table plus stub `VManip`/`VMLegs` tables, so VManip registrations made before GCAL loads are kept and imported later. Because the `GCAL` table can exist before GCAL itself has loaded, check for a function rather than the table:

```lua
-- lua/autorun/client/myaddon_gcal.lua
if not GCAL or not GCAL.RegisterAnim then return end

GCAL:RegisterSecondHandAnim("myaddon_ping", {
    model = "myaddon/c_ping.mdl",
    sequence = "ping",
    addon_name = "My Addon"
})
```

Files in `lua/autorun/client/` run after the shared `lua/autorun/` files, so GCAL is ready by then. If your file can run earlier, register from a hook you control (for example `InitPostEntity`). Register once, never every frame.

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

`GCAL:RegisterAnim(name, data)` and the hand helpers return `true` on success and `false` when `name` isn't a string or `data` isn't a table. GCAL normalizes `data` in place (keep your own copy if you reuse the table). Re-registering a name that is currently playing updates the running track, which helps when hot-reloading. If `thirdperson` or `cambone` changed, the track restarts from the beginning instead.

### Play from the client

```lua
GCAL:Play("myaddon_ping")                 -- on the animation's registered track (left_arm here)
GCAL:Play("myaddon_ping", "myaddon_slot") -- on an explicit track
GCAL:PlaySecondHand("myaddon_ping")       -- always on left_arm unless you pass a track
```

| `GCAL:Play` returns | When |
| :------------------ | :--- |
| `true` | The animation started. |
| `true` | It was queued because the track holds a `can_interrupt = false` animation. |
| `true` | The player disabled it in the GCAL menu (nothing plays, `GCALAnimSuppressed` fires). |
| `false, "not_found"` | Not registered. |
| `false, "no_model"` | No `model`, or the model failed to load. |
| `false, "no_sequence"` | The sequence can't be found on the model. |
| `false, "blocked"` | Legacy start checks, `VManipPrePlayAnim` returned `false`, or a weapon-base strategy's `prePlayAnim`. Worth retrying later. |
| `false, "replaced"` | Something else claimed the track while the old animation was being replaced (see [Callbacks](#callbacks)). |

Any other Lua error during setup is re-raised after GCAL cleans up the half-built track.

To avoid restarting a long gesture, check the track first. For actions that should replace themselves, just call `GCAL:Play` again on the same track.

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

The animation must be registered on the clients. See [10](#10-multiplayer-and-networking) for stopping tracks from the server and for a SWEP example.

### Recommended naming

Every addon and every imported VManip animation shares one registry, so use stable, namespaced names. They also keep debug output and the menu readable:

```lua
GCAL:RegisterSecondHandAnim("myaddon_tablet_open", { ... })
GCAL:RegisterSecondHandAnim("myaddon_tablet_close", { ... })
GCAL:RegisterSecondHandAnim("myaddon_tablet_press", { ... })
```

Avoid generic names like `open`, `use`, or `idle` unless the animation is internal and cannot conflict. Menu preferences are stored in cookies keyed by the name with every character outside `[A-Za-z0-9_]` replaced by `_`, so `my.anim` and `my_anim` share their settings.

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

Matching is case-insensitive. The `GCAL.GROUPS` lists hold the ValveBiped upper arm, forearm, hand, wrist, ulna and finger bones for each side (`BOTH_ARMS` is left followed by right).

| Function | Realm | Returns |
| :------- | :---- | :------ |
| `GCAL:NormalizeHand(hand)` | shared | `"left"`, `"right"` or `"both"`. |
| `GCAL:GetHandBones(hand)` | shared | The matching `GCAL.GROUPS` list. |
| `GCAL:GetHandTrack(hand)` | shared | `"left_arm"`, `"right_arm"` or `"both_arms"`. |

**Target hand vs source hand.** `hand` picks the viewmodel bones GCAL writes to; `source_hand` picks the bones it reads from your model. Use `source_hand` to drive the right hand from a left-authored sequence:

```lua
GCAL:RegisterRightHandAnim("myaddon_scanner_ping_right", {
    model = "myaddon/c_scanner.mdl",
    sequence = "scanner_ping",
    source_hand = "left"
})
```

Bones are paired by index: `source_bones[k]` drives `bones[k]`. In firstperson a source bone named `ValveBiped.Bip01_L_Ulna` is read from the source model's `L_Forearm` (`R_Ulna` is read as-is).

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
| `model_scale` | number | 1 | Scale of the source animation model (mirrored under legacy flip). The thirdperson prop clone uses it too. |
| `model_skin` | number | | Skin of the source model. |
| `model_bodygroups` | table | | `{ [bodygroupID] = value, ... }` for the source model. |

**Timing**

| Field | Type | Default | Description |
| :---- | :--- | :------ | :---------- |
| `speed` | number | 1 | Cycles per second. Like VManip, GCAL advances the cycle by `FrameTime() * speed * gcal_playback_speed`, so at `speed = 1` the whole sequence takes one second whatever its authored length. Use `speed = 1 / authoredSeconds` to play at the authored rate. |
| `startcycle` | number | 0 | Cycle to start at (0 to 1). |
| `loop` | bool | false | Wraps the cycle and never blends out. `GCAL:QuitHolding(trackID)` ends the loop (it then blends out and stops at the end of the cycle); `GCAL:StopTrack` cuts it. |
| `holdtime` | number | | Seconds after start at which the cycle freezes until `GCAL:QuitHolding`. The blend stays where it is while held. |
| `preventquit` | bool | false | `GCAL:QuitHolding(trackID)` without an animation name won't release this hold or loop. `QuitHolding(trackID, name)` still does. |
| `segmented` | bool | false | Segment mode, see [Segments](#segments). |
| `duration` | number | | Only read by the legacy pose-only fallback (a `legacy` model reporting zero sequences), where it sets the reported duration (falling back to `holdtime`, `lerp_peak`, then 1). Normal animations report the sequence duration. |

**Blending and easing**

`lerpVal` is the blend: 1 = weapon pose, 0 = full animation. A track blends in until `lerp_peak`, then blends back out. A non-looping, non-segmented track ends the moment its cycle reaches 1, so keep `lerp_peak` plus the blend-out shorter than the clip or the arm snaps back.

| Field | Type | Default | Description |
| :---- | :--- | :------ | :---------- |
| `lerp_peak` | number | 0.5 | Seconds after start at which the blend-out begins. Compared against `CurTime()`; not scaled by `speed` or `gcal_playback_speed`. Re-armed on every loop, when the last segment starts, and after a hold release (`lerp_peak - holdtime` from the release). |
| `lerp_speed_in` / `lerp_speed_out` | number | 1 | Blend rate. A full blend takes `1 / (7 * lerp_speed)` seconds (about 0.14 s at 1). |
| `ease_in_time` / `ease_out_time` | number | | Blend durations in seconds (> 0). Override `lerp_speed_in` / `lerp_speed_out`. |
| `easing_in` / `easing_out` | string | `"Legacy"` | Easing used while blending in / out. Ignored on the `legacy_left_arm` track. |
| `lerp_curve` | number | 1 | Exponent of the `Legacy` easing (`t ^ lerp_curve`). Applies to whichever side is still `Legacy`. |
| `blend_weight` | number | 1 | Caps how strongly the animation overrides the pose (0 to 1), in firstperson, `gun_mode` and TPIK. Ignored on the `legacy_left_arm` track. |

Easing names: `Linear`, `InQuad`, `OutQuad`, `InOutQuad`, `InCubic`, `OutCubic`, `InOutCubic`, `OutElastic` (overshoots, good for snappy or bouncy moves) and `Legacy` (VManip's power curve). The functions live in `GCAL.Lerp` (shared) with the signature `fn(t, b, c, d)`; `GCAL.Lerp.Get(name)` returns one, falling back to `OutQuad` for unknown names. GCAL calls them as `fn(lerpVal, 0, 1, 1)`.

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
| `source_hand` | string | | Hand to read in the source model. Alias: `source_arm`. |
| `source_bones` | table/string | `bones` | Source bone names or a hand alias, paired by index with `bones`. |
| `group_name` | string | from `hand` | Default track. `track` and `track_id` are aliases and take precedence, in the order `track`, `track_id`, `group_name`. |
| `addon_name` | string | see text | Group label in the menu's animation and toggle lists. Aliases: `addon`, `source_addon`. Defaults to the file name for registrations made while GCAL imports a `vmanip/anims` file, `"Legacy VManip"` for other `VManip:RegisterAnim` calls, `"Legacy VMLegs"` for other `VMLegs:RegisterAnim` calls, otherwise `"GCAL"`. |

**Sound**

| Field | Type | Default | Description |
| :---- | :--- | :------ | :---------- |
| `sounds` | table | | `{ [path] = seconds }` after track start; replayed each loop. Played on the local player (`CHAN_AUTO`) at `gcal_sound_pitch`. A custom sound set in the menu replaces every path, and plays once at start if `sounds` is empty. Muted by `gcal_mute_sounds`; sounds that come due while muted are skipped, not played on unmute. |
| `sound_volume` | number | 1 | Volume, 0 to 1. Values above 1 warn and are used as `sound_level`. |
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
| `cambone` | bool | nil | `false` opts this animation out and skips its camera model. `nil` and `true` both follow `gcal_cambone`; the convar turns cambone off for every animation. |
| `cam_ang` | Angle | `Angle(-79.75, 0, -90)` | Rest angle of the camera attachment. |
| `cam_angint` | table | `{ 1, 1, 1 }` | Per-axis intensity `{ pitch, yaw, roll }`. |

**Gun**

| Field | Type | Default | Description |
| :---- | :--- | :------ | :---------- |
| `gun_mode` | string/bool | off | `"follow"` (also `true`, `"hand"`, `"1"`): weapon bones parented to the animated arm bones are carried with them, so the gun stays in the grip. If nothing is carried and the animation drives `ValveBiped.Bip01_R_Hand`, every non-arm viewmodel bone moves rigidly with the right hand instead. `"animated"` (also `"anim"`, `"animation"`, `"2"`): copies the gun bone(s) from the source model and carries the rest of the gun with them. Any other value is off. Firstperson only; ignored for `legacy` animations, on the `legacy_left_arm` track and during a TFA reload. |
| `gun_bones` | string/table | auto | For `"animated"`: a bone name, a list, or a map `{ ["source model bone"] = "viewmodel bone" }`. When omitted GCAL uses the first of `ValveBiped.weapon_bone`, `weapon_bone`, `Weapon`, `weapon`, `tag_weapon`, `j_gun`, `v_weapon` found in both models; with no match it behaves like `"follow"`. |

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

The debug HUD shows the result, for example `gun animated [12]`, `gun animated (no gun bone matched, following hand)` or `gun follow [rigid]`.

**Behaviour**

| Field | Type | Default | Description |
| :---- | :--- | :------ | :---------- |
| `can_interrupt` | bool | true | `false`: `GCAL:Play` on the busy track queues instead of replacing. |
| `on_start`, `on_finish`, `on_interrupt` | function | | Callbacks, see [Callbacks](#callbacks). |
| `block_code` | bool | false | Marks the animation as a code blocker while it plays, see [block_code](#blocking-your-own-code-block_code). |
| `block_code_scope` | string | | Scope for `block_code`. Without one it blocks every scope. |
| `thirdperson` | bool | true | `false` disables TPIK and multiplayer sync for this animation. |
| `local_only` | bool | false | Never sent to other players. |
| `locktoply` | bool | false | Places the source model at the eye instead of the viewmodel. On `legacy_left_arm` it also blends 25% between view and viewmodel angles, like VManip. |
| `assurepos` | bool | false | On `legacy_left_arm`, parents the source model to the viewmodel (re-parented on weapon switch). On other tracks it acts like `locktoply`. |
| `legacy` | bool | false | VManip mode, set by the shim. |

`legacy = true` enables tolerant sequence resolution (lowercase name, normalized and partial name matches, a `c_vmanip<name>` model filename, the model's only sequence), a surrogate (another registered animation with a matching name) or pose-only fallback for models reporting zero sequences, VManip flip handling, eye-placed source models, VManip's start checks (see [11](#11-migrating-from-vmanip-and-vmlegs)) and `VManipPreActCheck`. It disables TPIK and `gun_mode`.

### Model authoring guidelines

GCAL expects a model under `models/` with a sequence it can resolve: a regular c_arms-style model, a VManip-style animation model, or an addon-owned gesture model containing the bones GCAL should read.

- Use ValveBiped arm bone names where possible (`ValveBiped.Bip01_L_UpperArm`, `ValveBiped.Bip01_L_Forearm`, `ValveBiped.Bip01_L_Hand`, fingers).
- Make sure the source model contains the bones implied by `source_bones` / `source_hand`, and the viewmodel or hands contain `bones`.
- Put props inside the animation model. GCAL draws the source model in firstperson, and the thirdperson prop clone is made from the same registered model, never from GCAL's own models.
- Give the model an attachment if you want cambone; GCAL uses the first one.
- Author for VManip timing: one cycle per second at `speed = 1`.
- Use `sequence` when the animation name doesn't match the model's sequence.
- If the firstperson sequence is a poor thirdperson pose, add `GCAL:RegisterTPIKOptions(name, { sequence = "..." })` instead of changing the firstperson registration.
- Keep one gesture per animation name. Several registrations can share a model with different `sequence` values:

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
| `legacy_left_arm` | VManip animations registered through the shim. Anything played here uses the VManip renderer: left-arm bones with flip handling, `Legacy` blend curve only (no `easing_in` / `easing_out`, no `blend_weight`), no `gun_mode`. |
| `legs` | VMLegs animations. Drawn separately; no arm bones, TPIK, cambone or sync. |
| any other string | Custom tracks. |

```lua
GCAL:Play("myaddon_watch_check", "left_arm")
GCAL:PlayHand("myaddon_hand_signal", "right") -- right_arm, both play at once
```

`GCAL:PlayHand(name, hand, trackID)` plays on `trackID` or the hand's standard track, ignoring the animation's registered track. `GCAL:PlaySecondHand(name, trackID)` is `PlayHand(name, "left", trackID)`. Both are shared; on the server they broadcast.

- Use `left_arm`, `right_arm` or `both_arms` for normal hand gestures.
- Use a custom track when an animation is logically independent of the normal hand slot, and share it between mutually exclusive animations of one subsystem.
- Tracks are runtime slots, not event IDs. Don't create a new track every time you play something.
- Two tracks writing the same bones (for example `left_arm` and `legacy_left_arm`) overlap; avoid it.
- On death every track stops and every queue (including `VManip.QueuedAnim`) is cleared. Nothing plays until the player is alive again.

```lua
GCAL:RegisterSecondHandAnim("myaddon_scanner_insert", {
    model = "myaddon/c_scanner.mdl",
    sequence = "scanner_insert",
    track = "myaddon_scanner"
})

GCAL:RegisterSecondHandAnim("myaddon_scanner_remove", {
    model = "myaddon/c_scanner.mdl",
    sequence = "scanner_remove",
    track = "myaddon_scanner"
})

GCAL:Play("myaddon_scanner_insert") -- plays on myaddon_scanner
```

If `myaddon_scanner_remove` starts while `myaddon_scanner_insert` is still playing, the old one is replaced (its `on_interrupt` runs). Other tracks keep playing.

### Control functions

| Function | Realm | Returns | Description |
| :------- | :---- | :------ | :---------- |
| `GCAL:StopTrack(trackID, keepQueue)` | client | | Removes the track and fires the stop hooks. Drops its queued animation unless `keepQueue` is true (on `legacy_left_arm` this includes `VManip.QueuedAnim`). |
| `GCAL:StopAllTracks()` | client | | Stops every track and clears every queue, including `VManip.QueuedAnim`. |
| `GCAL:QueueAnim(name, trackID)` | client | bool | `false` if `name` isn't registered. |
| `GCAL:QuitHolding(trackID, animToStop)` | client | bool | See [Holding](#holding). |
| `GCAL:PlaySegment(trackID, sequence, lastSegment, sounds)` | client | bool | See [Segments](#segments). |
| `GCAL:SetCycle(trackID, cycle)` | shared | bool | Jumps to `cycle`; `false` when the track isn't active. |

The server versions of `StopTrack` / `StopAllTracks` take recipients instead ([10](#10-multiplayer-and-networking)). In shared code, `GCAL:StopTrack(id, ply)` therefore means "keep the queue" on the client and "send to `ply`" on the server; guard it with `if SERVER`.

### Interrupting and queueing

`GCAL:QueueAnim(name, trackID)` stores one animation per track (default: the animation's registered track) and plays it as soon as the track is free, at the start of the next frame update. A second `QueueAnim` on the same track overwrites the first. When the playing animation has `can_interrupt = false`, `GCAL:Play` on its track queues automatically and returns `true` (after the legacy checks and `VManipPrePlayAnim` have passed). Explicitly stopping a track (`GCAL:StopTrack`, `GCAL:StopAllTracks`, `gcal_stop`) also drops its queued animation; a natural finish or a replacement keeps it.

```lua
local MODEL = "myaddon/c_tablet.mdl"

GCAL:RegisterSecondHandAnim("myaddon_tablet_open", {
    model = MODEL,
    sequence = "open",
    can_interrupt = false, -- Play on this track queues while it runs
    on_finish = function(trackID, animName, track)
        if GCAL.QueuedAnims[trackID] then return end -- a close was requested meanwhile, let it play
        GCAL:Play("myaddon_tablet_idle", trackID)
    end,
    on_interrupt = function(trackID, oldAnim, newAnim)
        print(oldAnim .. " was interrupted by " .. newAnim)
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

`QuitHolding` runs `GCALPreHoldQuit` first (return `false` to block). It returns `true` when the release is accepted (or the track was already released) and fires `GCALHoldQuit` once, and `false` when the track isn't active, a hook blocked it, `preventquit` applies, or `animToStop` names another animation. A release also ends a `loop` and marks a segmented track's current segment as the last. It is synced to other players.

A hold-while-key-is-down pattern (clientside file, players run `bind b +myaddon_radio`):

```lua
concommand.Add("+myaddon_radio", function()
    GCAL:Play("myaddon_radio_hold")
end)

concommand.Add("-myaddon_radio", function()
    GCAL:QuitHolding("left_arm", "myaddon_radio_hold")
end)
```

### Segments

A `segmented` animation stays blended in across several sequences of its model. When a segment's cycle reaches 1 GCAL fires `GCALSegmentFinish` (also for the last segment, with `lastSegment = true`); answer with `GCAL:PlaySegment(trackID, sequence, lastSegment, sounds)`. After the last segment ends and the blend-out completes, the track stops.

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

`PlaySegment` returns `false` unless the track is segmented, its current segment has finished, the last segment hasn't been played yet, and the sequence exists on the source model. `sounds` is `{ [path] = seconds }` from the segment start (played with timers, skipped if the track changed or the player died). `GCALPrePlaySegment` can block it. Each successful call increments `segmentCount`. `QuitHolding` on a segmented track marks the current segment as the last. Segment changes are synced to other players ([10](#10-multiplayer-and-networking)).

### Callbacks

| Field | Signature | When |
| :---- | :-------- | :--- |
| `on_start` | `fn(trackID, animName, track)` | After the track is active, after `GCALCodeBlockStarted`, before `GCALTrackStarted`. |
| `on_finish` | `fn(trackID, animName, track)` | After a natural finish (not `StopTrack` or replacement). The track is already stopped (its models are removed, `GCALTrackStopped` has fired), so calling `GCAL:Play` from here chains animations. |
| `on_interrupt` | `fn(trackID, oldAnimName, newAnimName)` | When another `GCAL:Play` replaces it on the same track, before the old track is stopped. Runs at most once per track. |

Errors inside callbacks are printed with a stack trace; playback continues.

If something starts a new animation on the same track while the old one is being replaced (an `on_interrupt` that calls `GCAL:Play` on its own track, or a `GCALTrackStopped` listener that restarts an idle), that animation wins: the outer `GCAL:Play` cleans up and returns `false, "replaced"`.

### Blocking your own code (block_code)

`block_code` doesn't pause Lua. It exposes a gate that cooperating code checks so it can stop itself while the animation plays:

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

- `GCAL:IsCodeBlocked(scope)` returns `true, track` when an active `block_code` track matches, otherwise `false, nil`. A track matches when its scope equals `scope`, when it has no scope (it blocks every scope), or when `scope` is nil (any blocker).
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

Every getter is safe to call when the track isn't active, so you can poll from `Think` without guards. Tracks only exist on the client; on the server the shared getters return the "inactive" value.

| Function | Realm | Returns |
| :------- | :---- | :------ |
| `GCAL:GetAnim(name)` | shared | Registered (normalized) data, or nil. |
| `GCAL:GetAnimationNames()` | shared | List of registered animation names (unsorted). |
| `GCAL:GetTPIKOptions(name)` | shared | Registered TPIK options, or nil. |
| `GCAL:GetTrack(trackID)` | shared | Runtime [track table](#the-track-table), or nil. Read it; don't restructure it. |
| `GCAL:GetActiveTrackIDs()` | shared | List of active track IDs. |
| `GCAL:IsTrackActive(trackID)` | shared | `true` while the track exists with a valid model. |
| `GCAL:GetCurrentAnim(trackID)` | shared | Animation name, or nil. |
| `GCAL:GetCycle(trackID)` | shared | Cycle 0 to 1 (0 when inactive). |
| `GCAL:SetCycle(trackID, cycle)` | shared | Jumps to `cycle` and continues from there; `false` when inactive. |
| `GCAL:GetLerp(trackID)` | shared | Blend, 1 = weapon pose, 0 = full animation. Returns 0 when inactive, so pair it with `IsTrackActive`. |
| `GCAL:IsLooping(trackID)` | shared | `true` while the track loops (`false` after a `QuitHolding`). |
| `GCAL:GetTrackDuration(trackID)` | shared | The sequence's authored duration in seconds (not the playback length, see `speed`), or nil. |
| `GCAL:IsSegmented(trackID)` | shared | `true` / `false`. |
| `GCAL:GetCurrentSegment(trackID)` | shared | Sequence of the current segment (nil before the first `PlaySegment`). |
| `GCAL:GetSegmentCount(trackID)` | shared | Segments played through `PlaySegment` (0 when inactive). |
| `GCAL:IsPreventQuit(trackID)` | shared | `true` / `false`. |
| `GCAL:GetGunMode(trackID)` | client | `"follow"`, `"animated"` or nil. |
| `GCAL:IsCodeBlocked(scope)` | shared | `true, track` or `false, nil`. |
| `GCAL:GetCodeBlockers(scope)` | shared | `{ [trackID] = track }`. |
| `GCAL:GetGestureModel(trackID)` | shared | Hidden source model, or nil. |
| `GCAL:GetCamModel(trackID)` | shared | Camera model used for cambone, or nil. |
| `GCAL:GetTPIKModel(trackID)` | shared | Separate TPIK source model (only exists in thirdperson when a TPIK `sequence` is set), or nil. |
| `GCAL:GetAllGestureModels()` | shared | `{ [trackID] = model }` for every active track except `legs`. |
| `GCAL:IsThirdPersonEnabled()` | client | Whether `gcal_thirdperson` is on. |
| `GCAL:IsLegacyBlendActive()` | client | Whether `legacy_left_arm` is active and its blend is below 1 (the old `VManip:IsActive()` meaning). |
| `GCAL:IsAnimEnabled(name)` / `GCAL:IsAnimSuppressed(name)` | client | Whether the player enabled / disabled the animation in the menu. |
| `GCAL:IsAnimTPIKEnabled(name)` | client | Whether the player left TPIK on for the animation. |
| `GCAL:GetAnimSoundOverride(name)` | client | Custom sound path set in the menu, or nil. |
| `GCAL:GetWeaponBaseStrategy(ply, weapon)` | client | Matching strategy table, or nil. |
| `GCAL:GetThirdPersonRenderMethod(ply, weapon, strategy)` | client | `"arc9_tpik"`, `"normal"`, or whatever a strategy's `thirdPersonMethod` returned. |
| `GCAL:IsDynaBaseAvailable()` | shared | Whether DynaBase is installed. |

### The track table

`GCAL:GetTrack(trackID)` returns the live table. Fields worth reading:

| Field | Description |
| :---- | :---------- |
| `name`, `data` | Animation name and its registered data. |
| `cycle`, `lerpVal` | Current cycle and blend (1 = weapon pose). |
| `duration`, `speed` | Authored sequence duration and the animation's `speed`. |
| `seqID`, `sequenceName` | Resolved firstperson sequence. |
| `startTime` | `CurTime()` at start, reset on every loop. |
| `model`, `camModel`, `tpikModel`, `thirdpersonModel` | Source, camera, TPIK source and prop-clone models (each may be nil). |
| `attachment` | `{ Pos, Ang }` of the camera attachment (cambone only). |
| `loop`, `holdTime`, `gestureOnHold`, `holdQuit` | Loop flag, absolute hold time, "frozen right now", "released". |
| `segmented`, `curSegment`, `segmentCount`, `lastSegment`, `segmentFinished` | Segment state. |
| `thirdperson` | Whether TPIK runs for this track. |
| `blockCode`, `blockCodeScope`, `preventQuit`, `canInterrupt`, `gunMode` | Normalized behaviour flags. |
| `debugBoneCount`, `debugTargetEntity` | Bones written last frame and the entity they went to. |

Adding your own fields (prefixed, like `track.myClickPlayed` above) is fine; they disappear with the track.

### Animation adjustments

Players can offset each animation from the menu (right-click an animation, "Edit offsets/TPIK..."). The values are stored in cookies (`gcal_anim_adjust_<name>_<field>`) and added to the global convars. All of these are client-only.

| Function | Realm | Description |
| :------- | :---- | :---------- |
| `GCAL:GetAnimationAdjustmentValue(name, field)` | client | Stored per-animation value (0 when unset or unknown field). |
| `GCAL:SetAnimationAdjustmentValue(name, field, value)` | client | Stores and persists a value (0 deletes the cookie). |
| `GCAL:ClearAnimationAdjustment(name)` | client | Resets every field of the animation. |
| `GCAL:GetAnimationAdjustment(name)` | client | Combined convar + per-animation table `{ pos, ang, tpik, option_add, isZero }` (cached until a convar or value changes). |
| `GCAL:ApplyAnimationAdjustment(name, pos, ang)` | client | Returns `pos, ang` with the firstperson adjustment applied (offset along `ang`'s forward/right/up). |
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
-- Ship a better default for one player model setup, without touching the registration:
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
| `GCAL:ResolveArmTarget(context, targetBones)` | client | Entity to write arm bones to: the strategy's `resolveArmTarget`, else `FindArmTarget`. |
| `GCAL:FindArmTarget(vm, handsEnt, targetBones)` | client | `vm` if it has any target bone, else `handsEnt` if it does, else `vm`. |
| `GCAL:NormalizeGunMode(mode)` | shared | `"follow"`, `"animated"` or nil. |
| `GCAL:PrepareAnimData(data, hand, name)` | shared | The normalization `RegisterAnim` runs (deprecations, hand, bones, track, sounds, gun mode). Mutates and returns `data`. |
| `GCAL:WarnDeprecated(animName, key, message)` | shared | Prints one `[GCAL] Deprecated:` warning per animation and key, with the calling file and line. Usable for your own fields. |
| `GCAL:AddDebugEvent(text, color)` | shared (no-op on server) | Adds a line to the debug HUD's event list (keeps the last 32). |
| `GCAL.GetTrackBlendFactor(track, t, curve)` | client | The eased, `blend_weight`-capped factor GCAL uses for a blend value `t`. Note the `.` call. |
| `GCAL.Menu.OpenFrame()` / `GCAL.Menu.Refresh()` | client | Open the GCAL window / rebuild it if open. |

---

## 6. Hooks reference

All hooks run on the client. Return nothing unless the table says a return value means something: `hook.Run` stops at the first listener that returns a value.

### GCAL hooks

| Hook | Arguments | When |
| :--- | :-------- | :--- |
| `GCALTrackStarted` | `trackID, animName, track` | After a track starts (after `on_start`). |
| `GCALTrackStopped` | `trackID, animName, track` | After a track stops for any reason (finish, `StopTrack`, replacement, death). |
| `GCALAnimSuppressed` | `name, trackID` | `GCAL:Play` skipped an animation the player disabled. `trackID` is what was passed and may be nil. |
| `GCALCodeBlockStarted` / `GCALCodeBlockStopped` | `trackID, animName, track, scope` | A `block_code` track starts / stops. |
| `GCALPreHoldQuit` | `trackID, animName, animToStop` | `GCAL:QuitHolding`. Return `false` to block. Not run by `VManip:QuitHolding`. |
| `GCALHoldQuit` | `trackID, animName, animToStop` | A hold release was accepted (also from `VManip:QuitHolding`). Fires once per track. |
| `GCALSegmentFinish` | `trackID, animName, segment, lastSegment, segmentCount` | A segment reached the end of its cycle. |
| `GCALPrePlaySegment` | `trackID, animName, sequence, lastSegment` | `GCAL:PlaySegment`. Return `false` to block. |
| `GCALPlaySegment` | `trackID, animName, sequence, lastSegment` | After a segment starts. |

### VManip-compatible hooks GCAL fires

| Hook | Arguments | When |
| :--- | :-------- | :--- |
| `VManipPrePlayAnim` | `name` | Every `GCAL:Play`, on any track. Return `false` to block. Strategy `prePlayAnim` callbacks run through it. |
| `VManipPostPlayAnim` | `name` | `legacy_left_arm` only: the first frame the blend leaves the weapon pose, or at the natural finish if it never did. |
| `VManipPreActCheck` | `name, vm` | Legacy animations only, before the reload checks. Return `true` to skip them. Strategy `preActCheck` callbacks run through it. |
| `VManipPreRemove` | `name` | Before `legacy_left_arm` is removed by `VManip:Remove()`, a natural finish or death. Not on replacement or `GCAL:StopTrack`. |
| `VManipRemove` | none | After `legacy_left_arm` stops (after `GCALTrackStopped`). |
| `VManipSegmentFinish` | `name, segment, lastSegment, segmentCount` | Any track, together with `GCALSegmentFinish`. |
| `VManipPreHoldQuit` | `name, animToStop` | `VManip:QuitHolding` only. Return `false` to block. |
| `VManipHoldQuit` | `name, animToStop` | `VManip:QuitHolding` was accepted. |
| `VManipPrePlaySegment` | `name, sequence, lastSegment` | `VManip:PlaySegment` only. Return `false` to block. |
| `VManipPlaySegment` | `name, sequence, lastSegment` | After `VManip:PlaySegment`. |
| `VManipVMEntity` | `ply, weapon` | When building the render context, if no strategy with a `resolveViewModel` matches the weapon and another addon listens. Return an entity to render against instead of the viewmodel. |

```lua
-- Block every GCAL and VManip gesture while sprinting:
hook.Add("VManipPrePlayAnim", "MyAddon_NoGesturesWhileSprinting", function(name)
    local ply = LocalPlayer()
    if IsValid(ply) and ply:IsSprinting() then return false end
end)

-- Tell the player why nothing happened:
hook.Add("GCALAnimSuppressed", "MyAddon_Suppressed", function(name)
    if string.StartsWith(name, "myaddon_") then
        notification.AddLegacy("This gesture is disabled in the GCAL menu.", NOTIFY_HINT, 3)
    end
end)
```

### Hooks GCAL listens to

Useful when debugging conflicts. Don't remove these unless you replace what they do.

| Hook | Identifier | Purpose |
| :--- | :--------- | :------ |
| `Think` | `GCAL_ThinkUpdateTracks` | Advances tracks when nothing renders. |
| `PreDrawPlayerHands` | `GCAL_RenderHands` | Firstperson arm pass. |
| `PostDrawViewModel` | `VManip` | Firstperson arm pass. The name must stay `VManip`: MW Base calls it directly. |
| `PreDrawViewModel` | `GCAL_GunBones` | `gun_mode`. |
| `PreDrawViewModels` | `GCAL_RenderLegs` | VMLegs. |
| `NeedsDepthPass` | `GCAL_VManipCamAttachment` | Reads the cambone attachment each frame. |
| `CalcView` | `GCAL_VManipCam` | Applies cambone. |
| `PrePlayerDraw` / `PostPlayerDraw` | `GCAL_RenderThirdPerson`, `GCAL_RenderThirdPersonModels`, `GCAL_MP_*` | TPIK and prop clones (local and remote). |
| `ARC9_TPIK_PostSolve` | `GCAL_RenderARC9ThirdPerson` | TPIK on top of ARC9's. |
| `StartCommand` / `TFA_PreReload` | `GCAL_VManipPreventReload` / `GCAL_VManipPreventTFAReload` | Block reloads while a legacy animation is visible. |
| `InitLoadAnimations` / `PreLoadAnimations` | `GCAL_DynaBase_*` | DynaBase sources. |
| `OnLuaError` | `GCAL_UnhandledException` | Error summaries ([12](#12-debugging)). |

---

## 7. Thirdperson (TPIK)

When the local player is drawn in thirdperson (`ShouldDrawLocalPlayer()` or another view entity) and `gcal_thirdperson` is on (the default), GCAL projects active arm tracks onto the player model. Whether a track uses TPIK is decided when it starts: `gcal_thirdperson` must be on, the animation must not set `thirdperson = false` or be `legacy`, and the player must not have turned TPIK off for it in the menu (TOGGLES section, "TPIK" tab). The `legs` track never uses TPIK.

### How it works

Each frame, for each TPIK track:

1. The TPIK source model (the TPIK `sequence` copy, or the firstperson source model) is placed at the player's eye with the eye angles, scaled by `model_scale`.
2. GCAL captures the player's own pose for `Spine4` and both arms.
3. The anchor offset is the difference between the player's and the source model's upper arms: the average of both sides with IK, the first side found (left, then right) in direct mode.
4. The source's animated hand plus the anchor offset becomes the hand target, clamped per axis to `Spine4 ± target_radius`. `offset_x/y/z`, `gcal_tpik_offset_*` and the per-animation TPIK adjustment are added after the clamp, so they can push past it. `gcal_tpik_angle_*` (plus the per-animation angle) is added to the hand's angles. A `scale_bones` `Hand` entry scales the target's distance from the player's own hand.
5. The target, the hand angles and the elbow direction are smoothed (`smoothing`) relative to `Spine4`, so hands don't trail behind a moving player.
6. The track blend (`blend_per_bone` overrides it per bone, `lock_bones` forces it to 1) moves the target, the hand angles and the elbow direction toward the player's own pose.
7. A two-bone IK solve places the upper arm, forearm and hand using the player model's own bone lengths, so the arm never stretches or detaches. The elbow bends the way the animation's elbow does (falling back to the player's elbow, then down and outward). If the target is out of reach, the arm points at it fully extended.
8. Upper arm and forearm twist come from the animation; fingers and other mapped children are copied relative to their parent bone; unmapped children (helper bones, finger tips) follow their parent. The result is cached for the frame and written to the player model, then the prop clone is positioned.

An arm is solved with IK only when its `UpperArm`, `Forearm` and `Hand` are all mapped and none of `UpperArm` / `Forearm` is in `lock_bones`. Other mapped bones, or every bone when `ik = false` or `gcal_tpik_ik 0`, use the direct method: each bone is copied from the source with the anchor offset and clamp, offset, angle-adjusted, scaled by `scale_bones`, smoothed and blended per bone.

This works with any player model that has the ValveBiped arm bones (plus `Spine4` for the clamp and smoothing). During a TFA reload (`weapon:GetStatus() == 5`) GCAL writes no arm bones, in firstperson or thirdperson.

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

`GCAL:RegisterTPIKOptions(name, options)` (shared) returns `false` when `options` isn't a table, otherwise `true`, and replaces any options previously registered for that name. It doesn't need the animation to exist yet. Unknown keys print an error with a stack trace and are dropped; renamed and removed keys print a one-time deprecation warning ([15](#15-deprecated-and-removed-fields)). Values are coerced: numbers through `tonumber` (0 on failure), bools through `tobool`, strings through `tostring`; tables are kept as-is. Assigning `GCAL.TPIKOptions[name] = { ... }` directly skips validation. A track reads its options when it starts or its animation is re-registered, so re-register the animation (or restart the track) after changing options at runtime.

| Key | Type | Default | Description |
| :-- | :--- | :------ | :---------- |
| `sequence` | string | firstperson sequence | Thirdperson-only sequence; falls back to the firstperson one if not found. Aliases: `anim`, `animation`. The prop clone follows it too. |
| `ik` | bool | true | Solves the arms with two-bone IK. `false` uses the direct bone copy. |
| `model` | bool | true | Enables the prop clone. `false` disables it. |
| `model_bone` | string | | Only this source bone counts for the distance check. |
| `model_max_distance` | number | 32 | Hides the clone when its nearest hitbox center or bone is farther than this from the player's hand. 0 disables the check. |
| `hide_materials` | table/string | | Extra material-name substrings (case-insensitive) to hide on the clone. |
| `keep_materials` | table/string | | Material-name substrings to keep visible; beats auto-hiding and `hide_materials`. |
| `target_radius` | number | 38 | Half-size of the clamp box around `Spine4`. |
| `smoothing` | number | 18 | Smoothing speed, clamped to 0..60. 0 disables smoothing. |
| `offset_x` / `offset_y` / `offset_z` | number | 0 | Forward / right / up offset in eye-angle space, after the clamp. |
| `blend_per_bone` | table | | `{ [nameSubstring] = blend }`: fixed blend for matching bones (0 = full animation, 1 = player's pose). Replaces the track's blend in and out for those bones. |
| `lock_bones` | table | | Bone-name substrings kept at the player's pose. Locking a `Hand` keeps the IK target at the player's hand; locking an `UpperArm` or `Forearm` turns IK off for that arm. |
| `scale_bones` | table | | `{ [nameSubstring] = scale }`: scales each matching bone's distance from the player's pose. With IK only the `Hand` entry is used (it scales the target). |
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

A typical tuning loop for a gesture that looks wrong in thirdperson:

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

A second clientside model of the registered model, playing the TPIK sequence, renders addon props (spray cans, tablets) on the player. Each frame it copies the source pose, shifted so the source hand lands on the player's solved hand, then adds `clone_offset_*`, `gcal_clone_offset_*`, the per-animation clone adjustment and `model_offset`. With `gcal_tpik_clone_rotate 1` it is also rotated with the solved hand instead of only moved. It uses `model_scale` and the source model's skin and bodygroups.

Materials whose names look like viewmodel arms (`c_arm`, `/arms`, `_arms`, `arm_`, `forearm`, `/hands`, `_hands`, `hand_`, `glove`, `sleeve`, `player_shared`) are hidden automatically. If that would hide every material, they are restored.

```lua
GCAL:RegisterTPIKOptions("myaddon_tablet", {
    clone_offset_x = 1,                                               -- whole prop 1 unit forward
    model_offset = { ["ValveBiped.Bip01_L_Hand"] = Vector(0, 0, -2) } -- and this bone 2 units down
})
```

### ARC9

On ARC9 weapons with native TPIK available (`ARC9.TPIK.NativeExtensionPoints` and `ARC9.TPIK.GetIKTargets` exist, `arc9_tpik` is on, and neither `weapon.NoTPIK`, `ARC9.NoTPIK` nor the processed `NoTPIK` value is set), the render method is `arc9_tpik`: GCAL waits for ARC9's `ARC9_TPIK_PostSolve` hook and overlays its tracks on ARC9's pose. Everywhere else, including ARC9 weapons without native TPIK, the method is `normal`: GCAL's own pass in `PrePlayerDraw`. A strategy chooses the method with `thirdPersonMethod` ([9](#9-weapon-base-strategies)).

### Global tuning

`gcal_tpik_offset_x/y/z`, `gcal_tpik_angle_p/y/r`, `gcal_tpik_target_radius_add`, `gcal_tpik_smoothing_add` and `gcal_clone_offset_x/y/z`, plus the per-animation adjustments ([5](#animation-adjustments)), are added on top of the registered options. `gcal_anim_offset_*` and `gcal_anim_angle_*` only affect firstperson.

Other players' animations are covered in [10](#10-multiplayer-and-networking).

---

## 8. Camera bone (cambone)

GCAL can drive the local player's firstperson view from the first attachment of the animation's model, replicating VManip's camera bone. It is on by default for every animation whose model has an attachment (VMLegs animations opt out).

When a track starts with `gcal_cambone` on and the animation's `cambone` isn't `false`, GCAL creates a hidden camera model (`camModel`) at the world origin playing the same sequence (turning the convar on later doesn't add one to a running track). Each frame, while the track's blend is below 1, it reads that model's first attachment into `track.attachment`. In `CalcView` (firstperson, view entity is the player, while some track's blend is below 1) GCAL first runs the other `CalcView` hooks, then passes the result through the cambone handlers for each track with an attachment. The default handler, `"vmanip"` at priority 0, adds `(attachment.Ang - cam_ang) * cam_angint * (1 - lerpVal)` to the view angles.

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

`cambone = true` behaves like leaving it unset: `gcal_cambone 0` disables cambone for every animation. The menu's "Cambone" toggle (SETTINGS) switches the convar. The fields are listed in [3](#3-registering-animations).

To find the right `cam_ang` for a new model, print the attachment at the rest pose and use that value:

```lua
hook.Add("Think", "MyAddon_PrintCamAng", function()
    local track = GCAL:GetTrack("left_arm")
    if track and track.attachment then print(track.attachment.Ang) end
end)
```

### Custom cambone handlers

`GCAL:RegisterCamBoneHandler(id, priority, fn)` (shared, only used clientside) adds a handler. All handlers run in priority order (lower first, ties by id) for every track with an attachment, each receiving the previous handler's output. Registering an existing id replaces it; `GCAL:RemoveCamBoneHandler(id)` removes it. Both return `true` / `false` (`false` for a missing id or function, or an unknown id on removal). Replacing or removing `"vmanip"` changes cambone for every addon.

```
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
| `lerpVal` | Blend, 1 = weapon pose, 0 = full animation. Scale your effect by `1 - lerpVal` so it fades with the animation. |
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

`GCAL:ComputeCamBoneView(track, ply, origin, angles, fov)` (shared) runs the handler chain for one track and returns `origin, angles, fov`; GCAL's `CalcView` hook uses it.

---

## 9. Weapon-base strategies

Special weapon-base behaviour lives in clientside strategies instead of one-off checks in the renderer. GCAL checks them in order and uses the first whose `detect` returns true (cached per weapon for 0.5 s of `RealTime()`). Built-in order: `tfa`, `arccw`, `arc9`, `mwbase`. New strategies are appended; registering an existing id replaces it in place. With no match GCAL uses the regular viewmodel and hands entity.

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
| `mwbase` | valid `weapon.m_ViewModel` | Renders against `weapon.m_ViewModel`. Blocks animations while `GetIsReloading()`. |

For every strategy the arm target is the viewmodel when it has any target bone, otherwise the hands entity (`GCAL:FindArmTarget`), unless the strategy sets `resolveArmTarget`. Separately, and for every weapon:

- while a VManip animation is visible (`legacy_left_arm` blend < 1) GCAL strips `IN_RELOAD` in firstperson and returns `"no"` from `TFA_PreReload`;
- while `weapon:GetStatus() == 5` (TFA's reload status) GCAL skips writing arm and gun bones.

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
| `resolveViewModel(ply, weapon, vm, handsEnt, context)` | Each frame, building the render context. | Entity to render against (invalid keeps `vm`). When present, `VManipVMEntity` listeners aren't consulted. |
| `resolveArmTarget(ply, weapon, vm, handsEnt, targetBones, context)` | Per track, per frame (cached per bone list for the frame). | Entity to write arm bones to (invalid falls back to `FindArmTarget`). |
| `prePlayAnim(ply, weapon, animName, strategy)` | Every `GCAL:Play`, through `VManipPrePlayAnim`, with the local player's active weapon. | `false` blocks the animation, native and legacy alike. |
| `preActCheck(ply, weapon, animName, vm, strategy)` | Legacy animations only, through `VManipPreActCheck`. | `true` skips the reload checks. |
| `thirdPersonMethod(ply, weapon, strategy)` | Thirdperson rendering. | `"arc9_tpik"` or `"normal"`. Any other value renders like `"normal"`. Only return `"arc9_tpik"` when ARC9 actually fires `ARC9_TPIK_PostSolve` for that weapon, or nothing renders. |

Omit callbacks you don't need. The built-ins also define `resolveLegsViewModel`, but it is only reachable through a `VManipLegsVMEntity` hook that GCAL itself never runs, so legs don't use strategies. GCAL also answers `VManipVMEntity` for other addons that run it, using the matching strategy's `resolveViewModel`.

A smaller strategy that only blocks gestures during an action of your own base:

```lua
GCAL:RegisterWeaponBaseStrategy("mybase", {
    detect = function(ply, weapon) return weapon.Base == "mybase_gun" end,
    prePlayAnim = function(ply, weapon) if weapon:GetInspecting() then return false end end
})
```

---

## 10. Multiplayer and networking

### Server API

The server doesn't play animations; it tells clients to.

| Function | Realm | Description |
| :------- | :---- | :---------- |
| `GCAL:Play(name, trackID, recipients)` | server | Clients run `GCAL:Play(name, trackID)`. `recipients` is a player, a table of players or a `CRecipientFilter`; nil broadcasts. Returns `true` (`false` without a name). |
| `GCAL:Play(ply_or_filter, name, trackID)` | server | Same, with recipients first. |
| `GCAL:StopTrack(trackID, recipients)` | server | Clients stop `trackID` (every track when nil). |
| `GCAL:StopAllTracks(recipients)` | server | Clients stop every track. |
| `GCAL:PlayHand(name, hand, trackID)` / `GCAL:PlaySecondHand(name, trackID)` | shared | On the server these broadcast; they take no recipients. |

The server doesn't check the registry; the animation must be registered on the clients. The legacy `VManip_SimplePlay` (string: animation, runs `VManip:PlayAnim`) and `VManip_StopHold` (string: animation or `""`, runs `VManip:QuitHolding`) net messages still work for old server code.

| Net message | Direction | Payload |
| :---------- | :-------- | :------ |
| `GCAL_Play` | server -> client | `string name`, `string trackID` (`""` = registered track) |
| `GCAL_Stop` | server -> client | `string trackID` (`""` = all tracks) |
| `GCAL_MP_Sync` | both | Thirdperson sync, internal. |
| `VManip_SimplePlay`, `VManip_StopHold` | server -> client | Legacy. |

**SWEP example.** In singleplayer, SWEP attack functions only run on the server; in multiplayer they are predicted on the client. Cover both:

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

From a server-only event (a button entity, a gamemode round start):

```lua
hook.Add("PlayerUse", "MyAddon_ButtonPress", function(ply, ent)
    if ent:GetClass() ~= "myaddon_button" or (ply.MyAddonNextPress or 0) > CurTime() then return end
    ply.MyAddonNextPress = CurTime() + 1
    GCAL:Play("myaddon_press", "left_arm", ply)
end)

GCAL:StopAllTracks(player.GetAll()) -- e.g. on round restart
```

### Thirdperson sync

When a track starts on a client and its animation doesn't set `thirdperson = false` or `local_only` (and it isn't on `legs`), GCAL tells the server, which relays the start to the players in the sender's PVS (if nobody is in it, the start is dropped). Segment changes also go to the sender's PVS; stops and hold releases go to every other player. Sync doesn't depend on the sender's own `gcal_thirdperson` or menu TPIK toggle. `local_only` tracks never send anything, and nothing is sent in singleplayer.

A receiving client builds its own copy of the track and renders it on that player through the normal TPIK path when:

- its `gcal_mp_tpik` is on (default 1; its own `gcal_thirdperson` doesn't matter);
- the animation is registered there with a model, not `thirdperson = false` or `local_only`, enabled in its menu, with TPIK left on;
- the sender isn't dormant and is within 2000 units. Starts for dormant or distant players are skipped, and rendering pauses while they are.

Only the thirdperson pose and the prop clone are replicated: no firstperson, cambone, sounds or gun mode. Legacy VManip animations never sync.

| Limit | Value |
| :---- | :---- |
| Remote tracks per player (receiver) | 4 (further starts are ignored) |
| Remote track lifetime | 120 s, loops included |
| Waiting for the next segment | 30 s, then the remote track is dropped |
| Track ID and animation name length | 1 to 96 characters |
| Sync messages per sender (server) | bursts of 20, refilling 10 per second |
| Track starts per sender (server) | bursts of 4, refilling 1 per second |
| Tracks the server remembers per sender | 8 (further new track IDs are rejected; a slot frees on stop or after 120 s) |

---

## 11. Migrating from VManip and VMLegs

If your addon uses VManip it keeps working without changes. When you're ready, port it file by file; the shim stays in GCAL.

### What the shim does

- `VManip:RegisterAnim(name, data)` registers a legacy animation on `legacy_left_arm`. It copies only `model`, `sequence`, `lerp_peak` (0.5), `lerp_speed_in` (1), `lerp_speed_out` (1), `lerp_curve` (1), `speed` (1), `startcycle` (0), `loop`, `holdtime`, `sounds`, `preventquit`, `block_code`, `block_code_scope`, `locktoply`, `assurepos`, `cam_ang`, `cam_angint`, `segmented` and `addon_name` / `addon`, and forces left-arm bones, `Legacy` easing, `legacy = true` and `thirdperson = false`.
- If a native (non-legacy) animation with the same name is already registered, `VManip:RegisterAnim` is ignored. A native port therefore wins over the old `vmanip/anims` file, as long as it registers first or re-registers later.
- `lua/vmanip/anims/*.lua` from every addon is sent to clients with `AddCSLuaFile` and included on the client only, like VManip did. The folder is scanned again 0.1 s after `InitPostEntity`; `addon_name` defaults to the file name.
- Registrations made before GCAL loads are held by `aaa_gcal_shim.lua` and imported once it does.
- `VManip:PlayAnim(name)` plays on `legacy_left_arm`. Like VManip, a legacy animation refuses to start while its track is busy, in a vehicle, when dead, when the view entity isn't the player, without a weapon, with the `duel` hold type, during a TFA reload (`GetStatus() == 5`) or during a viewmodel reload (`ACT_VM_RELOAD` with cycle between 0 and 0.99). `VManipPreActCheck` can skip the two reload checks.
- `VManip:QueueAnim` has its own queue slot (`VManip.QueuedAnim`), played when `legacy_left_arm` is free. It's dropped in thirdperson, on death, by an explicit stop, or when it can't play at all (missing model or sequence), and kept while start checks block it. GCAL leaves it alone when the real VManip has replaced the `VManip` global. `VManip:PlayAnim` returns the same reason as `GCAL:Play` as its second value.
- The VManip globals (`VManip.VMGesture`, `VMCam`, `Cam_Ang`, `Cam_AngInt`, `CurGesture`, `CurGestureData`, `VMatrixlerp`, `Cycle`, `Attachment`, `HoldQuit`, `Segmented`, ...) and the old `vmatrixpeakinfo`, `VManip_modelname`, `vmanipholdtime` globals are synced from that track every frame and reset when it stops. `VManip()` is callable and `Entity:VManip(matrix)` exists, for MW Base.
- Legacy flip handling targets the arm from the weapon's `ViewModelFlipDefault`, and `ViewModelFlipDefault ~= ViewModelFlip` mirrors the source model. Native tracks keep their registered hand and aren't remapped. Chen's patch behaviour for flipped viewmodels, player legs and TFA/ArcCW/MW Base is built into the compat layer and the strategies.
- `VMLegs:RegisterAnim(name, data)` registers `"legs_" .. name` on the `legs` track. It copies only `model`, `speed`, `forwardboost` (0), `upwardboost` (0) and `addon_name` / `addon`, and forces `sequence = name`, `thirdperson = false` and `cambone = false`.
- `VMLegs:PlayAnim(name)` plays that animation and builds the player-legs model (your player model bonemerged to the animation, upper body hidden). It refuses while a legs animation is active or in thirdperson. `GCAL:Play("legs_" .. name, "legs")` is not equivalent: it plays the animation model without player legs. Keep using `VMLegs:PlayAnim` for legs.

### API mapping

`t` is the track ID: `"left_arm"` (or your own track) for native animations, `"legacy_left_arm"` for animations still registered through VManip.

| VManip / VMLegs | GCAL native |
| :-------------- | :---------- |
| `VManip:RegisterAnim(name, data)` | `GCAL:RegisterSecondHandAnim(name, data)` with an explicit `sequence` |
| `VManip:PlayAnim(name)` | `GCAL:Play(name)` |
| `VManip:IsActive()` | `GCAL:IsTrackActive(t)` (for the blend < 1 check, `GCAL:IsTrackActive(t) and GCAL:GetLerp(t) < 1`) |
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
| `VManipPostPlayAnim` | `GCALTrackStarted` (fires at start, not when the blend begins) |
| `VManipRemove` | `GCALTrackStopped` |
| `VManipSegmentFinish`, `VManipPrePlaySegment`, `VManipPlaySegment` | `GCALSegmentFinish`, `GCALPrePlaySegment`, `GCALPlaySegment` (track ID first) |
| `VManipPreHoldQuit`, `VManipHoldQuit` | `GCALPreHoldQuit`, `GCALHoldQuit` |
| `VManipPrePlayAnim` | Unchanged; it fires for native animations too |
| `VManip_SimplePlay` net message from the server | Server `GCAL:Play(name, t, recipients)` |
| `VMLegs:PlayAnim(name)` | Keep it; no native call builds the player legs |
| `VMLegs:GetCurrentAnim()` | `GCAL:GetCurrentAnim("legs")` (keeps the `legs_` prefix) |

### Porting example

```lua
-- VManip
VManip:RegisterAnim("myaddon_grab", { model = "c_vmanip_grab.mdl", lerp_peak = 0.5 })
VManip:PlayAnim("myaddon_grab")
local gesture = VManip.VMGesture
local lerp = VManip.VMatrixlerp

-- GCAL
GCAL:RegisterSecondHandAnim("myaddon_grab", {
    model = "c_vmanip_grab.mdl",
    sequence = "grab", -- be explicit: native lookup isn't tolerant
    lerp_peak = 0.5
})
GCAL:Play("myaddon_grab")
local gesture = GCAL:GetGestureModel("left_arm")
local lerp = GCAL:GetLerp("left_arm")

-- Optional, now possible: thirdperson tuning
GCAL:RegisterTPIKOptions("myaddon_grab", { sequence = "grab_tp", target_radius = 35, smoothing = 20 })
```

Supporting both GCAL and plain VManip during the transition:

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

`gcal_debug 1` turns on console logging (`[GCAL DEBUG]`) and the debug HUD on the left of the screen:

- a header with the number of registered animations and active tracks;
- the weapon line: class, matched strategy (`default` when none), and `flipped` in legacy flip mode;
- the global toggles row, for example `on: tpik cambone muted speed x1.50`;
- per track: track ID, animation and `[gcal]` / `[legacy]`; the model; the resolved sequence (red when not found, or pose-only); the TPIK sequence row when it differs; cycle and blend bars with phase (`in`, `out`, `hold`, `loop`, `segment`) and weight; bones moved, sounds played, segment, hold and gun mode; flags such as `tpik`, `cambone`, `locktoply`, `assurepos`, `no-interrupt`, `prevent-quit`, `blocks <scope>` and `queued: <name>`;
- recent events: the last 8 events from the past 12 seconds, colour-coded (failures, warnings, deprecations). Add your own with `GCAL:AddDebugEvent(text, color)`.

GCAL also listens for unhandled Lua errors from its own files and from known conflicting addons. It prints a short `[GCAL]` summary with the first Lua frames and, on the client, one notification at most every 5 seconds; full details stay in the console.

### Commands

All commands are clientside (`gcal_menu_open` on the server only prints a hint).

| Command | Description |
| :------ | :---------- |
| `gcal_list_anims` | Lists registered animations with their default track. |
| `gcal_play <animation> [track]` | Plays a registered animation. Refuses animations disabled in the menu. Autocompletes names. |
| `gcal_stop [track]` | Stops one track, or every track; also drops their queued animations. |
| `gcal_debug_sequences <animation>` | Lists the model's sequences, checks the one the animation uses (`sequence` or its name), warns about zero-sequence models and suggests case fixes. Autocompletes names. |
| `gcal_debug_sequences <model.mdl> [sequence]` | Same for any model, without registering an animation. |
| `gcal_debug_track [track]` | Dumps a track: state, TPIK info, weapon strategy, flip state, arm target entity, matched bones and source/target deltas. Defaults to `legacy_left_arm`; native animations play on `left_arm` (or their own track), so pass it. |
| `gcal_menu_open` | Opens the GCAL menu. It also opens from the "GCAL" icon on the C-menu desktop. |

### Troubleshooting checklist

If an animation does not play:

- Run `gcal_list_anims` and confirm the animation is registered on the client.
- Run `gcal_debug_sequences <animation>` and confirm the model exposes the sequence you expect.
- Check whether the player disabled it in the menu (`GCALAnimSuppressed`) or a weapon-base strategy blocks it (reloading).
- If the track is held by a `can_interrupt = false` animation, the new one was queued.
- Legacy animations refuse to start while `legacy_left_arm` is busy (see [11](#11-migrating-from-vmanip-and-vmlegs)).
- After porting, a native registration replaces a legacy one with the same name, and later `VManip:RegisterAnim` calls for that name are ignored. If the legacy version still plays (`[legacy]` on the HUD), the names don't match exactly.
- Enable `gcal_debug 1` and read the recent events.

If the hand does not move:

- Confirm the source model contains the source bones GCAL reads and the viewmodel or hands contain the target bones (the HUD's `bones` count).
- Try explicit `hand`, `source_hand`, `bones` or `source_bones` values instead of relying on defaults.
- Use `gcal_debug_track <track>` to inspect the weapon-base strategy, arm target entity and matched bones.
- A weapon with `GetStatus() == 5` (TFA reloading) gets no arm bones.

If the timing is off:

- The cycle runs at `speed` cycles per second, not at the sequence's authored rate.
- `lerp_peak`, `holdtime` and sound times are in real seconds and don't follow `speed` or `gcal_playback_speed`.
- If the arm snaps back at the end, `lerp_peak` plus the blend-out is longer than the clip.

If thirdperson looks wrong:

- Verify firstperson first. TPIK uses the same source animation.
- Add a TPIK `sequence` if the firstperson sequence is a poor thirdperson pose.
- Tune `target_radius`, `smoothing`, `offset_x/y/z`, `model_offset` and `clone_offset_x/y/z`, or use the menu's per-animation TPIK sliders.
- Compare `ik = false` / `gcal_tpik_ik 0` with the IK solve; `gcal_debug_track` shows `thirdperson mode` (`ik`, `ik+direct` or `direct`).
- Set `model = false` to separate the arm copy from the prop clone.
- Use `model_bone` and `model_max_distance` when a prop vanishes or drifts away from the hand (`gcal_debug_track` shows the measured distance).
- The player model needs ValveBiped arm bones and `Spine4`.

---

## 13. Convar reference

All convars are clientside and saved (`FCVAR_ARCHIVE`, not userinfo). The Lua handle column names the `ConVar` object GCAL keeps, so you can read them without `GetConVar`.

| Convar | Default | Lua handle | Description |
| :----- | :------ | :--------- | :---------- |
| `gcal_debug` | 0 | `GCAL.Debug` | Debug HUD and console logging. |
| `gcal_thirdperson` | 1 | `GCAL.ThirdPerson` | Project GCAL tracks onto the local player in thirdperson. Checked when a track starts (turning it on doesn't affect running tracks) and every frame. |
| `gcal_mp_tpik` | 1 | `GCAL.MPEnabled` | Receive and render other players' TPIK animations. |
| `gcal_cambone` | 1 | `GCAL.CamBone` | Camera bone for all animations. |
| `gcal_playback_speed` | 1 | `GCAL.PlaybackSpeed` | Global cycle speed multiplier (menu slider 0.1 to 3). |
| `gcal_mute_sounds` | 0 | `GCAL.MuteSounds` | Mutes animation sounds. |
| `gcal_sound_pitch` | 100 | `GCAL.SoundPitch` | Animation sound pitch (menu presets 75, 100, 140). |
| `gcal_anim_offset_x/y/z` | 0 | `GCAL.AnimationOffsetX/Y/Z` | Firstperson forward / right / up offset of the source model (menu -20 to 20). |
| `gcal_anim_angle_p/y/r` | 0 | `GCAL.AnimationAngleP/Y/R` | Firstperson angle offset of the source model (menu -45 to 45). |
| `gcal_tpik_ik` | 1 | `GCAL.TPIKUseIK` | Two-bone IK for thirdperson arms. 0 uses the direct bone copy for every animation. |
| `gcal_tpik_offset_x/y/z` | 0 | `GCAL.TPIKOffsetX/Y/Z` | Thirdperson offset, applied after the clamp (menu -20 to 20). |
| `gcal_tpik_angle_p/y/r` | 0 | `GCAL.TPIKAngleP/Y/R` | Added to the IK hand's angles, or to every directly copied bone's angles (menu -45 to 45). |
| `gcal_tpik_target_radius_add` | 0 | `GCAL.TPIKTargetRadiusAdd` | Added to `target_radius`. Negative tightens, positive loosens (menu -38 to 80). |
| `gcal_tpik_smoothing_add` | 0 | `GCAL.TPIKSmoothingAdd` | Added to `smoothing`; the result is clamped to 0..60 (menu -18 to 42). |
| `gcal_tpik_clone_rotate` | 0 | `GCAL.TPIKCloneRotate` | Rotate the thirdperson prop clone with the solved hand instead of only moving it (menu "Rotate TPIK props", beta). |
| `gcal_clone_offset_x/y/z` | 0 | `GCAL.CloneOffsetX/Y/Z` | Offset of the thirdperson prop clone. Not in the menu. |
| `gcal_menu_keep_open` | 1 | | Keeps the menu window open after releasing the context menu key. |
| `gcal_conflict_popup` | 1 | | Shows the conflicting-addon popup at startup. |
| `gcal_pride` | 0 | | Hidden pride theme for the menu, plus a chat greeting at startup. |

---

## 14. Integrations

### DynaBase

GCAL has optional support for the [wOS] DynaBase Dynamic Animation Manager. DynaBase doesn't need to be installed: sources are queued and only registered when `wOS.DynaBase` and `WOS_DYNABASE` exist.

DynaBase mounts are player-model animation sources, not GCAL's firstperson arm gestures. Use them when your addon also ships player animation mount models that should appear in DynaBase's animation manager. Call these from a shared file so both realms know the source.

| Function | Realm | Returns |
| :------- | :---- | :------ |
| `GCAL:RegisterDynaBaseSource(data)` | shared | `false` without `data` or a `name`, otherwise `true`. |
| `GCAL:RegisterDynaBaseMount(name, models)` | shared | Same; builds `data` from `models`. |
| `GCAL:IsDynaBaseAvailable()` | shared | Whether DynaBase is installed. |

| `data` key | Description |
| :--------- | :---------- |
| `name` (or `Name`) | **Required.** Source name shown in DynaBase. Re-registering a name replaces the queued source until DynaBase has registered it. |
| `type` (or `Type`) | DynaBase source type. Defaults to `WOS_DYNABASE.REANIMATION`. |
| `male`, `female`, `zombie` | Mount model per gender: a path, or a list of paths. Capitalized keys work too. |
| `shared` | Used for every gender that has no own entry. |
| `models` | `{ [WOS_DYNABASE.MALE] = path, ... }` keyed by DynaBase's gender constants; wins over the keys above when loading. |

```lua
GCAL:RegisterDynaBaseSource({
    name = "My Addon Reanimations",
    type = WOS_DYNABASE and WOS_DYNABASE.REANIMATION,
    male = "models/player/myaddon/m_player_mount.mdl",
    female = "models/player/myaddon/f_player_mount.mdl",
    zombie = "models/player/myaddon/z_player_mount.mdl"
})
```

GCAL registers the source during DynaBase's `InitLoadAnimations` hook (and again 0.25 s after `InitPostEntity`, for sources added late), and includes the right model with `IncludeModel` during `PreLoadAnimations`. For a simpler declaration, with `shared` for every gender or arrays when one gender needs several models:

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
if CLIENT then
    GCAL:RegisterConflictingWorkshopAddon("1234567890", "My Addon")
end
```

`GCAL:RegisterConflictingWorkshopAddon(workshopID, label)` (client) takes the Steam Workshop item ID (string or number) and the name shown in GCAL's warning (default `"Workshop addon <id>"`); an empty ID is ignored. GCAL checks mounted Workshop addons one second after it loads, so register at load time (from autorun), not from a later hook. It also detects the legacy `autorun/client/cl_vmanip.lua` file, and uses the list to attribute Lua errors. Built in: VManip (Base), Chen's VManip Patch, VManip (Base) Remix 2024, VManip (Fix_and_function), Vmanip Base with knockdown, Vmanip +, Vmanip (Lite), Chuck's Weaponry 2.0 and VManip Legs Fix. Players can turn the popup off with `gcal_conflict_popup 0`.

---

## 15. Deprecated and removed fields

Registering with any of these still works. GCAL prints one `[GCAL] Deprecated:` console warning per animation and key, naming the file and line that registered it, and adds it to the debug HUD's events.

### Animation fields

**Renamed** (the old name still works for now; if both are set, the new one wins):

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
| `thirdperson_model`, `thirdperson_model_bone`, `thirdperson_model_max_distance`, `thirdperson_hide_materials`, `thirdperson_keep_materials`, `thirdperson_target_radius`, `thirdperson_smoothing` | The same key without the prefix, in `GCAL:RegisterTPIKOptions`. Moved there automatically; options already registered for the animation win. |

`sound_volume` used to double as the sound level (default 75). It is now a 0-1 volume; values above 1 warn and are used as `sound_level`.

**Removed** (ignored and stripped from the data; do this instead):

| Field (and spellings) | Replacement |
| :-------------------- | :---------- |
| `on_cycle` (`oncycle`, `OnCycle`) | Poll `GCAL:GetCycle(trackID)` from a `Think` hook. |
| `delay_start` (`delaystart`) | `timer.Simple(delay, function() GCAL:Play(name) end)` |
| `play_condition` (`playcondition`, `condition`) | Check your condition before calling `GCAL:Play`, or return `false` from `VManipPrePlayAnim`. |
| `screen_shake` (`screenshake`) | Call `util.ScreenShake` from `on_start`. |
| `blend_mode` (`blendmode`) | None. Only `"normal"` was ever implemented. |
| `disable_pred` | None. It never had an effect. |
| `viewmodel_fov` (`vm_fov`, `fov`) | Change the FOV from your own `CalcView` hook, scaled by `1 - GCAL:GetLerp(trackID)`. |
| `viewmodel_offset` (`vm_offset`) | Offset the viewmodel from your own `CalcViewModelView` hook. |

Because removed names are stripped, don't use `condition` or `fov` as custom fields of your own on animation data.

### TPIK options

| Key | Status |
| :-- | :----- |
| `thirdperson_model`, `thirdperson_model_bone`, `thirdperson_model_max_distance`, `thirdperson_hide_materials`, `thirdperson_keep_materials`, `thirdperson_target_radius`, `thirdperson_smoothing` | Renamed to the key without the `thirdperson_` prefix. |
| `ignore_bones` | Renamed to `lock_bones` (both keep the bone at the player's pose). List entries are merged. |
| `blend_strength` | Removed. Use `blend_weight` on the animation. |
| `blend_curve` | Removed. Use `lerp_curve` or `easing_in` / `easing_out` on the animation. |
| `distance_fade`, `fade_start`, `fade_end` | Removed. Remote players already stop rendering past 2000 units. |
| `pole_source`, `pole_native` | Removed. The current IK solver takes the elbow direction from the animation (falling back to the player's pose); there is no pole option. |
| `model_skin`, `model_bodygroups`, `model_material`, `render_mode`, `render_fx`, `offset_relative_to`, `offset_space`, `angular_offset_x/y/z`, `update_rate`, `interpolate`, `force_update` | Removed. They were accepted but never implemented. Use the animation's `model_skin` / `model_bodygroups`, which the clone copies. |

---

## 16. API index

Every public `GCAL` function, by realm. Methods use `:`; `GCAL.Lerp.*`, `GCAL.GetTrackBlendFactor` and `GCAL.Menu.*` use `.`.

| Function | Realm | Section |
| :------- | :---- | :------ |
| `RegisterAnim`, `RegisterHandAnim`, `RegisterSecondHandAnim`, `RegisterRightHandAnim`, `RegisterBothHandsAnim` | shared | [3](#3-registering-animations) |
| `NormalizeHand`, `GetHandBones`, `GetHandTrack`, `PrepareAnimData`, `NormalizeGunMode` | shared | [3](#3-registering-animations), [5](#advanced) |
| `RegisterTPIKOptions`, `GetTPIKOptions` | shared | [7](#7-thirdperson-tpik) |
| `Play(name, trackID)`, `StopTrack(trackID, keepQueue)`, `StopAllTracks()` | client | [4](#4-playback-and-tracks) |
| `Play(name, trackID, recipients)`, `StopTrack(trackID, recipients)`, `StopAllTracks(recipients)` | server | [10](#10-multiplayer-and-networking) |
| `PlayHand`, `PlaySecondHand` | shared | [4](#4-playback-and-tracks) |
| `QueueAnim`, `QuitHolding`, `PlaySegment` | client | [4](#4-playback-and-tracks) |
| `GetAnim`, `GetAnimationNames`, `GetTrack`, `GetActiveTrackIDs`, `IsTrackActive`, `GetCurrentAnim`, `GetCycle`, `SetCycle`, `GetLerp`, `IsLooping`, `GetTrackDuration`, `IsSegmented`, `GetCurrentSegment`, `GetSegmentCount`, `IsPreventQuit`, `IsCodeBlocked`, `GetCodeBlockers`, `GetGestureModel`, `GetCamModel`, `GetTPIKModel`, `GetAllGestureModels` | shared | [5](#5-runtime-query-api) |
| `GetGunMode`, `IsThirdPersonEnabled`, `IsAnimEnabled`, `IsAnimSuppressed`, `IsAnimTPIKEnabled`, `GetAnimSoundOverride` | client | [5](#5-runtime-query-api) |
| `GetAnimationAdjustmentValue`, `SetAnimationAdjustmentValue`, `ClearAnimationAdjustment`, `GetAnimationAdjustment`, `ApplyAnimationAdjustment`, `GetTPIKAdjustment`, `GetTPIKOptionAdd`, `AnimationAdjustmentCookieKey` | client | [5](#animation-adjustments) |
| `RegisterCamBoneHandler`, `RemoveCamBoneHandler`, `ComputeCamBoneView` | shared | [8](#8-camera-bone-cambone) |
| `RegisterWeaponBaseStrategy`, `GetWeaponBaseStrategy`, `GetThirdPersonRenderMethod`, `BuildWeaponRenderContext`, `ResolveArmTarget`, `FindArmTarget` | client | [9](#9-weapon-base-strategies), [5](#advanced) |
| `WarnDeprecated`, `AddDebugEvent` | shared | [5](#advanced) |
| `GCAL.Lerp.<Name>`, `GCAL.Lerp.Get` | shared | [3](#3-registering-animations) |
| `GCAL.GetTrackBlendFactor`, `GCAL.Menu.OpenFrame`, `GCAL.Menu.Refresh` | client | [5](#advanced) |
| `RegisterDynaBaseSource`, `RegisterDynaBaseMount`, `IsDynaBaseAvailable` | shared | [14](#dynabase) |
| `RegisterConflictingWorkshopAddon` | client | [14](#registering-conflicting-workshop-addons) |

Tables you may read: `GCAL.Anims`, `GCAL.ActiveTracks`, `GCAL.QueuedAnims`, `GCAL.TPIKOptions`, `GCAL.GROUPS`, `GCAL.WeaponBaseStrategies`, `GCAL.CamBoneHandlers`, `GCAL.ImportedFiles` (imported `vmanip/anims` paths), `GCAL.DebugEvents`, `GCAL.MPRemoteTracks` (client, `{ [ply] = { [trackID] = track } }`). Everything else on `GCAL` (`MPInternal`, `InstallTPIK`, `Legs`, `DynaBase`, `CurrentRegistrationSource`, ...) is internal and may change.

---

If you're seeking help, please use the discussions on addon page, Happy coding! :3
