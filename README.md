# Caihong Fedora 45 KDE Preview

Experimental branch: **Fedora 45 aarch64, desktop Plasma Wayland**, OnePlus Pad Pro (`caihong`, SM8650). [中文](README.zh-CN.md).

This branch is a clean-image development target; it does not upgrade an existing Fedora 44 installation in place. It must not be treated as a flash-ready release before hardware verification. Existing Fedora 44 and upstream-following branches and the production Copr are unchanged.

- The content source is the official Fedora KDE Desktop 45 ARM raw disk (45-1.4, pinned SHA-256). It is converted to a direct-root ext4 image, not a generic PC installation.
- Kernel source pinned to Osilvfe/linux `176d74a46def` (7.3 device branch). Fedora SELinux support and Android container prerequisites are resolved and checked by the build.
- Reuses modular device RPMs from the `fedora45-kde` branch of FairyBand/caihong-fedora-rpms, including camera hardware ISP and the upstream Qualcomm Iris VA-API driver. Uses Fedora FFmpeg plus RPM Fusion Free codec overlay and stock OBS; no custom FFmpeg/V4L2 patches.
- Selectively integrates upstream pen/pogo idle adjustments, UFS tuning, s2idle and display input mapping. For safety, Wi-Fi detach during suspend is opt-in until Fedora hardware validation. No fixed user account or production Copr/release credentials.
- KDE OSK and Droidloom are separately maintained, experimental packages. Baseline image does not automatically enable them or Android services. See RPM branch for packaging and hardware limitations.

## Build and verification

Use the `Build Fedora 45 KDE Caihong preview` Actions workflow on **fedora45-kde only**. It builds native ARM64 kernel + RPMs in an isolated Fedora 45 container, then assembles the official KDE content source and uploads CI artifacts without publishing or replacing the rolling `kernel-payload` release. Artifacts are temporary and not a released image. The first package-source test uses a local repository; it never accesses the Fedora 44 Copr as an update source.

For a privileged native ARM64 Linux builder with the required dependencies, build the kernel with `scripts/checkout-dependencies.sh` and `scripts/build-kernel-release.sh`; create the matching payload with `scripts/build-kernel-payload.sh`; build the preview RPM set in Fedora 45 using the sibling RPM repository's `scripts/build-fedora45-preview.sh`; finally assemble with `sudo -E env LOCAL_RPM_DIR=/absolute/path/to/rpms scripts/package-fedora-rootfs.sh`. The image verifier checks Fedora release and desktop packages, hardware ISP metadata, kernel/module consistency and exact device RPM versions.

Do not flash or repartition from the cloud. The 256 GB and 512 GB tablets have different capacity; validate GPT and Linux partition capacity, backup data, and preserve the Android slot. Hardware acceptance includes boot, touch/pen/pogo, camera, codecs, idle and suspend while charging/on battery, Wi-Fi reconnect, and optional Droidloom runtime/graphics/IME and KDE OSK lockscreen behavior. See the older Fedora branch for historical notes, not as installation commands for this preview.

## Storage and optional Denial session

The matching direct-root boot image starts ext4 read-only so systemd can check the filesystem before remounting writable. `x-systemd.growfs` grows the actual mounted root device during early boot, replacing the late label-based resize service. Each sparse payload is decoded and byte-compared to its source, checked with e2fsck, and a disposable loop-device copy is expanded online and checked again. The release metadata contains the expanded byte length and raw ext4 SHA-256; this is useful for pre-boot readback verification, not a guarantee of device flash correctness. Never fsck a mounted read-write root or flash userdata for a dual-boot install. Back up Linux files before replacing the Linux filesystem, preserve GPT/Android, and use the matching boot-linux image from the same Actions run.

The default preview also installs the current signed upstream Denial ARM64 release and its matching Flutter engine from the signature-checked Fedora 45 AArch64 repository. Select the Denial Wayland session in Plasma Login after completing setup. KDE remains installed and its KWin-specific tablet helpers are scoped to its workspace target, rather than the generic graphical session. Set `INCLUDE_DENIAL=0` for a KDE-only local build. Denial's real-device DRM, touch, rotation, Chinese input, pen, portal, logout/session switching and suspend have not been hardware-validated. Run `denial-session --check` before trying it and retain the KDE session for fallback.
