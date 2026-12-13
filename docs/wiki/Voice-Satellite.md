# Voice Satellite

YAHK works with **Home Assistant Assist**. It shows a **voice-activity pill** while you're
talking to Assist and lets you mute the microphone from the kiosk. How the listening itself
happens depends on the platform:

- **Raspberry Pi** — a separate voice service on the Pi is the Assist satellite. YAHK
  follows its state and drives its mute switch.
- **Android tablet** — YAHK **is** the satellite. It listens for the wake word itself and
  Home Assistant adds the tablet as a voice device.

Both need your [[Home Assistant connection|Home Assistant Controls]].

## Settings (both platforms)

The **Voice** panel (a *Device* panel in Settings and the [[web portal|The Web Portal]]) has:

- **Microphone** *(on the kiosk)* / **Mute microphone** *(in the portal)* — mute or unmute
  the mic. Muting disables the wake word. On the kiosk you get a brief "Microphone muted /
  unmuted" confirmation.
- **Show voice feedback** — show the floating voice pill during an interaction (on by
  default).

The satellite entity the pill follows is the **Voice Assistant Satellite** picker on the
**[[Home Assistant|Home Assistant Controls]]** panel. Leave it blank to **auto-detect** — YAHK
finds the satellite whose MAC address matches the kiosk. That's fine for one kiosk; pick the
entity explicitly if auto-detect picks the wrong one.

## On the Raspberry Pi

The Pi setup script installs **Linux Voice Assistant**, which runs alongside YAHK with the
`okay_nabu` ("Okay Nabu") wake word. Home Assistant discovers it as an ESPHome device named
after the Pi's hostname, such as `yahk-3f9a` — add it under **Settings → Devices & services**. YAHK itself doesn't listen; it mirrors that
satellite.

- **Muting is on-device only on the Pi.** The kiosk's **Microphone** toggle flips the
  satellite's Mute switch in Home Assistant. The portal's **Mute microphone** checkbox only
  saves the setting — it doesn't reach the satellite.

## On an Android tablet

On a tablet, YAHK runs a voice satellite inside the app. Turn it on in the **Voice** panel;
an extra **Voice satellite** group appears there (and in the portal) only on Android:

| Setting | Default | What it does |
| --- | --- | --- |
| **Voice satellite** | Off | Run the satellite on this tablet. The first time, Android asks for the **microphone** and **notification** permissions. |
| **Satellite name** | `yahk-` + last 4 digits of the MAC | The name Home Assistant shows for the satellite, such as `yahk-4d5e`. Each tablet gets its own, so several never share a name. Changing it keeps the same Home Assistant device, which is matched by MAC. |
| **Wake word** | Okay Nabu | The wake word to listen for. The tablet ships **Okay Nabu** and **Hey Jarvis**. |
| **Second wake word** | None | Optionally listen for both. |
| **Wake word sensitivity** | Slightly sensitive | *Slightly*, *Moderately* or *Very sensitive*. Higher catches more and false-wakes more. |
| **Wake sound** | On | Chime when the wake word is heard. |
| **Audio source (advanced)** | Voice recognition | Which Android microphone input to use: *Voice recognition*, *Microphone*, *Voice communication* or *Unprocessed*. Change it only if the wake word is unreliable. |

Below the settings, read-only rows show the **Satellite MAC** (generated the first time you
turn the satellite on — it's how Home Assistant recognises the tablet), the **Home Assistant**
connection state, and the **Last health event**.

### Add it to Home Assistant

With the satellite on, Home Assistant discovers it as an **ESPHome** device. Add it under
**Settings → Devices & services**, then pick its Assist pipeline as you would for any voice
satellite. You don't need to choose the satellite entity in YAHK — auto-detect matches the
tablet's own satellite.

### What it does

- **Wake word and Assist** — the four states (idle, listening, thinking, responding) show in
  the voice pill.
- **Home Assistant Next-generation voice (Labs)** — YAHK's Android satellite advertises ESPHome
  `WAKE_WORD_AUDIO` support, keeping a rolling 1.5-second PCM pre-roll buffer and streaming wake-word
  audio plus probability metadata to Home Assistant for server-side secondary wake-word verification.
  Ducking and the Listening state wait for server confirmation, and false triggers are silently
  dropped without chiming or interrupting playback. *(Requires HA Labs → Next-generation voice and
  supported wake words such as `okay_nabu`, `hey_jarvis`, or `hey_mycroft`.)*
- **Mute** — from the Home screen's floating mic button, Menu 1, the portal, or Home Assistant's
  mute switch; all stay in step. When muted on other screens, a tappable red **Muted** pill appears
  next to the page dots so you can unmute with one tap. Unlike the Pi, the portal checkbox works
  here.
- **Announcements** — Home Assistant announcements play on the tablet.
- **Volume** — the satellite's volume is set from Home Assistant.
- **Audio steps aside while you talk** — a cast playing on YAHK turns down while the
  satellite listens and responds, and the [[Sendspin|Multi-Room Audio (Sendspin)]] player
  mutes on this tablet only (other rooms in the group keep playing).
- **Voice timers** — a timer you set through Assist on this satellite appears in YAHK's
  timer screen and rings on the tablet. Because YAHK's own timer sounds don't play on
  Android yet, local timers ring through the satellite too while it's on. See
  [[Alarms & Timers]].

Wake word, sensitivity and volume changes made from Home Assistant are saved back into
YAHK's settings.

Android shows an ongoing notification while the satellite runs; that's what keeps it
listening.

## Troubleshooting

- **Wake word doesn't respond** — check the mic isn't muted, and on the Pi that the satellite
  entity is correct (or that auto-detect found the right one).
- **Android: the first word gets cut off** — on some tablets the microphone hears the wake
  sound. Turn **Wake sound** off.
- **Android: false wakes** — lower **Wake word sensitivity**.
- **Android: not discovered by Home Assistant** — check **Voice satellite** is on and the
  **Home Assistant** row; the tablet and Home Assistant must be on the same network.
- **No pill appears** — make sure **Show voice feedback** is on. See [[Troubleshooting & FAQ]].
