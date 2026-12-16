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
cp 0.pem "stock/$hash.0"
cp 1.pem input/a.pem
openssl x509 -in 2.pem -outform DER -out input/b.crt
cp 1.pem input/c.crt
cp 0.pem "input/$hash.0"
sha256sum input/* stock/* > before
./certprep stock input out manifest
sha256sum -c before
cmp 0.pem "out/$hash.0"
[ "$(wc -l < manifest)" -eq 2 ]
(cd out && sha256sum -c ../manifest)
[ "$(openssl x509 -in "out/$hash.1" -noout -serial)" = serial=02 ]
[ "$(openssl x509 -in "out/$hash.2" -noout -serial)" = serial=03 ]
mkdir out2
./certprep stock input out2 manifest2
cmp manifest manifest2
cmp "out/$hash.1" "out2/$hash.1"
# The same CA may also be supplied in a correctly named hash file.
mkdir legacy legacy-out
cp 1.pem "legacy/$hash.9"
./certprep stock legacy legacy-out legacy-manifest
test -f "legacy-out/$hash.1"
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
./certprep stock empty candidate empty-manifest
[ ! -s empty-manifest ]
[ -z "$(ls -A candidate)" ]
python3 "$root/tests/test_apply.py" certprep 0.pem 1.pem 2.pem
printf '%s\n' 'PASS: input preservation, OpenSSL hash, collisions, deduplication, PEM/DER, fail-closed input, repeatability, and empty input'
