# Portable Linux x64 release of Edge Cleanroom

Author: Claude Opus 5.5 (implementation subagent), 2026-12-02.
Source: branch `cleanroom/desktop-port` at `addbc4b985081c7411347f71f034b79883aeaadb`.
No source file changed for this build. `flake.nix` is untouched; its `desktop` dev shell is not used here.

**Runs on stock Ubuntu: yes.** The tarball and the AppImage both started, stayed up and drew the bench
screen on clean `ubuntu:24.04`, `ubuntu:22.04` and `debian:12` containers that had only runtime packages
installed (no compiler, no `-dev` packages, no Nix). The display was a virtual X server (Xvfb) with
Mesa software rendering. Not tested: a real desktop session, a GPU, Wayland, the AppImage's FUSE mount
(the containers have no FUSE, so the AppImage ran with `APPIMAGE_EXTRACT_AND_RUN=1`), and Bluetooth
(Boat machines have no radio).

## Artifacts

On nixed in `edge.research/desktop-port/release/`:

| File | Size | sha256 |
|---|---|---|
| `edge-cleanroom-linux-x64.tar.gz` | 25,375,667 bytes (24.2 MiB) | `7f4143a9d5f7019b81c98774a7634522d02259aa1e9899dea905348c4d18618a` |
| `edge-cleanroom-x86_64.AppImage` | 23,816,696 bytes (22.7 MiB) | `eeeeff11faaab303512b6b031104dd546f366da27773ffc3f2ff5a2ff6f9d068` |

`SHA256SUMS` sits next to them. `evidence/` holds the build log, the full `ldd`/`readelf`/`objdump`
report (`portability-evidence.txt`), the launch logs, six launch screenshots and the scripts below.

The tarball unpacks to one directory, `edge-cleanroom/` (67.4 MB). Run `edge-cleanroom/openstrap_edge`.
The executable is called `openstrap_edge` because `linux/CMakeLists.txt` sets `BINARY_NAME` to that; renaming
it to `edge-cleanroom` is a one-line change there if you want it.

## What a user's machine needs

- x86_64 with glibc 2.34 or newer: Ubuntu 22.04+, Debian 12+, Fedora 35+, RHEL 9+. Ubuntu 20.04 and
  Debian 11 are too old (`openstrap_edge` needs `GLIBC_2.34`; the secure-storage plugin needs `GLIBCXX_3.4.29`).
- GTK 3, libsecret, and EGL/GLES from Mesa. Any desktop install has these. On a minimal or server image,
  install them with:

  ```
  sudo apt install libgtk-3-0 libsecret-1-0 libegl1 libegl-mesa0 libgles2
  ```

  `libEGL.so.1` and `libGLESv2.so.2` are loaded at run time, not linked, so `ldd` does not list them. Without
  them the app aborts at start with `Couldn't open libEGL.so.1` (seen in the first launch attempt).
- For Bluetooth: BlueZ `bluetoothd` on the system D-Bus (unchanged from `REPORT.md`).

## How it was built

Host: an own Boat sandbox, `bx_6a6ujkrc` (`cleanroom-portable`, large, created with `--no-env`, Ubuntu 24.04,
no Nix installed). The build itself ran in a clean `ubuntu:22.04` Docker container, so the binaries link
against glibc 2.35-era libraries and run on 22.04 as well as newer systems. Stopped at 02:49 MT
(09:49 UTC) after the run.

### Flutter SDK (no Nix)

The official stable tarball from Google, checked against the hash in Flutter's own release index
(`https://storage.googleapis.com/flutter_infra_release/releases/releases_linux.json`):

```
curl -fsSLo flutter.tar.xz https://storage.googleapis.com/flutter_infra_release/releases/stable/linux/flutter_linux_3.41.6-stable.tar.xz
echo "503b3e6b7d352fca5d21b6474eca95ad544d8fc3b053782eab63a360c7fc7569  flutter.tar.xz" | sha256sum -c -
tar -xJf flutter.tar.xz -C /opt
```

`flutter --version`: Flutter 3.41.6, channel stable, Dart 3.11.4.

### Build commands

```
docker run --rm -v ~/src:/src -v ~/flutter-opt:/opt -v ~/build-in-container.sh:/b.sh:ro ubuntu:22.04 bash /b.sh
```

`build-in-container.sh` (copy in `evidence/`) does:

```
apt-get install -y --no-install-recommends \
  ca-certificates curl git unzip xz-utils zip file \
  clang lld llvm cmake ninja-build pkg-config \
  libgtk-3-dev liblzma-dev libsecret-1-dev libjsoncpp-dev libstdc++-12-dev
# (Flutter SDK download as above)
export PATH=/opt/flutter/bin:$PATH
flutter config --no-analytics --enable-linux-desktop
cd /src
flutter pub get
flutter build linux --release \
  --dart-define=OPENSTRAP_SOURCE_SHA=$(git rev-parse HEAD) \
  --dart-define=OPENSTRAP_SOURCE_TAG=cleanroom-linux-portable
```

Versions from apt (Ubuntu 22.04): clang 14.0.0, cmake 3.22.1, ninja 1.10.1, GTK 3.24.33.

Three packages beyond the brief's list:

- `lld` and `llvm`: the Dart build hooks look for `ld.lld` and `llvm-ar` in clang's own directory
  (`/usr/lib/llvm-14/bin`). Without them the build stops at `Target dart_build failed: Failed to find any
  of [ld.lld, ld]`, then at the same error for `llvm-ar`.
- `libstdc++-12-dev`: added up front for the known 22.04 case where clang 14 selects GCC 12 and then
  finds no C++ headers. Not shown to be needed for this build.

### Packaging (`package.sh`, on the Boat host)

1. Copy `build/linux/x64/release/bundle` to `stage/edge-cleanroom`.
2. Rewrite the two plugin libraries' RUNPATH from the build machine's `/src/linux/flutter/ephemeral`
   (Flutter's default) to `$ORIGIN`:
   `patchelf --set-rpath '$ORIGIN' lib/lib*_plugin.so`.
   Before this, `ldd` on those two files alone reported `libflutter_linux_gtk.so => not found`. The app
   still ran, because the executable loads that library first, but a RUNPATH pointing at a build
   directory does not belong in a release.
3. `tar --owner=0 --group=0 -czf edge-cleanroom-linux-x64.tar.gz edge-cleanroom`.
4. AppImage: an `AppDir` with the bundle in `usr/lib/edge-cleanroom/`, an `AppRun` script that execs
   `openstrap_edge`, a `.desktop` entry and `assets/images/icon.png`, packed with appimagetool 1.9.0
   (`https://github.com/AppImage/appimagetool/releases/download/1.9.0/appimagetool-x86_64.AppImage`):
   `ARCH=x86_64 APPIMAGE_EXTRACT_AND_RUN=1 ./appimagetool-x86_64.AppImage --no-appstream AppDir edge-cleanroom-x86_64.AppImage`.

## Portability evidence

From `evidence/portability-evidence.txt`, run on the staged bundle:

```
== interpreter / RUNPATH ==
## openstrap_edge
interpreter: /lib64/ld-linux-x86-64.so.2
 (RUNPATH)  Library runpath: [$ORIGIN/lib]
## libapp.so
  (no RUNPATH)
## libflutter_linux_gtk.so
 (RUNPATH)  Library runpath: [$ORIGIN]
## libflutter_secure_storage_linux_plugin.so
 (RUNPATH)  Library runpath: [$ORIGIN]
## liburl_launcher_linux_plugin.so
 (RUNPATH)  Library runpath: [$ORIGIN]
== /nix/store references (strings) ==
none
== ldd lines outside /lib or /usr/lib ==
none
== not found ==
none
== highest GLIBC symbol version required ==
openstrap_edge                             GLIBC_2.34
libflutter_linux_gtk.so                    GLIBC_2.18
libflutter_secure_storage_linux_plugin.so  GLIBC_2.32
liburl_launcher_linux_plugin.so            GLIBC_2.2.5
```

Key `ldd openstrap_edge` lines (every resolved library is under `/lib/x86_64-linux-gnu/` or the bundle's
own `lib/`):

```
libflutter_linux_gtk.so => <bundle>/lib/libflutter_linux_gtk.so
libgtk-3.so.0 => /lib/x86_64-linux-gnu/libgtk-3.so.0
libglib-2.0.so.0 => /lib/x86_64-linux-gnu/libglib-2.0.so.0
libsecret-1.so.0 => /lib/x86_64-linux-gnu/libsecret-1.so.0
libepoxy.so.0 => /lib/x86_64-linux-gnu/libepoxy.so.0
libstdc++.so.6 => /lib/x86_64-linux-gnu/libstdc++.so.6
libc.so.6 => /lib/x86_64-linux-gnu/libc.so.6
/lib64/ld-linux-x86-64.so.2
```

Launch test (`launch-in-container.sh`): in each image, install only `libgtk-3-0 libsecret-1-0 libegl1
libegl-mesa0 libgles2` plus Xvfb and a screenshot tool, unpack the tarball, check `ldd` for missing
libraries, start the app, wait 25 s, screenshot, then do the same with the AppImage.

```
ALIVE after 25s (ubuntu-24-04 tar)
ALIVE after 25s (ubuntu-24-04 appimage)
ALIVE after 25s (ubuntu-22-04 tar)
ALIVE after 25s (ubuntu-22-04 appimage)
ALIVE after 25s (debian-12 tar)
ALIVE after 25s (debian-12 appimage)
```

All six screenshots show the bench Home tab ("Test band / No band connected / Scan for bands", the
four-tab bar) at 820×900. The app logs two GTK warnings in a bare X server with no desktop session
(`atk_socket_embed: assertion 'plug_id != NULL' failed`, and `fl_gnome_settings_set_interface_settings`
because no GNOME settings schema is installed); neither stops it.

## Differences from the Nix build

- No `/nix/store` interpreter or RUNPATH; the Nix bundle needed its closure to run.
- No `lib/libsqlite3.so`. The `sqlite3` package reaches the app only through the dev dependency
  `sqflite_common_ffi`. Flutter 3.41 does not run dev dependencies' build hooks in a release build, and no
  file under `lib/` imports `sqlite3`.
- `libflutter_linux_gtk.so` is 43.5 MB here against 21.5 MB in the Nix bundle: Google's engine
  artifact ships with debug info. Running `strip` on it would roughly halve the bundle; not done.
