import EventKit
import Foundation

let toolName = "cal"

struct ExitError: Error {
    let message: String
    let code: Int32
    init(_ message: String, code: Int32 = 1) {
        self.message = message
        self.code = code
    }
}

func fail(_ message: String, code: Int32 = 1) -> ExitError {
    ExitError(message, code: code)
}

let homeTimeZone = TimeZone.current

var workingCalendar: Foundation.Calendar = {
    var c = Foundation.Calendar.current
    c.timeZone = TimeZone.current
    return c
}()

func posixFormatter(_ format: String) -> DateFormatter {
    let f = DateFormatter()
    f.dateFormat = format
    f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = TimeZone.current
    f.isLenient = false
    return f
}

let dateTimeIn = posixFormatter("yyyy-MM-dd HH:mm")
let dateTimeInT = posixFormatter("yyyy-MM-dd'T'HH:mm")
let dateOnlyIn = posixFormatter("yyyy-MM-dd")
let timeOnlyIn = posixFormatter("HH:mm")

let displayDateTime = posixFormatter("EEE yyyy-MM-dd HH:mm")
let displayDate = posixFormatter("EEE yyyy-MM-dd")
let displayTime = posixFormatter("HH:mm")

let homeDateTime = posixFormatter("EEE yyyy-MM-dd HH:mm")
let homeTime = posixFormatter("HH:mm")

let isoOut: ISO8601DateFormatter = {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime]
    f.timeZone = TimeZone.current
    return f
}()

func resolveTimeZone(_ name: String) throws -> TimeZone {
    if let zone = TimeZone(identifier: name) { return zone }
    if let zone = TimeZone(abbreviation: name.uppercased()) { return zone }
    let suggestions = TimeZone.knownTimeZoneIdentifiers
        .filter { $0.range(of: name, options: .caseInsensitive) != nil }
        .prefix(8)
    var message = "unknown timezone '\(name)' (use an IANA identifier like Europe/Rome)"
    if !suggestions.isEmpty {
        message += "\ndid you mean: \(suggestions.joined(separator: ", "))"
    }
    throw fail(message)
}

var explicitTimeZone: TimeZone?

func useTimeZone(_ zone: TimeZone) {
    explicitTimeZone = zone
    workingCalendar.timeZone = zone
    for formatter in [dateTimeIn, dateTimeInT, dateOnlyIn, timeOnlyIn, displayDateTime, displayDate, displayTime] {
        formatter.timeZone = zone
    }
    isoOut.timeZone = zone
}

func zoneLabel(_ zone: TimeZone, at moment: Date) -> String {
    let abbreviation = zone.abbreviation(for: moment) ?? ""
    return abbreviation.isEmpty ? zone.identifier : "\(zone.identifier) (\(abbreviation))"
}

func startOfDay(_ date: Date) -> Date {
    workingCalendar.startOfDay(for: date)
}

let homeCalendar: Foundation.Calendar = {
    var c = Foundation.Calendar.current
    c.timeZone = homeTimeZone
    return c
}()

func allDayAnchor(_ date: Date) -> Date {
    let parts = workingCalendar.dateComponents([.year, .month, .day], from: date)
    var wanted = DateComponents()
    wanted.year = parts.year
    wanted.month = parts.month
    wanted.day = parts.day
    return homeCalendar.date(from: wanted) ?? homeCalendar.startOfDay(for: date)
}

func addDays(_ date: Date, _ days: Int) -> Date {
    workingCalendar.date(byAdding: .day, value: days, to: date) ?? date
}

func relativeShift(_ token: String, from base: Date) -> Date? {
    let pattern = #"^([+-])(\d+)([dwmhy])$"#
    guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
    let range = NSRange(token.startIndex..<token.endIndex, in: token)
    guard let m = re.firstMatch(in: token, range: range), m.numberOfRanges == 4 else { return nil }
    func group(_ i: Int) -> String {
        guard let r = Range(m.range(at: i), in: token) else { return "" }
        return String(token[r])
    }
    let sign = group(1) == "-" ? -1 : 1
    guard let amount = Int(group(2)) else { return nil }
    let value = sign * amount
    switch group(3).lowercased() {
    case "d": return workingCalendar.date(byAdding: .day, value: value, to: base)
    case "w": return workingCalendar.date(byAdding: .weekOfYear, value: value, to: base)
    case "m": return workingCalendar.date(byAdding: .month, value: value, to: base)
    case "h": return workingCalendar.date(byAdding: .hour, value: value, to: base)
    case "y": return workingCalendar.date(byAdding: .year, value: value, to: base)
    default: return nil
    }
}

func namedDay(_ token: String) -> Date? {
    switch token.lowercased() {
    case "today": return startOfDay(Date())
    case "tomorrow": return addDays(startOfDay(Date()), 1)
    case "yesterday": return addDays(startOfDay(Date()), -1)
    case "now": return Date()
    default: return nil
    }
}

func parseMoment(_ input: String) throws -> Date {
    let raw = input.trimmingCharacters(in: .whitespaces)
    if raw.isEmpty { throw fail("empty date") }

    if let d = dateTimeIn.date(from: raw) { return d }
    if let d = dateTimeInT.date(from: raw) { return d }
    if let d = dateOnlyIn.date(from: raw) { return d }
    if let d = namedDay(raw) { return d }
    if let d = relativeShift(raw, from: Date()) { return d }

    let parts = raw.split(separator: " ", maxSplits: 1).map(String.init)
    if parts.count == 2 {
        let dayPart = parts[0]
        let timePart = parts[1]
        let base = namedDay(dayPart) ?? relativeShift(dayPart, from: startOfDay(Date())) ?? dateOnlyIn.date(from: dayPart)
        if let base = base, let t = timeOnlyIn.date(from: timePart) {
            let tc = workingCalendar.dateComponents([.hour, .minute], from: t)
            if let merged = workingCalendar.date(bySettingHour: tc.hour ?? 0, minute: tc.minute ?? 0, second: 0, of: base) {
                return merged
            }
        }
    }

    throw fail("""
        could not parse date '\(input)'
        accepted: 'YYYY-MM-DD HH:mm', 'YYYY-MM-DD', today, tomorrow, now, '+3d', 'tomorrow 09:30'
        """)
}

func parseDuration(_ input: String) -> TimeInterval? {
    let raw = input.trimmingCharacters(in: .whitespaces).lowercased()
    guard let re = try? NSRegularExpression(pattern: #"^(\d+(?:\.\d+)?)(m|min|h|hr|hour|hours|d)$"#) else { return nil }
    let range = NSRange(raw.startIndex..<raw.endIndex, in: raw)
    guard let m = re.firstMatch(in: raw, range: range) else { return nil }
    guard let numRange = Range(m.range(at: 1), in: raw), let unitRange = Range(m.range(at: 2), in: raw) else { return nil }
    guard let value = Double(raw[numRange]) else { return nil }
    switch String(raw[unitRange]) {
    case "m", "min": return value * 60
    case "h", "hr", "hour", "hours": return value * 3600
    case "d": return value * 86400
    default: return nil
    }
}

func humanDuration(_ seconds: TimeInterval) -> String {
    let total = Int(seconds.rounded())
    let h = total / 3600
    let m = (total % 3600) / 60
    if h > 0 && m > 0 { return "\(h)h\(m)m" }
    if h > 0 { return "\(h)h" }
    return "\(m)m"
}

final class Args {
    private var flags: [String: String] = [:]
    private(set) var positional: [String] = []
    private let booleanFlags: Set<String> = ["all-day", "allday", "json", "force", "quiet", "include-all-day"]

    init(_ argv: [String]) throws {
        var i = 0
        while i < argv.count {
            let token = argv[i]
            if token.hasPrefix("--") {
                let name = String(token.dropFirst(2))
                if name.contains("=") {
                    let bits = name.split(separator: "=", maxSplits: 1).map(String.init)
                    flags[bits[0]] = bits.count > 1 ? bits[1] : ""
                } else if booleanFlags.contains(name) {
                    flags[name] = "true"
                } else {
                    guard i + 1 < argv.count else { throw fail("flag --\(name) needs a value") }
                    flags[name] = argv[i + 1]
                    i += 1
                }
            } else {
                positional.append(token)
            }
            i += 1
        }
    }

    func string(_ name: String) -> String? { flags[name] }

    func bool(_ name: String) -> Bool {
        guard let v = flags[name] else { return false }
        return v.isEmpty || v == "true" || v == "yes"
    }

    func int(_ name: String) throws -> Int? {
        guard let v = flags[name] else { return nil }
        guard let n = Int(v) else { throw fail("--\(name) expects a number, got '\(v)'") }
        return n
    }

    func requirePositional(_ index: Int, _ label: String) throws -> String {
        guard index < positional.count else { throw fail("missing required argument: \(label)") }
        return positional[index]
    }

    var isJSON: Bool { bool("json") }
}

func configPath() -> String {
    let env = ProcessInfo.processInfo.environment
    if let explicit = env["CAL_CONFIG"], !explicit.isEmpty { return explicit }
    let base = env["XDG_CONFIG_HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? (NSHomeDirectory() + "/.config")
    return base + "/apple-calendar/config"
}

func readConfig() -> [String: String] {
    guard let text = try? String(contentsOfFile: configPath(), encoding: .utf8) else { return [:] }
    var settings: [String: String] = [:]
    for rawLine in text.split(separator: "\n", omittingEmptySubsequences: false) {
        let line = rawLine.trimmingCharacters(in: .whitespaces)
        if line.isEmpty || line.hasPrefix("#") { continue }
        let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 2, !parts[0].isEmpty else { continue }
        settings[parts[0]] = parts[1]
    }
    return settings
}

func writeConfig(_ settings: [String: String]) throws {
    let path = configPath()
    let directory = (path as NSString).deletingLastPathComponent
    do {
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
    } catch {
        throw fail("could not create \(directory): \(error.localizedDescription)")
    }
    let body = settings.keys.sorted().map { "\($0) = \(settings[$0] ?? "")" }.joined(separator: "\n")
    do {
        try (body + "\n").write(toFile: path, atomically: true, encoding: .utf8)
    } catch {
        throw fail("could not write \(path): \(error.localizedDescription)")
    }
}

struct DefaultCalendar {
    let name: String
    let source: String
}

func configuredDefaultCalendar() -> DefaultCalendar? {
    if let name = ProcessInfo.processInfo.environment["CAL_DEFAULT_CALENDAR"], !name.isEmpty {
        return DefaultCalendar(name: name, source: "CAL_DEFAULT_CALENDAR")
    }
    if let name = readConfig()["default_calendar"], !name.isEmpty {
        return DefaultCalendar(name: name, source: configPath())
    }
    return nil
}

func grantedStore() throws -> EKEventStore {
    let store = EKEventStore()
    let semaphore = DispatchSemaphore(value: 0)
    var granted = false
    var failure: Error?
    store.requestFullAccessToEvents { ok, error in
        granted = ok
        failure = error
        semaphore.signal()
    }
    semaphore.wait()
    if let failure = failure {
        throw fail("calendar access error: \(failure.localizedDescription)")
    }
    guard granted else {
        throw fail("""
            calendar access denied
            grant it in System Settings > Privacy & Security > Calendars for the app running this command
            """, code: 2)
    }
    return store
}

func resolveCalendar(_ store: EKEventStore, named name: String, requireWritable: Bool) throws -> EKCalendar {
    let all = store.calendars(for: .event)
    let match = all.first { $0.title.compare(name, options: .caseInsensitive) == .orderedSame }
        ?? all.first { $0.calendarIdentifier == name }
    guard let calendar = match else {
        let names = all.map { $0.title }.sorted().joined(separator: ", ")
        throw fail("no calendar named '\(name)'\navailable: \(names)")
    }
    if requireWritable && !calendar.allowsContentModifications {
        throw fail("calendar '\(calendar.title)' is read-only")
    }
    return calendar
}

func resolveCalendars(_ store: EKEventStore, spec: String?) throws -> [EKCalendar]? {
    guard let spec = spec else { return nil }
    let names = spec.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
    return try names.map { try resolveCalendar(store, named: $0, requireWritable: false) }
}

func findEvent(_ store: EKEventStore, id: String, on occurrenceDay: String?) throws -> EKEvent {
    if let day = occurrenceDay {
        let dayStart = startOfDay(try parseMoment(day))
        let dayEnd = addDays(dayStart, 1)
        let predicate = store.predicateForEvents(withStart: dayStart, end: dayEnd, calendars: nil)
        let matches = store.events(matching: predicate).filter {
            $0.eventIdentifier == id || $0.eventIdentifier?.hasPrefix(id) == true
        }
        if let hit = matches.first { return hit }
        throw fail("no occurrence of '\(id)' on \(displayDate.string(from: dayStart))")
    }

    if let direct = store.event(withIdentifier: id) { return direct }

    let windowStart = addDays(startOfDay(Date()), -400)
    let windowEnd = addDays(startOfDay(Date()), 400)
    let predicate = store.predicateForEvents(withStart: windowStart, end: windowEnd, calendars: nil)
    if let hit = store.events(matching: predicate).first(where: { $0.eventIdentifier == id }) {
        return hit
    }
    throw fail("no event with id '\(id)' (searched today +/- 400 days)")
}

func recurrenceRule(from spec: String) throws -> EKRecurrenceRule {
    var frequency: EKRecurrenceFrequency = .daily
    var interval = 1
    var count: Int?
    var until: Date?
    var daysOfWeek: [EKRecurrenceDayOfWeek]?
    var daysOfMonth: [NSNumber]?

    let weekdayMap: [String: EKWeekday] = [
        "SU": .sunday, "MO": .monday, "TU": .tuesday, "WE": .wednesday,
        "TH": .thursday, "FR": .friday, "SA": .saturday,
    ]

    for chunk in spec.uppercased().split(separator: ";") {
        let pair = chunk.split(separator: "=", maxSplits: 1).map(String.init)
        guard pair.count == 2 else { throw fail("bad recurrence segment '\(chunk)'") }
        let key = pair[0]
        let value = pair[1]
        switch key {
        case "FREQ":
            switch value {
            case "DAILY": frequency = .daily
            case "WEEKLY": frequency = .weekly
            case "MONTHLY": frequency = .monthly
            case "YEARLY": frequency = .yearly
            default: throw fail("unsupported FREQ '\(value)' (use DAILY, WEEKLY, MONTHLY, YEARLY)")
            }
        case "INTERVAL":
            guard let n = Int(value), n > 0 else { throw fail("INTERVAL must be a positive number") }
            interval = n
        case "COUNT":
            guard let n = Int(value), n > 0 else { throw fail("COUNT must be a positive number") }
            count = n
        case "UNTIL":
            until = try parseMoment(value.replacingOccurrences(of: "T", with: " "))
        case "BYDAY":
            daysOfWeek = try value.split(separator: ",").map { token in
                guard let day = weekdayMap[String(token)] else {
                    throw fail("bad BYDAY value '\(token)' (use SU,MO,TU,WE,TH,FR,SA)")
                }
                return EKRecurrenceDayOfWeek(day)
            }
        case "BYMONTHDAY":
            daysOfMonth = try value.split(separator: ",").map { token in
                guard let n = Int(token) else { throw fail("bad BYMONTHDAY value '\(token)'") }
                return NSNumber(value: n)
            }
        default:
            throw fail("unsupported recurrence key '\(key)'")
        }
    }

    if count != nil && until != nil {
        throw fail("recurrence cannot set both COUNT and UNTIL")
    }
    var end: EKRecurrenceEnd?
    if let count = count { end = EKRecurrenceEnd(occurrenceCount: count) }
    if let until = until { end = EKRecurrenceEnd(end: until) }

    return EKRecurrenceRule(
        recurrenceWith: frequency,
        interval: interval,
        daysOfTheWeek: daysOfWeek,
        daysOfTheMonth: daysOfMonth,
        monthsOfTheYear: nil,
        weeksOfTheYear: nil,
        daysOfTheYear: nil,
        setPositions: nil,
        end: end
    )
}

func describeRecurrence(_ event: EKEvent) -> String? {
    guard let rule = event.recurrenceRules?.first else { return nil }
    var parts: [String] = []
    switch rule.frequency {
    case .daily: parts.append("daily")
    case .weekly: parts.append("weekly")
    case .monthly: parts.append("monthly")
    case .yearly: parts.append("yearly")
    @unknown default: parts.append("custom")
    }
    if rule.interval > 1 { parts.append("every \(rule.interval)") }
    if let days = rule.daysOfTheWeek, !days.isEmpty {
        let names = ["", "SU", "MO", "TU", "WE", "TH", "FR", "SA"]
        parts.append(days.map { names[$0.dayOfTheWeek.rawValue] }.joined(separator: ","))
    }
    if let end = rule.recurrenceEnd {
        if end.occurrenceCount > 0 {
            parts.append("x\(end.occurrenceCount)")
        } else if let date = end.endDate {
            parts.append("until \(dateOnlyIn.string(from: date))")
        }
    }
    return parts.joined(separator: " ")
}

func eventDictionary(_ event: EKEvent) -> [String: Any] {
    var dict: [String: Any] = [
        "id": event.eventIdentifier ?? "",
        "title": event.title ?? "",
        "calendar": event.calendar.title,
        "allDay": event.isAllDay,
        "start": isoOut.string(from: event.startDate),
        "end": isoOut.string(from: event.endDate),
    ]
    if let location = event.location, !location.isEmpty { dict["location"] = location }
    if let notes = event.notes, !notes.isEmpty { dict["notes"] = notes }
    if let url = event.url { dict["url"] = url.absoluteString }
    if let zone = event.timeZone { dict["timeZone"] = zone.identifier }
    if let recurrence = describeRecurrence(event) { dict["recurrence"] = recurrence }
    if let attendees = event.attendees, !attendees.isEmpty {
        dict["attendees"] = attendees.map { attendee -> [String: Any] in
            var entry: [String: Any] = ["name": attendee.name ?? ""]
            entry["status"] = String(describing: attendee.participantStatus)
            if let url = attendee.url as URL? { entry["email"] = url.absoluteString.replacingOccurrences(of: "mailto:", with: "") }
            return entry
        }
    }
    return dict
}

func emitJSON(_ value: Any) throws {
    let data = try JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys])
    guard let text = String(data: data, encoding: .utf8) else { throw fail("could not encode JSON") }
    print(text)
}

func eventHeadline(_ event: EKEvent, showDate: Bool) -> String {
    let when: String
    if event.isAllDay {
        when = showDate ? "\(displayDate.string(from: event.startDate)) all-day" : "all-day"
    } else if showDate {
        when = "\(displayDateTime.string(from: event.startDate))-\(displayTime.string(from: event.endDate))"
    } else {
        when = "\(displayTime.string(from: event.startDate))-\(displayTime.string(from: event.endDate))"
    }
    var line = "\(when)  \(event.title ?? "(untitled)")  [\(event.calendar.title)]"
    if let location = event.location, !location.isEmpty { line += " @ \(location)" }
    if describeRecurrence(event) != nil { line += " ↻" }
    return line
}

func formatEventLine(_ event: EKEvent, showDate: Bool) -> String {
    eventHeadline(event, showDate: showDate) + "\n    \(event.eventIdentifier ?? "")"
}

func shiftedFromHome(_ event: EKEvent) -> Bool {
    guard let zone = explicitTimeZone else { return false }
    return zone.secondsFromGMT(for: event.startDate) != homeTimeZone.secondsFromGMT(for: event.startDate)
}

func homeEquivalentLine(_ event: EKEvent) -> String {
    let span = event.isAllDay
        ? homeDateTime.string(from: event.startDate)
        : "\(homeDateTime.string(from: event.startDate))-\(homeTime.string(from: event.endDate))"
    return "\(span)  \(zoneLabel(homeTimeZone, at: event.startDate)), where this Mac is now"
}

func printEvents(_ events: [EKEvent], json: Bool) throws {
    if json {
        try emitJSON(events.map(eventDictionary))
        return
    }
    if events.isEmpty {
        print("no events")
        return
    }
    var lastDay = ""
    for event in events {
        let day = displayDate.string(from: event.startDate)
        if day != lastDay {
            print(day)
            lastDay = day
        }
        print("  " + formatEventLine(event, showDate: false).replacingOccurrences(of: "\n    ", with: "\n      "))
    }
}

func sortedEvents(_ store: EKEventStore, from: Date, to: Date, calendars: [EKCalendar]?) -> [EKEvent] {
    let predicate = store.predicateForEvents(withStart: from, end: to, calendars: calendars)
    return store.events(matching: predicate).sorted { $0.startDate < $1.startDate }
}

func windowFrom(_ args: Args) throws -> (Date, Date) {
    let from = try args.string("from").map { startOfDay(try parseMoment($0)) } ?? startOfDay(Date())
    if let to = try args.string("to").map({ try parseMoment($0) }) {
        return (from, addDays(startOfDay(to), 1))
    }
    let days = try args.int("days") ?? 7
    guard days > 0 else { throw fail("--days must be positive") }
    return (from, addDays(from, days))
}

func commandCalendars(_ store: EKEventStore, _ args: Args) throws {
    let calendars = store.calendars(for: .event).sorted { $0.title < $1.title }
    if args.isJSON {
        try emitJSON(calendars.map { calendar in
            [
                "title": calendar.title,
                "id": calendar.calendarIdentifier,
                "writable": calendar.allowsContentModifications,
                "source": calendar.source.title,
            ] as [String: Any]
        })
        return
    }
    for calendar in calendars {
        let mode = calendar.allowsContentModifications ? "rw" : "ro"
        print("\(mode)  \(calendar.title)  (\(calendar.source.title))")
    }
}

func commandEvents(_ store: EKEventStore, _ args: Args) throws {
    let (from, to) = try windowFrom(args)
    let calendars = try resolveCalendars(store, spec: args.string("calendar"))
    try printEvents(sortedEvents(store, from: from, to: to, calendars: calendars), json: args.isJSON)
}

func commandSearch(_ store: EKEventStore, _ args: Args) throws {
    let query = try args.requirePositional(0, "query")
    let days = try args.int("days") ?? 365
    let from = try args.string("from").map { startOfDay(try parseMoment($0)) } ?? addDays(startOfDay(Date()), -30)
    let calendars = try resolveCalendars(store, spec: args.string("calendar"))
    let events = sortedEvents(store, from: from, to: addDays(from, days), calendars: calendars).filter { event in
        let haystack = [event.title, event.location, event.notes].compactMap { $0 }.joined(separator: " ")
        return haystack.range(of: query, options: .caseInsensitive) != nil
    }
    if args.isJSON {
        try emitJSON(events.map(eventDictionary))
        return
    }
    if events.isEmpty {
        print("no events matching '\(query)'")
        return
    }
    for event in events {
        print(formatEventLine(event, showDate: true))
    }
}

func commandShow(_ store: EKEventStore, _ args: Args) throws {
    let id = try args.requirePositional(0, "event-id")
    let event = try findEvent(store, id: id, on: args.string("on"))
    if args.isJSON {
        try emitJSON(eventDictionary(event))
        return
    }
    print("title:     \(event.title ?? "(untitled)")")
    print("calendar:  \(event.calendar.title)")
    if event.isAllDay {
        print("when:      \(displayDate.string(from: event.startDate)) (all-day)")
    } else {
        print("when:      \(displayDateTime.string(from: event.startDate)) - \(displayTime.string(from: event.endDate))")
        print("duration:  \(humanDuration(event.endDate.timeIntervalSince(event.startDate)))")
    }
    if let zone = event.timeZone {
        print("timezone:  \(zoneLabel(zone, at: event.startDate))")
        if zone.secondsFromGMT(for: event.startDate) != homeTimeZone.secondsFromGMT(for: event.startDate) {
            print("here:      \(homeEquivalentLine(event))")
        }
    }
    if let location = event.location, !location.isEmpty { print("location:  \(location)") }
    if let url = event.url { print("url:       \(url.absoluteString)") }
    if let recurrence = describeRecurrence(event) { print("repeats:   \(recurrence)") }
    if let attendees = event.attendees, !attendees.isEmpty {
        print("attendees:")
        for attendee in attendees {
            print("  - \(attendee.name ?? "(unknown)") [\(attendee.participantStatus.rawValue)]")
        }
    }
    if let notes = event.notes, !notes.isEmpty {
        print("notes:")
        for line in notes.split(separator: "\n", omittingEmptySubsequences: false) {
            print("  \(line)")
        }
    }
    print("id:        \(event.eventIdentifier ?? "")")
}

func addTargetCalendar(_ store: EKEventStore, _ args: Args) throws -> EKCalendar {
    if let explicit = args.string("calendar") {
        return try resolveCalendar(store, named: explicit, requireWritable: true)
    }
    guard let fallback = configuredDefaultCalendar() else {
        throw fail("""
            no calendar given and no default configured
            set one once with: \(toolName) config default-calendar <name>
            or pass --calendar <name> for this event
            \(toolName) calendars lists what is available
            """)
    }
    do {
        return try resolveCalendar(store, named: fallback.name, requireWritable: true)
    } catch let error as ExitError {
        throw fail("default calendar (from \(fallback.source)) is unusable: \(error.message)")
    }
}

func commandAdd(_ store: EKEventStore, _ args: Args) throws {
    let title = try args.requirePositional(0, "title")
    let startText = try args.requirePositional(1, "start")

    let calendar = try addTargetCalendar(store, args)
    let event = EKEvent(eventStore: store)
    event.calendar = calendar
    event.title = title

    let allDay = args.bool("all-day") || args.bool("allday")
    let start: Date
    do {
        start = try parseMoment(startText)
    } catch {
        let titleNamesACalendar = store.calendars(for: .event).contains {
            $0.title.compare(title, options: .caseInsensitive) == .orderedSame
        }
        guard titleNamesACalendar else { throw error }
        throw fail("""
            could not read '\(startText)' as a date, and '\(title)' is the name of a calendar
            the argument order changed: add <title> <start> [end|duration]
            the calendar now comes from --calendar '\(title)' or from \(toolName) config default-calendar
            """)
    }

    var end: Date
    if args.positional.count > 2 {
        let endText = args.positional[2]
        if let duration = parseDuration(endText) {
            end = start.addingTimeInterval(duration)
        } else {
            end = try parseMoment(endText)
        }
    } else if allDay {
        end = start
    } else {
        end = start.addingTimeInterval(3600)
    }

    if allDay {
        event.isAllDay = true
        event.startDate = allDayAnchor(start)
        event.endDate = allDayAnchor(end)
    } else {
        event.startDate = start
        event.endDate = end
    }

    guard event.endDate >= event.startDate else {
        throw fail("end (\(displayDateTime.string(from: event.endDate))) is before start (\(displayDateTime.string(from: event.startDate)))")
    }

    if let location = args.string("location") { event.location = location }
    if let notes = args.string("notes") { event.notes = notes }
    if let urlText = args.string("url") {
        guard let url = URL(string: urlText) else { throw fail("bad --url '\(urlText)'") }
        event.url = url
    }
    if let spec = args.string("repeat") {
        event.recurrenceRules = [try recurrenceRule(from: spec)]
    }
    if let minutes = try args.int("alarm") {
        event.addAlarm(EKAlarm(relativeOffset: TimeInterval(-minutes * 60)))
    }
    if let zone = explicitTimeZone, !event.isAllDay {
        event.timeZone = zone
    }

    do {
        try store.save(event, span: .futureEvents, commit: true)
    } catch {
        throw fail("could not save event: \(error.localizedDescription)")
    }

    if args.isJSON {
        try emitJSON(eventDictionary(event))
        return
    }
    var lines = ["created: " + eventHeadline(event, showDate: true)]
    if shiftedFromHome(event), let zone = explicitTimeZone {
        lines[0] += "  \(zoneLabel(zone, at: event.startDate))"
        lines.append("    " + homeEquivalentLine(event))
    }
    lines.append("    " + (event.eventIdentifier ?? ""))
    print(lines.joined(separator: "\n"))
}

func commandEdit(_ store: EKEventStore, _ args: Args) throws {
    let id = try args.requirePositional(0, "event-id")
    let event = try findEvent(store, id: id, on: args.string("on"))

    var touched = false
    if let title = args.string("title") { event.title = title; touched = true }
    if let location = args.string("location") { event.location = location; touched = true }
    if let notes = args.string("notes") { event.notes = notes; touched = true }
    if let urlText = args.string("url") {
        guard let url = URL(string: urlText) else { throw fail("bad --url '\(urlText)'") }
        event.url = url
        touched = true
    }
    if let calendarName = args.string("calendar") {
        event.calendar = try resolveCalendar(store, named: calendarName, requireWritable: true)
        touched = true
    }

    let originalDuration = event.endDate.timeIntervalSince(event.startDate)
    if let startText = args.string("start") {
        let newStart = try parseMoment(startText)
        event.startDate = event.isAllDay ? allDayAnchor(newStart) : newStart
        if args.string("end") == nil {
            event.endDate = event.startDate.addingTimeInterval(originalDuration)
        }
        touched = true
    }
    if let endText = args.string("end") {
        if let duration = parseDuration(endText) {
            event.endDate = event.startDate.addingTimeInterval(duration)
        } else {
            let newEnd = try parseMoment(endText)
            event.endDate = event.isAllDay ? allDayAnchor(newEnd) : newEnd
        }
        touched = true
    }

    guard touched else {
        throw fail("nothing to change (pass --title, --start, --end, --location, --notes, --url or --calendar)")
    }
    guard event.endDate >= event.startDate else {
        throw fail("end is before start after edit")
    }
    guard event.calendar.allowsContentModifications else {
        throw fail("calendar '\(event.calendar.title)' is read-only")
    }

    let span = try spanFrom(args, event: event)
    do {
        try store.save(event, span: span, commit: true)
    } catch {
        throw fail("could not save event: \(error.localizedDescription)")
    }

    if args.isJSON {
        try emitJSON(eventDictionary(event))
    } else {
        print("updated: \(formatEventLine(event, showDate: true))")
    }
}

func spanFrom(_ args: Args, event: EKEvent) throws -> EKSpan {
    let requested = args.string("span")?.lowercased()
    let isRecurring = event.recurrenceRules?.isEmpty == false || event.hasRecurrenceRules
    switch requested {
    case nil:
        if isRecurring && args.string("on") == nil && !args.bool("force") {
            throw fail("""
                '\(event.title ?? "event")' is a repeating event
                pass --span this to touch one occurrence (add --on YYYY-MM-DD to pick it)
                pass --span future to touch this occurrence and everything after it
                """)
        }
        return .thisEvent
    case "this", "single", "occurrence": return .thisEvent
    case "future", "all", "series": return .futureEvents
    default:
        throw fail("--span expects 'this' or 'future'")
    }
}

func commandDelete(_ store: EKEventStore, _ args: Args) throws {
    let id = try args.requirePositional(0, "event-id")
    let event = try findEvent(store, id: id, on: args.string("on"))
    guard event.calendar.allowsContentModifications else {
        throw fail("calendar '\(event.calendar.title)' is read-only")
    }
    let span = try spanFrom(args, event: event)
    let label = formatEventLine(event, showDate: true)
    do {
        try store.remove(event, span: span, commit: true)
    } catch {
        throw fail("could not delete event: \(error.localizedDescription)")
    }
    print("deleted: \(label)")
}

func commandFree(_ store: EKEventStore, _ args: Args) throws {
    let dayText = args.positional.first ?? "today"
    let day = startOfDay(try parseMoment(dayText))

    let between = args.string("between") ?? "09:00-17:00"
    let bounds = between.split(separator: "-").map(String.init)
    guard bounds.count == 2,
          let openTime = timeOnlyIn.date(from: bounds[0]),
          let closeTime = timeOnlyIn.date(from: bounds[1]) else {
        throw fail("--between expects HH:mm-HH:mm, got '\(between)'")
    }
    func onDay(_ time: Date) -> Date {
        let c = workingCalendar.dateComponents([.hour, .minute], from: time)
        return workingCalendar.date(bySettingHour: c.hour ?? 0, minute: c.minute ?? 0, second: 0, of: day) ?? day
    }
    let windowOpen = onDay(openTime)
    let windowClose = onDay(closeTime)
    guard windowClose > windowOpen else { throw fail("--between window ends before it starts") }

    let minimum = TimeInterval((try args.int("min") ?? 30) * 60)
    let calendars = try resolveCalendars(store, spec: args.string("calendar"))
    let includeAllDay = args.bool("include-all-day")

    let busy = sortedEvents(store, from: windowOpen, to: windowClose, calendars: calendars)
        .filter { event in
            if event.isAllDay && !includeAllDay { return false }
            if event.status == .canceled { return false }
            if event.availability == .free { return false }
            return true
        }

    var slots: [(Date, Date)] = []
    var cursor = windowOpen
    for event in busy {
        let eventStart = max(event.startDate, windowOpen)
        let eventEnd = min(event.endDate, windowClose)
        if eventStart > cursor && eventStart.timeIntervalSince(cursor) >= minimum {
            slots.append((cursor, eventStart))
        }
        cursor = max(cursor, eventEnd)
    }
    if windowClose > cursor && windowClose.timeIntervalSince(cursor) >= minimum {
        slots.append((cursor, windowClose))
    }

    if args.isJSON {
        try emitJSON(slots.map { slot in
            [
                "start": isoOut.string(from: slot.0),
                "end": isoOut.string(from: slot.1),
                "minutes": Int(slot.1.timeIntervalSince(slot.0) / 60),
            ] as [String: Any]
        })
        return
    }
    print("\(displayDate.string(from: day))  free between \(bounds[0]) and \(bounds[1])")
    if slots.isEmpty {
        print("  no gaps of \(Int(minimum / 60))m or more")
        return
    }
    for slot in slots {
        print("  \(displayTime.string(from: slot.0))-\(displayTime.string(from: slot.1))  (\(humanDuration(slot.1.timeIntervalSince(slot.0))))")
    }
}

func commandConfig(_ args: Args) throws {
    let path = configPath()
    guard let key = args.positional.first else {
        var lines = ["file: \(path)"]
        let settings = readConfig()
        if settings.isEmpty {
            lines.append("  (empty)")
        } else {
            for name in settings.keys.sorted() { lines.append("  \(name) = \(settings[name] ?? "")") }
        }
        if let active = configuredDefaultCalendar() {
            lines.append("default calendar: \(active.name)  (from \(active.source))")
        } else {
            lines.append("default calendar: none set, so add needs --calendar")
        }
        print(lines.joined(separator: "\n"))
        return
    }
    guard key == "default-calendar" || key == "default_calendar" else {
        throw fail("unknown setting '\(key)'\nknown settings: default-calendar")
    }
    guard args.positional.count > 1 else {
        throw fail("usage: \(toolName) config default-calendar <name>")
    }
    let calendar = try resolveCalendar(try grantedStore(), named: args.positional[1], requireWritable: true)
    var settings = readConfig()
    settings["default_calendar"] = calendar.title
    try writeConfig(settings)
    print("default calendar: \(calendar.title)\nsaved to \(path)")
}

let usage = """
\(toolName) - Apple Calendar from the command line

usage:
  \(toolName) calendars [--json]
  \(toolName) events [--days N] [--from DATE] [--to DATE] [--calendar NAME] [--json]
  \(toolName) search <query> [--days N] [--from DATE] [--calendar NAME] [--json]
  \(toolName) show <event-id> [--on YYYY-MM-DD] [--json]
  \(toolName) add <title> <start> [end|duration] [--calendar NAME] [options]
  \(toolName) edit <event-id> [--title T] [--start D] [--end D|DUR] [--location L] [--notes N] [--span this|future]
  \(toolName) delete <event-id> [--on YYYY-MM-DD] [--span this|future]
  \(toolName) free [date] [--between HH:mm-HH:mm] [--min MINUTES] [--calendar NAME] [--json]
  \(toolName) config [default-calendar <name>]

where new events land:
  --calendar NAME        this event only
  CAL_DEFAULT_CALENDAR   environment override
  default_calendar       in \(configPath())
  first one set wins; with none of them, add refuses rather than guessing

add options:
  --all-day              make it an all-day event
  --location TEXT        where it happens
  --notes TEXT           body text
  --url URL              attached link
  --alarm MINUTES        alert this many minutes before
  --repeat RULE          FREQ=WEEKLY;BYDAY=MO,WE;COUNT=8

anywhere:
  --timezone ZONE        read and write times in ZONE (e.g. Europe/Rome)
                         without it, times mean this Mac's current timezone

dates:
  'YYYY-MM-DD HH:mm', 'YYYY-MM-DD', today, tomorrow, now, '+3d', 'tomorrow 09:30'
durations:
  30m, 90m, 1h, 2h, 1d

examples:
  \(toolName) config default-calendar Personal
  \(toolName) events --days 3
  \(toolName) add "Dentist" "2026-08-12 14:00" 45m --location "Market St" --alarm 30
  \(toolName) add "Standup" "tomorrow 09:30" 15m --repeat "FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR"
  \(toolName) add "Kickoff" "tomorrow 15:00" 1h --calendar Work
  \(toolName) free tomorrow --between 09:00-18:00 --min 45
  \(toolName) add "Dinner" "2026-08-11 19:00" 90m --timezone Europe/Rome
  \(toolName) events --from 2026-08-11 --days 3 --timezone Europe/Rome

adding invitees is not supported: EventKit exposes attendees read-only
"""

func main() -> Int32 {
    var argv = Array(CommandLine.arguments.dropFirst())
    guard let command = argv.first else {
        print(usage)
        return 0
    }
    if command == "-h" || command == "--help" || command == "help" {
        print(usage)
        return 0
    }
    argv.removeFirst()

    do {
        let args = try Args(argv)
        if let zoneName = args.string("timezone") ?? args.string("tz") {
            useTimeZone(try resolveTimeZone(zoneName))
        }
        if command == "config" {
            try commandConfig(args)
            return 0
        }
        let store = try grantedStore()
        switch command {
        case "calendars", "cals": try commandCalendars(store, args)
        case "events", "list", "ls": try commandEvents(store, args)
        case "search", "find": try commandSearch(store, args)
        case "show", "info": try commandShow(store, args)
        case "add", "create": try commandAdd(store, args)
        case "edit", "update": try commandEdit(store, args)
        case "delete", "rm": try commandDelete(store, args)
        case "free", "slots": try commandFree(store, args)
        default:
            FileHandle.standardError.write("unknown command '\(command)'\n\n\(usage)\n".data(using: .utf8)!)
            return 64
        }
        return 0
    } catch let error as ExitError {
        FileHandle.standardError.write("\(toolName): \(error.message)\n".data(using: .utf8)!)
        return error.code
    } catch {
        FileHandle.standardError.write("\(toolName): \(error.localizedDescription)\n".data(using: .utf8)!)
        return 1
    }
}

exit(main())
