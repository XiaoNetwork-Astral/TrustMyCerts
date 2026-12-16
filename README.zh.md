# Trust My Certs

[English](README.md) | 中文

一个将自定义 CA 证书加入系统信任库的 Android root 模块。

## 使用

1. 在 root 管理器中安装 `trust-my-certs-v1.1.0.zip`，然后重启。
2. 每个文件放一张 CA 证书，存到 `/data/adb/trust_my_certs/cert/`。支持 `.pem`、`.crt`（PEM 或 DER）及 Android 的 `.0` 文件。
3. 在 Magisk 28.0+ 或 KernelSU 中点「执行」重新扫描。没有按钮或提示要重启时，直接重启。

只导入你信任的 CA。目标环境为 Android 7–16、Magisk／KernelSU／APatch；1.1.0 尚未进行真机验证。

## 从源码构建

```sh
./build.sh
```

需要 Go 和 zip，安装包生成在 `dist/`。

## 许可证

[Apache License 2.0](LICENSE)

感谢 [MoveCertificate](https://github.com/ys1231/MoveCertificate)、[adguardcert](https://github.com/AdguardTeam/adguardcert) 和 [LSPosed](https://github.com/LSPosed/LSPosed)。
