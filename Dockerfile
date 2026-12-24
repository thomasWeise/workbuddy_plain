# syntax=docker/dockerfile:1.4
FROM ubuntu:26.10

# All image-level environment settings are declared here so that every build
# step and the final container see the same values.
# Scripts use ${VAR:-default} only to remain usable if a value is missing.

# Set the locales.
ENV LANG=C.UTF-8
ENV LC_ALL=C.UTF-8

# Let WorkBuddy select the Bubblewrap backend for its Linux CLI sandbox.
# Bubblewrap stays unprivileged.
# In this container its user-namespace probe fails and WorkBuddy falls back
# to its seccomp-only supervisor.
ENV ENABLE_LINUX_SANDBOX_CLI=1
ENV WORKBUDDY_ENABLE_LINUX_SANDBOX_CLI=1
ENV WB_SANDBOX_BACKEND=bwrap

# Shared Python venv and npm global environment.
# These paths may not exist yet during early build steps; that is harmless
# because /usr/bin remains in PATH.
ENV VIRTUAL_ENV="/home/user/venv"
ENV NPM_CONFIG_PREFIX="/home/user/nodeenv"
ENV PATH="${VIRTUAL_ENV}/bin:${NPM_CONFIG_PREFIX}/bin:${PATH}"
# The safe archive wrappers live in the user's private bin directory.
ENV PATH="/home/user/.local/bin:${PATH}"
ENV NODE_PATH="${NPM_CONFIG_PREFIX}/lib/node_modules"
ENV NO_PROXY="localhost,127.0.0.1,::1"
ENV no_proxy="localhost,127.0.0.1,::1"
# Raise the WorkBuddy CLI MCP tool-result display cap from its 20000-token
# default (80000 characters) to 100000 tokens (400000 characters).
ENV MAX_MCP_OUTPUT_TOKENS=100000

# Shared workspace roots for derived images and their MCP servers.
# The first root is the classic /workspace volume, the second is the agent workspace.
ENV WORKBUDDY_WORKSPACE_ROOTS="/workspace:/home/user/WorkBuddy"

# GUI and software rendering.
ENV DISPLAY=:0
ENV GDK_BACKEND=x11
ENV XDG_SESSION_TYPE=x11
ENV XDG_CURRENT_DESKTOP=GNOME
ENV LIBGL_ALWAYS_SOFTWARE=1
ENV GALLIUM_DRIVER=llvmpipe
ENV MESA_LOADER_DRIVER_OVERRIDE=swrast

# Here we copy the container-internal launcher scripts.
COPY resources/filesystem_watchdog.sh /usr/local/bin/filesystem_watchdog.sh
COPY resources/start_session.sh /usr/local/bin/start_session.sh
COPY resources/start_workbuddy.sh /usr/local/bin/start_workbuddy.sh
COPY resources/use_system_runtimes.sh /usr/local/bin/use_system_runtimes.sh
COPY resources/mcp_tests/sheetagent.sh /usr/local/libexec/wb-tests/sheetagent.sh

# Shared build helpers are baked into the plain image so that every derived
# image inherits them during its own build without bind-mounting or duplicating
# them.
# patch.sh needs only python3, and common.sh needs only bash and date.
# Patch assets are build-time only.
# They are bind-mounted at /tmp/resources/patches and never copied into the image.
COPY --chmod=0755 resources/patch.sh /usr/local/libexec/workbuddy-build/patch.sh
COPY --chmod=0644 resources/common.sh /usr/local/libexec/workbuddy-build/common.sh
ENV WORKBUDDY_PATCH_SH=/usr/local/libexec/workbuddy-build/patch.sh
ENV WORKBUDDY_COMMON_SH=/usr/local/libexec/workbuddy-build/common.sh
# A build ARG never becomes part of the runtime image, but BuildKit exports it
# into the environment of every RUN step.
# start_session.sh therefore removes WORKBUDDY_PATCHES_DIR explicitly before
# launching the dbus session.
ARG WORKBUDDY_PATCHES_DIR=/tmp/resources/patches

# A single bind mount of resources/ replaces the individual file mounts.
# Compatibility symlinks preserve the /tmp/<name> paths used by the build
# scripts without changing their contents.
# Bash is required so the RUN step can source common.sh with strict mode.
SHELL ["/bin/bash", "-c"]
RUN --mount=type=bind,source=WorkBuddy.deb,target=/tmp/WorkBuddy.deb \
    --mount=type=bind,source=firefox.tar.xz,target=/tmp/firefox.tar.xz \
    --mount=type=bind,source=resources,target=/tmp/resources \
    --mount=type=bind,source=workbuddy_export.sh,target=/tmp/workbuddy_export.sh \
    --mount=type=bind,source=workbuddy_import.sh,target=/tmp/workbuddy_import.sh \
    for f in /tmp/resources/*; do ln -sfn "$f" "/tmp/$(basename "$f")"; done &&\
    . /usr/local/libexec/workbuddy-build/common.sh &&\
    assert_missing \
      /usr/local/bin/workbuddy-pdf \
      /usr/local/bin/workbuddy-format-extract &&\
    log "Welcome to building the plain WorkBuddy Image." &&\
    log "First we update the apt-cache." &&\
    apt-get -y update &&\
    log "Then we update the system to the latest package versions (1)." &&\
    apt-get -y --fix-missing --no-install-recommends install &&\
    log "Then we update the system to the latest package versions (2)." &&\
    apt-get -y --with-new-pkgs --no-install-recommends upgrade &&\
    log "Now installing all packages required for WorkBuddy." &&\
	apt-get install -y --fix-missing --no-install-recommends \
        7zip \
        acl \
        adwaita-icon-theme \
        adwaita-icon-theme-full \
        bubblewrap \
        ca-certificates \
        curl \
        dbus \
        dbus-x11 \
        desktop-file-utils \
        diffutils \
        dunst \
        libdbus-glib-1-2 \
        git \
        ghostscript \
        gsfonts \
        fonts-dejavu-core \
        fonts-dejavu-extra \
        fonts-liberation \
        fonts-liberation-sans-narrow \
        fonts-noto-cjk \
		fuse \
        hicolor-icon-theme \
        inotify-tools \
        jq \
		libasound2t64 \
        libatk1.0-0 \
        libatk-bridge2.0-0 \
        libcanberra-gtk3-module \
        libcairo2 \
        libcups2 \
		libgbm1 \
		libdrm2 \
		libfuse2 \
        libgdk-pixbuf-2.0-0 \
        libgdk-pixbuf2.0-bin \
        libglib2.0-0 \
		libgtk-3-0 \
        libreoffice-writer \
		libnotify4 \
		libnss3 \
        libpango-1.0-0 \
        librsvg2-2 \
        librsvg2-bin \
        librsvg2-common \
		libsecret-1-0 \
		libxcb-dri3-0 \
		libxcomposite1 \
		libxdamage1 \
        libxfixes3 \
        libxkbcommon0 \
		libxrandr2 \
		libxss1 \
        libxt6 \
        nodejs \
        npm \
        openssh-client \
        patch \
        poppler-utils \
        python-is-python3 \
        python3 \
        python3-pip \
        python3-venv \
        qpdf \
        ripgrep \
        shared-mime-info \
        tesseract-ocr \
        tesseract-ocr-chi-sim \
        tesseract-ocr-deu \
        tesseract-ocr-eng \
        unzip \
        wget \
        x11-xserver-utils \
        x11-utils \
        xauth \
        xdg-desktop-portal \
        xdg-desktop-portal-gtk \
		xdg-utils \
        xz-utils \
        zip &&\
    log "Installing workbuddy-pdf." &&\
    install -o root -g root -m 0755 /tmp/workbuddy-pdf \
      /usr/local/bin/workbuddy-pdf &&\
    log "Installing workbuddy-format-extract." &&\
    install -o root -g root -m 0755 /tmp/workbuddy-format-extract \
      /usr/local/bin/workbuddy-format-extract &&\
    log "Cleaning apt caches." &&\
    apt-get -y clean &&\
    rm -rf /var/lib/apt/lists/* &&\
    log "Deleting useless cached files." &&\
	rm -rf /var/cache/apt/archives/ &&\
    log "Now updating fonts cache, so that WorkBuddy finds the Chinese fonts." &&\
    fc-cache -fv &&\
    log "Invoking Firefox installer." &&\
    /bin/bash /tmp/install_firefox_root.sh &&\
    log "Invoking WorkBuddy installing." &&\
    /bin/bash /tmp/install_workbuddy.sh &&\
    log "Deduplicating workbuddy-sheetagent search results." &&\
    /bin/bash /tmp/fix_sheetagent_mcp.sh &&\
    log "Restoring the format-extract CLI." &&\
    format_skill_dir=/opt/WorkBuddy/resources/app.asar.unpacked/resources/plugins/workbuddy-builtin/builtin-plugins/workbuddy-docx/skills/format-extract &&\
    [ ! -L "$format_skill_dir/dist" ] || fail "format-extract dist directory is a symlink: $format_skill_dir/dist" &&\
    assert_missing "$format_skill_dir/dist/cli.cjs" &&\
    install -d -o root -g root -m 0755 "$format_skill_dir/dist" &&\
    install -o root -g root -m 0755 /tmp/format_extract_cli.cjs \
      "$format_skill_dir/dist/cli.cjs" &&\
    log "Creating the plain user." &&\
    useradd -m -s /bin/bash user &&\
    log "Installing the safe archive wrappers." &&\
    su user -c "HOME=/home/user VIRTUAL_ENV=$VIRTUAL_ENV /bin/bash /tmp/fix_sandbox_tools.sh" &&\
    log "Installing the WorkBuddy handoff tools." &&\
    install -o user -g user -m 0755 /tmp/workbuddy_export.sh /home/user/workbuddy_export.sh &&\
    install -o user -g user -m 0755 /tmp/workbuddy_import.sh /home/user/workbuddy_import.sh &&\
    log "Redirecting WorkBuddy's managed runtimes to the system versions." &&\
    /bin/bash /tmp/use_system_runtimes.sh &&\
    log "Exposing workbuddy-pdf to WorkBuddy." &&\
    assert_missing \
      /home/user/.workbuddy/external-packages/pdf-cli/workbuddy-pdf &&\
    ln -sfn /usr/local/bin/workbuddy-pdf \
      /home/user/.workbuddy/external-packages/pdf-cli/workbuddy-pdf &&\
    chown -h user:user \
      /home/user/.workbuddy/external-packages/pdf-cli/workbuddy-pdf &&\
    log "Creating the user-owned npm global environment." &&\
    install -d -o user -g user -m 0755 "${NPM_CONFIG_PREFIX}/bin" "${NPM_CONFIG_PREFIX}/lib/node_modules" &&\
    log "Installing optional Python packages into ${VIRTUAL_ENV}." &&\
    su user -c "${VIRTUAL_ENV}/bin/pip install numpy requests pdfplumber" &&\
    log "Invoking dbus installer." &&\
    /bin/bash /tmp/install_dbus.sh &&\
    log "Making start scripts executable." &&\
    chmod +x /usr/local/bin/filesystem_watchdog.sh &&\
    chmod +x /usr/local/bin/start_session.sh &&\
    chmod +x /usr/local/bin/start_workbuddy.sh &&\
    chmod 0755 /usr/local/libexec/wb-tests/sheetagent.sh &&\
    log "Setting up Firefox for user account." &&\
    su user -c "/bin/bash /tmp/install_firefox_user.sh" &&\
    log "Done with the software installation. Now creating workspace directory." &&\
    install -d -m 0777 /workspace &&\
    ln -sfnT /workspace /w &&\
    ln -sfnT /workspace /home/user/workbuddy-data &&\
    log "Done with the image setup, now recording versions and running tests." &&\
    su user -c "/bin/bash /tmp/record_versions.sh" &&\
    log "Now dumping all versions of all installed tools." &&\
    cat /home/user/workbuddy_plain_versions.md &&\
    log "Verifying the built plain image." &&\
    /bin/bash /tmp/verify_plain_build.sh &&\
    log "Now purging build-time resources and temp files." &&\
    (find /tmp -mindepth 1 -maxdepth 1 -exec rm -rf {} + || true) &&\
    (rm -rf /tmp/* || true) &&\
    log "All is done, we built the image workbuddy_plain."


CMD [ "/usr/local/bin/start_session.sh" ]

# Set the working directory to the shared workbuddy workspace.
WORKDIR /workspace
