#!/usr/bin/env bash
# 浩哥字帖工坊 —— 自动上线检查脚本
#
# 仓库 https://github.com/de8ug/hao-copybook 是纯静态站点（无 package.json、无构建步骤），
# 可直接发布的产物就是仓库里的 dist/ 目录。
#
# 本脚本职责：
#   1. 用 git ls-remote 取远端 main 的 commit（轻量，不写本地）
#   2. 与 state.json 里记录的 last_deployed_sha 比对
#   3. 额外检查线上站点是否还活着（曾经出现过站点内容被清理、URL 变 404 的情况）
#   4. 有新提交 → 拉取切换到最新 main，输出 NEEDS_DEPLOY=<sha> 与 DEPLOY_DIR
#      代码没变但站点挂了 → 输出 SITE_DOWN 与 DEPLOY_DIR（用当前产物重新发布即可）
#      两者都正常 → 输出 NO_CHANGE
#
# 真正的发布动作（website_deploy）由宿主工具执行，本脚本不碰网络发布接口。
set -uo pipefail

REPO_DIR="/Users/howie/Documents/ChatGPT/嘟嘟AI开发/PalmPlanet/hao-copybook"
STATE_FILE="/Users/howie/Documents/ChatGPT/嘟嘟AI开发/PalmPlanet/deploy-ops/state.json"
BRANCH="main"
export GIT_SSH_COMMAND="ssh -o BatchMode=yes -o ControlMaster=no -o StrictHostKeyChecking=accept-new -o ConnectTimeout=20"

cd "$REPO_DIR" || { echo "ERROR: 找不到仓库目录 $REPO_DIR"; exit 1; }

# ---- 读取状态 ----
last_sha=""
live_url=""
if [ -f "$STATE_FILE" ]; then
  last_sha="$(python3 -c "import json,sys;print(json.load(open(sys.argv[1])).get('last_deployed_sha',''))" "$STATE_FILE" 2>/dev/null || true)"
  live_url="$(python3 -c "import json,sys;print(json.load(open(sys.argv[1])).get('url',''))" "$STATE_FILE" 2>/dev/null || true)"
fi

# ---- 远端 commit ----
remote_sha="$(git ls-remote origin "refs/heads/$BRANCH" 2>/dev/null | cut -f1 | head -1)"
if [ -z "$remote_sha" ]; then
  echo "ERROR: 取不到远端 $BRANCH 的 commit（网络或认证问题）"
  exit 1
fi
echo "remote_sha=$remote_sha"
echo "last_deployed_sha=${last_sha:-<none>}"

# ---- 线上存活检查（CDN 会缓存旧内容，加时间戳绕过；连续两次都失败才算挂）----
site_down=0
if [ -n "$live_url" ]; then
  code1="$(curl -sS -o /dev/null -w '%{http_code}' --max-time 30 "$live_url/?v=$RANDOM$RANDOM" 2>/dev/null || echo 000)"
  code2="$(curl -sS -o /dev/null -w '%{http_code}' --max-time 30 "$live_url/?v=$RANDOM$RANDOM" 2>/dev/null || echo 000)"
  echo "live_url=$live_url live_http=$code1/$code2"
  if [ "$code1" != "200" ] && [ "$code2" != "200" ]; then
    site_down=1
  fi
else
  echo "live_url=<state.json 里没有 url>"
fi

# ---- 结论 ----
if [ "$remote_sha" != "$last_sha" ]; then
  echo "--- 检测到新提交，拉取最新 $BRANCH ---"
  if ! git fetch --depth 1 origin "$BRANCH"; then
    echo "ERROR: git fetch 失败"
    exit 1
  fi
  git checkout -B "$BRANCH" "origin/$BRANCH" || { echo "ERROR: 切换分支失败"; exit 1; }
  git reset --hard "origin/$BRANCH"
  if [ ! -f "dist/index.html" ]; then
    echo "ERROR: dist/index.html 不存在，产物不可发布"
    exit 1
  fi
  echo "DEPLOY_DIR=$REPO_DIR/dist"
  echo "NEEDS_DEPLOY=$remote_sha"
  exit 0
fi

if [ "$site_down" = "1" ]; then
  if [ ! -f "dist/index.html" ]; then
    echo "ERROR: 站点不可用且本地没有 dist/index.html，无法重新发布"
    exit 1
  fi
  echo "DEPLOY_DIR=$REPO_DIR/dist"
  echo "SITE_DOWN"
  echo "NEEDS_DEPLOY=$remote_sha"
  exit 0
fi

echo "NO_CHANGE"
