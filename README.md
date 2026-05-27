# Trust My Certs

把用户 CA 提升为系统 CA

纯手写、无 AI 参与，之前搜到的几个模块要么太老，要么太臃肿，要么不合我意，干脆自己措了一个

支持 Android 7 ~ 16（API 24 ~ 36），KernelSU / Magisk / APatch 理论上都能用（Magisk 需要 20.4 及以上）

开发者本人在自己的 Android 16 类原生系统上测试通过

## 如何使用？

0. 准备一台已经 root 的设备

1. 到 [Releases](https://github.com/BlueFunny19/TrustMyCerts/releases) 页面下载最新的模块包文件（名称为 `trust-my-certs-vX.Y.Z.zip`）

2. 在你的 Root 管理器里刷入这个模块

3. 第一次刷入并重启后会自创建 `/data/adb/trust_my_certs/cert` 目录，把你准备好的 CA 证书丢到里面去

   > 如果你不会将常规证书转换为 Android 系统 CA 证书，这里是教程：
   >
   > ```bash
   > # 文件名要符合 Android 的规矩：<subject_hash_old>.<index>
   > # 用 openssl 算一下 hash
   > openssl x509 -inform PEM -subject_hash_old -in your-ca.pem | head -1
   > # 假设输出是 9a5ba575，那么：
   > cp your-ca.pem /data/adb/trust_my_certs/cert/9a5ba575.0
   > ```
   >
   > 另外，如果你的证书是 DER 格式，请自己搜索转换方法，将其转换成 PEM 格式后再遵循上述命令转换成 Android 系统 CA 格式

4. 重启设备，齐活

## 原理

模块会先检测 Android 版本，不同版本选择不同的方式挂载：

- **Android 7 ~ 13（API ≤ 33）**：往 `/system/etc/security/cacerts` 上盖一层 tmpfs，再把系统自带的证书 + 你的证书一起拷进去
- **Android 14 ~ 16（API ≥ 34）**：把准备好的目录 bind mount 到 `/apex/com.android.conscrypt/cacerts` 上，顺带把版本化路径 `/apex/com.android.conscrypt@<版本号>/cacerts` 也一起 bind mount 掉

上述两种方式均会在每次重启时重新进行一次，如果你进行了 OTA 升级或者其他的什么更新导致系统 CA 发生了变动，理论上你重启下设备模块就会自动更新自己的缓存了

模块会在 `post-fs-data` 阶段进行挂载，SELinux context 会从原目录尝试继承，继承不到就回落到 `u:object_r:system_security_cacerts_file:s0`

开机完成之后 `boot-completed.sh` 会跑一遍自检，查一下 `system_server` 的 mount namespace 里看一眼挂载有没有掉、自定义证书是不是真的都在、hash 对不对得上，最后把结果写进日志

> 我不确定这会不会导致 mount 泄露啥的...毕竟我也不是什么大牛，我看大部分模块都是这么做的，应该不会导致什么问题...吧？
>
> 如果你真的遇到了这个模块导致的 mount 泄露问题的话，你可以在 Issue 里面提一下，我会尝试去解决一下

## 你可能想知道的小知识

### 配置文件

配置文件在 `/data/adb/trust_my_certs/config.sh`，可以改两个东西：

```sh
# 每类日志保留几份，默认 5 份
LOG_RETENTION=5

# 自定义证书目录，想挪地方可以改这个，例如改到 "/data/local/tmp/cert"
CUSTOM_CERT_DIR="/data/adb/trust_my_certs/cert"
```

改完下次重启生效

### 日志

日志会存放在 `/data/adb/trust_my_certs/log/` 下，分两类：

- `post-fs-data.<时间戳>.log` —— 挂载阶段的日志
- `boot-completed.<时间戳>.log` —— 开机自检的日志

每类只留最新的 N 份（N 由 `LOG_RETENTION` 决定，最少为 1）

### 重装备份

每次更新模块时，`customize.sh` 会把整个 `/data/adb/trust_my_certs/` 备份到 `/data/adb/trust_my_certs_bak_<时间戳>/`，然后用模块内的文件覆盖掉现有的文件，如果没有被覆盖的文件则还会在原位

后期我可能会尝试着做合并机制，但比较麻烦，这个模块我想尽可能的精简，如果真的有需要了再说吧（其实就是我懒了）

### 装完没生效

照这个顺序排查：

1. 看下开机后的验证日志：`tail /data/adb/trust_my_certs/log/boot-completed.*.log`
2. 看挂载是否还在：`grep cacerts /proc/$(pgrep -f system_server | head -1)/mounts`
3. 看证书命名对不对，必须是 `<subject_hash_old>.<数字>` 的格式
4. 看证书内容是不是合法的 PEM
5. 还不行就重启再来一遍，再不行就开 Issue

### 如何打包

```bash
./build.sh
```

会在 `dist/` 下生成一个 `trust-my-certs-<版本号>.zip`，里面每个文件都会带一份 `.sha256`，刷入时 `verify.sh` 会逐个校验，避免传输过程中损坏

## 致谢

- [ys1231/MoveCertificate](https://github.com/ys1231/MoveCertificate) - 提供了部分核心思路
- [AdguardTeam/adguardcert](https://github.com/AdguardTeam/adguardcert) - 提供了部分核心思路
- [LSPosed/LSPosed](https://github.com/LSPosed/LSPosed) - 提供了模块自校验相关的代码
- 使用这个模块的你 - 提供了许多 BUG 反馈（你会的，对吧？）

## 许可证

Apache License 2.0
