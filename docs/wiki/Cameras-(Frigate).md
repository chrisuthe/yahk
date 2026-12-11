# Cameras (Frigate)

The **Cameras** screen shows a live snapshot grid of your [Frigate](https://frigate.video/)
cameras. Tap any camera to open a full-screen live video stream.

![Frigate camera snapshot grid](images/cameras.png)

## Connect Frigate

In the [[web portal|The Web Portal]] or on-device **Settings**, open **Frigate** and enter:

| Field | Example | Notes |
| --- | --- | --- |
| **Frigate URL** | `http://192.168.1.x:5000` | Your Frigate server (required) |
| **Username** | `admin` | Only if your Frigate has authentication |
| **Password** | *(your password)* | Only if your Frigate has authentication |

Many Frigate installs have **no authentication** — in that case leave username and password
blank. If you fill in one but not the other, the portal flags the plugin as *partial*
(incomplete credentials); either fill both or clear both.

YAHK loads your camera list from the Frigate API, so once the URL is set the cameras appear
automatically, sorted by name.

The Cameras screen is in the swipe row by default, right of Home. To move it or put it in an
edge menu, use **Screens & Order** — see [[Navigation & Gestures]].

## Using the Cameras screen

- **Snapshot grid** — each camera shows its latest snapshot, refreshed every 3 seconds while
  the screen is showing.
- **Full-screen live** — tap a camera to open its live stream with a red **LIVE** badge. Tap
  anywhere to go back to the grid. Swiping to another screen also closes the stream.
- **Idle suppression** — while you're watching a live stream, YAHK **won't** time out and
  return to Home, so the video isn't interrupted.
- **Offline handling** — a camera whose snapshot can't load shows a crossed-out camera icon.
  If Frigate reports a camera has stopped sending frames for 10 seconds while you watch it,
  YAHK shows *"<camera> stream offline"* and returns to the grid.

## How live streams connect

When Frigate loads your cameras, YAHK checks whether go2rtc's RTSP port (`8554`) is reachable on the Frigate host and picks the best transport automatically:

1. **Direct RTSP (preferred)** — `rtsp://<frigate host>:8554/<camera name>` via Frigate's built-in go2rtc restream. Used whenever port `8554` is reachable (typical on direct LAN `http://<ip>:5000` installs, or if you forward TCP `8554`). Provides full H.264/H.265 video with minimal CPU load on Frigate. The go2rtc stream must have the same name as the camera in Frigate.
2. **Authenticated HTTP(S) MJPEG (automatic fallback)** — `<frigate url>/api/<camera name>?fps=10&height=720`. Used automatically when port `8554` is unreachable—for example, when Frigate sits behind an HTTPS reverse proxy (like Nginx Proxy Manager on port 443) that only proxies HTTP/HTTPS traffic. Works over HTTPS with your Frigate login token and requires no extra open ports.

Snapshot previews (`/api/<camera name>/latest.jpg`) and MJPEG fallback streams both send your Frigate JWT (`Authorization: Bearer` + `frigate_token` cookie) automatically when authentication is configured.

## On Android

Camera snapshot grids, authenticated Frigate logins, direct RTSP streams, and reverse-proxy HTTPS fallback streams are supported on both Raspberry Pi and [[Android tablets|Android Tablet]].

## Troubleshooting

- **Cameras show crossed-out icons / no previews** — confirm the Frigate URL is reachable from the kiosk and, if your Frigate uses authentication, that both **Username** and **Password** are filled in. See [[Troubleshooting & FAQ]].
- **Using a reverse proxy (HTTPS) and want lower Frigate CPU?** — HTTPS proxies on port 443 cannot carry RTSP, so YAHK automatically falls back to Frigate's HTTP MJPEG stream. To use direct go2rtc RTSP instead, either point **Frigate URL** at Frigate's LAN IP/port (e.g. `http://192.168.1.x:5000`) or forward TCP port `8554` on your proxy host to Frigate.
- **Snapshots work but direct RTSP doesn't** — check that go2rtc has a stream named exactly like the camera in Frigate, and that port `8554` on the Frigate host is reachable.
- **No cameras listed** — the screen says *"No cameras"*. YAHK reads the camera list from Frigate; make sure your cameras are configured and visible in Frigate itself.
