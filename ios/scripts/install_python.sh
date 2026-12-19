#!/bin/sh
# 构建阶段：把 Python 运行时（标准库 + lib-dynload）和 App 的 Python 代码放进 App 包。
#
# 正式安装流程来自 Python-Apple-support 的 Python.xcframework/build/utils.sh：
#   - install_stdlib 把标准库复制到 <App>.app/python/lib/python3.14
#   - install_python 把 lib-dynload 和 app 里的 .so 转成 Frameworks/*.framework（iOS 只能加载 framework 形式的动态库）
#
# 这个脚本放在 preBuildScripts 里（与 beeware briefcase-iOS-Xcode-template / testbed 一样，
# 在 Embed Frameworks 与最终 CodeSign 之前执行）：生成的 framework 会留在 .app/Frameworks 里，
# 随后 Xcode 的 Embed Frameworks、CodeSign 会把它们一起打包、签名。
#
# 未签名构建（CODE_SIGNING_ALLOWED=NO）时 Xcode 不提供签名身份，这里退回到 ad-hoc 签名（"-"），
# 保证生成出来的扩展 framework 有合法的代码签名；用户用 Sideloadly / AltStore 重签时会重新签名。
set -e

echo "==> [LinkDL] Installing Python runtime..."
echo "    PLATFORM_NAME=${PLATFORM_NAME:-} EFFECTIVE_PLATFORM_NAME=${EFFECTIVE_PLATFORM_NAME:-} ARCHS=${ARCHS:-} CONFIGURATION=${CONFIGURATION:-}"

if [ -z "${CODESIGNING_FOLDER_PATH:-}" ]; then
  echo "error: CODESIGNING_FOLDER_PATH is not set" >&2
  exit 1
fi

XCFW="$PROJECT_DIR/Python.xcframework"
if [ ! -d "$XCFW" ]; then
  echo "error: $XCFW not found (run scripts/prepare.sh before building)" >&2
  exit 1
fi

if [ -z "${ARCHS:-}" ]; then
  echo "error: ARCHS is not set" >&2
  exit 1
fi

# 脚本在 Sources / Resources 之前执行，先把 .app 目录准备好
mkdir -p "$CODESIGNING_FOLDER_PATH"

if [ -z "${EXPANDED_CODE_SIGN_IDENTITY:-}" ]; then
  export EXPANDED_CODE_SIGN_IDENTITY="-"
  echo "    no signing identity (unsigned build) -> ad-hoc signing generated frameworks"
fi

DST="$CODESIGNING_FOLDER_PATH"

# App 的 Python 代码（ld_ios.py / yt_dlp / certifi）
rsync -a --delete "$PROJECT_DIR/app/" "$DST/app/"

# 标准库 + 二进制扩展
# shellcheck disable=SC1091
. "$XCFW/build/utils.sh"
install_python "Python.xcframework" app

echo "==> [LinkDL] Python runtime installed:"
ls "$DST/python/lib" 2>/dev/null || true
echo "    frameworks: $(ls "$DST/Frameworks" 2>/dev/null | wc -l | tr -d ' ')"
du -sh "$DST/python" "$DST/app" 2>/dev/null || true
