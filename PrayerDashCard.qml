// PrayerDashCard.qml — Prayer Times Enhanced overview card for the Dashboard.
// Shows the current prayer period and countdown by reading the shared cache.

import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.Common
import qs.DCommon.Widgets
import qs.Modules.Plugins
import qs.Modules.DDash
import qs.Modules.DDash.Overview
import "."

DashCardComponent {
    id: root

    readonly property var storedDashOptions: DashRegistry.storedOptions(entryId)
    readonly property bool use12H: storedDashOptions.use12H !== undefined
                                   ? (options.use12H ?? false)
                                   : (pluginData.use12H ?? false)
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

    property string fajr: ""
    property string dhuhr: ""
    property string asr: ""
    property string maghrib: ""
    property string isha: ""
    property string currName: ""
    property string nextName: ""
    property string nextTime: ""
    property string prevTime: ""
    property int nextTimeSec: 0
    property int nextTotalSecs: 0
    property real periodProgress: 0
    property string dateHijr: ""
    property string hijriNext: ""
    property string tomorrowFajr: ""
    property bool cacheStale: false
    property bool fetching: false
    property bool isRefreshOwner: false
    property string ownerToken: "dashcard-" + Math.random().toString(36).slice(2)
    property int _retryMinutes: 5

    readonly property bool hasData: fajr !== "" && dhuhr !== "" && asr !== "" && maghrib !== "" && isha !== ""
    readonly property bool isFriday: PrayerCore.isFriday(clock.date)
    readonly property string displayNextName: nextName === "Dhuhr" && isFriday ? "Jumu'ah" : nextName
    readonly property string displayCurrName: currName === "Dhuhr" && isFriday ? "Jumu'ah" : currName
    readonly property string displayHijri: {
        if (hijriAfterMaghrib && maghrib !== ""
                && Qt.formatTime(clock.date, "HH:mm") >= maghrib && hijriNext !== "")
            return hijriNext
        return dateHijr
    }

    readonly property real notifyMinutes: {
        const raw = pluginData.notifyMinutes
        if (raw === undefined || raw === null || String(raw).trim() === "") return 15
        const value = Number(raw)
        return Number.isFinite(value) ? value : 15
    }
    property int notifyThresholdSec: notifyMinutes * 60
    readonly property bool isUrgent: nextTotalSecs > 0 && nextTotalSecs <= notifyThresholdSec

    readonly property string pluginDir: {
        let u = Qt.resolvedUrl(".").toString()
        return u.replace("file://", "")
    }
    readonly property string cacheDir: Paths.strip(Paths.cache) + "/prayerTimesEnhanced"
    readonly property string cachePath: cacheDir + "/cache.json"

    tone: options.tone ?? "primary"
    clickable: true

    Process {
        id: pyRunner
        onExited: function(code) {
            root.fetching = false
            if (code === 0) {
                retryTimer.stop()
                root._retryMinutes = 5
                cacheView.reload()
            } else if (root.isRefreshOwner) {
                root.scheduleRetry()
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
                if (parsed.ok) root.applyCache(parsed)
            } catch(e) {}
        }
    }

    Connections {
        target: root.pluginService
        enabled: root.pluginService !== null

        function onGlobalVarChanged(pluginId, name, value) {
            if (pluginId !== root.pluginId) return
            if (name === "refreshRequest" && root.isRefreshOwner)
                root.doFetch()
        }
    }

    Connections {
        target: root
        function onPluginServiceChanged() {
            if (root.pluginService) root.claimRefreshOwner()
        }
    }

    SystemClock {
        id: clock
        enabled: root.live
        precision: SystemClock.Minutes
        onDateChanged: {
            if (root.nextTimeSec > 0) root.updateCountdown()
            if (root.isRefreshOwner) root.doFetch()
        }
    }

    Timer {
        interval: 3600000
        repeat: true
        running: root.live && root.isRefreshOwner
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
        Qt.callLater(root.claimRefreshOwner)
    }

    Component.onDestruction: {
        PrayerCore.releaseOwner(root.pluginId, "refreshOwner", root.ownerToken)
    }

    onPluginDataChanged: Qt.callLater(function() {
        if (root.isRefreshOwner) root.doFetch()
    })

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

    function fetch() {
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
        const manualOk = PrayerCore.hasUsableManualLocation(
                pluginData.latitude, pluginData.longitude,
                pluginData.timeZoneName, pluginData.timeZoneOffset)
        const useAuto = loc || !manualOk
        retryTimer.stop()
        root._retryMinutes = 5
        root.fetching = true
        const args = ["python3", root.pluginDir + "get_times.py", root.cachePath]
        if (useAuto) args.push("auto")
        else args.push("manual", String(latitude), String(longitude), String(safeOffset))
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
        root.dateHijr = parsed.dateHijr
        root.hijriNext = parsed.dateHijrNext
        root.tomorrowFajr = parsed.tomorrowFajr
        root.cacheStale = parsed.stale
        root.refreshPeriod(Qt.formatTime(clock.date, "HH:mm"))
        root.updateCountdown()
    }

    function currentTimes() {
        return {
            fajr: root.fajr, sunrise: "", dhuhr: root.dhuhr,
            asr: root.asr, maghrib: root.maghrib, isha: root.isha, imsak: ""
        }
    }

    function formatTime(value) { return PrayerCore.formatTime(value, root.use12H) }
    function formatCountdown(secs) { return PrayerCore.formatCountdown(secs, false) }
    function getPrayerIcon(name) { return PrayerCore.getPrayerIcon(name) }

    function refreshPeriod(now) {
        if (!root.hasData) return false
        const period = PrayerCore.determinePeriod(now, root.currentTimes(), root.tomorrowFajr)
        root.nextTimeSec = PrayerCore.timeToMin(period.nextTime) * 60
        root.currName = period.currName
        root.prevTime = period.prevTime
        root.nextName = period.nextName
        root.nextTime = period.nextTime
        return true
    }

    function updateProgress() {
        if (!root.hasData || root.prevTime === "" || root.nextTimeSec <= 0) {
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
        const d = clock.date
        const nowSec = d.getHours() * 3600 + d.getMinutes() * 60 + d.getSeconds()
        let diff = root.nextTimeSec - nowSec
        if (root.nextTimeSec > 0 && diff <= 0) {
            if (root.refreshPeriod(Qt.formatTime(d, "HH:mm")))
                diff = root.nextTimeSec - nowSec
        }
        if (diff < 0) diff += 86400
        root.nextTotalSecs = Math.max(0, diff)
        root.updateProgress()
    }

    Item {
        anchors.fill: parent

        RowLayout {
            id: topRow
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            spacing: Theme.spacingS

            Rectangle {
                Layout.alignment: Qt.AlignVCenter
                Layout.preferredWidth: Theme.iconSizeLarge
                Layout.preferredHeight: Theme.iconSizeLarge
                radius: width / 2
                color: Theme.withAlpha(root.contentColor, 0.12)

                DIcon {
                    anchors.centerIn: parent
                    name: root.getPrayerIcon(root.nextName)
                    size: Theme.iconSize
                    color: root.isUrgent ? Theme.error : root.accentColor
                }
            }

            Column {
                Layout.fillWidth: true
                Layout.alignment: Qt.AlignVCenter
                spacing: 0

                StyledText {
                    text: root.nextName !== "" ? "Next prayer" : "Prayer times"
                    font.pixelSize: Theme.fontSizeSmall
                    color: root.mutedColor
                }

                StyledText {
                    text: root.nextName !== ""
                          ? root.displayNextName
                          : (root.hasData ? "—" : "Not set")
                    font.pixelSize: Theme.fontSizeLarge
                    font.weight: Theme.fontWeightBold
                    color: root.contentColor
                }
            }

            Column {
                Layout.alignment: Qt.AlignVCenter
                spacing: 0

                StyledText {
                    Layout.maximumWidth: 100
                    text: root.cacheStale ? "Outdated" : root.displayHijri
                    font.pixelSize: Theme.fontSizeXSmall
                    color: root.cacheStale ? Theme.tertiary : root.mutedColor
                    elide: Text.ElideRight
                    horizontalAlignment: Text.AlignRight
                }

                StyledText {
                    visible: root.cacheStale
                    text: "saved"
                    font.pixelSize: Theme.fontSizeXSmall
                    color: root.mutedColor
                    horizontalAlignment: Text.AlignRight
                }
            }
        }

        DRingGauge {
            id: progressRing
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.verticalCenter: parent.verticalCenter
            width: Math.min(parent.width, parent.height - topRow.height - bottomRow.height - Theme.spacingL)
            height: width
            value: root.hasData ? root.periodProgress : 0
            strokeWidth: Theme.spacingXS
            startAngle: -90
            ringColor: root.isUrgent ? Theme.error : root.accentColor
            trackColor: Theme.withAlpha(root.contentColor, 0.16)
            animated: true

            Column {
                anchors.centerIn: parent
                spacing: 0

                NumericText {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: root.hasData ? root.formatCountdown(root.nextTotalSecs) : "—"
                    font.pixelSize: progressRing.width >= 92 ? Theme.fontSizeXLarge : Theme.fontSizeLarge
                    font.weight: Theme.fontWeightBold
                    color: root.isUrgent ? Theme.error : root.contentColor
                }

                StyledText {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: root.hasData ? root.displayNextName : "Open settings"
                    font.pixelSize: Theme.fontSizeXSmall
                    color: root.mutedColor
                }
            }
        }

        RowLayout {
            id: bottomRow
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            spacing: Theme.spacingS

            StyledText {
                text: root.hasData ? ("at " + root.formatTime(root.nextTime)) : ""
                font.pixelSize: Theme.fontSizeSmall
                font.weight: Theme.fontWeightMedium
                color: root.contentColor
            }

            Item { Layout.fillWidth: true }

            StyledText {
                Layout.maximumWidth: parent.width / 2
                text: root.hasData && root.displayCurrName !== ""
                      ? (root.displayCurrName + " now") : ""
                font.pixelSize: Theme.fontSizeXSmall
                color: root.mutedColor
                elide: Text.ElideRight
                horizontalAlignment: Text.AlignRight
            }
        }
    }
}
