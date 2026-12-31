#!/usr/bin/env bash
# One-click installer for single-file ClipHoop CLI (macOS arm64) with strict SHA-256 verification.
set -euo pipefail

REPO="${CLIPHOOP_GITHUB_REPO:-griftt/HighlightMoment}"
VERSION="${CLIPHOOP_VERSION:-latest}"
INSTALL_DIR="${CLIPHOOP_INSTALL_DIR:-$HOME/.local/bin}"
ASSET_NAME="cliphoop-macos-arm64.tar.gz"
SHA_NAME="${ASSET_NAME}.sha256"

OS_NAME="$(uname -s)"
ARCH_NAME="$(uname -m)"
if [[ "$OS_NAME" != "Darwin" ]]; then
  echo "error: install_cliphoop.sh is for macOS (detected OS: $OS_NAME). On Windows, run scripts/install_cliphoop.ps1." >&2
  exit 1
fi
if [[ "$ARCH_NAME" != "arm64" && "$ARCH_NAME" != "aarch64" ]]; then
  echo "error: prebuilt macOS binary currently targets Apple Silicon arm64 (detected arch: $ARCH_NAME)." >&2
  exit 1
fi

if ! command -v curl >/dev/null 2>&1; then
  echo "error: curl is required to download cliphoop." >&2
  exit 1
fi

if [[ -n "${CLIPHOOP_RELEASE_BASE_URL:-}" ]]; then
  BASE_URL="${CLIPHOOP_RELEASE_BASE_URL%/}"
elif [[ "$VERSION" == "latest" ]]; then
  BASE_URL="https://github.com/${REPO}/releases/latest/download"
else
  BASE_URL="https://github.com/${REPO}/releases/download/${VERSION}"
fi

ARCHIVE_URL="${BASE_URL}/${ASSET_NAME}"
SHA_URL="${BASE_URL}/${SHA_NAME}"

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

echo "[cliphoop-install] Downloading ${ARCHIVE_URL}"
curl -fL --retry 3 --retry-delay 2 -o "${TMP_DIR}/${ASSET_NAME}" "$ARCHIVE_URL"

echo "[cliphoop-install] Downloading ${SHA_URL}"
curl -fL --retry 3 --retry-delay 2 -o "${TMP_DIR}/${SHA_NAME}" "$SHA_URL"

EXPECTED_SHA="$(awk '{print tolower($1)}' "${TMP_DIR}/${SHA_NAME}" | head -n 1 | tr -d '\r\n')"
if [[ ! "$EXPECTED_SHA" =~ ^[0-9a-f]{64}$ ]]; then
  echo "error: invalid SHA-256 file format in ${SHA_NAME}: '${EXPECTED_SHA}'" >&2
  exit 1
fi

ACTUAL_SHA="$(shasum -a 256 "${TMP_DIR}/${ASSET_NAME}" | awk '{print tolower($1)}')"
if [[ "$ACTUAL_SHA" != "$EXPECTED_SHA" ]]; then
  echo "error: SHA-256 mismatch for ${ASSET_NAME}!" >&2
  echo "  expected: ${EXPECTED_SHA}" >&2
  echo "  actual:   ${ACTUAL_SHA}" >&2
  exit 1
fi
echo "[cliphoop-install] SHA-256 verified (${ACTUAL_SHA})"

EXTRACT_DIR="${TMP_DIR}/extract"
mkdir -p "$EXTRACT_DIR" "$INSTALL_DIR"
tar -xzf "${TMP_DIR}/${ASSET_NAME}" -C "$EXTRACT_DIR"

if [[ ! -f "${EXTRACT_DIR}/cliphoop" ]]; then
  echo "error: extracted archive does not contain cliphoop binary" >&2
  exit 1
fi

install -m 755 "${EXTRACT_DIR}/cliphoop" "${INSTALL_DIR}/cliphoop"
shopt -s nullglob
for dylib in "${EXTRACT_DIR}"/libonnxruntime*.dylib; do
  cp -f "$dylib" "${INSTALL_DIR}/"
done

echo "[cliphoop-install] Installed to ${INSTALL_DIR}/cliphoop"
"${INSTALL_DIR}/cliphoop" doctor --json || true

case ":${PATH}:" in
  *":${INSTALL_DIR}:"*)
    echo "[cliphoop-install] Ready! Run: cliphoop models download --json"
    ;;
  *)
    echo "[cliphoop-install] Note: add ${INSTALL_DIR} to your PATH:"
    echo "  export PATH=\"${INSTALL_DIR}:\$PATH\""
    ;;
esac
