---
name: apple-calendar
description: Read and write Apple Calendar (Calendar.app) on macOS from the command line. List calendars, show what is scheduled, search events, create and edit and delete events including repeating ones, and find free time slots. Use when the user asks to add something to their calendar, check what they have on, find an open slot, move or cancel an event, or asks what their week looks like.
user_invocable: true
---

# Apple Calendar

A compiled Swift tool over EventKit, the same framework Calendar.app itself
uses. Every command runs in well under a second.

Do not reach for AppleScript or JXA here. Querying events through Calendar.app's
scripting interface takes roughly 90 seconds for a two week window on one
calendar. The same query through EventKit takes 5 milliseconds. That gap is why
this tool exists.

## Setup

The binary is gitignored, so build it once per checkout:

```
cd {baseDir} && make
```

`make check` confirms the build works and calendar access is granted. If access
is denied, grant Calendars to the terminal or agent in System Settings >
Privacy & Security > Calendars.

Run everything as `{baseDir}/bin/cal <command>`.

Check `cal config` early in a session that will create events. It reports which
calendar `add` writes to, and `add` refuses to run until that is settled. See
[Where new events land](#where-new-events-land).

## Commands

| Command | Purpose |
|---|---|
| `cal calendars` | List calendars with read/write status |
| `cal events [--days N]` | What is scheduled |
| `cal search <query>` | Find events by title, location or notes |
| `cal show <id>` | Full detail for one event |
| `cal add <title> <start> [end\|duration]` | Create an event |
| `cal edit <id> [--title ...] [--start ...]` | Change an event |
| `cal delete <id>` | Remove an event |
| `cal free [date]` | Open slots on a day |
| `cal config [default-calendar <name>]` | Show or set which calendar `add` writes to |

Add `--json` to any read command for structured output. Every listing prints the
event id under each entry, which is what `show`, `edit` and `delete` take.

## Dates and durations

Accepted date forms: `2026-08-12 14:00`, `2026-08-12`, `today`, `tomorrow`,
`now`, `+3d`, `tomorrow 09:30`.

Durations: `30m`, `90m`, `1h`, `2h`, `1d`. The third argument to `add` takes
either an end time or a duration, so both of these work:

```
bin/cal add "Dentist" "2026-08-12 14:00" 45m
bin/cal add "Dentist" "2026-08-12 14:00" "2026-08-12 14:45"
```

Omit it entirely and the event runs an hour.

## Timezones, which matter more than they look

Without `--timezone`, every time you type means this Mac's current timezone. That
is right for everyday use and wrong for travel. Booking a 19:00 dinner in Italy
while the Mac sits in Chicago creates a 19:00 Chicago event, which is 02:00 the
next morning in Italy.

Whenever an event happens somewhere else, pass the IANA zone of the place:

```
bin/cal add "Dinner" "2026-08-11 19:00" 90m --timezone Europe/Rome
```

The tool then parses the time as Rome local, stores the correct absolute
instant, tags the event with that zone, and prints both readings so the result
can be checked at a glance:

```
created: Tue 2026-08-11 19:00-20:30  Dinner  [iCloud]  Europe/Rome (GMT+2)
    Tue 2026-08-11 12:00-13:30  America/Chicago (CDT), where this Mac is now
```

The flag works on read commands too, which is the natural way to look at a trip:

```
bin/cal events --from 2026-08-11 --days 3 --timezone Europe/Rome
```

Confirmation emails usually state the time in the venue's local zone, so take
the number as written and pass the venue's timezone rather than converting by
hand. If a booking site also shows the time in the user's home zone, use it to
check the two-line output agrees.

## Creating events

```
bin/cal add "Dentist" "2026-08-12 14:00" 45m \
  --location "Market St" --alarm 30 --notes "bring insurance card"

bin/cal add "Standup" "tomorrow 09:30" 15m --calendar Work \
  --repeat "FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR"

bin/cal add "Flight to SFO" 2026-09-30 --all-day
```

Recurrence accepts `FREQ` (DAILY, WEEKLY, MONTHLY, YEARLY), `INTERVAL`, `COUNT`,
`UNTIL`, `BYDAY`, `BYMONTHDAY`. Setting both `COUNT` and `UNTIL` is rejected.

## Repeating events are guarded

`edit` and `delete` refuse to touch a repeating event until you say what you
mean:

- `--span this` changes or removes one occurrence
- `--span future` changes or removes that occurrence and everything after it
- `--on YYYY-MM-DD` picks which occurrence you mean

Without `--on`, an id resolves to the first occurrence in the series, so always
pass `--on` when the user means a specific date. This guard exists because the
common failure mode in calendar tooling is deleting an entire recurring series
when the user asked to cancel one meeting.

```
bin/cal delete <id> --on 2026-08-12 --span this
```

## Moving an event keeps its length

`edit --start` shifts the event and preserves its duration. Pass `--end` as well
only when the length should change too.

## What this cannot do

**Invitees.** EventKit exposes attendees read-only, so no tool built on it can
add or email participants. `show` displays existing attendees and their response
status, but creating an event with guests is not possible here. Use a Google
Calendar or Exchange integration for anything that needs to send invitations.

**Read-only calendars.** Subscribed calendars, holiday calendars and birthday
calendars reject writes. `cal calendars` marks each one `rw` or `ro`. Check
before trying to write.

## Where new events land

`add` never guesses a calendar, because guessing wrong puts a personal event on
a shared work calendar. It takes the first of these that is set:

1. `--calendar NAME` on the command, for this event only
2. the `CAL_DEFAULT_CALENDAR` environment variable
3. `default_calendar` in `~/.config/apple-calendar/config`

With none of them set, `add` refuses and says so. Set the default once:

```
bin/cal config default-calendar Personal
```

`cal config` with no arguments prints the config file path, what is in it, and
which calendar `add` would use right now. Setting a default checks that the
calendar exists and is writable before saving, and stores its canonical name.

Do not infer a calendar from context: not from where similar events already
sit, not from the venue, not from whether the event looks work-shaped. Matching
a new event to its neighbours is exactly the guess that lands a personal
evening on a shared calendar. Use the configured default, or ask.

Names are matched case-insensitively, and a calendar id also works. Run
`cal calendars` to see what is available and which ones are writable.
