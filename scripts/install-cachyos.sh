#!/usr/bin/env bash
set -euo pipefail

sudo pacman -S --needed \
  base-devel rust pkgconf \
  libx11 libxtst libxdo \
  libxcb libxcb-randr libxcb-shape libxcb-xfixes \
  libxkbcommon libwayland \
  tesseract

cargo build --release
printf '\nWORMING TAS pronto: %s\n' "$PWD/target/release/worming-tas"
