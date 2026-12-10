# syntax=docker/dockerfile:1
FROM fedora:44
LABEL org.opencontainers.image.source="https://github.com/paolo-santucci/shard" \
      org.opencontainers.image.description="Shard Fedora Linux development environment"

# Match the Fedora CI toolchain and include the existing media spike tools.
RUN dnf -y install \
      git gh git-filter-repo vim-enhanced openssh-clients ca-certificates curl unzip zip tar xz gzip which file \
      gcc gcc-c++ clang cmake ninja-build make pkgconf-pkg-config libstdc++-devel \
      gtk3-devel glib2-devel libsecret-devel gnome-keyring dbus-daemon dbus-tools \
      sqlite sqlite-devel libcurl-devel openssl openssl-devel jsoncpp-devel \
      mesa-libGLU mesa-libEGL mesa-libGL mesa-dri-drivers mesa-libGL-devel mesa-libEGL-devel libglvnd-devel \
      egl-utils glx-utils xorg-x11-server-Xvfb xorg-x11-xauth \
      dejavu-sans-fonts fontconfig xdg-utils jq ripgrep python3 python3-pip ShellCheck \
      webkit2gtk4.1-devel mpv mpv-libs mpv-devel \
      gstreamer1 gstreamer1-plugins-base gstreamer1-plugins-good \
      gstreamer1-plugins-bad-free gstreamer1-plugin-libav gstreamer1-plugins-good-gtk \
      java-25-openjdk-devel shadow-utils procps-ng sudo \
    && dnf clean all \
    && rm -rf /var/cache/dnf /var/cache/libdnf5 \
    && useradd --uid 1000 --create-home --shell /bin/bash developer \
    && install -d -o developer -g developer /workspaces /home/developer/.local/share/shard-dev/android-sdk

ENV HOME=/home/developer \
    FLUTTER_ROOT=/home/developer/flutter \
    PUB_CACHE=/home/developer/.pub-cache \
    FLUTTER_SUPPRESS_ANALYTICS=true \
    JAVA_HOME=/usr/lib/jvm/java-25-openjdk \
    ANDROID_HOME=/home/developer/.local/share/shard-dev/android-sdk
ENV PATH="${FLUTTER_ROOT}/bin:${ANDROID_HOME}/cmdline-tools/latest/bin:${ANDROID_HOME}/platform-tools:${JAVA_HOME}/bin:${PATH}"

COPY .flutter-version /tmp/shard-flutter-version
USER developer
RUN git clone --depth 1 --branch "$(cat /tmp/shard-flutter-version)" https://github.com/flutter/flutter.git "$FLUTTER_ROOT" \
    && test "$(git -C "$FLUTTER_ROOT" rev-parse HEAD)" = f6ff1529fd6d8af5f706051d9251ac9231c83407 \
    && flutter config --no-analytics --enable-linux-desktop \
    && dart --disable-analytics \
    && flutter precache --linux \
    && flutter --version

# Warm Pub from manifests only. Do not retain repository source, credentials,
# generated project files or a checkout in the image.
RUN --mount=type=bind,source=.,target=/tmp/shard-manifests,ro \
    set -eu; \
    scratch=$(mktemp -d); \
    cd /tmp/shard-manifests; \
    test ! -e apps/reader/lib && test ! -e .git; \
    cp --parents pubspec.* apps/reader/pubspec.yaml packages/*/pubspec.yaml "$scratch/"; \
    cd "$scratch/apps/reader"; \
    flutter pub get; \
    cd "$HOME"; \
    rm -rf "$scratch"

WORKDIR /workspaces
CMD ["bash"]
