# Prayer Times Enhanced Plugin for Dank Material Shell (DMS)

[![DMS](https://img.shields.io/badge/DMS-%E2%89%A52.0.0-6750A4)](https://github.com/AvengeMedia/DankMaterialShell)
[![Platform](https://img.shields.io/badge/platform-Wayland-4A90D9)](https://wayland.freedesktop.org/)
[![Python](https://img.shields.io/badge/python-3-3776AB?logo=python&logoColor=white)](https://www.python.org/)
[![Repository](https://img.shields.io/badge/GitHub-dms--prayer--times-181717?logo=github)](https://github.com/Amr-Khaled-Ahmed/dms-prayer-times)

An offline-first Islamic prayer times plugin for [Dank Material Shell](https://github.com/AvengeMedia/DankMaterialShell). It adds a live Dankbar widget, a full Prayer Times Dashboard tab and card, a desktop widget, automated Athan audio alerts at prayer times, and an integrated Quran recitation browser/player.

Prayer Times Enhanced is a feature-extended fork of the original [Prayer Times](https://github.com/muadzmo/prayertimes) plugin by **muadz**, adding offline calculation, a Dashboard tab and card, and an integrated Quran player.

Prayer times are calculated locally on your machine. Manual coordinates work without an internet connection, and no location or credentials are hardcoded in the source.

---

## Preview

![Prayer Times Dashboard tab](assets/prayer-times-dashboard.png)

> **Screenshot placeholder:** additional Dankbar and popout previews can be added here as `assets/prayer-times-bar.png` and `assets/prayer-times-popout.png`.

---

## Overview

**Prayer Times Enhanced** is a composite DMS plugin (Dankbar widget + Dashboard tab + Dashboard card + desktop widget) that keeps the next prayer visible at a glance and provides a complete daily schedule when you need more detail.

- Prayer times are calculated locally with the [`salat`](https://pypi.org/project/salat/) Python library. The default is the **Egyptian General Authority** method with standard Asr; seven calculation methods and both standard/Hanafi Asr are available in settings.
- The Hijri date is calculated offline using the Kuwaiti algorithm.
- The bar widget shows the current/next prayer and a live countdown.
- The Dashboard tab shows the daily schedule, next-prayer countdown, qibla bearing, and an optional Quran section.
- The desktop widget can be placed, moved, and resized directly on the desktop background.
- All surfaces share one cache and one refresh owner, so the calculator never runs several times at once.
- Notifications and Athan playback can be enabled independently.
- Quran recitations are browsed and streamed from the public [mp3quran.net API](https://www.mp3quran.net/ar/api); the reciter list is cached locally. Audio streams are fetched over HTTP.

---

## Features

### Dankbar Widget

- Current or next prayer name with a live countdown directly in the top bar.
- Circular progress ring around the prayer icon showing how far you are through the current period.
- Popout schedule covering Imsak (10 minutes before Fajr), Fajr, Sunrise, Dhuhr, Asr, Maghrib, and Isha.
- Hijri and Gregorian date display, with an optional Hijri-day rollover after Maghrib.
- Clear outdated-cache notice instead of silently showing yesterday's times.
- Optional icon-only mode and optional seconds in the countdown.
- Optional pre-prayer reminders and prayer-time desktop notifications.
- Optional Athan playback from a local audio file or direct URL, with separate Fajr audio, volume control, and test buttons in settings.
- Play, pause, skip, and stop Quran recitations from the popout.

### Dashboard Tab & Card

- Dedicated **Prayer Times Enhanced** Dashboard tab registered as `plugin_prayerTimesEnhanced`.
- Full interactive daily schedule with the next prayer highlighted.
- A horizontal prayer-flow timeline that shows where you are in the day at a glance.
- Dashboard overview card showing the current period and countdown; clicking it opens the Prayer Times Enhanced tab.
- Responsive layout that works in the regular Dashboard and in Island mode on supported DMS builds.
- Keyboard-friendly navigation and a manual refresh action.
- Clear empty states when coordinates have not been configured yet.

### Desktop Widget

- Compact prayer countdown card for the desktop background.
- Added from **Settings → Plugins → Prayer Times Enhanced → Desktop Widget → Add Desktop Widget**.
- Shows the next prayer, countdown, prayer time, Hijri date, and an optional qibla bearing.
- Move and resize it with the normal DMS desktop editor; each instance is independent.

### Quran Recitation Browser & Player

- Browse reciters and riwayah variants from mp3quran.net.
- Searchable reciter picker in both the widget popout and the Dashboard tab.
- Stream any surah through the first available local player: `mpv`, `ffplay`, or `cvlc`.
- Pause/resume (mpv only), previous/next surah, auto-advance, and coordinated playback across every surface.
- Reciter list is cached under `~/.cache/dms/prayerTimesEnhanced/reciters.json` and can be refreshed on demand.
- The Quran section can be hidden entirely from the Dashboard tab.

### Customizable Settings

Configure everything from **Settings → Plugins → Prayer Times Enhanced** and the Dashboard plugin options:

| Setting | Description | Default |
|---|---|---|
| 12-Hour Clock | Display times as 1:30 PM instead of 13:30 everywhere | Off |
| Icon Only Mode | Show only the prayer icon in the bar | Off |
| Show Seconds in Countdown | Show seconds in the bar countdown | Off |
| Show Imsak | Display Imsak (10 minutes before Fajr) in schedules | On |
| Show Sunrise | Display Sunrise in schedules | On |
| Auto Detect Location | Resolve approximate coordinates via IP-based geolocation. Also used as a fallback when no valid manual location is saved | Off |
| Latitude | Manual latitude in decimal degrees (-90 to 90) | Empty |
| Longitude | Manual longitude in decimal degrees (-180 to 180) | Empty |
| UTC Offset | Manual UTC offset in hours (-14 to +14, fractional supported) | Empty |
| IANA Timezone | Optional zone name such as `Africa/Cairo`; overrides the numeric offset and handles DST | Empty |
| Calculation Method | Egyptian, Muslim World League, Umm al-Qura, Karachi, ISNA, Tehran, or Jafari | Egyptian |
| Asr Calculation | Standard (Shafi'i, Maliki, Hanbali) or Hanafi | Standard |
| Hijri Date Offset | Shift the displayed Hijri date by -2 to +2 days | 0 |
| Advance Hijri After Maghrib | Show tomorrow's Hijri date once Maghrib begins | Off |
| Imsak Offset | Minutes before Fajr to show Imsak (0–60) | 10 |
| Per-Prayer Offsets | Adjust Fajr, Sunrise, Dhuhr, Asr, Maghrib, or Isha by -60 to +60 minutes | 0 |
| Prayer Reminders | Send a reminder before each prayer and at prayer time | On |
| Reminder Lead Time | Minutes before prayer to send the reminder (0–120) | 15 |
| Critical at Prayer Time | Use a persistent critical notification at prayer time | On |
| Notify Per Prayer | Enable or disable reminders for Fajr, Sunrise, Dhuhr, Asr, Maghrib, and Isha | On |
| Jumu'ah Reminder | Extra Friday reminder before Dhuhr, with its own lead time | Off |
| Play Athan Sound | Play an audio file when each prayer time starts | Off |
| Athan Sound | Local `.mp3`/`.ogg`/`.wav` path, direct `http(s)` URL, or a file under `assets/` | Empty |
| Fajr Athan Sound | Optional separate Fajr recording; falls back to the main Athan sound | Empty |
| Athan Volume | Playback volume from 0–100% | 100% |
| Play Athan For | Enable or disable Athan per prayer | Fajr–Isha on |
| Resume Quran After Athan | Resume a surah that was playing when the Athan started | Off |
| Show Quran Tab in Popout | Add the Quran browser/player tab to the widget popout | On |
| Show Quran Section in Dashboard | Show the reciter browser and surah list in the Dashboard tab | On |
| Desktop Widget | Add a prayer countdown card to the desktop | — |

> Manual location fields are blank on a fresh install. If they are empty or incomplete, the plugin falls back to automatic IP-based detection and retries when the cache is stale, so it works out of the box. For fully offline operation, set latitude, longitude, and a UTC offset or IANA timezone. The Athan card includes **Test Sound** and **Test Fajr** buttons so you can verify playback before prayer time.

---

## Installation

### Requirements

- Dank Material Shell **>= 2.0.0** (required for the DCommon and Dashboard APIs used here)
- Python 3
- `salat` Python library
- `hijri-converter` (optional; required for exact Umm al-Qura Isha times during Ramadan)
- Dank Material Shell notifications via the built-in `dms notify` command
- One of `mpv`, `ffplay` (from `ffmpeg`), or `cvlc` (from VLC) for Athan and Quran audio
- Internet access only for auto-location, reciter-list fetching, and audio streaming

Install the Python dependency and an audio player:

```bash
pip install salat

# Optional: exact Umm al-Qura Ramadan times
pip install hijri-converter

# Arch Linux
sudo pacman -S mpv

# Debian / Ubuntu
sudo apt install mpv
```

### Install the plugin

Clone the repository and link it into the DMS plugin directory:

```bash
git clone https://github.com/Amr-Khaled-Ahmed/dms-prayer-times.git
mkdir -p ~/.config/DankMaterialShell/plugins

ln -s "$PWD/dms-prayer-times" \
  ~/.config/DankMaterialShell/plugins/prayerTimes
```

Or copy the directory instead of symlinking:

```bash
cp -r dms-prayer-times ~/.config/DankMaterialShell/plugins/prayerTimes
```

> On installations that use the legacy `~/.config/dms` path, `~/.config/dms/plugins/` is typically a symlink to `~/.config/DankMaterialShell/plugins/`. Either location works as long as it resolves to the active DMS configuration directory.

### Enable in DMS

1. Open **Settings → Plugins**.
2. Click **Scan for Plugins**.
3. Enable **Prayer Times Enhanced**.
4. Open **Settings → DankBar → Add Widget → Prayer Times Enhanced**.
5. Open the DMS Dashboard and add the **Prayer Times Enhanced** card from the editor if desired.
6. To add a desktop widget, open **Settings → Plugins → Prayer Times Enhanced → Desktop Widget → Add Desktop Widget**, then position it from the desktop editor.

To open the Dashboard tab from a keybind:

```lua
hl.bind(
    "SUPER + P",
    hl.dsp.exec_cmd("dms ipc call dash open plugin_prayerTimesEnhanced"),
    { description = "Prayer Times Enhanced dashboard" }
)
```

---

## How It Works

1. On startup, on location or calculation changes, at midnight, and hourly, one elected surface runs `get_times.py`.
2. In **manual** mode it uses your saved latitude, longitude, and UTC offset (or IANA timezone) and calculates offline. If no valid manual location is saved, it automatically falls back to auto detection.
3. In **auto** mode it resolves approximate coordinates through `ip-api.com`, then calculates locally. The last successful location is cached for 30 days so auto mode keeps working offline.
4. The selected calculation method, Asr convention, Hijri offset, Imsak offset, and per-prayer offsets are passed to the calculator.
5. Today's and tomorrow's times are written atomically to `~/.cache/dms/prayerTimesEnhanced/cache.json`, so after Isha the countdown correctly targets tomorrow's Fajr.
6. Every surface reads the same cache. If the cache is from an older date, the UI says it is outdated and retries with backoff instead of pretending it is current.
7. The Quran panel fetches the reciter list from mp3quran.net and caches it in `~/.cache/dms/prayerTimesEnhanced/reciters.json`.

Cached schedules, reciter lists, and `__pycache__/` are generated locally and excluded from Git. Your personal Athan recording in `assets/athan.mp3` is also excluded by default so unlicensed audio is not published accidentally.

### Setting an Athan sound

1. Add a recording you have permission to use to `assets/athan.mp3`, or use any local path or direct URL.
2. Open **Settings → Plugins → Prayer Times Enhanced → Athan Sound** and enter the path.
3. Enable **Play Athan Sound**.

Relative paths resolve from the plugin directory. Check the license of any recording before redistributing it.

---

## Privacy & Security

- No API keys, tokens, passwords, or credentials are stored in this repository.
- No coordinates are hardcoded. Manual location data stays local and is never sent to a service.
- Auto-location sends an HTTP request to `ip-api.com`, which can see your public IP address. This also applies when auto detection is off but no valid manual location is saved, so set manual coordinates to avoid network-based detection entirely.
- Quran metadata and HTTP audio requests go to mp3quran.net and its audio hosts.
- Configured Athan URLs are contacted only when playback is requested.
- This codebase is audited for accidental secret commits; generated caches are ignored by Git.

---

## Project Structure

```text
prayerTimes/
├── plugin.json                 # Plugin manifest, components, settings, Dashboard registration
├── PrayerWidget.qml            # Dankbar widget, popout, notifications, Athan, Quran player
├── PrayerDashTab.qml           # Prayer Times Enhanced Dashboard tab and Quran section
├── PrayerDashCard.qml          # Dashboard overview card
├── PrayerDesktopWidget.qml     # Desktop widget
├── PrayerCore.qml              # Shared parsing, formatting, period, ownership, and audio helpers
├── qmldir                      # Registers PrayerCore as a QML singleton
├── PrayerSettings.qml          # Plugin settings panel
├── get_times.py                # Offline prayer-time and Hijri-date calculation
├── fetch_reciters.py           # Reciter-list fetcher/cache writer
├── icon.svg                    # Plugin icon
├── assets/
│   └── prayer-times-dashboard.png
├── .gitignore
└── README.md
```

---

## Compatibility

- Wayland compositors supported by Dank Material Shell
- Linux distributions with Python 3, pip, and the required dependencies
- DMS **>= 2.0.0**

---

## Contributing

Issues and pull requests are welcome at
[Amr-Khaled-Ahmed/dms-prayer-times](https://github.com/Amr-Khaled-Ahmed/dms-prayer-times).

When reporting a bug, include your DMS version, distribution, compositor, and any relevant output from `dms run` in a terminal.

---

## Credits

- Maintained by **Amr Khaled Ahmed**
- Original plugin by **muadz**
- Quran reciter metadata and audio provided by [mp3quran.net](https://www.mp3quran.net/)
- Community plugin for [Dank Material Shell](https://github.com/AvengeMedia/DankMaterialShell)
