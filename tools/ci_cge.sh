#!/usr/bin/env bash
# CI (GitHub Actions; in the kambi/castle-engine-cloud-builds-tools:cge-none
# Docker image, which has FPC but no engine, or on a macOS runner): get
# Castle Game Engine, build its build tool, and make the next steps use it
# (CASTLE_ENGINE_PATH and PATH through GITHUB_ENV / GITHUB_PATH).
#
# By default the engine is the doom3-port branch of mariuz/castle-engine:
# CGE master with the pull requests this port needs merged in
# (see docs/ROADMAP.md, "Changes needed in Castle Game Engine").
# Override with CGE_REPO / CGE_BRANCH, for example CGE master:
#   CGE_REPO=https://github.com/castle-engine/castle-engine.git CGE_BRANCH=master
#
# "ci_cge.sh resolve" only writes the branch's commit and the FPC version to
# GITHUB_OUTPUT (sha=..., fpc=...), the keys of the workflow's caches. Without an argument the engine
# goes to CGE_DIR (default .ci-cache/castle-engine in the workspace, which
# actions/cache can restore in a container job too); when the cache restored
# that commit with its build tool, nothing is cloned or built again.
set -euo pipefail

CGE_REPO="${CGE_REPO:-https://github.com/mariuz/castle-engine.git}"
CGE_BRANCH="${CGE_BRANCH:-doom3-port}"
CGE_DIR="${CGE_DIR:-${GITHUB_WORKSPACE:-$(pwd)}/.ci-cache/castle-engine}"

if ! command -v git > /dev/null; then
  apt-get update
  apt-get install -y --no-install-recommends git ca-certificates
fi

if [ "${1:-}" = "resolve" ]; then
  sha="$(git ls-remote "${CGE_REPO}" "refs/heads/${CGE_BRANCH}" | cut -f1)"
  [ -n "${sha}" ] || { echo "::error::no branch ${CGE_BRANCH} in ${CGE_REPO}"; exit 1; }
  echo "CGE ${CGE_BRANCH}: ${sha}"
  echo "sha=${sha}" >> "${GITHUB_OUTPUT}"
  echo "fpc=$(fpc -iV)" >> "${GITHUB_OUTPUT}"
  exit 0
fi

tool="${CGE_DIR}/tools/build-tool/castle-engine"
if [ -x "${tool}" ] && [ -n "${CGE_SHA:-}" ] && \
   [ "$(git -C "${CGE_DIR}" rev-parse HEAD 2> /dev/null)" = "${CGE_SHA}" ]; then
  echo "CGE ${CGE_BRANCH} ${CGE_SHA} and its build tool restored from the cache"
else
  rm -rf "${CGE_DIR}"
  mkdir -p "$(dirname "${CGE_DIR}")"
  git clone --depth 1 --branch "${CGE_BRANCH}" "${CGE_REPO}" "${CGE_DIR}"
  (cd "${CGE_DIR}" && ./tools/build-tool/castle-engine_compile.sh)
fi
git -C "${CGE_DIR}" log -1 --format="CGE ${CGE_BRANCH}: %H %cd %s"

echo "CASTLE_ENGINE_PATH=${CGE_DIR}" >> "${GITHUB_ENV}"
echo "${CGE_DIR}/tools/build-tool" >> "${GITHUB_PATH}"
