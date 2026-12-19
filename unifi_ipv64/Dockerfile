ARG BUILD_FROM=ghcr.io/home-assistant/base:3.24-2026.11.0
# hadolint ignore=DL3006
FROM ${BUILD_FROM}

# Install the runtime dependencies of the app
# hadolint ignore=DL3018
RUN apk add --no-cache \
    curl \
    jq

# Copy the root filesystem
COPY rootfs /

# Make sure all scripts are executable, no matter how the build context was
# transferred
RUN chmod a+x \
    /usr/bin/unifi-ipv64.sh \
    /etc/s6-overlay/s6-rc.d/unifi-ipv64/run \
    /etc/s6-overlay/s6-rc.d/unifi-ipv64/finish

# Build arguments
ARG BUILD_ARCH
ARG BUILD_VERSION

# Labels
LABEL \
    io.hass.name="UniFI-IPv64" \
    io.hass.description="Synchronizes the public IPv4 and IPv6 address of a UniFi router with ipv64.net" \
    io.hass.arch="${BUILD_ARCH}" \
    io.hass.type="app" \
    io.hass.version="${BUILD_VERSION}" \
    org.opencontainers.image.title="UniFI-IPv64" \
    org.opencontainers.image.description="Synchronizes the public IPv4 and IPv6 address of a UniFi router with ipv64.net" \
    org.opencontainers.image.source="https://github.com/rweisse/unifi-ipv64" \
    org.opencontainers.image.documentation="https://github.com/rweisse/unifi-ipv64/blob/main/unifi_ipv64/DOCS.md" \
    org.opencontainers.image.version="${BUILD_VERSION}"
