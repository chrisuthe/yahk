# Installation

This page takes you from a **bare Raspberry Pi** to a **paired, running YAHK kiosk**.
The whole install is a single script — you don't build anything by hand.

> Installing on an **Android tablet** instead? See **[[Android Tablet]]** — it's an APK
> install, and Steps 3 and 4 below apply once it's running.

## What you need

- **Raspberry Pi 5** (2 GB or more)
- **MicroSD card** (8 GB+)
- A **display** — an 11" AMOLED, the official Raspberry Pi 7" touchscreen, or a generic
  HDMI monitor
- **Ethernet or WiFi**
- Another computer to flash the card and open the web portal

## Step 1 — Flash Raspberry Pi OS Lite

Download and flash **Raspberry Pi OS Lite (64-bit)** with the
[Raspberry Pi Imager](https://www.raspberrypi.com/software/).

In the Imager's **OS customisation** settings (the gear / "Edit Settings" button), set:

- **Enable SSH** — so you can connect remotely to run the setup script.
- **Set a username and password.**
- **Configure WiFi** — if you're not using ethernet.
- **Set the locale / timezone** if you like (you can also set the timezone later from YAHK).

Flash the card, put it in the Pi, connect the display, and power it on.

## Step 2 — Run the setup script

SSH into the Pi and run:

```bash
curl -sL https://raw.githubusercontent.com/chrisuthe/yahk/main/scripts/setup-pi.sh | sudo bash
```

> **`sudo` is required** — the script installs system packages and creates systemd
> services.

The script does everything automatically:

- **Installs dependencies** — Mesa/DRM graphics, GStreamer, WPE WebKit, PipeWire audio,
  NetworkManager, Avahi (mDNS), and build tools.
- **Creates a dedicated `yahk` user** with the right groups (video, input, render,
  audio, netdev) so the kiosk runs unprivileged.
- **Builds flutter-pi** from the [YAHK fork](https://github.com/chrisuthe/flutter-pi-hearth/tree/hearth)
  (patched for a live video pipeline).
- **Downloads the latest app bundle** from GitHub Releases into `/opt/yahk/bundle`.
- **Gives the Pi its own hostname** — `yahk-` and the last four hex digits of its serial
  number, such as `yahk-3f9a` — and publishes it as `yahk-3f9a.local` over mDNS. See
  [Choosing the name](#choosing-the-name) below.
- **Installs systemd services** — the kiosk (`yahk.service`), a daily/boot
  **updater**, and a **rollback** service that reverts to the previous bundle if the app
  fails to start repeatedly.
- **Installs the launcher** (`/usr/local/bin/yahk-launch`) that `yahk.service` starts
  flutter-pi through, so the [[screen orientation|Display & Night Mode]] you pick is applied
  at startup.

When it finishes, the kiosk starts on its own.

> This same command **also updates** an existing install — re-run it any time. See
> [[Updating]].

### Choosing the name

Each Pi gets a name of its own, so two kiosks on one network never fight over the same
address. The script decides it like this:

- A Pi still on a **stock name** — `raspberrypi`, or the `yahk` / `hearth` that older YAHK
  installs used — is renamed to `yahk-xxxx`, from its serial number. The same Pi always
  gets the same name, so re-running the script never changes it again.
- A name you chose yourself, for example in Raspberry Pi Imager, is **kept**.
- To pick the name now, pass `YAHK_HOSTNAME`:

  ```bash
  curl -sL https://raw.githubusercontent.com/chrisuthe/yahk/main/scripts/setup-pi.sh | sudo YAHK_HOSTNAME=kitchen bash
  ```

  A name is letters, digits and hyphens, up to 63 characters, not starting or ending with a
  hyphen.

You can rename the kiosk later from **Settings → Network → Device name**, on the kiosk or in
the portal. See **[[Network & System]]**.

> **Upgrading an install named `yahk`?** Re-running the script renames it to `yahk-xxxx`,
> so bookmarks and anything else that used `yahk.local` need the new address; the
> script prints it when it finishes. Automatic updates never rename a Pi. The Home Assistant
> MQTT device keeps its ID, so your automations still work.

## Step 3 — Pair from the web portal

Once the kiosk is up, it shows a **PIN** on its display. On any device on the same
network, open:

```
http://yahk-xxxx.local:8090
```

using the Pi's name, which the script printed when it finished (`Web portal: http://…`).
(If the `.local` name doesn't resolve from your phone, use the Pi's IP address instead —
`http://<pi-ip>:8090`. The kiosk's **[[Network|Network & System]]** panel shows both
addresses and a QR code.)

Enter the PIN shown on the kiosk. That unlocks the **[[web portal|The Web Portal]]** — the
plugin sidebar that mirrors the on-device Settings, where you set up every integration.

![The YAHK web portal PIN prompt](images/portal-pin.png)
*📷 Planned screenshot — the portal's PIN entry screen. See [[SHOTLIST]].*

## Step 4 — Set up your integrations

From the portal sidebar, configure what you want (all optional except that YAHK is most
useful with Home Assistant and Immich):

- **[[Home Assistant|Home Assistant Controls]]** — URL + long-lived token; unlocks
  Controls, weather, voice, and night-mode-by-entity.
- **[[Immich|Photos & Ambient Display]]** — URL + API key, then pick your photo sources.
- **[[Music Assistant]]**, **[[Cameras (Frigate)]]**, **[[Recipes (Mealie)]]** — each just
  needs a server URL (+ token where noted).
- **[[Web Dashboards]]**, **[[Alarms & Timers]]**, **[[Home Assistant Device (MQTT)]]**, and
  the device pages under **[[Display & Night Mode]]** / **[[Network & System]]**.

Every setting saves immediately — there's no "save" button.

## Where things live on the Pi

| Path | What it is |
| --- | --- |
| `/opt/yahk/bundle` | The running app bundle (`bundle.prev` is the rollback copy) |
| `/home/yahk/.local/share/io.yahk.app/hub_config.json` | Your configuration |
| `/etc/yahk-version` | The installed version string |

You rarely need these — everything is configured from the portal — but they're handy for
[[troubleshooting|Troubleshooting & FAQ]].
