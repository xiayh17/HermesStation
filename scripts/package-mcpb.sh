#!/bin/zsh
# 打包 hermes-station MCP server 为 Claude Desktop 一键安装的 .mcpb（MCP Bundle）。
# .mcpb 本质是固定布局的 zip：manifest.json + server/<binary>。
# 也可用官方工具校验/打包：npx @anthropic-ai/mcpb pack
set -euo pipefail

SCRIPT_DIR="${0:A:h}"
ROOT="${SCRIPT_DIR:h}"
STAGE="$ROOT/dist/mcpb-stage"
OUT="$ROOT/dist/hermes-station.mcpb"

cd "$ROOT"
swift build -c release --product hermes-station

rm -rf "$STAGE" "$OUT"
mkdir -p "$STAGE/server" "$ROOT/dist"
cp "$ROOT/packaging/mcpb/manifest.json" "$STAGE/manifest.json"
cp "$ROOT/.build/release/hermes-station" "$STAGE/server/hermes-station"
chmod +x "$STAGE/server/hermes-station"

(
  cd "$STAGE"
  /usr/bin/zip -qry -X "$OUT" manifest.json server
)
rm -rf "$STAGE"

echo "MCPB created: $OUT"
echo "安装：双击该文件，或拖入 Claude Desktop → Settings → Extensions"
