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
| **Import from phone** | Let paired phones add events to writable Home Assistant calendars. Off by default |

Home Assistant 2026.5 and newer push calendar changes to YAHK as they happen, so the interval
only matters for HA calendars on an older Home Assistant, which YAHK polls at the same rate.

## Import from phone

You need a **writable Home Assistant calendar** and a phone that can reach the kiosk on
your home Wi-Fi. You don't need a phone app or AI to enter events manually. The phone can
show a photo or read text from a digital PDF for reference while you type.

### Set up Home Assistant

1. Choose a calendar that lets you **create** events. If you don't have one, go to
   **Settings → Devices & services → Add integration** and add
   [Local Calendar](https://www.home-assistant.io/integrations/local_calendar/).
   Try adding an event to it in Home Assistant first. Read-only calendars and ICS feeds
   can't receive imports.
2. Make sure the account YAHK uses can create events on that calendar. For manual entry,
   that's all you need in Home Assistant.

**Optional: have AI suggest events.** Choose the setup that matches your documents:

| Input | What to configure in Home Assistant |
| --- | --- |
| Pasted text or a PDF with selectable text | Add an [AI integration](https://www.home-assistant.io/integrations/ai_task/) that provides an `ai_task.*` entity supporting structured data generation. Go to **Settings → System → AI → AI suggestions → Data generation tasks**, select that entity and **Save**. |
| Camera photos, screenshots or PDFs with scanned pages | Complete the text setup above. The selected model must also **read JPEG attachments**. Enable [Media source](https://www.home-assistant.io/integrations/media_source/) (included in `default_config`) with a writable `local` media directory. Home Assistant requires an **administrator account** for the token YAHK uses to upload and remove temporary images. |

YAHK calls `ai_task.generate_data` using Home Assistant's preferred **data** task, not
an Assist conversation agent or an image generator. Configure the provider in Home Assistant,
not on the phone. If you don't want to give the kiosk administrator access, use text
extraction or manual entry instead of sending images.

### Set up YAHK and pair a phone

1. In YAHK Settings or the [[web portal|The Web Portal]], open **Home Assistant** and
   [connect with your HA URL and long-lived access token](Home-Assistant-Controls#connect-home-assistant).
   Never enter that token on the phone import page.
2. In **Settings → Calendar**, add and enable the Home Assistant `calendar.*` source,
   then turn on **Import from phone**. In **Screens & Order**, put Calendar on the
   swipe row or a menu if it isn't already there.
3. Open **Calendar** on the kiosk and tap **Import from phone** (the QR icon on narrow
   screens). Scan the code with your phone's camera. Each code works once for five
   minutes. Reopen the dialog for another phone.
4. Bookmark the page **after** pairing. Use the same browser and address to return for
   30 days. The printed address, such as `http://yahk.local:8090/calendar/import`,
   opens the page but can't pair a new browser by itself.

Use only a trusted home network: the page uses **HTTP**, not HTTPS. A paired phone can
add events to **any enabled writable calendar**, but pairing doesn't grant settings
access. To disconnect all phones, choose **Settings → Calendar → Revoke all paired
phones** or turn off **Import from phone**.

### Review and add events

Take a photo, choose a photo or PDF (up to **10 MB** and **5 PDF pages**), paste a
schedule, or choose **Enter manually**. The phone reads digital PDFs locally. If any
page has no text, it renders the pages as images instead.

**Analyze with AI** requires consent for each submission. Home Assistant may send the
text or images to a cloud provider. For images, YAHK first checks that it can upload
and delete a test image, then removes the temporary pages after processing. If cleanup
fails, check Home Assistant's local media folder under `yahk_tmp`.

Select a destination and check the titles, dates, **kiosk time zone**, and any warnings.
For all-day events, enter the **last day included**. Deselect unwanted events, then tap
**Add N selected events** to create up to 20 events. If only some succeed, those stay
locked; correct and retry the failed ones. If the connection drops before you see the
result, check the calendar before retrying to avoid duplicates.

### If import isn't available

- **No QR button:** Check that Home Assistant is connected, the source is enabled and
  the kiosk can create events on it. Seeing events doesn't mean the calendar is writable.
- **Phone can't connect:** Check that Wi-Fi allows access to the kiosk on port `8090`.
  If `.local` doesn't resolve, use the kiosk's IP address. Scan again if the address
  changed, the browser cleared its cookies or access expired.
- **No AI option:** Check that an available `ai_task.*` entity supports data generation.
  If text works but photos fail, check the preferred model's image support, local media
  and upload/delete permissions. You can still enter events manually.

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
  - **People** shows a side-by-side column per person, with their avatar, colour, event count,
    and a quick-add **`+`** button that creates on their first writable HA calendar. A calendar
    joins its person's column when you set **Belongs to** on it in Settings (see
    [Add calendars](#add-calendars)); one with no person keeps a column of its own. An event on
    several people's calendars (an invite they share) is drawn once: in **Timeline** as one block
    across neighbouring columns, or with a shared icon naming the others; in **Cards** in each
    column with "With …" under it. Switch between **Cards** (glanceable wall-board layout,
    default) and **Timeline** (shared 24-hour grid with live now line) right from the sub-bar.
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
