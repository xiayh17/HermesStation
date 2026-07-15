#!/bin/zsh
# 构建 release 版 hermes-station CLI 并安装到 ~/.local/bin。
set -euo pipefail

SCRIPT_DIR="${0:A:h}"
ROOT="${SCRIPT_DIR:h}"
BIN_DIR="${BIN_DIR:-$HOME/.local/bin}"

cd "$ROOT"
swift build -c release --product hermes-station

mkdir -p "$BIN_DIR"
ln -sf "$ROOT/.build/release/hermes-station" "$BIN_DIR/hermes-station"

echo "Installed: $BIN_DIR/hermes-station -> $ROOT/.build/release/hermes-station"
echo
echo "试试："
echo "  hermes-station status"
echo "  hermes-station mcp   # 或注册到 Claude Code："
echo "  claude mcp add hermes-station -- $BIN_DIR/hermes-station mcp"
