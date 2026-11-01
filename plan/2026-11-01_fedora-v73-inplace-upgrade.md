# Fedora 7.2 → 7.3 就地升级：进度与 `dnf upgrade` 阻塞

记录日期：2026-11-01。状态：**升级未完成**。Copr 侧的目标版本已全部构建成功，但平板上的 `sudo dnf upgrade --refresh` 无法把事务做完。按使用方要求，这次只记录问题和现状，不再继续修这个问题。

这份记录补充 [2026-11-01 的适配记录](2026-11-01_fedora-v73-hardware-isp.md)。那份记录覆盖构建、打包和发布；这份覆盖实机升级这一步。使用方已经否决重新烧写 rootfs 镜像（会清掉 Linux 数据），所以这台平板的升级路径只有就地升级：刷新 Copr 用户态，再单独写当前槽位的 boot 镜像。

## 安全边界

- 只允许动当前槽位的 boot 分区和 `linux` 分区。
- 不碰底层 ARM64/Android 分区。不动 `userdata`。不用 fastboot 写 `linux` 或 `userdata`。
- 不重新烧写 rootfs 镜像。`/home`、已装软件、ext4 `linux` 文件系统都要保留。
- 本次诊断全程只读，另外跑过 `dnf upgrade --refresh --assumeno` 和 `dnf upgrade -y --setopt=tsflags=test`。**没有安装任何包，没有写 boot 分区，没有写任何其他分区。**

## 平板现状

通过 SSH（`nijika@192.168.31.213`）读到的状态：

| 项 | 值 |
| --- | --- |
| 系统 | Fedora 44 Workstation（aarch64） |
| 内核 | `7.2.0-00055-g8ad1569fc902` |
| 根文件系统 | `/dev/sda15`，ext4，LABEL=`linux`，PARTLABEL=`linux` |
| 容量 | 126G，已用 15G，可用 112G |
| 仓库 | `copr:copr.fedorainfracloud.org:fairyband:caihong`、`fedora`、`fedora-cisco-openh264`、`updates`（releasever 44） |
| 日志 | `/var/log/dnf5.log`（没有 `/var/log/dnf.log`） |

已安装的 Caihong 包（都还是 7.2 时代的版本）：

- `libcamera-0.7.2-102.caihong.fc44.aarch64`
- `caihong-kernel-updater-0.1.0-101.caihong.fc44.noarch`
- `caihong-firmware-0.1.0-102.caihong.fc44.noarch`
- `caihong-device-support-0.1.0-101.caihong.fc44.aarch64`
- `caihong-audio-0.1.0-101.caihong.fc44.noarch`
- `caihong-ssc-0.1.0-101.caihong.fc44.aarch64`

`caihong-kernel-payload` **没有安装**。7.2 的内核 Image、DTB、boot 镜像和模块是直接烘进镜像的文件，不是 RPM 内容，所以 `dnf upgrade` 不会把它们升级掉，payload 必须单独 `dnf install`。

另外还装着 `libcamera-ipa-debuginfo-1:0.7.2-102.caihong.fc44.aarch64`。这就是下面那个阻塞的直接原因。

## 阻塞：`libcamera-ipa-debuginfo` 把 `libcamera-debuginfo` 钉在 102

`sudo dnf upgrade --refresh --assumeno` 会打印一个 Problem 然后退出 1。`/var/log/dnf5.log` 里的原文：

```
ERROR   Problem: installed package libcamera-ipa-debuginfo-1:0.7.2-102.caihong.fc44.aarch64
        requires libcamera-debuginfo(aarch-64) = 1:0.7.2-102.caihong.fc44, but none of
        the providers can be installed
```

同一个 Problem 对仓库里的 100 / 101 / 102 三个 `libcamera-ipa-debuginfo` 各出现一次。

原因是 103 这一版把 `libcamera-ipa` 子包整个删掉了（硬件 ISP 不编 IPA），所以 103 里**没有** `libcamera-ipa-debuginfo`，也没有能接替它的包。而设备上那份 102 的 `libcamera-ipa-debuginfo` 带着一条精确依赖 `libcamera-debuginfo = 1:0.7.2-102.caihong.fc44`；升级要把 `libcamera-debuginfo` 换到 103，两条就冲突了。DNF 于是把 102 整套当成唯一可行的候选，`libcamera` 主包也就升不到 103。

已经核对过 Copr 仓库的 primary metadata，确认这不是镜像或元数据没刷新的问题：

- `libcamera-ipa`、`libcamera-ipa-debuginfo` 只有 100、101、102 三个版本，**没有 103**。
- `libcamera`、`libcamera-debuginfo`、`libcamera-debugsource`、`libcamera-devel`、`libcamera-gstreamer`、`libcamera-qcam`、`libcamera-tools` 都有 103。

也就是说这个死锁在仓库侧是真实存在的，不是本地缓存。

规格里现有的一行 `Obsoletes: libcamera-ipa < 1:0.7.2-103.caihong` 只覆盖 `libcamera-ipa`，**不覆盖 `libcamera-ipa-debuginfo`**。这是这次阻塞的包装侧根因。`libcamera-ipa-debuginfo` 只是调试符号，删掉它不影响相机功能。

## 使用方那次 `dnf upgrade --refresh` 的实际结果

pid `[16289]`，2026-11-01 14:40:43 UTC（22:40 CST）启动：

1. 打印上面那个 Problem。
2. 继续下载。大量来自 `http://mirrors.tuna.tsinghua.edu.cn/`（IP `2402:f000:1:400::2`）的请求返回 `Status code: 403`，例如 `ibus-setup`、`ibus-anthy`、`javascriptcoregtk4.1`、`papers`。
3. 14:42:53 UTC 日志轮转，`dnf5.log.1` 变成当前 `dnf5.log`，同一个 pid 还在下载。
4. 14:45:28 UTC：`RPM callback verify stop, total 836`，紧接着 `RPM callback transaction start, total 1655`；14:45:29 UTC `transaction stop, total 1655`。
5. 之后**没有任何** ERROR、scriptlet 或 file conflict 行。
6. `dnf history` 没有新增记录，所以 rpmdb 没有提交，什么都没装上。

`journalctl` 在 22:44–22:46 CST 区间没有 oom、killed 或 segfault。

需要说明的是：事务在 1 秒内从 start 走到 stop、且不留错误行，这一点没有查到确定原因。日志在轮转边界附近，pid 16289 的结尾不完整，而平板现在已经离线，无法再复现。**不要**把 `--assumeno` 的退出码 1 当成"包已经装上了"——它什么都没装。

Tuna 那些 403 是下载阶段的镜像错误，和求解器的这个 Problem 是两件独立的事。

## 建议的处置（未执行）

按使用方要求，这些都没有做，只记下来备查：

1. 先删掉那份调试符号包：
   ```sh
   sudo dnf remove libcamera-ipa-debuginfo
   ```
   同时确认 `libcamera-ipa` 是否还在（`rpm -q libcamera-ipa`）。它不该被 103 的 `Obsoletes` 之外的任何东西挡住，但在这台机器上是否已删没有核实。
2. 重跑 `sudo dnf upgrade --refresh`，先加 `--assumeno` 看一遍事务。预期如果解开了：`libcamera 1:0.7.2-103`（顺带 retire `libcamera-ipa`）、`caihong-device-support 0.1.0-105`、`caihong-firmware 0.1.0-105`、`caihong-audio 0.1.0-104`、`caihong-ssc 0.1.0-104`、`caihong-kernel-updater 0.1.0-102`。
3. 包装侧永久修法：把 `SPECS/libcamera-caihong.spec` 的 `Obsoletes` 扩到 debuginfo，例如再加一行 `Obsoletes: libcamera-ipa-debuginfo < 1:0.7.2-103.caihong`。这样下一版 Copr 构建会自动清掉，不需要手动删。
4. 只有 RPM 事务真的落地之后，才谈写 boot：`sudo dnf install caihong-kernel-payload`（`7.3.0_gad6d37f6d42a-1.caihong`），再 `sudo caihong-kernel-install`，`sudo systemctl enable --now caihong-keyboard.service`，普通用户跑一次 `systemctl --user daemon-reload`，最后重启一次，确认 `uname -r` 是 `7.3.0-gad6d37f6d42a`。

装 payload RPM 本身**不写块设备**，它只是把 Image、DTB、boot 镜像和模块放到 `/usr/lib/linux-caihong`。写 boot 是 `caihong-kernel-install` 单独触发的一步。这两件事不要混为一谈。

## 当前实际进度

- 构建、打包、发布：完成。Copr `fedora-44-aarch64` 目标包全部成功，仓库元数据 2026-11-01 14:27 UTC 已更新。
- 就地升级：**卡在上面的求解器 Problem，一个包都没装**。平板仍是 7.2 内核 + libcamera 102。
- 平板从 15:08 UTC 起 ping 不通、ARP 记为 FAILED、SSH 报 `No route to host`，判断是关机或休眠。设备恢复在线后才能继续验证。
- 硬件 ISP、休眠后的 USB 与充电、蓝牙键盘、手写笔充电、Wi-Fi、Iris 编码，全都还没在 7.3 上验证过。
