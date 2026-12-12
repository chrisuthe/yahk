# Calendar

A full-featured family calendar on the kiosk: **Home Assistant calendars** and **ICS / iCal feeds**
side by side, in **Day**, **3-Day**, **Week**, **Month**, and Skylight-style **People** views —
with **touch-to-create**, **voice add** (via Home Assistant Assist), **in-place editing**,
**recurrence presets**, and **two-tap delete** on writable Home Assistant calendars, plus an
upcoming-events glance on the idle Home screen.

- **Home Assistant calendars** that advertise create / update / delete capabilities (such as Local
  Calendar, Google Calendar, or CalDAV) can be managed directly from the kiosk.
- **ICS / iCal feeds** are read-only and refresh automatically on your chosen interval.

![People view with colour-coded columns per family member](images/calendar-people.png)

## Add calendars

In the [[web portal|The Web Portal]] or on-device Settings, open **Calendar** and add sources.
There are two kinds:

| Kind | What you give it | Good for |
| --- | --- | --- |
| **Home Assistant** | A `calendar.*` entity, e.g. `calendar.family` | Anything HA already has: Google, CalDAV, Outlook, Local Calendar |
| **ICS feed** | An `http://`, `https://` or `webcal://` URL | Public feeds (holidays, school, sports) and calendars you don't want in HA |

- **Home Assistant** sources need a working [[Home Assistant connection|Home Assistant Controls]].
  The name and colour default to what HA has for the entity.
- **ICS feeds** are fetched once before they're added: **Test** reports the calendar's name and
  event count, and the button then becomes **Add**. A feed's URL can contain a secret (Google's
  "secret address" does); YAHK never shows it again after it's saved.

Each source has a **name**, a **colour**, an **on/off** switch and, optionally, the person it
**belongs to** (from [[People]]). To change a URL or entity, delete the source and add it again.

Then put **Calendar** on the swipe row (or a menu) in **Screens & Order** — see
[[Navigation & Gestures]]. It isn't placed anywhere until you do. On the swipe row it sits just
right of Home unless you reorder it.

### Options

| Option | What it does |
| --- | --- |
| **ICS refresh interval** | How often ICS feeds are fetched again: 15 minutes to 24 hours (default 30 minutes). Feeds that support it answer "not modified", which costs almost nothing |
| **Show upcoming events when idle** | The glance on the idle Home screen (below). On by default |
| **Default view** | The view the Calendar screen opens in: Day, 3 days, Week (default), Month, or People |

Home Assistant 2026.5 and newer push calendar changes to YAHK as they happen, so the interval
only matters for HA calendars on an older Home Assistant, which YAHK polls at the same rate.

## The Calendar screen

- **‹ Today ›** pages back and forward by the view's length; **Today** jumps back.
- **Day / 3-Day / Week / Month / People** switches the view.
  - **Week** shows seven columns with an all-day row on top, opened a little before the current
    hour, with a white line at the current time. On a portrait screen it shows **3 days**
    instead — seven columns don't fit.
  - **Day** adds an agenda of the following days beside the hours (below them in portrait). The
    event happening now is marked **Now**.
  - **Month** shows each day's events as chips; multi-day events stretch across days. On a narrow
    portrait screen days show dots, and tapping a day lists its events under the month.
  - **People** shows each visible calendar in its own side-by-side colour-coded column with its
    avatar, event count, and a quick-add **`+`** button on writable HA calendars. Switch between
    **Cards** (glanceable wall-board layout, default) and **Timeline** (shared 24-hour grid with
    live now line) right from the sub-bar.
- **Today's meals strip** — when [[Recipes (Mealie)|Recipes (Mealie)]] is configured and has meals
  planned for today, they appear in a compact banner below the header.
- **Events are filled in their calendar's colour**, and ones that have already ended are dimmed.
  A tentative event is drawn as an outline.
- **The calendar pills** under the header show every source in its colour, with its initial. Tap
  one to hide it from the screen for now (it turns into an outline); tap again to bring it back.
  This doesn't change Settings.
- **Tap an event** for its details: time, location, notes, and (on writable HA calendars)
  **Edit event** and two-tap **Delete event** actions.

## Creating, editing & deleting events

When at least one enabled Home Assistant calendar supports creating, updating, or deleting events:

- **Create by touch:** Tap **`+ Add`** in the header, tap any empty hour slot in **Day / 3-Day /
  Week / People (Timeline)**, tap **`+`** in a person's column header, or tap **Add event** in a
  Month day sheet. Pick the calendar, all-day or start/end times with quick duration chips
  (`30m`–`3h`), optional **Repeat** presets (`Daily`, `Weekdays`, `Weekly`, `Monthly`, `Yearly`),
  location, and notes.
- **Create by voice:** When an Assist voice satellite is active, tap the **microphone** button in
  the header or **Speak it** inside the New Event sheet to hand off directly to Home Assistant
  Assist with your writable calendars and selected date/time as context.
- **Edit in place:** Tap any event → **Edit event** to update its title, timing, location, notes,
  or recurrence. For recurring events, choose **Apply to: This event** or **This & future**.
- **Delete:** Tap any event → **Delete event** → **Tap again to delete** (two-tap confirmation).

![Edit event sheet with recurring scope and repeat presets](images/calendar-edit.png)

When a source can't be read, the screen keeps the events it last had and shows a banner under
the header saying which source and why — amber when it's showing older events, red when it has
none (for example *Calendar not found at this URL*).

## The idle glance

The Home screen, where the kiosk returns when idle, shows up to **three** upcoming events from
now to the end of tomorrow on a frosted card above the timer pill, grouped under **Today** and
**Tomorrow** — today's all-day events first, and the one happening now marked **Now**. When Calendar is on the swipe
row, tapping the glance opens it. It hides itself when there's nothing coming up, no source is on, or the option is off.

## Troubleshooting

- **A Home Assistant source says *Entity not found in Home Assistant*** — check the entity ID in
  HA (Developer Tools → States). It must start with `calendar.`.
- **A Home Assistant source says *Can't reach Home Assistant*** — the HA connection itself is
  down; see [[Home Assistant Controls]].
- **An ICS source says *Calendar not found at this URL* or *The server refused the calendar*** —
  the URL is wrong or private. Open it in a browser; it should download a `.ics` file. YAHK
  doesn't retry these until the next refresh.
- **An ICS source says *Can't reach the calendar server* or *timed out*** — a network problem.
  YAHK keeps the last events it had and retries after 1, 2, 4… minutes.
- **An ICS source says *Calendar is larger than 10 MB*** — YAHK won't load feeds over 10 MB.
  Many servers can export a shorter range.
- **Events are at the wrong time** — check the kiosk's **Timezone** in
  [[Display & Night Mode]].

## On Android

Calendar works the same on an [[Android Tablet]]. The one difference: YAHK's timezone setting
has no effect there, so event times follow the tablet's own timezone. Set it in Android's
settings.
