# Trust My Certs

Trust My Certs 是一个 Android root 模块，把你指定的 CA 证书加入系统信任库。直接放入 `.pem` 或 `.crt`，无需手动转换或计算文件名。

[下载模块](https://github.com/XiaoNetwork-Astral/TrustMyCerts/releases/latest) · [更新记录](https://github.com/XiaoNetwork-Astral/TrustMyCerts/releases)

## 快速开始

1. 从 Releases 下载 `trust-my-certs-v1.1.0.zip`，不要选 GitHub 自动生成的源码压缩包。
2. 在 root 管理器里安装，重启后把 CA 证书放进 `/data/adb/trust_my_certs/cert/`。
3. 在 Magisk 28.0+ 或带操作按钮的 KernelSU 里，打开模块卡片，点「执行」重新扫描。没这个按钮，或提示需要重启时，重启设备。
4. 重新打开目标应用并发起新的 HTTPS 连接，确认它用上了新 CA。

支持单张 PEM、DER CA，以及 Android 的哈希命名文件（如 `9a5ba575.0`，可带官方格式的证书说明）。模块生成独立副本，不改原文件，也不覆盖系统 CA。移除证书时，移走目录里的所有副本并重新扫描。

**只导入你信任的 CA。** 多个应用可能接受它签发的证书。不要把私钥放入证书目录。

## 支持范围

目标为 Android 7–16（API 24–36），提供 Magisk、KernelSU 和 APatch 开机脚本；1.1.0 的挂载与重载尚未在 Android 真机验证。

模块只管理自己的挂载。旧版 Android 上会等 KernelSU 的模块挂载阶段结束再处理；不自动切换元模块，也不接管其他模块已直接挂载的 CA 目录。首次挂载可能仍要重启。使用独立信任库的应用不一定接受新增 CA。

## 配置与排查

配置文件：`/data/adb/trust_my_certs/config.sh`。

```sh
CUSTOM_CERT_DIR="/data/adb/trust_my_certs/cert"
LOG_RETENTION=5
```

自定义目录应在 `/data/adb/` 内，由 root 管理且其他用户不可写，不使用符号链接。升级会先备份配置和用户文件，再恢复默认配置；自定义过目录的用户需重新设置 `CUSTOM_CERT_DIR`。

日志在 `/data/adb/trust_my_certs/log/`。导入失败看 `boot.*` 或 `reload.*`；`boot-completed.*.log` 核对的是系统进程能否读取证书，不代表应用已信任。要停用挂载，在管理器中禁用模块后重启。

## 从源码构建

在 Linux 上准备 Go、Bash、zip 和 SHA-256 工具。测试还需要 OpenSSL 和 Python 3；手机无需安装 Go 或 OpenSSL。

```sh
sh tests/run.sh
./build.sh
```

安装包在 `dist/`。CI 检查脚本、主机回归、四种架构的构建和 ZIP 校验。

## 致谢

证书挂载思路参考了 [MoveCertificate](https://github.com/ys1231/MoveCertificate) 和 [adguardcert](https://github.com/AdguardTeam/adguardcert)，文件校验参考了 [LSPosed](https://github.com/LSPosed/LSPosed)。

[Apache License 2.0](LICENSE)
