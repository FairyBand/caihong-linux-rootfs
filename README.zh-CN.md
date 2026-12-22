# Caihong Fedora 45 KDE 预览版

本分支重新构建 **Fedora 45 AArch64 / KDE Plasma Wayland**，保留原 Fedora 44 与 main 分支。源镜像采用 Fedora 官方 KDE 45-1.4 ARM raw 镜像及固定 SHA-256，目标仍为能从 Android boot 执行的 ext4 direct-root。内核固定上游 7.3 设备分支 `176d74a46def`，设备支持来自独立的 `fedora45-kde` RPM 分支。

新版本选择性引入上游待机、UFS、Pogo、ADreno、触控及手写笔映射适配，保留硬件 ISP，并使用 qcom VA-API 驱动、Fedora FFmpeg + RPM Fusion Free 编解码器及 OBS 标准 VA-API，不再维护私有 V4L2 补丁。Droidloom ARM64 和 KDE OSK 分开打包验证，默认不会启动 Android 容器或未经真机验证的锁屏集成。

**只从新分支运行预览构建工作流，结果为 CI 临时产物，未发布正式镜像，绝不更新原有 Copr 或 rolling kernel-payload tag。** 当前云端只能做构建与代码级验证；不能代替实际平板的开机、图形、输入和功耗测试。

切勿直接刷写或更改分区。保留现有 Android/Linux，真机验收前独立确认备份、Linux 分区容量和启动槽位。详细构建步骤见 [README.md](README.md)。
