#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
set -Eeuo pipefail
CDPATH=

target=${1:-}
[[ -n $target && -d $target ]] || { echo "usage: $0 ROOTFS_DIR" >&2; exit 2; }
target=$(cd -- "$target" && pwd)
failed=0
missing() { echo "missing Fedora rootfs path: /$1" >&2; failed=1; }
require_path() { [[ -e $target/$1 || -L $target/$1 ]] || missing "$1"; }

grep -Eq '^VERSION_ID="?45"?$' "$target/usr/lib/os-release" 2>/dev/null || { echo "rootfs is not Fedora 45" >&2; failed=1; }
grep -qx 'desktop=kde' "$target/etc/caihong-rootfs-build-info" 2>/dev/null || { echo "missing KDE metadata" >&2; failed=1; }
grep -qx 'ID=fedora' "$target/usr/lib/os-release" 2>/dev/null || { echo "rootfs is not Fedora" >&2; failed=1; }
grep -qx 'SELINUXTYPE=targeted' "$target/etc/selinux/config" 2>/dev/null || { echo "SELinux targeted policy is not configured" >&2; failed=1; }
grep -Eq '^SELINUX=(permissive|enforcing)$' "$target/etc/selinux/config" 2>/dev/null || { echo "invalid SELinux mode" >&2; failed=1; }
grep -qx 'distribution=fedora' "$target/etc/caihong-rootfs-build-info" 2>/dev/null || { echo "missing Fedora build metadata" >&2; failed=1; }
grep -qx 'LABEL=linux / ext4 rw,noatime,x-systemd.growfs 0 1' "$target/etc/fstab" 2>/dev/null || { echo "root filesystem fstab entry is not configured for LABEL=linux" >&2; failed=1; }
for path in \
	etc/selinux/config \
	usr/lib64/dri/qcom_drv_video.so usr/lib64/dri/msm_drv_video.so \
	usr/share/caihong/vaapi-build-info \
	usr/bin/plasma-camera usr/sbin/caihong-npu-info usr/lib/systemd/system/plasmalogin.service \
	usr/lib/systemd/system/systemd-fsck-root.service usr/lib/systemd/system/systemd-growfs-root.service \
	usr/lib/systemd/systemd-growfs \
	usr/lib/systemd/user/caihong-lockscreen-vkbd.service \
	usr/lib/systemd/system/caihong-perf-tune.service \
	usr/lib/systemd/system/caihong-resume.service \
	usr/lib/systemd/user/caihong-display-input.service \
	usr/lib/systemd/system-sleep/caihong-perf-tune \
	etc/systemd/sleep.conf.d/10-caihong-s2idle.conf \
	usr/lib/systemd/system/caihong-ssc.service \
	usr/lib/systemd/system/iio-sensor-proxy.service.d/caihong-ssc.conf \
	usr/lib/linux-caihong/Image usr/lib/linux-caihong/caihong.dtb \
	usr/lib/linux-caihong/boot-linux.img usr/lib/linux-caihong/boot-userdata.img \
	usr/lib/linux-caihong/kernel-release usr/lib/linux-caihong/install-current-slot \
	usr/local/sbin/qbootctl usr/local/libexec/caihong-nvram-mac \
	usr/lib/firmware/updates/qcom/sm8650/SM8650-MTP-tplg.bin \
	usr/lib/firmware/updates/qcom/sm8650/CAMERA_ICP.mbn \
	usr/lib/udev/rules.d/99-caihong-flashlight.rules \
	usr/lib/modules-load.d/caihong.conf; do
	require_path "$path"
done
if ! grep -qx 'MemorySleepMode=s2idle' \
	"$target/etc/systemd/sleep.conf.d/10-caihong-s2idle.conf" 2>/dev/null; then
	echo "systemd memory sleep mode is not configured for s2idle" >&2
	failed=1
fi
for module in snd-pcm snd-pcm-dmaengine snd-soc-core snd-q6apm q6prm \
	q6apm-dai q6apm-lpass-dais snd-soc-wcd939x-sdw snd-soc-aw88261 \
	snd-soc-sc8280xp; do
	if ! grep -Eq "^${module//-/_}$|^$module$" "$target/usr/lib/modules-load.d/caihong.conf"; then
		echo "Fedora audio module is not listed for boot loading: $module" >&2
		failed=1
	fi
done
if ! grep -qx 'package_source=local-ci' "$target/etc/caihong-rootfs-build-info"; then
if ! grep -RqsE 'fairyband[^[:space:]/:]*[:/]caihong|fairyband/caihong' \
	"$target/etc/yum.repos.d" "$target/etc/dnf" 2>/dev/null; then
	echo "Caihong Copr repository is not configured" >&2
	failed=1
fi
if ! grep -qsE '^priority=[0-9]+$' "$target/etc/dnf/repos.override.d/90-caihong-copr.repo"; then
	echo "Caihong Copr priority override is missing" >&2
	failed=1
fi
fi
if [[ $(readlink "$target/usr/lib64/dri/msm_drv_video.so") != qcom_drv_video.so ]]; then
    echo "missing MSM VA-API alias" >&2; failed=1
fi
if [[ -e $target/etc/dnf/repos.override.d/99-caihong-ffmpeg.repo ]]; then
    echo "retired custom FFmpeg override is present" >&2; failed=1
fi
# The builder records every Copr package it installed, with the Copr EVR.
mapfile -t copr_records < <(sed -n 's/^copr_package=//p' "$target/etc/caihong-rootfs-build-info" 2>/dev/null)
if (( ${#copr_records[@]} == 0 )); then
	echo "build metadata lists no Copr packages" >&2
	failed=1
fi
for package in caihong-audio caihong-device-support caihong-firmware caihong-kernel-updater \
	caihong-qbootctl caihong-ssc caihong-npu libcamera libcamera-gstreamer plasma-camera power-profiles-daemon qcom-va-driver kde-osk caihong-adbd caihong-toolbox; do
	printf '%s\n' "${copr_records[@]}" | grep -q "^$package " ||
		{ echo "build metadata does not list Copr package $package" >&2; failed=1; }
done
if printf '%s\n' "${copr_records[@]}" | grep -Eq '^libcamera-ipa( |$)'; then
	echo "build metadata still lists the obsolete software ISP package libcamera-ipa" >&2
	failed=1
fi
# KDE diagnostics can use QCam; debug/devel payloads are not installed from the preview repo.
if printf '%s\n' "${copr_records[@]}" | grep -Eq '(-debuginfo|-debugsource|-devel) '; then
	echo "build metadata contains development/debug payloads" >&2; failed=1
fi
# Query the target Fedora RPM database with Fedora's own rpm and macros.
# The Ubuntu build host's rpm can use a different database path/backend,
# falsely reporting that every installed package is absent.
rpm_target() { chroot "$target" /usr/bin/rpm "$@"; }
if ! rpm_target -q rpm >/dev/null 2>&1; then
	echo "cannot query target Fedora RPM database (run as root with AArch64 execution support)" >&2; failed=1
else
	for package in plasma-desktop plasma-workspace plasma-login-manager plasma-keyboard plasma-setup konsole fcitx5 fcitx5-chinese-addons ffmpeg-free libavcodec-freeworld libva-utils obs-studio; do
		rpm_target -q "$package" >/dev/null 2>&1 || { echo "missing KDE package $package" >&2; failed=1; }
	done
	if rpm_target -q gnome-shell >/dev/null 2>&1; then
        echo "GNOME desktop in fresh KDE image" >&2; failed=1
    fi
    if [[ $(readlink "$target/etc/systemd/system/display-manager.service") != */plasmalogin.service ]]; then
        echo "Plasma Login Manager is not the default" >&2; failed=1
    fi
    if rpm_target -q obs-studio-plugin-v4l2m2m >/dev/null 2>&1; then
        echo "retired V4L2 OBS plugin is present" >&2; failed=1
    fi
	if rpm_target -q libcamera-ipa-debuginfo >/dev/null 2>&1; then
		echo "obsolete libcamera-ipa-debuginfo present" >&2; failed=1
	fi
	for record in "${copr_records[@]}"; do
		package=${record%% *} expected=${record#* }
		package_evr=$(rpm_target -q --qf '%{EPOCHNUM}:%{VERSION}-%{RELEASE}\n' "$package" 2>/dev/null || true)
		if [[ $package_evr != "$expected" ]]; then
			echo "Copr package $package is ${package_evr:-not installed}, expected $expected" >&2
			failed=1
		fi
	done
fi
# KDE-only device helpers must not be pulled into Denial's generic session.
for unit in caihong-display-input.service caihong-volume-wake.service caihong-lockscreen-vkbd.service; do
    [[ -L "$target/etc/systemd/user/plasma-workspace.target.wants/$unit" ]] || missing "etc/systemd/user/plasma-workspace.target.wants/$unit"
    if [[ -L "$target/etc/systemd/user/graphical-session.target.wants/$unit" ]]; then
        echo "KDE-only helper enabled in generic graphical session: $unit" >&2; failed=1
    fi
done
[[ $(readlink "$target/etc/systemd/system/caihong-grow-rootfs.service") == /dev/null ]] || { echo "legacy grow service is not masked" >&2; failed=1; }
if grep -qx 'optional_denial=1' "$target/etc/caihong-rootfs-build-info"; then
    for package in denial denial-flutter-engine; do
        rpm_target -q "$package" >/dev/null || { echo "missing Denial package $package" >&2; failed=1; }
    done
    for path in usr/bin/deniald usr/bin/denial-session usr/share/wayland-sessions/denial.desktop usr/share/xdg-desktop-portal/denial-portals.conf etc/pki/rpm-gpg/RPM-GPG-KEY-denial; do
        require_path "$path"
    done
    grep -Eq '^Exec=.*denial-session' "$target/usr/share/wayland-sessions/denial.desktop" || { echo "invalid Denial login entry" >&2; failed=1; }
    if ! linkage=$(chroot "$target" /usr/bin/ldd -r /usr/bin/deniald 2>&1) || grep -Ei 'undefined symbol|not found' <<< "$linkage"; then
        echo "Denial native runtime linkage failed" >&2; printf '%s\n' "$linkage" >&2; failed=1
    fi
fi
# NEVRs alone do not prove the greeter can load. Validate relocations of
# the actual login, setup and desktop executables and the library whose
# missing KFormat symbol caused the first real-device boot failure.
for elf in /usr/lib64/libKF6KIOWidgets.so.6 /usr/libexec/plasma-login-greeter \
    /usr/bin/plasma-login-wallpaper /usr/libexec/plasma-setup /usr/bin/plasmashell; do
    if [[ ! -e $target$elf ]]; then
        missing "${elf#/}"
        continue
    fi
    if ! linkage=$(chroot "$target" /usr/bin/ldd -r "$elf" 2>&1) ||
        grep -Ei 'undefined symbol|not found' <<< "$linkage"; then
        echo "KDE runtime linkage failed: $elf" >&2
        printf '%s\n' "$linkage" >&2
        failed=1
    else
        echo "KDE runtime linkage passed: $elf"
    fi
done
mapfile -t releases < <(find "$target/usr/lib/modules" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' 2>/dev/null)
if (( ${#releases[@]} != 1 )); then
	echo "Fedora rootfs must contain exactly one module release" >&2; failed=1
else
	[[ -s $target/usr/lib/modules/${releases[0]}/modules.dep ]] || missing "usr/lib/modules/${releases[0]}/modules.dep"
	module_dir="$target/usr/lib/modules/${releases[0]}"
	[[ $(<"$target/usr/lib/linux-caihong/kernel-release") == "${releases[0]}" ]] || { echo "kernel release metadata mismatch" >&2; failed=1; }
	for module in snd-pcm snd-pcm-dmaengine snd-soc-core snd-q6apm q6prm \
		q6apm-dai q6apm-lpass-dais snd-soc-wcd939x-sdw snd-soc-aw88261 \
		snd-soc-sc8280xp; do
		if ! find "$module_dir" -type f -name "$module.ko" -print -quit | grep -q .; then
			echo "missing Fedora audio module: $module" >&2
			failed=1
		fi
	done
	# The display driver may be built in or modular depending on the kernel
	# fragment, but Camera ICP/BPS must be present as modules for the ISP
	# pipeline to probe.
	if ! grep -q '/msm\.ko$' "$module_dir/modules.builtin"; then
		msm_module=$(find "$module_dir" -type f -name msm.ko -print -quit)
		if [ -z "$msm_module" ]; then
			echo "missing release kernel module: msm" >&2
			failed=1
		elif ! modinfo -F vermagic "$msm_module" 2>/dev/null |
			grep -q "^${releases[0]} "; then
			echo "kernel module release mismatch: msm" >&2
			failed=1
		fi
	fi
	for module in qcom-camss sc820cs sc1320cs qcom_camera_icp qcom-camera-icp-bps; do
		if ! find "$module_dir" -type f -name "$module.ko" -print -quit | grep -q .; then
			echo "missing Fedora camera module: $module" >&2
			failed=1
		fi
	done
fi
if [[ -e $target/usr/lib64/libcamera/ipa/ipa_soft_simple.so || -e $target/usr/lib/libcamera/ipa/ipa_soft_simple.so || -e $target/usr/libexec/libcamera/soft_ipa_proxy || -e $target/usr/share/libcamera/ipa/simple/sc820cs.yaml || -e $target/usr/share/libcamera/ipa/simple/sc1320cs.yaml ]]; then
	echo "software ISP payload is still installed" >&2
	failed=1
fi
if ! grep -qx 'software_isp=disabled' "$target/usr/share/caihong/libcamera-build-info" 2>/dev/null || ! grep -qx 'isp_backend=qcom-camera-icp-bps' "$target/usr/share/caihong/libcamera-build-info" 2>/dev/null; then
	echo "libcamera build info does not record the hardware ISP" >&2
	failed=1
fi
(( failed == 0 )) || exit 1
echo "verified Caihong Fedora rootfs: $target"
