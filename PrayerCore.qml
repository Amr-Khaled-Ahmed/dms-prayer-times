pragma Singleton

// PrayerCore.qml — shared helpers for every Prayer Times Enhanced surface.
// The bar widget, dashboard tab, dashboard card and desktop widget all use
// this singleton so cache parsing, formatting, prayer-period logic, audio
// coordination and ownership election stay consistent.

import QtQuick
import Quickshell
import Quickshell.Io
import qs.Common
import qs.Services

Singleton {
    id: root

    // ── Static data ─────────────────────────────────────────────────────────
    readonly property var surahNames: [
        "الفاتحة", "البقرة", "آل عمران", "النساء", "المائدة", "الأنعام", "الأعراف", "الأنفال",
        "التوبة", "يونس", "هود", "يوسف", "الرعد", "إبراهيم", "الحجر", "النحل",
        "الإسراء", "الكهف", "مريم", "طه", "الأنبياء", "الحج", "المؤمنون", "النور",
        "الفرقان", "الشعراء", "النمل", "القصص", "العنكبوت", "الروم", "لقمان", "السجدة",
        "الأحزاب", "سبأ", "فاطر", "يس", "الصافات", "ص", "الزمر", "غافر",
        "فصلت", "الشورى", "الزخرف", "الدخان", "الجاثية", "الأحقاف", "محمد", "الفتح",
        "الحجرات", "ق", "الذاريات", "الطور", "النجم", "القمر", "الرحمن", "الواقعة",
        "الحديد", "المجادلة", "الحشر", "الممتحنة", "الصف", "الجمعة", "المنافقون", "التغابن",
        "الطلاق", "التحريم", "الملك", "القلم", "الحاقة", "المعارج", "نوح", "الجن",
        "المزمل", "المدثر", "القيامة", "الإنسان", "المرسلات", "النبأ", "النازعات", "عبس",
        "التكوير", "الانفطار", "المطففين", "الانشقاق", "البروج", "الطارق", "الأعلى", "الغاشية",
        "الفجر", "البلد", "الشمس", "الليل", "الضحى", "الشرح", "التين", "العلق",
        "القدر", "البينة", "الزلزلة", "العاديات", "القارعة", "التكاثر", "العصر", "الهمزة",
        "الفيل", "قريش", "الماعون", "الكوثر", "الكافرون", "النصر", "المسد", "الإخلاص",
        "الفلق", "الناس"
    ]

    readonly property var prayerIcons: ({
        "Fajr": "bedtime",
        "Dhuhr": "wb_sunny",
        "Asr": "light_mode",
        "Maghrib": "wb_twilight",
        "Isha": "bedtime"
    })

    // ── Audio player detection ──────────────────────────────────────────────
    // Probed once so play actions don't shell out on every tap.
    property string availablePlayer: ""
    property bool playerChecked: false
    readonly property bool playerMissing: playerChecked && availablePlayer === ""

    Component.onCompleted: detectPlayer()

    function detectPlayer() {
        Proc.runCommand("prayerTimes.detectPlayer", ["sh", "-c",
            "command -v mpv >/dev/null 2>&1 && echo mpv || " +
            "(command -v ffplay >/dev/null 2>&1 && echo ffplay || " +
            "(command -v cvlc >/dev/null 2>&1 && echo cvlc || true))"],
            function(stdout, exitCode) {
                root.availablePlayer = String(stdout || "").trim()
                root.playerChecked = true
            }, 0, 5000)
    }

    // Build a player command. `options` supports {volume, ipcSocket}.
    function playerCommandFor(target, options) {
        options = options || {}
        const volume = Number(options.volume)
        const hasVolume = Number.isFinite(volume) && volume >= 0 && volume <= 100
        const ipcSocket = String(options.ipcSocket || "")

        if (root.availablePlayer === "mpv") {
            let flags = ""
            if (hasVolume && volume < 100) flags += " --volume=" + Math.round(volume)
            if (ipcSocket !== "") flags += " --input-ipc-server=\"" + ipcSocket + "\""
            return ["sh", "-c",
                "exec mpv --no-video --really-quiet" + flags + " -- \"$0\"", target]
        }
        if (root.availablePlayer === "ffplay") {
            let flags = ""
            if (hasVolume && volume < 100) flags += " -volume " + Math.round(volume)
            return ["sh", "-c",
                "exec ffplay -nodisp -autoexit -loglevel quiet" + flags + " -- \"$0\"", target]
        }
        if (root.availablePlayer === "cvlc") {
            return ["sh", "-c", "exec cvlc --play-and-exit -q -- \"$0\"", target]
        }
        return ["sh", "-c",
            "dms notify -a 'Prayer Times Enhanced' 'No audio player found — install mpv, ffplay, or cvlc'"]
    }

    function canPause() {
        return root.availablePlayer === "mpv"
    }

    // Send a JSON command to an mpv IPC socket without extra dependencies.
    function mpvCommand(socketPath, commandArray) {
        if (root.availablePlayer !== "mpv" || socketPath === "")
            return
        const payload = JSON.stringify({ command: commandArray })
        Proc.runCommand("prayerTimes.mpvIpc", ["python3", "-c",
            "import socket,sys\n" +
            "s=socket.socket(socket.AF_UNIX)\n" +
            "s.connect(sys.argv[1])\n" +
            "s.sendall((sys.argv[2]+chr(10)).encode())\n" +
            "s.close()",
            socketPath, payload], function() {}, 0, 4000)
    }

    // ── Ownership election (per plugin, through PluginService globals) ──────
    function claimOwner(pluginId, name, token) {
        if (!pluginId || token === "")
            return false
        const owner = PluginService.getGlobalVar(pluginId, name, "")
        if (owner === "") {
            PluginService.setGlobalVar(pluginId, name, token)
            return true
        }
        return owner === token
    }

    function isOwner(pluginId, name, token) {
        return token !== ""
                && PluginService.getGlobalVar(pluginId, name, "") === token
    }

    function releaseOwner(pluginId, name, token) {
        if (token !== ""
                && PluginService.getGlobalVar(pluginId, name, "") === token)
            PluginService.setGlobalVar(pluginId, name, "")
    }

    // Any surface can ask the current refresh owner to fetch.
    function requestRefresh(pluginId) {
        const current = Number(PluginService.getGlobalVar(pluginId, "refreshRequest", 0))
        PluginService.setGlobalVar(pluginId, "refreshRequest",
            (Number.isFinite(current) ? current : 0) + 1)
    }

    // ── Audio coordination (only one player across all surfaces) ────────────
    function claimAudio(pluginId, token, kind, surah) {
        PluginService.setGlobalVar(pluginId, "audioOwner", token)
        PluginService.setGlobalVar(pluginId, "audioKind", kind)
        PluginService.setGlobalVar(pluginId, "audioSurah", surah === undefined ? -1 : surah)
    }

    function releaseAudio(pluginId, token) {
        if (PluginService.getGlobalVar(pluginId, "audioOwner", "") !== token)
            return
        PluginService.setGlobalVar(pluginId, "audioKind", "")
        PluginService.setGlobalVar(pluginId, "audioSurah", -1)
        PluginService.setGlobalVar(pluginId, "audioOwner", "")
    }

    function audioOwnedByOther(pluginId, token) {
        const owner = PluginService.getGlobalVar(pluginId, "audioOwner", "")
        return owner !== "" && owner !== token
    }

    // ── Formatting / parsing helpers ────────────────────────────────────────
    function todayString(date) {
        return Qt.formatDate(date || new Date(), "yyyy-MM-dd")
    }

    function hasText(value) {
        return value !== undefined && value !== null && String(value).trim() !== ""
    }

    // A manual location is usable when it has valid coordinates and either an
    // IANA timezone name or a numeric UTC offset. This is deliberately stricter
    // than Number(x) so empty strings do not turn into 0,0 (null island).
    function hasUsableManualLocation(latitude, longitude, timeZoneName, timeZoneOffset) {
        if (!hasText(latitude) || !hasText(longitude))
            return false
        const lat = Number(latitude)
        const lon = Number(longitude)
        if (!Number.isFinite(lat) || lat < -90 || lat > 90)
            return false
        if (!Number.isFinite(lon) || lon < -180 || lon > 180)
            return false
        if (hasText(timeZoneName))
            return true
        if (!hasText(timeZoneOffset))
            return false
        const offset = Number(timeZoneOffset)
        return Number.isFinite(offset) && offset >= -14 && offset <= 14
    }

    function stripTZ(value) {
        return value ? String(value).split(" ")[0] : ""
    }

    function timeToMin(hhmm) {
        const parts = String(hhmm).split(":")
        return parseInt(parts[0], 10) * 60 + parseInt(parts[1], 10)
    }

    function formatTime(time24h, use12H) {
        if (!time24h || time24h === "") return ""
        if (!use12H) return time24h
        const parts = String(time24h).split(":")
        if (parts.length < 2) return time24h
        let hours = parseInt(parts[0], 10)
        const minutes = parts[1]
        const ampm = hours >= 12 ? "PM" : "AM"
        hours = hours % 12
        if (hours === 0) hours = 12
        return hours + ":" + minutes + " " + ampm
    }

    function formatGregorian(value) {
        if (!value) return ""
        let text = String(value)
        if (text.indexOf("T") === -1 && text.length === 10)
            text += "T12:00:00"
        const date = new Date(text)
        if (isNaN(date.getTime())) return String(value)
        return date.toLocaleDateString(Qt.locale(), Locale.LongFormat)
    }

    function formatCountdown(totalSeconds, showSeconds) {
        if (totalSeconds <= 0) return showSeconds ? "00:00" : "0 min"
        const hours = Math.floor(totalSeconds / 3600)
        const minutes = Math.floor((totalSeconds % 3600) / 60)
        const seconds = totalSeconds % 60
        if (showSeconds) {
            const mm = (minutes < 10 ? "0" : "") + minutes
            const ss = (seconds < 10 ? "0" : "") + seconds
            if (hours > 0) return (hours < 10 ? "0" : "") + hours + ":" + mm + ":" + ss
            return mm + ":" + ss
        }
        const mm = (minutes < 10 ? "0" : "") + minutes
        if (hours > 0) return (hours < 10 ? "0" : "") + hours + ":" + mm
        return minutes + " min"
    }

    function pad3(value) {
        let text = "" + value
        while (text.length < 3) text = "0" + text
        return text
    }

    function getPrayerIcon(name) {
        return root.prayerIcons[name] || "mosque"
    }

    // ── Cache parsing ───────────────────────────────────────────────────────
    // Returns a normalised object; `ok` is false when the cache is unusable.
    function parseCache(obj) {
        const result = {
            ok: false,
            stale: false,
            rawDate: "",
            dateGreg: "",
            dateHijr: "",
            dateHijrNext: "",
            tomorrowFajr: "",
            qibla: -1,
            times: { fajr: "", sunrise: "", dhuhr: "", asr: "", maghrib: "", isha: "", imsak: "" }
        }
        if (!obj || !Array.isArray(obj.times) || obj.times.length < 6)
            return result

        const t = obj.times
        result.ok = true
        result.times = {
            fajr: root.stripTZ(t[0]),
            sunrise: root.stripTZ(t[1]),
            dhuhr: root.stripTZ(t[2]),
            asr: root.stripTZ(t[3]),
            maghrib: root.stripTZ(t[4]),
            isha: root.stripTZ(t[5]),
            imsak: root.stripTZ(obj.imsak || t[6] || "")
        }
        result.rawDate = obj.date || ""
        result.dateGreg = root.formatGregorian(obj.date || "")
        result.dateHijr = obj.hijri || ""
        result.dateHijrNext = obj.hijri_next || ""
        if (obj.tomorrow && obj.tomorrow.fajr)
            result.tomorrowFajr = root.stripTZ(obj.tomorrow.fajr)
        else if (obj.tomorrow && Array.isArray(obj.tomorrow.times) && obj.tomorrow.times.length > 0)
            result.tomorrowFajr = root.stripTZ(obj.tomorrow.times[0])
        result.qibla = typeof obj.qibla === "number" ? obj.qibla : -1
        result.stale = result.rawDate !== "" && result.rawDate !== root.todayString()
        return result
    }

    function parseReciters(obj) {
        if (!obj || !Array.isArray(obj.reciters))
            return []
        return obj.reciters.filter(function(reciter) {
            return reciter && typeof reciter.server === "string"
                    && reciter.server.startsWith("https://")
        })
    }

    function filterReciters(reciters, query) {
        const needle = String(query || "").trim().toLowerCase()
        if (needle === "") return []
        const matches = []
        for (let i = 0; i < reciters.length; i++) {
            const reciter = reciters[i]
            const searchable = (String(reciter.name || "") + " "
                                + String(reciter.moshaf_name || "")).toLowerCase()
            if (searchable.includes(needle))
                matches.push({ index: i, reciter: reciter })
        }
        return matches
    }

    function surahAudioUrl(reciter, surahNum) {
        if (!reciter || typeof reciter.server !== "string"
                || !reciter.server.startsWith("https://"))
            return ""
        return reciter.server + root.pad3(surahNum) + ".mp3"
    }

    // ── Prayer period logic ─────────────────────────────────────────────────
    function determinePeriod(now, times, tomorrowFajr) {
        const fajr = times.fajr
        const dhuhr = times.dhuhr
        const asr = times.asr
        const maghrib = times.maghrib
        const isha = times.isha
        if (now < fajr)
            return { currName: "Isha", prevTime: isha, nextName: "Fajr", nextTime: fajr }
        if (now < dhuhr)
            return { currName: "Fajr", prevTime: fajr, nextName: "Dhuhr", nextTime: dhuhr }
        if (now < asr)
            return { currName: "Dhuhr", prevTime: dhuhr, nextName: "Asr", nextTime: asr }
        if (now < maghrib)
            return { currName: "Asr", prevTime: asr, nextName: "Maghrib", nextTime: maghrib }
        if (now < isha)
            return { currName: "Maghrib", prevTime: maghrib, nextName: "Isha", nextTime: isha }
        return { currName: "Isha", prevTime: isha, nextName: "Fajr",
                 nextTime: tomorrowFajr || fajr }
    }

    // Hijri date to show, optionally advancing after Maghrib.
    function effectiveHijri(cache, now, hijriAfterMaghrib) {
        if (!cache) return ""
        if (hijriAfterMaghrib && cache.times.maghrib !== ""
                && now >= cache.times.maghrib && cache.dateHijrNext !== "")
            return cache.dateHijrNext
        return cache.dateHijr
    }

    // Dhuhr is labelled Jumu'ah on Fridays.
    function isFriday(date) {
        return (date || new Date()).getDay() === 5
    }

    function scheduleItems(times, showImsak, showSunrise, date) {
        const friday = root.isFriday(date)
        const items = []
        if (showImsak)
            items.push({ label: "Imsak", displayLabel: "Imsak", time: times.imsak, icon: "moon_stars" })
        items.push({ label: "Fajr", displayLabel: "Fajr", time: times.fajr, icon: "bedtime" })
        if (showSunrise)
            items.push({ label: "Sunrise", displayLabel: "Sunrise", time: times.sunrise, icon: "wb_twilight" })
        items.push({ label: "Dhuhr", displayLabel: friday ? "Jumu'ah" : "Dhuhr", time: times.dhuhr, icon: "wb_sunny" })
        items.push({ label: "Asr", displayLabel: "Asr", time: times.asr, icon: "light_mode" })
        items.push({ label: "Maghrib", displayLabel: "Maghrib", time: times.maghrib, icon: "wb_twilight" })
        items.push({ label: "Isha", displayLabel: "Isha", time: times.isha, icon: "bedtime" })
        return items
    }

    function timelineItems(times, date) {
        const friday = root.isFriday(date)
        return [
            { label: "Fajr", displayLabel: "Fajr", time: times.fajr, icon: "bedtime" },
            { label: "Dhuhr", displayLabel: friday ? "Jumu'ah" : "Dhuhr", time: times.dhuhr, icon: "wb_sunny" },
            { label: "Asr", displayLabel: "Asr", time: times.asr, icon: "light_mode" },
            { label: "Maghrib", displayLabel: "Maghrib", time: times.maghrib, icon: "wb_twilight" },
            { label: "Isha", displayLabel: "Isha", time: times.isha, icon: "bedtime" }
        ]
    }

    // ── Qibla fallback (get_times.py normally provides this) ────────────────
    function qiblaBearing(lat, lon) {
        if (!Number.isFinite(lat) || !Number.isFinite(lon)) return -1
        const kaabaLat = 21.4225
        const kaabaLon = 39.8262
        const toRad = Math.PI / 180
        const lat1 = lat * toRad
        const lat2 = kaabaLat * toRad
        const dLon = (kaabaLon - lon) * toRad
        const y = Math.sin(dLon) * Math.cos(lat2)
        const x = Math.cos(lat1) * Math.sin(lat2)
                - Math.sin(lat1) * Math.cos(lat2) * Math.cos(dLon)
        let bearing = Math.atan2(y, x) / toRad
        bearing = (bearing + 360) % 360
        return Math.round(bearing * 10) / 10
    }

    function compassLabel(bearing) {
        if (!Number.isFinite(bearing) || bearing < 0) return ""
        const labels = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
        return labels[Math.round(bearing / 45) % 8]
    }
}
