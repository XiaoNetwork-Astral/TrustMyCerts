# Trust My Certs

把自己信任的 CA 加入 Android 系统信任库。只导入你确认过来源的 CA；系统信任的 CA 会影响设备上多个应用。

项目目标为 Android 7–16（API 24–36），支持 Magisk、KernelSU 和 APatch 的开机脚本。最初版本在 Android 16 类原生系统验证过；本次改动的 Android 真机兼容性仍需验证。

## 使用

1. 从 [Releases](https://github.com/XiaoNetwork-Astral/TrustMyCerts/releases) 下载模块 ZIP，从 root 管理器刷入后重启。
2. 把 CA 放进 `/data/adb/trust_my_certs/cert`。支持旧的哈希文件名（如 `9a5ba575.0`）及 `.pem`、`.crt`，内容可以是单张 PEM 或 DER CA。证书链、私钥、非 CA 和符号链接不会作为证书导入。模块只读取用户原文件，另生成自己用的 PEM 副本。
3. 在新版 KernelSU 或 Magisk 28.0+ 的模块卡片点「执行」，让模块重新扫描。已经由模块建立的挂载会在原目录中更新，不重新叠挂。若本次开机没有建立挂载且管理器与系统不在同一个挂载视图，首次添加要重启设备。旧版 Magisk 和未验证执行按钮的其他管理器使用重启。
4. 更新后重开目标 App，重新建立 TLS 连接验证。运行中的应用可能继续用旧的信任缓存，有些系统仍需重启。模块无法让采用私有信任库或其他验证规则的 App 自动信任新 CA。

要移除自己导入的 CA，从证书目录移走对应文件并重新执行或重启。坏文件会使本次应用失败，原来的证书状态不变。模块不写系统分区；停用后重启会清掉本模块的挂载。

## 挂载与日志

- Android 7–13 使用 `/system/etc/security/cacerts`；Android 14+ 使用 Conscrypt 的 APEX CA 目录，仅当版本化路径指向同一原目录时才考虑同步绑定。
- KernelSU 的旧版 Android 路径在 `post-mount` 阶段处理，以便读取元模块挂载后的视图。不要求安装元模块，也不把模块自己的绑定交给元模块。目标 CA 目录已被其他模块直接挂载时会停止，而不是覆盖或解挂。
- 没有新增 CA 时不开新挂载。应用失败时只回滚本模块刚创建的绑定。热重载保留系统原有 CA，按证书内容去重，并为不同证书的同哈希分配不同编号。不调用 Shamiko 或其他模块做清理。
- 日志位于 `/data/adb/trust_my_certs/log/`，包括开机应用、手动重载和开机后自检。自检查的是 `system_server` 视角能否读到预期证书，不代表应用实际接受证书。日志不输出证书内容。

## 配置与打包

`/data/adb/trust_my_certs/config.sh` 可配置 `LOG_RETENTION` 和 `CUSTOM_CERT_DIR`。自定义目录应为 `/data/adb` 下由 root 控制、其他用户不能写的实际目录，不使用共享存储或临时上传目录。更新时先校验模块内容、备份旧配置和用户文件（不复制运行数据与日志），再原子替换默认配置；用户证书不被覆盖。备份目录后缀带时间与随机数。

构建需要标准 Go 工具链（CI 使用 Go 1.26）、Bash、zip 和 SHA-256 工具；测试另外需要 OpenSSL 和 Python 3。设备不需要安装 Go 或 OpenSSL。

```bash
sh tests/run.sh
./build.sh
```

构建产物在 `dist/`。CI 检查脚本、主机测试、四种 Android 常见架构的辅助程序和 ZIP 校验值，不自动发版，也不替代真机挂载及 TLS 验收。

## 致谢

- [ys1231/MoveCertificate](https://github.com/ys1231/MoveCertificate) 和 [AdguardTeam/adguardcert](https://github.com/AdguardTeam/adguardcert) 提供了部分核心思路。
- [LSPosed](https://github.com/LSPosed/LSPosed) 提供了模块自校验相关思路。
- 感谢报告问题的使用者。

许可证：Apache License 2.0。
