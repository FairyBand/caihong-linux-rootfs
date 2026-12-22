#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-only
# Copyright (c) 2026 Osilvfe <osilvfe@gmail.com>
set -Eeuo pipefail
CDPATH=

project_dir=$(cd -- "$(dirname -- "$0")/.." && pwd)
release_dir=${RELEASE_DIR:-"$project_dir/release"}
kernel_release_file="$release_dir/KERNEL_RELEASE"
kernel_release=${KERNEL_RELEASE:-}
[[ -n $kernel_release ]] || [[ -f $kernel_release_file ]] || { echo "missing release/KERNEL_RELEASE" >&2; exit 1; }
[[ -n $kernel_release ]] || kernel_release=$(<"$kernel_release_file")
output=${1:-"$release_dir/caihong-fedora-rootfs-$kernel_release.ext4.sparse.img"}
fedora_image=${FEDORA_IMAGE:-"$project_dir/downloads/Fedora-KDE-Desktop-Disk-45-1.4.aarch64.raw.xz"}
fedora_image_url=${FEDORA_IMAGE_URL:-"https://download.fedoraproject.org/pub/fedora/linux/releases/45/KDE/aarch64/images/Fedora-KDE-Desktop-Disk-45-1.4.aarch64.raw.xz"}
fedora_image_sha256=${FEDORA_IMAGE_SHA256:-457aab551cc4e1f11263013462b239c54e0a7c84b060cf434d4285ce4ae73f82}
module_tree=${MODULE_TREE:-"$project_dir/modules-current"}
copr_repo=${COPR_REPO:-fairyband/caihong-fedora45-preview}
local_rpm_dir=${LOCAL_RPM_DIR:-}
# Never consume the existing Fedora 44 production Copr for a preview.
[[ $copr_repo != fairyband/caihong ]] || { echo "refusing production Copr in Fedora 45 preview" >&2; exit 1; }
copr_repo_id="copr:copr.fedorainfracloud.org:${copr_repo//\//:}"
# A daily-use image does not need debug, source or development subpackages.
# QCam remains available for hardware ISP validation.
copr_app_exclude_regex='(-debuginfo|-debugsource|-devel)$|^libcamera-ipa($|-)'
[[ ${INCLUDE_DROIDLOOM:-0} == 1 ]] || copr_app_exclude_regex+='|^droidloom-'
[[ ${INCLUDE_KDE_OSK:-1} == 1 ]] || copr_app_exclude_regex+='|^kde-osk($|-)'
copr_exclude_regex=$copr_app_exclude_regex${COPR_EXCLUDE_REGEX:+|$COPR_EXCLUDE_REGEX}
# Repository priority 10 beats Fedora's default 99: a package name present in
# the Copr is always taken from the Copr, even when Fedora has a newer EVR.
# caihong-device-support installs the same setting for later dnf runs.
copr_priority=${COPR_PRIORITY:-10}
selinux_mode=${SELINUX_MODE:-permissive}
image_min_free_mib=${IMAGE_MIN_FREE_MIB:-2048}
image_slack_percent=${IMAGE_SLACK_PERCENT:-25}
sparse_image=${SPARSE_IMAGE:-1}
include_denial=${INCLUDE_DENIAL:-1}
force=${FORCE:-0}

fail() { echo "package-fedora-rootfs: $*" >&2; exit 1; }
[[ $selinux_mode == permissive || $selinux_mode == enforcing ]] || fail "SELINUX_MODE must be permissive or enforcing"
[[ $sparse_image == 0 || $sparse_image == 1 ]] || fail "SPARSE_IMAGE must be 0 or 1"
[[ $include_denial == 0 || $include_denial == 1 ]] || fail "INCLUDE_DENIAL must be 0 or 1"
[[ $force == 0 || $force == 1 ]] || fail "FORCE must be 0 or 1"
[[ $copr_priority =~ ^[0-9]+$ ]] || fail "COPR_PRIORITY must be a number"
case "$image_min_free_mib:$image_slack_percent" in *[!0-9:]*|:*|*:) fail "invalid image sizing option" ;; esac
(( EUID == 0 )) || fail "run this script as root"
case $(uname -m) in
	aarch64|arm64) qemu_static= ;;
	*)
		qemu_static=${QEMU_AARCH64_STATIC:-qemu-aarch64-static}
		qemu_static=$(command -v "$qemu_static" 2>/dev/null) || \
			fail "x86_64 rootfs assembly requires qemu-aarch64-static"
		;;
esac

required_tools=(awk blkid chroot cmp curl depmod du e2fsck findmnt img2simg simg2img resize2fs losetup lsblk partx
	mkfs.ext4 modprobe mount mountpoint rsync sha256sum systemctl truncate umount
	xz zstd)
for tool in "${required_tools[@]}"; do command -v "$tool" >/dev/null 2>&1 || fail "missing host tool: $tool"; done
[[ -d "$module_tree/lib/modules/$kernel_release" ]] || fail "missing module tree for $kernel_release"
for input in \
	"$release_dir/Image-$kernel_release" \
	"$release_dir/sm8650-oneplus-caihong-$kernel_release.dtb" \
	"$release_dir/caihong-boot-linux-$kernel_release.img" \
	"$release_dir/caihong-boot-userdata-$kernel_release.img"; do
	[[ -f $input ]] || fail "missing kernel release input: $input"
done

mkdir -p "$project_dir/build" "$project_dir/downloads" "$(dirname -- "$output")"
output=$(cd -- "$(dirname -- "$output")" && pwd)/$(basename -- "$output")
[[ ! -e $output || $force == 1 ]] || fail "refusing to overwrite $output; set FORCE=1"
temporary="$output.new"
work_dir=$(mktemp -d "$project_dir/build/fedora-rootfs.XXXXXX")
source_raw="$work_dir/fedora.raw"; source_mount="$work_dir/source-mount"
rootfs="$work_dir/rootfs"; image_mount="$work_dir/image-mount"; raw_image="$work_dir/rootfs.raw.img"
source_loop=; source_partition_loop=; source_mounted=0; rootfs_mounted=0; image_mounted=0
source_offset=; source_size=; source_fstype=

cleanup()
{
	status=$?; trap - EXIT HUP INT TERM
	if (( image_mounted )); then umount "$image_mount" 2>/dev/null || true; fi
	if (( rootfs_mounted )); then
		for api in dev proc sys run; do umount --lazy "$rootfs/$api" 2>/dev/null || true; done
		umount --lazy "$rootfs" 2>/dev/null || true
	fi
	if (( source_mounted )); then umount "$source_mount" 2>/dev/null || true; fi
	if [[ -n $source_loop ]]; then losetup -d "$source_loop" 2>/dev/null || true; fi
	if [[ -n $source_partition_loop ]]; then losetup -d "$source_partition_loop" 2>/dev/null || true; fi
	rm -rf -- "$work_dir"; rm -f -- "$temporary"; exit "$status"
}
report_error()
{
	status=$?
	printf 'package-fedora-rootfs: command failed (status %s): %s\n' \
		"$status" "$BASH_COMMAND" >&2
	[[ -n ${package:-} ]] && printf 'package-fedora-rootfs: package=%s\n' "$package" >&2
}
trap report_error ERR
trap cleanup EXIT HUP INT TERM

if [[ ! -f $fedora_image ]]; then
	echo "downloading Fedora image: $fedora_image_url"
	curl --fail --location --retry 4 --output "$fedora_image" "$fedora_image_url"
fi
if [[ -n $fedora_image_sha256 ]]; then
	actual_image_sha256=$(sha256sum "$fedora_image" | awk '{ print $1 }')
	[[ $actual_image_sha256 == "$fedora_image_sha256" ]] || fail "Fedora image SHA-256 mismatch"
fi
case "$fedora_image" in *.xz) xz -dc -- "$fedora_image" > "$source_raw" ;; *) cp --reflink=auto -- "$fedora_image" "$source_raw" ;; esac

# The Fedora raw image is only a package/content source.  Its Btrfs root
# subvolume, when present, is copied into a temporary directory; the device
# image below is always rebuilt as ext4 for the Android direct-root boot path.
echo "mounting Fedora source root"
source_loop=$(losetup --find --show --partscan --read-only "$source_raw")
source_partition=$(lsblk -lnpo NAME,FSTYPE "$source_loop" | awk '$2 == "btrfs" { print $1; exit }')
if [[ -z $source_partition ]]; then
	# Some hosts do not expose partition loop nodes even with --partscan.  Probe
	# the raw image's partition table directly and mount the detected filesystem
	# through a byte offset instead.
	fallback_offset=; fallback_size=
	while read -r _partition_number partition_start partition_sectors _partition_type; do
		[[ $partition_start =~ ^[0-9]+$ && $partition_sectors =~ ^[0-9]+$ ]] || continue
		partition_offset=$((partition_start * 512))
		partition_size=$((partition_sectors * 512))
		partition_fstype=$(blkid -p -o value -s TYPE -O "$partition_offset" -S "$partition_size" "$source_raw" 2>/dev/null || true)
		case "$partition_fstype" in
			btrfs)
				source_partition=$source_raw
				source_offset=$partition_offset
				source_size=$partition_size
				source_fstype=btrfs
				break
				;;
			ext4|xfs)
				if [[ -z $fallback_offset ]]; then
					fallback_offset=$partition_offset
					fallback_size=$partition_size
					fallback_fstype=$partition_fstype
				fi
				;;
		esac
	done < <(partx -s -g -o NR,START,SECTORS,TYPE "$source_raw")
	if [[ -z $source_partition && -n $fallback_offset ]]; then
		source_partition=$source_raw
		source_offset=$fallback_offset
		source_size=$fallback_size
		source_fstype=$fallback_fstype
	fi
	if [[ -z $source_partition ]]; then
		source_partition=$(lsblk -lnpo NAME,FSTYPE "$source_loop" | awk '$2 == "ext4" || $2 == "xfs" { print $1; exit }')
	fi
fi
[[ -n $source_partition ]] || fail "unable to find Fedora root filesystem partition"
mkdir -p "$source_mount" "$rootfs"
if [[ -n $source_offset ]]; then
	# Release the whole-disk loop before creating the partition-scoped loop;
	# mount(8) rejects overlapping loop devices for the same backing file.
	losetup -d "$source_loop"; source_loop=
	source_partition_loop=$(losetup --find --show --read-only \
		--offset "$source_offset" --sizelimit "$source_size" "$source_partition")
	if [[ $source_fstype == btrfs ]]; then
		mount -o ro,subvol=root "$source_partition_loop" "$source_mount"
	else
		mount -o ro "$source_partition_loop" "$source_mount"
	fi
elif ! mount -o ro "$source_partition" "$source_mount"; then
	# Some Fedora Workstation images expose the root filesystem as a Btrfs
	# subvolume and reject a plain mount of the partition.
	mount -o ro,subvol=root "$source_partition" "$source_mount"
fi
source_mounted=1
if [[ -z $source_offset && ! -f "$source_mount/usr/lib/os-release" ]] &&
	findmnt -n -T "$source_mount" -o FSTYPE | grep -qx btrfs; then
	umount "$source_mount"
	mount -o ro,subvol=root "$source_partition" "$source_mount"
fi
[[ -f "$source_mount/usr/lib/os-release" ]] || fail "Fedora source has no os-release"
grep -q '^ID=fedora$' "$source_mount/usr/lib/os-release" || fail "source is not Fedora"
grep -Eq '^VERSION_ID="?45"?$' "$source_mount/usr/lib/os-release" || fail "source is not Fedora 45"
rsync -aHAX --numeric-ids "$source_mount/" "$rootfs/"
umount "$source_mount"; source_mounted=0
if [[ -n $source_loop ]]; then
	losetup -d "$source_loop"; source_loop=
fi
if [[ -n $source_partition_loop ]]; then
	losetup -d "$source_partition_loop"; source_partition_loop=
fi

rm -f -- "$source_raw"

resolver_saved=0
if [[ -e $rootfs/etc/resolv.conf || -L $rootfs/etc/resolv.conf ]]; then
	cp -a --no-dereference "$rootfs/etc/resolv.conf" "$work_dir/resolv.conf.original"; resolver_saved=1
fi
rm -f -- "$rootfs/etc/resolv.conf"; cp -L -- /etc/resolv.conf "$rootfs/etc/resolv.conf"

# Keep API mounts private so package hooks cannot affect the host namespace.
mount --bind "$rootfs" "$rootfs"; mount --make-private "$rootfs"; rootfs_mounted=1
for api in dev proc sys; do mount --rbind "/$api" "$rootfs/$api"; mount --make-rslave "$rootfs/$api"; done
mount -t tmpfs -o mode=0755,nosuid,nodev tmpfs "$rootfs/run"; mount --make-private "$rootfs/run"
if [[ -n $qemu_static ]]; then install -D -m 0755 "$qemu_static" "$rootfs/usr/bin/qemu-aarch64-static"; fi
chroot "$rootfs" /usr/bin/true || fail "AArch64 chroot unavailable; use an AArch64 host or qemu-user-static"
chroot_env=(/usr/bin/env -i HOME=/root LANG=C PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin SYSTEMD_OFFLINE=1)
for variable in http_proxy https_proxy no_proxy; do [[ -n ${!variable:-} ]] && chroot_env+=("$variable=${!variable}"); done

echo "synchronizing the stock Fedora userspace before adding Caihong RPMs"
# The dated Fedora KDE disk image contains an older Qt/KF6 stack. Installing
# only individual newer packages can mix KF6 KIO 6.33 with KCoreAddons
# 6.31 and break the greeter (KFormat::formatByteSize undefined symbol).
# Upgrade the coherent distro userspace while the device repo is still
# disabled. The dedicated Caihong kernel and modules are installed below.
chroot "$rootfs" "${chroot_env[@]}" dnf5 -y upgrade --refresh --exclude='kernel*' --setopt=install_weak_deps=False

echo "installing Fedora packages and Caihong prerequisites"
chroot "$rootfs" "${chroot_env[@]}" dnf5 -y install --setopt=install_weak_deps=False \
	dnf5-plugins selinux-policy-targeted policycoreutils policycoreutils-python-utils \
	NetworkManager bluez bluez-tools dnsmasq e2fsprogs hostapd iio-sensor-proxy \
	libqmi libqrtr-glib protobuf-c openssh-server alsa-utils python3-gobject \
	fcitx5 fcitx5-chinese-addons fcitx5-qt fcitx5-gtk konsole plasma-login-manager plasma-keyboard plasma-setup plasma-desktop

# Enable Copr before any libcamera package enters the image, so the solver
# cannot first install Fedora's implementation and leave a mixed transaction.
if [[ -n $local_rpm_dir ]]; then
	local_rpm_dir=$(realpath "$local_rpm_dir")
	[[ -d $local_rpm_dir ]] || fail "missing LOCAL_RPM_DIR"
	command -v createrepo_c >/dev/null || fail "createrepo_c required for local packages"
	mkdir -p "$rootfs/tmp/caihong-local-repo" "$rootfs/etc/yum.repos.d"
	find "$local_rpm_dir" -type f -name '*.rpm' ! -name '*.src.rpm' -exec cp -t "$rootfs/tmp/caihong-local-repo" {} +
	createrepo_c "$rootfs/tmp/caihong-local-repo"
	copr_repo_id=caihong-preview-local
	printf '%s\n' "[$copr_repo_id]" "name=Caihong local CI packages" "baseurl=file:///tmp/caihong-local-repo" "enabled=1" "gpgcheck=0" > "$rootfs/etc/yum.repos.d/caihong-preview-local.repo"
elif ! chroot "$rootfs" "${chroot_env[@]}" dnf5 copr enable --assumeyes "$copr_repo"; then
	mkdir -p "$rootfs/etc/yum.repos.d"
	base_url="https://download.copr.fedorainfracloud.org/results/$copr_repo/fedora-45-aarch64"
	printf '%s\n' \
	"[$copr_repo_id]" \
	"name=Caihong Copr ($copr_repo)" "baseurl=$base_url/" "enabled=1" \
	"gpgcheck=1" "gpgkey=$base_url/repodata/repomd.xml.key" \
	> "$rootfs/etc/yum.repos.d/caihong-copr.repo"
fi

# Every device file is staged by the RPM once. The fresh image is not an
# overlay of the historic GNOME rootfs.
copr_setopt=(--setopt="$copr_repo_id.priority=$copr_priority")
copr_list=$work_dir/copr-packages
chroot "$rootfs" "${chroot_env[@]}" dnf5 repoquery --refresh --quiet "${copr_setopt[@]}" \
	--repo="$copr_repo_id" --latest-limit=1 --arch=aarch64,noarch \
	--queryformat='%{name} %{epoch}:%{version}-%{release}\n' > "$copr_list.all"
awk 'NF == 2' "$copr_list.all" | sort -u > "$copr_list.sorted"
if [[ -n $copr_exclude_regex ]]; then
	awk '{ print $1 }' "$copr_list.sorted" | grep -Ev -- "$copr_exclude_regex" > "$copr_list.names" || true
else
	awk '{ print $1 }' "$copr_list.sorted" > "$copr_list.names"
fi
mapfile -t copr_packages < "$copr_list.names"
(( ${#copr_packages[@]} > 0 )) || fail "Copr $copr_repo lists no installable packages"
for package in caihong-device-support caihong-firmware caihong-kernel-updater caihong-ssc caihong-npu libcamera plasma-camera power-profiles-daemon qcom-va-driver caihong-toolbox caihong-adbd; do
	grep -qx -- "$package" "$copr_list.names" || fail "Copr $copr_repo does not provide $package"
done
package=
if [[ -n $copr_exclude_regex ]]; then
	skipped=$(awk '{ print $1 }' "$copr_list.sorted" | grep -E -- "$copr_exclude_regex" | tr '\n' ' ' || true)
else
	skipped=
fi
echo "installing ${#copr_packages[@]} Copr packages: ${copr_packages[*]}"
[[ -z $skipped ]] || echo "skipping Copr packages matching $copr_exclude_regex: $skipped"

# Resolve dependencies through DNF; do not overwrite files owned by
# Fedora packages using --replacefiles or bypass the dependency solver.
chroot "$rootfs" "${chroot_env[@]}" dnf5 -y install --allowerasing "${copr_setopt[@]}" \
    --from-repo="$copr_repo_id" "${copr_packages[@]}"
# Install device-specific defaults that overlap distribution-owned files
# only in this freshly assembled image; the RPM owns its source defaults.
defaults="$rootfs/usr/share/caihong/defaults"
for path in etc/bluetooth/main.conf etc/xdg/bluedevilglobalrc etc/xdg/xdg-desktop-portal/kde-portals.conf usr/share/alsa/ucm2/conf.d/sm8650/SM8650-MTP.conf; do
    install -Dpm 0644 "$defaults/$path" "$rootfs/$path"
done
chroot "$rootfs" "${chroot_env[@]}" kwriteconfig6 --file /etc/xdg/kwinrc --group Wayland --key InputMethod /usr/share/applications/org.fcitx.Fcitx5.desktop
# Every Copr package must now be installed in exactly the Copr EVR.
copr_installed=$work_dir/copr-installed
: > "$copr_installed"
while read -r package package_evr; do
	grep -qx -- "$package" "$copr_list.names" || continue
	installed_evr=$(chroot "$rootfs" rpm -q --qf '%{EPOCHNUM}:%{VERSION}-%{RELEASE}\n' "$package" </dev/null) ||
		fail "Copr package $package is not installed"
	[[ $installed_evr == "$package_evr" ]] ||
		fail "$package is $installed_evr, expected the Copr build $package_evr"
	printf 'copr_package=%s %s\n' "$package" "$package_evr" >> "$copr_installed"
done < "$copr_list.sorted"
package=
if [[ -n $local_rpm_dir ]]; then
	# Local build repo exists only during assembly; do not ship an invalid URL
	# or accidentally enable the existing production Fedora 44 project.
	rm -rf "$rootfs/tmp/caihong-local-repo"
	rm -f "$rootfs/etc/yum.repos.d/caihong-preview-local.repo" "$rootfs/etc/dnf/repos.override.d/90-caihong-copr.repo"
else
	[[ -f "$rootfs/etc/dnf/repos.override.d/90-caihong-copr.repo" ]] || fail "missing preview Copr override"
fi
# Use the distribution multimedia stack. Fedora's free build lacks native
# H.264/HEVC decoding, so add RPM Fusion Free's ABI-matched codec overlay.
# Trust the RPM Fusion key distributed by Fedora's signed distribution-gpg-keys
# before installing the release RPM; keep signature checks enabled.
# Do NOT install a custom libavcodec, obsolete FFmpeg override, or OBS plugin.
[[ ! -e $rootfs/etc/dnf/repos.override.d/99-caihong-ffmpeg.repo ]] || fail "unexpected retired FFmpeg repo override in fresh image"
chroot "$rootfs" "${chroot_env[@]}" dnf5 -y install distribution-gpg-keys
chroot "$rootfs" "${chroot_env[@]}" rpmkeys --import \
    /usr/share/distribution-gpg-keys/rpmfusion/RPM-GPG-KEY-rpmfusion-free-fedora-2020 \
    /usr/share/distribution-gpg-keys/rpmfusion/RPM-GPG-KEY-rpmfusion-free-fedora-45
chroot "$rootfs" "${chroot_env[@]}" dnf5 -y install --setopt=localpkg_gpgcheck=1 \
    https://download1.rpmfusion.org/free/fedora/rpmfusion-free-release-45.noarch.rpm
chroot "$rootfs" "${chroot_env[@]}" dnf5 -y install --allowerasing \
    ffmpeg-free libavcodec-freeworld libva-utils gstreamer1-plugins-bad-free obs-studio
# Verify codec availability in userspace, without pretending a CI machine
# has the Qualcomm VPU. Actual VA decode/encode is a separate hardware test.
chroot "$rootfs" "${chroot_env[@]}" ffmpeg -hide_banner -decoders > "$work_dir/ffmpeg-decoders"
chroot "$rootfs" "${chroot_env[@]}" ffmpeg -hide_banner -encoders > "$work_dir/ffmpeg-encoders"
for decoder in h264 hevc; do
    grep -Eq "^[[:space:]]*V[^[:space:]]*[[:space:]]+${decoder}[[:space:]]" "$work_dir/ffmpeg-decoders" || fail "stock FFmpeg lacks $decoder decoder"
done
for encoder in h264_vaapi hevc_vaapi; do
    grep -Eq "^[[:space:]]*V[^[:space:]]*[[:space:]]+${encoder}[[:space:]]" "$work_dir/ffmpeg-encoders" || fail "stock FFmpeg lacks $encoder encoder"
done
# Keep the vendor's signed RPM pair together. Denial is a selectable Wayland
# session, not a replacement display manager or a second kernel.
if (( include_denial )); then
    echo "installing official signed Denial Fedora 45 AArch64 desktop packages"
    command -v gpg >/dev/null || fail "missing host gpg for Denial release-key verification"
    denial_key="$work_dir/denial-repo-key.asc"
    curl --fail --location --retry 4 --output "$denial_key" https://packages.denialwm.org/denial-repo-key.asc
    mkdir -m 0700 "$work_dir/denial-gnupg"
    denial_fpr=$(gpg --homedir "$work_dir/denial-gnupg" --batch --with-colons --show-keys "$denial_key" | awk -F: '$1=="pub"{primary=1;next} primary && $1=="fpr"{print $10;primary=0}')
    [[ $denial_fpr == AE4108FA5E91E26BE0EE331E0F5B3AD16E023091 ]] || fail "unexpected Denial release key"
    install -Dm0644 "$denial_key" "$rootfs/etc/pki/rpm-gpg/RPM-GPG-KEY-denial"
    chroot "$rootfs" "${chroot_env[@]}" rpmkeys --import /etc/pki/rpm-gpg/RPM-GPG-KEY-denial
    cat > "$rootfs/etc/yum.repos.d/denial.repo" <<'EOF'
[denial]
name=Denial signed public beta
baseurl=https://packages.denialwm.org/rpm/fedora/$releasever/$basearch
enabled=1
gpgcheck=1
repo_gpgcheck=1
gpgkey=file:///etc/pki/rpm-gpg/RPM-GPG-KEY-denial
skip_if_unavailable=0
includepkgs=denial,denial-flutter-engine,denial-plugin-manager
EOF
    # Do not use --allowerasing: the user's functional KDE must survive.
    # The upstream repository tracks its current beta, dropping old NEVRs.
    # Query/install the current signed compatible pair and record exact EVRs
    # in build metadata instead of assuming a previously published version
    # is still indexed by DNF.
    chroot "$rootfs" "${chroot_env[@]}" dnf5 -y repoquery --repo=denial --latest-limit=1 --arch=aarch64,noarch --queryformat='%{name} %{version}-%{release}.%{arch}\n' denial denial-flutter-engine
    chroot "$rootfs" "${chroot_env[@]}" dnf5 -y install --from-repo=denial denial denial-flutter-engine
    chroot "$rootfs" rpm -q denial denial-flutter-engine
fi
chroot "$rootfs" "${chroot_env[@]}" dnf5 clean all

# Hardware ISP owns the camera path. Drop distribution or older Copr software
# ISP payloads even if a previous package still owns them.
echo "removing software ISP leftovers"
for obsolete in libcamera-ipa libcamera-ipa-debuginfo; do
	if chroot "$rootfs" rpm -q "$obsolete" >/dev/null 2>&1; then
		fail "obsolete $obsolete remains after package transaction"
	fi
done
obsolete_isp=(
	usr/lib/libcamera/ipa/ipa_soft_simple.so
	usr/lib/libcamera/ipa/ipa_soft_simple.so.sign
	usr/lib64/libcamera/ipa/ipa_soft_simple.so
	usr/lib64/libcamera/ipa/ipa_soft_simple.so.sign
	usr/lib/libcamera/soft_ipa_proxy
	usr/lib64/libcamera/soft_ipa_proxy
	usr/libexec/libcamera/soft_ipa_proxy
	usr/share/libcamera/ipa/simple/sc1320cs.yaml
	usr/share/libcamera/ipa/simple/sc820cs.yaml
)
for path in "${obsolete_isp[@]}"; do
	rm -f -- "$rootfs/$path"
done

echo "installing matching kernel modules"
rm -rf -- "$rootfs/usr/lib/modules"
CAIHONG_EXPECTED_RELEASE="$kernel_release" \
	"$project_dir/scripts/install-caihong-modules.sh" "$module_tree" "$rootfs"
pen_module=$(find "$rootfs/usr/lib/modules/$kernel_release" -name caihong_pen_power.ko -print -quit)
[[ -n $pen_module ]] || fail "installed module tree has no caihong_pen_power.ko"
rm -f -- "$rootfs/usr/local/lib/caihong/caihong_pen_power.ko"

echo "installing kernel and boot metadata"
install -d -m 0755 "$rootfs/usr/lib/linux-caihong"
install -m 0644 "$release_dir/Image-$kernel_release" "$rootfs/usr/lib/linux-caihong/Image"
install -m 0644 "$release_dir/sm8650-oneplus-caihong-$kernel_release.dtb" "$rootfs/usr/lib/linux-caihong/caihong.dtb"
install -m 0644 "$release_dir/caihong-boot-linux-$kernel_release.img" "$rootfs/usr/lib/linux-caihong/boot-linux.img"
install -m 0644 "$release_dir/caihong-boot-userdata-$kernel_release.img" "$rootfs/usr/lib/linux-caihong/boot-userdata.img"
printf '%s\n' "$kernel_release" > "$rootfs/usr/lib/linux-caihong/kernel-release"

echo "configuring Fedora SELinux and systemd"
selinux_config="$rootfs/etc/selinux/config"
if [[ -f $selinux_config ]]; then
	sed -i -E "s/^SELINUX=.*/SELINUX=$selinux_mode/; s/^SELINUXTYPE=.*/SELINUXTYPE=targeted/" "$selinux_config"
	grep -q '^SELINUX=' "$selinux_config" || printf 'SELINUX=%s\n' "$selinux_mode" >> "$selinux_config"
	grep -q '^SELINUXTYPE=' "$selinux_config" || printf 'SELINUXTYPE=targeted\n' >> "$selinux_config"
else
	install -D -m 0644 /dev/null "$selinux_config"
	printf 'SELINUX=%s\nSELINUXTYPE=targeted\n' "$selinux_mode" > "$selinux_config"
fi
touch "$rootfs/.autorelabel"
systemctl --root="$rootfs" enable --force NetworkManager.service bluetooth.service sshd.service \
	iio-sensor-proxy.service caihong-ssc.service caihong-bluetooth-autostart.service \
	caihong-hardware-mac.service caihong-mark-boot-successful.service \
	caihong-pen-autoconnect.timer caihong-pen-charge.timer caihong-pen-pair.timer \
	caihong-keyboard.service caihong-charge.service caihong-greeter-autosleep.service power-profiles-daemon.service fstrim.timer
systemctl --root="$rootfs" enable caihong-perf-tune.service caihong-resume.service
# These helpers use KDE-specific KWin/PowerDevil APIs; never run them in
# Denial. Bind them to the Plasma workspace rather than every graphical session.
systemctl --root="$rootfs" --global disable caihong-display-input.service caihong-volume-wake.service caihong-lockscreen-vkbd.service
[[ -f "$rootfs/usr/lib/systemd/user/plasma-workspace.target" ]] || fail "missing Plasma workspace target"
mkdir -p "$rootfs/etc/systemd/user/plasma-workspace.target.wants"
for unit in caihong-display-input.service caihong-volume-wake.service caihong-lockscreen-vkbd.service; do
    ln -sfn "/usr/lib/systemd/user/$unit" "$rootfs/etc/systemd/user/plasma-workspace.target.wants/$unit"
done
# fsck runs before the root becomes writable (boot cmdline ro); use the
# distribution's mount-based idempotent growfs instead of label guessing.
systemctl --root="$rootfs" disable caihong-grow-rootfs.service
systemctl --root="$rootfs" mask caihong-grow-rootfs.service
rm -f "$rootfs/var/lib/caihong-rootfs-grown"
systemctl --root="$rootfs" disable gdm.service sddm.service tuned.service tuned-ppd.service caihong-hotspot.service caihong-adbd.service caihong-autocharge.service caihong-kernel-install.service 2>/dev/null || true
systemctl --root="$rootfs" enable --force plasmalogin.service
systemctl --root="$rootfs" set-default graphical.target
cat > "$rootfs/etc/fstab" <<'EOF'
LABEL=linux / ext4 rw,noatime,x-systemd.growfs 0 1
EOF
printf 'caihong\n' > "$rootfs/etc/hostname"
printf 'LANG=en_US.UTF-8\n' > "$rootfs/etc/locale.conf"

rm -f -- "$rootfs/etc/resolv.conf"
if (( resolver_saved )); then cp -a --no-dereference "$work_dir/resolv.conf.original" "$rootfs/etc/resolv.conf"; fi
for api in dev proc sys run; do umount --lazy "$rootfs/$api"; done
umount --lazy "$rootfs"; rootfs_mounted=0

printf 'device=caihong\narchitecture=aarch64\ndistribution=fedora\nfedora_release=45\ndesktop=kde\nlogin_manager=plasmalogin\nvideo_backend=qcom-vaapi\n' > "$rootfs/etc/caihong-rootfs-build-info"
printf 'optional_denial=%s\n' "$include_denial" >> "$rootfs/etc/caihong-rootfs-build-info"
if (( include_denial )); then
    chroot "$rootfs" rpm -q --qf 'denial_package=%{NAME} %{VERSION}-%{RELEASE}.%{ARCH}\n' denial denial-flutter-engine >> "$rootfs/etc/caihong-rootfs-build-info"
fi
printf 'copr=%s\nselinux_mode=%s\nkernel_release=%s\n' "$copr_repo" "$selinux_mode" "$kernel_release" >> "$rootfs/etc/caihong-rootfs-build-info"
if [[ -n $local_rpm_dir ]]; then printf 'package_source=local-ci\n' >> "$rootfs/etc/caihong-rootfs-build-info"; fi
cat "$copr_installed" >> "$rootfs/etc/caihong-rootfs-build-info"
for revision in ROOTFS_SOURCE_COMMIT RPM_SOURCE_COMMIT; do
    value=${!revision:-}
    if [[ -n $value ]]; then
        [[ $value =~ ^[0-9a-f]{40}$ ]] || fail "invalid source revision: $revision"
        printf '%s=%s\n' "${revision,,}" "$value" >> "$rootfs/etc/caihong-rootfs-build-info"
    fi
done
chmod 0644 "$rootfs/etc/caihong-rootfs-build-info"
rm -f -- "$rootfs/etc/machine-id"; : > "$rootfs/etc/machine-id"
"$project_dir/scripts/verify-fedora-rootfs.sh" "$rootfs"
# Keep the build-only emulator until target rpm queries finish on x86 hosts.
rm -f -- "$rootfs/usr/bin/qemu-aarch64-static"

used_bytes=$(du -sx --block-size=1 "$rootfs" | awk 'NR == 1 { print $1 }')
percent_free=$((used_bytes * image_slack_percent / 100)); minimum_free=$((image_min_free_mib * 1024 * 1024))
free_bytes=$((percent_free > minimum_free ? percent_free : minimum_free)); required_bytes=$((used_bytes + free_bytes))
round_bytes=$((256 * 1024 * 1024)); image_bytes=$(((required_bytes + round_bytes - 1) / round_bytes * round_bytes))
printf 'expanded_ext4_bytes=%s\n' "$image_bytes" >> "$rootfs/etc/caihong-rootfs-build-info"
install -m 0644 "$rootfs/etc/caihong-rootfs-build-info" "$release_dir/caihong-rootfs-build-info"
echo "expanded ext4 image size: $image_bytes bytes"
mkdir -p "$image_mount"; truncate -s "$image_bytes" "$raw_image"
mkfs.ext4 -q -F -L linux -m 0 -E lazy_itable_init=0,lazy_journal_init=0 "$raw_image"
mount -o loop "$raw_image" "$image_mount"; image_mounted=1
rsync -aHAX --numeric-ids "$rootfs/" "$image_mount/"; sync -f "$image_mount"
umount "$image_mount"; image_mounted=0; e2fsck -fn "$raw_image"
rm -rf -- "$rootfs"
[[ $(blkid -s LABEL -o value "$raw_image") == linux ]] || fail "wrong ext4 label"
# Verify the *actual* flash payload, not merely the pre-conversion ext4.
# Keep normal img2simg mode: zero-filled blocks must be represented as data,
# not filesystem holes that can leave stale bytes on a reused partition.
raw_sha256=$(sha256sum "$raw_image" | awk '{print $1}')
printf 'raw_ext4_sha256=%s\n' "$raw_sha256" >> "$release_dir/caihong-rootfs-build-info"
roundtrip="$work_dir/roundtrip.ext4"
if (( sparse_image )); then
    img2simg "$raw_image" "$temporary"
    simg2img "$temporary" "$roundtrip"
    cmp "$raw_image" "$roundtrip" || fail "sparse image roundtrip differs from source ext4"
else
    mv "$raw_image" "$temporary"
    cp --reflink=auto --sparse=always "$temporary" "$roundtrip"
fi
echo "checking filesystem integrity of final flash payload"
e2fsck -fn "$roundtrip"
# Test growth on an expendable copy only; never alter the packed image.
# This demonstrates e2fsprogs can enlarge the image after flashing, without
# claiming to reproduce the tablet firmware or its kernel.
echo "testing ext4 growth on a larger disposable backing file"
truncate -s "$((image_bytes + 4 * 1024 * 1024 * 1024))" "$roundtrip"
mount -o loop "$roundtrip" "$image_mount"; image_mounted=1
growth_device=$(findmnt -nro SOURCE -T "$image_mount")
[[ $growth_device == /dev/loop* ]] || fail "growth test did not use a disposable loop device"
resize2fs "$growth_device"
sync -f "$image_mount"
umount "$image_mount"; image_mounted=0
e2fsck -fn "$roundtrip"
rm -f "$roundtrip"
mv -- "$temporary" "$output"
echo "created Fedora rootfs: $output"; du -h "$output"; sha256sum "$output"
