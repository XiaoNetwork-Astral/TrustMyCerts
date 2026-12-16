# Trust My Certs

English | [中文](README.zh.md)

An Android root module that adds your CA certificates to the system trust store.

## Use

1. Install `trust-my-certs-v1.1.0.zip` in your root manager and reboot.
2. Put one CA per file in `/data/adb/trust_my_certs/cert/`. Supports `.pem`, `.crt` (PEM or DER), and Android-style `.0` files.
3. Tap **Action** in Magisk 28.0+ or KernelSU to rescan, or reboot if the button is unavailable or the module asks for a reboot.

Only import CAs you trust. Targets Android 7–16 with Magisk, KernelSU, or APatch; 1.1.0 has not been tested on a physical Android device.

## Build from source

```sh
./build.sh
```

Requires Go and zip. The module ZIP is written to `dist/`.

## License

[Apache License 2.0](LICENSE)

Thanks to [MoveCertificate](https://github.com/ys1231/MoveCertificate), [adguardcert](https://github.com/AdguardTeam/adguardcert), and [LSPosed](https://github.com/LSPosed/LSPosed).
