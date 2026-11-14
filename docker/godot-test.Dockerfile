# Headless Godot 3.x image for running the GUT suite in Docker.
# Use release tags from https://github.com/godotengine/godot/releases
#
# Build with a release tag:
#   docker build --build-arg GODOT_VERSION=3.6.3 -t godotap-test:3.6.3 docker
#
# Use hooks/test-godot-versions.ps1 to build and run every supported version.

FROM ubuntu:24.04

ARG GODOT_VERSION=3.6.3
ARG GUT_VERSION=7.4.3

ENV DEBIAN_FRONTEND=noninteractive

# Ensure image has curl & unzip
RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates curl unzip \
 && rm -rf /var/lib/apt/lists/*

# Install GUT.
# GUT is gitignored in the project, so the image ships a pinned copy.
# Keep this layer before the engine so it is shared by every version image.
RUN mkdir -p /tmp/gut \
 && curl -fsSL "https://github.com/bitwes/Gut/archive/refs/tags/v${GUT_VERSION}.tar.gz" \
    | tar -xz -C /tmp/gut \
 && mkdir -p /opt/gut/addons \
 && cp -r "/tmp/gut/Gut-${GUT_VERSION}/addons/gut" /opt/gut/addons/gut \
 && rm -rf /tmp/gut

# Install Godot Engine.
RUN curl -fsSL -o /tmp/godot.zip \
      "https://github.com/godotengine/godot/releases/download/${GODOT_VERSION}-stable/Godot_v${GODOT_VERSION}-stable_linux_headless.64.zip" \
 && unzip -q /tmp/godot.zip -d /usr/local/bin \
 && mv "/usr/local/bin/Godot_v${GODOT_VERSION}-stable_linux_headless.64" /usr/local/bin/godot \
 && chmod +x /usr/local/bin/godot \
 && rm /tmp/godot.zip

# Add entrypoint
COPY godot-test-entrypoint.sh /usr/local/bin/godot-test-entrypoint.sh
RUN chmod +x /usr/local/bin/godot-test-entrypoint.sh

WORKDIR /project
ENTRYPOINT ["/usr/local/bin/godot-test-entrypoint.sh"]
