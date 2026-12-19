import QtQuick
import QtQuick.Controls
import QtQuick.Controls.Material
import QtQuick.Layouts

Dialog {
    id: dlg
    objectName: "eventDialog"
    anchors.centerIn: Overlay.overlay
    width: dlg.editMode ? 488 : 456
    modal: true
    focus: true
    padding: 0
    header: null
    footer: null
    Material.roundedScale: Material.NotRounded

    property bool editMode: false
    property bool isCreating: false
    property var currentEvent: ({})
    property string pendingScopeAction: "" // "save" | "delete"
    property var pendingSavePayload: ({})

    // Structured edit state (drives interactive date/time/calendar pickers)
    property string editStartDate: ""
    property string editEndDate: ""
    property int editStartMinutes: 540
    property int editEndMinutes: 600
    property bool editAllDay: false
    property string editCalendarSlug: ""
    property string editEventColor: "" // "" = calendar color, or Google hex
    property string datePickerTarget: "start" // "start" | "end" | "until"
    property string timePickerTarget: "start" // "start" | "end"

    // Progressive-disclosure panel toggles (keeps Create/Edit calm like Google Calendar)
    property bool showQuickAdd: false
    property bool timeOptionsExpanded: false
    property bool descExpanded: false
    property bool remindersExpanded: false

    // Structured recurrence editor state (no raw RRULE exposed to user)
    property string recFreq: "WEEKLY"
    property int recInterval: 1
    property var recByDays: ["MO"]
    property string recEndMode: "never" // "never" | "until" | "count"
    property string recUntilDate: ""
    property int recCount: 10
    property var editAttendees: []
    property var editReminders: []
    property bool copiedConfLink: false
    property bool copiedLocation: false
    property bool copiedGuests: false
    property bool copiedDesc: false
    property bool viewDescExpanded: false

    readonly property color borderColor: Qt.alpha(theme.foreground, 0.15)
    readonly property color mutedColor: Qt.alpha(theme.foreground, 0.58)
    readonly property color popoverBg: Qt.tint(theme.background, Qt.alpha(theme.foreground, 0.04))
    readonly property color surfaceBg: Qt.alpha(theme.foreground, 0.04)
    readonly property color hoverBg: Qt.alpha(theme.foreground, 0.14)
    readonly property color acceptedColor: theme.colors.green || "#98bb6c"
    readonly property color declinedColor: theme.colors.red || "#e46876"
    readonly property color tentativeColor: theme.colors.yellow || "#e6c384"
    readonly property color meetColor: theme.colors.blue || theme.accent
    readonly property var activeCalendarInfo: {
        const cals = backend.writableCalendars || []
        for (let i = 0; i < cals.length; ++i) {
            if (cals[i].slug === editCalendarSlug)
                return cals[i]
        }
        return cals.length > 0 ? cals[0] : ({ slug: "", name: "", color: theme.accent, provider: "" })
    }
    readonly property bool supportsEventColor: !!(activeCalendarInfo && activeCalendarInfo.provider === "google")
    readonly property color activeEventColor: {
        if (editMode) {
            if (supportsEventColor && editEventColor !== "")
                return editEventColor
            if (activeCalendarInfo && activeCalendarInfo.color)
                return activeCalendarInfo.color
        }
        return currentEvent.color || theme.accent
    }

    readonly property var googleEventColors: [
        { name: "Tomato", hex: "#d50000" },
        { name: "Flamingo", hex: "#e67c73" },
        { name: "Tangerine", hex: "#f4511e" },
        { name: "Banana", hex: "#f6bf26" },
        { name: "Sage", hex: "#33b679" },
        { name: "Basil", hex: "#0b8043" },
        { name: "Peacock", hex: "#039be5" },
        { name: "Blueberry", hex: "#3f51b5" },
        { name: "Lavender", hex: "#7986cb" },
        { name: "Grape", hex: "#8e24aa" },
        { name: "Graphite", hex: "#616161" }
    ]

    readonly property var weekDayButtons: [
        { code: "MO", label: "M" },
        { code: "TU", label: "T" },
        { code: "WE", label: "W" },
        { code: "TH", label: "T" },
        { code: "FR", label: "F" },
        { code: "SA", label: "S" },
        { code: "SU", label: "S" }
    ]

    readonly property var customFreqOptions: [
        { code: "DAILY", label: qsTr("day(s)") },
        { code: "WEEKLY", label: qsTr("week(s)") },
        { code: "MONTHLY", label: qsTr("month(s)") },
        { code: "YEARLY", label: qsTr("year(s)") }
    ]

    readonly property var reminderPresets: [
        { label: qsTr("Add notification..."), mins: -1 },
        { label: qsTr("At time of event"), mins: 0 },
        { label: qsTr("5 min before"), mins: 5 },
        { label: qsTr("10 min before"), mins: 10 },
        { label: qsTr("15 min before"), mins: 15 },
        { label: qsTr("30 min before"), mins: 30 },
        { label: qsTr("1 hour before"), mins: 60 },
        { label: qsTr("2 hours before"), mins: 120 },
        { label: qsTr("1 day before"), mins: 1440 },
        { label: qsTr("1 week before"), mins: 10080 }
    ]

    // Dynamic human-readable recurrence presets tied to the selected start date
    property var rrulePresets: buildRrulePresets(editStartDate || backend.activeDateKey)

    function parseIsoDate(iso) {
        const parts = (iso || "").split("-")
        if (parts.length !== 3) return new Date()
        return new Date(parseInt(parts[0], 10), parseInt(parts[1], 10) - 1, parseInt(parts[2], 10))
    }

    function dateToIso(dt) {
        const y = dt.getFullYear()
        const m = dt.getMonth() + 1
        const d = dt.getDate()
        return y + "-" + (m < 10 ? "0" : "") + m + "-" + (d < 10 ? "0" : "") + d
    }

    function formatChipDate(iso) {
        if (!iso) return ""
        const dt = parseIsoDate(iso)
        const sameYear = dt.getFullYear() === (new Date()).getFullYear()
        return Qt.formatDate(dt, sameYear ? "dddd, MMMM d" : "ddd, MMM d, yyyy")
    }

    function formatCompactDate(iso) {
        if (!iso) return ""
        const dt = parseIsoDate(iso)
        const sameYear = dt.getFullYear() === (new Date()).getFullYear()
        return Qt.formatDate(dt, sameYear ? "MMM d" : "MMM d, yyyy")
    }

    function formatChipTime(mins) {
        const clamped = Math.max(0, Math.min(23 * 60 + 59, mins))
        const h24 = Math.floor(clamped / 60)
        const m = clamped % 60
        const mm = (m < 10 ? "0" : "") + m
        if (backend.timeFormat === "12h") {
            const suffix = h24 >= 12 ? "pm" : "am"
            const h12 = (h24 % 12 === 0) ? 12 : (h24 % 12)
            return h12 + ":" + mm + " " + suffix
        }
        return (h24 < 10 ? "0" : "") + h24 + ":" + mm
    }

    function timeOptionsSummary() {
        const parts = []
        if (!editAllDay) {
            const tz = tzField.text.trim()
            if (tz !== "") parts.push(tz)
        } else {
            parts.push(qsTr("All day"))
        }
        const rruleVal = currentRruleValue()
        if (rruleVal !== "") {
            parts.push(backend.describeRrule(rruleVal, editStartDate) || qsTr("Recurring"))
        } else {
            parts.push(qsTr("Does not repeat"))
        }
        return parts.join(" · ")
    }

    function remindersSummaryText() {
        if (editReminders.length === 0)
            return qsTr("Add notification")
        const labels = []
        for (let i = 0; i < editReminders.length; ++i)
            labels.push(formatReminderMinutes(editReminders[i]))
        return qsTr("Notify %1").arg(labels.join(", "))
    }

    function applyPickedStartDate(newIso) {
        if (!newIso) return
        const oldStart = parseIsoDate(editStartDate || newIso)
        const oldEnd = parseIsoDate(editEndDate || editStartDate || newIso)
        const spanDays = Math.max(0, Math.round((oldEnd.getTime() - oldStart.getTime()) / 86400000))
        editStartDate = newIso
        const nextEnd = parseIsoDate(newIso)
        nextEnd.setDate(nextEnd.getDate() + spanDays)
        editEndDate = dateToIso(nextEnd)
        const keepIdx = rruleCombo.currentIndex
        rrulePresets = buildRrulePresets(editStartDate)
        rruleCombo.currentIndex = Math.max(0, Math.min(keepIdx, rrulePresets.length - 1))
    }

    function applyPickedEndDate(newIso) {
        if (!newIso) return
        editEndDate = newIso
        if (editStartDate && newIso < editStartDate)
            editStartDate = newIso
    }

    function applyPickedStartTime(newMins) {
        const dur = Math.max(15, editEndMinutes - editStartMinutes)
        editStartMinutes = newMins
        editEndMinutes = Math.min(23 * 60 + 45, newMins + dur)
    }

    function applyPickedEndTime(newMins) {
        editEndMinutes = Math.max(editStartMinutes + 15, newMins)
    }

    function isoToRruleDayCode(isoDate) {
        const d = new Date((isoDate || backend.activeDateKey) + "T12:00:00")
        if (isNaN(d.getTime())) return "MO"
        const codes = ["SU", "MO", "TU", "WE", "TH", "FR", "SA"]
        return codes[d.getDay()] || "MO"
    }

    function buildRrulePresets(isoDate) {
        const ref = isoDate || backend.activeDateKey
        const dayCode = isoToRruleDayCode(ref)
        return [
            { id: "none", label: qsTr("Does not repeat"), value: "" },
            { id: "daily", label: backend.describeRrule("FREQ=DAILY", ref) || qsTr("Daily"), value: "FREQ=DAILY" },
            { id: "weekly", label: backend.describeRrule("FREQ=WEEKLY;BYDAY=" + dayCode, ref) || qsTr("Weekly"), value: "FREQ=WEEKLY;BYDAY=" + dayCode },
            { id: "weekdays", label: backend.describeRrule("FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR", ref) || qsTr("Every weekday (Mon–Fri)"), value: "FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR" },
            { id: "monthly", label: backend.describeRrule("FREQ=MONTHLY", ref) || qsTr("Monthly"), value: "FREQ=MONTHLY" },
            { id: "yearly", label: backend.describeRrule("FREQ=YEARLY", ref) || qsTr("Annually"), value: "FREQ=YEARLY" },
            { id: "custom", label: qsTr("Custom..."), value: "__custom__" }
        ]
    }

    function conferenceButtonLabel(url) {
        const u = (url || "").toLowerCase()
        if (u.indexOf("meet.google.com") >= 0) return qsTr("Join with Google Meet")
        if (u.indexOf("zoom.us") >= 0) return qsTr("Join Zoom meeting")
        if (u.indexOf("teams.microsoft.com") >= 0 || u.indexOf("teams.live.com") >= 0) return qsTr("Join Teams meeting")
        return qsTr("Join meeting")
    }

    function shortUrl(url) {
        return (url || "").replace(/^https?:\/\//i, "").replace(/\/$/, "")
    }

    function guestSummaryText(attendees) {
        if (!attendees || attendees.length === 0) return ""
        let yes = 0, no = 0, maybe = 0, pending = 0
        for (let i = 0; i < attendees.length; ++i) {
            const st = (attendees[i].status || "").toLowerCase()
            if (st === "accepted") yes++
            else if (st === "declined") no++
            else if (st === "tentative") maybe++
            else pending++
        }
        const parts = []
        if (yes > 0) parts.push(qsTr("%1 yes").arg(yes))
        if (maybe > 0) parts.push(qsTr("%1 maybe").arg(maybe))
        if (no > 0) parts.push(qsTr("%1 no").arg(no))
        if (pending > 0) parts.push(qsTr("%1 awaiting").arg(pending))
        return parts.join(" · ")
    }

    function guestStatusLabel(status) {
        const st = (status || "").toLowerCase()
        if (st === "accepted") return qsTr("Accepted")
        if (st === "declined") return qsTr("Declined")
        if (st === "tentative") return qsTr("Maybe")
        return qsTr("Awaiting response")
    }

    function recurrenceLabel(ev) {
        if (!ev || !ev.isRecurring) return ""
        return backend.describeRrule(ev.rrule || "", ev.startDate || "") || qsTr("Recurring")
    }

    function isGroupOrRoomEmail(email) {
        const e = (email || "").toLowerCase()
        return e.indexOf("@group.calendar.google.com") >= 0 || e.indexOf("@resource.calendar.google.com") >= 0
    }

    function displayLocation() {
        const loc = (currentEvent.location || "").trim()
        const room = isGroupOrRoomEmail(currentEvent.organizerEmail)
            ? (currentEvent.organizerName || "").trim()
            : ""
        if (loc !== "" && room !== "" && loc.toLowerCase().indexOf(room.toLowerCase()) < 0)
            return room + " · " + loc
        return loc !== "" ? loc : room
    }

    function externalOrganizerLine() {
        const orgEmail = (currentEvent.organizerEmail || "").trim()
        const orgName = (currentEvent.organizerName || "").trim()
        const calName = (currentEvent.calendarName || "").trim()
        if (orgEmail === "" || isGroupOrRoomEmail(orgEmail))
            return ""
        if (orgEmail.toLowerCase() === calName.toLowerCase())
            return ""
        const atts = currentEvent.attendees || []
        for (let i = 0; i < atts.length; ++i) {
            if ((atts[i].email || "").toLowerCase() === orgEmail.toLowerCase())
                return ""
        }
        return qsTr("Organized by %1").arg(orgName !== "" ? orgName : orgEmail)
    }

    function formatDescriptionHtml(raw) {
        const s = (raw || "").trim()
        if (s === "") return ""
        const linkHex = dlg.meetColor.toString()
        const stylePrefix = "<style>a { color: " + linkHex + "; text-decoration: underline; } p { margin: 0 0 6px 0; } ul, ol { margin: 4px 0 6px 16px; }</style>"
        // Strip script/style blocks if any HTML came from external invites
        const cleaned = s.replace(/<script[\s\S]*?<\/script>/gi, "").replace(/<style[\s\S]*?<\/style>/gi, "")
        const hasHtml = /<(a|br|p|div|ul|ol|li|b|strong|i|em|u|span|h[1-6])\b/i.test(cleaned)
        if (hasHtml) {
            return stylePrefix + cleaned.replace(/\r\n/g, "\n").replace(/\n/g, "<br/>")
        }
        // Plain text: escape HTML entities, linkify http(s) URLs, preserve newlines
        const escaped = cleaned
            .replace(/&/g, "&amp;")
            .replace(/</g, "&lt;")
            .replace(/>/g, "&gt;")
        const linked = escaped.replace(/(https?:\/\/[^\s<>"']+)/gi, function(match) {
            let url = match
            let trail = ""
            while (url.length > 0 && /[.,);:!?]$/.test(url)) {
                trail = url.charAt(url.length - 1) + trail
                url = url.slice(0, -1)
            }
            return "<a href=\"" + url + "\">" + url + "</a>" + trail
        })
        return stylePrefix + linked.replace(/\r\n/g, "\n").replace(/\n/g, "<br/>")
    }

    Timer {
        id: copyResetTimer
        interval: 1500
        onTriggered: {
            dlg.copiedConfLink = false
            dlg.copiedLocation = false
            dlg.copiedGuests = false
            dlg.copiedDesc = false
        }
    }

    background: Rectangle {
        color: dlg.popoverBg
        border.color: dlg.borderColor
        border.width: 1
        radius: 0
    }

    Overlay.modal: Rectangle {
        color: Qt.rgba(0, 0, 0, 0.52)
    }

    function openForView(ev) {
        currentEvent = ev || ({})
        isCreating = false
        editMode = false
        copiedConfLink = false
        copiedLocation = false
        copiedGuests = false
        copiedDesc = false
        viewDescExpanded = false
        populateFields(ev)
        open()
    }

    function openForEdit(ev) {
        currentEvent = ev || ({})
        isCreating = false
        editMode = true
        showQuickAdd = false
        populateFields(ev)
        open()
        summaryField.forceActiveFocus()
    }

    function openForCreate(dateKey, startMinutes, isAllDay, endDateKey, endMinutes, initialTitle) {
        const cals = backend.writableCalendars
        let defaultSlug = cals.length > 0 ? cals[0].slug : ""
        let defaultColor = cals.length > 0 ? cals[0].color : theme.accent
        for (let i = 0; i < cals.length; ++i) {
            if (cals[i].isDefault) {
                defaultSlug = cals[i].slug
                defaultColor = cals[i].color
                break
            }
        }
        const sMin = startMinutes >= 0 ? startMinutes : 9 * 60
        const eMin = (endMinutes !== undefined && endMinutes > sMin)
            ? Math.min(24 * 60, endMinutes)
            : Math.min(23 * 60 + 30, sMin + 60)
        const sDate = dateKey || backend.activeDateKey
        const eDate = (endDateKey && endDateKey !== "") ? endDateKey : sDate
        currentEvent = {
            id: "",
            uid: "",
            calendarSlug: defaultSlug,
            color: defaultColor,
            eventColor: "",
            summary: initialTitle || "",
            description: "",
            location: "",
            url: "",
            isAllDay: !!isAllDay,
            startDate: sDate,
            endDate: eDate,
            startMinutes: sMin,
            endMinutes: eMin,
            readOnly: false,
            isRecurring: false,
            rrule: "",
            tzid: backend.viewerTzid || "",
            rsvp: "",
            attendees: [],
            reminders: []
        }
        isCreating = true
        editMode = true
        showQuickAdd = false
        quickAddField.text = ""
        populateFields(currentEvent)
        open()
        summaryField.forceActiveFocus()
    }

    function openForQuickAdd(dateKey) {
        openForCreate(dateKey, 9 * 60, false)
        showQuickAdd = true
        quickAddField.forceActiveFocus()
    }

    function applyQuickAdd(submitAfter) {
        const raw = quickAddField.text.trim()
        if (raw === "")
            return
        const parsed = backend.parseQuickAdd(raw, editStartDate || backend.activeDateKey)
        if (parsed.summary && parsed.summary !== "")
            summaryField.text = parsed.summary
        if (parsed.startDate)
            editStartDate = parsed.startDate
        if (parsed.endDate)
            editEndDate = parsed.endDate
        editAllDay = !!parsed.isAllDay
        if (!parsed.isAllDay) {
            editStartMinutes = parsed.startMinutes
            editEndMinutes = parsed.endMinutes
        }
        if (parsed.location && parsed.location !== "")
            locationField.text = parsed.location
        if (submitAfter && summaryField.text.trim() !== "")
            save()
    }

    function formatMins(m) {
        const hh = Math.floor(m / 60)
        const mm = m % 60
        return (hh < 10 ? "0" : "") + hh + ":" + (mm < 10 ? "0" : "") + mm
    }

    function parseMins(text, fallback) {
        const parts = text.trim().split(":")
        if (parts.length !== 2) return fallback
        const h = parseInt(parts[0], 10)
        const m = parseInt(parts[1], 10)
        if (isNaN(h) || isNaN(m) || h < 0 || h > 23 || m < 0 || m > 59) return fallback
        return h * 60 + m
    }

    function formatReminderMinutes(m) {
        const mins = parseInt(m, 10)
        if (isNaN(mins) || mins < 0) return ""
        if (mins === 0) return qsTr("At time of event")
        if (mins % 10080 === 0) {
            const w = mins / 10080
            return w === 1 ? qsTr("1 week before") : qsTr("%1 weeks before").arg(w)
        }
        if (mins % 1440 === 0) {
            const d = mins / 1440
            return d === 1 ? qsTr("1 day before") : qsTr("%1 days before").arg(d)
        }
        if (mins % 60 === 0) {
            const h = mins / 60
            return h === 1 ? qsTr("1 hour before") : qsTr("%1 hours before").arg(h)
        }
        return qsTr("%1 min before").arg(mins)
    }

    function sortedUniqueReminders(list) {
        if (!list || list.length === 0) return []
        const seen = {}
        const out = []
        for (let i = 0; i < list.length; ++i) {
            const v = parseInt(list[i], 10)
            if (isNaN(v) || v < 0) continue
            if (!seen[v]) {
                seen[v] = true
                out.push(v)
            }
        }
        out.sort(function(a, b) { return a - b })
        return out
    }

    function addEditReminder(mins) {
        const v = parseInt(mins, 10)
        if (isNaN(v) || v < 0) return
        const next = editReminders.slice()
        if (next.indexOf(v) < 0) {
            next.push(v)
            next.sort(function(a, b) { return a - b })
            editReminders = next
        }
    }

    function removeEditReminder(mins) {
        const next = []
        for (let i = 0; i < editReminders.length; ++i) {
            if (editReminders[i] !== mins)
                next.push(editReminders[i])
        }
        editReminders = next
    }

    function populateFields(ev) {
        if (!ev) return
        summaryField.text = ev.summary || ""
        summaryField.cursorPosition = 0
        editAllDay = !!ev.isAllDay
        editStartDate = ev.startDate || backend.activeDateKey
        editEndDate = ev.endDate || ev.startDate || backend.activeDateKey
        editStartMinutes = ev.startMinutes !== undefined ? ev.startMinutes : 540
        editEndMinutes = ev.endMinutes !== undefined ? ev.endMinutes : 600
        locationField.text = ev.location || ""
        descArea.text = ev.description || ""
        tzField.text = ev.tzid || backend.viewerTzid || ""

        // Populate structured attendees chips
        const atts = ev.attendees || []
        const list = []
        for (let i = 0; i < atts.length; ++i) {
            if (atts[i].email) {
                list.push({
                    email: atts[i].email,
                    name: atts[i].name || "",
                    status: atts[i].status || "needs-action"
                })
            }
        }
        editAttendees = list
        attendeesField.text = ""

        // Populate structured recurrence editor
        rrulePresets = buildRrulePresets(editStartDate)
        const parsedRec = backend.parseRruleForEditor(ev.rrule || "", editStartDate)
        recFreq = parsedRec.freq || "WEEKLY"
        recInterval = parsedRec.interval || 1
        recByDays = parsedRec.byDays && parsedRec.byDays.length > 0 ? parsedRec.byDays : [isoToRruleDayCode(editStartDate)]
        recEndMode = parsedRec.endMode || "never"
        recUntilDate = parsedRec.untilDate || ""
        recCount = parsedRec.count || 10
        recIntervalField.text = String(recInterval)
        recCountField.text = String(recCount)

        for (let f = 0; f < customFreqOptions.length; ++f) {
            if (customFreqOptions[f].code === recFreq) {
                customFreqCombo.currentIndex = f
                break
            }
        }

        let ruleIdx = 0
        for (let i = 0; i < rrulePresets.length; ++i) {
            if (rrulePresets[i].id === parsedRec.preset) {
                ruleIdx = i
                break
            }
        }
        rruleCombo.currentIndex = ruleIdx

        // Populate all reminders (preserving multiple & custom minute values)
        editReminders = sortedUniqueReminders(ev.reminders || [])
        reminderCombo.currentIndex = 0

        const cals = backend.writableCalendars || []
        let chosenSlug = cals.length > 0 ? cals[0].slug : ""
        for (let i = 0; i < cals.length; ++i) {
            if (cals[i].slug === ev.calendarSlug) {
                chosenSlug = cals[i].slug
                break
            }
        }
        editCalendarSlug = chosenSlug
        editEventColor = ev.eventColor || ""

        // Progressive disclosure: keep Create calm, auto-open sections that have data on Edit
        const hasCustomTz = (ev.tzid || "") !== "" && (ev.tzid || "") !== (backend.viewerTzid || "")
        timeOptionsExpanded = !!ev.isRecurring || hasCustomTz
        descExpanded = (ev.description || "") !== ""
        remindersExpanded = false
    }

    function toggleRecDay(code) {
        const next = recByDays.slice()
        const idx = next.indexOf(code)
        if (idx >= 0) {
            if (next.length > 1) next.splice(idx, 1)
        } else {
            next.push(code)
        }
        recByDays = next
    }

    function currentRruleValue() {
        const idx = rruleCombo.currentIndex
        if (idx < 0 || idx >= rrulePresets.length) return ""
        const preset = rrulePresets[idx]
        if (preset.value !== "__custom__") return preset.value
        return backend.buildRruleFromEditor({
            freq: recFreq,
            interval: Math.max(1, parseInt(recIntervalField.text, 10) || recInterval || 1),
            byDays: recByDays,
            endMode: recEndMode,
            untilDate: recUntilDate.trim(),
            count: Math.max(1, parseInt(recCountField.text, 10) || recCount || 1)
        })
    }

    function currentRemindersValue() {
        return editReminders.slice()
    }

    function addAttendeeEmails(rawText) {
        const parts = (rawText || "").split(/[,;\s]+/)
        const next = editAttendees.slice()
        let added = false
        for (let i = 0; i < parts.length; ++i) {
            const e = parts[i].trim()
            if (e === "" || e.indexOf("@") <= 0) continue
            let exists = false
            for (let j = 0; j < next.length; ++j) {
                if (next[j].email.toLowerCase() === e.toLowerCase()) {
                    exists = true
                    break
                }
            }
            if (!exists) {
                next.push({ email: e, name: "", status: "needs-action" })
                added = true
            }
        }
        if (added) editAttendees = next
    }

    function removeAttendee(email) {
        const next = []
        for (let i = 0; i < editAttendees.length; ++i) {
            if (editAttendees[i].email.toLowerCase() !== email.toLowerCase())
                next.push(editAttendees[i])
        }
        editAttendees = next
    }

    function collectAttendeesEmails() {
        if (attendeesField.text.trim() !== "")
            addAttendeeEmails(attendeesField.text)
        const out = []
        for (let i = 0; i < editAttendees.length; ++i)
            out.push(editAttendees[i].email)
        return out
    }

    function contactSuggestions() {
        const last = attendeesField.text.trim().toLowerCase()
        if (last.length < 2) return []
        const all = backend.knownContacts || []
        const hits = []
        for (let i = 0; i < all.length && hits.length < 4; ++i) {
            const c = all[i]
            if (c.toLowerCase().indexOf(last) < 0) continue
            let already = false
            for (let j = 0; j < editAttendees.length; ++j) {
                if (editAttendees[j].email.toLowerCase() === c.toLowerCase()) {
                    already = true
                    break
                }
            }
            if (!already) hits.push(c)
        }
        return hits
    }

    function buildSavePayload() {
        const title = summaryField.text.trim()
        const chosenSlug = editCalendarSlug !== ""
            ? editCalendarSlug
            : (currentEvent.calendarSlug || "")
        return {
            id: currentEvent.id || "",
            calendarSlug: isCreating ? chosenSlug : (currentEvent.calendarSlug || chosenSlug),
            newCalendarSlug: chosenSlug,
            summary: title,
            description: descArea.text,
            location: locationField.text.trim(),
            url: currentEvent.url || "",
            isAllDay: editAllDay,
            startDate: editStartDate,
            endDate: editEndDate || editStartDate,
            startMinutes: editStartMinutes,
            endMinutes: editEndMinutes,
            rrule: currentRruleValue(),
            attendees: collectAttendeesEmails(),
            reminders: currentRemindersValue(),
            tzid: tzField.text.trim(),
            eventColor: supportsEventColor ? editEventColor : ""
        }
    }

    function save() {
        const payload = buildSavePayload()
        if (payload.summary === "" || payload.calendarSlug === "") return
        if (isCreating) {
            backend.createEvent(payload)
            close()
            return
        }
        if (currentEvent.isRecurring) {
            pendingScopeAction = "save"
            pendingSavePayload = payload
            scopePopup.open()
            return
        }
        backend.updateEvent(payload)
        close()
    }

    function requestDelete() {
        if (currentEvent.isRecurring) {
            pendingScopeAction = "delete"
            scopePopup.open()
            return
        }
        backend.deleteEvent(currentEvent.calendarSlug, currentEvent.id)
        close()
    }

    function commitScope(scope) {
        scopePopup.close()
        if (pendingScopeAction === "save") {
            const p = pendingSavePayload
            p.recurrenceScope = scope
            backend.updateEvent(p)
        } else if (pendingScopeAction === "delete") {
            backend.deleteEventScoped(currentEvent.calendarSlug, currentEvent.id, currentEvent.uid || "", scope)
        }
        pendingScopeAction = ""
        close()
    }

    function applyRsvp(status) {
        if (!currentEvent || !currentEvent.id) return
        if (currentEvent.rsvp === status) return
        backend.respondToInvite(currentEvent.calendarSlug, currentEvent.id, status)
        const updated = Object.assign({}, currentEvent, { rsvp: status })
        currentEvent = updated
    }

    onClosed: {
        if (!isCreating)
            backend.clearSelectedEvent()
    }

    contentItem: ColumnLayout {
        width: dlg.width
        spacing: 0

        // ============================================================
        // VIEW MODE — Google Calendar inspired 2-column detail card
        // ============================================================
        ColumnLayout {
            visible: !dlg.editMode
            Layout.fillWidth: true
            spacing: 0

            // Top bar: single consolidated calendar badge on the left, actions on the right
            RowLayout {
                Layout.fillWidth: true
                Layout.topMargin: 14
                Layout.leftMargin: 18
                Layout.rightMargin: 12
                spacing: 4

                // Calendar identity badge (elides cleanly on long names, full name in tooltip)
                Rectangle {
                    visible: (dlg.currentEvent.calendarName || "") !== ""
                    Layout.fillWidth: true
                    Layout.minimumWidth: 64
                    Layout.preferredWidth: calBadgeRow.implicitWidth + 16
                    Layout.maximumWidth: calBadgeRow.implicitWidth + 16
                    implicitHeight: 24
                    radius: 0
                    color: dlg.surfaceBg
                    border.width: 1
                    border.color: dlg.borderColor

                    HoverHandler { id: calBadgeHover }
                    ToolTip.visible: calBadgeHover.hovered
                    ToolTip.delay: 350
                    ToolTip.text: dlg.currentEvent.readOnly
                        ? qsTr("Calendar: %1").arg((dlg.currentEvent.calendarName || "") + " (" + qsTr("Read-only") + ")")
                        : qsTr("Calendar: %1").arg(dlg.currentEvent.calendarName || "")

                    RowLayout {
                        id: calBadgeRow
                        anchors.fill: parent
                        anchors.leftMargin: 8
                        anchors.rightMargin: 8
                        spacing: 6

                        RenIcon {
                            name: "calendar"
                            iconSize: 12
                            color: dlg.activeEventColor
                        }

                        Label {
                            Layout.fillWidth: true
                            text: dlg.currentEvent.calendarName || ""
                            font.pixelSize: 11
                            font.weight: Font.Medium
                            color: Qt.alpha(theme.foreground, 0.88)
                            elide: Text.ElideRight
                        }

                        Label {
                            visible: !!dlg.currentEvent.readOnly
                            text: "· " + qsTr("Read-only")
                            font.pixelSize: 10
                            color: dlg.mutedColor
                        }
                    }
                }

                Item {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 0
                    Layout.minimumWidth: 0
                }

                RenButton {
                    visible: !dlg.currentEvent.readOnly
                    iconName: "edit"
                    iconSize: 15
                    variant: "ghost"
                    Layout.preferredWidth: 30
                    Layout.preferredHeight: 30
                    ToolTip.visible: hovered
                    ToolTip.delay: 350
                    ToolTip.text: qsTr("Edit")
                    onClicked: {
                        dlg.showQuickAdd = false
                        dlg.editMode = true
                        summaryField.forceActiveFocus()
                    }
                }

                RenButton {
                    visible: !dlg.currentEvent.readOnly && (dlg.currentEvent.key || "") !== ""
                    iconName: "duplicate"
                    iconSize: 15
                    variant: "ghost"
                    Layout.preferredWidth: 30
                    Layout.preferredHeight: 30
                    ToolTip.visible: hovered
                    ToolTip.delay: 350
                    ToolTip.text: qsTr("Duplicate")
                    onClicked: {
                        const k = dlg.currentEvent.key
                        dlg.close()
                        backend.duplicateEvent(k)
                    }
                }

                RenButton {
                    visible: !dlg.currentEvent.readOnly
                    iconName: "trash"
                    iconSize: 15
                    variant: "ghost"
                    Layout.preferredWidth: 30
                    Layout.preferredHeight: 30
                    ToolTip.visible: hovered
                    ToolTip.delay: 350
                    ToolTip.text: qsTr("Delete")
                    onClicked: dlg.requestDelete()
                }

                RenButton {
                    iconName: "close"
                    iconSize: 15
                    variant: "ghost"
                    Layout.preferredWidth: 30
                    Layout.preferredHeight: 30
                    ToolTip.visible: hovered
                    ToolTip.delay: 350
                    ToolTip.text: qsTr("Close")
                    onClicked: dlg.close()
                }
            }

            // Detail rows body (scrollable when total event content is tall)
            ScrollView {
                id: viewBodyScroll
                Layout.fillWidth: true
                Layout.preferredHeight: Math.min(560, viewBodyCol.implicitHeight + 30)
                Layout.maximumHeight: 560
                contentWidth: availableWidth
                contentHeight: viewBodyCol.implicitHeight + 30
                clip: true
                ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
                ScrollBar.vertical.policy: ScrollBar.AsNeeded

                ColumnLayout {
                    id: viewBodyCol
                    width: Math.max(200, viewBodyScroll.availableWidth - 36)
                    x: 18
                    y: 12
                    spacing: 16

                // 1. Title + formatted Date/Time + human Recurrence
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 5

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 12

                        Item {
                            Layout.preferredWidth: 22
                            Layout.preferredHeight: 22
                            Layout.alignment: Qt.AlignTop
                            Layout.topMargin: 2

                            Rectangle {
                                anchors.centerIn: parent
                                width: 13
                                height: 13
                                radius: 0
                                color: dlg.activeEventColor

                                HoverHandler { id: titleSwatchHover }
                                ToolTip.visible: titleSwatchHover.hovered && (dlg.currentEvent.calendarName || "") !== ""
                                ToolTip.delay: 350
                                ToolTip.text: qsTr("Calendar: %1").arg(dlg.currentEvent.calendarName || "")
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 4

                            TextEdit {
                                Layout.fillWidth: true
                                readOnly: true
                                selectByMouse: true
                                padding: 0
                                text: dlg.currentEvent.summary || qsTr("(Untitled)")
                                font.pixelSize: 18
                                font.weight: Font.DemiBold
                                color: theme.foreground
                                selectionColor: Qt.alpha(theme.accent, 0.35)
                                selectedTextColor: theme.foreground
                                wrapMode: TextEdit.Wrap
                            }

                            TextEdit {
                                Layout.fillWidth: true
                                readOnly: true
                                selectByMouse: true
                                padding: 0
                                text: backend.formatEventDateTime(dlg.currentEvent)
                                font.pixelSize: 13
                                color: Qt.alpha(theme.foreground, 0.80)
                                selectionColor: Qt.alpha(theme.accent, 0.35)
                                selectedTextColor: theme.foreground
                                wrapMode: TextEdit.Wrap
                            }
                        }
                    }

                    // Recurrence row with repeat icon aligned in the left gutter
                    RowLayout {
                        visible: !!dlg.currentEvent.isRecurring
                        Layout.fillWidth: true
                        spacing: 12

                        Item {
                            Layout.preferredWidth: 22
                            Layout.preferredHeight: 18
                            Layout.alignment: Qt.AlignVCenter

                            RenIcon {
                                anchors.centerIn: parent
                                name: "repeat"
                                iconSize: 14
                                color: dlg.mutedColor
                            }
                        }

                        Label {
                            Layout.fillWidth: true
                            text: dlg.recurrenceLabel(dlg.currentEvent)
                            font.pixelSize: 12
                            color: dlg.mutedColor
                            wrapMode: Text.Wrap
                        }
                    }
                }

                // 2. Conference link (Google Meet / Zoom / Teams)
                RowLayout {
                    visible: (dlg.currentEvent.conferenceUrl || "") !== ""
                    Layout.fillWidth: true
                    spacing: 12

                    Item {
                        Layout.preferredWidth: 22
                        Layout.preferredHeight: meetJoinBtn.implicitHeight
                        Layout.alignment: Qt.AlignTop

                        RenIcon {
                            anchors.centerIn: parent
                            name: "video"
                            iconSize: 16
                            color: dlg.meetColor
                        }
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 4

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8

                            RenButton {
                                id: meetJoinBtn
                                text: dlg.conferenceButtonLabel(dlg.currentEvent.conferenceUrl)
                                variant: "primary"
                                onClicked: backend.openExternalUrl(dlg.currentEvent.conferenceUrl)
                            }

                            Item { Layout.fillWidth: true }

                            RenButton {
                                iconName: dlg.copiedConfLink ? "check" : "copy"
                                iconSize: 14
                                variant: "ghost"
                                Layout.preferredWidth: 28
                                Layout.preferredHeight: 28
                                ToolTip.visible: hovered
                                ToolTip.delay: 350
                                ToolTip.text: qsTr("Copy meeting link")
                                onClicked: {
                                    backend.copyToClipboard(dlg.currentEvent.conferenceUrl)
                                    dlg.copiedConfLink = true
                                    copyResetTimer.restart()
                                }
                            }
                        }

                        Label {
                            Layout.fillWidth: true
                            text: dlg.shortUrl(dlg.currentEvent.conferenceUrl)
                            font.pixelSize: 11
                            color: dlg.mutedColor
                            elide: Text.ElideRight
                        }
                    }
                }

                // 3. Location / Room (includes Google room/group-calendar resources)
                RowLayout {
                    id: locationRow
                    readonly property string locText: dlg.displayLocation()
                    visible: locText !== ""
                    Layout.fillWidth: true
                    spacing: 12

                    Item {
                        Layout.preferredWidth: 22
                        Layout.preferredHeight: 28
                        Layout.alignment: Qt.AlignTop

                        RenIcon {
                            anchors.centerIn: parent
                            name: "map-pin"
                            iconSize: 16
                            color: dlg.mutedColor
                        }
                    }

                    TextEdit {
                        Layout.fillWidth: true
                        Layout.alignment: Qt.AlignVCenter
                        readOnly: true
                        selectByMouse: true
                        padding: 0
                        text: locationRow.locText
                        font.pixelSize: 13
                        color: theme.foreground
                        selectionColor: Qt.alpha(theme.accent, 0.35)
                        selectedTextColor: theme.foreground
                        wrapMode: TextEdit.Wrap
                    }

                    RenButton {
                        iconName: dlg.copiedLocation ? "check" : "copy"
                        iconSize: 14
                        variant: "ghost"
                        Layout.preferredWidth: 28
                        Layout.preferredHeight: 28
                        Layout.alignment: Qt.AlignTop
                        ToolTip.visible: hovered
                        ToolTip.delay: 350
                        ToolTip.text: qsTr("Copy location")
                        onClicked: {
                            backend.copyToClipboard(locationRow.locText)
                            dlg.copiedLocation = true
                            copyResetTimer.restart()
                        }
                    }
                }

                // 4. Guests / Attendees with colored status symbols
                RowLayout {
                    visible: (dlg.currentEvent.attendees || []).length > 0
                    Layout.fillWidth: true
                    spacing: 12

                    Item {
                        Layout.preferredWidth: 22
                        Layout.preferredHeight: 20
                        Layout.alignment: Qt.AlignTop

                        RenIcon {
                            anchors.centerIn: parent
                            name: "users"
                            iconSize: 16
                            color: dlg.mutedColor
                        }
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 0

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8

                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 2

                                Label {
                                    Layout.fillWidth: true
                                    text: qsTr("%1 guests").arg((dlg.currentEvent.attendees || []).length)
                                    font.pixelSize: 13
                                    font.weight: Font.Medium
                                    color: theme.foreground
                                }

                                Label {
                                    Layout.fillWidth: true
                                    visible: text !== ""
                                    text: dlg.guestSummaryText(dlg.currentEvent.attendees)
                                    font.pixelSize: 11
                                    color: dlg.mutedColor
                                }
                            }

                            RenButton {
                                iconName: dlg.copiedGuests ? "check" : "copy"
                                iconSize: 14
                                variant: "ghost"
                                Layout.preferredWidth: 28
                                Layout.preferredHeight: 28
                                Layout.alignment: Qt.AlignTop
                                ToolTip.visible: hovered
                                ToolTip.delay: 350
                                ToolTip.text: qsTr("Copy guest emails")
                                onClicked: {
                                    const list = dlg.currentEvent.attendees || []
                                    const emails = []
                                    for (let i = 0; i < list.length; ++i) {
                                        if (list[i].email) emails.push(list[i].email)
                                    }
                                    backend.copyToClipboard(emails.join(", "))
                                    dlg.copiedGuests = true
                                    copyResetTimer.restart()
                                }
                            }
                        }

                        ScrollView {
                            id: guestScroll
                            readonly property int guestCount: (dlg.currentEvent.attendees || []).length
                            Layout.fillWidth: true
                            Layout.topMargin: 8
                            Layout.preferredHeight: Math.min(180, guestCount * 22 + Math.max(0, guestCount - 1) * 5)
                            clip: true
                            ScrollBar.horizontal.policy: ScrollBar.AlwaysOff

                            ColumnLayout {
                                width: guestScroll.availableWidth
                                spacing: 5

                                Repeater {
                                    model: dlg.currentEvent.attendees || []

                                    delegate: RowLayout {
                                        id: guestRow
                                        required property var modelData
                                        readonly property string st: (modelData.status || "").toLowerCase()
                                        readonly property bool isAccepted: st === "accepted"
                                        readonly property bool isDeclined: st === "declined"
                                        readonly property bool isTentative: st === "tentative"
                                        readonly property bool isOrg: (dlg.currentEvent.organizerEmail || "").toLowerCase() === (modelData.email || "").toLowerCase()
                                        Layout.fillWidth: true
                                        Layout.preferredHeight: 22
                                        spacing: 8

                                        // Colored square RSVP status badge with tooltip
                                        Rectangle {
                                            Layout.preferredWidth: 16
                                            Layout.preferredHeight: 16
                                            radius: 0
                                            color: guestRow.isAccepted
                                                ? Qt.alpha(dlg.acceptedColor, 0.20)
                                                : (guestRow.isDeclined
                                                    ? Qt.alpha(dlg.declinedColor, 0.20)
                                                    : (guestRow.isTentative
                                                        ? Qt.alpha(dlg.tentativeColor, 0.20)
                                                        : "transparent"))
                                            border.width: 1
                                            border.color: guestRow.isAccepted
                                                ? dlg.acceptedColor
                                                : (guestRow.isDeclined
                                                    ? dlg.declinedColor
                                                    : (guestRow.isTentative
                                                        ? dlg.tentativeColor
                                                        : Qt.alpha(theme.foreground, 0.28)))

                                            HoverHandler { id: badgeHover }
                                            ToolTip.visible: badgeHover.hovered
                                            ToolTip.delay: 350
                                            ToolTip.text: dlg.guestStatusLabel(guestRow.st)

                                            RenIcon {
                                                visible: guestRow.isAccepted || guestRow.isDeclined || guestRow.isTentative
                                                anchors.centerIn: parent
                                                name: guestRow.isAccepted ? "check" : (guestRow.isDeclined ? "close" : "question")
                                                iconSize: 11
                                                color: guestRow.isAccepted
                                                    ? dlg.acceptedColor
                                                    : (guestRow.isDeclined ? dlg.declinedColor : dlg.tentativeColor)
                                            }

                                            // Pending / awaiting response: three crisp horizontal dots
                                            Row {
                                                visible: !guestRow.isAccepted && !guestRow.isDeclined && !guestRow.isTentative
                                                anchors.centerIn: parent
                                                spacing: 2

                                                Repeater {
                                                    model: 3
                                                    delegate: Rectangle {
                                                        width: 2
                                                        height: 2
                                                        radius: 0
                                                        color: dlg.mutedColor
                                                    }
                                                }
                                            }
                                        }

                                        TextInput {
                                            Layout.fillWidth: true
                                            readOnly: true
                                            selectByMouse: true
                                            clip: true
                                            text: (guestRow.modelData.name && guestRow.modelData.name !== "")
                                                ? guestRow.modelData.name
                                                : (guestRow.modelData.email || "")
                                            font.pixelSize: 12
                                            font.strikeout: guestRow.isDeclined
                                            color: guestRow.isDeclined
                                                ? dlg.mutedColor
                                                : (guestRow.isAccepted ? theme.foreground : Qt.alpha(theme.foreground, 0.78))
                                            selectionColor: Qt.alpha(theme.accent, 0.35)
                                            selectedTextColor: theme.foreground
                                        }

                                        Label {
                                            visible: guestRow.isOrg
                                            text: qsTr("Organizer")
                                            font.pixelSize: 10
                                            color: dlg.mutedColor
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                // 5. Description (selectable RichText, clickable links, scrollable + Show more/less + Copy)
                RowLayout {
                    visible: (dlg.currentEvent.description || "").trim() !== ""
                    Layout.fillWidth: true
                    spacing: 12

                    Item {
                        Layout.preferredWidth: 22
                        Layout.preferredHeight: 22
                        Layout.alignment: Qt.AlignTop

                        RenIcon {
                            anchors.centerIn: parent
                            name: "align-left"
                            iconSize: 16
                            color: dlg.mutedColor
                        }
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 6

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 6

                            ScrollView {
                                id: descScroll
                                readonly property int capHeight: dlg.viewDescExpanded ? 340 : 160
                                Layout.fillWidth: true
                                Layout.preferredHeight: Math.max(20, Math.min(capHeight, descText.contentHeight + 4))
                                clip: true
                                contentWidth: availableWidth
                                ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
                                ScrollBar.vertical.policy: descText.contentHeight > capHeight ? ScrollBar.AsNeeded : ScrollBar.AlwaysOff

                                TextEdit {
                                    id: descText
                                    width: descScroll.availableWidth - (descText.contentHeight > descScroll.capHeight ? 10 : 0)
                                    readOnly: true
                                    selectByMouse: true
                                    padding: 0
                                    textFormat: TextEdit.RichText
                                    text: dlg.formatDescriptionHtml(dlg.currentEvent.description)
                                    font.pixelSize: 12
                                    color: Qt.alpha(theme.foreground, 0.88)
                                    selectionColor: Qt.alpha(theme.accent, 0.35)
                                    selectedTextColor: theme.foreground
                                    wrapMode: TextEdit.Wrap
                                    onLinkActivated: function(link) { backend.openExternalUrl(link) }

                                    ToolTip.visible: hoveredLink !== ""
                                    ToolTip.delay: 350
                                    ToolTip.text: hoveredLink
                                }
                            }

                            RenButton {
                                iconName: dlg.copiedDesc ? "check" : "copy"
                                iconSize: 14
                                variant: "ghost"
                                Layout.preferredWidth: 28
                                Layout.preferredHeight: 28
                                Layout.alignment: Qt.AlignTop
                                ToolTip.visible: hovered
                                ToolTip.delay: 350
                                ToolTip.text: qsTr("Copy description")
                                onClicked: {
                                    backend.copyToClipboard(descText.getText(0, descText.length))
                                    dlg.copiedDesc = true
                                    copyResetTimer.restart()
                                }
                            }
                        }

                        // Expand / collapse toggle for long descriptions
                        Rectangle {
                            visible: descText.contentHeight > 160
                            implicitWidth: descToggleLbl.implicitWidth + 12
                            implicitHeight: 22
                            radius: 0
                            color: descToggleHover.hovered ? dlg.hoverBg : "transparent"

                            Label {
                                id: descToggleLbl
                                anchors.centerIn: parent
                                text: dlg.viewDescExpanded ? qsTr("Show less") : qsTr("Show more")
                                font.pixelSize: 11
                                font.weight: Font.Medium
                                color: theme.accent
                            }

                            HoverHandler { id: descToggleHover }
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                onClicked: dlg.viewDescExpanded = !dlg.viewDescExpanded
                            }
                        }
                    }
                }

                // 6. Reminders (supports multiple alerts)
                RowLayout {
                    id: remindersRow
                    readonly property var reminderList: dlg.sortedUniqueReminders(dlg.currentEvent.reminders)
                    visible: reminderList.length > 0
                    Layout.fillWidth: true
                    spacing: 12

                    Item {
                        Layout.preferredWidth: 22
                        Layout.preferredHeight: 18
                        Layout.alignment: Qt.AlignTop

                        RenIcon {
                            anchors.centerIn: parent
                            name: "bell"
                            iconSize: 16
                            color: dlg.mutedColor
                        }
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 4

                        Repeater {
                            model: remindersRow.reminderList
                            delegate: Label {
                                required property var modelData
                                Layout.fillWidth: true
                                text: dlg.formatReminderMinutes(modelData)
                                font.pixelSize: 12
                                color: Qt.alpha(theme.foreground, 0.85)
                            }
                        }
                    }
                }

                // 7. External human organizer (only when not a room and not already in guests)
                RowLayout {
                    id: organizerRow
                    readonly property string orgText: dlg.externalOrganizerLine()
                    visible: orgText !== ""
                    Layout.fillWidth: true
                    spacing: 12

                    Item {
                        Layout.preferredWidth: 22
                        Layout.preferredHeight: 18
                        Layout.alignment: Qt.AlignTop

                        RenIcon {
                            anchors.centerIn: parent
                            name: "users"
                            iconSize: 16
                            color: dlg.mutedColor
                        }
                    }

                    Label {
                        Layout.fillWidth: true
                        text: organizerRow.orgText
                        font.pixelSize: 12
                        color: dlg.mutedColor
                        elide: Text.ElideRight
                    }
                }
                }
            }

            // Bottom RSVP bar (separated cleanly like Google Calendar)
            Rectangle {
                visible: (dlg.currentEvent.rsvp || "") !== "" && !dlg.currentEvent.readOnly
                Layout.fillWidth: true
                Layout.preferredHeight: 1
                color: dlg.borderColor
            }

            RowLayout {
                visible: (dlg.currentEvent.rsvp || "") !== "" && !dlg.currentEvent.readOnly
                Layout.fillWidth: true
                Layout.leftMargin: 18
                Layout.rightMargin: 18
                Layout.topMargin: 12
                Layout.bottomMargin: 12
                spacing: 6

                Label {
                    text: qsTr("Going?")
                    font.pixelSize: 12
                    font.weight: Font.Medium
                    color: dlg.mutedColor
                }

                Item { Layout.fillWidth: true }

                RenButton {
                    objectName: "rsvpYesButton"
                    iconName: "check"
                    iconSize: 12
                    text: qsTr("Yes")
                    variant: dlg.currentEvent.rsvp === "accepted" ? "active" : "secondary"
                    activeColor: dlg.acceptedColor
                    uppercase: true
                    onClicked: dlg.applyRsvp("accepted")
                }

                RenButton {
                    objectName: "rsvpMaybeButton"
                    iconName: "question"
                    iconSize: 12
                    text: qsTr("Maybe")
                    variant: dlg.currentEvent.rsvp === "tentative" ? "active" : "secondary"
                    activeColor: dlg.tentativeColor
                    uppercase: true
                    onClicked: dlg.applyRsvp("tentative")
                }

                RenButton {
                    objectName: "rsvpNoButton"
                    iconName: "close"
                    iconSize: 12
                    text: qsTr("No")
                    variant: dlg.currentEvent.rsvp === "declined" ? "active" : "secondary"
                    activeColor: dlg.declinedColor
                    uppercase: true
                    onClicked: dlg.applyRsvp("declined")
                }
            }
        }

        // ============================================================
        // CREATE / EDIT MODE — Clean Google-Calendar-inspired modal
        // ============================================================
        ColumnLayout {
            visible: dlg.editMode
            Layout.fillWidth: true
            spacing: 0

            Shortcut {
                sequence: "Ctrl+Return"
                enabled: dlg.opened && dlg.editMode && summaryField.text.trim() !== ""
                onActivated: dlg.save()
            }

            // Minimal top bar: subtle Quick-add toggle (create) or Edit label + Close
            RowLayout {
                Layout.fillWidth: true
                Layout.leftMargin: 18
                Layout.rightMargin: 12
                Layout.topMargin: 12
                Layout.bottomMargin: 4
                spacing: 6

                Label {
                    visible: !dlg.isCreating
                    text: qsTr("Edit event")
                    font.pixelSize: 11
                    font.weight: Font.DemiBold
                    font.capitalization: Font.AllUppercase
                    color: dlg.mutedColor
                }

                Item { Layout.fillWidth: true }

                RenButton {
                    visible: dlg.isCreating
                    text: qsTr("Quick add")
                    fontSize: 11
                    variant: dlg.showQuickAdd ? "active" : "ghost"
                    Layout.preferredHeight: 26
                    onClicked: {
                        dlg.showQuickAdd = !dlg.showQuickAdd
                        if (dlg.showQuickAdd)
                            quickAddField.forceActiveFocus()
                        else
                            summaryField.forceActiveFocus()
                    }
                }

                RenButton {
                    iconName: "close"
                    iconSize: 15
                    variant: "ghost"
                    Layout.preferredWidth: 28
                    Layout.preferredHeight: 28
                    ToolTip.visible: hovered
                    ToolTip.delay: 350
                    ToolTip.text: qsTr("Close")
                    onClicked: dlg.close()
                }
            }

            ScrollView {
                id: editScroll
                Layout.fillWidth: true
                Layout.preferredHeight: Math.min(540, editBodyCol.implicitHeight + 16)
                Layout.maximumHeight: 540
                contentWidth: availableWidth
                contentHeight: editBodyCol.implicitHeight + 16
                clip: true
                ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
                ScrollBar.vertical.policy: ScrollBar.AsNeeded

                ColumnLayout {
                    id: editBodyCol
                    width: Math.max(200, editScroll.availableWidth - 36)
                    x: 18
                    y: 4
                    spacing: 14

                    // Optional natural-language quick-add bar (shown on `A` or Quick-add toggle)
                    RowLayout {
                        visible: dlg.isCreating && dlg.showQuickAdd
                        Layout.fillWidth: true
                        spacing: 6

                        RenInput {
                            id: quickAddField
                            objectName: "quickAddField"
                            Layout.fillWidth: true
                            placeholderText: qsTr("Quick add: e.g. Lunch tomorrow 13:00-14:30 @Bistro")
                            onTextEdited: dlg.applyQuickAdd(false)
                            onAccepted: dlg.applyQuickAdd(true)
                        }

                        RenButton {
                            text: qsTr("Parse")
                            variant: "secondary"
                            fontSize: 11
                            uppercase: true
                            enabled: quickAddField.text.trim() !== ""
                            onClicked: dlg.applyQuickAdd(false)
                        }
                    }

                    // 1. Hero borderless underline Title (aligned with column 2 like Google Calendar)
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 12

                        Item {
                            Layout.preferredWidth: 22
                            Layout.preferredHeight: 36
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 4

                            Item {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 34

                                Text {
                                    visible: summaryField.text.length === 0
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: qsTr("Add title")
                                    font.pixelSize: 20
                                    color: Qt.alpha(theme.foreground, 0.42)
                                    elide: Text.ElideRight
                                }

                                TextInput {
                                    id: summaryField
                                    objectName: "eventSummaryField"
                                    anchors.fill: parent
                                    verticalAlignment: TextInput.AlignVCenter
                                    font.pixelSize: 20
                                    font.weight: Font.Medium
                                    color: theme.foreground
                                    selectionColor: Qt.alpha(theme.accent, 0.35)
                                    selectedTextColor: theme.foreground
                                    selectByMouse: true
                                    clip: true
                                    onAccepted: dlg.save()
                                }
                            }

                            Rectangle {
                                Layout.fillWidth: true
                                Layout.preferredHeight: summaryField.activeFocus ? 2 : 1
                                color: summaryField.activeFocus ? theme.accent : Qt.alpha(theme.foreground, 0.20)
                            }
                        }
                    }

                    // 2. Date & Time interactive chips + expandable All-day / Recurrence / Timezone
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 12

                        Item {
                            Layout.preferredWidth: 22
                            Layout.preferredHeight: 30
                            Layout.alignment: Qt.AlignTop

                            RenIcon {
                                anchors.centerIn: parent
                                name: "clock"
                                iconSize: 16
                                color: dlg.mutedColor
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 4

                            // Interactive date & time chips row (zero manual YYYY-MM-DD typing!)
                            Flow {
                                Layout.fillWidth: true
                                spacing: 4

                                // Start date chip
                                Rectangle {
                                    id: startDateChip
                                    height: 30
                                    width: startDateLbl.implicitWidth + 14
                                    radius: 0
                                    color: startDateHover.hovered ? dlg.hoverBg : "transparent"
                                    border.width: startDateHover.hovered ? 1 : 0
                                    border.color: Qt.alpha(theme.foreground, 0.24)

                                    Label {
                                        id: startDateLbl
                                        anchors.centerIn: parent
                                        text: dlg.formatChipDate(dlg.editStartDate)
                                        font.pixelSize: 13
                                        font.weight: Font.Medium
                                        color: theme.foreground
                                    }

                                    HoverHandler { id: startDateHover }
                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            dlg.datePickerTarget = "start"
                                            datePicker.openForDate(dlg.editStartDate, startDateChip)
                                        }
                                    }
                                }

                                // Start time chip
                                Rectangle {
                                    id: startTimeChip
                                    visible: !dlg.editAllDay
                                    height: 30
                                    width: startTimeLbl.implicitWidth + 14
                                    radius: 0
                                    color: startTimeHover.hovered ? dlg.hoverBg : "transparent"
                                    border.width: startTimeHover.hovered ? 1 : 0
                                    border.color: Qt.alpha(theme.foreground, 0.24)

                                    Label {
                                        id: startTimeLbl
                                        anchors.centerIn: parent
                                        text: dlg.formatChipTime(dlg.editStartMinutes)
                                        font.pixelSize: 13
                                        font.weight: Font.Medium
                                        color: theme.foreground
                                    }

                                    HoverHandler { id: startTimeHover }
                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            dlg.timePickerTarget = "start"
                                            timePicker.openForTime(dlg.editStartMinutes, -1, startTimeChip)
                                        }
                                    }
                                }

                                // Dash separator
                                Label {
                                    visible: !dlg.editAllDay || dlg.editEndDate !== dlg.editStartDate
                                    height: 30
                                    text: "–"
                                    font.pixelSize: 13
                                    color: dlg.mutedColor
                                    verticalAlignment: Text.AlignVCenter
                                }

                                // End time chip
                                Rectangle {
                                    id: endTimeChip
                                    visible: !dlg.editAllDay
                                    height: 30
                                    width: endTimeLbl.implicitWidth + 14
                                    radius: 0
                                    color: endTimeHover.hovered ? dlg.hoverBg : "transparent"
                                    border.width: endTimeHover.hovered ? 1 : 0
                                    border.color: Qt.alpha(theme.foreground, 0.24)

                                    Label {
                                        id: endTimeLbl
                                        anchors.centerIn: parent
                                        text: dlg.formatChipTime(dlg.editEndMinutes)
                                        font.pixelSize: 13
                                        font.weight: Font.Medium
                                        color: theme.foreground
                                    }

                                    HoverHandler { id: endTimeHover }
                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            dlg.timePickerTarget = "end"
                                            timePicker.openForTime(dlg.editEndMinutes, dlg.editStartMinutes, endTimeChip)
                                        }
                                    }
                                }

                                // End date chip (shown automatically for multi-day or all-day events)
                                Rectangle {
                                    id: endDateChip
                                    visible: dlg.editAllDay || dlg.editEndDate !== dlg.editStartDate
                                    height: 30
                                    width: endDateLbl.implicitWidth + 14
                                    radius: 0
                                    color: endDateHover.hovered ? dlg.hoverBg : "transparent"
                                    border.width: endDateHover.hovered ? 1 : 0
                                    border.color: Qt.alpha(theme.foreground, 0.24)

                                    Label {
                                        id: endDateLbl
                                        anchors.centerIn: parent
                                        text: dlg.formatChipDate(dlg.editEndDate)
                                        font.pixelSize: 13
                                        font.weight: Font.Medium
                                        color: theme.foreground
                                    }

                                    HoverHandler { id: endDateHover }
                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            dlg.datePickerTarget = "end"
                                            datePicker.openForDate(dlg.editEndDate, endDateChip)
                                        }
                                    }
                                }
                            }

                            // Clickable summary subline (Timezone · Recurrence) -> toggles inline options
                            Rectangle {
                                Layout.fillWidth: true
                                implicitHeight: 24
                                radius: 0
                                color: timeSubHover.hovered ? dlg.hoverBg : "transparent"

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 6
                                    anchors.rightMargin: 6
                                    spacing: 6

                                    Label {
                                        Layout.fillWidth: true
                                        text: dlg.timeOptionsSummary()
                                        font.pixelSize: 12
                                        color: timeSubHover.hovered ? theme.foreground : dlg.mutedColor
                                        elide: Text.ElideRight
                                    }

                                    RenIcon {
                                        name: dlg.timeOptionsExpanded ? "chevron-up" : "chevron-down"
                                        iconSize: 11
                                        color: dlg.mutedColor
                                    }
                                }

                                HoverHandler { id: timeSubHover }
                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: dlg.timeOptionsExpanded = !dlg.timeOptionsExpanded
                                }
                            }

                            // Expandable Time Options: All day, End date, Recurrence, Timezone
                            Rectangle {
                                visible: dlg.timeOptionsExpanded
                                Layout.fillWidth: true
                                Layout.topMargin: 4
                                implicitHeight: timeOptCol.implicitHeight + 20
                                clip: true
                                radius: 0
                                color: dlg.surfaceBg
                                border.color: dlg.borderColor
                                border.width: 1

                                ColumnLayout {
                                    id: timeOptCol
                                    anchors.fill: parent
                                    anchors.margins: 10
                                    spacing: 10

                                    // All day + optional End date picker
                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 10

                                        RenCheckBox {
                                            id: allDayCheck
                                            checked: dlg.editAllDay
                                            text: qsTr("All day")
                                            onToggled: dlg.editAllDay = checked
                                        }

                                        Item { Layout.fillWidth: true }

                                        RowLayout {
                                            visible: !dlg.editAllDay && dlg.editEndDate === dlg.editStartDate
                                            spacing: 6

                                            Label {
                                                text: qsTr("End date")
                                                font.pixelSize: 11
                                                color: dlg.mutedColor
                                            }

                                            RenButton {
                                                id: optEndDateBtn
                                                text: dlg.formatCompactDate(dlg.editEndDate)
                                                fontSize: 11
                                                variant: "secondary"
                                                Layout.preferredHeight: 26
                                                onClicked: {
                                                    dlg.datePickerTarget = "end"
                                                    datePicker.openForDate(dlg.editEndDate, optEndDateBtn)
                                                }
                                            }
                                        }
                                    }

                                    // Recurrence selector + custom builder
                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 8

                                        RenIcon {
                                            name: "repeat"
                                            iconSize: 14
                                            color: dlg.mutedColor
                                        }

                                        RenSelect {
                                            id: rruleCombo
                                            Layout.fillWidth: true
                                            Layout.preferredHeight: 30
                                            fontSize: 12
                                            model: dlg.rrulePresets
                                            textRole: "label"
                                        }
                                    }

                                    // Custom recurrence builder panel
                                    ColumnLayout {
                                        visible: rruleCombo.currentIndex === dlg.rrulePresets.length - 1
                                        Layout.fillWidth: true
                                        Layout.leftMargin: 22
                                        spacing: 8

                                        RowLayout {
                                            Layout.fillWidth: true
                                            spacing: 6

                                            Label {
                                                text: qsTr("Repeat every")
                                                font.pixelSize: 12
                                                color: dlg.mutedColor
                                            }

                                            RenInput {
                                                id: recIntervalField
                                                Layout.preferredWidth: 48
                                                implicitHeight: 28
                                                text: "1"
                                                onTextEdited: {
                                                    const v = parseInt(text, 10)
                                                    if (!isNaN(v) && v >= 1) dlg.recInterval = v
                                                }
                                            }

                                            RenSelect {
                                                id: customFreqCombo
                                                Layout.fillWidth: true
                                                Layout.preferredHeight: 28
                                                fontSize: 12
                                                model: dlg.customFreqOptions
                                                textRole: "label"
                                                onActivated: function(idx) {
                                                    if (idx >= 0 && idx < dlg.customFreqOptions.length)
                                                        dlg.recFreq = dlg.customFreqOptions[idx].code
                                                }
                                            }
                                        }

                                        RowLayout {
                                            visible: dlg.recFreq === "WEEKLY"
                                            Layout.fillWidth: true
                                            spacing: 4

                                            Label {
                                                text: qsTr("Repeat on")
                                                font.pixelSize: 12
                                                color: dlg.mutedColor
                                                rightPadding: 4
                                            }

                                            Repeater {
                                                model: dlg.weekDayButtons
                                                delegate: RenButton {
                                                    required property var modelData
                                                    readonly property bool activeDay: dlg.recByDays.indexOf(modelData.code) >= 0
                                                    Layout.preferredWidth: 28
                                                    Layout.preferredHeight: 26
                                                    text: modelData.label
                                                    fontSize: 11
                                                    variant: activeDay ? "active" : "secondary"
                                                    onClicked: dlg.toggleRecDay(modelData.code)
                                                }
                                            }

                                            Item { Layout.fillWidth: true }
                                        }

                                        RowLayout {
                                            Layout.fillWidth: true
                                            spacing: 6

                                            Label {
                                                text: qsTr("Ends")
                                                font.pixelSize: 12
                                                color: dlg.mutedColor
                                                rightPadding: 4
                                            }

                                            RenButton {
                                                text: qsTr("Never")
                                                fontSize: 11
                                                Layout.preferredHeight: 26
                                                variant: dlg.recEndMode === "never" ? "active" : "secondary"
                                                onClicked: dlg.recEndMode = "never"
                                            }

                                            RenButton {
                                                text: qsTr("On date")
                                                fontSize: 11
                                                Layout.preferredHeight: 26
                                                variant: dlg.recEndMode === "until" ? "active" : "secondary"
                                                onClicked: {
                                                    dlg.recEndMode = "until"
                                                    if (dlg.recUntilDate === "")
                                                        dlg.recUntilDate = dlg.editEndDate || dlg.editStartDate
                                                }
                                            }

                                            RenButton {
                                                text: qsTr("After")
                                                fontSize: 11
                                                Layout.preferredHeight: 26
                                                variant: dlg.recEndMode === "count" ? "active" : "secondary"
                                                onClicked: dlg.recEndMode = "count"
                                            }

                                            Item { Layout.fillWidth: true }
                                        }

                                        RowLayout {
                                            visible: dlg.recEndMode === "until"
                                            Layout.fillWidth: true
                                            spacing: 6

                                            RenButton {
                                                id: recUntilBtn
                                                text: dlg.formatChipDate(dlg.recUntilDate || dlg.editEndDate || dlg.editStartDate)
                                                fontSize: 11
                                                variant: "secondary"
                                                Layout.preferredHeight: 28
                                                onClicked: {
                                                    dlg.datePickerTarget = "until"
                                                    datePicker.openForDate(dlg.recUntilDate || dlg.editEndDate || dlg.editStartDate, recUntilBtn)
                                                }
                                            }
                                        }

                                        RowLayout {
                                            visible: dlg.recEndMode === "count"
                                            Layout.fillWidth: true
                                            spacing: 6

                                            RenInput {
                                                id: recCountField
                                                Layout.preferredWidth: 60
                                                implicitHeight: 28
                                                text: "10"
                                                onTextEdited: {
                                                    const v = parseInt(text, 10)
                                                    if (!isNaN(v) && v >= 1) dlg.recCount = v
                                                }
                                            }

                                            Label {
                                                text: qsTr("occurrences")
                                                font.pixelSize: 12
                                                color: dlg.mutedColor
                                            }
                                        }

                                        Label {
                                            Layout.fillWidth: true
                                            text: backend.describeRrule(dlg.currentRruleValue(), dlg.editStartDate)
                                            font.pixelSize: 11
                                            font.italic: true
                                            color: theme.accent
                                            wrapMode: Text.Wrap
                                        }
                                    }

                                    // Timezone input (only when not all-day)
                                    RowLayout {
                                        visible: !dlg.editAllDay
                                        Layout.fillWidth: true
                                        spacing: 8

                                        Label {
                                            text: qsTr("Timezone (IANA)")
                                            font.pixelSize: 11
                                            color: dlg.mutedColor
                                        }

                                        RenInput {
                                            id: tzField
                                            Layout.fillWidth: true
                                            implicitHeight: 28
                                            fontSize: 12
                                            placeholderText: qsTr("Timezone (IANA)")
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // 3. Guests (borderless inline row, Google Calendar style)
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 12

                        Item {
                            Layout.preferredWidth: 22
                            Layout.preferredHeight: 32
                            Layout.alignment: Qt.AlignTop

                            RenIcon {
                                anchors.centerIn: parent
                                name: "users"
                                iconSize: 16
                                color: dlg.mutedColor
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 6

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 6

                                Rectangle {
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 32
                                    radius: 0
                                    color: guestsRowHover.hovered && !attendeesField.activeFocus ? dlg.hoverBg : "transparent"

                                    RenInput {
                                        id: attendeesField
                                        anchors.fill: parent
                                        anchors.leftMargin: 6
                                        anchors.rightMargin: 6
                                        borderless: true
                                        placeholderText: qsTr("Add guests")
                                        onAccepted: {
                                            dlg.addAttendeeEmails(text)
                                            text = ""
                                        }
                                    }

                                    Rectangle {
                                        visible: attendeesField.activeFocus
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.bottom: parent.bottom
                                        height: 1
                                        color: theme.accent
                                    }

                                    HoverHandler { id: guestsRowHover }
                                }

                                RenButton {
                                    visible: attendeesField.text.trim().indexOf("@") > 0
                                    text: qsTr("Add")
                                    variant: "secondary"
                                    fontSize: 11
                                    uppercase: true
                                    Layout.preferredHeight: 28
                                    onClicked: {
                                        dlg.addAttendeeEmails(attendeesField.text)
                                        attendeesField.text = ""
                                    }
                                }
                            }

                            // Autocomplete contact suggestions
                            Flow {
                                readonly property var suggestions: dlg.contactSuggestions()
                                visible: suggestions.length > 0
                                Layout.fillWidth: true
                                spacing: 4

                                Repeater {
                                    model: parent.suggestions
                                    delegate: RenButton {
                                        required property string modelData
                                        text: modelData
                                        fontSize: 11
                                        variant: "secondary"
                                        Layout.preferredHeight: 26
                                        onClicked: {
                                            dlg.addAttendeeEmails(modelData)
                                            attendeesField.text = ""
                                            attendeesField.forceActiveFocus()
                                        }
                                    }
                                }
                            }

                            // Added guest chips with RSVP status dot & remove button
                            Flow {
                                visible: dlg.editAttendees.length > 0
                                Layout.fillWidth: true
                                spacing: 4

                                Repeater {
                                    model: dlg.editAttendees
                                    delegate: Rectangle {
                                        id: chip
                                        required property var modelData
                                        readonly property string st: (modelData.status || "").toLowerCase()
                                        height: 24
                                        width: chipRow.implicitWidth + 12
                                        radius: 0
                                        color: dlg.surfaceBg
                                        border.color: dlg.borderColor
                                        border.width: 1

                                        RowLayout {
                                            id: chipRow
                                            anchors.centerIn: parent
                                            spacing: 5

                                            Rectangle {
                                                Layout.preferredWidth: 6
                                                Layout.preferredHeight: 6
                                                radius: 0
                                                color: chip.st === "accepted"
                                                    ? dlg.acceptedColor
                                                    : (chip.st === "declined"
                                                        ? dlg.declinedColor
                                                        : (chip.st === "tentative" ? dlg.tentativeColor : dlg.mutedColor))

                                                HoverHandler { id: chipStatusHover }
                                                ToolTip.visible: chipStatusHover.hovered
                                                ToolTip.delay: 350
                                                ToolTip.text: dlg.guestStatusLabel(chip.st)
                                            }

                                            Label {
                                                text: chip.modelData.email
                                                font.pixelSize: 11
                                                color: theme.foreground
                                            }

                                            MouseArea {
                                                Layout.preferredWidth: 14
                                                Layout.preferredHeight: 14
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: dlg.removeAttendee(chip.modelData.email)

                                                RenIcon {
                                                    anchors.centerIn: parent
                                                    name: "close"
                                                    iconSize: 10
                                                    color: dlg.mutedColor
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // 4. Location (borderless inline row)
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 12

                        Item {
                            Layout.preferredWidth: 22
                            Layout.preferredHeight: 32

                            RenIcon {
                                anchors.centerIn: parent
                                name: "map-pin"
                                iconSize: 16
                                color: dlg.mutedColor
                            }
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 32
                            radius: 0
                            color: locRowHover.hovered && !locationField.activeFocus ? dlg.hoverBg : "transparent"

                            RenInput {
                                id: locationField
                                anchors.fill: parent
                                anchors.leftMargin: 6
                                anchors.rightMargin: 6
                                borderless: true
                                placeholderText: qsTr("Add location")
                            }

                            Rectangle {
                                visible: locationField.activeFocus
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.bottom: parent.bottom
                                height: 1
                                color: theme.accent
                            }

                            HoverHandler { id: locRowHover }
                        }
                    }

                    // 5. Description (single click-to-expand row when empty, multi-line box when active)
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 12

                        Item {
                            Layout.preferredWidth: 22
                            Layout.preferredHeight: 32
                            Layout.alignment: Qt.AlignTop

                            RenIcon {
                                anchors.centerIn: parent
                                name: "align-left"
                                iconSize: 16
                                color: dlg.mutedColor
                            }
                        }

                        // Collapsed placeholder row
                        Rectangle {
                            visible: !dlg.descExpanded && descArea.text.length === 0
                            Layout.fillWidth: true
                            Layout.preferredHeight: 32
                            radius: 0
                            color: descPlaceholderHover.hovered ? dlg.hoverBg : "transparent"

                            Label {
                                anchors.fill: parent
                                leftPadding: 6
                                rightPadding: 6
                                text: qsTr("Add description")
                                font.pixelSize: 13
                                color: Qt.alpha(theme.foreground, 0.45)
                                verticalAlignment: Text.AlignVCenter
                            }

                            HoverHandler { id: descPlaceholderHover }
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.IBeamCursor
                                onClicked: {
                                    dlg.descExpanded = true
                                    descArea.forceActiveFocus()
                                }
                            }
                        }

                        // Expanded multi-line editor
                        Rectangle {
                            visible: dlg.descExpanded || descArea.text.length > 0
                            Layout.fillWidth: true
                            Layout.preferredHeight: 84
                            radius: 0
                            color: Qt.alpha(theme.foreground, 0.05)
                            border.width: 1
                            border.color: descArea.activeFocus ? theme.accent : dlg.borderColor

                            ScrollView {
                                anchors.fill: parent
                                anchors.margins: 4

                                TextArea {
                                    id: descArea
                                    placeholderText: qsTr("Add description")
                                    placeholderTextColor: Qt.alpha(theme.foreground, 0.45)
                                    color: theme.foreground
                                    font.pixelSize: 13
                                    wrapMode: TextArea.Wrap
                                    background: Item {}
                                }
                            }
                        }
                    }

                    // 6. Calendar (color swatch picker) + Notifications subline (Google Calendar style)
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 12

                        Item {
                            Layout.preferredWidth: 22
                            Layout.preferredHeight: 30
                            Layout.alignment: Qt.AlignTop

                            RenIcon {
                                anchors.centerIn: parent
                                name: "calendar"
                                iconSize: 16
                                color: dlg.mutedColor
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 4

                            // Calendar picker chip + optional per-event Google color swatch
                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 6

                                Rectangle {
                                    id: calPickerBtn
                                    Layout.maximumWidth: 330
                                    implicitWidth: calPickerRow.implicitWidth + 16
                                    implicitHeight: 30
                                    radius: 0
                                    color: calPickerHover.hovered ? dlg.hoverBg : "transparent"
                                    border.width: calPickerHover.hovered ? 1 : 0
                                    border.color: Qt.alpha(theme.foreground, 0.24)

                                    RowLayout {
                                        id: calPickerRow
                                        anchors.fill: parent
                                        anchors.leftMargin: 6
                                        anchors.rightMargin: 8
                                        spacing: 8

                                        Label {
                                            Layout.maximumWidth: 260
                                            text: dlg.activeCalendarInfo ? (dlg.activeCalendarInfo.name || "") : ""
                                            font.pixelSize: 13
                                            font.weight: Font.Medium
                                            color: theme.foreground
                                            elide: Text.ElideRight
                                        }

                                        Rectangle {
                                            visible: !dlg.supportsEventColor
                                            Layout.preferredWidth: 10
                                            Layout.preferredHeight: 10
                                            radius: 0
                                            color: dlg.activeCalendarInfo ? (dlg.activeCalendarInfo.color || theme.accent) : theme.accent
                                        }

                                        RenIcon {
                                            name: "chevron-down"
                                            iconSize: 11
                                            color: dlg.mutedColor
                                        }
                                    }

                                    HoverHandler { id: calPickerHover }
                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            const pt = calPickerBtn.mapToItem(Overlay.overlay, 0, calPickerBtn.height + 4)
                                            calendarPicker.x = Math.max(8, Math.min(pt.x, Overlay.overlay.width - 260))
                                            calendarPicker.y = Math.max(8, Math.min(pt.y, Overlay.overlay.height - 240))
                                            calendarPicker.open()
                                        }
                                    }
                                }

                                // Per-event Google color swatch picker (Google calendars only)
                                Rectangle {
                                    id: evColorBtn
                                    visible: dlg.supportsEventColor
                                    implicitWidth: 42
                                    implicitHeight: 30
                                    radius: 0
                                    color: evColorHover.hovered ? dlg.hoverBg : "transparent"
                                    border.width: evColorHover.hovered ? 1 : 0
                                    border.color: Qt.alpha(theme.foreground, 0.24)

                                    RowLayout {
                                        anchors.centerIn: parent
                                        spacing: 5

                                        Rectangle {
                                            Layout.preferredWidth: 12
                                            Layout.preferredHeight: 12
                                            radius: 0
                                            color: dlg.activeEventColor
                                        }

                                        RenIcon {
                                            name: "chevron-down"
                                            iconSize: 10
                                            color: dlg.mutedColor
                                        }
                                    }

                                    HoverHandler { id: evColorHover }
                                    ToolTip.visible: evColorHover.hovered
                                    ToolTip.delay: 350
                                    ToolTip.text: qsTr("Event color")
                                    MouseArea {
                                        anchors.fill: parent
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            const pt = evColorBtn.mapToItem(Overlay.overlay, 0, evColorBtn.height + 4)
                                            eventColorPicker.x = Math.max(8, Math.min(pt.x, Overlay.overlay.width - 210))
                                            eventColorPicker.y = Math.max(8, Math.min(pt.y, Overlay.overlay.height - 160))
                                            eventColorPicker.open()
                                        }
                                    }
                                }

                                Item { Layout.fillWidth: true }
                            }

                            // Notifications summary subline -> expands multi-reminder editor
                            Rectangle {
                                Layout.fillWidth: true
                                implicitHeight: 24
                                radius: 0
                                color: remSubHover.hovered ? dlg.hoverBg : "transparent"

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 6
                                    anchors.rightMargin: 6
                                    spacing: 6

                                    RenIcon {
                                        name: "bell"
                                        iconSize: 12
                                        color: dlg.mutedColor
                                    }

                                    Label {
                                        Layout.fillWidth: true
                                        text: dlg.remindersSummaryText()
                                        font.pixelSize: 12
                                        color: remSubHover.hovered ? theme.foreground : dlg.mutedColor
                                        elide: Text.ElideRight
                                    }

                                    RenIcon {
                                        name: dlg.remindersExpanded ? "chevron-up" : "chevron-down"
                                        iconSize: 11
                                        color: dlg.mutedColor
                                    }
                                }

                                HoverHandler { id: remSubHover }
                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: dlg.remindersExpanded = !dlg.remindersExpanded
                                }
                            }

                            // Expandable multi-reminder chips + preset selector
                            Rectangle {
                                visible: dlg.remindersExpanded
                                Layout.fillWidth: true
                                Layout.topMargin: 4
                                implicitHeight: remPanelCol.implicitHeight + 16
                                radius: 0
                                color: dlg.surfaceBg
                                border.color: dlg.borderColor
                                border.width: 1

                                ColumnLayout {
                                    id: remPanelCol
                                    anchors.fill: parent
                                    anchors.margins: 8
                                    spacing: 8

                                    Flow {
                                        visible: dlg.editReminders.length > 0
                                        Layout.fillWidth: true
                                        spacing: 4

                                        Repeater {
                                            model: dlg.editReminders
                                            delegate: Rectangle {
                                                id: remChip
                                                required property int modelData
                                                height: 24
                                                width: remChipRow.implicitWidth + 12
                                                radius: 0
                                                color: Qt.alpha(theme.foreground, 0.06)
                                                border.color: dlg.borderColor
                                                border.width: 1

                                                RowLayout {
                                                    id: remChipRow
                                                    anchors.centerIn: parent
                                                    spacing: 6

                                                    Label {
                                                        text: dlg.formatReminderMinutes(remChip.modelData)
                                                        font.pixelSize: 11
                                                        color: theme.foreground
                                                    }

                                                    MouseArea {
                                                        Layout.preferredWidth: 14
                                                        Layout.preferredHeight: 14
                                                        cursorShape: Qt.PointingHandCursor
                                                        onClicked: dlg.removeEditReminder(remChip.modelData)

                                                        RenIcon {
                                                            anchors.centerIn: parent
                                                            name: "close"
                                                            iconSize: 10
                                                            color: dlg.mutedColor
                                                        }
                                                    }
                                                }
                                            }
                                        }
                                    }

                                    RenSelect {
                                        id: reminderCombo
                                        Layout.fillWidth: true
                                        Layout.preferredHeight: 30
                                        fontSize: 12
                                        model: dlg.reminderPresets
                                        textRole: "label"
                                        onActivated: function(idx) {
                                            if (idx > 0 && idx < dlg.reminderPresets.length) {
                                                dlg.addEditReminder(dlg.reminderPresets[idx].mins)
                                            }
                                            currentIndex = 0
                                        }
                                    }
                                }
                            }
                        }
                    }

                    Item { Layout.preferredHeight: 4 }
                }
            }

            // Footer Cancel / Save
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 1
                color: dlg.borderColor
            }

            RowLayout {
                Layout.fillWidth: true
                Layout.leftMargin: 18
                Layout.rightMargin: 18
                Layout.topMargin: 12
                Layout.bottomMargin: 12
                spacing: 8

                Item { Layout.fillWidth: true }

                RenButton {
                    text: qsTr("Cancel")
                    variant: "ghost"
                    uppercase: true
                    onClicked: dlg.close()
                }

                RenButton {
                    objectName: "saveEventButton"
                    text: qsTr("Save")
                    variant: "primary"
                    uppercase: true
                    enabled: summaryField.text.trim() !== "" && backend.writableCalendars.length > 0
                    onClicked: dlg.save()
                }
            }
        }
    }

    // Mini-calendar date picker popup
    DatePickerPopup {
        id: datePicker
        parent: Overlay.overlay
        onDatePicked: function(isoDate) {
            if (dlg.datePickerTarget === "start")
                dlg.applyPickedStartDate(isoDate)
            else if (dlg.datePickerTarget === "end")
                dlg.applyPickedEndDate(isoDate)
            else if (dlg.datePickerTarget === "until")
                dlg.recUntilDate = isoDate
        }
    }

    // Scrollable 15-minute time picker popup
    TimePickerPopup {
        id: timePicker
        parent: Overlay.overlay
        onTimePicked: function(minutes) {
            if (dlg.timePickerTarget === "start")
                dlg.applyPickedStartTime(minutes)
            else
                dlg.applyPickedEndTime(minutes)
        }
    }

    // Color-coded destination calendar picker popup (with keyboard arrow navigation)
    Popup {
        id: calendarPicker
        parent: Overlay.overlay
        padding: 4
        focus: true
        closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
        Material.roundedScale: Material.NotRounded

        onOpened: {
            const cals = backend.writableCalendars || []
            let idx = 0
            for (let i = 0; i < cals.length; ++i) {
                if (cals[i].slug === dlg.editCalendarSlug) { idx = i; break }
            }
            calPickList.currentIndex = idx
            calPickList.positionViewAtIndex(idx, ListView.Contain)
            calPickList.forceActiveFocus()
        }

        function commitIndex(idx) {
            const cals = backend.writableCalendars || []
            if (idx >= 0 && idx < cals.length) {
                dlg.editCalendarSlug = cals[idx].slug
                if (cals[idx].provider !== "google")
                    dlg.editEventColor = ""
                calendarPicker.close()
            }
        }

        background: Rectangle {
            color: Qt.tint(theme.background, Qt.alpha(theme.foreground, 0.06))
            border.color: Qt.alpha(theme.foreground, 0.18)
            border.width: 1
            radius: 0
        }

        contentItem: ListView {
            id: calPickList
            implicitWidth: 248
            implicitHeight: Math.min(240, count * 30)
            clip: true
            focus: true
            boundsBehavior: Flickable.StopAtBounds
            model: backend.writableCalendars
            ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

            Keys.onUpPressed: {
                if (currentIndex > 0) {
                    currentIndex -= 1
                    positionViewAtIndex(currentIndex, ListView.Contain)
                }
            }
            Keys.onDownPressed: {
                if (currentIndex + 1 < count) {
                    currentIndex += 1
                    positionViewAtIndex(currentIndex, ListView.Contain)
                }
            }
            Keys.onReturnPressed: calendarPicker.commitIndex(currentIndex)
            Keys.onEnterPressed: calendarPicker.commitIndex(currentIndex)
            Keys.onSpacePressed: calendarPicker.commitIndex(currentIndex)

            delegate: Rectangle {
                id: calPickRow
                required property var modelData
                required property int index
                readonly property bool isSel: modelData.slug === dlg.editCalendarSlug
                readonly property bool isHighlighted: index === calPickList.currentIndex
                width: calPickList.width
                height: 30
                radius: 0
                color: isSel
                    ? Qt.alpha(theme.accent, isHighlighted ? 0.32 : 0.22)
                    : (isHighlighted || calPickHover.hovered ? dlg.hoverBg : "transparent")

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 8
                    anchors.rightMargin: 8
                    spacing: 8

                    Rectangle {
                        Layout.preferredWidth: 10
                        Layout.preferredHeight: 10
                        radius: 0
                        color: calPickRow.modelData.color || theme.accent
                    }

                    Label {
                        Layout.fillWidth: true
                        text: calPickRow.modelData.name || calPickRow.modelData.slug
                        font.pixelSize: 12
                        font.weight: calPickRow.isSel ? Font.DemiBold : Font.Normal
                        color: calPickRow.isSel ? theme.accent : theme.foreground
                        elide: Text.ElideRight
                    }

                    RenIcon {
                        visible: calPickRow.isSel
                        name: "check"
                        iconSize: 12
                        color: theme.accent
                    }
                }

                HoverHandler {
                    id: calPickHover
                    onHoveredChanged: if (hovered) calPickList.currentIndex = calPickRow.index
                }
                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: calendarPicker.commitIndex(calPickRow.index)
                }
            }
        }
    }

    // Per-event Google color swatch picker popup
    Popup {
        id: eventColorPicker
        parent: Overlay.overlay
        padding: 10
        focus: true
        closePolicy: Popup.CloseOnEscape | Popup.CloseOnPressOutside
        Material.roundedScale: Material.NotRounded

        background: Rectangle {
            color: Qt.tint(theme.background, Qt.alpha(theme.foreground, 0.06))
            border.color: Qt.alpha(theme.foreground, 0.18)
            border.width: 1
            radius: 0
        }

        contentItem: ColumnLayout {
            implicitWidth: 184
            spacing: 8

            // Reset to calendar default color
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 28
                radius: 0
                color: dlg.editEventColor === ""
                    ? Qt.alpha(theme.accent, 0.22)
                    : (defColHover.hovered ? dlg.hoverBg : "transparent")

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 6
                    anchors.rightMargin: 6
                    spacing: 8

                    Rectangle {
                        Layout.preferredWidth: 12
                        Layout.preferredHeight: 12
                        radius: 0
                        color: dlg.activeCalendarInfo ? (dlg.activeCalendarInfo.color || theme.accent) : theme.accent
                    }

                    Label {
                        Layout.fillWidth: true
                        text: qsTr("Calendar color")
                        font.pixelSize: 12
                        font.weight: dlg.editEventColor === "" ? Font.DemiBold : Font.Normal
                        color: dlg.editEventColor === "" ? theme.accent : theme.foreground
                    }

                    RenIcon {
                        visible: dlg.editEventColor === ""
                        name: "check"
                        iconSize: 11
                        color: theme.accent
                    }
                }

                HoverHandler { id: defColHover }
                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        dlg.editEventColor = ""
                        eventColorPicker.close()
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 1
                color: dlg.borderColor
            }

            // 11 official Google Calendar event colors
            GridLayout {
                Layout.fillWidth: true
                columns: 6
                uniformCellWidths: true
                columnSpacing: 6
                rowSpacing: 6

                Repeater {
                    model: dlg.googleEventColors
                    delegate: Rectangle {
                        id: swCell
                        required property var modelData
                        readonly property bool isSel: dlg.editEventColor.toLowerCase() === modelData.hex.toLowerCase()
                        Layout.preferredWidth: 24
                        Layout.preferredHeight: 24
                        radius: 0
                        color: modelData.hex
                        border.width: isSel ? 2 : (swHover.hovered ? 1 : 0)
                        border.color: theme.foreground

                        RenIcon {
                            visible: swCell.isSel
                            anchors.centerIn: parent
                            name: "check"
                            iconSize: 12
                            color: "#ffffff"
                        }

                        HoverHandler { id: swHover }
                        ToolTip.visible: swHover.hovered
                        ToolTip.delay: 350
                        ToolTip.text: swCell.modelData.name
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                dlg.editEventColor = swCell.modelData.hex
                                eventColorPicker.close()
                            }
                        }
                    }
                }
            }
        }
    }

    // Recurring event scope prompt (This / Following / All)
    Popup {
        id: scopePopup
        anchors.centerIn: Overlay.overlay
        modal: true
        focus: true
        padding: 18
        Material.roundedScale: Material.NotRounded

        background: Rectangle {
            color: dlg.popoverBg
            border.color: dlg.borderColor
            border.width: 1
            radius: 0
        }

        Overlay.modal: Rectangle {
            color: Qt.rgba(0, 0, 0, 0.5)
        }

        contentItem: ColumnLayout {
            implicitWidth: 300
            spacing: 10

            Label {
                text: dlg.pendingScopeAction === "delete"
                    ? qsTr("Delete recurring event")
                    : qsTr("Edit recurring event")
                font.pixelSize: 14
                font.weight: Font.DemiBold
                font.capitalization: Font.AllUppercase
                color: theme.foreground
            }

            RenButton {
                Layout.fillWidth: true
                text: qsTr("This event")
                variant: "secondary"
                onClicked: dlg.commitScope("this")
            }

            RenButton {
                Layout.fillWidth: true
                text: qsTr("This and following")
                variant: "secondary"
                onClicked: dlg.commitScope("following")
            }

            RenButton {
                Layout.fillWidth: true
                text: qsTr("All events")
                variant: dlg.pendingScopeAction === "delete" ? "destructive" : "secondary"
                onClicked: dlg.commitScope("all")
            }

            RenButton {
                Layout.fillWidth: true
                text: qsTr("Cancel")
                variant: "ghost"
                uppercase: true
                onClicked: scopePopup.close()
            }
        }
    }
}
