#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
INSTALL_DIR="${VISION_OCR_INSTALL_DIR:-$HOME/.local/bin}"
OUT_BIN="${INSTALL_DIR}/vision-ocr"

mkdir -p "$INSTALL_DIR"
swiftc -O "${ROOT_DIR}/Sources/vision_ocr.swift" -o "$OUT_BIN"
chmod +x "$OUT_BIN"
echo "Installed vision-ocr to ${OUT_BIN}"
