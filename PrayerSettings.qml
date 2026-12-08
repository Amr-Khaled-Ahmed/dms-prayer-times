import QtQuick
import QtQuick.Layouts
import Quickshell.Io
import qs.Common
import qs.Widgets
import qs.DCommon.Widgets
import qs.Modules.Plugins
import "."

PluginSettings {
    id: root
    pluginId: "prayerTimesEnhanced"

    // Resolved at runtime so the "test sound" action works on any install path.
    readonly property string pluginDir: Qt.resolvedUrl(".").toString().replace("file://", "")

    property string testStatus: ""
    property string desktopStatus: ""
    property bool resetArmed: false

    function resolveAthanPath(path) {
        if (path === "") return path
        if (path.startsWith("http://") || path.startsWith("https://") || path.startsWith("/"))
            return path
        return root.pluginDir + path
    }

    function testAthanSound(settingKey) {
        const key = settingKey || "athanSoundPath"
        const path = String(root.loadValue(key, "") || "").trim()
        if (path === "") {
            root.testStatus = key === "fajrAthanSoundPath"
                    ? "Add a Fajr Athan sound first, or leave it empty to use the main sound."
                    : "Add an Athan sound first."
            return
        }
        root.testStatus = "Playing…"
        if (PrayerCore.playerMissing) {
            root.testStatus = "No audio player found — install mpv, ffplay, or cvlc."
            return
        }
        const volume = Number(root.loadValue("athanVolume", 100))
        testPlayer.command = PrayerCore.playerCommandFor(
            root.resolveAthanPath(path),
            { volume: Number.isFinite(volume) ? volume : 100 })
        testPlayer.running = false
        testPlayer.running = true
    }

    function resetDefaults() {
        const defaults = {
            "use12H": false,
            "iconOnly": false,
            "showSeconds": false,
            "showImsak": true,
            "showSunrise": true,
            "autoLocation": false,
            "latitude": "",
            "longitude": "",
            "timeZoneOffset": "",
            "timeZoneName": "",
            "calcMethod": "egypt",
            "asrMethod": "standard",
            "hijriOffset": 0,
            "hijriAfterMaghrib": false,
            "imsakOffset": 10,
            "fajrOffset": 0,
            "sunriseOffset": 0,
            "dhuhrOffset": 0,
            "asrOffset": 0,
            "maghribOffset": 0,
            "ishaOffset": 0,
            "remindersEnabled": true,
            "notifyMinutes": 15,
            "criticalAtPrayer": true,
            "notifyFajr": true,
            "notifySunrise": true,
            "notifyDhuhr": true,
            "notifyAsr": true,
            "notifyMaghrib": true,
            "notifyIsha": true,
            "jumuahExtraReminder": false,
            "jumuahReminderMinutes": 30,
            "playAthanSound": false,
            "athanSoundPath": "",
            "fajrAthanSoundPath": "",
            "athanVolume": 100,
            "athanFajr": true,
            "athanSunrise": false,
            "athanDhuhr": true,
            "athanAsr": true,
            "athanMaghrib": true,
            "athanIsha": true,
            "resumeQuranAfterAthan": false,
            "quranEnabled": true,
            "showQuranInDash": true,
            "quranLastReciter": 0,
            "quranLastSurah": 0,
            "recentReciters": []
        }
        for (const key in defaults)
            root.saveValue(key, defaults[key])
        root.testStatus = "Settings restored to defaults."
    }

    Process {
        id: testPlayer
        running: false
        onExited: function(code) {
            if (code === 0)
                root.testStatus = "Test sound finished."
            else if (code === 127)
                root.testStatus = "No audio player found — install mpv, ffplay, or cvlc."
            else
                root.testStatus = "Couldn't play that sound. Check the path or URL."
        }
    }

    Timer {
        id: resetTimer
        interval: 5000
        onTriggered: root.resetArmed = false
    }

    component SectionHeader: RowLayout {
        id: header
        required property string title
        property string subtitle: ""
        property string iconName: "tune"

        width: parent ? parent.width : implicitWidth
        spacing: Theme.spacingM

        Rectangle {
            Layout.preferredWidth: 34
            Layout.preferredHeight: 34
            radius: Theme.cornerRadiusS
            color: Theme.withAlpha(Theme.primary, 0.12)

            DIcon {
                anchors.centerIn: parent
                name: header.iconName
                size: Theme.iconSizeSmall
                color: Theme.primary
            }
        }

        ColumnLayout {
            Layout.fillWidth: true
            spacing: 0

            StyledText {
                text: header.title
                font.pixelSize: Theme.fontSizeMedium
                font.weight: Theme.fontWeightBold
                color: Theme.surfaceText
            }

            StyledText {
                Layout.fillWidth: true
                visible: header.subtitle !== ""
                text: header.subtitle
                font.pixelSize: Theme.fontSizeSmall
                color: Theme.surfaceVariantText
                wrapMode: Text.WordWrap
            }
        }
    }

    component Divider: Rectangle {
        width: parent ? parent.width : 0
        height: 1
        color: Theme.withAlpha(Theme.surfaceText, 0.08)
    }

    // ── Intro ────────────────────────────────────────────────────────────────
    RowLayout {
        width: parent.width
        spacing: Theme.spacingM

        Rectangle {
            Layout.preferredWidth: 52
            Layout.preferredHeight: 52
            radius: Theme.cornerRadiusM
            color: Theme.withAlpha(Theme.primary, 0.14)

            DIcon {
                anchors.centerIn: parent
                name: "mosque"
                size: Theme.iconSizeLarge
                color: Theme.primary
            }
        }

        ColumnLayout {
            Layout.fillWidth: true
            spacing: 0

            StyledText {
                text: "Prayer Times Enhanced"
                font.pixelSize: Theme.fontSizeLarge
                font.weight: Theme.fontWeightBold
                color: Theme.surfaceText
            }

            StyledText {
                Layout.fillWidth: true
                text: "Daily prayer schedule, Athan reminders, and Quran recitations — calculated locally on your device."
                font.pixelSize: Theme.fontSizeSmall
                color: Theme.surfaceVariantText
                wrapMode: Text.WordWrap
            }
        }
    }

    // ── Display ──────────────────────────────────────────────────────────────
    DCard {
        id: displayCard
        width: parent.width
        height: displayContent.implicitHeight + displayCard.pad * 2
        pad: Theme.spacingL

        Column {
            id: displayContent
            width: parent.width
            spacing: Theme.spacingM

            SectionHeader {
                title: "Display"
                subtitle: "Choose how prayer information appears in the bar, popout, and dashboard."
                iconName: "tune"
            }

            ToggleSetting {
                settingKey: "use12H"
                label: "12-Hour Clock"
                description: "Show times as 1:30 PM instead of 13:30 across the widget and dashboard."
                defaultValue: false
            }

            Divider {}

            ToggleSetting {
                settingKey: "iconOnly"
                label: "Icon Only Mode"
                description: "Show only the prayer icon in the bar to save space."
                defaultValue: false
            }

            ToggleSetting {
                settingKey: "showSeconds"
                label: "Show Seconds in Countdown"
                description: "Include a live seconds value in the bar countdown."
                defaultValue: false
            }

            Divider {}

            ToggleSetting {
                settingKey: "showImsak"
                label: "Show Imsak"
                description: "Display Imsak (10 minutes before Fajr) in the schedule."
                defaultValue: true
            }

            ToggleSetting {
                settingKey: "showSunrise"
                label: "Show Sunrise"
                description: "Display Sunrise in the schedule."
                defaultValue: true
            }
        }
    }

    // ── Location ─────────────────────────────────────────────────────────────
    DCard {
        id: locationCard
        width: parent.width
        height: locationContent.implicitHeight + locationCard.pad * 2
        pad: Theme.spacingL

        Column {
            id: locationContent
            width: parent.width
            spacing: Theme.spacingM

            SectionHeader {
                title: "Location & Timezone"
                subtitle: "Prayer times are calculated offline from your coordinates."
                iconName: "location_on"
            }

            ToggleSetting {
                id: autoLocToggle
                settingKey: "autoLocation"
                label: "Auto Detect Location"
                description: "Resolve approximate coordinates via IP-based geolocation. Requires internet and reveals your public IP to ip-api.com. If this is off but no valid manual location is saved, the plugin falls back to this automatically."
                defaultValue: false
            }

            StyledText {
                width: parent.width
                visible: autoLocToggle.value
                text: "Manual coordinates are hidden while Auto Detect Location is on."
                font.pixelSize: Theme.fontSizeSmall
                color: Theme.surfaceVariantText
                wrapMode: Text.WordWrap
            }

            Column {
                width: parent.width
                spacing: Theme.spacingM
                visible: !autoLocToggle.value

                StyledText {
                    width: parent.width
                    text: "Enter your own coordinates. Nothing is pre-filled or shared. If these are empty or incomplete, automatic location is used instead."
                    font.pixelSize: Theme.fontSizeSmall
                    color: Theme.surfaceVariantText
                    wrapMode: Text.WordWrap
                }

                StringSetting {
                    settingKey: "latitude"
                    label: "Latitude"
                    placeholder: "e.g. 51.5074"
                    description: "Decimal degrees from -90 to 90. Positive = North, negative = South."
                    defaultValue: ""
                }

                StringSetting {
                    settingKey: "longitude"
                    label: "Longitude"
                    placeholder: "e.g. -0.1278"
                    description: "Decimal degrees from -180 to 180. Positive = East, negative = West."
                    defaultValue: ""
                }

                StringSetting {
                    settingKey: "timeZoneOffset"
                    label: "UTC Offset (Hours)"
                    placeholder: "e.g. 3 or -5.5"
                    description: "Offset from UTC in hours, from -14 to +14. Fractions such as -5.5 are supported."
                    defaultValue: ""
                }

                StringSetting {
                    settingKey: "timeZoneName"
                    label: "IANA Timezone (optional)"
                    placeholder: "e.g. Africa/Cairo"
                    description: "When set, this timezone name overrides the UTC offset for displayed times and handles daylight saving automatically."
                    defaultValue: ""
                }
            }
        }
    }

    // ── Calculation ──────────────────────────────────────────────────────────
    DCard {
        id: calculationCard
        width: parent.width
        height: calculationContent.implicitHeight + calculationCard.pad * 2
        pad: Theme.spacingL

        Column {
            id: calculationContent
            width: parent.width
            spacing: Theme.spacingM

            SectionHeader {
                title: "Calculation"
                subtitle: "Pick the convention used for Fajr, Isha, and Asr."
                iconName: "calculate"
            }

            SelectionSetting {
                settingKey: "calcMethod"
                label: "Calculation Method"
                description: "Different authorities use different twilight angles."
                defaultValue: "egypt"
                options: [
                    { label: "Egyptian General Authority", value: "egypt" },
                    { label: "Muslim World League", value: "mwl" },
                    { label: "Umm al-Qura (Makkah)", value: "makkah" },
                    { label: "University of Islamic Sciences, Karachi", value: "karachi" },
                    { label: "Islamic Society of North America (ISNA)", value: "isna" },
                    { label: "Institute of Geophysics, Tehran", value: "tehran" },
                    { label: "Shia Ithna-Ashari (Jafari)", value: "jafari" }
                ]
            }

            SelectionSetting {
                settingKey: "asrMethod"
                label: "Asr Calculation"
                description: "Standard (Shafi'i, Maliki, Hanbali) or Hanafi."
                defaultValue: "standard"
                options: [
                    { label: "Standard (Shafi'i, Maliki, Hanbali)", value: "standard" },
                    { label: "Hanafi", value: "hanafi" }
                ]
            }

            SliderSetting {
                settingKey: "hijriOffset"
                label: "Hijri Date Offset"
                description: "Shift the displayed Hijri date by up to two days to match your local moon sighting."
                defaultValue: 0
                minimum: -2
                maximum: 2
                unit: " days"
                leftIcon: "calendar_month"
            }

            ToggleSetting {
                settingKey: "hijriAfterMaghrib"
                label: "Advance Hijri Date After Maghrib"
                description: "Show tomorrow's Hijri date once Maghrib begins, matching the Islamic day."
                defaultValue: false
            }

            Divider {}

            SliderSetting {
                settingKey: "imsakOffset"
                label: "Imsak Offset"
                description: "Minutes before Fajr to show Imsak."
                defaultValue: 10
                minimum: 0
                maximum: 60
                unit: " min"
                leftIcon: "moon_stars"
            }

            Divider {}

            StyledText {
                width: parent.width
                text: "Per-prayer adjustments"
                font.pixelSize: Theme.fontSizeSmall
                font.weight: Theme.fontWeightBold
                color: Theme.surfaceText
            }

            SliderSetting {
                settingKey: "fajrOffset"
                label: "Fajr Offset"
                defaultValue: 0
                minimum: -60
                maximum: 60
                unit: " min"
                leftIcon: "bedtime"
            }

            SliderSetting {
                settingKey: "sunriseOffset"
                label: "Sunrise Offset"
                defaultValue: 0
                minimum: -60
                maximum: 60
                unit: " min"
                leftIcon: "wb_twilight"
            }

            SliderSetting {
                settingKey: "dhuhrOffset"
                label: "Dhuhr Offset"
                defaultValue: 0
                minimum: -60
                maximum: 60
                unit: " min"
                leftIcon: "wb_sunny"
            }

            SliderSetting {
                settingKey: "asrOffset"
                label: "Asr Offset"
                defaultValue: 0
                minimum: -60
                maximum: 60
                unit: " min"
                leftIcon: "light_mode"
            }

            SliderSetting {
                settingKey: "maghribOffset"
                label: "Maghrib Offset"
                defaultValue: 0
                minimum: -60
                maximum: 60
                unit: " min"
                leftIcon: "wb_twilight"
            }

            SliderSetting {
                settingKey: "ishaOffset"
                label: "Isha Offset"
                defaultValue: 0
                minimum: -60
                maximum: 60
                unit: " min"
                leftIcon: "bedtime"
            }
        }
    }

    // ── Notifications ────────────────────────────────────────────────────────
    DCard {
        id: notifyCard
        width: parent.width
        height: notifyContent.implicitHeight + notifyCard.pad * 2
        pad: Theme.spacingL

        Column {
            id: notifyContent
            width: parent.width
            spacing: Theme.spacingM

            SectionHeader {
                title: "Notifications"
                subtitle: "Get a desktop reminder before each prayer."
                iconName: "notifications_active"
            }

            ToggleSetting {
                settingKey: "remindersEnabled"
                label: "Prayer Reminders"
                description: "Send a notification when the reminder window opens and when the prayer begins."
                defaultValue: true
            }

            SliderSetting {
                settingKey: "notifyMinutes"
                label: "Reminder Lead Time"
                description: "How many minutes before prayer to send the reminder. Set to 0 to only notify at prayer time."
                defaultValue: 15
                minimum: 0
                maximum: 120
                unit: " min"
                leftIcon: "schedule"
            }

            ToggleSetting {
                settingKey: "criticalAtPrayer"
                label: "Critical Notification at Prayer Time"
                description: "Use a persistent critical notification when the prayer begins. Turn off for a normal notification."
                defaultValue: true
            }

            Divider {}

            StyledText {
                width: parent.width
                text: "Notify for"
                font.pixelSize: Theme.fontSizeSmall
                font.weight: Theme.fontWeightBold
                color: Theme.surfaceText
            }

            ToggleSetting {
                settingKey: "notifyFajr"
                label: "Fajr"
                defaultValue: true
            }

            ToggleSetting {
                settingKey: "notifySunrise"
                label: "Sunrise"
                defaultValue: true
            }

            ToggleSetting {
                settingKey: "notifyDhuhr"
                label: "Dhuhr"
                defaultValue: true
            }

            ToggleSetting {
                settingKey: "notifyAsr"
                label: "Asr"
                defaultValue: true
            }

            ToggleSetting {
                settingKey: "notifyMaghrib"
                label: "Maghrib"
                defaultValue: true
            }

            ToggleSetting {
                settingKey: "notifyIsha"
                label: "Isha"
                defaultValue: true
            }

            Divider {}

            ToggleSetting {
                settingKey: "jumuahExtraReminder"
                label: "Extra Jumu'ah Reminder"
                description: "On Fridays, send an additional reminder before Dhuhr."
                defaultValue: false
            }

            SliderSetting {
                settingKey: "jumuahReminderMinutes"
                label: "Jumu'ah Reminder Lead Time"
                defaultValue: 30
                minimum: 0
                maximum: 120
                unit: " min"
                leftIcon: "mosque"
            }
        }
    }

    // ── Athan ────────────────────────────────────────────────────────────────
    DCard {
        id: athanCard
        width: parent.width
        height: athanContent.implicitHeight + athanCard.pad * 2
        pad: Theme.spacingL

        Column {
            id: athanContent
            width: parent.width
            spacing: Theme.spacingM

            SectionHeader {
                title: "Athan (Call to Prayer)"
                subtitle: "Play an audio file the moment each prayer time starts."
                iconName: "volume_up"
            }

            ToggleSetting {
                settingKey: "playAthanSound"
                label: "Play Athan Sound"
                description: "Enable audio playback at the start of each prayer."
                defaultValue: false
            }

            StringSetting {
                settingKey: "athanSoundPath"
                label: "Athan Sound (file path or URL)"
                placeholder: "assets/athan.mp3"
                description: "A local .mp3/.ogg/.wav path, a direct http(s) link, or a filename inside this plugin's assets/ folder."
                defaultValue: ""
            }

            StringSetting {
                settingKey: "fajrAthanSoundPath"
                label: "Fajr Athan Sound (optional)"
                placeholder: "assets/fajr-athan.mp3"
                description: "Use a different sound for Fajr. Leave empty to use the main Athan sound."
                defaultValue: ""
            }

            SliderSetting {
                settingKey: "athanVolume"
                label: "Athan Volume"
                defaultValue: 100
                minimum: 0
                maximum: 100
                unit: "%"
                leftIcon: "volume_up"
            }

            Divider {}

            StyledText {
                width: parent.width
                text: "Play Athan for"
                font.pixelSize: Theme.fontSizeSmall
                font.weight: Theme.fontWeightBold
                color: Theme.surfaceText
            }

            ToggleSetting {
                settingKey: "athanFajr"
                label: "Fajr"
                defaultValue: true
            }

            ToggleSetting {
                settingKey: "athanSunrise"
                label: "Sunrise"
                defaultValue: false
            }

            ToggleSetting {
                settingKey: "athanDhuhr"
                label: "Dhuhr"
                defaultValue: true
            }

            ToggleSetting {
                settingKey: "athanAsr"
                label: "Asr"
                defaultValue: true
            }

            ToggleSetting {
                settingKey: "athanMaghrib"
                label: "Maghrib"
                defaultValue: true
            }

            ToggleSetting {
                settingKey: "athanIsha"
                label: "Isha"
                defaultValue: true
            }

            Divider {}

            ToggleSetting {
                settingKey: "resumeQuranAfterAthan"
                label: "Resume Quran After Athan"
                description: "If a surah was playing when the Athan started, resume it afterwards."
                defaultValue: false
            }

            RowLayout {
                width: parent.width
                spacing: Theme.spacingM

                DButton {
                    text: "Test Sound"
                    iconName: "play_arrow"
                    variant: "tonal"
                    buttonHeight: Theme.buttonHeightXS
                    onClicked: root.testAthanSound()
                }

                DButton {
                    text: "Test Fajr"
                    iconName: "play_arrow"
                    variant: "tonal"
                    buttonHeight: Theme.buttonHeightXS
                    onClicked: root.testAthanSound("fajrAthanSoundPath")
                }

                StyledText {
                    Layout.fillWidth: true
                    text: root.testStatus
                    font.pixelSize: Theme.fontSizeSmall
                    color: root.testStatus.indexOf("Couldn't") === 0
                           || root.testStatus.indexOf("No audio") === 0
                           ? Theme.error : Theme.surfaceVariantText
                    wrapMode: Text.WordWrap
                }
            }

            StyledText {
                width: parent.width
                text: "Playback requires mpv, ffplay, or cvlc. Relative paths resolve from the plugin folder."
                font.pixelSize: Theme.fontSizeXSmall
                color: Theme.surfaceVariantText
                wrapMode: Text.WordWrap
            }
        }
    }

    // ── Quran ────────────────────────────────────────────────────────────────
    DCard {
        id: quranCard
        width: parent.width
        height: quranContent.implicitHeight + quranCard.pad * 2
        pad: Theme.spacingL

        Column {
            id: quranContent
            width: parent.width
            spacing: Theme.spacingM

            SectionHeader {
                title: "Quran Recitations"
                subtitle: "Browse reciters and stream any surah from the popout or dashboard."
                iconName: "menu_book"
            }

            ToggleSetting {
                settingKey: "quranEnabled"
                label: "Show Quran Tab in Popout"
                description: "Adds a Quran tab to the widget popout to browse reciters and play any surah."
                defaultValue: true
            }

            ToggleSetting {
                settingKey: "showQuranInDash"
                label: "Show Quran Section in Dashboard"
                description: "Show the reciter browser and surah list in the Prayer Times dashboard tab."
                defaultValue: true
            }

            StyledText {
                width: parent.width
                text: "Reciter metadata and audio are provided by mp3quran.net."
                font.pixelSize: Theme.fontSizeXSmall
                color: Theme.surfaceVariantText
                wrapMode: Text.WordWrap
            }
        }
    }

    // ── Desktop Widget ───────────────────────────────────────────────────────
    DCard {
        id: desktopCard
        width: parent.width
        height: desktopContent.implicitHeight + desktopCard.pad * 2
        pad: Theme.spacingL

        Column {
            id: desktopContent
            width: parent.width
            spacing: Theme.spacingM

            SectionHeader {
                title: "Desktop Widget"
                subtitle: "Place prayer times directly on the desktop."
                iconName: "widgets"
            }

            StyledText {
                width: parent.width
                text: "Adds a compact prayer countdown card to the desktop. You can add more than one instance and move or resize each from the desktop editor."
                font.pixelSize: Theme.fontSizeSmall
                color: Theme.surfaceVariantText
                wrapMode: Text.WordWrap
            }

            RowLayout {
                width: parent.width
                spacing: Theme.spacingM

                DButton {
                    text: "Add Desktop Widget"
                    iconName: "add"
                    variant: "filled"
                    buttonHeight: Theme.buttonHeightXS
                    onClicked: {
                        SettingsData.createDesktopWidgetInstance(
                            root.pluginId, "Prayer Times", {}, "desktopWidgetInstances")
                        root.desktopStatus = "Desktop widget added. Open the desktop editor to position it."
                    }
                }

                StyledText {
                    Layout.fillWidth: true
                    text: root.desktopStatus
                    font.pixelSize: Theme.fontSizeSmall
                    color: Theme.tertiary
                    wrapMode: Text.WordWrap
                }
            }
        }
    }

    // ── Reset ────────────────────────────────────────────────────────────────
    DCard {
        id: resetCard
        width: parent.width
        height: resetContent.implicitHeight + resetCard.pad * 2
        pad: Theme.spacingL

        Column {
            id: resetContent
            width: parent.width
            spacing: Theme.spacingM

            SectionHeader {
                title: "Reset"
                subtitle: "Restore every setting on this page to its default value."
                iconName: "restart_alt"
            }

            DButton {
                text: root.resetArmed ? "Tap again to confirm reset" : "Restore Defaults"
                iconName: "restore"
                variant: root.resetArmed ? "filled" : "outlined"
                danger: root.resetArmed
                buttonHeight: Theme.buttonHeightXS
                onClicked: {
                    if (!root.resetArmed) {
                        root.resetArmed = true
                        resetTimer.restart()
                        return
                    }
                    root.resetArmed = false
                    root.resetDefaults()
                }
            }
        }
    }
}
