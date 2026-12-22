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

RUN --mount=type=bind,source=WorkBuddy.deb,target=/tmp/WorkBuddy.deb \
    --mount=type=bind,source=firefox.tar.xz,target=/tmp/firefox.tar.xz \
    --mount=type=bind,source=resources/dedupe_hardlink.sh,target=/tmp/dedupe_hardlink.sh \
    --mount=type=bind,source=resources/install_dbus.sh,target=/tmp/install_dbus.sh \
    --mount=type=bind,source=resources/install_firefox_root.sh,target=/tmp/install_firefox_root.sh \
    --mount=type=bind,source=resources/install_firefox_user.sh,target=/tmp/install_firefox_user.sh \
    --mount=type=bind,source=resources/install_workbuddy.sh,target=/tmp/install_workbuddy.sh \
    --mount=type=bind,source=resources/fix_sheetagent_mcp.sh,target=/tmp/fix_sheetagent_mcp.sh \
    --mount=type=bind,source=resources/record_versions.sh,target=/tmp/record_versions.sh \
    --mount=type=bind,source=resources/fix_sandbox_tools.sh,target=/tmp/fix_sandbox_tools.sh \
    --mount=type=bind,source=resources/sandbox_tar_wrapper.py,target=/tmp/sandbox_tar_wrapper.py \
    --mount=type=bind,source=resources/sandbox_gzip_wrapper.py,target=/tmp/sandbox_gzip_wrapper.py \
    --mount=type=bind,source=resources/workbuddy-pdf,target=/tmp/workbuddy-pdf \
    --mount=type=bind,source=resources/workbuddy-format-extract,target=/tmp/workbuddy-format-extract \
    --mount=type=bind,source=resources/format_extract_cli.cjs,target=/tmp/format_extract_cli.cjs \
    --mount=type=bind,source=resources/use_system_runtimes.sh,target=/tmp/use_system_runtimes.sh \
    --mount=type=bind,source=workbuddy_export.sh,target=/tmp/workbuddy_export.sh \
    --mount=type=bind,source=workbuddy_import.sh,target=/tmp/workbuddy_import.sh \
    --mount=type=bind,source=resources/verify_plain_build.sh,target=/tmp/verify_plain_build.sh \
    --mount=type=bind,source=resources/verify_plain_inner.sh,target=/tmp/verify_plain_inner.sh \
    fail() { \
      echo "FAIL: $*" >&2; \
      exit 1; \
    } &&\
    assert_missing() { \
      for path in "$@"; do \
        [ ! -e "$path" ] && [ ! -L "$path" ] || \
          fail "replacement target already exists: $path"; \
      done; \
    } &&\
    assert_missing \
      /usr/local/bin/workbuddy-pdf \
      /usr/local/bin/workbuddy-format-extract &&\
    echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Welcome to building the plain WorkBuddy Image." &&\
    echo "$(date +'%0Y-%0m-%0d %0R:%0S'): First we update the apt-cache." &&\
    apt-get -y update &&\
    echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Then we update the system to the latest package versions (1)." &&\
    apt-get -y --fix-missing --no-install-recommends install &&\
    echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Then we update the system to the latest package versions (2)." &&\
    apt-get -y --with-new-pkgs --no-install-recommends upgrade &&\
    echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Now installing all packages required for WorkBuddy." &&\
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
    echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Installing workbuddy-pdf." &&\
    install -o root -g root -m 0755 /tmp/workbuddy-pdf \
      /usr/local/bin/workbuddy-pdf &&\
    echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Installing workbuddy-format-extract." &&\
    install -o root -g root -m 0755 /tmp/workbuddy-format-extract \
      /usr/local/bin/workbuddy-format-extract &&\
    echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Cleaning apt caches." &&\
    apt-get -y clean &&\
    rm -rf /var/lib/apt/lists/* &&\
    echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Deleting useless cached files." &&\
	rm -rf /var/cache/apt/archives/ &&\
    echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Now updating fonts cache, so that WorkBuddy finds the Chinese fonts." &&\
    fc-cache -fv &&\
    echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Invoking Firefox installer." &&\
    /bin/bash /tmp/install_firefox_root.sh &&\
    echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Invoking WorkBuddy installing." &&\
    /bin/bash /tmp/install_workbuddy.sh &&\
    echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Deduplicating workbuddy-sheetagent search results." &&\
    /bin/bash /tmp/fix_sheetagent_mcp.sh &&\
    echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Restoring the format-extract CLI." &&\
    format_skill_dir=/opt/WorkBuddy/resources/app.asar.unpacked/resources/plugins/workbuddy-builtin/builtin-plugins/workbuddy-docx/skills/format-extract &&\
    [ ! -L "$format_skill_dir/dist" ] || fail "format-extract dist directory is a symlink: $format_skill_dir/dist" &&\
    assert_missing "$format_skill_dir/dist/cli.cjs" &&\
    install -d -o root -g root -m 0755 "$format_skill_dir/dist" &&\
    install -o root -g root -m 0755 /tmp/format_extract_cli.cjs \
      "$format_skill_dir/dist/cli.cjs" &&\
    echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Creating the plain user." &&\
    useradd -m -s /bin/bash user &&\
    echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Installing the safe archive wrappers." &&\
    su user -c "HOME=/home/user VIRTUAL_ENV=$VIRTUAL_ENV /bin/bash /tmp/fix_sandbox_tools.sh" &&\
    echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Installing the WorkBuddy handoff tools." &&\
    install -o user -g user -m 0755 /tmp/workbuddy_export.sh /home/user/workbuddy_export.sh &&\
    install -o user -g user -m 0755 /tmp/workbuddy_import.sh /home/user/workbuddy_import.sh &&\
    echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Redirecting WorkBuddy's managed runtimes to the system versions." &&\
    /bin/bash /tmp/use_system_runtimes.sh &&\
    echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Exposing workbuddy-pdf to WorkBuddy." &&\
    assert_missing \
      /home/user/.workbuddy/external-packages/pdf-cli/workbuddy-pdf &&\
    ln -sfn /usr/local/bin/workbuddy-pdf \
      /home/user/.workbuddy/external-packages/pdf-cli/workbuddy-pdf &&\
    chown -h user:user \
      /home/user/.workbuddy/external-packages/pdf-cli/workbuddy-pdf &&\
    echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Creating the user-owned npm global environment." &&\
    install -d -o user -g user -m 0755 "${NPM_CONFIG_PREFIX}/bin" "${NPM_CONFIG_PREFIX}/lib/node_modules" &&\
    echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Installing optional Python packages into ${VIRTUAL_ENV}." &&\
    su user -c "${VIRTUAL_ENV}/bin/pip install numpy requests pdfplumber" &&\
    echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Invoking dbus installer." &&\
    /bin/bash /tmp/install_dbus.sh &&\
    echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Making start scripts executable." &&\
    chmod +x /usr/local/bin/filesystem_watchdog.sh &&\
    chmod +x /usr/local/bin/start_session.sh &&\
    chmod +x /usr/local/bin/start_workbuddy.sh &&\
    chmod 0755 /usr/local/libexec/wb-tests/sheetagent.sh &&\
    echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Setting up Firefox for user account." &&\
    su user -c "/bin/bash /tmp/install_firefox_user.sh" &&\
    echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Done with the software installation. Now creating workspace directory." &&\
    install -d -m 0777 /workspace &&\
    ln -sfnT /workspace /w &&\
    ln -sfnT /workspace /home/user/workbuddy-data &&\
    echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Done with the image setup, now recording versions and running tests." &&\
    su user -c "/bin/bash /tmp/record_versions.sh" &&\
    echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Now dumping all versions of all installed tools." &&\
    cat /home/user/workbuddy_plain_versions.md &&\
    echo "$(date +'%0Y-%0m-%0d %0R:%0S'): Verifying the built plain image." &&\
    /bin/bash /tmp/verify_plain_build.sh &&\
    echo "$(date +'%0Y-%0m-%0d %0R:%0S'): All is done, we built the image workbuddy_plain."


CMD [ "/usr/local/bin/start_session.sh" ]

# Set the working directory to the shared workbuddy workspace.
WORKDIR /workspace
