#!/bin/bash
# shellcheck disable=SC1091,SC2154

set -e

info() { echo "$(date -u '+%Y-%m-%dT%H:%M:%SZ') INF $*"; }
warn() { echo "$(date -u '+%Y-%m-%dT%H:%M:%SZ') WRN $*"; }
err() { echo "$(date -u '+%Y-%m-%dT%H:%M:%SZ') ERR $*"; }

if [ ! -f "module/module.prop" ]; then
    err "module/module.prop not found!"
    warn "Please run this script in the root directory of the project!"
    exit 1
fi

version=$(grep '^version=' module/module.prop | cut -d= -f2)

info "Cleaning and rebuilding dist directory..."
rm -rf dist
mkdir -p dist/tmp

info "Copying module files..."
cp -a module/* dist/tmp/
if [ -f "LICENSE" ] && [ -f "README.md" ]; then
    cp -a LICENSE README.md dist/tmp/
else
    warn "LICENSE or README.md not found. Skipping them..."
fi

info "Calculating SHA256 checksums for all files..."
find dist/tmp -type f | while read -r file; do
    sha256sum "$file" | awk '{print $1}' > "${file}.sha256"
done

info "Packing trust-my-certs-${version}.zip..."
cd dist/tmp
zip -r9q "../trust-my-certs-${version}.zip" .
cd ../..

info "Done! Module package generated at dist/trust-my-certs-${version}.zip"