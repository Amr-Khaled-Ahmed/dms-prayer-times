// PrayerWidget.qml — Prayer Times Enhanced Dankbar widget and popout.
// Runs get_times.py, reads the shared cache, sends DMS notifications, plays
// Athan audio, and streams Quran recitations from mp3quran.net.
// Auto-location resolves coordinates with an HTTP request to ip-api.com.

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.Common
import qs.Services
import qs.Widgets
import qs.DCommon.Widgets
import qs.Modules.Plugins
import "."

PluginComponent {
    id: root
    pluginId: "prayerTimesEnhanced"

    // Prayer times data
    property string fajr: ""
    property string dhuhr: ""
    property string asr: ""
    property string maghrib: ""
    property string isha: ""
    property string imsak: ""
    property string sunrise: ""
    property string dateHijr: ""
    property string dateGreg: ""

    // Current prayer period
    property string currName: ""
    property string nextName: ""
    property string nextTime: ""
    property string prevTime: ""
    property int nextTimeSec: 0
    property int nextTotalSeconds: 0
    property real periodProgress: 0
    readonly property bool hasData: fajr !== "" && dhuhr !== "" && asr !== "" && maghrib !== "" && isha !== ""

    // Settings
    property bool iconOnly: pluginData.iconOnly ?? false
    property bool showSeconds: pluginData.showSeconds ?? false
    property bool use12H: pluginData.use12H ?? false
    property bool showImsak: pluginData.showImsak ?? true
    property bool showSunrise: pluginData.showSunrise ?? true
    readonly property real notifyMinutes: {
        const raw = pluginData.notifyMinutes
        if (raw === undefined || raw === null || String(raw).trim() === "") return 15
        const value = Number(raw)
        return Number.isFinite(value) ? value : 15
    }
    property int notifyThresholdSec: notifyMinutes * 60
    property bool remindersEnabled: pluginData.remindersEnabled ?? true
    property bool playAthanSound: pluginData.playAthanSound ?? false
    property string athanSoundPath: pluginData.athanSoundPath ?? ""
    property string fajrAthanSoundPath: pluginData.fajrAthanSoundPath ?? ""
    readonly property int athanVolume: {
        const value = Number(pluginData.athanVolume)
        return Number.isFinite(value) ? Math.max(0, Math.min(100, Math.round(value))) : 100
    }
    property bool resumeQuranAfterAthan: pluginData.resumeQuranAfterAthan ?? false
    property bool criticalAtPrayer: pluginData.criticalAtPrayer ?? true
    property bool quranEnabled: pluginData.quranEnabled ?? true
    property bool autoLocation: pluginData.autoLocation === true
    property string latitude: pluginData.latitude ?? ""
    property string longitude: pluginData.longitude ?? ""
    property string timeZoneOffset: pluginData.timeZoneOffset ?? ""
    property string timeZoneName: pluginData.timeZoneName ?? ""
    property string calcMethod: pluginData.calcMethod ?? "egypt"
    property string asrMethod: pluginData.asrMethod ?? "standard"
    readonly property int hijriOffset: {
        const value = Number(pluginData.hijriOffset)
        return Number.isFinite(value) ? Math.round(value) : 0
    }
    property bool hijriAfterMaghrib: pluginData.hijriAfterMaghrib ?? false
    readonly property int imsakOffset: {
        const value = Number(pluginData.imsakOffset)
        return Number.isFinite(value) ? Math.max(0, Math.min(60, Math.round(value))) : 10
    }
    readonly property var prayerOffsets: ({
        fajr: Number(pluginData.fajrOffset) || 0,
        sunrise: Number(pluginData.sunriseOffset) || 0,
        dhuhr: Number(pluginData.dhuhrOffset) || 0,
        asr: Number(pluginData.asrOffset) || 0,
        maghrib: Number(pluginData.maghribOffset) || 0,
        isha: Number(pluginData.ishaOffset) || 0
    })
    readonly property var notifyPrayers: ({
        Fajr: pluginData.notifyFajr ?? true,
        Dhuhr: pluginData.notifyDhuhr ?? true,
        Asr: pluginData.notifyAsr ?? true,
        Maghrib: pluginData.notifyMaghrib ?? true,
        Isha: pluginData.notifyIsha ?? true
    })
    readonly property var athanPrayers: ({
        Fajr: pluginData.athanFajr ?? true,
        Dhuhr: pluginData.athanDhuhr ?? true,
        Asr: pluginData.athanAsr ?? true,
        Maghrib: pluginData.athanMaghrib ?? true,
        Isha: pluginData.athanIsha ?? true
    })
    property bool jumuahExtraReminder: pluginData.jumuahExtraReminder ?? false
    readonly property int jumuahReminderMinutes: {
        const value = Number(pluginData.jumuahReminderMinutes)
        return Number.isFinite(value) ? Math.max(0, Math.min(120, Math.round(value))) : 30
    }
    readonly property int quranLastReciter: {
        const value = Number(pluginData.quranLastReciter)
        return Number.isFinite(value) ? Math.max(0, Math.round(value)) : 0
    }
    readonly property var recentReciters: Array.isArray(pluginData.recentReciters)
                                       ? pluginData.recentReciters : []

    // Resolved at runtime from wherever this plugin is actually installed —
    // never hardcode a path, so the plugin works on any machine/user.
    readonly property string pluginDir: {
        let fullUrl = Qt.resolvedUrl(".").toString()
        return fullUrl.replace("file://", "")
    }
    readonly property string cacheDir: Paths.strip(Paths.cache) + "/prayerTimesEnhanced"
    readonly property string cachePath: cacheDir + "/cache.json"
    readonly property string reciterCachePath: cacheDir + "/reciters.json"
    readonly property string mpvSocket: cacheDir + "/mpv.sock"

    // Only one widget instance may send reminders/Athan; otherwise every bar
    // and monitor would fire the same notification and play the same audio.
    property string notifyOwnerToken: ""
    property bool isNotifyOwner: false

    // Only one surface refreshes the shared cache on a schedule; the others
    // watch cache.json and ask this owner to refresh on demand.
    property bool isRefreshOwner: false

    function claimNotifyOwner() {
        if (!pluginService || !root.pluginId || root.notifyOwnerToken === "") return
        root.isNotifyOwner = PrayerCore.claimOwner(
            root.pluginId, "notifyOwner", root.notifyOwnerToken)
    }

    function claimRefreshOwner() {
        if (!pluginService || !root.pluginId || root.notifyOwnerToken === "") return
        root.isRefreshOwner = PrayerCore.claimOwner(
            root.pluginId, "refreshOwner", root.notifyOwnerToken)
        if (root.isRefreshOwner)
            Qt.callLater(root._doFetch)
    }

    Connections {
        target: PluginService
        function onGlobalVarChanged(pid, name) {
            if (pid !== root.pluginId) return
            if (name === "notifyOwner")
                Qt.callLater(root.claimNotifyOwner)
            else if (name === "refreshOwner")
                Qt.callLater(root.claimRefreshOwner)
            else if (name === "refreshRequest" && root.isRefreshOwner)
                root._doFetch()
            else if (name === "audioOwner" || name === "audioKind")
                root._onAudioChanged()
        }
    }

    Component.onCompleted: {
        Paths.mkdir(root.cacheDir)
        root.notifyOwnerToken = root.widgetInstanceId || ("widget-" + Math.random().toString(36).slice(2))
        root._lastDate = PrayerCore.todayString(clock.date)
        Qt.callLater(root.claimNotifyOwner)
        Qt.callLater(root.claimRefreshOwner)
    }
    Component.onDestruction: {
        athanPlayerProc.running = false
        quranPlayerProc.running = false
        PrayerCore.releaseOwner(root.pluginId, "notifyOwner", root.notifyOwnerToken)
        PrayerCore.releaseOwner(root.pluginId, "refreshOwner", root.notifyOwnerToken)
        PrayerCore.releaseAudio(root.pluginId, root.notifyOwnerToken)
    }

    // Internal state
    property bool fetching: false
    property bool _wasUrgent: false
    property bool _wasAtTime: false
    property bool _jumuahNotified: false
    property string _lastDate: ""
    property int _retryMinutes: 5
    property bool cacheStale: false
    property string cacheDate: ""
    property string tomorrowFajr: ""
    property string hijriNext: ""
    property int qibla: -1
    property bool athanPlaying: false
    property bool _quranWasPlayingBeforeAthan: false
    property int _quranResumeSurah: -1
    property bool _stoppingQuran: false

    // Quran panel state
    property bool showQuranPanel: false
    property var reciters: []
    property int selectedReciterIndex: 0
    property string reciterSearch: ""
    property string reciterStatus: ""
    property int playingSurah: -1
    property bool quranPlaying: false
    property bool quranPaused: false
    property bool fetchingReciters: false
    readonly property var surahNames: PrayerCore.surahNames

    // UI state
    readonly property bool isUrgent: nextTotalSeconds > 0 && nextTotalSeconds <= notifyThresholdSec
    readonly property color accentColor: Theme.primary
    readonly property color accentBg: Qt.rgba(accentColor.r, accentColor.g, accentColor.b, 0.18)
    popoutWidth: 380
    pillRightClickAction: function() { root.fetchPrayerTimes() }
    readonly property int standardRowHeight: Theme.iconButtonSize
    readonly property int quranRowHeight: 48
    readonly property int reciterListHeight: 168
    readonly property int surahListHeight: 336
    readonly property int surahNumberWidth: 32

    // Notification process
    Process {
        id: prayerNotifyProc
        running: false
    }

    // Athan (call to prayer) sound player
    Process {
        id: athanPlayerProc
        running: false
        onExited: function() {
            root.athanPlaying = false
            PrayerCore.releaseAudio(root.pluginId, root.notifyOwnerToken)
            if (root._quranWasPlayingBeforeAthan && root.resumeQuranAfterAthan
                    && root._quranResumeSurah > 0) {
                const surah = root._quranResumeSurah
                root._quranWasPlayingBeforeAthan = false
                root._quranResumeSurah = -1
                root.playSurah(root.selectedReciterIndex, surah)
            }
        }
    }

    // Quran recitation player
    Process {
        id: quranPlayerProc
        running: false
        onExited: function() {
            if (root._stoppingQuran) {
                root._stoppingQuran = false
                root.quranPlaying = false
                root.playingSurah = -1
                root.quranPaused = false
                return
            }
            const finished = root.playingSurah
            root.quranPlaying = false
            root.quranPaused = false
            PrayerCore.releaseAudio(root.pluginId, root.notifyOwnerToken)
            // Auto-advance to the next surah when playback finishes naturally.
            if (finished > 0 && finished < 114)
                root.playSurah(root.selectedReciterIndex, finished + 1)
            else
                root.playingSurah = -1
        }
    }

    // Python script runner
    Process {
        id: pyRunner
        onExited: function(code) {
            root.fetching = false
            if (code === 0) {
                root._clearRetry()
                cacheView.reload()
            } else if (root.cacheStale || !root.hasData) {
                root._scheduleRetry()
            }
        }
    }

    // Cache reader
    FileView {
        id: cacheView
        path: root.cachePath
        watchChanges: true
        blockLoading: false
        printErrors: false

        onLoaded: {
            try {
                root.applyCache(PrayerCore.parseCache(JSON.parse(cacheView.text())))
            } catch(e) {
                console.warn("Prayer Times: couldn't parse cached schedule:", e)
            }
        }
        onLoadFailed: {
            if (root.isRefreshOwner) root._scheduleRetry()
        }
    }

    // Reciter list fetcher (hits mp3quran.net once, caches to reciters.json)
    Process {
        id: reciterFetcher
        command: ["python3", root.pluginDir + "fetch_reciters.py", root.reciterCachePath]
        onExited: function(code) {
            root.fetchingReciters = false
            root.reciterStatus = code === 0 ? "" : "Couldn't refresh the reciter list."
            reciterCacheView.reload()
        }
    }

    // Reciter cache reader
    FileView {
        id: reciterCacheView
        path: root.reciterCachePath
        watchChanges: true
        blockLoading: false
        printErrors: false

        onLoaded: {
            try {
                const safeReciters = PrayerCore.parseReciters(JSON.parse(reciterCacheView.text()))
                if (safeReciters.length > 0) {
                    root.reciters = safeReciters
                    if (root.selectedReciterIndex >= root.reciters.length)
                        root.selectedReciterIndex = 0
                }
            } catch(e) {
                console.warn("Prayer Times: couldn't parse cached reciters:", e)
            }
        }
    }

    // Initialize when plugin service is ready
    Connections {
        target: root
        function onPluginServiceChanged() {
            if (!root.pluginService) return
            root.loadPluginData()
            root.selectedReciterIndex = Math.min(root.quranLastReciter,
                Math.max(0, root.reciters.length - 1))
            Qt.callLater(root.claimNotifyOwner)
            Qt.callLater(root.claimRefreshOwner)
            cacheView.reload()
            reciterCacheView.reload()
        }
    }

    onAutoLocationChanged: root.fetchPrayerTimes()
    onLatitudeChanged: if (!autoLocation) root.fetchPrayerTimes()
    onLongitudeChanged: if (!autoLocation) root.fetchPrayerTimes()
    onTimeZoneOffsetChanged: if (!autoLocation) root.fetchPrayerTimes()
    onTimeZoneNameChanged: if (!autoLocation) root.fetchPrayerTimes()
    onCalcMethodChanged: root.fetchPrayerTimes()
    onAsrMethodChanged: root.fetchPrayerTimes()
    onHijriOffsetChanged: root.fetchPrayerTimes()
    onImsakOffsetChanged: root.fetchPrayerTimes()
    onPrayerOffsetsChanged: root.fetchPrayerTimes()

    onShowQuranPanelChanged: {
        if (showQuranPanel && root.reciters.length === 0 && !root.fetchingReciters) {
            root.fetchReciters()
        }
    }

    // Timers
    Timer {
        id: refreshTimer
        interval: 3600000  // refresh every hour
        running: root.isRefreshOwner
        repeat: true
        onTriggered: root._doFetch()
    }

    // Retry sooner while the cache is stale, with gentle backoff.
    Timer {
        id: staleRetryTimer
        repeat: true
        running: false
        onTriggered: {
            if (root.isRefreshOwner) root._doFetch()
        }
    }

    SystemClock {
        id: clock
        precision: root.showSeconds ? SystemClock.Seconds : SystemClock.Minutes
        onDateChanged: {
            if (root.nextTimeSec > 0) updateCountdown()
            const today = PrayerCore.todayString(clock.date)
            if (today !== root._lastDate) {
                root._lastDate = today
                root._jumuahNotified = false
                if (root.isRefreshOwner) root._doFetch()
            }
        }
    }

    // File path for icon
    readonly property string iconPath: {
        let fullUrl = Qt.resolvedUrl("icon.svg").toString()
        return fullUrl.replace("file://", "")
    }

    // Public refresh entry point. Only the elected owner actually runs the
    // script; everyone else asks the owner through a shared counter.
    function fetchPrayerTimes() {
        if (root.isRefreshOwner) {
            root._doFetch()
            return
        }
        root.claimRefreshOwner()
        if (!root.isRefreshOwner)
            PrayerCore.requestRefresh(root.pluginId)
    }

    function _doFetch() {
        if (root.fetching) return

        var args = ["python3", root.pluginDir + "get_times.py", root.cachePath]

        if (root.autoLocation) {
            args.push("auto")
        } else if (PrayerCore.hasUsableManualLocation(
                       root.latitude, root.longitude,
                       root.timeZoneName, root.timeZoneOffset)) {
            args.push("manual")
            args.push(root.latitude)
            args.push(root.longitude)
            const manualOffset = Number(root.timeZoneOffset)
            args.push(root.timeZoneOffset === "" || !Number.isFinite(manualOffset)
                      ? "0" : String(manualOffset))
        } else {
            // No valid manual location is saved. Fall back to automatic
            // detection so the widget still works out of the box; the cache
            // stays offline-friendly once a location has been resolved.
            if (SettingsData.pluginSettings[root.pluginId] !== undefined)
                console.info("Prayer Times: no valid manual location — using automatic location.")
            args.push("auto")
        }

        args.push("--method", root.calcMethod)
        args.push("--asr", root.asrMethod)
        args.push("--hijri-offset", String(root.hijriOffset))
        args.push("--imsak-offset", String(root.imsakOffset))
        if (root.timeZoneName !== "")
            args.push("--timezone", root.timeZoneName)
        for (const key in root.prayerOffsets)
            args.push("--" + key + "-offset", String(root.prayerOffsets[key]))

        root.fetching = true
        pyRunner.command = args
        pyRunner.running = false
        pyRunner.running = true
    }

    function _scheduleRetry() {
        if (!root.isRefreshOwner) return
        staleRetryTimer.interval = root._retryMinutes * 60000
        staleRetryTimer.restart()
        root._retryMinutes = Math.min(30, root._retryMinutes * 2)
    }

    function _clearRetry() {
        staleRetryTimer.stop()
        root._retryMinutes = 5
    }

    // Resolves a user-entered athan path: leaves http(s) URLs and absolute
    // paths alone, but resolves anything relative (e.g. "assets/athan.mp3")
    // against this plugin's own directory.
    function resolveAthanPath(p) {
        if (p === "") return p
        if (p.startsWith("http://") || p.startsWith("https://") || p.startsWith("/")) return p
        return root.pluginDir + p
    }

    function playAthan() {
        if (!root.isNotifyOwner || !root.playAthanSound) return
        if (root.athanPrayers[root.nextName] === false) return
        let path = root.athanSoundPath
        if (root.nextName === "Fajr" && root.fajrAthanSoundPath !== "")
            path = root.fajrAthanSoundPath
        if (path === "") return

        if (root.quranPlaying) {
            root._quranWasPlayingBeforeAthan = true
            root._quranResumeSurah = root.playingSurah
            root.stopQuran()
        }

        PrayerCore.claimAudio(root.pluginId, root.notifyOwnerToken, "athan", -1)
        athanPlayerProc.command = PrayerCore.playerCommandFor(
            root.resolveAthanPath(path), { volume: root.athanVolume })
        athanPlayerProc.running = false
        athanPlayerProc.running = true
        root.athanPlaying = true
    }

    function stopAthan() {
        athanPlayerProc.running = false
        root.athanPlaying = false
        PrayerCore.releaseAudio(root.pluginId, root.notifyOwnerToken)
    }

    function _onAudioChanged() {
        const owner = PluginService.getGlobalVar(root.pluginId, "audioOwner", "")
        if (owner === "" || owner === root.notifyOwnerToken)
            return
        // Another surface started playing: stop whatever this surface owns.
        if (root.quranPlaying) {
            root._quranWasPlayingBeforeAthan = false
            root.stopQuran()
        }
        if (athanPlayerProc.running) {
            athanPlayerProc.running = false
            root.athanPlaying = false
        }
    }

    // Quran functions
    function fetchReciters() {
        if (root.fetchingReciters) return
        root.fetchingReciters = true
        root.reciterStatus = ""
        reciterFetcher.running = true
    }

    function filteredReciters() {
        return PrayerCore.filterReciters(root.reciters, root.reciterSearch)
    }

    function _saveSetting(key, value) {
        if (root.pluginService)
            root.pluginService.savePluginData(root.pluginId, key, value)
    }

    function _rememberReciter(index) {
        const recent = root.recentReciters.filter(function(value) { return value !== index })
        recent.unshift(index)
        root._saveSetting("recentReciters", recent.slice(0, 5))
    }

    function selectReciter(index) {
        if (index < 0 || index >= root.reciters.length) return
        root.selectedReciterIndex = index
        root._saveSetting("quranLastReciter", index)
        root._rememberReciter(index)
    }

    function playSurah(reciterIdx, surahNum) {
        if (root.reciters.length === 0) return
        if (surahNum < 1 || surahNum > 114) return
        const reciter = root.reciters[reciterIdx]
        const url = PrayerCore.surahAudioUrl(reciter, surahNum)
        if (url === "") return

        PrayerCore.claimAudio(root.pluginId, root.notifyOwnerToken, "quran", surahNum)
        root._stoppingQuran = false
        quranPlayerProc.command = PrayerCore.playerCommandFor(url, {
            volume: root.athanVolume,
            ipcSocket: root.mpvSocket
        })
        quranPlayerProc.running = false
        quranPlayerProc.running = true
        root.playingSurah = surahNum
        root.quranPlaying = true
        root.quranPaused = false
        root.selectedReciterIndex = reciterIdx
        root._saveSetting("quranLastReciter", reciterIdx)
        root._saveSetting("quranLastSurah", surahNum)
        root._rememberReciter(reciterIdx)
    }

    function stopQuran() {
        root._stoppingQuran = true
        quranPlayerProc.running = false
        root.quranPlaying = false
        root.quranPaused = false
        root.playingSurah = -1
        PrayerCore.releaseAudio(root.pluginId, root.notifyOwnerToken)
    }

    function toggleQuranPause() {
        if (!root.quranPlaying) return
        if (PrayerCore.canPause()) {
            PrayerCore.mpvCommand(root.mpvSocket, ["cycle", "pause"])
            root.quranPaused = !root.quranPaused
        } else {
            // ffplay/cvlc can't pause without extra tooling; stop instead.
            root.stopQuran()
        }
    }

    function playNextSurah() {
        if (root.playingSurah > 0 && root.playingSurah < 114)
            root.playSurah(root.selectedReciterIndex, root.playingSurah + 1)
    }

    function playPreviousSurah() {
        if (root.playingSurah > 1)
            root.playSurah(root.selectedReciterIndex, root.playingSurah - 1)
    }

    // Notification functions
    function sendPrayerNotification() {
        if (!root.isNotifyOwner || !root.remindersEnabled) return
        if (root.notifyPrayers[root.nextName] === false) return
        var mins = Math.ceil(root.nextTotalSeconds / 60)
        prayerNotifyProc.command = [
            "dms", "notify", "-a", "Prayer Times Enhanced", "-u", "normal", "-i", iconPath,
            root.nextName + " in " + mins + " min (at " + root.formatTime(root.nextTime) + ")"
        ]
        prayerNotifyProc.running = true
    }

    function sendPrayerTimeNotification() {
        if (!root.isNotifyOwner) return
        if (root.remindersEnabled && root.notifyPrayers[root.nextName] !== false) {
            prayerNotifyProc.command = [
                "dms", "notify", "-a", "Prayer Times Enhanced", "-u",
                root.criticalAtPrayer ? "critical" : "normal", "-i", iconPath,
                "Time for " + root.nextName
            ]
            prayerNotifyProc.running = true
        }
        root.playAthan()
    }

    function sendJumuahReminder() {
        if (!root.isNotifyOwner || !root.remindersEnabled) return
        prayerNotifyProc.command = [
            "dms", "notify", "-a", "Prayer Times Enhanced", "-u", "normal", "-i", iconPath,
            "Jumu'ah in " + root.jumuahReminderMinutes + " min (at "
                + root.formatTime(root.dhuhr) + ")"
        ]
        prayerNotifyProc.running = true
    }

    // Countdown update + notifications
    function updateCountdown() {
        var now    = clock.date
        var nowSec = now.getHours() * 3600 + now.getMinutes() * 60 + now.getSeconds()
        var rawDiff = root.nextTimeSec - nowSec

        // A prayer just passed: notify once, then advance the period immediately
        // instead of showing a stale ~24h countdown until the next cache refresh.
        if (root.nextTimeSec > 0 && rawDiff <= 0) {
            if (rawDiff > -60 && !root._wasAtTime) {
                root._wasAtTime = true
                sendPrayerTimeNotification()
            }
            if (refreshPrayerPeriod(Qt.formatTime(now, "HH:mm")))
                rawDiff = root.nextTimeSec - nowSec
        }

        var diff = rawDiff
        if (diff < 0) diff += 86400
        root.nextTotalSeconds = Math.max(0, diff)
        root.updateProgress()

        if (root.remindersEnabled) {
            var urgent = diff > 0 && diff <= root.notifyThresholdSec
            if (urgent && !root._wasUrgent) sendPrayerNotification()
            root._wasUrgent = urgent
        } else {
            root._wasUrgent = false
        }

        // Optional extra reminder before Jumu'ah on Fridays.
        if (root.jumuahExtraReminder && PrayerCore.isFriday(now)
                && root.nextName === "Dhuhr" && root.jumuahReminderMinutes > 0) {
            const window = root.jumuahReminderMinutes * 60
            if (diff > 0 && diff <= window && !root._jumuahNotified) {
                root._jumuahNotified = true
                root.sendJumuahReminder()
            }
        } else if (root.nextName !== "Dhuhr") {
            root._jumuahNotified = false
        }
    }

    // Utility functions (delegated to the shared singleton)
    function stripTimezone(value) { return PrayerCore.stripTZ(value) }
    function timeToMinutes(hhmm) { return PrayerCore.timeToMin(hhmm) }
    function formatTime(time24h) { return PrayerCore.formatTime(time24h, root.use12H) }
    function formatGregorian(value) { return PrayerCore.formatGregorian(value) }
    function formatCountdown(totalSeconds) {
        return PrayerCore.formatCountdown(totalSeconds, root.showSeconds)
    }

    function refreshPrayerPeriod(nowStr) {
        if (root.fajr === "" || root.dhuhr === "" || root.asr === ""
                || root.maghrib === "" || root.isha === "")
            return false

        const period = PrayerCore.determinePeriod(nowStr, {
            fajr: root.fajr,
            dhuhr: root.dhuhr,
            asr: root.asr,
            maghrib: root.maghrib,
            isha: root.isha
        }, root.tomorrowFajr)
        if (root.nextName !== period.nextName) {
            root._wasUrgent = false
            root._wasAtTime = false
        }
        root.currName = period.currName
        root.prevTime = period.prevTime
        root.nextName = period.nextName
        root.nextTime = period.nextTime
        root.nextTimeSec = PrayerCore.timeToMin(period.nextTime) * 60
        return true
    }

    function updateProgress() {
        if (!root.hasData || root.prevTime === "" || root.nextTimeSec <= 0) {
            root.periodProgress = 0
            return
        }
        var now = clock.date
        var nowSec = now.getHours() * 3600 + now.getMinutes() * 60 + now.getSeconds()
        var prevSec = PrayerCore.timeToMin(root.prevTime) * 60
        var total = root.nextTimeSec - prevSec
        if (total <= 0) total += 86400
        var elapsed = nowSec - prevSec
        if (elapsed < 0) elapsed += 86400
        if (elapsed > total) elapsed = total
        root.periodProgress = Math.max(0, Math.min(1, elapsed / total))
    }

    function applyCache(parsed) {
        if (!parsed || !parsed.ok) return
        root.fajr = parsed.times.fajr
        root.dhuhr = parsed.times.dhuhr
        root.asr = parsed.times.asr
        root.maghrib = parsed.times.maghrib
        root.isha = parsed.times.isha
        root.imsak = parsed.times.imsak
        root.sunrise = parsed.times.sunrise
        root.dateGreg = parsed.dateGreg
        root.dateHijr = parsed.dateHijr
        root.hijriNext = parsed.dateHijrNext
        root.tomorrowFajr = parsed.tomorrowFajr
        root.qibla = parsed.qibla
        if (root.qibla < 0) {
            const lat = Number(pluginData.latitude)
            const lon = Number(pluginData.longitude)
            if (Number.isFinite(lat) && Number.isFinite(lon))
                root.qibla = PrayerCore.qiblaBearing(lat, lon)
        }
        root.cacheStale = parsed.stale
        root.cacheDate = parsed.rawDate

        const nowStr = Qt.formatTime(clock.date, "HH:mm")
        refreshPrayerPeriod(nowStr)
        updateCountdown()

        if (parsed.stale && root.isRefreshOwner)
            root._scheduleRetry()
        else if (!parsed.stale)
            root._clearRetry()
    }

    // Hijri date to display, optionally advanced after Maghrib.
    readonly property string displayHijri: {
        if (root.hijriAfterMaghrib && root.maghrib !== ""
                && Qt.formatTime(clock.date, "HH:mm") >= root.maghrib
                && root.hijriNext !== "")
            return root.hijriNext
        return root.dateHijr
    }

    function getPrayerIcon(name) {
        return PrayerCore.getPrayerIcon(name)
    }

    function scheduleItems() {
        return PrayerCore.scheduleItems({
            fajr: root.fajr,
            sunrise: root.sunrise,
            dhuhr: root.dhuhr,
            asr: root.asr,
            maghrib: root.maghrib,
            isha: root.isha,
            imsak: root.imsak
        }, root.showImsak, root.showSunrise, clock.date)
    }

    component PrayerBadge: Item {
        id: badge
        property string iconName: "mosque"
        property bool urgent: false
        property real progress: -1
        property color badgeColor: Theme.primary
        property color badgeFill: Theme.withAlpha(Theme.primary, 0.18)

        width: Theme.iconSizeSmall + Theme.spacingS
        height: width

        Rectangle {
            anchors.fill: parent
            radius: width / 2
            color: badge.urgent ? Theme.withAlpha(Theme.error, 0.16) : badge.badgeFill
        }

        DRingGauge {
            anchors.fill: parent
            value: badge.progress
            strokeWidth: 2
            startAngle: -90
            ringColor: badge.urgent ? Theme.error : badge.badgeColor
            trackColor: "transparent"

            DIcon {
                anchors.centerIn: parent
                name: badge.iconName
                size: Theme.iconSizeSmall - 2
                color: badge.urgent ? Theme.error : badge.badgeColor
            }
        }
    }

    horizontalBarPill: Component {
        Row {
            spacing: root.iconOnly ? 0 : Theme.spacingS
            rightPadding: root.iconOnly ? 0 : Theme.spacingS
            Accessible.name: root.nextName !== ""
                             ? root.nextName + " in " + root.formatCountdown(root.nextTotalSeconds)
                             : "Prayer times"

            PrayerBadge {
                anchors.verticalCenter: parent.verticalCenter
                iconName: root.getPrayerIcon(root.currName)
                urgent: root.isUrgent
                progress: root.hasData ? root.periodProgress : -1
            }

            StyledText {
                visible: !root.iconOnly
                text: root.nextTime !== "" ? root.nextName
                                           : (root.fetching ? "Loading…" : "Set location")
                font.pixelSize: Theme.fontSizeSmall
                font.weight: Theme.fontWeightMedium
                color: root.isUrgent ? Theme.error : Theme.surfaceText
                anchors.verticalCenter: parent.verticalCenter
            }

            NumericText {
                visible: !root.iconOnly && root.nextTime !== ""
                text: root.formatCountdown(root.nextTotalSeconds)
                font.pixelSize: Theme.fontSizeSmall
                font.weight: root.isUrgent ? Theme.fontWeightBold : Font.Normal
                color: root.isUrgent ? Theme.error : Theme.secondary
                anchors.verticalCenter: parent.verticalCenter
            }
        }
    }

    verticalBarPill: Component {
        Column {
            spacing: Theme.spacingXXS

            PrayerBadge {
                anchors.horizontalCenter: parent.horizontalCenter
                iconName: root.getPrayerIcon(root.currName)
                urgent: root.isUrgent
                progress: root.hasData ? root.periodProgress : -1
            }

            NumericText {
                visible: root.nextTime !== ""
                text: root.formatCountdown(root.nextTotalSeconds)
                font.pixelSize: Theme.fontSizeXSmall
                color: root.isUrgent ? Theme.error : Theme.surfaceText
                anchors.horizontalCenter: parent.horizontalCenter
            }
        }
    }

    popoutContent: Component {
        PopoutComponent {
            id: popoutRoot
            width: root.popoutWidth
            headerText: "Prayer Times"
            detailsText: root.cacheStale
                         ? "Outdated · " + (root.dateGreg || root.cacheDate)
                         : (root.dateGreg !== "" && root.displayHijri !== ""
                            ? root.dateGreg + " · " + root.displayHijri
                            : (root.dateGreg || root.displayHijri))
            headerActions: Component {
                RowLayout {
                    spacing: Theme.spacingXS

                    DButton {
                        visible: root.athanPlaying
                        text: "Stop Athan"
                        iconName: "stop_circle"
                        variant: "tonal"
                        buttonHeight: Theme.buttonHeightXS
                        onClicked: root.stopAthan()
                    }

                    DRefreshButton {
                        busy: root.fetching
                        tooltipText: "Refresh prayer times"
                        onClicked: root.fetchPrayerTimes()
                    }
                }
            }

            Item {
                width: 1
                height: Theme.spacingS
            }

            Rectangle {
                width: parent.width
                height: staleRow.implicitHeight + Theme.spacingS * 2
                radius: Theme.cornerRadiusM
                visible: root.cacheStale
                color: Theme.withAlpha(Theme.tertiary, 0.1)
                border.width: Theme.outlineWidth
                border.color: Theme.withAlpha(Theme.tertiary, 0.28)

                RowLayout {
                    id: staleRow
                    anchors.fill: parent
                    anchors.margins: Theme.spacingS
                    spacing: Theme.spacingS

                    DIcon {
                        Layout.preferredWidth: Theme.iconSizeSmall
                        Layout.preferredHeight: Theme.iconSizeSmall
                        name: "schedule"
                        size: Theme.iconSizeSmall
                        color: Theme.tertiary
                    }

                    StyledText {
                        Layout.fillWidth: true
                        text: "Showing saved times from " + (root.dateGreg || root.cacheDate)
                              + ". Recalculating when a connection is available."
                        font.pixelSize: Theme.fontSizeSmall
                        color: Theme.surfaceText
                        wrapMode: Text.WordWrap
                    }
                }
            }

            DButtonGroup {
                width: parent.width
                visible: root.quranEnabled
                model: [
                    { text: "Prayers", icon: "mosque" },
                    { text: "Quran", icon: "menu_book" }
                ]
                currentIndex: root.showQuranPanel ? 1 : 0
                size: "small"
                fillWidth: true
                checkEnabled: false
                maximumWidth: parent.width
                onSelectionChanged: function(index, selected) {
                    if (selected)
                        root.showQuranPanel = index === 1
                }
            }

            Column {
                width: parent.width
                spacing: Theme.spacingM
                visible: !root.showQuranPanel || !root.quranEnabled

                DCard {
                    id: heroCard
                    width: parent.width
                    height: heroContent.implicitHeight + heroCard.pad * 2
                    pad: Theme.spacingL
                    tone: "primary"

                    RowLayout {
                        id: heroContent
                        width: parent.width
                        spacing: Theme.spacingL

                        Column {
                            Layout.fillWidth: true
                            spacing: Theme.spacingXS

                            Row {
                                spacing: Theme.spacingS

                                DIcon {
                                    name: root.getPrayerIcon(root.nextName)
                                    size: Theme.iconSize
                                    color: root.isUrgent ? Theme.error : heroCard.accentColor
                                    anchors.verticalCenter: parent.verticalCenter
                                }

                                StyledText {
                                    text: root.nextName !== "" ? "Next prayer" : "Prayer schedule"
                                    font.pixelSize: Theme.fontSizeSmall
                                    font.weight: Theme.fontWeightMedium
                                    color: heroCard.mutedColor
                                    anchors.verticalCenter: parent.verticalCenter
                                }
                            }

                            StyledText {
                                width: parent.width
                                text: root.nextName !== "" ? root.nextName : (root.hasData ? "—" : "Set location")
                                font.pixelSize: Theme.fontSizeXXLarge
                                font.weight: Theme.fontWeightBold
                                color: heroCard.contentColor
                                elide: Text.ElideRight
                            }

                            StyledText {
                                width: parent.width
                                text: root.hasData
                                      ? "at " + root.formatTime(root.nextTime)
                                        + " · " + Math.round(root.periodProgress * 100) + "% of period"
                                      : "Add coordinates or enable auto-location in settings"
                                font.pixelSize: Theme.fontSizeSmall
                                color: heroCard.mutedColor
                                wrapMode: Text.WordWrap
                            }

                            StyledText {
                                width: parent.width
                                visible: root.currName !== ""
                                text: "Current · " + root.currName
                                font.pixelSize: Theme.fontSizeXSmall
                                color: heroCard.mutedColor
                            }
                        }

                        DRingGauge {
                            Layout.preferredWidth: 104
                            Layout.preferredHeight: 104
                            value: root.hasData ? root.periodProgress : 0
                            strokeWidth: Theme.spacingXS
                            startAngle: -90
                            ringColor: root.isUrgent ? Theme.error : heroCard.accentColor
                            trackColor: Theme.withAlpha(heroCard.contentColor, 0.16)

                            Column {
                                anchors.centerIn: parent
                                spacing: 0

                                NumericText {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    text: root.hasData ? root.formatCountdown(root.nextTotalSeconds) : "—"
                                    font.pixelSize: Theme.fontSizeLarge
                                    font.weight: Theme.fontWeightBold
                                    color: root.isUrgent ? Theme.error : heroCard.contentColor
                                }

                                StyledText {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    text: root.hasData ? "remaining" : ""
                                    font.pixelSize: Theme.fontSizeXSmall
                                    color: heroCard.mutedColor
                                }
                            }
                        }
                    }
                }

                DCard {
                    id: emptyCard
                    width: parent.width
                    height: emptyContent.implicitHeight + emptyCard.pad * 2
                    pad: Theme.spacingL
                    visible: !root.hasData

                    Column {
                        id: emptyContent
                        width: parent.width
                        spacing: Theme.spacingS

                        RowLayout {
                            width: parent.width
                            spacing: Theme.spacingS

                            DIcon {
                                Layout.preferredWidth: Theme.iconSize
                                Layout.preferredHeight: Theme.iconSize
                                name: "location_off"
                                size: Theme.iconSize
                                color: Theme.surfaceVariantText
                            }

                            StyledText {
                                Layout.fillWidth: true
                                text: "Prayer times aren't set up yet"
                                font.pixelSize: Theme.fontSizeMedium
                                font.weight: Theme.fontWeightBold
                                color: Theme.surfaceText
                                wrapMode: Text.WordWrap
                            }
                        }

                        StyledText {
                            width: parent.width
                            text: "Open Settings → Plugins → Prayer Times Enhanced and add your coordinates, or enable Auto Detect Location."
                            font.pixelSize: Theme.fontSizeSmall
                            color: Theme.surfaceVariantText
                            wrapMode: Text.WordWrap
                        }
                    }
                }

                DCard {
                    id: scheduleCard
                    width: parent.width
                    height: scheduleContent.implicitHeight + scheduleCard.pad * 2
                    pad: Theme.spacingM
                    visible: root.hasData

                    Column {
                        id: scheduleContent
                        width: parent.width
                        spacing: Theme.spacingS

                        RowLayout {
                            width: parent.width

                            StyledText {
                                Layout.fillWidth: true
                                text: "Today's schedule"
                                font.pixelSize: Theme.fontSizeSmall
                                font.weight: Theme.fontWeightBold
                                color: Theme.surfaceVariantText
                            }

                            StyledText {
                                text: root.currName !== "" ? root.currName + " now" : ""
                                font.pixelSize: Theme.fontSizeXSmall
                                color: Theme.surfaceVariantText
                            }
                        }

                        GridLayout {
                            width: parent.width
                            columns: 2
                            columnSpacing: Theme.spacingS
                            rowSpacing: Theme.spacingXS

                            Repeater {
                                model: root.scheduleItems()

                                delegate: Rectangle {
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: Theme.iconButtonSize
                                    radius: Theme.cornerRadiusS
                                    color: isNext ? Theme.withAlpha(Theme.primary, 0.14)
                                                  : isCurr ? Theme.chipSurface
                                                           : "transparent"
                                    border.width: isNext ? Theme.outlineWidth : 0
                                    border.color: isNext ? Theme.primary : "transparent"

                                    readonly property bool isNext: modelData.label === root.nextName
                                    readonly property bool isCurr: modelData.label === root.currName

                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.leftMargin: Theme.spacingS
                                        anchors.rightMargin: Theme.spacingS
                                        spacing: Theme.spacingXS

                                        DIcon {
                                            Layout.preferredWidth: Theme.iconSizeSmall
                                            Layout.preferredHeight: Theme.iconSizeSmall
                                            name: modelData.icon
                                            size: Theme.iconSizeSmall
                                            color: isNext ? Theme.primary
                                                          : isCurr ? Theme.surfaceText
                                                                   : Theme.surfaceVariantText
                                        }

                                        StyledText {
                                            Layout.fillWidth: true
                                            text: modelData.displayLabel || modelData.label
                                            font.pixelSize: Theme.fontSizeSmall
                                            font.weight: (isNext || isCurr) ? Theme.fontWeightBold : Font.Normal
                                            color: isNext ? Theme.primary
                                                          : isCurr ? Theme.surfaceText
                                                                   : Theme.surfaceVariantText
                                            elide: Text.ElideRight
                                        }

                                        StyledText {
                                            text: root.formatTime(modelData.time)
                                            font.pixelSize: Theme.fontSizeSmall
                                            font.weight: (isNext || isCurr) ? Theme.fontWeightBold : Font.Normal
                                            color: isNext ? Theme.primary
                                                          : isCurr ? Theme.surfaceText
                                                                   : Theme.surfaceVariantText
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }

            Column {
                width: parent.width
                spacing: Theme.spacingM
                visible: root.showQuranPanel && root.quranEnabled

                DCard {
                    id: playingCard
                    width: parent.width
                    height: playingContent.implicitHeight + playingCard.pad * 2
                    pad: Theme.spacingM
                    tone: "secondary"
                    visible: root.quranPlaying

                    RowLayout {
                        id: playingContent
                        width: parent.width
                        spacing: Theme.spacingM

                        DIcon {
                            Layout.preferredWidth: Theme.iconSize
                            Layout.preferredHeight: Theme.iconSize
                            name: "graphic_eq"
                            size: Theme.iconSize
                            color: playingCard.accentColor
                        }

                        Column {
                            Layout.fillWidth: true
                            spacing: 0

                            StyledText {
                                text: "Now playing"
                                font.pixelSize: Theme.fontSizeXSmall
                                color: playingCard.mutedColor
                            }

                            StyledText {
                                width: parent.width
                                text: root.playingSurah > 0
                                      ? "Surah " + root.playingSurah + " · " + root.surahNames[root.playingSurah - 1]
                                      : "Quran"
                                font.pixelSize: Theme.fontSizeMedium
                                font.weight: Theme.fontWeightMedium
                                color: playingCard.contentColor
                                elide: Text.ElideRight
                            }
                        }

                        RowLayout {
                            spacing: Theme.spacingXS

                            DButton {
                                text: "Previous"
                                iconName: "skip_previous"
                                buttonHeight: Theme.buttonHeightXS
                                variant: "tonal"
                                onClicked: root.playPreviousSurah()
                            }

                            DButton {
                                text: root.quranPaused ? "Resume" : "Pause"
                                iconName: root.quranPaused ? "play_arrow" : "pause"
                                buttonHeight: Theme.buttonHeightXS
                                variant: "tonal"
                                enabled: PrayerCore.canPause()
                                tooltipText: PrayerCore.canPause()
                                             ? "Pause or resume this surah"
                                             : "Pause needs mpv; install mpv to enable it"
                                onClicked: root.toggleQuranPause()
                            }

                            DButton {
                                text: "Next"
                                iconName: "skip_next"
                                buttonHeight: Theme.buttonHeightXS
                                variant: "tonal"
                                onClicked: root.playNextSurah()
                            }

                            DButton {
                                text: "Stop"
                                iconName: "stop"
                                buttonHeight: Theme.buttonHeightXS
                                variant: "tonal"
                                onClicked: root.stopQuran()
                            }
                        }
                    }
                }

                DCard {
                    id: reciterCard
                    width: parent.width
                    height: reciterContent.implicitHeight + reciterCard.pad * 2
                    pad: Theme.spacingM

                    Column {
                        id: reciterContent
                        width: parent.width
                        spacing: Theme.spacingS

                        RowLayout {
                            width: parent.width
                            spacing: Theme.spacingM

                            Column {
                                Layout.fillWidth: true
                                spacing: 0

                                StyledText {
                                    width: parent.width
                                    text: root.reciters.length > 0
                                          ? root.reciters[root.selectedReciterIndex].name
                                          : (root.fetchingReciters ? "Loading reciters…"
                                                                   : "Reciters")
                                    font.pixelSize: Theme.fontSizeMedium
                                    font.weight: Theme.fontWeightMedium
                                    color: Theme.surfaceText
                                    elide: Text.ElideRight
                                }

                                StyledText {
                                    width: parent.width
                                    text: root.reciters.length > 0
                                          ? root.reciters[root.selectedReciterIndex].moshaf_name
                                          : (root.reciterStatus || "Refresh to load the reciter list")
                                    font.pixelSize: Theme.fontSizeSmall
                                    color: Theme.surfaceVariantText
                                    elide: Text.ElideRight
                                }
                            }

                            DRefreshButton {
                                busy: root.fetchingReciters
                                tooltipText: "Refresh reciters"
                                onClicked: root.fetchReciters()
                            }
                        }

                        DSearchField {
                            id: reciterSearchField
                            width: parent.width
                            placeholderText: root.reciters.length > 0
                                             ? "Search reciters or riwayah…"
                                             : "Reciter list is not available"
                            enabled: root.reciters.length > 0
                            text: root.reciterSearch
                            onTextEdited: root.reciterSearch = text
                        }

                        StyledText {
                            width: parent.width
                            visible: root.reciterSearch.trim() !== "" && root.filteredReciters().length === 0
                            text: "No matching reciters"
                            font.pixelSize: Theme.fontSizeSmall
                            color: Theme.surfaceVariantText
                        }

                        StyledText {
                            width: parent.width
                            visible: PrayerCore.playerMissing
                            text: "No audio player found. Install mpv, ffplay, or cvlc to play recitations and Athan."
                            font.pixelSize: Theme.fontSizeXSmall
                            color: Theme.error
                            wrapMode: Text.WordWrap
                        }

                        RowLayout {
                            width: parent.width
                            spacing: Theme.spacingXS
                            visible: root.recentReciters.length > 0 && root.reciters.length > 0

                            StyledText {
                                text: "Recent:"
                                font.pixelSize: Theme.fontSizeXSmall
                                color: Theme.surfaceVariantText
                            }

                            Repeater {
                                model: root.recentReciters

                                delegate: DButton {
                                    required property var modelData
                                    visible: modelData >= 0 && modelData < root.reciters.length
                                    text: visible ? root.reciters[modelData].name : ""
                                    variant: modelData === root.selectedReciterIndex ? "filled" : "tonal"
                                    buttonHeight: Theme.buttonHeightXS
                                    onClicked: root.selectReciter(modelData)
                                }
                            }

                            Item { Layout.fillWidth: true }
                        }
                    }
                }

                DCard {
                    width: parent.width
                    height: root.reciterListHeight + Theme.spacingM * 2
                    pad: Theme.spacingM
                    visible: root.reciterSearch.trim() !== "" && root.filteredReciters().length > 0

                    DListView {
                        anchors.fill: parent
                        clip: true
                        model: root.filteredReciters()
                        spacing: Theme.spacingXS

                        delegate: Item {
                            width: ListView.view.width
                            height: root.quranRowHeight

                            Rectangle {
                                anchors.fill: parent
                                anchors.leftMargin: Theme.spacingXS
                                anchors.rightMargin: Theme.spacingXS
                                radius: Theme.cornerRadiusS
                                color: reciterResultMouse.containsMouse
                                       ? Theme.foregroundColor(Theme.chipSurface)
                                       : "transparent"
                            }

                            Column {
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.leftMargin: Theme.spacingM
                                anchors.rightMargin: Theme.spacingM
                                spacing: Theme.spacingXXS

                                StyledText {
                                    width: parent.width
                                    text: modelData.reciter.name
                                    font.pixelSize: Theme.fontSizeSmall
                                    font.weight: Theme.fontWeightMedium
                                    color: Theme.surfaceText
                                    elide: Text.ElideRight
                                }

                                StyledText {
                                    width: parent.width
                                    text: modelData.reciter.moshaf_name
                                    font.pixelSize: Theme.fontSizeSmall
                                    color: Theme.surfaceVariantText
                                    elide: Text.ElideRight
                                }
                            }

                            MouseArea {
                                id: reciterResultMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    root.selectReciter(modelData.index)
                                    root.reciterSearch = ""
                                }
                            }
                        }
                    }
                }

                DCard {
                    id: surahCard
                    width: parent.width
                    height: surahContent.implicitHeight + surahCard.pad * 2
                    pad: Theme.spacingM

                    Column {
                        id: surahContent
                        width: parent.width
                        spacing: Theme.spacingS

                        RowLayout {
                            width: parent.width

                            StyledText {
                                Layout.fillWidth: true
                                text: "Surah"
                                font.pixelSize: Theme.fontSizeSmall
                                font.weight: Theme.fontWeightBold
                                color: Theme.surfaceVariantText
                            }

                            StyledText {
                                text: root.reciters.length > 0 ? root.reciters[root.selectedReciterIndex].name : ""
                                font.pixelSize: Theme.fontSizeXSmall
                                color: Theme.surfaceVariantText
                                elide: Text.ElideRight
                                Layout.maximumWidth: parent.width / 2
                            }
                        }

                        DListView {
                            width: parent.width
                            height: root.surahListHeight
                            clip: true
                            model: 114
                            spacing: Theme.spacingXXS

                            delegate: Item {
                                width: ListView.view.width
                                height: root.standardRowHeight

                                readonly property int surahNum: index + 1
                                readonly property bool isPlaying: root.playingSurah === surahNum

                                Rectangle {
                                    anchors.fill: parent
                                    anchors.leftMargin: Theme.spacingXS
                                    anchors.rightMargin: Theme.spacingXS
                                    radius: Theme.cornerRadiusS
                                    color: isPlaying ? Theme.withAlpha(Theme.primary, 0.14)
                                                     : surahMouse.containsMouse
                                                       ? Theme.foregroundColor(Theme.chipSurface)
                                                       : "transparent"
                                }

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: Theme.spacingM
                                    anchors.rightMargin: Theme.spacingM
                                    spacing: Theme.spacingS

                                    StyledText {
                                        Layout.preferredWidth: root.surahNumberWidth
                                        text: surahNum
                                        font.pixelSize: Theme.fontSizeSmall
                                        color: isPlaying ? Theme.primary : Theme.surfaceVariantText
                                    }

                                    StyledText {
                                        Layout.fillWidth: true
                                        text: root.surahNames[index]
                                        font.pixelSize: Theme.fontSizeMedium
                                        color: isPlaying ? Theme.primary : Theme.surfaceText
                                        elide: Text.ElideRight
                                    }

                                    DIcon {
                                        Layout.preferredWidth: Theme.iconSizeSmall
                                        Layout.preferredHeight: Theme.iconSizeSmall
                                        name: isPlaying ? "stop" : "play_arrow"
                                        size: Theme.iconSizeSmall
                                        color: isPlaying ? Theme.primary : Theme.surfaceVariantText
                                    }
                                }

                                MouseArea {
                                    id: surahMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        if (isPlaying)
                                            root.stopQuran()
                                        else
                                            root.playSurah(root.selectedReciterIndex, surahNum)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
