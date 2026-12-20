# Running activities on Hearth Home

**Date:** 2026-12-20

**Status:** Proposed for design review. No app or configuration changes.

Show **Washer · Running** on the photo, not a notification asking someone
to dismiss it. Use one quiet row on Home, fed by Home Assistant (HA) binary
sensors. A person can hide one load on this display. Only the source says
when the load is over.

## One row, four moments

These are mockups using the [existing Home photo and player](../screenshots/home.png),
not captures of a working feature. The same row stays put across idle and touch.

**Idle, 1184 × 864.** The washer starts. The photo keeps rotating. No entrance
animation, sound, wake, countdown or change to the idle deadline.

![Washer running below the microphone, with the photo and clock dominant](activity-status/idle.jpg)

**Active Home, 1184 × 864.** The dryer joins it. Music, photo navigation,
the tea timer, chore, appointment and weather are still available.

![Washer and dryer beside each other below Now Playing, above the Home glances](activity-status/home.jpg)

**After tapping the washer's ×, 864 × 1184.** The dryer moves left. Neither
machine receives a command. Rotating the panel doesn't restore the washer.

![Only Dryer remains on portrait Home, with the same media and glances](activity-status/hidden.jpg)

**Five running, 800 × 1280.** A long name yields space to the state and
the hide target. Tap **+3** to reach the other three.

![Basement washing machine truncated alongside Dryer and a plus-three button on a bright photo](activity-status/crowded.jpg)

### Placement and interaction

In [HubShell](../../lib/app/hub_shell.dart), idle returns the PageView to
Home. `AmbientScreen` supplies photos behind *all* pages. Put the row once
inside [HomeScreen](../../lib/screens/home/home_screen.dart)'s `ClassicThemeScope`,
not on the carousel or in a shell overlay. Keep state above the page lifetime;
only the row watches the visible list. Off Home, no row or hit targets.

- At default scale start 24 logical pixels from the left, at y=136, below
  the mic, 80-pixel swipe strip and top-right player. Reserve the player
  band even in silence. Use actual layout constraints: move down if the
  player grows, leaving 12 pixels clear. Stay above the central chevrons
  and the bottom column (including extra People rows). Never push those
  controls down. If even a count button cannot fit safely, omit the row.
- One 64-high line, 10 between chips. Appliance glyph, white 21 semibold
  name, mint 16 **Running**, trailing ×. The word carries the state without
  color or motion. Give the chips and **+N** the same near-black backing
  as the chore and calendar bars (63% opacity in these mockups). Keep text,
  icons and × fully opaque, with a dark shadow for contrast on bright photos.
- Use settings order, never last-update order. Show up to two unhidden
  activities, then a 72-wide **+N** counting only the remainder. Ellipsize
  the name at 180 pixels; each chip needs at most 290. Worst case:
  `2 × 290 + 2 × 10 + 72 = 672` versus 1136, 816 and 752 usable pixels
  respectively. The renders keep y=136–200 free of other controls at all
  three sizes. At larger text scales measure again, grow height, then
  reduce to one plus count or just the total rather than shrink touch targets.
- Tap the name or count for an anchored, vertically scrollable Home list
  of all visible activities with wrapping full names and individual ×
  buttons. Keep it inside the safe area between header and bottom content;
  close on outside tap, idle, leaving Home or interruption. No bulk hide.
  Each × has a separate 48 × 48 minimum target and accessible name
  “Hide Washer for this cycle” using the full label. Use a tap, not a
  swipe competing with paging. A deliberate touch counts as ordinary
  user activity; a state change never does.
- On hide or clear, promote the next item. At zero, remove row, gap,
  list and hit testing. No “finished” card. Suppress the whole treatment
  during night mode, sunrise, open menus, voice feedback, a nonempty
  notification deck (including fired timers), pushed screens and full-screen
  camera, cast, Live TV, doorbell or alarm views. Keep processing source
  changes underneath; restore only current items when Home is clear.

## Why watch HA instead of pushing notifications?

**Push** is attractive when an automation already knows the exact load ID
or no HA entity exists. Today MQTT `yahk/<clientId>/notify` and
`POST /api/notify` share the [notification ingest path](../../lib/services/notification_service.dart).
For example, send `{"tag":"washer-42","message":"Washer running","sticky":true}`,
repeat with that tag, then send `{"tag":"washer-42","clear":true}`.
Use a distinct tag such as `dryer-9` for the other machine. These are **deck
messages today**, not instructions for enabling this proposal.

As in the [image-card design](2026-10-30-notification-images-design.md),
[YahkNotification](../../lib/models/yahk_notification.dart) gives a tag
a stable card ID. In-place updates avoid a new chime, but even a muted
sticky card makes the [deck](../../lib/widgets/notification_deck_overlay.dart)
nonempty and schedules `onWake`. Dismissal memory is an in-process timer
only when a timeout exists; clear forgets it. A plain sticky resend can
therefore return, and a timeout is not a cycle boundary.

A separate silent push path would need each sender to supply unique cycle
IDs, ordered updates and clears, plus replay or reconciliation after lost
messages or reboot. An HTTP success isn't a later snapshot; retaining just
the last MQTT message on a shared topic can't restore both loads. Push gives
the automation author control, but also makes them responsible for recovery.

**Choose HA rules for v1.** With HA connected, the household picks entities,
names and order on each Hearth without maintaining per-display automations.
HA supplies current truth after an outage, even if nobody repeated a start.
The cost is requiring a reliable running signal and accepting that a snapshot
can't explain every offline transition. Don't combine sources, change ordinary
cards, infer power thresholds, send appliance commands, estimate finish times
or maintain history in v1.

## Proposed contract

Add an opt-in Activities section to HA settings on device and portal, initially
empty. Store ordered rules in `HubConfig`: immutable local ID, unique
`binary_sensor.*` entity ID, trimmed nonempty display name and icon
(`washer`, `dryer` or generic activity). Example selections:

| Entity | Name | Icon |
| --- | --- | --- |
| `binary_sensor.washer_running` | Washer | washer |
| `binary_sensor.dryer_running` | Dryer | dryer |

Require literal HA `on` for the whole load, including pauses, and `off`
between loads. For a machine exposing stages or noisy wattage, first create
a stable running helper in HA. Even a brief genuine `off` counts as an end.
Never use friendly names, changing attributes or elapsed time as identity.

An app-scoped Riverpod service tracks one open cycle per rule. A cycle is
the interval from first confirmed `on` through the next confirmed `off`.
Allocate a local generation when opening. Key hide actions by rule and
generation so a delayed tap cannot hide a replacement load.

| Input | Result for that rule |
| --- | --- |
| `on`, no open cycle | Open and show once. |
| `on`, cycle open | Keep generation and hide flag, even after hours of attribute updates. |
| Local × on current generation | Persist hidden and remove only this chip. No HA write. |
| `off` from event or fresh snapshot | Close, erase suppression and remove chip if present. Repeated clears do nothing. |
| Missing, removed, malformed, `unknown`, `unavailable` or disconnected | Withdraw unverified status; retain open generation and suppression. Never infer `off`. |

For example, washer `on` at 08:00 and 120 minute-by-minute reports still
mean one washer at 10:00. Dryer `on` adds one neighbor. Hide washer; its
next report changes nothing. Dryer `off` leaves bare Home. Washer `off`
silently retires its hidden generation; its next `on` shows a fresh washer
without intervention.

### Recovery and limits

Persist just open rule IDs, generations and hidden flags in a small local
app-support record, separate from settings. Serialize transitions and
atomically replace the record before acknowledging a hide; on failure
leave the action available and report the save failure to the person.
Rename/reorder keeps identity. Removing or rebinding a rule or replacing
the HA installation discards its old record. Restore before processing
events, but never display persisted activity without fresh confirmation.

[HomeAssistantService](../../lib/services/home_assistant_service.dart)
already subscribes to `state_changed` and requests `get_states` after auth.
Its cache merges results and ignores null `new_state`; neither cache presence
nor authentication proves freshness. The following are **new requirements**:

1. Expose snapshot completion with the IDs actually returned, removals and
   connection generation. On boot, reconnect or rule addition, wait for a
   successful snapshot; discard old-session replies. Buffer subscribed events
   while fetching. For each rule process buffered transitions and snapshot
   in HA `last_updated` order, deduplicate equal observations and publish
   only the reconciled result. Reject older reports thereafter. On conflicting
   equal timestamps withhold the item and resync rather than invent a clear.
   Treat absence as unverified, not a cached `on`.
2. Reconcile every five minutes while configured and connected, sharing one
   request across rules. On failure or 30-second request timeout withdraw
   unverified items and retry at the next interval or reconnect. A missed
   clear is repaired by the next successful `off` snapshot. A sensor stuck
   `on` remains running until corrected at source; no arbitrary expiry.
3. After restart or loss of data, `on` resumes the previous generation,
   hidden if previously hidden. If `off` and the next `on` both happened
   unseen, a hidden load may suppress the next one too. Prefer that to
   resurrecting a dismissed load. Only an observed `off` rearms the rule;
   a changed timestamp alone could reflect availability recovery.

## Verification for implementation

- Replay the two-machine trace with a fake clock and storage. Include stale
  taps, duplicate events, missed clears, null removal, absent snapshot IDs,
  snapshot/event races, failed saves, reconnect and process restart both
  sides of a clear. Verify the documented unseen-cycle limitation.
- Pump Home at all three sizes over white, black and busy photos, enlarged
  text, long names, multiple players and populated bottom glances. Check
  semantics, target bounds, overflow promotion and hide from the list.
  Swipe away, open menus, trigger a timer card and alarm, then enter night
  mode. Assert no stray hit targets and unchanged deck behavior.
- On kiosk hardware run a full load through idle and photo changes. Check
  legibility across the room, no sound, wake or idle reset on updates,
  and recovery after disconnecting HA and rebooting with a hidden load.
