<img src="prefs/Resources/package-icon.png" width="128" alt="Solar icon">

# Solar

A lightweight, original, open-source (MIT) lock screen clock, date, and widget customizer for rootless jailbroken iOS 15–16.

Solar is a clean-room project (package `com.local.solar`). It contains no code or assets from the paid "Lunar" package. Legacy preference domains, the legacy custom-font folder, and the installer's step that disables an already-installed Lunar dylib exist only for compatibility with existing device setups.

## Features (v0.1.0)

- Custom lock screen clock with optional seconds and AM/PM (`h:mm:ss a`, `HH:mm:ss`, `h:mm a`, `HH:mm`)
- Optional milliseconds (`.SSS`) rendered by a display link at 60 Hz (opt-in; about 0.4% of one core on an A15 test device)
- Custom date format (ICU pattern, e.g. `MMMM d, EEEE`) with optional sun/moon SF Symbol beside the date
- Clock/date sizes, opacities, text alignment, top spacing, and colors
- Native PreferenceLoader settings pane: grouped native switches, text fields, link lists, labeled native sliders (each slider labeled by its group header), and the system `UIColorPickerViewController` for colors; changes apply live without respring
- Widget line: battery percentage, weather (via `WALockscreenWidgetViewController`, 30-minute throttle), or an original "winnersphrase" line
- Opt-in wallpaper-average colors (hook on `PBUIPosterWallpaperRemoteViewController -averageColorForVariant:`, brightness +0.6 for date/widget rows)
- Opt-in custom fonts from `/var/mobile/.Lunar/Fonts/` (registered with `CTFontManagerRegisterGraphicsFont`, resolved by PostScript name)
- Hides the stock clock/date/padlock leaves (`CSProminentDisplayView`, `SBUIProudLockIconView` on `didMoveToWindow`) while keeping native widgets and the widget host working
- Lock Screen gallery/editor integration: Solar is also injected into `com.apple.PosterBoard`. Press-and-hold gallery previews (including native widget looks) show the live Solar overlay; Add New Wallpaper cards show a scaled Solar clock at the classic 9:41:00.000 AM sample time with Current Temperature: 73°F and a sun icon. Editor previews are handled separately.
- Two-way Darwin handshake (`previewbegin` → `previewready` → `springboardhidden`) hides SpringBoard's clock only after PosterBoard's preview is ready, avoiding double-alpha flashes
- Prefs are mirrored from SpringBoard into PosterBoard's tmp directory (`solar_prefs.plist`) so its sandbox sees the same settings
- Tweak icon: rounded-square yellow-to-white gradient with a white sun glyph (regenerate with `python tools/make_icon.py`, requires Pillow)

## Performance design

- **One-shot boundary-aligned timer** (~1 Hz when seconds are shown, 1/min otherwise) with ~6 ms tolerance; fires just after the wall-clock boundary, with no drift and no catch-up bursts.
- **Millisecond mode** uses a weak-proxied `CADisplayLink` (60 Hz, 30 Hz in Low Power Mode); `NSDateFormatter` still runs only once per second, the fraction is computed arithmetically, and date/widget work stays at 1 Hz. The display link is invalidated with the timer whenever ticking pauses.
- **Screen/visibility gating**: Darwin `com.apple.springboard.hasBlankedScreen` + `SBBacklightController.screenIsOn`; stops on disappear/blank, immediate wall-clock refresh on wake/appear/cover-sheet so it is always current with zero hidden wakeups.
- Weak timer block capture + invalidation in `dealloc`; no retain cycle.
- Reused `NSDateFormatter`s; date formatted once per minute (or per tick only if the format has `s`/`S` tokens); no animations or layout passes per tick.
- Battery updates via `UIDevice` notifications; weather refresh throttled to 30 minutes; wallpaper color computed only when enabled.
- Monospaced-digit rounded font; auto-shrink enabled only for millisecond time strings; Low Power Mode raises timer tolerance to 20 ms.
- UIKit + Foundation + QuartzCore + CoreText only — no SwiftUI/Combine/Orion/Comet/Swift runtime.
- Live prefs reload via Darwin `com.local.solar.prefschanged`.

## Preferences

Domain: `/var/mobile/Library/Preferences/com.local.solar.plist` (falls back to the old `com.local.lunaropen.plist`, then `org.haxi0.lunarprefs.plist` for compatibility).

Keys: `dateFormat`, `showSeconds`, `showMilliseconds`, `showAMPM`, `showDateIcon`, `timeSize`, `dateSize`, `timeOpacity`, `dateOpacity`, `topSpacing`, `textAlignment`, `clockColor`, `dateColor`, `enableWidget`, `showIcons`, `widget`, `enableCustomFonts`, `customFontName`, `enableWallColors`.

Notes:

- `Show Milliseconds` is only offered while `Show Seconds` is on.
- `Date Opacity` defaults to 0.50, which makes a white date look gray; raise it to 1.00 for pure white.
- `Show Date Sun/Moon Icon` adds `sun.max.fill` during the day and `moon.fill` at night, tinted with the date row color.

## Performance measurements

Read-only Frida profiling on a test device (iOS 16.1, A15) showed:

- Seconds shown, no milliseconds: ~1.0 refresh/s, ~0.07% of one core, flat physical footprint.
- Milliseconds shown: ~60 display-link ticks/s, ~0.42% of one core, flat physical footprint. At 60 Hz the screen can only sample the clock every ~16.7 ms, so the `.SSS` field visibly advances in ~17 ms steps even though it is formatted to milliseconds.

## Build

The included scripts build inside an Ubuntu container with Theos and ldid. From the repository root:

```bash
docker volume create solar-theos
docker run --rm -v solar-theos:/opt/theos -v "$PWD":/work -w /work ubuntu:22.04 bash /work/build-in-docker.sh
docker run --rm -v solar-theos:/opt/theos -v "$PWD/prefs":/work -w /work ubuntu:22.04 bash /work/build-in-docker.sh
```

Outputs:

- `packages/com.local.solar_0.1.0_iphoneos-arm64.deb`
- `prefs/packages/com.local.solar.prefs_0.1.0_iphoneos-arm64.deb`

The preference bundle is also staged unpacked under `prefs/packages/staging/`.

## Install (rootless)

```bash
dpkg -i com.local.solar_0.1.0_iphoneos-arm64.deb
dpkg -i com.local.solar.prefs_0.1.0_iphoneos-arm64.deb
```

Then restart SpringBoard (or install both packages through Sileo/Zebra). Installing the prefs package alone only needs the Settings app relaunched. The tweak's `postinst` cleans up earlier test files, disables an existing Lunar dylib by renaming `Lunar.dylib` → `Lunar.disabled`, and migrates preferences to `com.local.solar.plist`.

## License

MIT — see `LICENSE`.
