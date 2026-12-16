#!/bin/sh
set -eu
root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"

go build -o certprep "$root/tools/certprep/main.go"
mkdir stock input out
for i in 0 1 2; do
    openssl req -new -newkey rsa:2048 -nodes -x509 -days 1 -set_serial "$((i + 1))" \
        -subj '/CN=TrustMyCerts fixture/OU=QA' -addext basicConstraints=critical,CA:TRUE \
        -keyout "$i.key" -out "$i.pem" 2>/dev/null
done
hash=$(openssl x509 -subject_hash_old -noout -in 0.pem)
# AOSP appends the human-readable OpenSSL dump to its PEM certificate.
{
    cat 0.pem
    openssl x509 -in 0.pem -noout -text -fingerprint
} > "stock/$hash.0"
cp 1.pem input/a.pem
openssl x509 -in 2.pem -outform DER -out input/b.crt
cp 1.pem input/c.crt
cp 0.pem "input/$hash.0"
sha256sum input/* stock/* > before
system_count=$(./certprep stock input out manifest)
[ "$system_count" = 1 ]
sha256sum -c before
cmp "stock/$hash.0" "out/$hash.0"
[ "$(wc -l < manifest)" -eq 2 ]
(cd out && sha256sum -c ../manifest)
[ "$(openssl x509 -in "out/$hash.1" -noout -serial)" = serial=02 ]
[ "$(openssl x509 -in "out/$hash.2" -noout -serial)" = serial=03 ]
mkdir out2
system_count=$(./certprep stock input out2 manifest2)
[ "$system_count" = 1 ]
cmp manifest manifest2
cmp "out/$hash.1" "out2/$hash.1"
# The same CA may also be supplied in a correctly named hash file.
mkdir legacy legacy-out
{
    cat 1.pem
    openssl x509 -in 1.pem -noout -text -fingerprint
} > "legacy/$hash.9"
system_count=$(./certprep stock legacy legacy-out legacy-manifest)
[ "$system_count" = 1 ]
test -f "legacy-out/$hash.1"
cmp 1.pem "legacy-out/$hash.1"
cat 1.key >> "legacy/$hash.9"
if ./certprep stock legacy legacy-out unsafe-manifest 2>/dev/null; then
    echo 'Android-style file containing a private key unexpectedly succeeded' >&2
    exit 1
fi
test ! -e unsafe-manifest
# Failed inputs cannot publish an incomplete candidate or alter the last store.
mkdir bad empty candidate
cp 1.pem bad/a.pem
expect_failure() {
    if ./certprep "$1" bad candidate invalid-manifest 2>/dev/null; then
        echo 'invalid input unexpectedly succeeded' >&2
        exit 1
    fi
    [ ! -e invalid-manifest ]
    sha256sum -c before >/dev/null
    (cd out && sha256sum -c ../manifest >/dev/null)
}
printf 'invalid\n' > bad/z.crt
expect_failure stock
cat 0.pem 1.pem > bad/z.crt
expect_failure stock
cp 1.key bad/z.crt
expect_failure stock
rm -f bad/z.crt
ln -s ../1.pem bad/z.crt
expect_failure stock
rm -f bad/z.crt
mkfifo bad/z.crt
expect_failure stock
rm -f bad/z.crt
expect_failure empty
if ./certprep empty empty candidate invalid-manifest 2>/dev/null; then
    echo 'empty stock store unexpectedly succeeded with empty input' >&2
    exit 1
fi
test ! -e invalid-manifest
cp 0.pem stock/extra-entry
cp 1.pem "stock/$hash.1"
cp 2.pem stock/.hidden
system_count=$(./certprep stock empty candidate empty-manifest)
[ "$system_count" = 2 ]
[ -f empty-manifest ]
[ ! -s empty-manifest ]
diff -r stock candidate
python3 "$root/tests/test_apply.py" certprep 0.pem 1.pem 2.pem
printf '%s\n' 'PASS: input preservation, OpenSSL hash, collisions, deduplication, PEM/DER, fail-closed input, repeatability, and empty input'
