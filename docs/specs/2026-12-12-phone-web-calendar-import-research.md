# Phone Web Import of Calendar Events from Flyers and PDFs — Research & UX Recommendation

**Date:** 2026-12-12
**Status:** Research & recommendation only (no runtime changes, prototype, dependencies, or live document submissions)
**Goal:** Determine whether a household member can turn a paper flyer, screenshot, photo, or PDF into one or more calendar events from a phone browser on home Wi-Fi without installing an app, and recommend a concrete MVP architecture and UX.

---

## Executive Summary

### Feasibility verdict

**Feasible for a home Wi-Fi MVP without installing a phone app, with two clear architectural boundaries:**

1. **Phone capture and upload over plain LAN HTTP work today via native HTML file inputs.** Live in-browser camera streaming (`navigator.mediaDevices.getUserMedia()`) is blocked by browsers on plain HTTP LAN origins (`http://<ip>:8090` / `http://yahk.local:8090`), but standard `<input type="file">` controls (including `capture="environment"` for rear camera and `accept="image/*,application/pdf,.pdf"`) do **not** require HTTPS.
2. **Accurate structured event extraction from arbitrary flyers requires a multimodal LLM (via Home Assistant or opt-in cloud), not kiosk-local inference.** Browser/kiosk-local PDF text extraction handles clean digital PDFs well, but local OCR + regex breaks down on real-world multi-column school flyers, schedules, and photos. Running a local Vision-Language Model (VLM) on a Raspberry Pi 5 or Android kiosk tablet alongside Flutter, video, audio, and voice satellite is not viable.

### Recommended home Wi-Fi MVP

Build a **dedicated, least-privilege mobile web page** served by YAHK's existing port `8090` HTTP server (`/calendar/import`), launched from a **QR code on the kiosk Calendar screen** and bookmarkable for return visits:

- **Input:** Two native mobile controls — **Take Photo** (`<input type="file" accept="image/*" capture="environment">`) and **Choose Photo / PDF** (`<input type="file" accept="image/*,application/pdf,.pdf">`) — plus a **Paste Text** fallback. Photos are downscaled in the phone browser on `<canvas>` before upload.
- **Extraction (two-tier MVP):**
  1. **Primary when available: Home Assistant-mediated `ai_task.generate_data`** — reuses whichever AI integration the household already trusts and configured in Home Assistant (local Ollama on a home server or an HA-configured cloud provider) without adding new vendor SDKs or API keys to YAHK.
  2. **Zero-AI baseline (always available without cloud consent):** Client-side text extraction for digital PDFs + editable manual/assisted event form.
  3. **Phase 2 / optional alternative:** Explicitly opt-in direct cloud vision/document API (OpenAI, Anthropic, or Gemini) for households that do not run HA AI Tasks, gated behind admin setup and per-upload disclosure.
- **Review & write-back:** Mandatory phone review screen showing 1..N extracted candidate events with per-event selection, inline editing, writable HA calendar selection, ambiguity warnings, explicit confirmation, and per-event write results with partial-failure retry. **Never auto-write.** New scoped HTTP routes on `LocalApiServer` bridge confirmed events into YAHK's existing Dart helpers (`writableCalendarSources`, `createHaCalendarEvent`) and bump `calendarRefreshTickProvider`.

### Key tradeoffs at a glance

| Decision | Recommended MVP choice | Main alternative | Why MVP wins |
|---|---|---|---|
| Web surface | Dedicated `/calendar/import` page | Panel inside `/` settings portal | Mobile-first single-column UX; never exposes admin `apiKey`, HA tokens, Wi-Fi, or backup/restore to household members |
| Phone capture | Native `<input type="file">` (+ `capture="environment"`) | Live `getUserMedia()` viewfinder | Works over plain LAN HTTP without self-signed TLS cert warnings or LAN HTTPS infrastructure |
| Extraction engine | HA `ai_task.generate_data` + local PDF-text fallback | Kiosk-local OCR/VLM, or mandatory cloud | Avoids Pi/Android RAM/CPU exhaustion and avoids forcing cloud billing/keys into YAHK while still handling messy flyers when HA has an AI task entity |
| Access model | Scoped non-admin import token/cookie (QR + bookmark) | Existing 4-digit admin PIN (`yahk_session`) | Safe for any household member; does not rotate on every kiosk reboot if backed by a rotatable import token |
| Document retention | Ephemeral in-memory processing, immediate discard | Save flyer archive on kiosk | Minimizes storage, RAM, and privacy exposure for household/children's schedules |

---

## How to Read This Document & Sources

- **verified** — read directly in this repository or in primary vendor/standard documentation listed below.
- **assumed / unverified** — reasoned from architecture or docs, not yet tested on target phone browsers, Home Assistant versions, or kiosk hardware. Concrete verification checks are listed in [Prioritized Validation Plan](#prioritized-validation-plan).

| Source | Scope | Reference |
|---|---|---|
| YAHK codebase | HTTP server, PIN/session, body limits, plugin router | `lib/services/local_api_server.dart`, `lib/plugins/framework/plugin_router.dart`, `lib/plugins/framework/web_renderer.dart` |
| YAHK codebase | QR precedent | `lib/screens/setup/setup_wizard.dart`, `lib/plugins/network/network_plugin.dart` |
| YAHK codebase | Browser file-picker precedent | `lib/plugins/system/system_plugin.dart` |
| YAHK codebase | Calendar models, write helpers, UI, providers, plugin | `lib/modules/calendar/calendar_actions.dart`, `calendar_event_editor_sheet.dart`, `calendar_screen.dart`, `calendar_providers.dart`, `models.dart`, `lib/plugins/calendar/calendar_plugin.dart` |
| YAHK specs | Calendar HA API & ICS background | `docs/specs/2026-10-14-calendar-module-design.md` |
| MDN Web Docs | `<input type="file">`, `accept`, `capture` | `developer.mozilla.org/docs/Web/HTML/Reference/Elements/input/file` |
| MDN Web Docs | `MediaDevices.getUserMedia()` Secure Context requirement | `developer.mozilla.org/docs/Web/API/MediaDevices/getUserMedia` |
| Home Assistant Docs | `ai_task` integration, `ai_task.generate_data` (`structure`, `attachments`) | `home-assistant.io/integrations/ai_task/`, `home-assistant.io/actions/ai_task.generate_data/`, `contributors.home-assistant.io/core/entities/ai-task/` |
| OpenAI API Docs | Responses API `input_file` (base64 PDF), structured outputs, Data Controls / ZDR | `developers.openai.com/api/docs/guides/file-inputs`, `developers.openai.com/api/docs/guides/your-data` |
| Anthropic Docs | Messages API PDF/image inputs, structured JSON outputs, API data retention | `platform.claude.com/docs/en/manage-claude/api-and-data-retention`, Google Cloud Claude structured outputs docs |
| Google Gemini Docs | Native PDF document understanding (up to 50 MB / 1000 pages) & structured outputs | `aistudio.google.com/docs/document-processing` |

---

## 1. Existing YAHK Architecture & Constraints (Verified)

### 1.1 HTTP server, auth, and upload constraints (`lib/services/local_api_server.dart`)

- **Transport & port:** Binds plain HTTP (`HttpServer.bind(InternetAddress.anyIPv4, port)`) on port `8090` by default (`:140–155`). No TLS/HTTPS termination exists.
- **Same-origin policy:** `OPTIONS` preflight requests immediately return `403` (`:204–208`).
- **Admin PIN & session model:**
  - A 4-digit `_webPin` is randomly generated in memory on every app launch (`Random.secure().nextInt(9000) + 1000`, `:138`).
  - `POST /auth/pin` validates the PIN and sets `yahk_session=<32-char>; HttpOnly; SameSite=Strict; Max-Age=86400; Path=/` (`:387–405`).
  - Active session tokens live only in an in-memory `Set<String> _activeSessions` (`:94`); **every kiosk restart invalidates all browser sessions**.
  - Once authenticated, `GET /api/session/key` returns `config.apiKey` (`:408–413`), and `_serveConfigPage` passes `config.apiKey` directly into `WebRenderer` (`:1256–1261`), which injects `window.__YAHK_BEARER__` into the HTML (`lib/plugins/framework/web_renderer.dart:117`).
- **Upload & body-size constraints:**
  - Default `_maxBodySize` is **64 KB** (`:76`).
  - `_maxRestoreBodySize` is **4 MB** (`:80`), hardcoded solely for `_restorePath = '/api/plugin/yahk.system/restore'` (`:278–279`).
  - Plugin `POST`/`PUT` dispatch in `_handleRequest` unconditionally calls `_readJsonBody` (`utf8.decode` + `jsonDecode`, `:273–290`, `:345–366`). **There is no `multipart/form-data` or raw binary upload parser today.**
- **Existing auth exceptions:**
  - `_sessionOnlyPluginPaths` restricts `/api/plugin/yahk.system/backup` and `/restore` to PIN sessions only (refusing the Bearer key, `:86–89`, `:256–264`).
  - `_checkAuthOrSession` allows either cookie or Bearer on `/api/plugin/yahk.capture/file` for `<a href>` downloads (`:254–255`, `:1274–1288`).
  - `PluginRequest.readProvider<T>` wires `ref.read` in production (`:1333–1336`), allowing HTTP routes to reach Riverpod services such as `homeAssistantServiceProvider` and `calendarRefreshTickProvider`.

### 1.2 QR code precedent (`setup_wizard.dart` & `network_plugin.dart`)

- `qr_flutter: ^4.1.0` is already in `pubspec.yaml` (`:40`).
- `SetupWizard` (`lib/screens/setup/setup_wizard.dart:288–291`, `:414–426`) and `NetworkPlugin` (`lib/plugins/network/network_plugin.dart:72–115`) render `QrImageView` inside a white `Container` (`// theme-exempt: QR code needs a white field`).
- Both prefer the resolved IPv4 URL (`http://<ip>:8090`, via `lookupDeviceIp` / `deviceIpProvider`) over `http://yahk.local:8090` because mDNS `.local` resolution is unreliable across mobile OSes, particularly Android (`network_plugin.dart:76–77`).

### 1.3 File picker precedent (`lib/plugins/system/system_plugin.dart`)

- The only existing browser file input in YAHK is Backup Restore (`:209–266`):
  ```html
  <input type="file" id="restore-file" accept=".json,application/json">
  ```
- Client JS reads `await file.text()` and `POST`s JSON with `credentials: 'same-origin'` to `/api/plugin/yahk.system/restore`. This proves same-origin file selection and upload works on `:8090`, but it handles small UTF-8 JSON text — not multi-megabyte binary photos or PDFs.

### 1.4 Calendar write helpers & UI (`lib/modules/calendar/`)

- **Writable source detection (`calendar_actions.dart:33–86`):**
  - `writableCalendarSources(sources, entities)` returns enabled `CalendarSourceKind.ha` sources whose HA entity exists, is neither `unavailable` nor `unknown`, and advertises `supported_features & kHaCalendarFeatureCreate (1) != 0`.
  - `CalendarSourceKind.ics` sources are always excluded (read-only).
- **Event creation (`calendar_actions.dart:123–211`):**
  - `createHaCalendarEvent(...)` validates non-empty `summary`.
  - **All-day normalization:** clamps `endDay` to at least `startDay + 1 day` because HA `end_date` / `dtend` is exclusive (`:149–157`, `:176–185`).
  - **Timed normalization:** if `!end.isAfter(start)`, falls back to `start + 1 hour` (`:159–162`, `:187–190`).
  - **Protocol branch:** when `rrule` is provided, sends the `calendar/event/create` WebSocket command with `dtstart`/`dtend` (ISO `YYYY-MM-DDTHH:MM:SS` or `YYYY-MM-DD`) and `rrule`, because HA's `calendar.create_event` service does not accept recurrence rules (`:142–173`). Without `rrule`, calls `call_service` `calendar.create_event` (`start_date`/`end_date` or `start_date_time`/`end_date_time`, `:175–210`).
- **On-device editor & screen (`calendar_event_editor_sheet.dart`, `calendar_screen.dart`):**
  - `CalendarEventEditorSheet` converts inclusive UI end dates to exclusive HA end dates on save (`:260–266`), handles midnight wrap for end times (`:268–272`), offers `CalendarRecurrence` presets (`none`, `daily`, `weekdays`, `weekly`, `monthly`, `yearly`), and surfaces `reply.errorMessage` inline.
  - `CalendarScreen` watches HA entity states for enabled calendars (`:259–271`), invokes the editor, and on success increments `calendarRefreshTickProvider.notifier.state++` (`:166`, `:190`, `:234`) so REST-polled HA calendars refresh immediately.
- **Current web/API gap:** `CalendarPlugin` (`lib/plugins/calendar/calendar_plugin.dart`) only manages config (`GET/POST/PUT/DELETE sources`, `POST test`). **A phone browser cannot currently invoke `writableCalendarSources`, `createHaCalendarEvent`, or `calendarRefreshTickProvider`.** All three are pure Dart/Riverpod helpers that can be reused server-side inside new HTTP handlers, but the HTTP contract, auth boundary, and browser UI do not exist yet.

---

## 2. Web Surface & Access Model

### 2.1 Dedicated mobile page vs. Settings portal

| Dimension | Dedicated mobile page (`/calendar/import`) | Inside Settings portal (`/?panel=yahk.calendar`) |
|---|---|---|
| **Privilege boundary** | Scoped to calendar import only; never receives `apiKey` or `yahk_session` | Receives `window.__YAHK_BEARER__` (full admin `apiKey`) and full sidebar |
| **Household usability** | Safe for any family member to scan/bookmark | Exposes HA token, Wi-Fi, backup/restore, OTA updates, and kiosk config |
| **Mobile ergonomics** | Single-column, large touch targets, sticky bottom confirm bar, zero sidebar chrome | Desktop-oriented sidebar + form layout (`web_renderer.dart`) |
| **Maintenance** | Standalone HTML/JS template served by `LocalApiServer` (or `CalendarPlugin`) | Couples interactive multi-step import flow to settings `WebRenderer` |

**Recommendation:** Use a **dedicated mobile route** (`/calendar/import`) and dedicated API prefix (`/api/calendar-import/*`). Keep admin configuration (e.g., enabling/disabling phone import, choosing the extraction provider, viewing/rotating the household import token) inside the existing Calendar plugin settings.

### 2.2 Entry points: QR first visit & bookmark return

1. **First visit (QR code on kiosk Calendar screen):**
   - Add an **"Import from phone"** icon/button to the Calendar screen header (visible only when at least one writable calendar exists and phone import is enabled).
   - Tapping it opens a modal displaying a `QrImageView` encoding `http://<kiosk-ip>:8090/calendar/import?code=<pairing-code>` plus the readable URL (`http://<ip>:8090/calendar/import` and `http://yahk.local:8090/calendar/import`).
   - Scanning the QR lands on `/calendar/import`, which immediately exchanges `<pairing-code>` (via `POST` or redirect-and-strip so the code does not stay in browser history) for a **scoped cookie**: `yahk_cal_import=<token>; HttpOnly; SameSite=Strict; Path=/; Max-Age=2592000` (30 days, or persisted via a rotatable `calendarImportSecret` in `HubConfig` so kiosk reboots do not break bookmarked phones).
2. **Bookmark return:**
   - The user bookmarks `http://<kiosk-ip>:8090/calendar/import` (or `http://yahk.local:8090/calendar/import` if their LAN resolves mDNS).
   - **If the scoped cookie is still valid:** opens straight into the upload screen with zero friction.
   - **If the cookie expired, was cleared, or the admin rotated the secret:** shows a clean "Scan QR on the Calendar screen" prompt (or optional 4-digit household import code separate from the admin `_webPin`).
   - **LAN IP drift caveat (unverified on user's router):** If the kiosk receives a new DHCP IP, an IP-based bookmark breaks. The kiosk QR modal should note "Tip: assign a static DHCP lease or use `yahk.local:8090` if your network supports `.local`."

### 2.3 Access boundaries & security invariants

- **Strict separation from admin auth:** The `yahk_cal_import` cookie MUST be rejected by `/`, `/logs`, `/licenses`, `/api/session/key`, `/api/config`, and all `/api/plugin/*` admin routes.
- **Allowed scope of `yahk_cal_import`:**
  - `GET /calendar/import` — mobile web UI
  - `GET /api/calendar-import/status` — HA connection status, kiosk time zone, writable calendars (`id`, `name`, `color`, `personId`), configured extraction mode, and whether off-device cloud consent is required
  - `POST /api/calendar-import/extract` — submit photo/PDF/text, receive candidate events (ephemeral; never writes to calendar)
  - `POST /api/calendar-import/commit` — write user-confirmed events to writable HA calendars and return per-event results
- **No secret leakage:** Neither `config.apiKey`, `config.haToken`, nor any cloud LLM API key is ever sent to the phone browser.

### 2.4 Document retention & deletion policy

Flyers often contain sensitive household data (children's schools, home addresses, medical appointments).

- **Default: zero persistence on kiosk.** Uploaded files are held only in memory (or an OS temp file if a downstream stream requires a file path, unlinked in a `finally` block) for the duration of `/extract` and discarded immediately once candidate events are returned.
- **No logging of payloads.** `LocalApiServer` must log only metadata (route, MIME type, byte size, HTTP status, elapsed ms, event count) — never raw OCR text, image bytes, or extracted event titles/descriptions.
- **Client-side cleanup.** The phone page clears its in-memory `File`/preview object URLs on "Discard", on completion, or on tab unload.
- **If HA `media_source` staging is used:** upload to a dedicated ephemeral path (e.g., `media-source://media_source/local/yahk_tmp/<uuid>.jpg`) and delete it in a `finally` block immediately after `ai_task.generate_data` returns (requires verifying HA delete capability — see [Validation Plan](#prioritized-validation-plan)).

---

## 3. Phone Capture & File Selection on LAN HTTP vs. HTTPS

### 3.1 Live camera APIs vs. native file picker

- **`navigator.mediaDevices.getUserMedia()` (live viewfinder):** **Verified blocked on LAN HTTP.** Per MDN, `getUserMedia()` is available only in Secure Contexts (`https://`, `localhost`, or `file://`). On `http://192.168.x.y:8090` or `http://yahk.local:8090`, `navigator.mediaDevices` is `undefined` in both iOS Safari and Android Chrome.
- **Why LAN HTTPS is not an MVP requirement:** Serving a self-signed certificate on port 8090 triggers full-page browser security warnings on iOS Safari and Android Chrome, breaks QR-to-page simplicity, and complicates bookmarking. If a household already puts YAHK behind a valid HTTPS reverse proxy (e.g., Caddy + Let's Encrypt DNS-01 or Tailscale Serve), everything still works — but the MVP must work out of the box on plain LAN HTTP.
- **Native `<input type="file">`:** **Verified available on plain HTTP.** Standard HTML file inputs and the `File` / `<canvas>` APIs do not require a Secure Context.

### 3.2 Mobile browser behavior matrix (LAN HTTP)

| Control | iOS Safari (HTTP LAN) | Android Chrome (HTTP LAN) | Notes & caveats |
|---|---|---|---|
| `<input type="file" accept="image/*" capture="environment">` | Launches rear camera directly (verified spec; **unverified** on latest iOS HTTP edge cases) | Launches rear camera directly (**assumed** across standard Chrome/Android) | Best single-tap path for paper flyers on a kitchen counter |
| `<input type="file" accept="image/*,application/pdf,.pdf">` (no `capture`) | Native sheet: Photo Library, Take Photo, Choose Files (iCloud/local PDFs & screenshots) | Android picker / Files chooser; some OEM/Android versions hide camera when `application/pdf` is mixed with `image/*` (**assumed**) | Reason to provide **two separate buttons** instead of one combined input |
| `<input type="file" accept="*/*">` (fallback link) | Opens Files browser for any file type | Opens full Android DocumentsUI (useful if a PDF isn't shown by a filtered picker) | Validate MIME + magic bytes (`%PDF-`, JPEG/PNG/WebP headers) server-side |
| Client-side `<canvas>` resize/JPEG export | Works on HTTP; iOS Safari typically transcodes HEIC photos to JPEG when `accept="image/*"` (**unverified** on hardware) | Works on HTTP; downscales 12–50 MP camera photos before upload | Target max 1600–2048 px longest edge, JPEG quality ~0.85 (~300–800 KB) |
| Paste / Type text fallback | Always works | Always works | Covers copied emails, SMS messages, or broken OEM file pickers |

**Fallback strategy:** Present two primary buttons (**Take Photo** and **Choose Photo or PDF**), a secondary **Paste Event Text** tab/toggle, and a small **"Can't find your PDF? Browse all files"** link using `accept="*/*"`.

---

## 4. End-to-End Phone UX Journey

### 4.1 Step-by-step flow

```text
[Kiosk Calendar Screen]
   Tap "Import from phone" -> QR modal (http://<ip>:8090/calendar/import?code=...)
        │
        ▼ (Phone scans QR on first visit, or opens saved bookmark)
[1. Pre-flight Status Check]  GET /api/calendar-import/status
   ├─ No writable HA calendars? -> Stop early with guidance ("No writable calendars")
   ├─ HA offline?               -> Stop early ("Home Assistant unreachable")
   └─ Ready                     -> Show Upload Screen (+ AI/privacy badge)
        │
        ▼
[2. Select Input]
   ├─ Take Photo (camera)       ─┐
   ├─ Choose Photo / PDF         ├─ Client-side validation (type, size, page count)
   └─ Paste Text                ─┘  & image downscaling (<canvas>)
        │
        ▼ (If off-device cloud provider: show explicit consent check before send)
[3. Extract]  POST /api/calendar-import/extract
   └─ Spinner + Cancel -> Kiosk returns candidate events JSON + warnings
        │
        ▼
[4. Review & Edit]  (NO automatic writes)
   ├─ Target calendar selector (writable HA calendars only)
   ├─ Time zone banner ("Times in America/Chicago")
   ├─ Candidate event list (1..N): checkbox, inline fields, warning badges
   └─ Duplicate warnings (best-effort match against existing kiosk events)
        │
        ▼
[5. Explicit Confirmation]  "Add N selected events"
   └─ POST /api/calendar-import/commit
        │
        ▼
[6. Per-Event Results]
   ├─ Created items -> green check, locked (prevents duplicate retry)
   ├─ Failed items  -> error reason + editable + "Retry failed (M)" button
   └─ Kiosk bumps calendarRefreshTickProvider; uploaded file already discarded
```

### 4.2 Walkthrough A: Single-event flyer

**Scenario:** A parent takes a photo of a paper birthday party invitation: *"Maya's 8th Birthday! Saturday, May 16 at 2:00 PM — SkyZone Trampoline Park, 410 Oak Ave. RSVP to Sarah 555-0199."*

1. Phone downscales the 4 MB camera photo to ~450 KB JPEG on `<canvas>` and posts it to `/api/calendar-import/extract`.
2. Extractor returns 1 candidate event:
   - `summary`: `"Maya's 8th Birthday"`
   - `startDate`: `2026-05-16`, `startTime`: `14:00`
   - `endTime`: `null` → UI pre-fills `15:00` (+1h default, matching `CalendarEventEditorSheet` and `createHaCalendarEvent`) and shows a subtle badge: **"End time estimated (+1h)"**.
   - `location`: `"SkyZone Trampoline Park, 410 Oak Ave"`
   - `description`: `"RSVP to Sarah 555-0199"`
   - `allDay`: `false`, `recurrence`: `none`
3. User adjusts end time to `16:00`, picks **"Family"** calendar, taps **"Add 1 event"**.
4. Server calls `createHaCalendarEvent(...)`, bumps `calendarRefreshTickProvider`, and returns `{ status: "created" }`. Phone shows confirmation and "Import another".

### 4.3 Walkthrough B: Multi-date flyer

**Scenario:** A school "Spring Music & Spirit Schedule" PDF has 6 entries:
- *Mon Apr 6 — Pajama Day* (all-day)
- *Wed Apr 8 — Early Release 1:15 PM* (missing end time)
- *Thu Apr 9, 6:00–7:30 PM — Spring Concert (Auditorium)*
- *Every Tuesday in April, 3:30–4:30 PM — Choir Practice* (recurring)
- *Fri Apr 17 — No School* (all-day)
- *TBD May — Field Day* (ambiguous date)

How the review UI handles each complexity:

- **Individual selection & correction:** All 6 appear as collapsible/expandable cards with checkboxes. The user can uncheck *Pajama Day* if they don't want it on the family calendar, edit any title/time/location inline, or assign individual events to different writable calendars (e.g., *Choir Practice* → *"Maya"*, *Spring Concert* → *"Family"*).
- **Ambiguous or missing dates/times:** *"TBD May — Field Day"* has `startDate: null`. Its checkbox is **unchecked and disabled** with a red **"Needs date"** badge until the user picks a concrete date. Missing year defaults to the next upcoming occurrence of that month/day relative to kiosk local date, flagged with **"Year assumed (2026)"**.
- **All-day events:** *Pajama Day* and *No School* toggle `allDay: true` and show inclusive UI start/end dates (e.g., `2026-04-06` to `2026-04-06`). On commit, the server converts inclusive end date to HA's exclusive `end_date` (`2026-04-07`), matching `CalendarEventEditorSheet._save()` (`:260–266`) and `createHaCalendarEvent` (`:177–185`).
- **Time zone:** The review header explicitly displays the kiosk/HA local time zone (e.g., *"Times will be saved in America/Chicago"*). If `Intl.DateTimeFormat().resolvedOptions().timeZone` on the phone differs, show a notice so traveling parents don't accidentally shift times. Payloads send local wall-clock date/time strings (`YYYY-MM-DD` / `YYYY-MM-DDTHH:MM`), matching `formatHaDateTime` / `formatHaIsoDateTime`.
- **Recurrence vs. separate dates:** Irregular dates on a flyer are always modeled as **separate events** (not forced into a fragile `RRULE` with `EXDATE`s). True regular patterns like *"Every Tuesday in April"* can offer a recurrence selector (`CalendarRecurrence` presets) **or** expand into 4 individual dated events. **MVP recommendation:** default to **expanded separate dates** for bounded multi-date schedules (e.g., "Tuesdays in April" → 4 editable cards) because `calendar.create_event` works uniformly across all HA calendar integrations, whereas `rrule` via `calendar/event/create` has integration-specific limits (see [Highest-Risk Assumptions](#highest-risk-assumptions)).
- **Duplicates:** Before rendering the preview, the server checks `calendarEventsProvider` (for dates inside the current window) or notes that duplicate checking is best-effort. Matching date + normalized summary triggers an amber **"Possible duplicate on Family Calendar"** badge — the user decides whether to uncheck it.
- **Partial success & retry:** Suppose 4 of 5 selected events succeed and 1 fails (e.g., transient HA timeout or rejected `rrule`). The server writes events sequentially (bounded, predictable order) and returns per-event outcomes:
  ```json
  {
    "results": [
      { "clientId": "e1", "status": "created" },
      { "clientId": "e2", "status": "failed", "error": "Home Assistant request timed out" }
    ]
  }
  ```
  Created cards become locked with a green checkmark; only failed cards remain checked and editable, and the primary button changes to **"Retry 1 failed event"**. Retrying never re-submits already-created events.

### 4.4 Degraded & blocking states

| Condition | Detection point | User-facing behavior |
|---|---|---|
| **No writable calendar destination** | `GET /api/calendar-import/status` (`writableCalendarSources` is empty) | Block upload upfront: explain that no enabled HA calendar supports creating events, and direct the admin to YAHK Calendar settings. |
| **Read-only ICS sources configured** | `status` response omits ICS from writable list | Never show ICS calendars in the destination picker; show a subtle info note (*"Subscribed ICS calendars are read-only and cannot be imported into"*). |
| **Home Assistant offline** | `!ha.isConnected` in `status` or `commit` | On load: block upload with *"Home Assistant is offline — try again once connected."* Mid-commit: mark remaining events failed with retry. |
| **Unreadable / non-calendar input** | `/extract` (corrupt file, password-protected PDF, blurry photo, 0 events found) | Return structured 422 error with clear message (*"No calendar events found in this image"* / *"Password-protected PDFs aren't supported"*) and buttons to **Retake Photo**, **Choose Another File**, or **Paste Text**. |
| **Oversized file / too many pages** | Client pre-check + server byte limit | Reject before upload if PDF > 10 MB or > 5 pages (MVP cap); guide user to screenshot the relevant schedule page instead. |

---

## 5. Processing Architecture Comparison

It is critical to separate **where processing runs** (phone browser, kiosk Pi/Android, HA server, cloud API) from **who receives document data** (stays on LAN vs. leaves LAN to a third-party cloud).

### 5.1 Side-by-side comparison

| Dimension | Route A: Local-Only (Phone Browser / Kiosk) | Route B: Home Assistant-Mediated (`ai_task.generate_data`) | Route C: Explicitly Opt-In Direct Cloud API |
|---|---|---|---|
| **Where processing runs** | Phone browser (JS/WASM) and/or kiosk CPU (Pi 5 / Android) | HA server orchestrates; inference runs on whichever backend backs the HA `ai_task` entity (local Ollama server OR cloud provider) | Vendor cloud API (OpenAI Responses, Anthropic Messages, or Google Gemini) called by YAHK |
| **Who receives document data** | **LAN only** (never leaves phone/kiosk) | **Depends on HA's configured AI task:** 100% LAN if Ollama; cloud vendor if OpenAI/Anthropic/Google in HA | **Chosen cloud vendor** (OpenAI / Anthropic / Google) |
| **Supported inputs** | Digital text PDFs (PDF.js: good); images/scanned PDFs (Tesseract.js WASM: fragile on mobile RAM/layout) | Images (verified `SUPPORT_ATTACHMENTS`); text PDFs (extract text first → `instructions`); scanned/native PDF attachments (**unverified** across HA providers) | Native images **and** native PDFs (OpenAI `input_file`, Anthropic document blocks, Gemini native PDF up to 50 MB) |
| **OCR vs. interpretation** | OCR/text extraction only. Regex/heuristics fail on multi-column flyers, tables, implicit years, and multi-event schedules. Local VLM on Pi 5 / Android tablet is **not viable**. | True multimodal interpretation + JSON `structure` schema validation in HA (`ai_task.generate_data`). Accuracy depends on backing model (7B local VLM < frontier cloud VLM). | Highest accuracy on messy photos, skewed flyers, handwriting, and multi-date tables via native JSON Schema structured outputs. |
| **Setup burden** | Zero external setup (bundles JS libs or uses native APIs) | Low if household already configured HA AI Task; moderate if they must add Ollama or an AI integration in HA | Requires user to create vendor account, paste API key into YAHK settings, and enable cloud opt-in |
| **Cost** | $0 | $0 (local Ollama) or household's existing HA AI billing (~$0.001–$0.02/flyer) | Pay-per-use API key (~$0.001–$0.02 per flyer; Gemini free tier has data-use caveats) |
| **Latency & kiosk resources** | Phone-side PDF.js: <1s. Tesseract.js WASM: 5–20s + 40–80 MB WASM RAM per worker (risks iOS Safari tab kill on multi-page PDFs). Kiosk-side OCR adds CPU/RAM pressure on Pi 5 / Android. | 2–15s depending on local GPU vs. cloud. **Negligible kiosk CPU/RAM** (YAHK only forwards bytes and awaits JSON). | 2–8s. **Negligible kiosk CPU/RAM** (YAHK only forwards base64/file and awaits JSON). |
| **Failure modes** | Garbled layout OCR, missed dates, OOM tab crash on scanned PDFs, large initial WASM download on phone | HA `ai_task` entity missing/unconfigured; `media_source` attachment upload/cleanup friction; provider-specific PDF rejection; local VLM hallucinations | Internet outage, invalid/exhausted API key, rate limits, vendor schema mismatch, user declines cloud consent |

### 5.2 Primary-source verification notes

1. **Home Assistant `ai_task.generate_data` (verified + unverified gap):**
   - **Verified:** HA's `ai_task` integration provides `ai_task.generate_data` with `instructions`, an optional `structure` mapping (field descriptions + selectors + required flags) for structured output, and `attachments` accepting `media-source://...` IDs (`PlayMediaWithId`) on entities supporting `SUPPORT_ATTACHMENTS` (e.g., OpenAI, Google Generative AI, Anthropic, Ollama).
   - **Unverified gap:** `ai_task.generate_data` does **not** take raw inline base64 image/PDF bytes in `service_data`; attachments are `media-source://` references. For a phone upload, YAHK must either: (a) upload the downscaled image to HA's local `media_source` endpoint and delete it after extraction, or (b) for digital PDFs, extract text first and pass it in `instructions` without an attachment. Whether HA's `media_source` exposes a clean upload+delete API to a non-admin token, and which HA `ai_task` integrations accept `application/pdf` attachments vs. `image/jpeg` only, must be verified against live HA before implementation.
2. **Cloud provider privacy & capabilities (verified from primary docs):**
   - **Anthropic Messages API:** Accepts images and PDFs; supports JSON Schema structured outputs (`output_config.format`). API inputs/outputs are not used for model training without express permission and are not retained by default (exceptions: Covered Models 30-day retention, trust & safety flags, legal requirements).
   - **OpenAI Responses API:** Accepts images and base64 PDFs (`input_file`) with JSON Schema structured outputs. Supports non-training on API data and Zero Data Retention / `store: false` eligibility (standard API accounts retain abuse-monitoring logs for up to 30 days unless ZDR is approved).
   - **Google Gemini API:** Native PDF document understanding (up to 50 MB / 1000 pages, ~258 tokens/page) + images + structured outputs. **Important consent caveat:** Gemini's *free tier* and *paid tier* have different data-use terms (free tier data may be used by Google to improve products). If Gemini is ever supported, YAHK must warn users about free-tier terms.
3. **Kiosk hardware constraints (Pi 5 & Android):**
   - **Raspberry Pi 5 (4–8 GB RAM):** Runs `flutter-pi`, GStreamer/media_kit video, Immich image caching, Sendspin audio, and `LocalApiServer`. Bundling Tesseract/Poppler/VLM binaries increases Pi image maintenance and risks OOM or audio/video stutter during heavy CPU spikes.
   - **Android kiosk tablet:** Runs Flutter + `media_kit` + native Ava voice satellite (`YahkAudioService`) + SendspinDroid. Bundling native OCR/PDF libraries inflates APK size and requires NDK/Gradle maintenance (`android/`). Keeping heavy image resizing on the **phone browser** and multimodal extraction on **HA / opt-in cloud** keeps both Pi and Android kiosks lightweight.

### 5.3 Consent before off-device cloud processing

Because YAHK's ethos is *"Yahkity Yahk, don't send data back"* (`setup_wizard.dart:368`):

- **Off by default:** No flyer or PDF bytes may leave the LAN without explicit configuration and clear notice.
- **Two-layer consent:**
  1. **Admin opt-in (Settings → Calendar):** Admin chooses the extraction mode:
     - `Local text-only (no AI)` — default when unconfigured
     - `Home Assistant AI Task (<entity_id>)` — displays whether the selected HA entity is likely local (e.g., Ollama) or cloud-backed, with a note that HA controls where data goes
     - `Direct Cloud API (Opt-in)` (Phase 2) — requires explicit toggle + user-supplied API key + acknowledgment that uploaded flyers are sent to `<Provider>`
  2. **Phone-side disclosure before upload:** Whenever the active route sends data off-LAN (or to an HA AI Task whose backend YAHK cannot prove is local), the upload screen displays a clear banner (*"Images/PDFs will be sent to Home Assistant (`ai_task.openai`) for event extraction. YAHK does not store your files."*) and requires an explicit tap ("Analyze flyer") — never auto-uploading on file selection without disclosure.
- **What remains possible without cloud consent:**
  - 100% LAN extraction via **HA `ai_task` backed by local Ollama** (e.g., a vision model on a home server/NAS/GPU box).
  - **Digital text PDF extraction + manual/assisted form** on the phone browser (zero external calls).
  - **Quick phone manual event entry** (still faster than typing on a wall kiosk OSK).

---

## 6. Integration Points, Missing Pieces & Non-Goals

### 6.1 Existing integration points vs. missing pieces

| Area | Already exists in YAHK (reusable) | Missing pieces to build (future implementation) |
|---|---|---|
| **HTTP server** | `LocalApiServer` on `:8090`, `PluginRouter`, `ProviderReader` (`ref.read`) | Dedicated `/calendar/import` HTML route; `/api/calendar-import/*` endpoints; binary/large-body upload limit (e.g., 10 MB cap) separate from 64 KB `_maxBodySize` |
| **Access & auth** | `QrImageView` (`qr_flutter`), `deviceIpProvider`, `HttpOnly; SameSite=Strict` cookie pattern | Scoped `yahk_cal_import` cookie + rotatable `calendarImportSecret` in `HubConfig` (strictly isolated from `apiKey` and `_webPin`) |
| **Kiosk entry point** | `CalendarScreen` header + `writableCalendarSources` | "Import from phone" header action + QR modal on `CalendarScreen` |
| **Calendar write-back** | `writableCalendarSources`, `createHaCalendarEvent`, `calendarRefreshTickProvider`, `CalendarRecurrence` | Server-side HTTP bridge invoking those Dart helpers + best-effort duplicate lookup against `calendarEventsProvider` |
| **Extraction** | `HomeAssistantService.request` (WebSocket `call_service`) | Extraction service abstraction (`LocalTextExtractor`, `HaAiTaskExtractor`, optional `CloudExtractor`), JSON schema normalization/validation, and HA `media_source` temp upload/cleanup (if needed for images) |
| **Phone UI** | None for calendar (only desktop-first `WebRenderer` settings) | Mobile-first HTML/CSS/JS page: dual file inputs, `<canvas>` image downscaler, editable multi-event review cards, partial-retry commit UX |

### 6.2 Recommended MVP non-goals

- No native iOS/Android companion app or PWA push notifications.
- No remote/internet access or cloud relay (home Wi-Fi LAN only; users with their own VPN/Tailscale get it for free).
- No automatic calendar writes without explicit user confirmation.
- No editing or deleting existing calendar events from the phone import page.
- No write-back to read-only ICS feeds.
- No persistent flyer archive, history, or attachment storage on the kiosk.
- No on-kiosk VLM or bundled native OCR binaries on Pi 5 / Android.
- No live `getUserMedia()` camera viewfinder.

---

## 7. Highest-Risk Assumptions & Prioritized Validation Plan

### 7.1 Highest-risk assumptions

1. **HA `ai_task.generate_data` attachment staging & PDF support (High risk):** HA `ai_task` expects `media-source://` attachments, not raw inline bytes. It is unverified whether a standard HA long-lived access token can upload and delete temporary files via `media_source` (or `/api/media_source/local_source/upload`), and whether HA's OpenAI/Anthropic/Google/Ollama `ai_task` integrations accept `application/pdf` attachments or only `image/*` (requiring PDF pages to be rasterized to JPEG on the phone browser first!).
2. **iOS Safari & Android Chrome file-picker quirks on plain HTTP (Medium risk):** Combining `accept="image/*,application/pdf,.pdf"` can behave differently across Android OEM pickers; iOS HEIC-to-JPEG conversion on `<input type="file">` + `<canvas>` needs real-device confirmation.
3. **HA `calendar/event/create` RRULE compatibility across integrations (Medium risk):** Verified for `local_calendar`, but Google Calendar / CalDAV integrations in HA may reject or partially support `rrule` payloads.
4. **DHCP IP drift for bookmarked LAN URLs (Low–Medium risk):** `http://<ip>:8090/calendar/import` breaks if the kiosk IP changes and the user's phone cannot resolve `yahk.local`.

### 7.2 Prioritized follow-up validation plan (before writing production code)

Run these concrete checks in order:

1. **Spike 1 — HA `ai_task.generate_data` + `media_source` capability check (highest priority):**
   - Against a real Home Assistant instance (2026.5+ with an `ai_task.*` entity configured, e.g., Ollama vision and/or OpenAI/Google), test:
     - Calling `ai_task.generate_data` over WebSocket (`call_service` with `return_response: true`) with a `structure` schema for a list of calendar events.
     - Uploading a small JPEG to HA's local `media_source` via YAHK's `haToken`, passing its `media-source://` ID in `attachments`, and deleting the temp file afterward.
     - Testing whether `application/pdf` is accepted directly as an attachment or if **phone-side PDF-to-JPEG rendering (via PDF.js `<canvas>` for pages 1–5)** is required so every HA `ai_task` provider receives standard JPEGs.
2. **Spike 2 — Real-phone HTTP file-picker & HEIC check:**
   - Serve a static test HTML page over plain `http://<lan-ip>:8090` and test on **one iPhone (iOS Safari)** and **one Android phone (Android Chrome)**:
     - Verify `<input type="file" accept="image/*" capture="environment">` opens the rear camera directly without HTTPS errors.
     - Verify `<input type="file" accept="image/*,application/pdf,.pdf">` can select a camera-roll photo, a screenshot, and a downloaded PDF.
     - Verify an iPhone HEIC photo decodes cleanly into `<canvas>` and exports a <1 MB JPEG.
     - Verify `http://yahk.local:8090` resolution vs. IP fallback on both phones.
3. **Spike 3 — `createHaCalendarEvent` multi-event & `rrule` check:**
   - Test creating 3–5 sequential events (including an all-day event and a recurring event) against both HA `local_calendar` and a synced integration (e.g., Google Calendar / CalDAV) to verify rate limits, `rrule` acceptance, and immediate kiosk refresh via `calendarRefreshTickProvider`.
4. **Spike 4 — Kiosk upload memory check (Pi 5 & Android):**
   - Measure RSS memory impact on Pi 5 and Android when `LocalApiServer` handles a 5–10 MB upload concurrently with active photo carousel / playback, confirming safe max payload size and page caps.
