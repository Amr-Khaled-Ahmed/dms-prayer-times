"""
Calculates today's (and tomorrow's) prayer times and writes them to cache.json.

Usage:
    python3 get_times.py <cache_path> auto [options]
    python3 get_times.py <cache_path> manual <lat> <lon> <utc_offset_hours> [options]

Options:
    --method <egypt|mwl|makkah|karachi|isna|tehran|jafari>
    --asr <standard|hanafi>
    --hijri-offset <days>
    --timezone <IANA name>            Prefer this zone (e.g. Africa/Cairo) over the
                                      numeric UTC offset in manual mode.
    --imsak-offset <minutes>          Minutes before Fajr for Imsak (default 10).
    --fajr-offset <minutes>           Per-prayer adjustment (also sunrise/dhuhr/
    --sunrise-offset <minutes>        asr/maghrib/isha). Range -30..+30.
    --dhuhr-offset <minutes>
    --asr-offset <minutes>
    --maghrib-offset <minutes>
    --isha-offset <minutes>
    --location-cache <path>           Where to cache the last successful ip-api
                                      result for offline use (default: next to
                                      the cache file).

"auto" mode resolves the machine's approximate location via IP-based
geolocation (no local config needed, nothing hardcoded). "manual" mode
uses the lat/lon/UTC-offset passed in from the plugin's settings.

The cache is written atomically. Prayer times are calculated fully offline
once coordinates are known; the only network access is the optional ip-api
lookup in auto mode (plain HTTP), and its result is cached for offline use.
"""

import os
import sys
import json
import math
import datetime
import tempfile
import urllib.request
from datetime import timezone, timedelta

try:
    from zoneinfo import ZoneInfo
except ImportError:  # pragma: no cover - Python < 3.9
    ZoneInfo = None

IP_GEOLOCATION_URL = "http://ip-api.com/json/?fields=status,message,lat,lon,timezone"

# How long a cached auto-location result may be reused when ip-api is
# unreachable. Thirty days keeps the plugin usable offline without pinning a
# stale location forever.
LOCATION_CACHE_MAX_AGE = timedelta(days=30)

KAABA_LAT = 21.4225
KAABA_LON = 39.8262

HIJRI_MONTHS_AR = [
    "",
    "محرم",
    "صفر",
    "ربيع الأول",
    "ربيع الآخر",
    "جمادى الأولى",
    "جمادى الآخرة",
    "رجب",
    "شعبان",
    "رمضان",
    "شوال",
    "ذو القعدة",
    "ذو الحجة",
]

PRAYER_OFFSET_KEYS = ("fajr", "sunrise", "dhuhr", "asr", "maghrib", "isha")

DEFAULT_OPTIONS = {
    "method": "egypt",
    "asr": "standard",
    "hijri_offset": 0,
    "timezone": "",
    "imsak_offset": 10,
    "fajr_offset": 0,
    "sunrise_offset": 0,
    "dhuhr_offset": 0,
    "asr_offset": 0,
    "maghrib_offset": 0,
    "isha_offset": 0,
    "location_cache": "",
}


def import_salat():
    """Import the optional salat dependency with a helpful error message."""
    try:
        import salat  # noqa: F401
        return salat
    except ImportError:
        print(
            "error: the 'salat' Python package is required to calculate prayer "
            "times. Install it with: pip install salat (or your distro's package "
            "manager) and try again."
        )
        sys.exit(1)


def _int_option(value, name):
    try:
        return int(float(value))
    except (TypeError, ValueError):
        raise ValueError(f"option --{name} must be a whole number")


def parse_options(argv):
    """Split trailing --options from positional arguments.

    Returns (positional, options). Options may use "--name value" or
    "--name=value" form and can appear in any order after the mode.
    """
    positional = []
    options = dict(DEFAULT_OPTIONS)
    index = 0

    while index < len(argv):
        token = argv[index]
        if token.startswith("--"):
            name = token[2:]
            value = None
            if "=" in name:
                name, value = name.split("=", 1)
            if value is None:
                if index + 1 >= len(argv):
                    raise ValueError(f"missing value for --{name}")
                index += 1
                value = argv[index]

            if name == "method":
                options["method"] = value
            elif name == "asr":
                options["asr"] = value
            elif name == "hijri-offset":
                options["hijri_offset"] = _int_option(value, name)
            elif name == "timezone":
                options["timezone"] = value
            elif name == "imsak-offset":
                options["imsak_offset"] = _int_option(value, name)
            elif name in ("fajr-offset", "sunrise-offset", "dhuhr-offset",
                          "asr-offset", "maghrib-offset", "isha-offset"):
                key = name.replace("-offset", "_offset")
                options[key] = _int_option(value, name)
            elif name == "location-cache":
                options["location_cache"] = value
            else:
                raise ValueError(f"unknown option --{name}")
        else:
            positional.append(token)
        index += 1

    return positional, options


def resolve_timezone(tz_name, offset_hours):
    """Return (tzinfo, canonical_name). Prefer IANA zone over fixed offset."""
    if tz_name and ZoneInfo is not None:
        try:
            return ZoneInfo(tz_name), tz_name
        except Exception:
            pass
    return timezone(timedelta(hours=offset_hours)), (tz_name or None)


def geolocate_by_ip():
    """Best-effort IP-based geolocation.

    Returns (lat, lon, tz_name, utc_offset_hours). Raises on failure.
    """
    req = urllib.request.Request(
        IP_GEOLOCATION_URL, headers={"User-Agent": "Mozilla/5.0"}
    )
    with urllib.request.urlopen(req, timeout=8) as resp:
        data = json.loads(resp.read().decode("utf-8"))

    if data.get("status") != "success":
        raise RuntimeError(data.get("message", "IP geolocation lookup failed"))

    lat = float(data["lat"])
    lon = float(data["lon"])
    tz_name = data.get("timezone") or ""

    offset_hours = 0.0
    if tz_name and ZoneInfo is not None:
        try:
            now = datetime.datetime.now(ZoneInfo(tz_name))
            offset_hours = now.utcoffset().total_seconds() / 3600
        except Exception:
            offset_hours = 0.0

    return lat, lon, tz_name, offset_hours


def _atomic_write_json(path, data):
    """Write JSON atomically (temp file in the same dir, then os.replace)."""
    directory = os.path.dirname(os.path.abspath(path))
    os.makedirs(directory, exist_ok=True)
    fd, tmp_path = tempfile.mkstemp(dir=directory, prefix=".tmp-", suffix=".json")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as handle:
            json.dump(data, handle, ensure_ascii=False)
            handle.flush()
            os.fsync(handle.fileno())
        os.replace(tmp_path, path)
    except Exception:
        try:
            os.unlink(tmp_path)
        except OSError:
            pass
        raise


def load_location_cache(path):
    """Load a cached auto-location result if it is still fresh."""
    try:
        with open(path, "r", encoding="utf-8") as handle:
            data = json.load(handle)
    except (OSError, ValueError):
        return None

    try:
        fetched_at = datetime.datetime.fromisoformat(data["fetched_at"])
    except (KeyError, ValueError, TypeError):
        return None
    if fetched_at.tzinfo is None:
        fetched_at = fetched_at.replace(tzinfo=timezone.utc)

    if datetime.datetime.now(timezone.utc) - fetched_at > LOCATION_CACHE_MAX_AGE:
        return None

    try:
        return {
            "lat": float(data["lat"]),
            "lon": float(data["lon"]),
            "timezone": str(data.get("timezone") or ""),
            "fetched_at": fetched_at,
        }
    except (KeyError, ValueError, TypeError):
        return None


def save_location_cache(path, lat, lon, tz_name):
    _atomic_write_json(path, {
        "lat": lat,
        "lon": lon,
        "timezone": tz_name or "",
        "source": "auto",
        "fetched_at": datetime.datetime.now(timezone.utc).isoformat(),
    })


# ── Offline Gregorian → Hijri conversion ─────────────────────────────────────
def gregorian_to_hijri(year, month, day):
    """Pure-math Gregorian to Hijri conversion (Kuwaiti algorithm)."""
    if month < 3:
        year -= 1
        month += 12
    a = int(year / 100)
    b = 2 - a + int(a / 4)

    JD = int(365.25 * (year + 4716)) + int(30.6001 * (month + 1)) + day + b - 1524.5
    JDN = int(JD + 0.5)

    l = JDN - 1948440 + 10632
    n2 = int(l / 10631)
    l = l - 10631 * n2 + 354
    j2 = int((10985 - l) / 5316) * int((50 * l) / 17719) + int(l / 5670) * int(
        (43 * l) / 15238
    )
    l = (
        l
        - int((30 - j2) / 15) * int((17719 * j2) / 50)
        - int(j2 / 16) * int((15238 * j2) / 43)
        + 29
    )
    H_month = int((24 * l) / 709)
    H_day = l - int((709 * H_month) / 24)
    H_year = 30 * n2 + j2 - 30

    return H_year, H_month, H_day


def hijri_string(date, offset_days):
    shifted = date + timedelta(days=offset_days)
    h_year, h_month, h_day = gregorian_to_hijri(
        shifted.year, shifted.month, shifted.day
    )
    return f"{h_day} {HIJRI_MONTHS_AR[h_month]} {h_year}"


def qibla_bearing(lat, lon):
    """Great-circle initial bearing from (lat, lon) to the Kaaba, in degrees."""
    lat1 = math.radians(lat)
    lat2 = math.radians(KAABA_LAT)
    d_lon = math.radians(KAABA_LON - lon)
    y = math.sin(d_lon) * math.cos(lat2)
    x = (math.cos(lat1) * math.sin(lat2)
         - math.sin(lat1) * math.cos(lat2) * math.cos(d_lon))
    bearing = math.degrees(math.atan2(y, x))
    return round((bearing + 360) % 360, 1)


def compute_day(pt, date, tz, lon, lat, imsak_offset, options, makkah_fallback):
    """Compute one day's adjusted prayer times as a dict of datetimes."""
    times = pt.calc_times(date, tz, lon, lat)

    if makkah_fallback:
        times["isha"] = times["maghrib"] + timedelta(minutes=90)

    for key in PRAYER_OFFSET_KEYS:
        times[key] = times[key] + timedelta(minutes=options[f"{key}_offset"])

    times["imsak"] = times["fajr"] - timedelta(minutes=imsak_offset)
    return times


def main():
    try:
        positional, options = parse_options(sys.argv[1:])
    except ValueError as e:
        print(f"error: {e}")
        sys.exit(1)

    if len(positional) < 2:
        print("error: usage: get_times.py <cache_path> auto|manual "
              "[lat lon utc_offset] [options]")
        sys.exit(1)

    cache_path = positional[0]
    mode = positional[1]
    location_cache_path = options["location_cache"] or os.path.join(
        os.path.dirname(os.path.abspath(cache_path)), "location.json"
    )

    source = mode
    tz_name = options["timezone"].strip()
    tz_offset = 0.0

    if mode == "auto":
        try:
            lat, lon, ip_tz_name, tz_offset = geolocate_by_ip()
            if ip_tz_name and not tz_name:
                tz_name = ip_tz_name
            try:
                save_location_cache(location_cache_path, lat, lon, ip_tz_name)
            except OSError as exc:
                print(f"warning: couldn't cache location for offline use: {exc}")
        except Exception as e:
            cached = load_location_cache(location_cache_path)
            if cached is None:
                print(f"error: auto-location failed ({e}); check your internet "
                      f"connection or switch to manual coordinates in settings")
                sys.exit(1)
            lat = cached["lat"]
            lon = cached["lon"]
            if cached["timezone"] and not tz_name:
                tz_name = cached["timezone"]
            source = "auto-cached"
            print(f"warning: auto-location failed ({e}); using cached location "
                  f"from {cached['fetched_at'].isoformat()}")
    elif mode == "manual":
        if len(positional) < 5:
            print("error: manual mode requires <lat> <lon> <utc_offset>")
            sys.exit(1)
        try:
            lat = float(positional[2])
            lon = float(positional[3])
            tz_offset = float(positional[4])
        except ValueError:
            print("error: latitude, longitude, and UTC offset must be numeric")
            sys.exit(1)
    else:
        print(f"error: unknown mode '{mode}' (expected 'auto' or 'manual')")
        sys.exit(1)

    if not (-90 <= lat <= 90):
        print("error: latitude must be between -90 and 90")
        sys.exit(1)
    if not (-180 <= lon <= 180):
        print("error: longitude must be between -180 and 180")
        sys.exit(1)
    if not (-14 <= tz_offset <= 14):
        print("error: UTC offset must be between -14 and 14 hours")
        sys.exit(1)

    salat = import_salat()

    method_key = str(options["method"]).lower()
    asr_key = str(options["asr"]).lower()

    calculation_methods = {
        "egypt": salat.CalculationMethod.EGYPT,
        "mwl": salat.CalculationMethod.MWL,
        "makkah": salat.CalculationMethod.MAKKAH,
        "karachi": salat.CalculationMethod.KARACHI,
        "isna": salat.CalculationMethod.ISNA,
        "tehran": salat.CalculationMethod.TEHRAN,
        "jafari": salat.CalculationMethod.JAFARI,
    }
    asr_methods = {
        "standard": salat.AsrMethod.STANDARD,
        "hanafi": salat.AsrMethod.HANAFI,
    }
    calc_method = calculation_methods.get(method_key, salat.CalculationMethod.EGYPT)
    asr_method = asr_methods.get(asr_key, salat.AsrMethod.STANDARD)

    tz, resolved_tz_name = resolve_timezone(tz_name, tz_offset)
    now = datetime.datetime.now(tz)
    date = now.date()
    tomorrow = date + timedelta(days=1)

    makkah_fallback = False
    try:
        pt = salat.PrayerTimes(calc_method, asr_method)
    except ImportError:
        # The Umm al-Qura method needs the optional hijri-converter package
        # for its Ramadan Isha adjustment. Keep working with a close
        # approximation instead of failing the whole refresh.
        if method_key != "makkah":
            raise
        from salat.methods import GeneralMethod

        print("warning: install hijri-converter for exact Umm al-Qura times; "
              "using a 90-minute Isha approximation")
        pt = GeneralMethod(18.5, 18.5, asr_method)
        makkah_fallback = True

    imsak_offset = max(0, min(60, int(options["imsak_offset"])))

    try:
        today_times = compute_day(
            pt, date, tz, lon, lat, imsak_offset, options, makkah_fallback
        )
        tomorrow_times = compute_day(
            pt, tomorrow, tz, lon, lat, imsak_offset, options, makkah_fallback
        )
    except Exception as exc:
        print(f"error: could not calculate prayer times for these coordinates "
              f"({exc}). Extremely high latitudes may need a high-latitude rule, "
              f"which this plugin does not support yet.")
        sys.exit(1)

    def as_list(times):
        return [
            times["fajr"].strftime("%H:%M"),
            times["sunrise"].strftime("%H:%M"),
            times["dhuhr"].strftime("%H:%M"),
            times["asr"].strftime("%H:%M"),
            times["maghrib"].strftime("%H:%M"),
            times["isha"].strftime("%H:%M"),
            times["imsak"].strftime("%H:%M"),
        ]

    today_list = as_list(today_times)
    tomorrow_list = as_list(tomorrow_times)

    data = {
        "times": today_list,
        "imsak": today_list[6],
        "hijri": hijri_string(date, options["hijri_offset"]),
        "hijri_next": hijri_string(tomorrow, options["hijri_offset"]),
        "date": str(date),
        "tomorrow": {
            "date": str(tomorrow),
            "times": tomorrow_list[:6],
            "imsak": tomorrow_list[6],
            "fajr": tomorrow_list[0],
        },
        "qibla": qibla_bearing(lat, lon),
        "method": method_key,
        "asr": asr_key,
        "hijri_offset": options["hijri_offset"],
        "imsak_offset": imsak_offset,
        "timezone": resolved_tz_name or "",
        "location": {
            "lat": round(lat, 4),
            "lon": round(lon, 4),
            "source": source,
        },
        "generated_at": datetime.datetime.now(timezone.utc).isoformat(),
    }

    _atomic_write_json(cache_path, data)
    print("done:", data)


if __name__ == "__main__":
    main()
