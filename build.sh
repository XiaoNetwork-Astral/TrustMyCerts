#!/bin/bash

set -euo pipefail

info() { echo "$(date -u '+%Y-%m-%dT%H:%M:%SZ') INF $*"; }
err() { echo "$(date -u '+%Y-%m-%dT%H:%M:%SZ') ERR $*" >&2; }

for file in module/module.prop tools/certprep/main.go LICENSE README.md; do
    if [ ! -f "$file" ]; then
        err "$file not found. Run this script from a complete project checkout."
        exit 1
    fi
done
for cmd in go sha256sum zip; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
        err "Required build tool not found: $cmd"
        exit 1
    fi
done

version=$(sed -n 's/^version=//p' module/module.prop)
if [[ ! "$version" =~ ^[A-Za-z0-9][A-Za-z0-9._+-]*$ ]]; then
    err "Invalid or missing version in module/module.prop"
    exit 1
fi

info "Cleaning and rebuilding dist directory..."
rm -rf dist
mkdir -p dist/tmp/bin

info "Copying module files..."
cp -a module/* LICENSE README.md dist/tmp/

info "Compiling certificate helper for supported Android ABIs..."
build_helper() {
    local abi=$1 arch=$2
    CGO_ENABLED=0 GOOS=linux GOARCH="$arch" GOARM=7 GO386=sse2 GOAMD64=v1 \
        go build -trimpath -ldflags="-s -w" -o "dist/tmp/bin/certprep-$abi" tools/certprep/main.go
}

build_helper arm arm
build_helper arm64 arm64
build_helper x86 386
build_helper x86_64 amd64

info "Calculating SHA256 checksums for all files..."
# Snapshot file names before creating sidecars, and fail if the traversal fails.
find dist/tmp -type f -print0 > dist/.files
while IFS= read -r -d '' file; do
    if ! checksum=$(sha256sum < "$file"); then
        err "Could not hash $file"
        exit 1
    fi
    printf '%s\n' "${checksum%% *}" > "${file}.sha256"
done < dist/.files
rm dist/.files

info "Packing trust-my-certs-${version}.zip..."
(
    cd dist/tmp
    zip -r9q "../trust-my-certs-${version}.zip" .
)

info "Done! Module package generated at dist/trust-my-certs-${version}.zip"
