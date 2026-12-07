#
# Development environment for the ESP8266 indoor-logger project.
#
# Build:
#   podman-compose build builder
#
# Run:
#   ./scripts/dev.sh
#   ./scripts/dev.sh bash
#
# The image is intended for rootless Podman. The container user is mapped to
# the host user through userns_mode=keep-id, so project files do not become
# root-owned on the host.
#

FROM docker.io/library/ubuntu:22.04

LABEL org.opencontainers.image.title="indoor-logger ESP8266 dev environment"
LABEL org.opencontainers.image.description="ESP8266 RTOS SDK, Xtensa toolchain, serial tools and OpenCode"

ARG DEBIAN_FRONTEND=noninteractive
ARG HOST_UID=1000
ARG HOST_GID=1000
ARG HOST_USER=developer

# Ubuntu mirror used inside the image. Leave the default unless the host needs
# another mirror, for example:
#   --build-arg UBUNTU_MIRROR=mirror.example.com
ARG UBUNTU_MIRROR=archive.ubuntu.com

# Pinned ESP8266 RTOS SDK release/v3.4 revision and toolchain checksums.
ARG ESP_SDK_REF=release/v3.4
ARG ESP_SDK_COMMIT=57350732cb9f4db41d29352a614c21d58e357f3d
ARG ESP_TOOLCHAIN_URL=https://dl.espressif.com/dl/xtensa-lx106-elf-gcc8_4_0-esp-2020r3-linux-amd64.tar.gz
ARG ESP_TOOLCHAIN_SHA256=0a1804b5e2231c6db8b72af6bc2a0f9a5b6994cfba29956d412651109f13fe7e
ARG OPENCODE_VERSION=2.4.5
ARG OPENCODE_SHA256=51a439e5522d4dd05c2ac8e97cf3cfddeffdc3d4116f644acb901741d940fdff

# Python packages of the SDK virtual environment.
#
# setuptools is pinned below the version that removed pkg_resources, which is
# still used by the ESP8266 SDK v3.4 tools. setuptools 82.0.0 and newer no
# longer ship pkg_resources at all, so check_python_dependencies.py fails
# there and idf.py stops working.
#
# click is pinned below 9.0.0, which removes click.MultiCommand. The idf.py of
# the ESP8266 SDK v3.4 is built on MultiCommand, so a newer click breaks it.
ARG PIP_VERSION=24.3.1
ARG SETUPTOOLS_VERSION=80.9.0
ARG WHEEL_VERSION=0.45.1
ARG CLICK_VERSION=8.1.8

# pkg_resources of setuptools 80.x prints a deprecation notice on every import,
# so every idf.py call would repeat it. The import still works, the notice is
# only noise.
ENV HOME=/home/${HOST_USER} \
    LANG=C.UTF-8 \
    LC_ALL=C.UTF-8 \
    CCACHE_DIR=/home/${HOST_USER}/.ccache \
    IDF_PATH=/opt/esp8266/ESP8266_RTOS_SDK \
    ESP8266_SDK_PATH=/opt/esp8266/ESP8266_RTOS_SDK \
    ESP8266_TOOLCHAIN=/opt/esp8266/xtensa-lx106-elf \
    PYTHONWARNINGS="ignore:pkg_resources is deprecated" \
    PATH=/opt/esp8266/xtensa-lx106-elf/bin:/opt/esp8266/venv/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

# ---------------------------------------------------------------------------
# Build, flash, serial and OpenCode dependencies.
# ---------------------------------------------------------------------------
RUN set -eux; \
    if [ "${UBUNTU_MIRROR}" != "archive.ubuntu.com" ]; then \
        sed -i \
            -e "s|http://archive.ubuntu.com|https://${UBUNTU_MIRROR}|g" \
            -e "s|http://security.ubuntu.com|https://${UBUNTU_MIRROR}|g" \
            /etc/apt/sources.list; \
    fi; \
    apt-get update; \
    apt-get install -y --no-install-recommends \
        binutils \
        bison \
        build-essential \
        ca-certificates \
        ccache \
        cmake \
        curl \
        file \
        flex \
        gdb-multiarch \
        git \
        gperf \
        iputils-ping \
        less \
        libffi-dev \
        libncurses-dev \
        libssl-dev \
        libudev1 \
        libusb-1.0-0 \
        locales \
        make \
        minicom \
        nano \
        net-tools \
        ninja-build \
        picocom \
        pkg-config \
        procps \
        python3 \
        python3-dev \
        python3-pip \
        python3-serial \
        python3-venv \
        python-is-python3 \
        ripgrep \
        socat \
        tar \
        unzip \
        usbutils \
        vim-tiny \
        wget \
        xxd \
        xz-utils \
    && locale-gen en_US.UTF-8 \
    && rm -rf /var/lib/apt/lists/*

# ---------------------------------------------------------------------------
# Unprivileged user matching the host user under Podman keep-id.
# ---------------------------------------------------------------------------
RUN set -eux; \
    userdel -r ubuntu 2>/dev/null || true; \
    groupdel ubuntu 2>/dev/null || true; \
    groupadd -g "${HOST_GID}" "${HOST_USER}"; \
    useradd -u "${HOST_UID}" -g "${HOST_GID}" -m -d "${HOME}" -s /bin/bash "${HOST_USER}"; \
    mkdir -p \
        /workspace \
        "${HOME}/.cache" \
        "${HOME}/.ccache" \
        "${HOME}/.config/opencode" \
        "${HOME}/.local/share/opencode" \
        "${HOME}/.local/state/opencode"; \
    chown -R "${HOST_UID}:${HOST_GID}" "${HOME}" /workspace

# ---------------------------------------------------------------------------
# Xtensa LX106 toolchain for ESP8266.
# ---------------------------------------------------------------------------
RUN set -eux; \
    curl -fsSL -o /tmp/xtensa.tar.gz \
        "${ESP_TOOLCHAIN_URL}"; \
    echo "${ESP_TOOLCHAIN_SHA256}  /tmp/xtensa.tar.gz" | sha256sum -c -; \
    mkdir -p /opt/esp8266; \
    tar -xzf /tmp/xtensa.tar.gz -C /opt/esp8266; \
    rm -f /tmp/xtensa.tar.gz; \
    xtensa-lx106-elf-gcc --version

# ---------------------------------------------------------------------------
# ESP8266 RTOS SDK.
# ---------------------------------------------------------------------------
RUN set -eux; \
    git clone \
        --depth 1 \
        --shallow-submodules \
        --recursive \
        --branch "${ESP_SDK_REF}" \
        https://github.com/espressif/ESP8266_RTOS_SDK.git \
        /opt/esp8266/ESP8266_RTOS_SDK; \
    test "$(git -C /opt/esp8266/ESP8266_RTOS_SDK rev-parse HEAD)" = "${ESP_SDK_COMMIT}"; \
    git config --global --add safe.directory /opt/esp8266/ESP8266_RTOS_SDK

# ---------------------------------------------------------------------------
# Python environment for the SDK and esptool.
#
# setuptools is pinned below the version that removed pkg_resources, which is
# still used by the ESP8266 SDK v3.4 tools. click is pinned below 9.0.0,
# which removes click.MultiCommand, the base class of the SDK idf.py.
# The pins are applied again after requirements.txt, so a resolver that
# ignores them cannot silently upgrade either package.
# ---------------------------------------------------------------------------
RUN set -eux; \
    python3 -m venv /opt/esp8266/venv; \
    /opt/esp8266/venv/bin/pip install --no-cache-dir --upgrade \
        "pip==${PIP_VERSION}" \
        "setuptools==${SETUPTOOLS_VERSION}" \
        "wheel==${WHEEL_VERSION}" \
        "click==${CLICK_VERSION}"; \
    /opt/esp8266/venv/bin/pip install --no-cache-dir \
        -r /opt/esp8266/ESP8266_RTOS_SDK/requirements.txt; \
    /opt/esp8266/venv/bin/pip install --no-cache-dir --upgrade \
        "setuptools==${SETUPTOOLS_VERSION}" \
        "click==${CLICK_VERSION}"; \
    /opt/esp8266/venv/bin/python -c "import pkg_resources"

# ---------------------------------------------------------------------------
# OpenCode.
#
# The version check runs with a scratch HOME. The OpenCode client creates its
# log and repository directories in the home directory on the first start, and
# root owned directories there would block the container user later: the
# container user is not allowed to change their owner.
# ---------------------------------------------------------------------------
RUN set -eux; \
    curl -fsSL -o /tmp/opencode.tar.gz \
        "https://github.com/anomalyco/opencode/releases/download/v${OPENCODE_VERSION}/opencode-linux-x64.tar.gz"; \
    echo "${OPENCODE_SHA256}  /tmp/opencode.tar.gz" | sha256sum -c -; \
    mkdir -p /tmp/opencode-bin; \
    tar -xzf /tmp/opencode.tar.gz -C /tmp/opencode-bin; \
    install -m 0755 \
        "$(find /tmp/opencode-bin -maxdepth 2 -type f -name opencode | head -n 1)" \
        /usr/local/bin/opencode; \
    rm -rf /tmp/opencode-bin /tmp/opencode.tar.gz; \
    HOME=/tmp/opencode-check opencode --version; \
    rm -rf /tmp/opencode-check; \
    chown -R "${HOST_UID}:${HOST_GID}" "${HOME}"

# The container starts as the unprivileged mapped user. Do not chown /workspace
# from the entrypoint: rootless keep-id already maps file ownership correctly.
COPY docker-entrypoint.sh /usr/local/bin/docker-entrypoint.sh
RUN chmod 0755 /usr/local/bin/docker-entrypoint.sh

RUN { \
        printf 'alias ll="ls -alF"\n'; \
        printf 'alias gs="git status"\n'; \
        printf 'export ESP8266_SDK_PATH="${IDF_PATH}"\n'; \
    } > /etc/profile.d/indoor-logger.sh

USER ${HOST_USER}
WORKDIR /workspace

ENTRYPOINT ["/usr/local/bin/docker-entrypoint.sh"]
CMD ["opencode"]
