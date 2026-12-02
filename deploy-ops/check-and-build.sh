#!/usr/bin/env bash
# 自动上线检查脚本 —— 同时看两个站：浩哥字帖工坊（独立仓库）+ PalmPlanet（本仓库）
#
# 背景：已发布过的站点会「静默消失」（drive 节点还在，但线上内容变成 404），
# 所以每次检查都要同时看两件事：代码有没有更新、线上站点还活着吗。
#
# 输出用 RESULT= 标记，便于调用方解析：
#   HAO_RESULT=NO_CHANGE | NEEDS_DEPLOY | SITE_DOWN
#   PP_RESULT =NO_CHANGE | NEEDS_BUILD | SITE_DOWN
# 脚本只负责「判断 + 备料」，真正的发布动作由宿主工具 website_deploy 执行。
set -uo pipefail

WORKSPACE="/Users/howie/Documents/ChatGPT/嘟嘟AI开发/PalmPlanet"
HAO_REPO="$WORKSPACE/hao-copybook"
HAO_STATE="$WORKSPACE/deploy-ops/state.json"
PP_STATE="$WORKSPACE/deploy-ops/palmplanet.json"
BRANCH="main"
export GIT_SSH_COMMAND="ssh -o BatchMode=yes -o ControlMaster=no -o StrictHostKeyChecking=accept-new -o ConnectTimeout=20"

# ---------- 公共工具 ----------
json_get() { # json_get <file> <key>
  python3 -c "import json,sys;print(json.load(open(sys.argv[1])).get(sys.argv[2],''))" "$1" "$2" 2>/dev/null || true
}

# 线上是否活着：连续两次都非 200 才判定为挂（避开 CDN 抖动与缓存切换）
site_is_down() { # site_is_down <url>
  local url="$1" c1 c2
  [ -z "$url" ] && { echo "no_url"; return 1; }
  c1="$(curl -sS -o /dev/null -w '%{http_code}' --max-time 30 "$url/?v=$RANDOM$RANDOM" 2>/dev/null || echo 000)"
  c2="$(curl -sS -o /dev/null -w '%{http_code}' --max-time 30 "$url/?v=$RANDOM$RANDOM" 2>/dev/null || echo 000)"
  echo "$c1/$c2"
  [ "$c1" != "200" ] && [ "$c2" != "200" ]
}

# ================= 1. 浩哥字帖工坊 =================
echo "===== hao-copybook ====="
hao_last="$(json_get "$HAO_STATE" last_deployed_sha)"
hao_url="$(json_get "$HAO_STATE" url)"
hao_sha="$(cd "$HAO_REPO" && git ls-remote origin "refs/heads/$BRANCH" 2>/dev/null | cut -f1 | head -1)"

echo "HAO_URL=$hao_url"
echo "HAO_REMOTE_SHA=${hao_sha:-<none>}"
echo "HAO_LAST_SHA=${hao_last:-<none>}"

if [ -z "$hao_sha" ]; then
  echo "HAO_RESULT=ERROR"
  echo "HAO_ERROR=取不到远端 commit（网络或认证问题）"
else
  hao_http="$(site_is_down "$hao_url")"
  echo "HAO_HTTP=$hao_http"
  if [ "$hao_sha" != "$hao_last" ]; then
    echo "--- 拉取最新 $BRANCH ---"
    if (cd "$HAO_REPO" && git fetch --depth 1 origin "$BRANCH" && git checkout -B "$BRANCH" "origin/$BRANCH" && git reset --hard "origin/$BRANCH") && [ -f "$HAO_REPO/dist/index.html" ]; then
      echo "HAO_DEPLOY_DIR=$HAO_REPO/dist"
      echo "HAO_RESULT=NEEDS_DEPLOY"
      echo "HAO_SHA=$hao_sha"
    else
      echo "HAO_RESULT=ERROR"
      echo "HAO_ERROR=拉取失败或产物缺失"
    fi
  elif [ "$hao_http" != "200/200" ]; then
    if [ -f "$HAO_REPO/dist/index.html" ]; then
      echo "HAO_DEPLOY_DIR=$HAO_REPO/dist"
      echo "HAO_RESULT=SITE_DOWN"
      echo "HAO_SHA=$hao_sha"
    else
      echo "HAO_RESULT=ERROR"
      echo "HAO_ERROR=站点不可用且本地没有 dist/index.html"
    fi
  else
    echo "HAO_RESULT=NO_CHANGE"
  fi
fi

# ================= 2. PalmPlanet =================
echo "===== palmplanet ====="
pp_url="$(json_get "$PP_STATE" url)"
pp_last="$(json_get "$PP_STATE" last_deployed_commit)"
pp_local="$(cd "$WORKSPACE" && git rev-parse HEAD 2>/dev/null)"
pp_dir="$(json_get "$PP_STATE" deploy_dir)"

echo "PP_URL=$pp_url"
echo "PP_LOCAL_COMMIT=${pp_local:-<none>}"
echo "PP_LAST_COMMIT=${pp_last:-<none>}"

pp_http="$(site_is_down "$pp_url")"
echo "PP_HTTP=$pp_http"

if [ -n "$pp_local" ] && [ "$pp_local" != "$pp_last" ]; then
  echo "--- 源码有更新，需要重新构建 ---"
  echo "PP_DEPLOY_DIR=$pp_dir"
  echo "PP_RESULT=NEEDS_BUILD"
  echo "PP_COMMIT=$pp_local"
elif [ "$pp_http" != "200/200" ]; then
  if [ -f "$pp_dir/index.html" ]; then
    echo "PP_DEPLOY_DIR=$pp_dir"
    echo "PP_RESULT=SITE_DOWN"
    echo "PP_COMMIT=${pp_local:-$pp_last}"
  else
    echo "PP_RESULT=ERROR"
    echo "PP_ERROR=站点不可用且本地没有构建产物"
  fi
else
  echo "PP_RESULT=NO_CHANGE"
fi
