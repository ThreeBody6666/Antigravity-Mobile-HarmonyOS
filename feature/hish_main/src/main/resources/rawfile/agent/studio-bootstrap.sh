#!/bin/sh
# 仅由显式准备操作调用，先验证 root，再安装 Ubuntu 官方 QEMU Guest Agent。
set -eu
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
export PATH DEBIAN_FRONTEND=noninteractive

[ "$(id -u)" = 0 ] || { printf '%s\n' '需要 root 才能准备控制服务。' >&2; exit 1; }
port=/dev/virtio-ports/org.qemu.guest_agent.0
[ -c "$port" ] || { printf '%s\n' 'QEMU Guest Agent 串口尚未出现。' >&2; exit 1; }

# 调用方用一个外层 timeout 统一限制安装进程；这里不再创建嵌套超时进程。
# 限制并发和包管理器的等待，不启用交互式密码输入。
exec 9>/run/antigravity-qga-bootstrap.lock
flock -w 5 9 || { printf '%s\n' '已有控制服务准备操作正在运行。' >&2; exit 1; }
if ! command -v qemu-ga >/dev/null 2>&1; then
  printf '%s\n' '正在安装 Linux 控制服务…'
  apt-get -o Acquire::Retries=1 -o Acquire::http::Timeout=20 \
    -o Acquire::https::Timeout=20 -o DPkg::Lock::Timeout=30 update </dev/null
  apt-get -o Acquire::Retries=1 -o Acquire::http::Timeout=20 \
    -o Acquire::https::Timeout=20 -o DPkg::Lock::Timeout=30 \
    install -y --no-install-recommends qemu-guest-agent </dev/null
fi
command -v qemu-ga >/dev/null 2>&1 || { printf '%s\n' '未找到 QEMU Guest Agent。' >&2; exit 1; }
printf '%s\n' '正在启动 Linux 控制服务…'
# Ubuntu 的 unit 可能是 static；启动和实际 QGA 同步才是成功依据。
systemctl start qemu-guest-agent.service </dev/null
systemctl is-active --quiet qemu-guest-agent.service
printf '%s\n' 'Linux 控制服务已启动，正在验证连接。'
