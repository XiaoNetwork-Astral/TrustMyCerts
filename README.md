# Trust My Certs

[简体中文](README.zh.md)

Trust My Certs is an Android root module that adds your chosen CA certificates to the system trust store. Drop in a `.pem` or `.crt` file without converting it or calculating its filename.

## Quick start

1. Download `trust-my-certs-v1.1.0.zip` from the repository's Releases tab. Do not use GitHub's source code archives.
2. Install the module in your root manager and reboot. Put your CA certificates in `/data/adb/trust_my_certs/cert/`.
3. On Magisk 28.0+ or KernelSU with an Action button, open the module card and tap **Action** to rescan. Reboot if the button is unavailable or the module asks you to reboot.
4. Reopen the target app and make a new HTTPS connection to check that the app accepts the new CA.

Use one PEM or DER CA certificate per file. Android's hashed filenames (such as `9a5ba575.0`) also work, including the standard certificate details appended to these files. The module creates separate copies without changing your files or overwriting system CAs. To remove a certificate, remove all its copies from the input directory and rescan.

**Only import CAs you trust.** Apps using the system trust store may accept certificates issued by these CAs. Do not put private keys in the certificate directory.

## Compatibility

The module targets Android 7–16 (API 24–36) and includes boot scripts for Magisk, KernelSU, and APatch. The 1.1.0 mount and reload paths have not been verified on a physical Android device.

The module manages only its own mounts. On Android 7–13, it waits until KernelSU's module mount stage completes. It does not switch metamodules or take over a CA directory directly mounted by another module. The first mount may still require a reboot. Apps with their own trust stores may not accept newly added CAs.

## Configuration and troubleshooting

Configuration file: `/data/adb/trust_my_certs/config.sh`.

```sh
CUSTOM_CERT_DIR="/data/adb/trust_my_certs/cert"
LOG_RETENTION=5
```

Custom directories must be under `/data/adb/`, owned by root, not writable by other users, and free of symlinks in the path. Upgrades back up configuration and user files before restoring the defaults. If you changed the input directory, set `CUSTOM_CERT_DIR` again after upgrading.

Logs are in `/data/adb/trust_my_certs/log/`. For import failures, check `boot.*` or `reload.*`. The `boot-completed.*.log` check verifies that the system process can read the certificates, not that a particular app trusts them. To remove the module's mount, disable the module in your root manager and reboot.

## Build from source

On Linux, install Go, Bash, zip, and SHA-256 tools. Tests also require OpenSSL and Python 3. The phone does not need Go or OpenSSL.

```sh
sh tests/run.sh
./build.sh
```

The module ZIP is written to `dist/`. CI checks scripts, runs host-side tests, builds for four architectures, and verifies the ZIP.

## Credits

Certificate mounting was inspired by [MoveCertificate](https://github.com/ys1231/MoveCertificate) and [adguardcert](https://github.com/AdguardTeam/adguardcert). File verification was inspired by [LSPosed](https://github.com/LSPosed/LSPosed).

[Apache License 2.0](LICENSE)
