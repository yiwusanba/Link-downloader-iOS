#!/usr/bin/env bash
# 准备 CI / 本地构建需要的外部依赖（都落在 ios/ 下，已在 .gitignore 中忽略）：
#   - Python.xcframework  beeware/Python-Apple-support 3.14-b15（CPython 3.14.11，iOS 13+）
#   - app/yt_dlp          yt-dlp 2026.12.12 源码包（纯 Python，解析核心）
#   - app/certifi         certifi 的 CA 证书包 + 最小 certifi shim（OpenSSL / yt-dlp 找根证书用）
#
# 用法：bash ios/scripts/prepare.sh
set -euo pipefail

IOS_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$IOS_DIR"

PY_TAG="3.14-b15"
PY_ASSET="Python-3.14-iOS-support.b15.tar.gz"
PY_URL="https://github.com/beeware/Python-Apple-support/releases/download/${PY_TAG}/${PY_ASSET}"

YTDLP_VERSION="2026.12.12"
YTDLP_URL="https://codeload.github.com/yt-dlp/yt-dlp/tar.gz/refs/tags/${YTDLP_VERSION}"

CACERT_URL="https://cdn.jsdelivr.net/gh/certifi/python-certifi@master/certifi/cacert.pem"

TMP="$(mktemp -d)"
cleanup() { rm -rf "$TMP"; }
trap cleanup EXIT

echo "==> Preparing dependencies in $IOS_DIR"

# ---------------------------------------------------------------------------
# 1) Python.xcframework
# ---------------------------------------------------------------------------
if [ ! -f "Python.xcframework/ios-arm64/Python.framework/Headers/Python.h" ]; then
  echo "==> Downloading Python-Apple-support ${PY_TAG}"
  curl -fL --retry 5 --retry-delay 3 --connect-timeout 30 -o "$TMP/python-ios.tar.gz" "$PY_URL"
  ls -lh "$TMP/python-ios.tar.gz"
  mkdir -p "$TMP/py"
  tar -xzf "$TMP/python-ios.tar.gz" -C "$TMP/py"
  XCFW_FOUND="$(find "$TMP/py" -maxdepth 3 -type d -name Python.xcframework | head -1)"
  if [ -z "$XCFW_FOUND" ]; then
    echo "error: Python.xcframework not found in archive:" >&2
    find "$TMP/py" -maxdepth 3 >&2
    exit 1
  fi
  rm -rf Python.xcframework
  mv "$XCFW_FOUND" ./Python.xcframework
fi

test -f Python.xcframework/ios-arm64/Python.framework/Headers/Python.h
test -f Python.xcframework/ios-arm64_x86_64-simulator/Python.framework/Headers/Python.h
test -f Python.xcframework/build/utils.sh
test -f Python.xcframework/build/iOS-dylib-Info-template.plist
ls -1 Python.xcframework/ios-arm64_x86_64-simulator | sed 's/^/    sim slice: /'

# ---------------------------------------------------------------------------
# 2) yt-dlp
# ---------------------------------------------------------------------------
NEED_YTDLP=1
if [ -f "app/yt_dlp/version.py" ] && grep -q "$YTDLP_VERSION" "app/yt_dlp/version.py"; then
  NEED_YTDLP=0
fi
if [ "$NEED_YTDLP" = "1" ]; then
  echo "==> Downloading yt-dlp ${YTDLP_VERSION}"
  curl -fL --retry 5 --retry-delay 3 --connect-timeout 30 -o "$TMP/ytdlp.tar.gz" "$YTDLP_URL"
  ls -lh "$TMP/ytdlp.tar.gz"
  mkdir -p "$TMP/ytdlp"
  tar -xzf "$TMP/ytdlp.tar.gz" -C "$TMP/ytdlp"
  SRC_DIR="$(find "$TMP/ytdlp" -maxdepth 1 -mindepth 1 -type d | head -1)"
  if [ ! -f "$SRC_DIR/yt_dlp/__init__.py" ]; then
    echo "error: yt_dlp package not found in archive" >&2
    find "$TMP/ytdlp" -maxdepth 2 >&2
    exit 1
  fi
  rm -rf app/yt_dlp
  mkdir -p app
  cp -R "$SRC_DIR/yt_dlp" app/yt_dlp
  # 去掉开发 / 测试相关目录，减小体积
  rm -rf app/yt_dlp/__pyinstaller
  echo "    yt-dlp version: $(grep -E '^__version__' app/yt_dlp/version.py || true)"
fi
test -f app/yt_dlp/__init__.py
du -sh app/yt_dlp

# ---------------------------------------------------------------------------
# 3) certifi（CA 证书）
# ---------------------------------------------------------------------------
if [ ! -s "app/certifi/cacert.pem" ] || ! grep -q "BEGIN CERTIFICATE" "app/certifi/cacert.pem"; then
  echo "==> Downloading certifi cacert.pem"
  mkdir -p app/certifi
  rm -f app/certifi/cacert.pem
  curl -fL --retry 5 --retry-delay 3 --connect-timeout 30 -o app/certifi/cacert.pem "$CACERT_URL"
fi
grep -q "BEGIN CERTIFICATE" app/certifi/cacert.pem

cat > app/certifi/__init__.py <<'EOF'
"""Minimal certifi shim: exposes where() / contents() for the bundled CA bundle."""

from .core import where, contents

__all__ = ["where", "contents"]
__version__ = "2025.11.12"
EOF

cat > app/certifi/core.py <<'EOF'
"""Locate the CA bundle bundled inside the app (used by OpenSSL / yt-dlp)."""

import os

_PEM = os.path.join(os.path.dirname(os.path.abspath(__file__)), "cacert.pem")


def where() -> str:
    return _PEM


def contents() -> str:
    with open(_PEM, encoding="utf-8") as f:
        return f.read()
EOF

echo "==> Dependencies ready:"
du -sh Python.xcframework app/yt_dlp app/certifi
