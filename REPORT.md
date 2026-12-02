# Linux desktop port of Edge Cleanroom

Author: Claude Opus 5.5 (implementation subagent), 2026-12-02.
Branch `cleanroom/desktop-port`, based on `cleanroom/pilot-option` @ `c0de995bc`.

## What runs on Linux

On Linux the app always starts the Cleanroom bench (`CleanroomApp` in
`lib/cleanroom/bench.dart`), the same screen the Android `cleanroom` flavor
shows: scan, confirm and connect a band, read its state (serial, battery,
firmware), live signals, and the firmware image install flow
(`FirmwareFlashScreen`). The full Edge app is not offered on desktop: its
background sync, home widgets, notifications, Health Connect and Firebase
have no Linux implementation, and the brief asks only for the core device
workflow.

## Files touched and why

| File | Why |
|---|---|
| `linux/**` (new) | `flutter create --platforms=linux`. Window title "Edge Cleanroom", default 820×900, minimum 400×560; application id `wtf.openstrap.openstrap_edge.cleanroom` (matches the Android cleanroom suffix). |
| `.metadata` | Records the linux platform at the existing Flutter revision. (The Nix Flutter writes a placeholder revision; it was restored by hand.) |
| `flake.nix` | New `devShells.desktop`: Flutter 3.41.6 plus clang, cmake, ninja, pkg-config, GTK3, libsecret, jsoncpp, all from Flutter's own pinned nixpkgs so the runner and `libflutter_linux_gtk.so` share one GTK 3.24.51 / GLib 2.86.3. No Android SDK, so it skips the NDK and emulator images the default shell downloads (that download is what stalled the first `flutter create`). |
| `lib/main.dart` | `Platform.isLinux` runs `CleanroomApp` before any mobile init (Firebase, workmanager, widgets, notifications). Android keeps the `EDGE_CLEANROOM` define. |
| `lib/cleanroom/bench.dart` | Body capped at 720 px and centred for wide windows. Log and session-report export write to `~/Downloads` (temp dir if none) and show the path, since Linux has no share sheet. The Android native-name channel is only called on Android. |
| `lib/ble/ble_engine.dart` | Linux bonds explicitly in the gen5 bootstrap (see BLE notes). |
| `pubspec.yaml`, `pubspec.lock` | `flutter_blue_plus_platform_interface` promoted from transitive to direct (same 7.0.0) for the Linux bond call. |
| `REPORT.md` | This file. |

No file under `android/` or `ios/` changed.

## Plugins: guarded, stubbed or left alone

Nothing needed a stub file. Linux never reaches the mobile-only code because
`main()` branches to the bench first, and Dart code for every plugin still
compiles. Flutter's Linux plugin registrant includes only plugins that ship
a Linux implementation.

| Surface | Status on Linux |
|---|---|
| firebase_* (`lib/firebase_options.dart`, telemetry) | Never initialised (branch in `main()` runs first). No Linux plugin. |
| widget_service / home_widget (`lib/widget/`) | Never reached. No Linux plugin. |
| live_activity, breathing_live_activity (`lib/live/`) | Never reached. |
| android_background, update_background, workmanager (`lib/sync/`) | Never reached. No Linux plugin. |
| android_native_name (`openstrap/ble_native`) | Bench now calls it only on Android; the engine's post-HELLO name gate already applies only on Android. |
| accessory_setup | Already returns early off iOS. |
| ScreenWake (`openstrap/edge_tracking`, used by ECG) | Already a no-op off Android/iOS. |
| share_plus (log export) | Bypassed on Linux; file saved to Downloads instead. |
| file_picker (firmware image) | Has a Linux implementation; it shells out to `zenity` (or `kdialog`) at run time. |
| shared_preferences, path_provider | Linux implementations (pure Dart). |
| flutter_secure_storage, url_launcher | Native Linux plugins that compile into the bundle (need libsecret, jsoncpp, GTK3 at build time); the bench does not use them. |
| sqlite3 (dart package build hook) | Ships `lib/libsqlite3.so` (1.8 MB) in the bundle; the bench does not open a database. |

## BLE notes

`flutter_blue_plus` 1.36.8 supports Linux through `flutter_blue_plus_linux`
7.0.3 (BlueZ over D-Bus, pure Dart). No package swap.

Differences the engine already handled: `requestMtu`, `setPreferredPhy`,
`requestConnectionPriority` and `removeBond` are Android-only in
flutter_blue_plus; the engine guards or catches each one (BlueZ negotiates
MTU itself). Writes use `allowLongWrite`, which BlueZ serves.

One change: the gen5 bootstrap's explicit bond. flutter_blue_plus throws
`android-only` from `BluetoothDevice.bondState` and `createBond()`, but its
Linux backend implements both (`Device1.Paired`, `Device1.Pair()`). On Linux
`_FbpGattOps` now reads the bond state and pairs through
`FlutterBluePlusPlatform.instance`, in the same position as Android. Without
this, Linux would have fallen into the iOS branch (no explicit bond) and
relied on BlueZ raising security on the first encrypted operation. The legacy
gen4 bond path is unchanged (Android-only), so a gen4 band on Linux relies on
that implicit elevation.

Run-time requirements on the desktop: a BlueZ `bluetoothd` on the system
D-Bus, the adapter powered on, and the user allowed to talk to BlueZ (normal
desktop sessions are). Pairing is Just Works; a desktop Bluetooth agent
(GNOME/KDE) may show a prompt.

## Build

Toolchain, recorded in `flake.nix` as `devShells.desktop`:

```
nix develop .#desktop --command flutter build linux --release
```

Where it ran: **Boat**, own sandbox `bx_9z4jzyc3` (`edge-desktop-port`,
default 4 vCPU / 8 GB, x86_64, created by `boat-run --own`). nixed had about
1 GB free, so only `flutter create` ran locally. Exact invocation:

```
edge.research/bin/boat-run --own --name desktop-port \
  --shell 'nix develop .#desktop --command' \
  <worktree> -- 'rm -rf build/linux; flutter build linux --release'
```

`flutter create` (local, nixed):

```
nix develop .#desktop --command flutter create --no-pub --platforms=linux \
  --org wtf.openstrap --project-name openstrap_edge .
```

followed by deleting the generated `test/widget_test.dart` and restoring
`.metadata`.

Result (final build, commit `a22204d17`):

- `✓ Built build/linux/x64/release/bundle/openstrap_edge`, no Dart or C++ errors.
- Bundle: `build/linux/x64/release/bundle` on the sandbox, **46 MB**
  (47,182,911 bytes): `libapp.so` 15.3 MB, `libflutter_linux_gtk.so` 21.5 MB,
  `libsqlite3.so` 1.8 MB, two small plugin libraries, `data/`.
- Copy: `edge.research/desktop-port/edge-cleanroom-linux-x64.tar.gz`,
  18.4 MB, sha256 `bb07eddec82b3e75fcd3696ccf306da76dee21af5c94a777d69f9303a2ede5df`.
- `ldd`: no missing libraries.
- Clean release build takes about 75 s on the sandbox once the Nix shell is
  cached; the first run (Nix fetch + pub get + build) took 6.5 min.

Portability: this is a Nix-built bundle. Its ELF interpreter and RUNPATH point
into `/nix/store` (glibc 2.42, GTK 3.24.51), so it runs on a machine that has
that closure: NixOS after `nix develop .#desktop` (or a `nix copy` of the
closure). It does not run as-is on a non-Nix distro. For graphics it needs an
EGL driver where Nix's libepoxy looks: NixOS provides `/run/opengl-driver`
when `hardware.graphics.enable` is on. On the Ubuntu sandbox it aborted with
`No provider of eglGetPlatformDisplayEXT found` until pointed at Nix's Mesa:

```
LD_LIBRARY_PATH=<libglvnd>/lib:<mesa>/lib \
__EGL_VENDOR_LIBRARY_DIRS=<mesa>/share/glvnd/egl_vendor.d \
LIBGL_DRIVERS_PATH=<mesa>/lib/dri ./openstrap_edge
```

The bundle is x86_64. nixed is aarch64 and cannot run it; an aarch64 build
would need the same command on an aarch64 host with enough RAM (not done).

## Verified vs not

Verified (on Boat, x86_64, Xorg `:0`, software rendering through Nix Mesa;
screenshots in `edge.research/desktop-port/`):

- `flutter pub get` resolves with the committed `pubspec.lock` unchanged
  (same sha256 before and after).
- `flutter build linux --release` compiles and links; debug build too.
- The app launches, maps an "Edge Cleanroom" window at 820×900, and stays
  up until killed (`boat-launch-x64-v1.png`).
- The bench loads its blocked-name list from shared_preferences (Scan is
  enabled only after that load).
- Mouse input: clicking Scan starts a scan; clicking the Settings tab switches
  tabs (`boat-wide-x64-v1.png`).
- Resizing to 1800×950 keeps the bench column at 720 px, centred; the nav bar
  spans the window.
- Scan with BlueZ running and no adapter ends with "No bands found."
  (`boat-scan-x64-v2.png`); with `bluetoothd` stopped, the app's D-Bus call
  activates it and the scan still ends normally.

Not verified:

- No Bluetooth radio was available (Boat VMs have none; nixed cannot run an
  x86_64 bundle). So scanning a real band, the connect dialog, the gen5
  bootstrap, the BlueZ `Pair()` bond, reading serial/battery/firmware, live
  signals and the whole firmware image flow (pick, stage, verify, install)
  have **not** run on Linux. They compile, and the code paths are the same
  as Android apart from the bond change above.
- The `zenity` file chooser for the firmware image was not opened.
- Log and report export to `~/Downloads` was not exercised.
- Wayland, and a real GPU: only X11 with llvmpipe was tried.
- Once, on the first scan after the sandbox booted, the progress bar was
  still showing 13 s after the click (a 6 s scan should have ended). I could
  not reproduce it in three later runs (release and debug, with `bluetoothd`
  stopped or running). Likely cause: the first D-Bus activation of
  `bluetoothd` on a fresh boot was slow (the activation timeout is 25 s and
  the screenshots came earlier), but that is unconfirmed. The bench's scan
  has no bound of its own around that first BlueZ call.
- No test suite was run (per the brief); no `flutter analyze`.
