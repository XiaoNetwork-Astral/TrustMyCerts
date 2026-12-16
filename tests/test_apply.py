"""Run the real module entry points in a simulated Android mount view, without root."""
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

MODULE = Path(__file__).resolve().parents[1] / "module"
CERTPREP, STOCK_CERT, CUSTOM_CERT, REPLACEMENT_CERT = map(
    lambda value: Path(value).resolve(), sys.argv[1:]
)
HASH = subprocess.check_output(
    ["openssl", "x509", "-subject_hash_old", "-noout", "-in", STOCK_CERT], text=True
).strip()

WRAPPER = r"""
getprop() {
    case "$1" in
        ro.build.version.sdk) echo "$API" ;;
        sys.boot_completed) echo 1 ;;
    esac
}
date() {
    if [ "$1" = '+%Y%m%d-%H%M%S' ]; then echo "$STAMP"; else command date "$@"; fi
}
getenforce() { echo Enforcing; }
stat() {
    case "$1:$2" in
        -Z:-c)
            [ "$3" = '%C' ] || return 1
            case "$4" in
                */stock) echo u:object_r:adb_data_file:s0 ;;
                *) echo u:object_r:fixture_ca:s0 ;;
            esac ;;
        -c:%u:%a) echo "0:$(command stat -c '%a' "$3")" ;;
        *) command stat "$@" ;;
    esac
}
chcon() { [ "$1" = -R ] && [ "$2" = u:object_r:fixture_ca:s0 ]; }
pidof() {
    case "$1" in
        system_server) echo 123 ;;
        zygote) echo 456 ;;
        zygote64) echo 789 ;;
    esac
}
view_dir() {
    if [ "$1:$ERROR" = 789:mismatch ]; then echo "$2.original"; else echo "$2"; fi
}
mount() {
    echo "$4" >> "$TEST_ROOT/attempts"
    [ "$ERROR" != mount ] || return 1
    mv "$4" "$4.original" && ln -s "$3" "$4" || return 1
    printf '1 0 x x %s\n' "$4" >> "$TEST_ROOT/mountinfo"
}
umount() {
    rm "$1" && mv "$1.original" "$1" && : > "$TEST_ROOT/mountinfo"
}
mv() {
    if [ "$ERROR" = publish ] && [ "$1" = -f ] && [ "${3##*/}" = applied ]; then
        return 1
    fi
    command mv "$@"
}
. "$0"
"""


def contents(directory):
    return {p.name: p.read_bytes() for p in directory.iterdir()}


def exercise(base, api, layout):
    data = base / "data"
    source_dir = data / "cert"
    system = base / "system-cacerts"
    apex = base / "apex/com.android.conscrypt/cacerts"
    mountinfo = base / "mountinfo"
    attempts = base / "attempts"
    logs = data / "log"
    (base / "bin").mkdir()
    shutil.copy2(CERTPREP, base / "bin/certprep")
    source_dir.mkdir(parents=True)
    data.chmod(0o700)
    config = data / "config.sh"
    config.write_text("LOG_RETENTION=2\n")
    config.chmod(0o600)
    mountinfo.touch()
    attempts.touch()
    system.mkdir()
    shutil.copy2(STOCK_CERT, system / f"{HASH}.0")
    (system / "extra-entry").write_text("must survive")
    if layout != "absent":
        apex.mkdir(parents=True)
        if layout == "valid":
            shutil.copy2(STOCK_CERT, apex / f"{HASH}.0")
        elif layout == "invalid":
            (apex / f"{HASH}.0").write_text("invalid")
    target = apex if api >= 34 and layout == "valid" else system
    for name in ("apply", "runtime", "action", "service", "post-fs-data", "post-mount"):
        fixture = (MODULE / f"{name}.sh").read_text().replace("/data/adb/trust_my_certs", str(data))
        fixture = fixture.replace("/system/etc/security/cacerts", str(system))
        fixture = fixture.replace("/apex/com.android.conscrypt", str(base / "apex/com.android.conscrypt"))
        fixture = fixture.replace("/proc/self/mountinfo", str(mountinfo))
        fixture = fixture.replace('"/proc/$pid/root$target"', '"$(view_dir "$pid" "$target")"')
        if name == "apply":
            start, end = fixture.index("safe_dir() ("), fixture.index("secure_child()")
            fixture = fixture[:start] + 'safe_dir() { [ -d "$1" ]; }\n' + fixture[end:]
        (base / f"{name}.sh").write_text(fixture)

    step = 0

    def run(entry, *, fail=False, error="", same_second=False):
        nonlocal step
        if not same_second:
            step += 1
        stamp = f"20261216-0000{step:02d}"
        env = os.environ | {
            "TEST_ROOT": str(base), "API": str(api), "STAMP": stamp, "ERROR": error,
            "KSU": "true" if entry == "post-mount" else "false",
        }
        result = subprocess.run(
            ["sh", "-c", WRAPPER, base / f"{entry}.sh"], env=env, capture_output=True, text=True
        )
        files = sorted(logs.glob("*.log"))
        messages = {p.name: p.read_text() for p in files}
        assert (result.returncode != 0) == fail, (entry, result.stdout, result.stderr, messages)
        event = {"action": "reload", "service": "boot-completed"}.get(entry, entry)
        events = [p for p in files if p.name.startswith(f"{event}.")]
        assert 0 < len(events) <= 2 and len(list(logs.iterdir())) == len(files), messages
        current = events[-1]
        suffix = "_001" if same_second else ""
        assert current.name == f"{event}.{stamp}{suffix}.log", messages
        msg = current.read_text()
        assert len(msg.splitlines()) == 1 and re.match(r"^\S+Z (ERR|INF|WRN) ", msg), messages
        assert "BEGIN CERTIFICATE" not in msg and not re.search("[a-f0-9]{64}", msg), msg
        assert (" ERR " in msg) == fail, msg
        if entry == "action":
            assert len(result.stdout.splitlines()) == 1, result.stdout
        return msg

    stock = contents(target)
    if layout == "invalid":
        run("post-fs-data", fail=True)
        assert attempts.read_text() == "" and contents(system) == stock
        return

    if api >= 34 and layout != "absent":
        # A broken link must not be mistaken for an absent directory.
        saved = apex.with_name("saved")
        apex.rename(saved)
        apex.symlink_to("missing")
        run("post-fs-data", fail=True)
        apex.unlink()
        saved.rename(apex)
        if os.geteuid() != 0:
            apex.chmod(0)
            try:
                run("post-fs-data", fail=True)
            finally:
                apex.chmod(0o755)
        assert attempts.read_text() == ""
    for foreign in (target, target / f"{HASH}.0"):
        mountinfo.write_text(f"1 0 x x {foreign}\n")
        run("post-fs-data", fail=True)
        assert contents(target) == stock and not target.is_symlink()
    mountinfo.write_text("")
    assert not attempts.read_text()
    run("post-fs-data", fail=True, error="mount")
    assert attempts.read_text().splitlines() == [str(target)]
    assert contents(target) == stock and not target.is_symlink()
    run("post-fs-data", fail=True, error="publish")
    assert contents(target) == stock and not target.is_symlink()
    boot = run("post-mount" if api == 33 else "post-fs-data")
    assert boot.endswith(f" INF OK: Mounted {target}; CAs: system=1 custom=0 total=1.\n")
    assert len(list(logs.glob("post-fs-data.*.log"))) == 2
    original_mount = mountinfo.read_text()
    assert target.is_symlink() and contents(target) == stock and str(target) in original_mount
    identity = target.stat().st_ino
    assert "0 custom" in run("service")
    assert "zygote64 sees a different" in run("service", fail=True, error="mismatch")
    shutil.copy2(CUSTOM_CERT, source_dir / "added.pem")
    before = attempts.read_text()

    def check_reload(custom, **kwargs):
        msg = run("action", **kwargs)
        assert msg.endswith(
            f" INF OK: Reloaded {target}; CAs: system=1 custom={custom} total={1 + custom}. Reopen affected apps.\n"
        ), msg

    check_reload(1, error="mount")
    first = contents(target)
    assert set(first) - set(stock) == {f"{HASH}.1"}
    assert all(first[name] == data for name, data in stock.items())
    assert "1 custom" in run("service")
    assert len(list(logs.glob("boot-completed.*.log"))) == 2
    shutil.copy2(CUSTOM_CERT, source_dir / "duplicate.pem")
    shutil.copy2(STOCK_CERT, source_dir / "system.pem")
    check_reload(1)
    assert contents(target) == first
    shutil.copy2(REPLACEMENT_CERT, source_dir / "extra.pem")
    check_reload(2)
    (source_dir / "extra.pem").unlink()
    check_reload(1)
    (source_dir / "duplicate.pem").unlink()
    (source_dir / "system.pem").unlink()
    shutil.copy2(REPLACEMENT_CERT, source_dir / "added.pem")
    mountinfo.write_text(original_mount + f"2 0 x x {target}/{HASH}.1\n")
    run("action", fail=True)
    assert contents(target) == first
    mountinfo.write_text(original_mount)
    run("action", fail=True, error="publish", same_second=True)
    assert contents(target) == first and mountinfo.read_text() == original_mount
    check_reload(1)
    assert contents(target) != first and mountinfo.read_text() == original_mount
    (source_dir / "bad.crt").write_text("invalid")
    replacement = contents(target)
    assert "invalid custom CA" in run("action", fail=True)
    assert contents(target) == replacement
    for path in source_dir.iterdir():
        path.unlink()
    check_reload(0)
    assert contents(target) == stock and mountinfo.read_text() == original_mount
    assert attempts.read_text() == before and target.stat().st_ino == identity
    assert len(list(logs.glob("reload.*.log"))) == 2


for api, layout in ((33, "valid"), (34, "absent"), (34, "empty"), (34, "valid"), (34, "invalid")):
    with tempfile.TemporaryDirectory(prefix="trust-apply-") as tmp:
        exercise(Path(tmp), api, layout)
    print(f"PASS: API {api}, APEX {layout}")
print("PASS: empty boot, first Action, rollback, SELinux labels, mount ownership, view checks, log rotation")
