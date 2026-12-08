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
# GITHUB_OUTPUT (sha=..., fpc=...), the key of the compiled units' cache
# (.github/actions/setup-cge). Without an argument the engine is cloned into
# CGE_DIR (default .ci-cache/castle-engine in the workspace) and every file
# gets the commit's date: FPC compiles a unit again when its source is newer
# than the compiled one, so with a clone's dates every cached unit would be
# compiled again. (The engine itself isn't cached: 1.3 GB, slower to restore
# than to clone.)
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

rm -rf "${CGE_DIR}"
mkdir -p "$(dirname "${CGE_DIR}")"
git clone --depth 1 --branch "${CGE_BRANCH}" "${CGE_REPO}" "${CGE_DIR}"
git -C "${CGE_DIR}" log -1 --format="CGE ${CGE_BRANCH}: %H %cd %s"
# touch -t takes the same format with GNU and BSD (macOS) touch
stamp="$(TZ=UTC git -C "${CGE_DIR}" log -1 --date=format-local:%Y%m%d%H%M.%S --format=%cd)"
find "${CGE_DIR}" -name .git -prune -o -type f -exec env TZ=UTC touch -t "${stamp}" {} +
(cd "${CGE_DIR}" && ./tools/build-tool/castle-engine_compile.sh)

echo "CASTLE_ENGINE_PATH=${CGE_DIR}" >> "${GITHUB_ENV}"
echo "${CGE_DIR}/tools/build-tool" >> "${GITHUB_PATH}"
