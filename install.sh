#!/usr/bin/env bash
# One-command installer for autonomous-researcher (public package + prereqs).
# Usage:
#   curl -fsSL https://keepdevops.github.io/autonomous-researcher/install.sh | bash
#   curl -fsSL https://keepdevops.github.io/autonomous-researcher/install.sh | bash -s -- --yes --no-models
set -euo pipefail

INSTALLER_VERSION="0.2.0"
PRODUCT_NAME="autonomous-researcher"
REPO="${AUTONOMOUS_RESEARCHER_REPO:-keepdevops/autonomous-researcher}"
INSTALL_ROOT="${AUTONOMOUS_RESEARCHER_HOME:-${HOME}/.autonomous-researcher}"
BIN_DIR="${AUTONOMOUS_RESEARCHER_BIN_DIR:-${HOME}/.local/bin}"
MODEL_DIR="${MODEL_DIR:-${INSTALL_ROOT}/models}"
LLAMA_HOME="${AUTONOMOUS_RESEARCHER_LLAMA_HOME:-${INSTALL_ROOT}/llama}"
API_BASE="${AUTONOMOUS_RESEARCHER_API_BASE:-https://api.github.com}"
GITHUB_HOST="${AUTONOMOUS_RESEARCHER_GITHUB_HOST:-https://github.com}"
LLAMA_REPO="ggml-org/llama.cpp"
SEARXNG_NAME="${SEARXNG_NAME:-searxng-researcher}"
SEARXNG_PORT="${SEARXNG_PORT:-8888}"

ASSUME_YES=0
NO_MODELS=0
DO_UNINSTALL=0
SHOW_VERSION=0
REQUESTED_VERSION=""
PLATFORM=""
OS_NAME=""
ARCH_NAME=""
DOCKER_BIN=""
SUDO_BIN=""
TMP_DIR=""
PYTHON_BIN=""

cleanup() {
  if [[ -n "${TMP_DIR}" && -d "${TMP_DIR}" ]]; then
    rm -rf "${TMP_DIR}"
  fi
}
trap cleanup EXIT

log()  { printf '%s\n' "$*"; }
info() { printf '==> %s\n' "$*"; }
warn() { printf 'warning: %s\n' "$*" >&2; }
die()  { printf 'error: %s\n' "$*" >&2; exit 1; }

usage() {
  cat <<EOF
${PRODUCT_NAME} installer ${INSTALLER_VERSION}

Usage: $(basename "$0") [options]

Options:
  --yes, -y           Do not prompt before using sudo for missing prereqs
  --no-models         Skip downloading Plan A GGUFs (~22 GB)
  --version [X.Y.Z]   Print installer version, or install release tag/version
  --uninstall         Stop SearXNG, remove install root and launchers
  -h, --help          Show this help

Environment:
  AUTONOMOUS_RESEARCHER_REPO      GitHub owner/repo (default: ${REPO})
  AUTONOMOUS_RESEARCHER_HOME      Install root (default: ~/.autonomous-researcher)
  AUTONOMOUS_RESEARCHER_BIN_DIR   Launcher directory (default: ~/.local/bin)
  MODEL_DIR                       GGUF directory (default: \$HOME/.autonomous-researcher/models)
  HF_TOKEN                        Optional Hugging Face token for gated models
EOF
}

have_cmd() { command -v "$1" >/dev/null 2>&1; }

need_cmd() {
  have_cmd "$1" || die "missing required command: $1"
}

detect_platform() {
  local os arch
  os="$(uname -s | tr '[:upper:]' '[:lower:]')"
  arch="$(uname -m)"
  case "${os}" in
    linux) OS_NAME="linux" ;;
    darwin) OS_NAME="darwin" ;;
    *) die "unsupported OS: $(uname -s). Supported: Linux x86_64/arm64, macOS arm64." ;;
  esac
  case "${arch}" in
    x86_64|amd64) ARCH_NAME="x86_64" ;;
    aarch64|arm64) ARCH_NAME="arm64" ;;
    *) die "unsupported architecture: ${arch}" ;;
  esac
  PLATFORM="${OS_NAME}-${ARCH_NAME}"
  case "${PLATFORM}" in
    linux-x86_64|linux-arm64|darwin-arm64) ;;
    darwin-x86_64)
      die "macOS x86_64 is not covered by current llama.cpp prebuilt assets. Use an arm64 Mac, or build llama-server yourself and set LLAMA_BINARY."
      ;;
    *) die "unsupported platform: ${PLATFORM}" ;;
  esac
}

resolve_sudo() {
  if [[ "$(id -u)" -eq 0 ]]; then
    SUDO_BIN=""
    return 0
  fi
  if have_cmd sudo; then
    SUDO_BIN="sudo"
  else
    SUDO_BIN=""
  fi
}

run_root() {
  if [[ -z "${SUDO_BIN}" ]]; then
    "$@"
  else
    "${SUDO_BIN}" "$@"
  fi
}

confirm_sudo_once() {
  local reason="$1"
  if [[ "$(id -u)" -eq 0 || -z "${SUDO_BIN}" ]]; then
    return 0
  fi
  if [[ "${ASSUME_YES}" -eq 1 ]]; then
    info "Using sudo without prompt (--yes): ${reason}"
    return 0
  fi
  if [[ ! -t 0 ]]; then
    die "sudo required (${reason}). Re-run with --yes, or install prereqs first."
  fi
  printf 'This installer needs sudo to: %s\n' "${reason}"
  printf 'Allow sudo for missing prereqs? [y/N] '
  local ans=""
  read -r ans || true
  case "${ans}" in
    y|Y|yes|YES) return 0 ;;
    *) die "aborted (sudo not approved)" ;;
  esac
}

bytes_to_gb() {
  python3 -c 'import sys; print(f"{int(sys.argv[1]) / (1024**3):.1f}")' "$1"
}

detect_platform_assets() {
  case "${PLATFORM}" in
    linux-x86_64) echo "ubuntu-x64" ;;
    linux-arm64) echo "ubuntu-arm64" ;;
    darwin-arm64) echo "macos-arm64" ;;
    *) die "no llama.cpp asset mapping for ${PLATFORM}" ;;
  esac
}

# ---------------------------------------------------------------------------
# Args
# ---------------------------------------------------------------------------
while [[ $# -gt 0 ]]; do
  case "$1" in
    -h|--help) usage; exit 0 ;;
    --yes|-y) ASSUME_YES=1; shift ;;
    --no-models) NO_MODELS=1; shift ;;
    --uninstall) DO_UNINSTALL=1; shift ;;
    --version|-V)
      if [[ $# -ge 2 && "$2" != -* ]]; then
        REQUESTED_VERSION="$2"
        shift 2
      else
        SHOW_VERSION=1
        shift
      fi
      ;;
    --version=*)
      REQUESTED_VERSION="${1#--version=}"
      shift
      ;;
    *)
      die "unknown option: $1 (try --help)"
      ;;
  esac
done

if [[ "${SHOW_VERSION}" -eq 1 ]]; then
  printf '%s\n' "${INSTALLER_VERSION}"
  exit 0
fi

# ---------------------------------------------------------------------------
# Network helpers
# ---------------------------------------------------------------------------
fetch_url() {
  local url="$1"
  if have_cmd curl; then
    curl -fsSL \
      -H "Accept: application/vnd.github+json" \
      -H "X-GitHub-Api-Version: 2022-11-28" \
      "${url}"
  else
    wget -qO- \
      --header="Accept: application/vnd.github+json" \
      --header="X-GitHub-Api-Version: 2022-11-28" \
      "${url}"
  fi
}

download_file() {
  local url="$1" out="$2"
  if have_cmd curl; then
    curl -fL --retry 3 --retry-delay 2 -o "${out}" "${url}"
  else
    wget -O "${out}" "${url}"
  fi
}

# ---------------------------------------------------------------------------
# Uninstall
# ---------------------------------------------------------------------------
do_uninstall() {
  info "Uninstalling ${PRODUCT_NAME}"
  if have_cmd docker || [[ -n "$(command -v docker 2>/dev/null || true)" ]]; then
    docker rm -f "${SEARXNG_NAME}" >/dev/null 2>&1 || true
    if have_cmd sudo; then
      sudo docker rm -f "${SEARXNG_NAME}" >/dev/null 2>&1 || true
    fi
  fi
  local link name
  for name in ar-run ar-serve ar-start-all ar-stop ar-start-llm ar-start-searxng \
              ar-start-yacy ar-start-embed ar-start-bots ar-stop-bots ar-download-models; do
    link="${BIN_DIR}/${name}"
    if [[ -L "${link}" || -e "${link}" ]]; then
      rm -f "${link}"
      log "Removed ${link}"
    fi
  done
  if [[ -d "${INSTALL_ROOT}" ]]; then
    if rm -rf "${INSTALL_ROOT}" 2>/dev/null; then
      log "Removed ${INSTALL_ROOT}"
    else
      # SearXNG may leave root-owned files in the bind-mounted settings dir.
      resolve_sudo
      confirm_sudo_once "remove root-owned files under ${INSTALL_ROOT}"
      run_root rm -rf "${INSTALL_ROOT}"
      log "Removed ${INSTALL_ROOT} (with elevated permissions)"
    fi
  else
    log "No install root at ${INSTALL_ROOT}"
  fi
  info "Uninstall complete. System Python/Docker packages were left in place."
}

# ---------------------------------------------------------------------------
# Python
# ---------------------------------------------------------------------------
python_version_ok() {
  local bin="$1" major minor
  major="$("${bin}" -c 'import sys; print(sys.version_info[0])' 2>/dev/null || true)"
  minor="$("${bin}" -c 'import sys; print(sys.version_info[1])' 2>/dev/null || true)"
  [[ "${major}" == "3" && "${minor}" -ge 11 ]]
}

find_python() {
  local candidate
  for candidate in python3.13 python3.12 python3.11 python3; do
    if have_cmd "${candidate}" && python_version_ok "${candidate}"; then
      PYTHON_BIN="${candidate}"
      return 0
    fi
  done
  return 1
}

ensure_python() {
  if find_python; then
    info "Python OK: ${PYTHON_BIN} ($("${PYTHON_BIN}" -V 2>&1))"
    return 0
  fi
  info "Python 3.11+ not found; installing"
  confirm_sudo_once "install Python 3.11+ and venv"
  case "${OS_NAME}" in
    linux)
      if have_cmd apt-get; then
        run_root apt-get update -y
        run_root apt-get install -y python3 python3-venv python3-pip
      elif have_cmd dnf; then
        run_root dnf install -y python3 python3-pip
      elif have_cmd yum; then
        run_root yum install -y python3 python3-pip
      else
        die "no apt-get/dnf/yum found; install Python 3.11+ manually"
      fi
      ;;
    darwin)
      have_cmd brew || die "Homebrew required on macOS to install Python (https://brew.sh)"
      brew install python@3.12
      brew_bin="$(brew --prefix)/bin"
      export PATH="${brew_bin}:${PATH}"
      ;;
  esac
  find_python || die "Python 3.11+ still missing after install"
  info "Python OK: ${PYTHON_BIN} ($("${PYTHON_BIN}" -V 2>&1))"
}

ensure_venv_module() {
  if "${PYTHON_BIN}" -c 'import venv' >/dev/null 2>&1; then
    return 0
  fi
  info "Python venv module missing; installing"
  confirm_sudo_once "install python3-venv"
  case "${OS_NAME}" in
    linux)
      if have_cmd apt-get; then
        run_root apt-get update -y
        run_root apt-get install -y python3-venv
      elif have_cmd dnf; then
        run_root dnf install -y python3
      else
        die "install a Python build that includes the venv module"
      fi
      ;;
    darwin)
      have_cmd brew || die "Homebrew required to install Python with venv"
      brew install python@3.12
      brew_bin="$(brew --prefix)/bin"
      export PATH="${brew_bin}:${PATH}"
      find_python || true
      ;;
  esac
  "${PYTHON_BIN}" -c 'import venv' >/dev/null 2>&1 || die "venv module still unavailable"
}

# ---------------------------------------------------------------------------
# Docker
# ---------------------------------------------------------------------------
docker_works() {
  local bin="$1"
  "${bin}" info >/dev/null 2>&1
}

resolve_docker_bin() {
  if have_cmd docker && docker_works docker; then
    DOCKER_BIN="docker"
    return 0
  fi
  if [[ -n "${SUDO_BIN}" ]] && have_cmd docker && docker_works "${SUDO_BIN} docker"; then
    # shellcheck disable=SC2209
    DOCKER_BIN="${SUDO_BIN} docker"
    return 0
  fi
  # Try sudo docker as two-word via function-like string: use array later
  if [[ -n "${SUDO_BIN}" ]] && have_cmd docker; then
    if "${SUDO_BIN}" docker info >/dev/null 2>&1; then
      DOCKER_BIN="sudo-docker"
      return 0
    fi
  fi
  return 1
}

docker_cmd() {
  if [[ "${DOCKER_BIN}" == "sudo-docker" ]]; then
    run_root docker "$@"
  else
    # shellcheck disable=SC2086
    ${DOCKER_BIN} "$@"
  fi
}

ensure_docker() {
  if resolve_docker_bin; then
    info "Docker OK"
    return 0
  fi

  info "Docker Engine not ready; installing"
  confirm_sudo_once "install Docker Engine (and Compose plugin)"

  case "${OS_NAME}" in
    linux)
      need_cmd curl
      curl -fsSL https://get.docker.com | run_root sh
      if have_cmd systemctl; then
        run_root systemctl enable --now docker >/dev/null 2>&1 || run_root service docker start || true
      else
        run_root service docker start >/dev/null 2>&1 || true
      fi
      if [[ "$(id -u)" -ne 0 && -n "${SUDO_BIN}" ]]; then
        run_root usermod -aG docker "$(id -un)" >/dev/null 2>&1 || true
      fi
      ;;
    darwin)
      have_cmd brew || die "Homebrew required on macOS to install Colima/Docker"
      if have_cmd docker && docker info >/dev/null 2>&1; then
        :
      else
        brew install docker docker-compose colima
        if ! brew list --cask docker >/dev/null 2>&1; then
          info "Starting Colima (Docker runtime)"
          colima start
        fi
      fi
      ;;
  esac

  # Prefer rootless/group docker, fall back to sudo docker for this session
  if have_cmd docker && docker info >/dev/null 2>&1; then
    DOCKER_BIN="docker"
  elif [[ -n "${SUDO_BIN}" ]] && "${SUDO_BIN}" docker info >/dev/null 2>&1; then
    DOCKER_BIN="sudo-docker"
    warn "Docker requires sudo in this session (log out/in after group add for passwordless docker)"
  else
    die "Docker installed but daemon is not reachable"
  fi
  info "Docker OK"
}

# ---------------------------------------------------------------------------
# llama-server
# ---------------------------------------------------------------------------
latest_llama_tag() {
  local tag=""
  # Prefer git ls-remote (no API rate limit). Fall back to the Releases API.
  if have_cmd git; then
    tag="$(git ls-remote --tags "${GITHUB_HOST}/${LLAMA_REPO}.git" 2>/dev/null \
      | awk '{print $2}' | grep -v '\^{}$' | sed 's#^refs/tags/##' \
      | grep -E '^b[0-9]+$' | sort -t b -k2 -n | tail -n 1 || true)"
  fi
  if [[ -z "${tag}" ]]; then
    local json
    json="$(curl -fsSL "${API_BASE}/repos/${LLAMA_REPO}/releases?per_page=30" 2>/dev/null)" || true
    if [[ -n "${json}" ]]; then
      tag="$(RELEASE_JSON="${json}" python3 - <<'PY'
import json, os, re
data = json.loads(os.environ["RELEASE_JSON"])
tags = [rel.get("tag_name") or "" for rel in data]
tags = [t for t in tags if re.fullmatch(r"b\d+", t)]
if not tags:
    raise SystemExit(1)
print(sorted(tags, key=lambda s: int(s[1:]))[-1])
PY
)" || true
    fi
  fi
  [[ -n "${tag}" ]] || return 1
  printf '%s\n' "${tag}"
}

install_llama_server() {
  local tag asset_suffix asset_name dest bin_path url archive
  mkdir -p "${LLAMA_HOME}"
  if [[ -x "${LLAMA_HOME}/current/llama-server" ]]; then
    info "llama-server already present at ${LLAMA_HOME}/current/llama-server"
    "${LLAMA_HOME}/current/llama-server" --version >/dev/null 2>&1 || true
    return 0
  fi

  info "Installing llama.cpp llama-server prebuilt binary"
  need_cmd tar
  tag="$(latest_llama_tag)" || die "could not resolve latest llama.cpp b* release tag"
  asset_suffix="$(detect_platform_assets)"
  asset_name="llama-${tag}-bin-${asset_suffix}.tar.gz"
  url="${GITHUB_HOST}/${LLAMA_REPO}/releases/download/${tag}/${asset_name}"
  dest="${LLAMA_HOME}/${tag}"
  TMP_DIR="$(mktemp -d)"
  archive="${TMP_DIR}/${asset_name}"

  info "Downloading ${asset_name}"
  if ! download_file "${url}" "${archive}"; then
    warn "prebuilt asset missing (${asset_name}); attempting source build"
    build_llama_from_source "${tag}"
    return 0
  fi

  rm -rf "${dest}"
  mkdir -p "${dest}"
  tar -xzf "${archive}" -C "${dest}" --strip-components=1
  bin_path="${dest}/llama-server"
  [[ -x "${bin_path}" ]] || die "archive did not contain llama-server"
  ln -sfn "${dest}" "${LLAMA_HOME}/current"
  info "llama-server installed: ${LLAMA_HOME}/current/llama-server (${tag})"
}

build_llama_from_source() {
  local tag="$1" dest
  need_cmd git
  need_cmd cmake
  dest="${LLAMA_HOME}/src-${tag}"
  if [[ ! -d "${dest}/.git" ]]; then
    rm -rf "${dest}"
    git clone --depth 1 --branch "${tag}" "${GITHUB_HOST}/${LLAMA_REPO}.git" "${dest}"
  fi
  (
    cd "${dest}"
    local args=(-B build -DCMAKE_BUILD_TYPE=Release "-DLLAMA_BUILD_NUMBER=${tag#b}")
    if [[ "${OS_NAME}" == "darwin" ]]; then
      args+=(-DGGML_METAL=ON)
    fi
    cmake "${args[@]}" || cmake "${args[@]}" -DLLAMA_CURL=OFF
    cmake --build build --target llama-server -j
  )
  [[ -x "${dest}/build/bin/llama-server" ]] || die "source build failed"
  mkdir -p "${LLAMA_HOME}/${tag}"
  # Prefer keeping the build tree linked as current for libs/rpath
  ln -sfn "${dest}/build/bin" "${LLAMA_HOME}/current"
  # If bin dir only has binary, still OK
  if [[ ! -x "${LLAMA_HOME}/current/llama-server" ]]; then
    ln -sfn "${dest}/build/bin/llama-server" "${LLAMA_HOME}/current/llama-server"
  fi
  info "llama-server built from source: ${LLAMA_HOME}/current/llama-server"
}

llama_binary_path() {
  printf '%s\n' "${LLAMA_HOME}/current/llama-server"
}

# ---------------------------------------------------------------------------
# Release package
# ---------------------------------------------------------------------------
resolve_package_version() {
  if [[ -n "${REQUESTED_VERSION}" ]]; then
    printf '%s\n' "${REQUESTED_VERSION#v}"
    return 0
  fi
  local json tag
  json="$(fetch_url "${API_BASE}/repos/${REPO}/releases/latest")" || return 1
  tag="$(printf '%s' "${json}" | python3 -c 'import json,sys; print(json.load(sys.stdin).get("tag_name") or "")')"
  [[ -n "${tag}" ]] || return 1
  printf '%s\n' "${tag#v}"
}

pick_package_asset() {
  local release_json_file="$1" tag="$2" platform="$3"
  TAG="${tag}" PLATFORM="${platform}" RELEASE_JSON_FILE="${release_json_file}" python3 - <<'PY'
import json, os, re
tag = os.environ["TAG"]
platform = os.environ["PLATFORM"]
with open(os.environ["RELEASE_JSON_FILE"], encoding="utf-8") as fh:
    data = json.load(fh)
assets = data.get("assets") or []
tag_bare = tag[1:] if tag.startswith("v") else tag
preferred = [
    f"autonomous-researcher-{tag_bare}.tar.gz",
    f"autonomous-researcher-{tag}.tar.gz",
    f"autonomous-researcher-{tag_bare}-{platform}.tar.gz",
    f"autonomous-researcher-{tag}-{platform}.tar.gz",
]
exact = None
fuzzy = None
for a in assets:
    name = a.get("name") or ""
    url = a.get("browser_download_url") or ""
    if not name or not url:
        continue
    if name in preferred:
        exact = (name, url)
        break
    if name.startswith("autonomous-researcher") and name.endswith(".tar.gz"):
        if platform in name or re.search(r"autonomous-researcher-v?\d", name):
            fuzzy = fuzzy or (name, url)
chosen = exact or fuzzy
if chosen:
    print(f"{chosen[0]}\t{chosen[1]}")
PY
}

install_package() {
  local version tag release_json_file asset_name asset_url parsed dest archive
  version="$(resolve_package_version)" || die "no GitHub Release found on ${REPO}"
  tag="v${version}"
  dest="${INSTALL_ROOT}/${version}"

  if [[ -f "${dest}/requirements.txt" && -f "${dest}/run.sh" && -x "${dest}/.venv/bin/python" ]]; then
    info "Package ${tag} already installed at ${dest}"
  else
    info "Installing package ${tag}"
    TMP_DIR="$(mktemp -d)"
    release_json_file="${TMP_DIR}/release.json"
    if [[ -n "${REQUESTED_VERSION}" ]]; then
      fetch_url "${API_BASE}/repos/${REPO}/releases/tags/${tag}" > "${release_json_file}" \
        || die "release ${tag} not found"
    else
      fetch_url "${API_BASE}/repos/${REPO}/releases/latest" > "${release_json_file}" \
        || die "failed to fetch latest release"
    fi
    parsed="$(pick_package_asset "${release_json_file}" "${tag}" "${PLATFORM}" || true)"
    asset_name="${parsed%%$'\t'*}"
    asset_url="${parsed#*$'\t'}"
    [[ -n "${asset_name}" && -n "${asset_url}" && "${asset_name}" != "${asset_url}" ]] \
      || die "no autonomous-researcher *.tar.gz asset in ${tag}"
    archive="${TMP_DIR}/${asset_name}"
    info "Downloading ${asset_name}"
    download_file "${asset_url}" "${archive}" || die "download failed"
    rm -rf "${dest}"
    mkdir -p "${dest}"
    tar -xzf "${archive}" -C "${dest}" --strip-components=1
    [[ -f "${dest}/requirements.txt" && -f "${dest}/run.sh" ]] \
      || die "archive layout mismatch"
    chmod +x "${dest}"/*.sh "${dest}/scripts/"*.sh 2>/dev/null || true
  fi

  info "Ensuring Python virtualenv + dependencies"
  if [[ ! -x "${dest}/.venv/bin/python" ]]; then
    "${PYTHON_BIN}" -m venv "${dest}/.venv" \
      || die "failed to create virtualenv (install python3-venv)"
  fi
  # shellcheck disable=SC1091
  source "${dest}/.venv/bin/activate"
  python -m pip install -U pip
  python -m pip install -r "${dest}/requirements.txt"
  deactivate

  ln -sfn "${dest}" "${INSTALL_ROOT}/current"
}

write_launchers() {
  local name rel dest
  mkdir -p "${BIN_DIR}"
  write_one() {
    name="$1"
    rel="$2"
    dest="${BIN_DIR}/${name}"
    cat > "${dest}" <<EOF
#!/usr/bin/env bash
set -euo pipefail
ROOT="\${AUTONOMOUS_RESEARCHER_CURRENT:-${INSTALL_ROOT}/current}"
VENV="\${ROOT}/.venv"
export MODEL_DIR="\${MODEL_DIR:-${MODEL_DIR}}"
export LLAMA_BINARY="\${LLAMA_BINARY:-$(llama_binary_path)}"
export SEARXNG_URL="\${SEARXNG_URL:-http://127.0.0.1:${SEARXNG_PORT}}"
export PATH="\${VENV}/bin:\${PATH}"
export PYTHONPATH="\${ROOT}\${PYTHONPATH:+:\${PYTHONPATH}}"
if [[ ! -x "\${VENV}/bin/python" ]]; then
  echo "${name}: missing venv at \${VENV}; re-run install.sh" >&2
  exit 1
fi
cd "\${ROOT}"
exec "\${ROOT}/${rel}" "\$@"
EOF
    chmod 755 "${dest}"
  }
  write_one ar-run run.sh
  write_one ar-serve serve.sh
  write_one ar-start-all start-all.sh
  write_one ar-stop stop.sh
  write_one ar-start-llm start-llm.sh
  write_one ar-start-searxng start-searxng.sh
  write_one ar-start-yacy start-yacy.sh
  write_one ar-start-embed start-embed.sh
  write_one ar-start-bots scripts/start-bots.sh
  write_one ar-stop-bots scripts/stop-bots.sh
  write_one ar-download-models scripts/download-models.sh
  info "Launchers written to ${BIN_DIR}"
}

write_config() {
  local current local_toml bin_path
  current="${INSTALL_ROOT}/current"
  local_toml="${current}/config/roles.local.toml"
  bin_path="$(llama_binary_path)"
  mkdir -p "${current}/config" "${MODEL_DIR}"
  cat > "${local_toml}" <<EOF
# Generated by ${PRODUCT_NAME} install.sh ${INSTALLER_VERSION}
llama_binary = "${bin_path}"
EOF
  # Convenience env file for shells
  cat > "${INSTALL_ROOT}/env.sh" <<EOF
# Source me: source ${INSTALL_ROOT}/env.sh
export AUTONOMOUS_RESEARCHER_HOME="${INSTALL_ROOT}"
export AUTONOMOUS_RESEARCHER_CURRENT="${INSTALL_ROOT}/current"
export MODEL_DIR="${MODEL_DIR}"
export LLAMA_BINARY="${bin_path}"
export SEARXNG_URL="http://127.0.0.1:${SEARXNG_PORT}"
export PATH="${BIN_DIR}:\$PATH"
EOF
  info "Wrote ${local_toml}"
}

# ---------------------------------------------------------------------------
# Models
# ---------------------------------------------------------------------------
model_total_bytes() {
  local manifest="$1"
  python3 - <<PY
import json
from pathlib import Path
data = json.loads(Path("${manifest}").read_text())
print(sum(int(m["size"]) for m in data["models"]))
PY
}

download_models() {
  local current manifest total_bytes total_gb
  current="${INSTALL_ROOT}/current"
  manifest="${current}/config/models.json"
  [[ -f "${manifest}" ]] || die "missing ${manifest}"
  total_bytes="$(model_total_bytes "${manifest}")"
  total_gb="$(bytes_to_gb "${total_bytes}")"

  if [[ "${NO_MODELS}" -eq 1 ]]; then
    warn "Skipping model download (--no-models). Plan A GGUFs are about ${total_gb} GB."
    warn "Later: MODEL_DIR=${MODEL_DIR} ar-download-models"
    return 0
  fi

  info "Plan A GGUFs total about ${total_gb} GB (see config/models.json)"
  if [[ "${ASSUME_YES}" -ne 1 && -t 0 ]]; then
    printf 'Download default Plan A models into %s now? [y/N] ' "${MODEL_DIR}"
    local ans=""
    read -r ans || true
    case "${ans}" in
      y|Y|yes|YES) ;;
      *)
        warn "Skipped model download. Run: MODEL_DIR=${MODEL_DIR} ar-download-models"
        return 0
        ;;
    esac
  else
    info "Downloading models into ${MODEL_DIR} (about ${total_gb} GB)"
  fi

  mkdir -p "${MODEL_DIR}"
  (
    cd "${current}"
    export MODEL_DIR
    export MANIFEST_PYTHON="${current}/.venv/bin/python"
    ./scripts/download-models.sh
  )
}

# ---------------------------------------------------------------------------
# SearXNG + health
# ---------------------------------------------------------------------------
start_searxng() {
  local current settings
  current="${INSTALL_ROOT}/current"
  settings="${current}/searxng/settings.yml"
  [[ -f "${settings}" ]] || die "missing SearXNG settings at ${settings}"

  info "Starting SearXNG on :${SEARXNG_PORT}"
  docker_cmd rm -f "${SEARXNG_NAME}" >/dev/null 2>&1 || true
  docker_cmd network inspect researcher-net >/dev/null 2>&1 || docker_cmd network create researcher-net >/dev/null
  docker_cmd pull searxng/searxng:latest >/dev/null
  docker_cmd run -d --rm --name "${SEARXNG_NAME}" --network researcher-net \
    -p "127.0.0.1:${SEARXNG_PORT}:8080" \
    -v "${current}/searxng:/etc/searxng:rw" \
    -e "BASE_URL=http://localhost:${SEARXNG_PORT}/" \
    searxng/searxng:latest >/dev/null
}

health_check() {
  local ok=1
  local bin current
  bin="$(llama_binary_path)"
  current="${INSTALL_ROOT}/current"

  info "Running health checks"
  if [[ ! -x "${current}/.venv/bin/python" ]]; then
    warn "venv missing"; ok=0
  else
    "${current}/.venv/bin/python" -c 'import fastapi,uvicorn,httpx' >/dev/null \
      || { warn "Python deps import failed"; ok=0; }
  fi
  if [[ ! -x "${bin}" ]]; then
    warn "llama-server missing at ${bin}"; ok=0
  else
    "${bin}" --version >/dev/null 2>&1 || warn "llama-server --version returned non-zero (continuing)"
  fi
  if ! docker_cmd info >/dev/null 2>&1; then
    warn "Docker daemon not reachable"; ok=0
  fi

  local i
  for i in $(seq 1 30); do
    if curl -sf "http://127.0.0.1:${SEARXNG_PORT}/" >/dev/null 2>&1 \
       || curl -sf "http://127.0.0.1:${SEARXNG_PORT}/healthz" >/dev/null 2>&1; then
      info "SearXNG healthy on :${SEARXNG_PORT}"
      break
    fi
    if [[ "${i}" -eq 30 ]]; then
      warn "SearXNG did not respond on :${SEARXNG_PORT} within 30s"
      ok=0
    fi
    sleep 1
  done

  if [[ "${NO_MODELS}" -eq 0 ]]; then
    local count
    count="$(find "${MODEL_DIR}" -maxdepth 1 -name '*.gguf' 2>/dev/null | wc -l | tr -d ' ')"
    if [[ "${count}" -lt 1 ]]; then
      warn "No GGUF files in ${MODEL_DIR}"
      ok=0
    else
      info "Found ${count} GGUF file(s) in ${MODEL_DIR}"
    fi
  fi

  [[ "${ok}" -eq 1 ]] || die "health check failed"
  info "Health check passed"
}

print_next_steps() {
  cat <<EOF

${PRODUCT_NAME} is installed.

Add launchers to PATH if needed:
  export PATH="${BIN_DIR}:\$PATH"
Or: source ${INSTALL_ROOT}/env.sh

Next:
  # Download models if you used --no-models
  ar-download-models

  # Start Plan A bot servers (needs GGUFs + enough RAM/VRAM), then research:
  ar-start-bots
  ar-run "What changed in Python 3.13?"
  ar-serve   # web UI on http://127.0.0.1:8800

SearXNG is on http://127.0.0.1:${SEARXNG_PORT}
llama-server: $(llama_binary_path)
models: ${MODEL_DIR}
package: ${INSTALL_ROOT}/current
EOF
}

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------
if [[ "${DO_UNINSTALL}" -eq 1 ]]; then
  do_uninstall
  exit 0
fi

need_cmd uname
need_cmd mktemp
need_cmd tar
need_cmd curl
need_cmd find
if ! have_cmd git; then
  confirm_sudo_once "install git (needed to resolve llama.cpp release tags)"
  if have_cmd apt-get; then
    run_root apt-get update -y
    run_root apt-get install -y git
  elif have_cmd dnf; then
    run_root dnf install -y git
  elif have_cmd brew; then
    brew install git
  else
    die "git is required to resolve llama.cpp tags"
  fi
fi

detect_platform
resolve_sudo
info "Platform ${PLATFORM}"

ensure_python
ensure_venv_module
ensure_docker
install_llama_server
install_package
write_config
write_launchers
download_models
start_searxng
health_check
print_next_steps
