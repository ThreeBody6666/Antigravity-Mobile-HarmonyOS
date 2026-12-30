#!/bin/sh
# Private QGA entrypoint. Only prepare may install anything.
set -eu
umask 077
ulimit -c 0
export HOME=/root TERM=xterm-256color LANG=C.UTF-8
export PATH="$HOME/.local/bin:$HOME/.antigravity/antigravity-cli/bin:$HOME/.antigravity/bin:/usr/local/bin:/usr/bin:/bin"
# The bridge's agy acp and the interactive Guest CLI must use the same local account.
unset GEMINI_API_KEY GOOGLE_API_KEY AGY_API_KEY OPENAI_API_KEY AGY_ADC_AUTH GOOGLE_APPLICATION_CREDENTIALS GOOGLE_GENAI_USE_VERTEXAI GOOGLE_GEMINI_BASE_URL
D=/run/antigravity-studio
M=/run/antigravity-bridge
mkdir -p "$D"; chmod 700 "$D"
err() { printf '{"state":"error","message":"%s"}\n' "$1"; exit 0; }
installed() { command -v agy >/dev/null && command -v node >/dev/null && command -v python3 >/dev/null && command -v flock >/dev/null; }
case "$1" in
  prepare|bridge|runtime|login|usage|logout) [ "$#" -eq 1 ] || err '无效的运行时参数。' ;;
  poll|code|cancel) [ "$#" -eq 2 ] || err '账号操作已过期。' ;;
  *) err '未知的本机账号动作。' ;;
esac
case "$1" in
  runtime)
    if installed; then printf '{"state":"available","message":"已检测到本机官方 CLI。"}\n';
    else printf '{"state":"missing","message":"尚未准备 Google 官方引擎。"}\n'; fi
    exit 0 ;;
  prepare)
    exec 8>"$D/install.lock"; flock -n 8 || err '环境正在准备，请稍后查看状态。'
    if ! command -v node >/dev/null || ! command -v python3 >/dev/null || ! command -v curl >/dev/null || ! command -v xz >/dev/null || [ ! -s /etc/ssl/certs/ca-certificates.crt ]; then
      (export DEBIAN_FRONTEND=noninteractive; timeout 160 apt-get update -qq && timeout 220 apt-get install -y --no-install-recommends ca-certificates curl xz-utils python3 nodejs util-linux) </dev/null >/dev/null 2>&1 || err 'Ubuntu 依赖安装失败，请检查网络后重试。'
    fi
    if ! command -v agy >/dev/null; then
      t=$(mktemp "$D/official-install.XXXXXX"); trap 'rm -f "$t"' EXIT
      curl --proto '=https' --proto-redir '=https' --tlsv1.2 -fLsS --max-time 60 'https://antigravity.google/cli/install.sh' -o "$t" || err 'Google 官方安装器下载失败。'
      timeout 240 /bin/bash "$t" </dev/null >/dev/null 2>&1 || err 'Google CLI 安装未完成，可重新准备。'
    fi
    installed && timeout 12 agy --version >/dev/null 2>&1 || err '未检测到可运行的官方 agy。'
    exec 8>&-
    set -- bridge ;;
esac
installed || err '请先准备官方引擎。'
if [ "$1" = bridge ]; then
  [ -c /dev/virtio-ports/org.antigravity.acp.0 ] || err '虚拟机私有会话通道尚未就绪。'
  # Serialize startup and transfer the lifetime flock to node itself, not its children.
  exec 9>"$D/bridge-start.lock"; flock -w 3 9 || err '桥接正在启动，请稍后重试。'
  exec 7>"$D/bridge.lock"
  if flock -n 7; then
    nohup node "$M/acp-bridge.js" 9>&- </dev/null >/dev/null 2>&1 &
    bridge_pid=$!; exec 7>&-
    sleep 0.3; kill -0 "$bridge_pid" 2>/dev/null || err '本机桥接未成功启动。'
  fi
  printf '{"state":"available","message":"官方引擎已就绪。"}\n'; exit 0
fi
exec python3 -B "$M/studio-account.py" "$@"
