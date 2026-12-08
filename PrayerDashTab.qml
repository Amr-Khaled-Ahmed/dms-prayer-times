// PrayerDashTab.qml — Prayer Times Enhanced dashboard tab.
// Reads pluginData and the shared cache directly; no logic is shared with the
// bar widget. Auto-location resolves coordinates with an HTTP request to
// ip-api.com, and Quran recitations stream from mp3quran.net.

import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.Common
import qs.Widgets
import qs.DCommon.Widgets
import qs.Modules.Plugins
import qs.Modules.DDash
import qs.Modules.DDash.Overview
import "."

DashTabComponent {
    id: root

    // ── Shared plugin settings (same keys used by PrayerWidget) ──────────────
    // Dashboard options explicitly saved from the dashboard editor win;
    // otherwise fall back to the global plugin settings.
    readonly property var storedDashOptions: DashRegistry.storedOptions(entryId)
    readonly property bool use12H: storedDashOptions.use12H !== undefined
                                   ? (options.use12H ?? false)
                                   : (pluginData.use12H ?? false)
    readonly property bool showQuranInDash: storedDashOptions.showQuranInDash !== undefined
                                            ? (options.showQuranInDash ?? true)
                                            : (pluginData.showQuranInDash ?? true)
    readonly property bool showImsak: pluginData.showImsak ?? true
    readonly property bool showSunrise: pluginData.showSunrise ?? true
    readonly property string calcMethod: pluginData.calcMethod ?? "egypt"
    readonly property string asrMethod: pluginData.asrMethod ?? "standard"
    readonly property string timeZoneName: pluginData.timeZoneName ?? ""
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
    readonly property bool hijriAfterMaghrib: pluginData.hijriAfterMaghrib ?? false
    readonly property int hijriOffset: {
        const value = Number(pluginData.hijriOffset)
        return Number.isFinite(value) ? Math.round(value) : 0
    }

    // Prayer time data — populated by the Python back-end via shared cache
    property string fajr:    ""
    property string dhuhr:   ""
    property string asr:     ""
    property string maghrib: ""
    property string isha:    ""
    property string imsak:   ""
    property string sunrise: ""
    property string dateHijr: ""
    property string dateGreg: ""
    property string statusMessage: ""
    property bool   hasPrayerData: false
    property string reciterStatus: ""
    readonly property bool statusIsError: {
        const msg = root.statusMessage
        return msg.indexOf("Could not") === 0
                || msg.indexOf("Update failed") === 0
                || msg.indexOf("Set your") === 0
                || msg.indexOf("Add a valid") !== -1
    }
    readonly property color statusColor: root.statusIsError ? Theme.error : Theme.tertiary

    property string currName: ""
    property string nextName: ""
    property string nextTime: ""
    property string prevTime: ""
    property int    nextTimeSec:    0
    property int    nextTotalSecs:  0
    property real   periodProgress: 0
    property bool   fetching:       false
    property bool   cacheStale:     false
    property string cacheDate:      ""
    property string tomorrowFajr:   ""
    property string hijriNext:      ""
    property int    qibla:          -1
    property bool   isRefreshOwner: false
    property string ownerToken:     "dashtab-" + Math.random().toString(36).slice(2)
    property int    _retryMinutes:  5
    property bool   quranPaused:    false
    property bool   _stoppingQuran: false

    // Quran state (independent copy for the dash tab)
    property bool   showQuranPanel:    false
    property var    reciters:          []
    property int    selectedReciter:   0
    property string reciterSearch:     ""
    property int    playingSurah:      -1
    property bool   quranPlaying:      false
    property bool   fetchingReciters:  false
    readonly property real notifyMinutes: {
        const raw = pluginData.notifyMinutes
        if (raw === undefined || raw === null || String(raw).trim() === "") return 15
        const value = Number(raw)
        return Number.isFinite(value) ? value : 15
    }
    property int notifyThresholdSec: notifyMinutes * 60

    readonly property bool isUrgent: nextTotalSecs > 0 && nextTotalSecs <= notifyThresholdSec
    readonly property int quranRowHeight: 48
    readonly property int reciterResultsHeight: 192
    readonly property int surahCardHeight: 360

    // Plugin directory (resolved at runtime — works on any install path)
    readonly property string pluginDir: {
        let u = Qt.resolvedUrl(".").toString()
        return u.replace("file://", "")
    }
    readonly property string cacheDir: Paths.strip(Paths.cache) + "/prayerTimesEnhanced"
    readonly property string cachePath: cacheDir + "/cache.json"
    readonly property string reciterCachePath: cacheDir + "/reciters.json"
    readonly property string mpvSocket: cacheDir + "/mpv.sock"

    // Hijri date to display, optionally advanced after Maghrib.
    readonly property string displayHijri: {
        if (root.hijriAfterMaghrib && root.maghrib !== ""
                && Qt.formatTime(clock.date, "HH:mm") >= root.maghrib
                && root.hijriNext !== "")
            return root.hijriNext
        return root.dateHijr
    }

    readonly property var surahNames: PrayerCore.surahNames

    // ── Back-end processes ───────────────────────────────────────────────────
    Process {
        id: pyRunner
        onExited: function(code) {
            root.fetching = false
            if (code === 0) {
                root.clearRetry()
                cacheView.reload()
                if (root.hasPrayerData) root.statusMessage = ""
            } else {
                const manual = root.hasManualLocation()
                const auto = pluginData.autoLocation === true
                root.statusMessage = (manual || auto)
                        ? "Update failed; showing saved prayer times."
                        : "Automatic location failed. Set coordinates in settings or check your internet connection."
                if (root.isRefreshOwner) root.scheduleRetry()
            }
        }
    }

    FileView {
        id: cacheView
        path: root.cachePath
        watchChanges: true
        blockLoading: false
        printErrors: false

        onLoaded: {
            try {
                const parsed = PrayerCore.parseCache(JSON.parse(cacheView.text()))
                if (!parsed.ok) {
                    console.warn("Prayer Times: cached schedule has an invalid format")
                    return
                }
                root.applyCache(parsed)
            } catch(e) {
                console.warn("Prayer Times: couldn't parse cached schedule:", e)
            }
        }

        onLoadFailed: {
            if (!root.hasPrayerData)
                root.statusMessage = "No saved prayer times. Set your location in plugin settings."
        }
    }

    Process {
        id: reciterFetcher
        command: ["python3", root.pluginDir + "fetch_reciters.py", root.reciterCachePath]
        onExited: function(code) {
            root.fetchingReciters = false
            root.reciterStatus = code === 0 ? "" : "Couldn't refresh the reciter list."
            reciterCacheView.reload()
        }
    }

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
                    if (root.selectedReciter < 0 || root.selectedReciter >= root.reciters.length)
                        root.selectedReciter = 0
                }
            } catch(e) {
                console.warn("Prayer Times: couldn't parse cached reciters:", e)
            }
        }
    }

    Process {
        id: quranPlayer
        running: false
        onExited: function() {
            root.quranPlaying = false
            root.quranPaused = false
            if (root._stoppingQuran) {
                root._stoppingQuran = false
                root.playingSurah = -1
                return
            }
            const next = root.playingSurah >= 1 && root.playingSurah < 114
                    ? root.playingSurah + 1 : -1
            root.playingSurah = -1
            if (next > 0)
                Qt.callLater(function() { root.playSurah(root.selectedReciter, next) })
        }
    }

    // ── Ownership / coordination ────────────────────────────────────────────
    Connections {
        target: root.pluginService
        enabled: root.pluginService !== null

        function onGlobalVarChanged(pluginId, name, value) {
            if (pluginId !== root.pluginId) return
            if (name === "audioOwner" && value !== "" && value !== root.ownerToken)
                root.stopQuran()
            else if (name === "refreshRequest" && root.isRefreshOwner)
                root.doFetch()
        }
    }

    Connections {
        target: root
        function onPluginServiceChanged() {
            if (!root.pluginService) return
            root.loadLastReciter()
            root.claimRefreshOwner()
        }
    }

    function loadLastReciter() {
        const last = Number(pluginData.quranLastReciter)
        if (Number.isFinite(last) && last >= 0 && last < 2147483647)
            root.selectedReciter = Math.round(last)
    }

    function claimRefreshOwner() {
        if (!root.pluginService) return
        if (PrayerCore.claimOwner(root.pluginId, "refreshOwner", root.ownerToken)) {
            root.isRefreshOwner = true
            Qt.callLater(root.doFetch)
        }
    }

    function scheduleRetry() {
        const minutes = Math.max(1, Math.min(30, root._retryMinutes))
        root._retryMinutes = Math.min(30, minutes * 2)
        retryTimer.interval = minutes * 60000
        retryTimer.start()
    }

    function clearRetry() {
        retryTimer.stop()
        root._retryMinutes = 5
    }

    // ── Clock & timers ───────────────────────────────────────────────────────
    SystemClock {
        id: clock
        enabled: root.live
        precision: SystemClock.Minutes
        onDateChanged: {
            if (root.nextTimeSec > 0) root.updateCountdown()
            root.loadPluginData()
            if (root.isRefreshOwner) root.doFetch()
        }
    }

    Timer {
        interval: 3600000; repeat: true; running: root.live && root.isRefreshOwner
        onTriggered: root.doFetch()
    }

    Timer {
        id: retryTimer
        repeat: true
        running: false
        onTriggered: if (root.isRefreshOwner) root.doFetch()
    }

    Component.onCompleted: {
        Paths.mkdir(root.cacheDir)
        cacheView.reload()
        reciterCacheView.reload()
        Qt.callLater(root.claimRefreshOwner)
    }

    Component.onDestruction: {
        PrayerCore.releaseOwner(root.pluginId, "refreshOwner", root.ownerToken)
        root.stopQuran()
    }

    onPluginDataChanged: Qt.callLater(function() {
        root.loadLastReciter()
        if (root.isRefreshOwner) root.doFetch()
    })

    onShowQuranPanelChanged: {
        if (showQuranPanel && root.reciters.length === 0 && !root.fetchingReciters)
            root.doFetchReciters()
    }

    // ── Helper functions ─────────────────────────────────────────────────────
    function fetchPrayerTimes() {
        if (!root.pluginService) return
        if (PrayerCore.isOwner(root.pluginId, "refreshOwner", root.ownerToken))
            root.doFetch()
        else
            PrayerCore.requestRefresh(root.pluginId)
    }

    function doFetch() {
        if (root.fetching) return
        const loc = pluginData.autoLocation === true
        const latitude = Number(pluginData.latitude)
        const longitude = Number(pluginData.longitude)
        const offset = Number(pluginData.timeZoneOffset)
        const safeOffset = Number.isFinite(offset) ? offset : 0
        const validManualLocation = root.hasManualLocation()
        const useAuto = loc || !validManualLocation
        root.clearRetry()
        root.statusMessage = (useAuto && !loc)
                ? "No valid manual location — using automatic location…"
                : "Updating prayer times…"
        root.fetching = true
        const args = ["python3", root.pluginDir + "get_times.py", root.cachePath]
        if (useAuto) {
            args.push("auto")
        } else {
            args.push("manual", String(latitude), String(longitude), String(safeOffset))
        }
        args.push("--method", root.calcMethod)
        args.push("--asr", root.asrMethod)
        args.push("--hijri-offset", String(root.hijriOffset))
        args.push("--imsak-offset", String(root.imsakOffset))
        if (root.timeZoneName !== "")
            args.push("--timezone", root.timeZoneName)
        for (const key in root.prayerOffsets) {
            if (root.prayerOffsets[key] !== 0)
                args.push("--" + key + "-offset", String(root.prayerOffsets[key]))
        }
        pyRunner.command = args
        pyRunner.running = false
        pyRunner.running = true
    }

    function applyCache(parsed) {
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
        root.cacheDate = parsed.dateGreg
        root.hasPrayerData = true
        if (!root.fetching) {
            const manual = root.hasManualLocation()
            const auto = pluginData.autoLocation === true
            if (parsed.stale) {
                root.statusMessage = (manual || auto)
                        ? "Saved schedule is from " + parsed.dateGreg
                          + ". Refresh to calculate today's times."
                        : "Saved schedule is outdated. Trying automatic location…"
            } else {
                root.statusMessage = ""
            }
        }
        root.refreshPeriod(Qt.formatTime(clock.date, "HH:mm"))
        root.updateCountdown()
    }

    function currentTimes() {
        return {
            fajr: root.fajr, sunrise: root.sunrise, dhuhr: root.dhuhr,
            asr: root.asr, maghrib: root.maghrib, isha: root.isha,
            imsak: root.imsak
        }
    }

    function hasManualLocation() {
        return PrayerCore.hasUsableManualLocation(
            pluginData.latitude, pluginData.longitude,
            pluginData.timeZoneName, pluginData.timeZoneOffset)
    }
    function stripTZ(value) { return PrayerCore.stripTZ(value) }
    function timeToMin(hhmm) { return PrayerCore.timeToMin(hhmm) }
    function formatTime(value) { return PrayerCore.formatTime(value, root.use12H) }
    function formatGregorian(value) { return PrayerCore.formatGregorian(value) }
    function formatCountdown(secs) { return PrayerCore.formatCountdown(secs, false) }
    function pad3(value) { return PrayerCore.pad3(value) }

    function refreshPeriod(now) {
        if (!root.fajr || !root.dhuhr || !root.asr || !root.maghrib || !root.isha)
            return false
        const period = PrayerCore.determinePeriod(now, root.currentTimes(), root.tomorrowFajr)
        root.nextTimeSec = PrayerCore.timeToMin(period.nextTime) * 60
        root.currName = period.currName
        root.prevTime = period.prevTime
        root.nextName = period.nextName
        root.nextTime = period.nextTime
        return true
    }

    function updateProgress() {
        if (!root.hasPrayerData || root.prevTime === "" || root.nextTimeSec <= 0) {
            root.periodProgress = 0
            return
        }
        const d = clock.date
        const nowSec = d.getHours() * 3600 + d.getMinutes() * 60 + d.getSeconds()
        const prevSec = PrayerCore.timeToMin(root.prevTime) * 60
        let total = root.nextTimeSec - prevSec
        if (total <= 0) total += 86400
        let elapsed = nowSec - prevSec
        if (elapsed < 0) elapsed += 86400
        if (elapsed > total) elapsed = total
        root.periodProgress = Math.max(0, Math.min(1, elapsed / total))
    }
    function updateCountdown() {
        const now = clock.date
        const nowSec = now.getHours() * 3600 + now.getMinutes() * 60 + now.getSeconds()
        let diff = root.nextTimeSec - nowSec

        if (root.nextTimeSec > 0 && diff <= 0) {
            if (root.refreshPeriod(Qt.formatTime(now, "HH:mm")))
                diff = root.nextTimeSec - nowSec
        }
        if (diff < 0) diff += 86400
        root.nextTotalSecs = Math.max(0, diff)
        root.updateProgress()
    }
    function getPrayerIcon(name) { return PrayerCore.getPrayerIcon(name) }
    function scheduleItems() {
        return PrayerCore.scheduleItems(root.currentTimes(), root.showImsak, root.showSunrise, clock.date)
    }
    function timelineItems() { return PrayerCore.timelineItems(root.currentTimes(), clock.date) }

    function doFetchReciters() {
        if (root.fetchingReciters) return
        root.fetchingReciters = true
        root.reciterStatus = ""
        reciterFetcher.running = true
    }
    function filteredReciters() {
        return PrayerCore.filterReciters(root.reciters, root.reciterSearch)
    }

    function selectReciter(index) {
        if (index < 0 || index >= root.reciters.length) return
        root.selectedReciter = index
        root.setData("quranLastReciter", index)
    }

    function playSurah(ridx, num) {
        const reciter = root.reciters[ridx]
        const url = PrayerCore.surahAudioUrl(reciter, num)
        if (url === "") return
        if (PrayerCore.audioOwnedByOther(root.pluginId, root.ownerToken))
            root.stopQuran()
        PrayerCore.claimAudio(root.pluginId, root.ownerToken, "quran", num)
        root._stoppingQuran = false
        quranPlayer.command = PrayerCore.playerCommandFor(url, { ipcSocket: root.mpvSocket })
        quranPlayer.running = false
        quranPlayer.running = true
        root.playingSurah = num
        root.quranPlaying = true
        root.quranPaused = false
        root.setData("quranLastReciter", ridx)
        root.setData("quranLastSurah", num)
    }

    function stopQuran() {
        if (quranPlayer.running) {
            root._stoppingQuran = true
            quranPlayer.running = false
        }
        root.quranPlaying = false
        root.quranPaused = false
        root.playingSurah = -1
        PrayerCore.releaseAudio(root.pluginId, root.ownerToken)
    }

    function toggleQuranPause() {
        if (!root.quranPlaying || !PrayerCore.canPause()) return
        root.quranPaused = !root.quranPaused
        PrayerCore.mpvCommand(root.mpvSocket, ["set_property", "pause", root.quranPaused])
    }

    // ── Focus & height ───────────────────────────────────────────────────────
    focusTarget: mainContent
    implicitHeight: Math.max(DashMetrics.tabMinHeight, mainContent.implicitHeight + Theme.spacingL * 2)

    // ── UI ───────────────────────────────────────────────────────────────────
    Column {
        id: mainContent
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.topMargin: Theme.spacingL
        anchors.leftMargin: Theme.spacingL
        anchors.rightMargin: Theme.spacingL
        spacing: Theme.spacingL

        // ── Header ───────────────────────────────────────────────────────────
        RowLayout {
            width: parent.width
            spacing: Theme.spacingM

            Rectangle {
                Layout.preferredWidth: 46
                Layout.preferredHeight: 46
                radius: 23
                color: Theme.withAlpha(Theme.primary, 0.14)

                DIcon {
                    anchors.centerIn: parent
                    name: root.nextName !== "" ? root.getPrayerIcon(root.nextName) : "mosque"
                    size: Theme.iconSizeLarge
                    color: root.isUrgent ? Theme.error : Theme.primary
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 0

                StyledText {
                    text: "Prayer Times"
                    font.pixelSize: Theme.fontSizeLarge
                    font.weight: Theme.fontWeightBold
                    color: Theme.surfaceText
                }

                StyledText {
                    Layout.fillWidth: true
                    text: root.dateGreg !== ""
                          ? root.dateGreg + (root.displayHijri !== "" ? " · " + root.displayHijri : "")
                            + (root.cacheStale ? " · Outdated" : "")
                          : (root.fetching ? "Calculating today's schedule…" : "Your daily prayer schedule")
                    font.pixelSize: Theme.fontSizeSmall
                    color: root.cacheStale ? Theme.tertiary : Theme.surfaceVariantText
                    elide: Text.ElideRight
                    horizontalAlignment: Text.AlignLeft
                }
            }

            DRefreshButton {
                busy: root.fetching
                tooltipText: "Refresh prayer times"
                onClicked: root.fetchPrayerTimes()
            }
        }

        // ── Status banner ────────────────────────────────────────────────────
        Rectangle {
            width: parent.width
            height: statusRow.implicitHeight + Theme.spacingS * 2
            radius: Theme.cornerRadiusM
            visible: root.statusMessage !== ""
            color: Theme.withAlpha(root.statusColor, 0.09)
            border.width: Theme.outlineWidth
            border.color: Theme.withAlpha(root.statusColor, 0.24)

            RowLayout {
                id: statusRow
                anchors.fill: parent
                anchors.margins: Theme.spacingS
                spacing: Theme.spacingS

                DIcon {
                    Layout.preferredWidth: Theme.iconSizeSmall
                    Layout.preferredHeight: Theme.iconSizeSmall
                    name: root.statusIsError ? "error" : "info"
                    size: Theme.iconSizeSmall
                    color: root.statusColor
                }

                StyledText {
                    Layout.fillWidth: true
                    text: root.statusMessage
                    font.pixelSize: Theme.fontSizeSmall
                    color: Theme.surfaceText
                    wrapMode: Text.WordWrap
                }
            }
        }

        // ── Countdown hero ───────────────────────────────────────────────────
        Card {
            id: heroCard
            width: parent.width
            height: heroRow.implicitHeight + heroCard.pad * 2
            pad: Theme.spacingL
            tone: "primary"

            RowLayout {
                id: heroRow
                width: parent.width
                spacing: Theme.spacingL

                DRingGauge {
                    Layout.preferredWidth: 116
                    Layout.preferredHeight: 116
                    value: root.hasPrayerData ? root.periodProgress : 0
                    strokeWidth: Theme.spacingXS
                    startAngle: -90
                    ringColor: root.isUrgent ? Theme.error : heroCard.accentColor
                    trackColor: Theme.withAlpha(heroCard.contentColor, 0.16)

                    Column {
                        anchors.centerIn: parent
                        spacing: 0

                        NumericText {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: root.hasPrayerData
                                  ? root.formatCountdown(root.nextTotalSecs) : "—"
                            font.pixelSize: Theme.fontSizeLarge
                            font.weight: Theme.fontWeightBold
                            color: root.isUrgent ? Theme.error : heroCard.contentColor
                        }

                        StyledText {
                            anchors.horizontalCenter: parent.horizontalCenter
                            text: root.hasPrayerData ? "remaining" : ""
                            font.pixelSize: Theme.fontSizeXSmall
                            color: heroCard.mutedColor
                        }
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: Theme.spacingXS

                    RowLayout {
                        spacing: Theme.spacingS

                        DIcon {
                            Layout.preferredWidth: Theme.iconSizeSmall
                            Layout.preferredHeight: Theme.iconSizeSmall
                            name: root.nextName !== "" ? root.getPrayerIcon(root.nextName) : "mosque"
                            size: Theme.iconSizeSmall
                            color: root.isUrgent ? Theme.error : heroCard.accentColor
                        }

                        StyledText {
                            text: root.nextName !== "" ? "NEXT PRAYER" : "PRAYER SCHEDULE"
                            font.pixelSize: Theme.fontSizeXSmall
                            font.weight: Theme.fontWeightBold
                            font.letterSpacing: 1
                            color: heroCard.mutedColor
                        }
                    }

                    StyledText {
                        Layout.fillWidth: true
                        text: root.nextName !== ""
                              ? root.nextName
                              : (root.fetching ? "Loading…" : "Set your location")
                        font.pixelSize: Theme.fontSizeXXLarge
                        font.weight: Theme.fontWeightBold
                        color: root.isUrgent ? Theme.error : heroCard.contentColor
                        elide: Text.ElideRight
                    }

                    StyledText {
                        Layout.fillWidth: true
                        text: root.nextName !== ""
                              ? "at " + root.formatTime(root.nextTime)
                                + (root.currName !== "" ? "  ·  current: " + root.currName : "")
                              : "Enable auto-location or add coordinates in settings"
                        font.pixelSize: Theme.fontSizeSmall
                        color: heroCard.mutedColor
                        wrapMode: Text.WordWrap
                    }

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 4
                        Layout.topMargin: Theme.spacingXXS
                        visible: root.hasPrayerData
                        radius: 2
                        color: Theme.withAlpha(heroCard.contentColor, 0.16)

                        Rectangle {
                            width: parent.width * root.periodProgress
                            height: parent.height
                            radius: parent.radius
                            color: root.isUrgent ? Theme.error : heroCard.accentColor
                        }
                    }

                    StyledText {
                        Layout.fillWidth: true
                        visible: root.hasPrayerData
                        text: Math.round(root.periodProgress * 100) + "% of this prayer period"
                        font.pixelSize: Theme.fontSizeXSmall
                        color: heroCard.mutedColor
                    }
                }
            }
        }

        // ── Qibla ────────────────────────────────────────────────────────────
        Card {
            width: parent.width
            height: qiblaRow.implicitHeight + Theme.spacingM * 2
            pad: Theme.spacingM
            visible: root.qibla >= 0

            RowLayout {
                id: qiblaRow
                width: parent.width
                spacing: Theme.spacingM

                DIcon {
                    Layout.preferredWidth: Theme.iconSize
                    Layout.preferredHeight: Theme.iconSize
                    name: "explore"
                    size: Theme.iconSize
                    color: Theme.primary
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 0

                    StyledText {
                        text: "Qibla"
                        font.pixelSize: Theme.fontSizeXSmall
                        color: Theme.surfaceVariantText
                    }

                    StyledText {
                        text: root.qibla + "° " + PrayerCore.compassLabel(root.qibla)
                              + " from true north"
                        font.pixelSize: Theme.fontSizeMedium
                        font.weight: Theme.fontWeightMedium
                        color: Theme.surfaceText
                    }
                }
            }
        }

        // ── Prayer timeline ──────────────────────────────────────────────────
        Card {
            id: timelineCard
            width: parent.width
            height: timelineContent.implicitHeight + timelineCard.pad * 2
            pad: Theme.spacingM
            visible: root.hasPrayerData

            ColumnLayout {
                id: timelineContent
                width: parent.width
                spacing: Theme.spacingS

                RowLayout {
                    Layout.fillWidth: true

                    StyledText {
                        Layout.fillWidth: true
                        text: "Prayer flow"
                        font.pixelSize: Theme.fontSizeSmall
                        font.weight: Theme.fontWeightBold
                        color: Theme.surfaceVariantText
                    }

                    StyledText {
                        text: root.nextName !== "" ? "Up next · " + root.nextName : ""
                        font.pixelSize: Theme.fontSizeXSmall
                        color: Theme.surfaceVariantText
                    }
                }

                Item {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 84

                    Rectangle {
                        x: parent.width * 0.1
                        y: 17
                        width: parent.width * 0.8
                        height: 2
                        radius: 1
                        color: Theme.withAlpha(Theme.primary, 0.2)
                    }

                    RowLayout {
                        anchors.fill: parent
                        spacing: 0

                        Repeater {
                            model: root.timelineItems()

                            delegate: ColumnLayout {
                                id: timelineNode
                                Layout.fillWidth: true
                                Layout.alignment: Qt.AlignTop
                                spacing: Theme.spacingXXS

                                readonly property bool isNext: modelData.label === root.nextName
                                readonly property bool isCurr: modelData.label === root.currName

                                Rectangle {
                                    Layout.alignment: Qt.AlignHCenter
                                    width: 36
                                    height: 36
                                    radius: 18
                                    color: timelineNode.isNext
                                           ? Theme.primary
                                           : timelineNode.isCurr
                                             ? Theme.withAlpha(Theme.surfaceText, 0.12)
                                             : Theme.withAlpha(Theme.surfaceText, 0.06)
                                    border.width: timelineNode.isNext ? 2 : 0
                                    border.color: Theme.primary

                                    DIcon {
                                        anchors.centerIn: parent
                                        name: modelData.icon
                                        size: Theme.iconSizeSmall
                                        color: timelineNode.isNext
                                               ? Theme.onPrimary
                                               : timelineNode.isCurr
                                                 ? Theme.surfaceText
                                                 : Theme.surfaceVariantText
                                    }
                                }

                                StyledText {
                                    Layout.alignment: Qt.AlignHCenter
                                    text: modelData.displayLabel || modelData.label
                                    font.pixelSize: Theme.fontSizeXSmall
                                    font.weight: timelineNode.isNext ? Theme.fontWeightBold : Font.Normal
                                    color: timelineNode.isNext
                                           ? Theme.primary
                                           : timelineNode.isCurr
                                             ? Theme.surfaceText
                                             : Theme.surfaceVariantText
                                }

                                StyledText {
                                    Layout.alignment: Qt.AlignHCenter
                                    text: root.formatTime(modelData.time)
                                    font.pixelSize: Theme.fontSizeXSmall
                                    color: timelineNode.isNext ? Theme.primary : Theme.surfaceVariantText
                                }
                            }
                        }
                    }
                }
            }
        }

        // ── Empty state ──────────────────────────────────────────────────────
        Card {
            id: emptyCard
            width: parent.width
            height: emptyContent.implicitHeight + emptyCard.pad * 2
            pad: Theme.spacingL
            visible: !root.hasPrayerData

            RowLayout {
                id: emptyContent
                width: parent.width
                spacing: Theme.spacingM

                DIcon {
                    Layout.preferredWidth: Theme.iconSizeLarge
                    Layout.preferredHeight: Theme.iconSizeLarge
                    name: "location_off"
                    size: Theme.iconSizeLarge
                    color: Theme.surfaceVariantText
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: Theme.spacingXXS

                    StyledText {
                        Layout.fillWidth: true
                        text: root.fetching ? "Calculating prayer times…" : "Prayer times aren't set up yet"
                        font.pixelSize: Theme.fontSizeMedium
                        font.weight: Theme.fontWeightBold
                        color: Theme.surfaceText
                        wrapMode: Text.WordWrap
                    }

                    StyledText {
                        Layout.fillWidth: true
                        text: "Open Settings → Plugins → Prayer Times Enhanced and add your coordinates, or enable Auto Detect Location."
                        font.pixelSize: Theme.fontSizeSmall
                        color: Theme.surfaceVariantText
                        wrapMode: Text.WordWrap
                    }
                }
            }
        }

        // ── Prayer schedule ──────────────────────────────────────────────────
        Card {
            id: scheduleCard
            width: parent.width
            height: scheduleContent.implicitHeight + scheduleCard.pad * 2
            pad: Theme.spacingM
            visible: root.hasPrayerData

            ColumnLayout {
                id: scheduleContent
                width: parent.width
                spacing: Theme.spacingS

                RowLayout {
                    Layout.fillWidth: true

                    StyledText {
                        Layout.fillWidth: true
                        text: "Today's schedule"
                        font.pixelSize: Theme.fontSizeSmall
                        font.weight: Theme.fontWeightBold
                        color: Theme.surfaceVariantText
                    }

                    StyledText {
                        text: root.nextName !== "" ? "Next · " + root.nextName : ""
                        font.pixelSize: Theme.fontSizeXSmall
                        color: Theme.surfaceVariantText
                    }
                }

                GridLayout {
                    id: prayerGrid
                    Layout.fillWidth: true
                    columns: width >= Theme.smallBreakpoint ? 2 : 1
                    columnSpacing: Theme.spacingS
                    rowSpacing: Theme.spacingXS

                    Repeater {
                        model: root.scheduleItems()

                        delegate: Rectangle {
                            id: prayerRow
                            Layout.fillWidth: true
                            Layout.preferredWidth: (prayerGrid.width - prayerGrid.columnSpacing * (prayerGrid.columns - 1)) / prayerGrid.columns
                            Layout.preferredHeight: 48
                            radius: Theme.cornerRadiusM

                            readonly property bool isNext: modelData.label === root.nextName
                            readonly property bool isCurr: modelData.label === root.currName

                            color: isNext ? Theme.withAlpha(Theme.primary, 0.12)
                                          : isCurr ? Theme.withAlpha(Theme.surfaceText, 0.05)
                                          : "transparent"
                            border.width: isNext ? 1 : 0
                            border.color: isNext ? Theme.withAlpha(Theme.primary, 0.5) : "transparent"

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: Theme.spacingS
                                anchors.rightMargin: Theme.spacingM
                                spacing: Theme.spacingS

                                Rectangle {
                                    Layout.preferredWidth: 30
                                    Layout.preferredHeight: 30
                                    radius: Theme.cornerRadiusS
                                    color: prayerRow.isNext
                                           ? Theme.withAlpha(Theme.primary, 0.2)
                                           : Theme.withAlpha(Theme.surfaceText, 0.06)

                                    DIcon {
                                        anchors.centerIn: parent
                                        name: modelData.icon
                                        size: Theme.iconSizeSmall
                                        color: prayerRow.isNext ? Theme.primary
                                               : (prayerRow.isCurr ? Theme.surfaceText : Theme.surfaceVariantText)
                                    }
                                }

                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 0

                                    StyledText {
                                        Layout.fillWidth: true
                                        text: modelData.displayLabel || modelData.label
                                        font.pixelSize: Theme.fontSizeMedium
                                        font.weight: (prayerRow.isNext || prayerRow.isCurr)
                                                     ? Theme.fontWeightBold : Theme.fontWeight
                                        color: prayerRow.isNext ? Theme.primary
                                               : (prayerRow.isCurr ? Theme.surfaceText : Theme.surfaceVariantText)
                                        elide: Text.ElideRight
                                    }

                                    StyledText {
                                        Layout.fillWidth: true
                                        visible: prayerRow.isNext || prayerRow.isCurr
                                        text: prayerRow.isNext ? "Next" : "Now"
                                        font.pixelSize: Theme.fontSizeXSmall
                                        color: prayerRow.isNext ? Theme.primary : Theme.surfaceVariantText
                                    }
                                }

                                StyledText {
                                    text: root.formatTime(modelData.time)
                                    font.pixelSize: Theme.fontSizeMedium
                                    font.weight: (prayerRow.isNext || prayerRow.isCurr)
                                                 ? Theme.fontWeightBold : Theme.fontWeightMedium
                                    color: prayerRow.isNext ? Theme.primary
                                           : (prayerRow.isCurr ? Theme.surfaceText : Theme.surfaceVariantText)
                                }
                            }
                        }
                    }
                }
            }
        }

        // ── Quran section ────────────────────────────────────────────────────
        Column {
            width: parent.width
            spacing: Theme.spacingM
            visible: root.showQuranInDash

            RowLayout {
                width: parent.width

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 0

                    StyledText {
                        text: "Quran Recitations"
                        font.pixelSize: Theme.fontSizeMedium
                        font.weight: Theme.fontWeightBold
                        color: Theme.surfaceText
                    }

                    StyledText {
                        Layout.fillWidth: true
                        text: root.reciters.length > 0
                              ? "114 surahs · " + root.reciters.length + " reciters"
                              : "Stream beautiful recitations"
                        font.pixelSize: Theme.fontSizeXSmall
                        color: Theme.surfaceVariantText
                    }
                }

                DButton {
                    text: root.showQuranPanel ? "Hide" : "Browse"
                    iconName: root.showQuranPanel ? "expand_less" : "expand_more"
                    variant: "tonal"
                    buttonHeight: Theme.buttonHeightXS
                    onClicked: root.showQuranPanel = !root.showQuranPanel
                }
            }

            Column {
                width: parent.width
                spacing: Theme.spacingM
                visible: root.showQuranPanel

                // Reciter picker
                Card {
                    id: reciterCard
                    width: parent.width
                    height: reciterContent.implicitHeight + reciterCard.pad * 2
                    pad: Theme.spacingM

                    ColumnLayout {
                        id: reciterContent
                        width: parent.width
                        spacing: Theme.spacingS

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: Theme.spacingM

                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 0

                                StyledText {
                                    Layout.fillWidth: true
                                    text: root.reciters.length > 0
                                          ? root.reciters[root.selectedReciter].name
                                          : (root.fetchingReciters ? "Loading reciters…" : "Reciter")
                                    font.pixelSize: Theme.fontSizeMedium
                                    font.weight: Theme.fontWeightMedium
                                    color: Theme.surfaceText
                                    elide: Text.ElideRight
                                }

                                StyledText {
                                    Layout.fillWidth: true
                                    text: root.reciters.length > 0
                                          ? root.reciters[root.selectedReciter].moshaf_name
                                          : (root.reciterStatus || "Refresh to load the reciter list")
                                    font.pixelSize: Theme.fontSizeSmall
                                    color: Theme.surfaceVariantText
                                    elide: Text.ElideRight
                                }
                            }

                            DRefreshButton {
                                busy: root.fetchingReciters
                                tooltipText: "Refresh reciters"
                                onClicked: root.doFetchReciters()
                            }
                        }

                        DSearchField {
                            id: reciterSearchField
                            Layout.fillWidth: true
                            placeholderText: root.reciters.length > 0
                                             ? "Search reciters or riwayah…"
                                             : "Reciter list is not available"
                            enabled: root.reciters.length > 0
                            text: root.reciterSearch
                            onTextEdited: root.reciterSearch = text
                        }

                        StyledText {
                            Layout.fillWidth: true
                            visible: root.reciterSearch.trim() !== ""
                                     && root.filteredReciters().length === 0
                            text: "No matching reciters"
                            font.pixelSize: Theme.fontSizeSmall
                            color: Theme.surfaceVariantText
                        }

                        StyledText {
                            Layout.fillWidth: true
                            visible: PrayerCore.playerMissing
                            text: "No audio player found. Install mpv, ffplay, or cvlc to play recitations."
                            font.pixelSize: Theme.fontSizeXSmall
                            color: Theme.error
                            wrapMode: Text.WordWrap
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: Theme.spacingXS
                            visible: root.reciters.length > 0
                                     && Array.isArray(pluginData.recentReciters)
                                     && pluginData.recentReciters.length > 0

                            StyledText {
                                text: "Recent:"
                                font.pixelSize: Theme.fontSizeXSmall
                                color: Theme.surfaceVariantText
                            }

                            Repeater {
                                model: Array.isArray(pluginData.recentReciters)
                                       ? pluginData.recentReciters : []

                                delegate: DButton {
                                    required property var modelData
                                    visible: modelData >= 0 && modelData < root.reciters.length
                                    text: visible ? root.reciters[modelData].name : ""
                                    variant: modelData === root.selectedReciter ? "filled" : "tonal"
                                    buttonHeight: Theme.buttonHeightXS
                                    onClicked: root.selectReciter(modelData)
                                }
                            }

                            Item { Layout.fillWidth: true }
                        }
                    }
                }

                // Reciter search results
                Card {
                    width: parent.width
                    height: root.reciterResultsHeight
                    visible: root.reciterSearch.trim() !== ""
                             && root.filteredReciters().length > 0

                    DListView {
                        anchors.fill: parent
                        clip: true
                        model: root.filteredReciters()
                        spacing: Theme.spacingXXS

                        delegate: Item {
                            width: ListView.view.width
                            height: root.quranRowHeight

                            Rectangle {
                                anchors.fill: parent
                                radius: Theme.cornerRadiusS
                                color: reciterResultMouse.containsMouse
                                       ? Theme.withAlpha(Theme.primary, 0.1)
                                       : "transparent"
                            }

                            ColumnLayout {
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.leftMargin: Theme.spacingS
                                anchors.rightMargin: Theme.spacingS
                                spacing: 0

                                StyledText {
                                    Layout.fillWidth: true
                                    text: modelData.reciter.name
                                    font.pixelSize: Theme.fontSizeSmall
                                    font.weight: Theme.fontWeightMedium
                                    color: Theme.surfaceText
                                    elide: Text.ElideRight
                                }

                                StyledText {
                                    Layout.fillWidth: true
                                    text: modelData.reciter.moshaf_name
                                    font.pixelSize: Theme.fontSizeXSmall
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

                // Surah browser
                Card {
                    id: surahCard
                    width: parent.width
                    height: root.surahCardHeight
                    pad: Theme.spacingM

                    ColumnLayout {
                        anchors.fill: parent
                        spacing: Theme.spacingS

                        RowLayout {
                            Layout.fillWidth: true

                            StyledText {
                                Layout.fillWidth: true
                                text: root.playingSurah > 0
                                      ? "Playing · " + root.surahNames[root.playingSurah - 1]
                                      : "114 Surahs"
                                font.pixelSize: Theme.fontSizeSmall
                                font.weight: Theme.fontWeightBold
                                color: root.playingSurah > 0 ? Theme.primary : Theme.surfaceVariantText
                                elide: Text.ElideRight
                            }

                            RowLayout {
                                spacing: Theme.spacingXXS

                                DButton {
                                    visible: root.playingSurah > 0
                                    text: "Previous"
                                    iconName: "skip_previous"
                                    variant: "tonal"
                                    buttonHeight: Theme.buttonHeightXS
                                    onClicked: root.playSurah(root.selectedReciter,
                                                              Math.max(1, root.playingSurah - 1))
                                }

                                DButton {
                                    visible: root.playingSurah > 0
                                    text: root.quranPaused ? "Resume" : "Pause"
                                    iconName: root.quranPaused ? "play_arrow" : "pause"
                                    variant: "tonal"
                                    buttonHeight: Theme.buttonHeightXS
                                    enabled: PrayerCore.canPause()
                                    tooltipText: PrayerCore.canPause()
                                                 ? "Pause or resume this surah"
                                                 : "Pause needs mpv; install mpv to enable it"
                                    onClicked: root.toggleQuranPause()
                                }

                                DButton {
                                    visible: root.playingSurah > 0
                                    text: "Next"
                                    iconName: "skip_next"
                                    variant: "tonal"
                                    buttonHeight: Theme.buttonHeightXS
                                    onClicked: root.playSurah(root.selectedReciter,
                                                              Math.min(114, root.playingSurah + 1))
                                }

                                DButton {
                                    visible: root.playingSurah > 0
                                    text: "Stop"
                                    iconName: "stop"
                                    variant: "tonal"
                                    buttonHeight: Theme.buttonHeightXS
                                    onClicked: root.stopQuran()
                                }
                            }
                        }

                        DListView {
                            id: surahList
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            clip: true
                            model: 114
                            spacing: Theme.spacingXXS

                            delegate: Item {
                                width: ListView.view.width
                                height: 44

                                readonly property int surahNum: index + 1
                                readonly property bool playing: root.playingSurah === surahNum

                                Rectangle {
                                    anchors.fill: parent
                                    radius: Theme.cornerRadiusS
                                    color: playing
                                           ? Theme.withAlpha(Theme.primary, 0.14)
                                           : surahRowMouse.containsMouse
                                             ? Theme.withAlpha(Theme.surfaceText, 0.06)
                                             : "transparent"
                                }

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: Theme.spacingS
                                    anchors.rightMargin: Theme.spacingS
                                    spacing: Theme.spacingS

                                    Rectangle {
                                        Layout.preferredWidth: 28
                                        Layout.preferredHeight: 28
                                        radius: 14
                                        color: playing
                                               ? Theme.withAlpha(Theme.primary, 0.2)
                                               : Theme.withAlpha(Theme.surfaceText, 0.06)

                                        StyledText {
                                            anchors.centerIn: parent
                                            text: surahNum
                                            font.pixelSize: Theme.fontSizeXSmall
                                            font.weight: Theme.fontWeightMedium
                                            color: playing ? Theme.primary : Theme.surfaceVariantText
                                        }
                                    }

                                    StyledText {
                                        Layout.fillWidth: true
                                        text: root.surahNames[index]
                                        font.pixelSize: Theme.fontSizeMedium
                                        elide: Text.ElideRight
                                        color: playing ? Theme.primary : Theme.surfaceText
                                    }

                                    DIcon {
                                        Layout.preferredWidth: Theme.iconSizeSmall
                                        Layout.preferredHeight: Theme.iconSizeSmall
                                        name: playing ? "stop_circle" : "play_circle"
                                        size: Theme.iconSizeSmall
                                        color: playing ? Theme.primary : Theme.surfaceVariantText
                                    }
                                }

                                MouseArea {
                                    id: surahRowMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: playing ? root.stopQuran()
                                                       : root.playSurah(root.selectedReciter, surahNum)
                                }
                            }
                        }
                    }
                }
            }
        }

        Item { width: 1; height: Theme.spacingM }
    }
}
