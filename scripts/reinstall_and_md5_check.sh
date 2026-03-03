#!/usr/bin/env bash
set -euo pipefail

DEFAULT_INSTALL_CMD='./PackageInstaller.exe -id 162731 -ip 192.168.52.103 -t 4 -r 0 -os 1'
DEFAULT_TELNET_HOST='192.168.52.220'
DEFAULT_TELNET_USER='root'
DEFAULT_TELNET_PASS=''
DEFAULT_NFS_SRC='192.168.9.12:/data/public/01_SA6941_ISP/nfs/zhaowei/for_6951_fpga'
DEFAULT_MOUNT_POINT='/mnt/nfs'
DEFAULT_WORKDIR='/mnt/nfs/ip_sdk_265_failed/14400668'
DEFAULT_TEST_CMD='./test'
DEFAULT_TIMEOUT_SEC='900'
DEFAULT_MAX_ITERS='0' # 0 表示无限循环
DEFAULT_DELAY_SEC='0'

usage() {
  cat <<'EOF'
用法:
  scripts/reinstall_and_md5_check.sh [选项]

功能:
  1) 执行安装命令（默认: ./PackageInstaller.exe -id 162731 -ip 192.168.52.103 -t 4 -r 0 -os 1）
  2) telnet 到板端，挂载 NFS，进入目录运行 ./test
  3) 生成 out.1/out.2 后 md5sum 对比；一致则继续下一轮，不一致立即停止

选项:
  --install-cmd <cmd>     安装命令（字符串形式）
  --host <ip>             telnet 目标 IP（默认: 192.168.52.220）
  --user <name>           telnet 用户名（默认: root）
  --pass <pass>           telnet 密码（默认: 空）
  --nfs-src <host:path>   NFS 源（默认: 192.168.9.12:/data/public/01_SA6941_ISP/nfs/zhaowei/for_6951_fpga）
  --mount-point <path>    挂载点（默认: /mnt/nfs）
  --workdir <path>        板端工作目录（默认: /mnt/nfs/ip_sdk_265_failed/14400668）
  --test-cmd <cmd>        板端执行命令（默认: ./test）
  --timeout <sec>         单轮 telnet 总超时（默认: 900）
  --max-iters <n>         最大循环次数（默认: 0=无限）
  --delay <sec>           每轮结束等待秒数（默认: 0）
  --log-dir <dir>         日志目录（默认: ./logs/md5_loop_YYYYmmdd_HHMMSS）

依赖:
  - expect
  - telnet (netcat 不可替代)
EOF
}

need_cmd() {
  local c="$1"
  if ! command -v "$c" >/dev/null 2>&1; then
    echo "缺少依赖: $c" >&2
    echo "请先安装，例如(ubuntu/debian): sudo apt-get update && sudo apt-get install -y $c" >&2
    exit 1
  fi
}

INSTALL_CMD="$DEFAULT_INSTALL_CMD"
TELNET_HOST="$DEFAULT_TELNET_HOST"
TELNET_USER="$DEFAULT_TELNET_USER"
TELNET_PASS="$DEFAULT_TELNET_PASS"
NFS_SRC="$DEFAULT_NFS_SRC"
MOUNT_POINT="$DEFAULT_MOUNT_POINT"
WORKDIR="$DEFAULT_WORKDIR"
TEST_CMD="$DEFAULT_TEST_CMD"
TIMEOUT_SEC="$DEFAULT_TIMEOUT_SEC"
MAX_ITERS="$DEFAULT_MAX_ITERS"
DELAY_SEC="$DEFAULT_DELAY_SEC"
LOG_DIR=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    -h|--help) usage; exit 0 ;;
    --install-cmd) INSTALL_CMD="${2:?}"; shift 2 ;;
    --host) TELNET_HOST="${2:?}"; shift 2 ;;
    --user) TELNET_USER="${2:?}"; shift 2 ;;
    --pass) TELNET_PASS="${2:?}"; shift 2 ;;
    --nfs-src) NFS_SRC="${2:?}"; shift 2 ;;
    --mount-point) MOUNT_POINT="${2:?}"; shift 2 ;;
    --workdir) WORKDIR="${2:?}"; shift 2 ;;
    --test-cmd) TEST_CMD="${2:?}"; shift 2 ;;
    --timeout) TIMEOUT_SEC="${2:?}"; shift 2 ;;
    --max-iters) MAX_ITERS="${2:?}"; shift 2 ;;
    --delay) DELAY_SEC="${2:?}"; shift 2 ;;
    --log-dir) LOG_DIR="${2:?}"; shift 2 ;;
    *) echo "未知参数: $1" >&2; usage; exit 2 ;;
  esac
done

need_cmd expect
need_cmd telnet

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
EXPECT_SCRIPT="$SCRIPT_DIR/board_test_via_telnet.exp"
if [[ ! -f "$EXPECT_SCRIPT" ]]; then
  echo "找不到 expect 脚本: $EXPECT_SCRIPT" >&2
  exit 1
fi

if [[ -z "$LOG_DIR" ]]; then
  LOG_DIR="$PWD/logs/md5_loop_$(date +%Y%m%d_%H%M%S)"
fi
mkdir -p "$LOG_DIR"

HIST_FILE="$LOG_DIR/md5_history.csv"
echo "iter,md5_out_1,md5_out_2,match,timestamp" > "$HIST_FILE"

iter=1
while :; do
  if [[ "$MAX_ITERS" != "0" ]] && (( iter > MAX_ITERS )); then
    echo "达到最大循环次数: $MAX_ITERS，结束。"
    exit 0
  fi

  ts="$(date -Is)"
  echo "========== 第 $iter 轮 ($ts) =========="

  install_log="$LOG_DIR/install_${iter}.log"
  telnet_log="$LOG_DIR/telnet_${iter}.log"

  echo "[第 $iter 轮] 执行安装命令..."
  set +e
  bash -lc "$INSTALL_CMD" >"$install_log" 2>&1
  install_rc=$?
  set -e
  if [[ $install_rc -ne 0 ]]; then
    echo "安装命令失败(退出码=$install_rc)。日志: $install_log" >&2
    exit $install_rc
  fi

  echo "[第 $iter 轮] telnet 到 $TELNET_HOST 并运行测试..."
  set +e
  expect "$EXPECT_SCRIPT" \
    --host "$TELNET_HOST" \
    --user "$TELNET_USER" \
    --pass "$TELNET_PASS" \
    --nfs-src "$NFS_SRC" \
    --mount-point "$MOUNT_POINT" \
    --workdir "$WORKDIR" \
    --test-cmd "$TEST_CMD" \
    --timeout "$TIMEOUT_SEC" >"$telnet_log" 2>&1
  telnet_rc=$?
  set -e
  if [[ $telnet_rc -ne 0 ]]; then
    echo "板端执行失败(退出码=$telnet_rc)。日志: $telnet_log" >&2
    exit $telnet_rc
  fi

  md5_1="$(grep -E '^MD5_1=' "$telnet_log" | tail -n 1 | cut -d= -f2- || true)"
  md5_2="$(grep -E '^MD5_2=' "$telnet_log" | tail -n 1 | cut -d= -f2- || true)"

  if [[ -z "$md5_1" || -z "$md5_2" ]]; then
    echo "未能从 telnet 日志解析出 MD5。日志: $telnet_log" >&2
    exit 3
  fi

  if [[ "$md5_1" == "$md5_2" ]]; then
    echo "[第 $iter 轮] MD5 一致: $md5_1 继续下一轮。"
    echo "$iter,$md5_1,$md5_2,YES,$ts" >> "$HIST_FILE"
  else
    echo "[第 $iter 轮] MD5 不一致，停止！" >&2
    echo "out.1: $md5_1" >&2
    echo "out.2: $md5_2" >&2
    echo "$iter,$md5_1,$md5_2,NO,$ts" >> "$HIST_FILE"
    echo "日志目录: $LOG_DIR" >&2
    exit 4
  fi

  if [[ "$DELAY_SEC" != "0" ]]; then
    sleep "$DELAY_SEC"
  fi
  ((iter++))
done
