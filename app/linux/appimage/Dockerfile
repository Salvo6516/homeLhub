# Where the AppImage is built. An old Ubuntu: what is built here starts on every distribution from 2022 on.
FROM ubuntu:22.04
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      ca-certificates clang cmake curl git libfuse3-dev libgtk-3-dev libsecret-1-dev ninja-build patchelf pkg-config \
      python3 squashfs-tools unzip xz-utils && rm -rf /var/lib/apt/lists/*
ARG FLUTTER
# Writable by anyone: the build runs with the user of whoever launches it
RUN git config --system --add safe.directory '*' \
    && git clone -q --depth 1 -b "$FLUTTER" https://github.com/flutter/flutter.git /opt/flutter \
    && /opt/flutter/bin/flutter config --no-analytics >/dev/null \
    && /opt/flutter/bin/flutter precache --linux --no-android --no-ios --no-web --no-windows --no-macos --no-fuchsia \
    && chmod -R a+rwX /opt/flutter
ENV PATH=/opt/flutter/bin:$PATH HOME=/tmp/home
# What makes the file open by itself: https://github.com/AppImage/type2-runtime
RUN curl -fsSLo /opt/runtime https://github.com/AppImage/type2-runtime/releases/download/20251108/runtime-x86_64 \
    && echo "2fca8b443c92510f1483a883f60061ad09b46b978b2631c807cd873a47ec260d  /opt/runtime" | sha256sum -c \
    && chmod a+r /opt/runtime
