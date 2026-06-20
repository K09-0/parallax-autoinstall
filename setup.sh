#!/usr/bin/env bash
set -euo pipefail

PROJECT_DIR="parallax-cluster"
MAX_NODE_COUNT=100
PROXIES=()
COMPOSE_CMD=()
START_SERVICES=1
INSTALL_DOCKER=1
PROXY_FILE_INPUT="${PROXY_FILE_INPUT:-}"
GRAI_WALLET="${GRAI_WALLET_ADDRESS:-}"
TG_BOT_TOKEN="${TG_BOT_TOKEN:-}"
TG_CHAT_ID="${TG_CHAT_ID:-}"
NODE_COUNT="${NODE_COUNT:-}"

usage() {
  cat <<EOF
Usage: ./setup.sh [options]

Options:
  --wallet VALUE        GRAI wallet address. Prompted when omitted.
  --nodes VALUE         Number of Parallax nodes, 1-${MAX_NODE_COUNT}. Prompted when omitted.
  --proxy-file PATH     Read proxies from a file. One proxy per line.
  --no-install          Do not install Docker automatically.
  --no-start            Generate files but do not run Docker Compose.
  -h, --help            Show this help message.

Proxy formats:
  host:port
  host:port:user:pass
  [IPv6]:port
  [IPv6]:port:user:pass
EOF
}

die() {
  echo "Error: $*" >&2
  exit 1
}

prompt_if_empty() {
  local -n ref="$1"
  local prompt="$2"
  local default_value="${3:-}"
  local value="${ref:-$default_value}"

  if [[ -z "$value" ]]; then
    read -r -p "$prompt" value
  fi

  ref="$value"
}

parse_args() {
  while (($#)); do
    case "$1" in
      --wallet)
        [[ $# -ge 2 ]] || die "--wallet requires a value"
        GRAI_WALLET="$2"
        shift 2
        ;;
      --nodes)
        [[ $# -ge 2 ]] || die "--nodes requires a value"
        NODE_COUNT="$2"
        shift 2
        ;;
      --proxy-file)
        [[ $# -ge 2 ]] || die "--proxy-file requires a value"
        PROXY_FILE_INPUT="$2"
        shift 2
        ;;
      --no-install)
        INSTALL_DOCKER=0
        shift
        ;;
      --no-start)
        START_SERVICES=0
        shift
        ;;
      -h|--help)
        usage
        exit 0
        ;;
      *)
        die "Unknown option: $1"
        ;;
    esac
  done
}

normalize_proxy() {
  local raw="${1%$'\r'}"
  raw="${raw#"${raw%%[![:space:]]*}"}"
  raw="${raw%"${raw##*[![:space:]]}"}"

  [[ -z "$raw" || "$raw" == \#* ]] && return 1

  raw="${raw#http://}"
  raw="${raw#https://}"

  local host=""
  local port=""
  local auth=""
  local user=""
  local pass=""

  if [[ "$raw" =~ ^\[([0-9a-fA-F:.]+)\]:([0-9]{1,5})(:([^:]+):([^:]+))?$ ]]; then
    host="[${BASH_REMATCH[1]}]"
    port="${BASH_REMATCH[2]}"
    auth="${BASH_REMATCH[3]:-}"
    user="${BASH_REMATCH[4]:-}"
    pass="${BASH_REMATCH[5]:-}"
  elif [[ "$raw" =~ ^([A-Za-z0-9.-]+):([0-9]{1,5})(:([^:]+):([^:]+))?$ ]]; then
    host="${BASH_REMATCH[1]}"
    port="${BASH_REMATCH[2]}"
    auth="${BASH_REMATCH[3]:-}"
    user="${BASH_REMATCH[4]:-}"
    pass="${BASH_REMATCH[5]:-}"
  else
    echo "Invalid proxy format: $raw" >&2
    return 1
  fi

  if (( port < 1 || port > 65535 )); then
    echo "Invalid proxy port: $port" >&2
    return 1
  fi

  if [[ -n "$auth" && ( -z "$user" || -z "$pass" ) ]]; then
    echo "Proxy authentication requires both user and password: $raw" >&2
    return 1
  fi

  if [[ -n "$user" ]]; then
    printf '%s:%s:%s:%s\n' "$host" "$port" "$user" "$pass"
  else
    printf '%s:%s\n' "$host" "$port"
  fi
}

read_proxies() {
  PROXIES=()
  local line=""
  local normalized=""

  if [[ -n "$PROXY_FILE_INPUT" ]]; then
    [[ -f "$PROXY_FILE_INPUT" ]] || die "Proxy file not found: $PROXY_FILE_INPUT"

    while IFS= read -r line || [[ -n "$line" ]]; do
      if normalized=$(normalize_proxy "$line"); then
        PROXIES+=("$normalized")
      fi
    done < "$PROXY_FILE_INPUT"

    return
  fi

  prompt_if_empty USE_PROXY "Use proxies? [y/N]: " "n"
  USE_PROXY="${USE_PROXY,,}"

  if [[ "$USE_PROXY" != "y" && "$USE_PROXY" != "yes" ]]; then
    return
  fi

  echo "Enter proxies one per line. Type 'done' when finished."

  while true; do
    read -r -p "Proxy: " line

    if [[ "$line" == "done" ]]; then
      break
    fi

    if normalized=$(normalize_proxy "$line"); then
      PROXIES+=("$normalized")
    else
      echo "Proxy was not added."
    fi
  done
}

validate_inputs() {
  [[ -n "$GRAI_WALLET" ]] || die "GRAI wallet is required"
  [[ -n "$NODE_COUNT" ]] || die "Node count is required"
  [[ "$NODE_COUNT" =~ ^[0-9]+$ ]] || die "Node count must be a positive integer"

  if (( NODE_COUNT < 1 || NODE_COUNT > MAX_NODE_COUNT )); then
    die "Node count must be between 1 and ${MAX_NODE_COUNT}"
  fi
}

install_docker() {
  if [[ "$INSTALL_DOCKER" -ne 1 ]]; then
    die "Docker is required but automatic installation is disabled"
  fi

  if [[ $EUID -ne 0 ]] && ! command -v sudo >/dev/null 2>&1; then
    die "sudo is required to install Docker"
  fi

  if ! command -v apt-get >/dev/null 2>&1; then
    die "Automatic Docker installation supports Debian and Ubuntu"
  fi

  if [[ ! -f /etc/os-release ]]; then
    die "Cannot detect Linux distribution"
  fi

  . /etc/os-release

  case "$ID" in
    ubuntu|debian) ;;
    *) die "Automatic Docker installation supports Debian and Ubuntu, got: $ID" ;;
  esac

  [[ -n "${VERSION_CODENAME:-}" ]] || die "Cannot detect distribution codename"

  local sudo_cmd=""
  if [[ $EUID -ne 0 ]]; then
    sudo_cmd="sudo"
  fi

  $sudo_cmd apt-get update
  $sudo_cmd apt-get install -y ca-certificates curl gnupg

  $sudo_cmd install -d -m 0755 /etc/apt/keyrings
  curl -fsSL "https://download.docker.com/linux/${ID}/gpg" | $sudo_cmd gpg --dearmor --yes -o /etc/apt/keyrings/docker.gpg
  $sudo_cmd chmod a+r /etc/apt/keyrings/docker.gpg

  local repo="deb [arch=$($sudo_cmd dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/${ID} ${VERSION_CODENAME} stable"
  printf '%s\n' "$repo" | $sudo_cmd tee /etc/apt/sources.list.d/docker.list >/dev/null

  $sudo_cmd apt-get update
  $sudo_cmd apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin

  if command -v systemctl >/dev/null 2>&1; then
    $sudo_cmd systemctl enable --now docker >/dev/null 2>&1 || true
  fi
}

ensure_docker() {
  if ! command -v docker >/dev/null 2>&1; then
    install_docker
  fi

  if ! docker info >/dev/null 2>&1; then
    if [[ $EUID -eq 0 ]] || command -v sudo >/dev/null 2>&1; then
      local sudo_cmd=""
      if [[ $EUID -ne 0 ]]; then
        sudo_cmd="sudo"
      fi

      if command -v systemctl >/dev/null 2>&1; then
        $sudo_cmd systemctl enable --now docker >/dev/null 2>&1 || true
      fi
    fi
  fi

  docker info >/dev/null 2>&1 || die "Docker daemon is not running"

  if docker compose version >/dev/null 2>&1; then
    COMPOSE_CMD=(docker compose)
  elif command -v docker-compose >/dev/null 2>&1; then
    COMPOSE_CMD=(docker-compose)
  else
    die "Docker Compose is required"
  fi
}

write_env() {
  cat > "${PROJECT_DIR}/.env" <<EOF
GRAI_WALLET_ADDRESS=${GRAI_WALLET}
TG_BOT_TOKEN=${TG_BOT_TOKEN}
TG_CHAT_ID=${TG_CHAT_ID}
EOF

  chmod 600 "${PROJECT_DIR}/.env"
}

write_proxy_file() {
  if (( ${#PROXIES[@]} > 0 )); then
    printf '%s\n' "${PROXIES[@]}" > "${PROJECT_DIR}/proxies/proxies.list"
    chmod 600 "${PROJECT_DIR}/proxies/proxies.list"
  else
    rm -f "${PROJECT_DIR}/proxies/proxies.list"
  fi
}

write_tg_notify_script() {
  cat > "${PROJECT_DIR}/scripts/tg-notify.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

ENV_FILE="${ENV_FILE:-../.env}"
MESSAGE="$*"

if [[ -z "$MESSAGE" ]]; then
  exit 0
fi

TOKEN=$(awk -F= '$1 == "TG_BOT_TOKEN" { print $2; exit }' "$ENV_FILE")
CHAT_ID=$(awk -F= '$1 == "TG_CHAT_ID" { print $2; exit }' "$ENV_FILE")

if [[ -z "${TOKEN:-}" || -z "${CHAT_ID:-}" ]]; then
  exit 0
fi

curl -fsS -X POST "https://api.telegram.org/bot${TOKEN}/sendMessage" \
  --data-urlencode "chat_id=${CHAT_ID}" \
  --data-urlencode "text=${MESSAGE}" \
  --data-urlencode "parse_mode=Markdown" >/dev/null
EOF

  chmod 700 "${PROJECT_DIR}/scripts/tg-notify.sh"
}

write_proxy_rotator_script() {
  cat > "${PROJECT_DIR}/scripts/proxy-rotator.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

PROXY_FILE="${PROXY_FILE:-../proxies/proxies.list}"

if [[ ! -s "$PROXY_FILE" ]]; then
  exit 0
fi

mapfile -t PROXIES < "$PROXY_FILE"
PROXY_COUNT=${#PROXIES[@]}

if (( PROXY_COUNT == 0 )); then
  exit 0
fi

CURRENT_PROXY_INDEX="${CURRENT_PROXY_INDEX:-0}"

if ! [[ "$CURRENT_PROXY_INDEX" =~ ^[0-9]+$ ]] || (( CURRENT_PROXY_INDEX >= PROXY_COUNT )); then
  CURRENT_PROXY_INDEX=0
fi

RAW_PROXY="${PROXIES[$CURRENT_PROXY_INDEX]%$'\r'}"

if [[ "$RAW_PROXY" =~ ^\[([^]]+)\]:([0-9]+):([^:]+):([^:]+)$ ]]; then
  HTTP_PROXY="http://${BASH_REMATCH[3]}:${BASH_REMATCH[4]}@[${BASH_REMATCH[1]}]:${BASH_REMATCH[2]}"
elif [[ "$RAW_PROXY" =~ ^([^:]+):([0-9]+):([^:]+):([^:]+)$ ]]; then
  HTTP_PROXY="http://${BASH_REMATCH[3]}:${BASH_REMATCH[4]}@${BASH_REMATCH[1]}:${BASH_REMATCH[2]}"
elif [[ "$RAW_PROXY" =~ ^\[([^]]+)\]:([0-9]+)$ ]]; then
  HTTP_PROXY="http://[${BASH_REMATCH[1]}]:${BASH_REMATCH[2]}"
elif [[ "$RAW_PROXY" =~ ^([^:]+):([0-9]+)$ ]]; then
  HTTP_PROXY="http://${BASH_REMATCH[1]}:${BASH_REMATCH[2]}"
else
  echo "Invalid proxy entry: $RAW_PROXY" >&2
  exit 1
fi

export HTTP_PROXY="$HTTP_PROXY"
export HTTPS_PROXY="$HTTP_PROXY"
export ALL_PROXY="$HTTP_PROXY"
export CURRENT_PROXY_INDEX=$(( (CURRENT_PROXY_INDEX + 1) % PROXY_COUNT ))
EOF

  chmod 700 "${PROJECT_DIR}/scripts/proxy-rotator.sh"
}

write_compose() {
  {
    echo "services:"

    for ((i = 1; i <= NODE_COUNT; i++)); do
      echo "  node${i}:"
      echo "    image: gradientnetwork/parallax:latest"
      echo "    container_name: parallax_node${i}"
      echo "    restart: unless-stopped"
      echo "    env_file:"
      echo "      - .env"

      if (( ${#PROXIES[@]} > 0 )); then
        echo "    environment:"
        echo "      CURRENT_PROXY_INDEX: \"$((i - 1))\""
      fi

      echo "    network_mode: host"
    done
  } > "${PROJECT_DIR}/docker-compose.yml"

  chmod 600 "${PROJECT_DIR}/docker-compose.yml"
}

start_services() {
  if [[ "$START_SERVICES" -ne 1 ]]; then
    return
  fi

  (
    cd "${PROJECT_DIR}"
    "${COMPOSE_CMD[@]}" up -d
  )
}

send_notification() {
  if [[ -z "$TG_BOT_TOKEN" || -z "$TG_CHAT_ID" ]]; then
    return
  fi

  "${PROJECT_DIR}/scripts/tg-notify.sh" "Parallax cluster generated. nodes=${NODE_COUNT} proxies=${#PROXIES[@]}"
}

main() {
  parse_args "$@"
  prompt_if_empty GRAI_WALLET "Enter GRAI wallet address: "
  prompt_if_empty NODE_COUNT "Enter node count: " "1"
  read_proxies
  validate_inputs

  mkdir -p "${PROJECT_DIR}/proxies" "${PROJECT_DIR}/scripts"

  write_env
  write_proxy_file
  write_tg_notify_script
  write_proxy_rotator_script
  write_compose

  if [[ "$START_SERVICES" -eq 1 ]]; then
    ensure_docker
    start_services
  fi

  send_notification

  echo "Generated ${NODE_COUNT} Parallax node service(s) in ${PROJECT_DIR}/docker-compose.yml"

  if [[ "$START_SERVICES" -eq 1 ]]; then
    echo "Run 'cd ${PROJECT_DIR} && ${COMPOSE_CMD[*]} up -d' to restart the cluster."
  else
    echo "Run 'cd ${PROJECT_DIR} && docker compose up -d' when Docker is ready."
  fi
}

main "$@"
