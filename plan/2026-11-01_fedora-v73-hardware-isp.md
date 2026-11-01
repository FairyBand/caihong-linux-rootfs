# Fedora 适配 caihong-v7.3 与硬件 Camera ICP/BPS

状态：升级**未完成**。Copr 目标包已全部构建成功，但实机 `dnf upgrade` 卡在 `libcamera-ipa-debuginfo` 的依赖死锁上，一个包都没装。使用方要求只记录问题和现状，不再继续修。见 [7.2 → 7.3 就地升级记录](2026-11-01_fedora-v73-inplace-upgrade.md)。

这份记录取代 [2026-10-21 的阻塞笔记](2026-10-21_libcamera-upstream-hardware-isp.md)。那份笔记依据的是当时公开的 `caihong-v7.2`（`8ad1569fc902`）和 FairyBand libcamera `66fe6611` / `6ec90877`：里面没有 ICP/BPS 驱动，simple pipeline 会建 `SoftwareIsp`。那些输入已经过时。`CAMERA_HARDWARE_ISP.md` 里写的 Linux `fc2d40df549f` 等提交不在 Fedora 当时跟踪的 7.2 历史上，不能当作这次构建的来源。

## 结论

- 相机正式路径是硬件 ISP：传感器 RAW10 经 `qcom-camss` 进 Camera ICP/BPS，输出 NV12M，再由 libcamera / PipeWire / GNOME Snapshot 使用。
- **保留 libcamera，只去掉软件 ISP。** 上游 `caihong-camera` 的 `b297636af143` 仍然是硬件 ISP 的用户态驱动（AE/AWB 在 simple pipeline 里，不编 IPA）。libcamera 本身不能删。
- 不携带 FairyBand `38ca4ecae71f`、`6ec90877cc29`。那两笔修的是 soft-IPA proxy / PipeWire 启动路径，硬件 ISP 构建不再编译它们。
- 没有需要从内核里删掉的软件 ISP 模块。`qcom_camss`、`sc820cs`、`sc1320cs` 继续给 BPS 供 RAW。`qcom_camera_icp` 有设备树匹配；`qcom-camera-icp-bps` 是配套辅助驱动。两者都不进 `modules-load.d`，与上游一致。`qcom_camera_icp.ko` 和 `qcom-camera-icp-bps.ko` 必须来自同一次内核构建。
- `qcom-camera-native.ko` 留在完整 payload 里，但不自动加载；只在模块参数 `enable=1` 时探测。
- 用户态继续走 Copr `fairyband/caihong`，不改用上游 Arch/Armada 打包。保留 Fedora SELinux 片段，以及镜像不装 Plasma Camera / qcam 的策略。qcam 子包仍可单独构建。
- 不合并整个 `origin/main`。只继承与 Fedora 不冲突的 rootfs 改动。KWin 缩放触摸校准（`caihong-display-input`，`f67abe5`）没有移植；内核 `d77795691ff4` 的缩放输入模式在 GNOME 上仍是缺口。

## 已核实的构建输入

| 项 | 值 |
| --- | --- |
| 内核仓库 / 引用 | `https://github.com/Osilvfe/linux.git`，`LINUX_REF=caihong-v7.3` |
| 内核提交 | `ad6d37f6d42afd50804927a0dde273b7daa00c52` |
| `release/KERNEL_RELEASE` | `7.3.0-gad6d37f6d42a` |
| payload | `release/caihong-kernel-payload-7.3.0_gad6d37f6d42a.tar.zst` |
| payload SHA256 | `42c04dab048c9a72180f662514bbd4d86c16256ed8057e9f8cd682d43e1a2e1d` |
| libcamera | `https://github.com/Osilvfe/libcamera.git`，`b297636af143a0080a9a05db3eef17e1e279e36e` |
| rootfs 分支 | `fedora` @ `d034c7869ea6046de97d7779156cc9f0ec35d087`，已推送到 `fairyband` |
| Copr 规格仓库 | `caihong-fedora-rpms` `master` @ `9701490`，已推送。`.github/workflows/sync-rootfs.yml` 和 `scripts/sync-rootfs.sh` 仍未跟踪，不进这次提交 |

`dependencies.env` 已指向 `caihong-v7.3`。`build/dependencies.resolved.env` 解析到上面的内核提交。内核输出目录在这次 7.3 构建前清空过。交叉编译器是 `aarch64-linux-gnu-gcc`。

7.3 配置里 SELinux 片段已生效：`CONFIG_SECURITY_SELINUX=y`，`CONFIG_DEFAULT_SECURITY_SELINUX=y`，`CONFIG_LSM` 含 `selinux`。片段文件是 `packaging/kernel/caihong-fedora-selinux.config`。

`modules-current` 里核对过的相机相关文件：

- `.../camss/qcom-camss.ko`（modprobe 名是 `qcom_camss`，文件名带连字符）
- `.../remoteproc/qcom_camera_icp.ko`
- `.../camera-icp/qcom-camera-icp-bps.ko`
- `.../camera-icp/qcom-camera-native.ko`
- `.../media/i2c/sc820cs.ko`、`sc1320cs.ko`
- `.../clk/qcom/camcc-sm8650.ko`

## rootfs 仓库改动（已提交 `d034c78`）

相对当时的 `69ddb19`，这些改动在 `d034c7869ea6`：

- 删除 `rootfs/caihong/usr/share/libcamera/ipa/simple/sc820cs.yaml` 和 `sc1320cs.yaml`。
- `scripts/package-fedora-rootfs.sh`：Copr 排除 `libcamera-ipa`；预装 `python3-gobject`；清掉软件 ISP 残留（`ipa_soft_simple.so`、`soft_ipa_proxy`、两份传感器 YAML）；不再把 `caihong_pen_power.ko` 复制到 `/usr/local/lib/caihong/`；启用 `caihong-keyboard.service`。仍排除 `plasma-camera` 和 `libcamera-qcam`。
- `scripts/verify-fedora-rootfs.sh`：要求 Copr 元数据里有 `libcamera` 和 `libcamera-gstreamer`，拒绝 `libcamera-ipa`；拒绝软件 ISP 文件；要求 `/usr/share/caihong/libcamera-build-info` 含 `software_isp=disabled` 和 `isp_backend=qcom-camera-icp-bps`。
- `packaging/linux-caihong/install-current-slot`：激活模块后删除旧的 `/usr/local/lib/caihong/caihong_pen_power.ko`，改为使用当前模块树。
- `caihong-pen-charge.service` 的存在条件改为当前内核模块树里的 `caihong_pen_power.ko*`。
- `caihong-pen-charge` 改为 `modprobe caihong_pen_power`，并且只卸载本次加载的实例。
- `caihong-adbd-run`：按 UDC `configured` 判断连接，worker 丢失累计 25 次（0.2 秒一轮）后退出，未配置时清零计数。这是继承的 ADB 早断恢复。
- 已包含在 `d034c78`：`usr/local/sbin/caihong-keyboard`、`caihong-keyboard.service`、`etc/dbus-1/system.d/org.caihong.Keyboard1.conf`（设备 `22d9:3869`，PyGObject/BlueZ，不是 Plasma 专用）、以及 `app` / `background` / `session` 三个 user slice 的 `50-caihong-scheduling.conf`。

`plan/` 在这次记录之前已经未跟踪，里面是 10 月 21 日的阻塞笔记。

## Copr 规格改动（已提交 `f3f6a18`）

仓库：`/home/kagami/文档/caihong-fedora-rpms`。推送前 `make spec-check` 通过。远程先有一笔无关的 ffmpeg dist-git 同步 `4ee8dc8`，本地提交变基后推送，没有改 ffmpeg。

- `SPECS/libcamera-caihong.spec`：`1:0.7.2-103.caihong`，源为 Osilvfe `b297636af143`。`-Dipas=`、`-Dsoftisp-gpu=disabled`。删除 `libcamera-ipa` 子包，`Obsoletes: libcamera-ipa < 1:0.7.2-103.caihong`。build-info 写入硬件 ISP 字段，并删构建产物里的软件 ISP 文件。qcam 子包保留，镜像仍不安装。
- `SPECS/caihong-device-support.spec`：`0.1.0-105.caihong`，`rootfs_commit` 为 `d034c7869ea6`。安装键盘服务、D-Bus policy、三个 user slice drop-in；`Requires: python3-gobject`。preset 启用 `caihong-keyboard.service`。
- `SPECS/caihong-audio.spec`、`caihong-ssc.spec`：`0.1.0-104.caihong`，同一 `rootfs_commit`。打包文件相对上一版没有功能变化。`SPECS/caihong-firmware.spec` 先跟着升到 104，但 `%check` 仍钉着合并前的 `vpu33_4v.mbn` 哈希 `f790c5fa…`，构建 `11240677` 失败。`9701490` 改为 `SHA256SUMS` 里的 `36fbfbc2a49bedbd5d6a2f8517625a801aa01c8498a60647f705796914523cc1`，Release `105.caihong`。两份文件同为 2339528 字节，只在末尾差 101 字节，合并 `08fa00f` 采用的是上游那份。
- `SPECS/caihong-kernel-updater.spec`：`0.1.0-102.caihong`。`SOURCES/install-current-slot` 安装 payload 后删除 `/usr/local/lib/caihong/caihong_pen_power.ko`。
- `SPECS/caihong-kernel-payload.spec`：`7.3.0_gad6d37f6d42a-1.caihong`。Source0 是 rootfs rolling release 上的扁平归档。`%setup -q -c` 解包；`%check` 把 `kernel-release` 里 RPM Version 不允许的字符换成下划线后与 `%{version}` 比较，并要求唯一模块目录等于 `uname -r`。`BuildArch: noarch`。不把 updater 版本钉死。
- `caihong-kernel-payload` 是在规格推送之后用 `copr add-package-scm` 加进 `fairyband/caihong` 的（`make_srpm`、`master`、webhook rebuild 打开），所以要单独 `build-package`，不能指望刚才那次 webhook。

`ffmpeg` 的 `auto_rebuild` 是关的，这次 push 没有重建它。`qbootctl` 和 `obs-studio-plugin-v4l2m2m` 规格没变，但 webhook 仍会重建。

## 已知缺陷

`scripts/verify-fedora-rootfs.sh` 曾经按文件名找 `qcom_camss.ko`。7.3 模块树里的文件是 `qcom-camss.ko`，检查已改成连字符。modprobe 名仍然是 `qcom_camss`，`scripts/install-caihong-modules.sh` 用的是这个名字，不要把它和 `.ko` 文件名混成一个。对 `modules-current` 里的音频模块和这五个相机模块做了同名 `.ko` 查找，全部能找到。

## 还没做

1. Copr 已成功，仓库元数据在 2026-11-01 14:27 UTC 更新。libcamera `11240675` `1:0.7.2-103.caihong`（没有 `libcamera-ipa`），device-support `11240676` `0.1.0-105.caihong`，kernel-updater `11240678` `0.1.0-102.caihong`，qbootctl `11240679`，ssc `11240680` `0.1.0-104.caihong`，audio `11240681` `0.1.0-104.caihong`，obs `11240682`，kernel-payload `11240684` `7.3.0_gad6d37f6d42a-1.caihong`，firmware `11240730` `0.1.0-105.caihong`。修固件哈希时先关掉了这些包的 webhook，只重建 firmware，然后再打开；`ffmpeg` 保持关闭。
2. ~~在本机用 root 跑 `scripts/package-fedora-rootfs.sh`。~~ 使用方已否决重新烧写 rootfs 镜像（会清掉 `/home`、已装软件和 `linux` 文件系统），这台平板的升级路径改为就地升级：刷新 Copr 用户态，再单独写当前槽位的 boot 镜像。脚本仍会调用 `scripts/verify-fedora-rootfs.sh`，非交互 `sudo` 读不到指纹的问题也还在，但这一步对本机升级已不是必需。

3. 实机确认：前后摄硬件 ISP（`cam` / Snapshot）、休眠后的 USB 与充电、蓝牙键盘功能键、手写笔充电、Wi-Fi、Iris 编码。是否做 GNOME 版的缩放模式触摸校准，留给使用方决定。

> 实机就地升级卡在 `libcamera-ipa-debuginfo` 的依赖死锁上，`dnf upgrade` 一个包都没装。细节、证据和备查处置见 [7.2 → 7.3 就地升级记录](2026-11-01_fedora-v73-inplace-upgrade.md)。
