#!/usr/bin/env bash
# Install the latest autonomous-researcher release package from keepdevops/autonomous-researcher Releases.
set -euo pipefail

REPO="${AUTONOMOUS_RESEARCHER_REPO:-keepdevops/autonomous-researcher}"
INSTALL_ROOT="${AUTONOMOUS_RESEARCHER_HOME:-${HOME}/.autonomous-researcher}"
BIN_DIR="${AUTONOMOUS_RESEARCHER_BIN_DIR:-${HOME}/.local/bin}"
API_BASE="${AUTONOMOUS_RESEARCHER_API_BASE:-https://api.github.com}"
TMP_DIR=""

cleanup() {
  if [[ -n "${TMP_DIR}" && -d "${TMP_DIR}" ]]; then
    rm -rf "${TMP_DIR}"
  fi
}
trap cleanup EXIT

die() {
  echo "install.sh: $*" >&2
  exit 1
}

need_cmd() {
  command -v "$1" >/dev/null 2>&1 || die "missing required command: $1"
}

detect_platform() {
  local os arch
  os="$(uname -s | tr '[:upper:]' '[:lower:]')"
  arch="$(uname -m)"

  case "${os}" in
    linux) os="linux" ;;
    darwin) os="darwin" ;;
    mingw*|msys*|cygwin*) os="windows" ;;
    *) die "unsupported OS: $(uname -s). See https://github.com/${REPO}/releases" ;;
  esac

  case "${arch}" in
    x86_64|amd64) arch="x86_64" ;;
    aarch64|arm64) arch="arm64" ;;
    *) die "unsupported architecture: ${arch}. See https://github.com/${REPO}/releases" ;;
  esac

  PLATFORM="${os}-${arch}"
}

fetch_latest_release_json() {
  local url="${API_BASE}/repos/${REPO}/releases/latest"
  if command -v curl >/dev/null 2>&1; then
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
  local url="$1"
  local out="$2"
  if command -v curl >/dev/null 2>&1; then
    curl -fL --retry 3 --retry-delay 2 -o "${out}" "${url}"
  else
    wget -O "${out}" "${url}"
  fi
}

pick_asset() {
  local release_json_file="$1"
  local tag="$2"
  local platform="$3"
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

write_launcher() {
  local name="$1"
  local rel="$2"
  local dest="${BIN_DIR}/${name}"
  cat > "${dest}" <<EOF
#!/usr/bin/env bash
set -euo pipefail
ROOT="\${AUTONOMOUS_RESEARCHER_CURRENT:-${INSTALL_ROOT}/current}"
VENV="\${ROOT}/.venv"
if [[ ! -x "\${VENV}/bin/python" ]]; then
  echo "${name}: missing venv at \${VENV}; re-run install.sh" >&2
  exit 1
fi
export PATH="\${VENV}/bin:\${PATH}"
export PYTHONPATH="\${ROOT}\${PYTHONPATH:+:\${PYTHONPATH}}"
cd "\${ROOT}"
exec "\${ROOT}/${rel}" "\$@"
EOF
  chmod 755 "${dest}"
}

setup_venv() {
  local root="$1"
  local py=""
  if command -v python3.12 >/dev/null 2>&1; then
    py="python3.12"
  elif command -v python3.11 >/dev/null 2>&1; then
    py="python3.11"
  elif command -v python3 >/dev/null 2>&1; then
    py="python3"
  else
    die "need python3.11+ (python3.12 preferred)"
  fi

  local major minor
  major="$("${py}" -c 'import sys; print(sys.version_info[0])')"
  minor="$("${py}" -c 'import sys; print(sys.version_info[1])')"
  if [[ "${major}" != "3" || "${minor}" -lt 11 ]]; then
    die "Python 3.11+ required (found $("${py}" -V 2>&1))"
  fi

  echo "Creating virtualenv with ${py}..."
  if ! "${py}" -m venv "${root}/.venv"; then
    die "failed to create virtualenv. On Debian/Ubuntu install python3-venv (for example python3.12-venv), then re-run."
  fi
  # shellcheck disable=SC1091
  source "${root}/.venv/bin/activate"
  python -m pip install -U pip
  python -m pip install -r "${root}/requirements.txt"
  deactivate
}

main() {
  need_cmd uname
  need_cmd tar
  need_cmd mktemp
  need_cmd python3
  if ! command -v curl >/dev/null 2>&1 && ! command -v wget >/dev/null 2>&1; then
    die "need curl or wget"
  fi

  detect_platform
  case "${PLATFORM}" in
    linux-x86_64|linux-arm64) ;;
    *)
      die "scripted install is documented for Linux. Download manually from https://github.com/${REPO}/releases"
      ;;
  esac

  TMP_DIR="$(mktemp -d)"

  echo "Looking up latest release for ${REPO} (${PLATFORM})..."
  local release_json_file="${TMP_DIR}/release.json"
  fetch_latest_release_json > "${release_json_file}" || die "failed to fetch latest release metadata"

  local tag asset_name asset_url parsed
  tag="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1], encoding="utf-8")).get("tag_name") or "")' "${release_json_file}")"
  [[ -n "${tag}" ]] || die "latest release has no tag_name"

  parsed="$(pick_asset "${release_json_file}" "${tag}" "${PLATFORM}" || true)"
  asset_name="${parsed%%$'\t'*}"
  asset_url="${parsed#*$'\t'}"
  [[ -n "${asset_name}" && -n "${asset_url}" && "${asset_name}" != "${asset_url}" ]] || \
    die "no autonomous-researcher *.tar.gz asset in ${tag}. See https://github.com/${REPO}/releases"

  echo "Downloading ${asset_name} (${tag})..."
  local archive="${TMP_DIR}/${asset_name}"
  download_file "${asset_url}" "${archive}" || die "download failed: ${asset_url}"

  local version="${tag#v}"
  local dest="${INSTALL_ROOT}/${version}"
  echo "Extracting to ${dest}..."
  rm -rf "${dest}"
  mkdir -p "${dest}"
  tar -xzf "${archive}" -C "${dest}" --strip-components=1

  if [[ ! -f "${dest}/requirements.txt" || ! -f "${dest}/setup.sh" || ! -f "${dest}/run.sh" ]]; then
    die "archive layout mismatch: expected requirements.txt, setup.sh, and run.sh at package root"
  fi
  chmod +x "${dest}"/*.sh "${dest}/scripts/"*.sh 2>/dev/null || true

  setup_venv "${dest}"

  ln -sfn "${dest}" "${INSTALL_ROOT}/current"
  mkdir -p "${BIN_DIR}"
  write_launcher "ar-run" "run.sh"
  write_launcher "ar-serve" "serve.sh"
  write_launcher "ar-start-all" "start-all.sh"
  write_launcher "ar-stop" "stop.sh"
  write_launcher "ar-start-llm" "start-llm.sh"
  write_launcher "ar-start-searxng" "start-searxng.sh"
  write_launcher "ar-start-yacy" "start-yacy.sh"
  write_launcher "ar-start-embed" "start-embed.sh"
  write_launcher "ar-start-bots" "scripts/start-bots.sh"
  write_launcher "ar-stop-bots" "scripts/stop-bots.sh"
  write_launcher "ar-download-models" "scripts/download-models.sh"

  echo "Installed: ${dest}"
  echo "Launchers in ${BIN_DIR}: ar-run, ar-serve, ar-start-all, ar-stop, ar-start-bots, ar-download-models, ..."
  if ! command -v ar-run >/dev/null 2>&1; then
    echo "Add ${BIN_DIR} to your PATH, for example:"
    echo "  export PATH=\"${BIN_DIR}:\$PATH\""
  fi
  echo "Next: set llama_binary / LLAMA_BINARY, run ar-download-models, then ar-start-all \"your question\""
  echo "Docker is required for SearXNG."
}

main "$@"
