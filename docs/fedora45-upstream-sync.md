# Caihong clean Fedora 45 KDE preview

Source audit: 2026-12-22. This is a fresh AArch64 Fedora KDE Desktop Disk
45-1.4 image, not a GNOME migration or an upgrade of an existing rootfs.
Only the `fedora45-kde` branches are used; there is no production Copr or
release deployment. The two boot images have distinct root labels; choose
the **linux** variant for an existing dedicated linux partition. No GPT
or Android data changes are part of this build.

| Component | Synchronized base |
|---|---|
| Device integration | Osilvfe/caihong-linux-rootfs 1444453c714bf24458dce6e6515fab5ecf3c88e1 |
| Linux | Osilvfe/linux 176d74a46def4d9991468db985d7abe33e90c5ec; Fedora SELinux and binder/namespace config retained |
| Camera | libcamera b297636af143a0080a9a05db3eef17e1e279e36e, Plasma Camera 45c187e328793c05e15694aa5a3f653653c300f4 |
| Media | qcom-va-driver 0980a1decf26d34c9aa71cd0a4a0d25703a7a17f, stock Fedora FFmpeg + RPM Fusion codecs |
| Sensors | libssc 0.4.4 (0cf77b93b55752da34dca2dcecc06fca8665184b), iio-sensor-proxy 3.9, upstream concurrency/discovery/lux fixes |
| NPU | upstream FastRPC / Hexagon v75 / QAIRT 2.45.0, Fedora lib64 and helper paths |
| Power | power-profiles-daemon 1a151ccd8bb42c050960f65ca3dee31effde6b36 with upstream Qualcomm patch |
| Management | caihong-toolbox 8ff9b1dd9c3ef19d7d3dbf18e652a355fe870a31; source build, upstream bundle license notices retained where supplied |
| Desktop | stock Plasma Login Manager and Plasma Keyboard, Fcitx5 desktop method, lock-screen keyboard switch, KDE_osk companion |
| Boot control | qbootctl 39a6e6daaf029fb0a083777679a15ea2c18f72de |

The module installer now uses the **complete** modules_install tree (not an
allowlist). The Fedora RPM owns each device rule/service exactly once.
Package transactions are dependency-resolved with DNF: no replacefiles,
no obsolete custom FFmpeg RPMs. Fedora supplies zram-generator (RAM-sized
zstd swap), KDE login manager, distribution Mesa. Audio/UCM and Bluetooth
defaults that overlap distro files are applied to the fresh image from
RPM-owned templates rather than claiming conflicting paths. PPD replaces
tuned-ppd. Upstream hardware MAC, Wi-Fi suspend/rebind, SSC sleep pause,
pen, adaptive brightness, flashlight panel, charging UI and greeter idle
suspend are included. No hardcoded user, US regulatory override, root ADB,
or automatic initial boot partition rewrite. ADB, hotspot and experimental
autocharge are opt-in; charge preference restoration does nothing before
the user saves preferences. Toolbox uses D-Bus/Polkit on demand.

Native ISP: upstream reports front 3264x2448 and rear 4208x3120 ~24fps
and binned output. Fedora builds the ISP-enabled library and direct
Plasma Camera app; no software ISP fallback. The upstream optional
WirePlumber monitor-disable workaround is retained as an opt-in sample:
browser/portal camera discovery stays available by default. Actual camera
recording encoding, VPU encoding, deep sleep and NPU throughput require
physical tablet tests. The upstream Turnip compute profile and optional
old gesture-helper patch are supplied for reference, not forced into
Fedora Mesa or a nonexistent old user-local daemon. Droidloom stays
separately installable pending full device integration tests.

Validation: firmware digest checks; 71 mocked device-script regression
cases; SSC has 3 additional libssc and 2 iio regression cases; native
RPM build, package ownership and exact EVRs, KDE login, full module list,
hardware-ISP metadata, VA aliases and encoder/decoder availability are CI
gates. No CI test claims to have exercised physical tablet hardware.
