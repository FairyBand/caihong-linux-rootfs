# libcamera BPS 路径：来源核验阻塞

## 当前目标

让 OnePlus Pad Pro 前后摄在 Fedora 上通过 PipeWire、GNOME Camera、qcam 和 OBS 工作，采用硬件 ISP，不依赖 SoftISP。Plasma Camera 不作为 GNOME 环境的验收项。

## 核验结论

目前不能执行 Fedora RPM 移植：文档所称已验证的 ICP/BPS 驱动和 libcamera 控制实现，未出现在当前公开构建输入或发布模块包中。仅把 `-Dipas` 改为空、删掉 IPA 文件或写入 BPS build-info 都不能建立硬件通路。

- libcamera `caihong-camera` 分支当前提交为 `66fe661132c79267bb6d1fcf3b0a49eb1439c7ce`；Osilvfe 仓库可见的 `master` 为 `d48b72e710fb1a72b0d291b912c179c93619e1d8`。两者历史均不含文档引用的 `e2583ebf2`、`0b0479ef2`。`caihong-camera` 的 Simple pipeline 匹配 `qcom-camss` 并创建 `SoftwareIsp`；Meson 的 SoftISP 编译条件由 `pipelines.contains('simple')` 决定，不因 `-Dipas=` 为空自动关闭。
- 内核 `caihong-v7.2` 全历史当前头为 `8ad1569fc902e99ed646d1d698c4ee5378ee6ed0`，不是浅克隆。全历史中未找到文档引用的 `fc2d40df549f`、`0f1840719cc1`、`2a6e69470beb`、`4e8ac745d93b`，也没有 ICP/BPS 驱动源。源码树和当前 `modules-current` 只有 qcom-camss、sc820cs、sc1320cs 等相机模块。
- 已发布 `release/caihong-kernel-modules-7.2.0-00055.g8ad1569fc902.fc44.aarch64.rpm` 的文件清单包含 `qcom-camss.ko`、`sc820cs.ko`、`sc1320cs.ko`，不含 ICP/BPS 模块。
- `scripts/install-caihong-modules.sh` 的模块根列表和 `scripts/verify-caihong-release.py` 的 `REQUIRED_MODULES` 均没有 ICP/BPS；这与 [`CAMERA_HARDWARE_ISP.md`](../CAMERA_HARDWARE_ISP.md) 声称发布验证器会检查这些模块不一致。
- BPS striping 表存在于 `firmware/qcom/sm8650/`，且 [`firmware/SOURCE.md`](../firmware/SOURCE.md) 将其描述为 Camera ICP/BPS 驱动的运行时输入。表格不是驱动实现或可用的 V4L2/libcamera 接口。
- Rootfs 提交 `95a5596` 添加的是文档/metadata 与验证断言，没有相机内核模块实现；`24174d5` 添加硬件 ISP 文档及静态 build-info/验证字段，也没有驱动或 libcamera pipeline 实现。

## 恢复实施所需证据

请先提供以下任一组可复核输入：

1. 实际工作的 Arch Linux ARM 发布所用的 kernel/libcamera 仓库 URL、分支和完整 commit IDs；相关 BPS 模块源码或可审计的预编译模块及其 ABI 对应关系；与之匹配的固件版本和校验值。
2. 若驱动位于未公开或单独的仓库，提供该仓库/归档及其构建说明，并给出与验证过的 kernel release、libcamera commit 对应的模块文件清单。
3. 一份可复现的成功发布 manifest，至少包含内核 commit/config、模块 RPM 内容清单、libcamera commit/build-info、固件校验值，以及前后摄硬件输出验证日志。

拿到实际输入后再比较 Arch 与 Fedora 的源码、包依赖和构建配置；然后才能判断是仅修 RPM/rootfs overlay，还是还需补充独立内核模块来源。届时验收仍限定为 PipeWire camera node、GNOME Camera、qcam、OBS 和前后摄有效硬件处理帧。

## 当前工作区状态

- Copr spec 草稿已撤回，`caihong-fedora-rpms` 工作树干净；未构建 RPM、未触发 Copr。
- 未修改 rootfs 中跟踪的传感器 YAML、内核、固件或 rootfs verifier。
- 平板 SSH 当前不可达（`No route to host`），没有设备改动或实机验证。
