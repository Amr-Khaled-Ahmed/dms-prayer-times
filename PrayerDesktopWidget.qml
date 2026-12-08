// PrayerDesktopWidget.qml — Prayer Times Enhanced desktop widget.
// Shows the current prayer period and countdown from the shared cache.

import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.Common
import qs.DCommon.Widgets
import qs.Modules.Plugins
import "."

DesktopPluginComponent {
    id: root

    minWidth: 180
    minHeight: 140

    property int settingsVersion: 0
    readonly property var settings: {
        settingsVersion
        return SettingsData.getPluginSettingsForPlugin(pluginId)
    }

    readonly property bool use12H: settings.use12H ?? false
    readonly property bool showHijri: instanceConfig.showHijri ?? true
    readonly property bool showQibla: instanceConfig.showQibla ?? false
    readonly property bool hijriAfterMaghrib: settings.hijriAfterMaghrib ?? false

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
    property int qibla: -1
    property bool cacheStale: false
    property bool isRefreshOwner: false
    property string ownerToken: "desktop-" + Math.random().toString(36).slice(2)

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
    readonly property color contentColor: Theme.surfaceText
    readonly property color mutedColor: Theme.surfaceVariantText
    readonly property color accentColor: Theme.primary

    readonly property string pluginDir: Qt.resolvedUrl(".").toString().replace("file://", "")
    readonly property string cacheDir: Paths.strip(Paths.cache) + "/prayerTimesEnhanced"
    readonly property string cachePath: cacheDir + "/cache.json"

    Connections {
        target: root.pluginService
        enabled: root.pluginService !== null

        function onPluginDataChanged(changedPluginId) {
            if (changedPluginId === root.pluginId) {
                root.settingsVersion++
                if (root.isRefreshOwner) root.doFetch()
            }
        }

        function onGlobalVarChanged(changedPluginId, name, value) {
            if (changedPluginId !== root.pluginId) return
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

    Process {
        id: pyRunner
        onExited: function(code) {
            if (code === 0) cacheView.reload()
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

    SystemClock {
        id: clock
        precision: SystemClock.Minutes
        onDateChanged: {
            if (root.nextTimeSec > 0) root.updateCountdown()
            if (root.isRefreshOwner) root.doFetch()
        }
    }

    Component.onCompleted: {
        Paths.mkdir(root.cacheDir)
        cacheView.reload()
        Qt.callLater(root.claimRefreshOwner)
    }

    Component.onDestruction: {
        PrayerCore.releaseOwner(root.pluginId, "refreshOwner", root.ownerToken)
    }

    function claimRefreshOwner() {
        if (!root.pluginService) return
        if (PrayerCore.claimOwner(root.pluginId, "refreshOwner", root.ownerToken)) {
            root.isRefreshOwner = true
            Qt.callLater(root.doFetch)
        }
    }

    function doFetch() {
        const loc = settings.autoLocation === true
        const latitude = Number(settings.latitude)
        const longitude = Number(settings.longitude)
        const offset = Number(settings.timeZoneOffset)
        const safeOffset = Number.isFinite(offset) ? offset : 0
        const manualOk = PrayerCore.hasUsableManualLocation(
                settings.latitude, settings.longitude,
                settings.timeZoneName, settings.timeZoneOffset)
        const useAuto = loc || !manualOk
        const args = ["python3", root.pluginDir + "get_times.py", root.cachePath]
        if (useAuto) args.push("auto")
        else args.push("manual", String(latitude), String(longitude), String(safeOffset))
        args.push("--method", settings.calcMethod ?? "egypt")
        args.push("--asr", settings.asrMethod ?? "standard")
        args.push("--hijri-offset", String(Number(settings.hijriOffset) || 0))
        args.push("--imsak-offset", String(Number(settings.imsakOffset) || 10))
        const tz = String(settings.timeZoneName ?? "")
        if (tz !== "") args.push("--timezone", tz)
        const offsets = {
            fajr: Number(settings.fajrOffset) || 0,
            sunrise: Number(settings.sunriseOffset) || 0,
            dhuhr: Number(settings.dhuhrOffset) || 0,
            asr: Number(settings.asrOffset) || 0,
            maghrib: Number(settings.maghribOffset) || 0,
            isha: Number(settings.ishaOffset) || 0
        }
        for (const key in offsets) {
            if (offsets[key] !== 0)
                args.push("--" + key + "-offset", String(offsets[key]))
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
        root.qibla = parsed.qibla
        if (root.qibla < 0) {
            const lat = Number(settings.latitude)
            const lon = Number(settings.longitude)
            if (Number.isFinite(lat) && Number.isFinite(lon))
                root.qibla = PrayerCore.qiblaBearing(lat, lon)
        }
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

    Rectangle {
        anchors.fill: parent
        radius: Theme.cornerRadius
        color: Theme.hostSurface

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: Theme.spacingM
            spacing: Theme.spacingXS

            RowLayout {
                Layout.fillWidth: true
                spacing: Theme.spacingS

                Rectangle {
                    Layout.preferredWidth: Theme.iconSizeLarge
                    Layout.preferredHeight: Theme.iconSizeLarge
                    radius: width / 2
                    color: Theme.withAlpha(root.accentColor, 0.14)

                    DIcon {
                        anchors.centerIn: parent
                        name: root.nextName !== "" ? PrayerCore.getPrayerIcon(root.nextName) : "mosque"
                        size: Theme.iconSize
                        color: root.accentColor
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 0

                    Text {
                        Layout.fillWidth: true
                        text: root.nextName !== "" ? "Next prayer" : "Prayer times"
                        font.pixelSize: Theme.fontSizeXSmall
                        color: root.mutedColor
                        elide: Text.ElideRight
                    }

                    Text {
                        Layout.fillWidth: true
                        text: root.nextName !== "" ? root.displayNextName : "Not set"
                        font.pixelSize: Theme.fontSizeMedium
                        font.weight: Theme.fontWeightBold
                        color: root.contentColor
                        elide: Text.ElideRight
                    }
                }

                Text {
                    visible: root.showHijri
                    Layout.maximumWidth: 110
                    text: root.cacheStale ? "Outdated" : root.displayHijri
                    font.pixelSize: Theme.fontSizeXSmall
                    color: root.cacheStale ? Theme.tertiary : root.mutedColor
                    elide: Text.ElideRight
                    horizontalAlignment: Text.AlignRight
                }
            }

            Item { Layout.fillHeight: true }

            Text {
                Layout.alignment: Qt.AlignHCenter
                text: root.hasData ? root.formatCountdown(root.nextTotalSecs) : "—"
                font.pixelSize: Math.min(root.width * 0.22, Theme.fontSizeXXLarge)
                font.weight: Theme.fontWeightBold
                font.family: "monospace"
                color: root.contentColor
            }

            Text {
                Layout.alignment: Qt.AlignHCenter
                text: root.hasData ? root.displayNextName : "Set your location"
                font.pixelSize: Theme.fontSizeXSmall
                color: root.mutedColor
            }

            Item { Layout.fillHeight: true }

            RowLayout {
                Layout.fillWidth: true
                spacing: Theme.spacingS

                Text {
                    text: root.hasData ? ("at " + root.formatTime(root.nextTime)) : ""
                    font.pixelSize: Theme.fontSizeXSmall
                    color: root.mutedColor
                }

                Item { Layout.fillWidth: true }

                Text {
                    visible: root.showQibla && root.qibla >= 0
                    text: root.qibla >= 0
                          ? "Qibla " + root.qibla + "° " + PrayerCore.compassLabel(root.qibla)
                          : ""
                    font.pixelSize: Theme.fontSizeXSmall
                    color: root.mutedColor
                }

                Text {
                    visible: !root.showQibla
                    text: root.hasData && root.displayCurrName !== ""
                          ? (root.displayCurrName + " now") : ""
                    font.pixelSize: Theme.fontSizeXSmall
                    color: root.mutedColor
                }
            }
        }
    }
}
