# Notifications

YAHK can show **notification cards** on the kiosk — a doorbell press, a laundry
cycle finishing, an "someone's at the gate" alert. Unlike most of this wiki,
notifications are pushed *into* YAHK (usually from Home Assistant) rather than
configured on the device. Each one surfaces as a card on the kiosk's **bottom
deck**, with an arrival chime and a coloured source chip.

There are exactly **two ways to send** a notification, and both accept the same
payload:

- **MQTT** — publish JSON to the kiosk's `.../notify` topic. Best if you already
  run **[[Home Assistant Device (MQTT)]]** (YAHK needs to be connected to your
  broker for this).
- **HTTP** — `POST` to the kiosk's local API. The fallback when you don't have
  an MQTT broker.

## Quick start: Home Assistant Blueprints

If you use **MQTT**, you don't have to write YAML by hand. Import one of YAHK's
Home Assistant Blueprints, pick your sensors/cameras and paste your kiosk's
**Device ID** from **Settings → MQTT** (comma-separate multiple IDs to notify
several kiosks at once):

| Blueprint | Best for | Import |
| --- | --- | --- |
| **Doorbell Call & Person Alert** ([`doorbell_call.yaml`](https://github.com/chrisuthe/yahk/blob/main/blueprints/automation/yahk/doorbell_call.yaml)) | Rings Android kiosks into the full-screen live video + two-way Talk call view on doorbell press, updates with person detection, and auto-clears when the visitor leaves. | [![Open your Home Assistant instance and show the blueprint import dialog with a specific blueprint pre-filled.](https://my.home-assistant.io/badges/blueprint_import.svg)](https://my.home-assistant.io/redirect/blueprint_import/?blueprint_url=https%3A%2F%2Fgithub.com%2Fchrisuthe%2Fyahk%2Fblob%2Fmain%2Fblueprints%2Fautomation%2Fyahk%2Fdoorbell_call.yaml) |
| **Camera Motion / Person Alert** ([`camera_alert.yaml`](https://github.com/chrisuthe/yahk/blob/main/blueprints/automation/yahk/camera_alert.yaml)) | Refreshing snapshot card for driveway, porch, or yard cameras with tap-to-live-feed and auto-clear. | [![Open your Home Assistant instance and show the blueprint import dialog with a specific blueprint pre-filled.](https://my.home-assistant.io/badges/blueprint_import.svg)](https://my.home-assistant.io/redirect/blueprint_import/?blueprint_url=https%3A%2F%2Fgithub.com%2Fchrisuthe%2Fyahk%2Fblob%2Fmain%2Fblueprints%2Fautomation%2Fyahk%2Fcamera_alert.yaml) |
| **Entity State Notification** ([`state_notification.yaml`](https://github.com/chrisuthe/yahk/blob/main/blueprints/automation/yahk/state_notification.yaml)) | Appliance finished, garage door left open, leak alerts, etc. — with optional auto-clear when the entity resets. | [![Open your Home Assistant instance and show the blueprint import dialog with a specific blueprint pre-filled.](https://my.home-assistant.io/badges/blueprint_import.svg)](https://my.home-assistant.io/redirect/blueprint_import/?blueprint_url=https%3A%2F%2Fgithub.com%2Fchrisuthe%2Fyahk%2Fblob%2Fmain%2Fblueprints%2Fautomation%2Fyahk%2Fstate_notification.yaml) |

## Send over MQTT

Publish a JSON payload to:

```
yahk/<device-id>/notify
```

`<device-id>` is the kiosk's MQTT device ID (see
[Finding your device ID and address](#finding-your-device-id-and-address) below).
From Home Assistant there are two ways to publish to it.

### 1. The `notify.mqtt` entity (HA 2024.5+)

The simplest path: define an MQTT notify entity whose command topic is YAHK's
notify topic. This sends a **message-only** card (the message becomes the card's
heading; you don't get title/priority/sticky control this way):

```yaml
mqtt:
  - notify:
      name: YAHK
      command_topic: "yahk/<device-id>/notify"
      command_template: '{"message": {{ value | to_json }}}'
```

Then call it like any notifier — e.g. `action: notify.yahk` with
`data.message: "Someone's at the door"`.

### 2. The `mqtt.publish` action (full control)

Publish the JSON yourself when you want a title, priority, or stickiness — e.g.
from an automation:

```yaml
action: mqtt.publish
data:
  topic: "yahk/<device-id>/notify"
  payload: >-
    {"title": "Laundry", "message": "Cycle finished",
     "priority": "info", "sticky": false}
```

## Send over HTTP

If you don't run an MQTT broker, `POST` the same JSON to the kiosk's local API on
port **8090**:

```
POST http://<yahk-ip>:8090/api/notify
```

Like every `/api/*` endpoint, this needs the kiosk's **API key** as a bearer
token (`Authorization: Bearer <key>`). The key is generated on first run — see
*"The API key (for scripts)"* on **[[The Web Portal]]** for how to read it.

A Home Assistant `rest_command` is the tidy way to wire it up:

```yaml
rest_command:
  yahk_notify:
    url: "http://192.168.1.50:8090/api/notify"
    method: POST
    headers:
      authorization: "Bearer YOUR_API_KEY"
      content-type: "application/json"
    payload: '{"title": "{{ title }}", "message": "{{ message }}", "priority": "{{ priority | default(''info'') }}"}'
```

Then call `action: rest_command.yahk_notify` with `data` for `title`,
`message`, and `priority`. A successful post returns `{"status": "ok", ...}`; a
payload with neither a title nor a message is rejected with a `400`.

## Finding your device ID and address

Both paths need to know *which* kiosk to reach:

- **`<device-id>` (for MQTT)** — shown as **Device ID** in the **MQTT** panel,
  on the kiosk and in the portal. On a Pi it's the hostname, lowercased, with
  anything that isn't a letter, digit, or underscore replaced by `_` — a Pi
  named `YAHK-Kitchen` becomes `yahk_kitchen`. On an Android tablet it's a
  generated ID like `yahk_3f9a1c07`. It's fixed the first time you set a broker
  URL, so renaming the device later doesn't change it. All the YAHK
  device's MQTT topics in Home Assistant start with `yahk/<device-id>/`.
- **`<yahk-ip>:8090` (for HTTP)** — the kiosk's IP and portal port. The
  **[[Network|Network & System]]** panel on the kiosk shows the exact address
  (prefer the numeric IP, e.g. `192.168.1.50`, over `yahk.local`).

## Payload fields

Every field is optional **except** that you must send at least one of `title` or
`message`. Both delivery paths share this schema:

| Field | Values / default | What it does |
| --- | --- | --- |
| `title` | string | The card's heading. If omitted, the `message` is promoted to the heading (a message-only card). |
| `message` | string (alias `body`) | The card's body text. One of `title`/`message` is required. |
| `priority` | `alert` \| `info` — default `info` | Sets the accent colour, the chime, and the default stickiness. |
| `sticky` | `true` \| `false` — default: sticky for `alert`, transient for `info` | Whether the card stays until dismissed, or auto-dismisses after 6 seconds. |
| `source` | `frigate` \| `unifi` \| `ha` \| `push` \| `timer` — default `ha` | Drives the source chip. `protect` is accepted for `unifi`, and `home_assistant` for `ha`. An unknown value counts as `ha`. |
| `source_label` | string | Overrides the chip text (default derived from `source`, e.g. `HOME ASST`). |
| `muted` | `true` \| `false` — default `false` | Arrives with no chime. Rarely set — muting is normally a per-card toggle on the kiosk. |
| `image` | path or URL | Picture for the card — see [Pictures and camera cards](#pictures-and-camera-cards). |
| `image_refresh` | seconds | Re-fetch `image` at this interval. Omit it to fetch once. Values under 1 count as 1. |
| `camera` | string | Frigate camera name. Tapping the card opens that camera's live feed. |
| `tag` | string | Stable identity. Sending the same `tag` again updates the existing card instead of adding one. |
| `clear` | `true` | With `tag`: closes that card. No title or message needed. |
| `timeout` | seconds | Closes the card this long after its last update. Takes precedence over `sticky`. A card with `image_refresh` and no `timeout` gets 10 minutes. |
| `ring` | `true` | A doorbell press. With `camera`, an Android YAHK opens the [doorbell call view](#doorbell-call-view-android) straight away, and shows the card even if it was dismissed. Ignored without `camera`, and everywhere except Android. |

## Pictures and camera cards

Any notification can carry a picture from Home Assistant, which is how a camera
alert shows who's at the door:

```json
{"tag": "front_door",
 "title": "Person Detected at Front Door",
 "image": "/api/camera_proxy/camera.front_door",
 "image_refresh": 3,
 "camera": "front_door",
 "source": "frigate",
 "timeout": 180}
```

**The picture.** A path starting with `/` is read from your Home Assistant, using
the URL and token YAHK already has. So `/api/camera_proxy/<camera entity>` works
for any camera in Home Assistant, whatever NVR is behind it. A full `http` or
`https` URL also works. YAHK only sends your token to your Home Assistant's own
address, so a picture hosted anywhere else must be readable without one. If a
refresh fails, the last good picture stays up. If no picture ever loads, you get a
normal text card.

**The live feed.** `camera` is the name of a camera in **Frigate**, which must be
set up in YAHK. Tapping the card fills the screen with its latest picture straight
away, and live video takes over once it's playing. Tap again to return to what was
showing. The feed also closes by itself after 5 minutes, or if the camera stops
sending video. It keeps running if the card closes behind it.

**One card per visit.** Re-send the same `tag` while the person is there and the
card updates in place, with no second chime. Each message restarts `timeout`, so the
card has no time limit while the messages keep coming, and it still closes if they
stop. Send `{"tag": "...", "clear": true}` when the person has gone.

If you dismiss a tagged card that has a `timeout`, YAHK ignores further updates for
that tag until `clear` arrives or `timeout` passes with no update, so a repeat message
can't bring it back. The next detection after that is a new card with a new chime.
Each update replaces the whole card, so send every field each time.

### Example automation

Replace the sensor, camera and device ID with your own. Your person sensor's name
depends on your camera integration.

```yaml
alias: Doorbell person → kitchen YAHK
mode: queued
triggers:
  - trigger: state
    entity_id: binary_sensor.YOUR_PERSON_SENSOR
    to: "on"
    id: seen
  - trigger: state
    entity_id: binary_sensor.YOUR_PERSON_SENSOR
    to: "off"
    for: "00:00:30"
    id: gone
  - trigger: time_pattern
    minutes: "/1"
    id: heartbeat
conditions:
  - condition: template
    value_template: >-
      {{ trigger.id != 'heartbeat'
         or is_state('binary_sensor.YOUR_PERSON_SENSOR', 'on') }}
actions:
  - action: mqtt.publish
    data:
      topic: "yahk/<device-id>/notify"
      payload: >-
        {% if trigger.id == 'gone' %}
        {{ {"tag": "front_door", "clear": true} | to_json }}
        {% else %}
        {{ {"tag": "front_door",
            "title": "Person Detected at Front Door",
            "image": "/api/camera_proxy/camera.front_door",
            "image_refresh": 3,
            "camera": "front_door",
            "source": "frigate",
            "timeout": 180} | to_json }}
        {% endif %}
```

The card closes about 30 seconds after the person leaves.

## Doorbell call view (Android)

On an [[Android Tablet]], a doorbell press can open the doorbell's live video
**with its sound**, so whoever is in the room hears the visitor at once and can
answer without going for a phone. Add `"ring": true` and the `camera` to the
message your automation sends when the button is pressed:

```json
{"tag": "front_doorbell",
 "title": "Doorbell rang at Front Door",
 "image": "/api/camera_proxy/camera.frontdoorbell",
 "image_refresh": 3,
 "camera": "FrontDoorbell",
 "source": "frigate",
 "timeout": 180,
 "ring": true}
```

Send `ring` once per press, on the visitor sensor turning on. Don't repeat it in a
heartbeat: every `ring` counts as a new press. It can share its `tag` with your
person-detected card, which it then updates.

**What you see.** The view fills the screen with the live video and the camera's
name, and plays the doorbell's sound from the tablet's speaker at the media volume.
It turns the screen on and brings YAHK to the front if another app is open,
which needs **Display over other apps** for YAHK. Without that, you get the card
and a system notification, and no sound plays until you open YAHK.

- **Talk** turns the tablet's microphone on and sends it to the doorbell. Tap it
  again to stop. The doorbell keeps playing while you talk. The microphone is
  never on unless Talk is.
- **Hang up** closes the view and turns the microphone off. A tap on the video
  does not close it.

**While the view is open**, YAHK's own music and casts are muted, and so are the
voice satellite's replies and announcements. The satellite also stops listening for
its wake word, so the doorbell can't wake it. Both come
back when the view closes. Talk works even when the satellite's microphone is
muted, because tapping it is a choice made by someone in the room; the mute setting
doesn't change.

**When it closes.** If nobody tapped Talk, it closes after the message's `timeout`
(3 minutes without one), or when a `clear` for its `tag` arrives. Once Talk has been
used, it stays up to 5 minutes from when it opened, and a `clear` no longer closes
it. It also closes when YAHK leaves the screen. A press on another doorbell
replaces the view, unless you're talking.

**Requirements.** The camera must be a **Frigate** camera whose go2rtc stream has
the same name, and go2rtc must be reachable from the tablet on ports `1984` (its
API) and `8555` (WebRTC). Talk also needs the doorbell's two-way audio set up in
go2rtc (a backchannel source); without it, Talk shows **Talk unavailable** and the
view keeps listening. If the live connection can't be made within 5 seconds, YAHK
falls back to the ordinary listen-only feed and shows **Talk unavailable**.

An example Frigate `go2rtc:` config for a Reolink / ONVIF doorbell with two-way
audio:

```yaml
go2rtc:
  streams:
    FrontDoorbell:
      - rtsp://user:pass@192.168.1.40:554/h264Preview_01_main
      - ffmpeg:FrontDoorbell#audio=opus  # browser/WebRTC-friendly audio
      - rtsp://user:pass@192.168.1.40:554/h264Preview_01_sub#backchannel=1
```

> Make sure your Frigate container exposes `1984:1984` (go2rtc API) and
> `8555:8555` (TCP + UDP for WebRTC), and that the stream name (`FrontDoorbell`)
> matches the `camera` field in your notification or blueprint.

On the Pi, `ring` changes nothing: the card works as described above, and
tapping it opens the listen-only feed.

## On the kiosk

When a notification arrives:

- **Bottom deck** — cards stack along the bottom edge of the screen, newest
  nearest your hand.
- **Arrival chime** — an `alert` plays the **Ember Alert** (an urgent triple
  beep); an `info` plays the **Soft Ping** (a single gentle tone).
- **Night mode silences the chime** — while the display is in night mode
  (**[[Display & Night Mode]]**) cards still appear, but arrive silently. A
  `muted` card is likewise silent.
- **Sticky vs transient** — a sticky card stays until you dismiss it; a transient
  card auto-dismisses after **6 seconds**. `alert` defaults to sticky, `info` to
  transient (override with the `sticky` field).
- **Dismiss** — tap a card's **✕**, or swipe it up.
- **Mute** — each card has a **Mute** / **Unmute** button that silences its
  chime.
- **Source chip** — each card shows an uppercase chip for its source:
  `FRIGATE`, `PROTECT`, `HOME ASST`, `PUSH`, or `TIMER` (or your `source_label`).

## Troubleshooting

- **No card appears** — for MQTT, check the topic's `<device-id>` matches the
  **Device ID** in the kiosk's MQTT panel, and that the panel shows YAHK as
  connected; for HTTP,
  check the `<yahk-ip>:8090` address and that the `Authorization: Bearer` key
  is correct (a wrong key returns `401`). Confirm your payload has a `title` or
  `message`.
- **Card appears but no sound** — the kiosk is likely in **night mode** (chimes
  are suppressed), or the payload set `muted: true`. On an Android tablet, also
  check the media volume.

## On Android

Cards and chimes behave the same on an [[Android Tablet]], over MQTT or HTTP. The
chime plays on the tablet's media volume, over any music rather than pausing it.
Use the tablet's IP address for HTTP —
`yahk.local` doesn't reach a tablet.

See [[Troubleshooting & FAQ]] for more.
