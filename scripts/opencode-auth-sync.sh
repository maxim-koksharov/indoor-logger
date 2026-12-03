#!/usr/bin/env bash
#
# Copy the OpenCode authorisation and the UI preferences from the host into the
# container.
#
# Usage:
#   ./scripts/opencode-auth-sync.sh            # sync the credentials
#   ./scripts/opencode-auth-sync.sh --check    # report the state only
#   ./scripts/opencode-auth-sync.sh --force    # sync even when credentials exist
#
# The container keeps its OpenCode data in its own volumes, so the credentials
# are copied once after the first start.
#
# The credentials are streamed through stdin, they never touch a file, an
# environment variable or the command line:
#
#   opencode auth export opencode  ->  opencode auth import --standalone
#
set -euo pipefail
set +x

# shellcheck source=scripts/lib.sh
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"
load_env

CHECK_ONLY=0
FORCE=0

while [ "$#" -gt 0 ]; do
    case "$1" in
        --check)
            CHECK_ONLY=1
            shift
            ;;
        --force)
            FORCE=1
            shift
            ;;
        -h|--help)
            sed -n '2,10p' "${BASH_SOURCE[0]}"
            exit 0
            ;;
        *)
            fail "unknown option: $1"
            ;;
    esac
done

ensure_host_paths

command -v opencode >/dev/null 2>&1 || fail "opencode is not installed on the host"

if ! podman image exists "${IMAGE_NAME}" 2>/dev/null; then
    info "Building ${IMAGE_NAME}"
    compose build builder
fi

state="$(container_auth_list)"

if [ "${CHECK_ONLY}" = 1 ]; then
    if printf '%s' "${state}" | grep -q 'stored'; then
        info "the container has OpenCode credentials"
    else
        info "the container has no OpenCode credentials"
    fi
    exit 0
fi

if [ "${FORCE}" != 1 ] && printf '%s' "${state}" | grep -q 'stored'; then
    info "the container already has OpenCode credentials, nothing to do"
    exit 0
fi

info "Importing OpenCode credentials into the container"
# -T disables the pseudo terminal, otherwise the credentials would be echoed
# by the pty and the command would not receive them on stdin.
opencode auth export opencode | compose run --rm -T dev opencode auth import --standalone

# The UI preferences are optional. The service pointer (service.json) is not
# copied on purpose: it must stay private to the container, a shared pointer
# makes the host and the container replace the registration of each other.
if [ -f "${HOST_HOME}/.config/opencode/cli.json" ]; then
    info "Copying the OpenCode UI preferences into the container"
    compose run --rm -T dev bash -lc \
        'mkdir -p "${HOME}/.config/opencode" && cat > "${HOME}/.config/opencode/cli.json"' \
        < "${HOST_HOME}/.config/opencode/cli.json"
fi

info "Done. Verify with: ./scripts/dev.sh bash -c 'opencode auth list'"
