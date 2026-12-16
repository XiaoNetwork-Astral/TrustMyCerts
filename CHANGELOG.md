# Changelog

## 1.1.1

- 启动时没有自定义 CA 也会挂载系统证书，首次添加后可直接点「执行」重载。
- Android 14 及以上的 Conscrypt APEX 证书目录不存在或为空时，回退到系统证书目录。
- 恢复按事件和时间命名的日志，精简输出，每类默认保留最近 5 份。

[完整发布说明](https://github.com/XiaoNetwork-Astral/TrustMyCerts/releases/tag/1.1.1)

## 1.1.0

- 直接导入 PEM、DER CA，兼容带证书说明的 Android `.0` 文件。
- 在支持的 Magisk / KernelSU 管理器中按「执行」重新扫描证书。
- 重载复用已有挂载，遇到目标挂载冲突时保留现状。

[完整发布说明](https://github.com/XiaoNetwork-Astral/TrustMyCerts/releases/tag/1.1.0)
