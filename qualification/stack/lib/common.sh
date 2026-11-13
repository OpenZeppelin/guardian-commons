# Shared helpers for a product's qualification run.sh. Source this file; it
# defines functions only and changes no shell options.
#
#   source "${GUARDIAN_COMMONS_DIR}/qualification/stack/lib/common.sh"

QUAL_CLEANUPS=()

qual_log() { printf '[qualification] %s\n' "$*" >&2; }

qual_die() {
  # qual_die CODE MESSAGE: setup and usage problems exit with the report's codes (2, 4).
  local code="$1"
  shift
  qual_log "$*"
  exit "${code}"
}

# Registers a command to run at exit, in reverse order of registration.
qual_on_exit() { QUAL_CLEANUPS+=("$*"); }

qual_run_cleanups() {
  local i
  for ((i = ${#QUAL_CLEANUPS[@]} - 1; i >= 0; i--)); do
    eval "${QUAL_CLEANUPS[i]}" >/dev/null 2>&1 || true
  done
}

# A free TCP port on 127.0.0.1.
qual_free_port() {
  python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1]); s.close()'
}

# qual_wait_http URL [SECONDS]: waits until URL answers 2xx.
qual_wait_http() {
  local url="$1" seconds="${2:-60}" i
  for ((i = 0; i < seconds * 2; i++)); do
    curl -sf -o /dev/null "${url}" && return 0
    sleep 0.5
  done
  qual_log "timed out after ${seconds}s waiting for ${url}"
  return 1
}

# qual_wait_cmd SECONDS CMD...: waits until CMD succeeds.
qual_wait_cmd() {
  local seconds="$1" i
  shift
  for ((i = 0; i < seconds * 2; i++)); do
    "$@" >/dev/null 2>&1 && return 0
    sleep 0.5
  done
  qual_log "timed out after ${seconds}s waiting for: $*"
  return 1
}

# The address a container uses to reach a port published on the host's
# loopback. On Linux the container shares the host network
# (qual_container_net_args), so it is 127.0.0.1; Docker Desktop routes
# host.docker.internal to the host's loopback.
qual_host_alias() {
  if [[ "$(uname -s)" == "Linux" ]]; then echo 127.0.0.1; else echo host.docker.internal; fi
}

# Docker arguments that let a container reach host loopback services and be
# reached on host port PORT (the container must listen on CONTAINER_PORT).
# qual_container_net_args HOST_PORT CONTAINER_PORT
qual_container_net_args() {
  if [[ "$(uname -s)" == "Linux" ]]; then
    echo "--network host"
  else
    echo "-p 127.0.0.1:$1:$2"
  fi
}

# The listen address to give a server in a container started with
# qual_container_net_args HOST_PORT CONTAINER_PORT.
qual_container_listen() {
  if [[ "$(uname -s)" == "Linux" ]]; then echo "127.0.0.1:$1"; else echo "0.0.0.0:$2"; fi
}

# Rewrites loopback hosts in a URL to the address a container uses for the host.
qual_url_for_container() {
  local alias
  alias="$(qual_host_alias)"
  sed -E "s#//(127\.0\.0\.1|localhost)([:/])#//${alias}\2#" <<<"$1"
}

# qual_image_digest IMAGE: the local image id, the identity a report records.
qual_image_digest() { docker image inspect --format '{{.Id}}' "$1"; }

# Replaces every value of the named environment variables in stdin with
# <redacted>, so logs attached to a run carry no secrets.
# qual_redact VAR...
qual_redact() {
  local args=() name value
  for name in "$@"; do
    value="${!name:-}"
    [[ ${#value} -ge 4 ]] && args+=(-e "s#$(printf '%s' "${value}" | sed 's/[#.[\*^$/]/\\&/g')#<redacted>#g")
  done
  if [[ ${#args[@]} -eq 0 ]]; then cat; else sed "${args[@]}"; fi
}

# A run id that sorts by time and is unique per process.
qual_run_id() { echo "$(date -u +%Y%m%dT%H%M%SZ)-$$"; }
