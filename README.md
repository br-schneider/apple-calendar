# apple-calendar

Read and write Apple Calendar from the command line on macOS, and an agent skill
that teaches Claude Code to use it.

Built on EventKit, the framework Calendar.app itself uses.

## Why not AppleScript

Most Apple Calendar tooling drives Calendar.app through AppleScript or JXA. That
works for trivial things and falls apart for real ones.

Measured on the same machine, same calendar, a two week event query:

| Approach | Time |
|---|---|
| JXA `whose` clause against Calendar.app | ~96 seconds |
| EventKit predicate | ~5 milliseconds |

AppleScript also brings a date-handling trap. The usual way to build a date is to
mutate `current date`, setting year, then month, then day. If today is the 31st
and you set the month to one with 30 days, the date rolls into the next month
before the day is ever assigned, so asking for September 15 silently gives you
October 15. Working in Swift with real date components avoids the whole class of
bug.

## Install

Requires macOS 14 or later and the Xcode command line tools.

```
git clone https://github.com/br-schneider/apple-calendar
cd apple-calendar
make
make check
```

`make check` verifies the build and confirms calendar access. The first run
prompts for Calendars permission, or you can grant it under System Settings >
Privacy & Security > Calendars.

To use it as a Claude Code skill:

```
make install-link
```

That symlinks the checkout into `~/.claude/skills/apple-calendar`.

## Choose where new events land

`add` will not guess a calendar, so tell it once which one is yours:

```
cal config default-calendar Personal
```

That writes `default_calendar` to `~/.config/apple-calendar/config`
(`$XDG_CONFIG_HOME/apple-calendar/config` when that is set), after checking the
calendar exists and is writable. `cal config` on its own prints the file, its
contents, and the calendar `add` would use right now.

Per event, `--calendar NAME` wins over the config file, and the
`CAL_DEFAULT_CALENDAR` environment variable sits between the two. With none of
them set, `add` fails with a message rather than picking something for you.
Guessing is the behaviour worth avoiding here: the cost of a wrong guess is a
personal event on a calendar your colleagues can read.

## Usage

```
cal calendars
cal config
cal events --days 7
cal events --from 2026-09-01 --to 2026-09-07 --calendar Work
cal search dentist
cal show <event-id>
cal add "Dentist" "2026-08-12 14:00" 45m --location "Market St" --alarm 30
cal add "Standup" "tomorrow 09:30" 15m --repeat "FREQ=WEEKLY;BYDAY=MO,WE,FR"
cal add "Conference" 2026-09-30 --all-day
cal edit <event-id> --start "2026-08-12 16:00"
cal delete <event-id> --on 2026-08-12 --span this
cal free tomorrow --between 09:00-18:00 --min 45
```

Every read command takes `--json`.

### Dates

`2026-08-12 14:00`, `2026-08-12`, `today`, `tomorrow`, `now`, `+3d`,
`tomorrow 09:30`.

### Durations

`30m`, `90m`, `1h`, `2h`, `1d`. The end argument to `add` accepts either a
duration or an absolute time.

### Recurrence

`FREQ` (DAILY, WEEKLY, MONTHLY, YEARLY), `INTERVAL`, `COUNT`, `UNTIL`, `BYDAY`,
`BYMONTHDAY`.

```
--repeat "FREQ=WEEKLY;BYDAY=MO,WE,FR;COUNT=10"
--repeat "FREQ=MONTHLY;BYMONTHDAY=15;UNTIL=2027-01-01"
--repeat "FREQ=DAILY;INTERVAL=2"
```

## Timezones

Without `--timezone`, times mean whatever timezone the Mac is currently in. Pass
an IANA zone for anything happening elsewhere:

```
cal add "Dinner" "2026-08-11 19:00" 90m --timezone Europe/Rome
cal events --from 2026-08-11 --days 3 --timezone Europe/Rome
```

Times are parsed as local to that zone, stored as the correct absolute instant,
and the event is tagged with the zone. Creating an event in a zone other than
the machine's prints both readings so it can be verified:

```
created: Tue 2026-08-11 19:00-20:30  Dinner  [iCloud]  Europe/Rome (GMT+2)
    Tue 2026-08-11 12:00-13:30  America/Chicago (CDT), where this Mac is now
```

An unrecognised zone is rejected with suggestions rather than silently falling
back to local time.

## Repeating events

`edit` and `delete` will not touch a repeating event until you say what you mean:

- `--span this` for a single occurrence
- `--span future` for that occurrence and everything after it
- `--on YYYY-MM-DD` to choose which occurrence

Without `--on`, an event id resolves to the first occurrence in the series.

## Limitations

**No invitees.** EventKit exposes attendees read-only. Existing attendees and
their response status show up in `cal show`, but events cannot be created with
guests and no invitations can be sent. Anything that needs to invite people has
to go through Google Calendar, Exchange or similar.

**Read-only calendars.** Subscribed, holiday and birthday calendars reject
writes. `cal calendars` marks each one `rw` or `ro`.

## License

MIT
