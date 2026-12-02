#!/usr/bin/env bash
# ============================================================
# Phoenix Gateway P0a — RustDesk Server OSS 一键部署
# 部署位置: CloudCone VPS (Ubuntu 24.04) /root/rustdesk-server
# 用法: 在 VPS 的 root 终端整段粘贴执行 (或 bash deploy-rustdesk-server.sh)
#
# 纪律 (硬约束, 脚本内已编码):
#   - 只动 /root/rustdesk-server 这一个目录, 不碰其他项目
#   - 不碰 xray:443 / dsh-remote:8443 / starmap:8444
#   - 只开 RustDesk 最小端口: TCP 21115-21117 + UDP 21116
#   - 校验不达标就 exit 1 大声失败, 不静默放行
# ============================================================
set -euo pipefail

APP_DIR="/root/rustdesk-server"
IMAGE="rustdesk/rustdesk-server:latest"
DOMAIN="yuyu0617.duckdns.org"

echo "== [1/6] 前置检查 =="
command -v docker >/dev/null 2>&1 || { echo "FAIL: 未找到 docker, 先安装 Docker 后再跑本脚本"; exit 1; }
docker compose version >/dev/null 2>&1 || { echo "FAIL: docker compose 插件不可用"; exit 1; }
echo "docker OK: $(docker --version)"

echo "== [2/6] 端口占用检查 (21115-21117) =="
OWN=0
if docker ps --format '{{.Names}}' | grep -qx 'hbbs'; then
  OWN=1
  echo "检测到本项目 hbbs 已在运行: 按重跑/更新处理, 跳过占用拦截"
fi
for p in 21115 21116 21117; do
  if ss -tuln | grep -Eq "[:.]${p}[[:space:]]" && [ "$OWN" -eq 0 ]; then
    echo "FAIL: 端口 ${p} 已被占用 (非本项目), 停下排查, 不要强行部署"
    ss -tulnp | grep -E "[:.]${p}[[:space:]]" || true
    exit 1
  fi
done
echo "端口检查通过"
echo "-- 部署前关键服务监听快照 (443/8443/8444 应保持不变) --"
ss -tln | grep -E ':(443|8443|8444)[[:space:]]' || echo "(未看到 443/8443/8444 监听, 请留意)"

echo "== [3/6] 写入 compose 文件 =="
mkdir -p "${APP_DIR}/data"
cat > "${APP_DIR}/docker-compose.yml" <<'YAML'
services:
  hbbs:
    container_name: hbbs
    image: rustdesk/rustdesk-server:latest
    command: hbbs
    volumes:
      - ./data:/root
    network_mode: "host"
    depends_on:
      - hbbr
    restart: unless-stopped
  hbbr:
    container_name: hbbr
    image: rustdesk/rustdesk-server:latest
    command: hbbr
    volumes:
      - ./data:/root
    network_mode: "host"
    restart: unless-stopped
YAML
echo "已写入 ${APP_DIR}/docker-compose.yml"

echo "== [4/6] 拉取镜像并启动 =="
cd "${APP_DIR}"
docker compose pull
docker compose up -d

echo "== [5/6] 防火墙与监听验收 =="
if command -v ufw >/dev/null 2>&1 && ufw status | grep -q "Status: active"; then
  ufw allow 21115/tcp
  ufw allow 21116/tcp
  ufw allow 21116/udp
  ufw allow 21117/tcp
  echo "ufw 已放行 21115-21117"
else
  echo "ufw 未启用: 跳过本机防火墙设置 (若 CloudCone 面板另有防火墙, 需在面板放行 TCP 21115-21117 + UDP 21116)"
fi

ok=1
for i in $(seq 1 15); do
  ok=1
  ss -tln | grep -Eq '[:.]21115[[:space:]]' || ok=0
  ss -tln | grep -Eq '[:.]21116[[:space:]]' || ok=0
  ss -uln | grep -Eq '[:.]21116[[:space:]]' || ok=0
  ss -tln | grep -Eq '[:.]21117[[:space:]]' || ok=0
  [ "$ok" -eq 1 ] && break
  sleep 1
done
if [ "$ok" -ne 1 ]; then
  echo "FAIL: 15 秒内监听未齐 (需 TCP 21115/21116/21117 + UDP 21116), 以下是容器日志:"
  docker compose logs --tail=50 || true
  exit 1
fi
echo "监听验收通过: TCP 21115/21116/21117 + UDP 21116 均在监听"
echo "-- 部署后关键服务监听快照 (443/8443/8444 应与部署前一致) --"
ss -tln | grep -E ':(443|8443|8444)[[:space:]]' || echo "(未看到 443/8443/8444 监听, 请立即告诉 Muse)"

echo "== [6/6] 客户端配置信息 =="
for i in $(seq 1 10); do [ -s "${APP_DIR}/data/id_ed25519.pub" ] && break; sleep 1; done
[ -s "${APP_DIR}/data/id_ed25519.pub" ] || { echo "FAIL: 公钥文件未生成, 看 docker compose logs"; exit 1; }
KEY="$(cat "${APP_DIR}/data/id_ed25519.pub")"
IMG_ID="$(docker image inspect "${IMAGE}" --format '{{.Id}}' | cut -c1-19)"
echo ""
echo "================ 请把这一段抄下/发给 Muse ================"
echo "Phoenix Gateway P0a RustDesk 服务端已部署"
echo "ID 服务器 : ${DOMAIN}"
echo "Key       : ${KEY}"
echo "镜像      : ${IMAGE} (${IMG_ID})"
echo "容器状态  :"
docker compose ps --format '  {{.Name}}  {{.Status}}'
echo "=========================================================="
echo ""
echo "回滚 (只影响本项目): cd ${APP_DIR} && docker compose down"
echo "彻底删除: 先 docker compose down, 再 rm -rf ${APP_DIR}"
