#!/bin/bash
# sign.sh <folder with the APKs of the Android workflow>
# Signs them with the key of android/key.properties, checks the certificate,
# and writes HybridSocial-<version>-<abi>.apk to build/dist/.
set -euo pipefail
in=$(realpath "$1")
cd "$(dirname "$0")/../.."

official=462e3ffa8c8c69cff42d41dc160236815c2eedd30d448850692cc9c5b6a0368b
version=$(sed -n 's/^version: \(.*\)+.*/\1/p' pubspec.yaml)
sdk=${ANDROID_HOME:-$HOME/Android/Sdk}
signer=$(ls -d "$sdk"/build-tools/*/apksigner | sort -V | tail -1)

prop() { sed -n "s/^$1=//p" android/key.properties; }
# Through the environment: arguments can be read by other users.
KS_PASS=$(prop storePassword) KEY_PASS=$(prop keyPassword)
export KS_PASS KEY_PASS

mkdir -p build/dist
for abi in arm64-v8a armeabi-v7a x86_64; do
  out=build/dist/HybridSocial-$version-$abi.apk
  "$signer" sign --ks "$(prop storeFile)" --ks-key-alias "$(prop keyAlias)" \
    --ks-pass env:KS_PASS --key-pass env:KEY_PASS --v4-signing-enabled false \
    --out "$out" "$in/app-$abi-release.apk"
  "$signer" verify --print-certs "$out" | grep -q "SHA-256 digest: $official" || { echo "$out: not the official key" >&2; rm "$out"; exit 1; }
  echo "$out"
done
