"""Check the real apply script with a disposable simulated mount view. No root needed."""
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

SOURCE = Path(__file__).resolve().parents[1] / "module/apply.sh"
CERTPREP, STOCK_CERT, CUSTOM_CERT, REPLACEMENT_CERT = map(
    lambda value: Path(value).resolve(), sys.argv[1:]
)

WRAPPER = r"""
getprop() { echo 33; }
getenforce() { echo Permissive; }
pidof() { echo 123; }
mount() {
    [ "$FAIL_MOUNT" = 0 ] || return 1
    mv "$4" "$4.original" && ln -s "$3" "$4" || return 1
    printf '1 0 x x %s\n' "$4" >> "$FAKE_MOUNTINFO"
}
umount() {
    rm "$1" && mv "$1.original" "$1" && : > "$FAKE_MOUNTINFO"
}
mv() {
    if [ "$FAIL_PUBLISH" = 1 ] && [ "$1" = -f ] && [ "${3##*/}" = applied ]; then
        return 1
    fi
    command mv "$@"
}
# Replace Android-specific permission and namespace observations only.
. "$1" "$2"
"""

with tempfile.TemporaryDirectory(prefix="trust-apply-") as tmp:
    base = Path(tmp)
    data = base / "data"
    source_dir = data / "cert"
    system = base / "system-cacerts"
    mountinfo = base / "mountinfo"
    script = base / "apply.sh"
    (base / "bin").mkdir()
    shutil.copy2(CERTPREP, base / "bin/certprep")
    source_dir.mkdir(parents=True)
    system.mkdir()
    mountinfo.touch()
    original_hash = subprocess.check_output(
        ["openssl", "x509", "-subject_hash_old", "-noout", "-in", STOCK_CERT], text=True
    ).strip()
    shutil.copy2(STOCK_CERT, system / f"{original_hash}.0")
    fixture = SOURCE.read_text().replace("/data/adb/trust_my_certs", str(data))
    fixture = fixture.replace("/system/etc/security/cacerts", str(system))
    fixture = fixture.replace("/proc/self/mountinfo", str(mountinfo))
    start, end = fixture.index("safe_dir() ("), fixture.index("secure_child()")
    fixture = fixture[:start] + 'safe_dir() { [ -d "$1" ]; }\n' + fixture[end:]
    fixture = fixture.replace('"/proc/$pid/root$target"', '"$target"')
    script.write_text(fixture)

    def run(mode, *, fail=False, publish=False, mount_error=False):
        env = os.environ | {
            "FAKE_MOUNTINFO": str(mountinfo),
            "FAIL_PUBLISH": str(int(publish)),
            "FAIL_MOUNT": str(int(mount_error)),
        }
        # Provide the script path as $0 and the ordinary mode as $1.
        wrapper = WRAPPER.replace('. "$1" "$2"', '. "$0"')
        result = subprocess.run(["sh", "-c", wrapper, script, mode], env=env, capture_output=True)
        assert (result.returncode != 0) == fail, (result.returncode, result.stdout, result.stderr)

    def contents():
        return {p.name: p.read_bytes() for p in system.iterdir()}

    stock = contents()
    run("boot")
    assert contents() == stock and mountinfo.read_text() == ""
    shutil.copy2(CUSTOM_CERT, source_dir / "added.pem")
    mountinfo.write_text(f"1 0 x x {system}\n")
    run("boot", fail=True)
    assert contents() == stock and not system.is_symlink()
    mountinfo.write_text("")
    run("boot", fail=True, mount_error=True)
    assert contents() == stock and not system.is_symlink()
    run("boot", fail=True, publish=True)
    assert contents() == stock and not system.is_symlink()
    run("boot")
    first = contents()
    assert set(first) - set(stock) == {f"{original_hash}.1"}
    assert all(first[name] == data for name, data in stock.items())
    original_mount = mountinfo.read_text()
    shutil.copy2(REPLACEMENT_CERT, source_dir / "added.pem")
    run("reload", fail=True, publish=True)
    assert contents() == first and mountinfo.read_text() == original_mount
    run("reload")
    assert contents() != first and mountinfo.read_text() == original_mount
    (source_dir / "bad.crt").write_text("invalid")
    replacement = contents()
    run("reload", fail=True)
    assert contents() == replacement
    for path in source_dir.iterdir():
        path.unlink()
    run("reload")
    assert contents() == stock and mountinfo.read_text() == original_mount
print("PASS: empty boot, foreign mount, rollback, and in-place reload without a new mount")
