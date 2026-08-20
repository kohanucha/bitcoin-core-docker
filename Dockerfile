# This Dockerfile builds Bitcoin Core and packages it into a minimal `final` image

# VERSION of Bitcoin Core to be build
#   NOTE: Unlike our other images this one is NOT prefixed with `v`,
#           as many things (like download URLs) use this form instead.
ARG VERSION=31.1

# Define default versions so that they don't have to be repeated throughout the file
ARG VER_ALPINE=3.24

# Content-addressed base image pin. All digests below resolve on `alpine:3.24`:
# the multi-arch index digest is the default and lets BuildKit pick the
# per-platform variant for each build target (multi-platform buildx builds);
# native per-arch CI builds instead override ALPINE_DIGEST with the matching
# platform-manifest digest. There is no per-arch repo prefix needed.
#   alpine:3.24 (multi-arch index):        sha256:28bd5fe8b56d1bd048e5babf5b10710ebe0bae67db86916198a6eec434943f8b
#   linux/amd64 (index manifest):          sha256:79ff19e9084a00eece421b2523fb93e22d730e2c0e525905de047e848e56d95f
#   linux/arm64 (index manifest):          sha256:e7a1a92a5bfeee40966aea60f0796b0e7917cc35591542701834f03a68fa3d18
#   linux/arm/v7 (index manifest):         sha256:48bf253520b161ff0f7bd9c6b2aded4126fa8ee2bc29386580b2a8a0322a1742
ARG ALPINE_DIGEST=sha256:28bd5fe8b56d1bd048e5babf5b10710ebe0bae67db86916198a6eec434943f8b

# $USER name, and data $DIR to be used in the `final` image
ARG USER=bitcoind
ARG DIR=/data


#
# preparation stage - retrieve source code
#
FROM alpine:${VER_ALPINE}@sha256:28bd5fe8b56d1bd048e5babf5b10710ebe0bae67db86916198a6eec434943f8b AS preparer

ARG VERSION

RUN apk add --no-cache gnupg=2.4.9-r1

# Guix Builder Keys (vendored from https://github.com/bitcoin-core/guix.sigs/tree/main/builder-keys)
#   Regenerate with: ./update-builder-keys.sh
COPY builder-keys.gpg /tmp/builder-keys.gpg

# Import in batch mode, then stop the keyboxd/gpg-agent daemons so they
# clean up pubring.db.lock. Otherwise the lock file is left behind with a
# dead PID, and the next gpg run hangs waiting for it.
RUN gpg --batch --import /tmp/builder-keys.gpg && \
    rm -f /tmp/builder-keys.gpg && \
    gpgconf --kill keyboxd gpg-agent

# Download sigs
ADD https://bitcoincore.org/bin/bitcoin-core-$VERSION/SHA256SUMS.asc ./
# Download checksums
ADD https://bitcoincore.org/bin/bitcoin-core-$VERSION/SHA256SUMS ./

# Download source code
ADD https://bitcoincore.org/bin/bitcoin-core-$VERSION/bitcoin-$VERSION.tar.gz ./bitcoin-$VERSION.tar.gz

# Verify that hashes are signed with the previously imported key.
# We want at least 3 good signatures, and no bad ones.
RUN gpg --batch --verify SHA256SUMS.asc SHA256SUMS 2>&1 | tee /tmp/verify.txt || true && \
    GOOD_SIGS=$(grep -c "Good signature" /tmp/verify.txt || true) && \
    BAD_SIGS=$(grep -c "BAD signature" /tmp/verify.txt || true) && \
    echo "Found $GOOD_SIGS good signatures, $BAD_SIGS bad signatures" && \
    test "$GOOD_SIGS" -ge 3 && \
    test "$BAD_SIGS" -eq 0

# Verify that downloaded source-code archive matches exactly the hash that's provided
RUN grep "bitcoin-$VERSION.tar.gz" SHA256SUMS | sha256sum -c

# Extract
RUN tar -xzf "bitcoin-$VERSION.tar.gz" && \
    rm -f "bitcoin-$VERSION.tar.gz"


#
# build stage
#
FROM alpine:${VER_ALPINE}@${ALPINE_DIGEST} AS builder

ARG VERSION

RUN apk add --no-cache \
    cmake=4.2.3-r0 \
    boost-dev=1.84.0-r6 \
    sqlite-dev=3.53.2-r0 \
    build-base=0.5-r4 \
    file=5.47-r2 \
    libevent-dev=2.1.13-r0 \
    libressl=4.3.1-r0 \
    libtool=2.6.0-r1 \
    linux-headers=7.0.0-r1 \
    zeromq-dev=4.3.5-r2 \
    capnproto-dev=1.4.0-r0

# Change to the extracted directory
WORKDIR /bitcoin-$VERSION/

# Copy bitcoin source (downloaded & verified in previous stages)
COPY  --from=preparer /bitcoin-$VERSION/  ./

ENV BITCOIN_PREFIX="/opt/bitcoin-$VERSION"

# Unit tests are disabled to cut build time; bitcoin-wallet needs no test
# framework. BUILD_WALLET_TOOL defaults to ${BUILD_TESTS}, so it must be
# enabled explicitly to keep shipping the bitcoin-wallet tool.
RUN cmake -S . -B build \
    -DCMAKE_INSTALL_PREFIX="$BITCOIN_PREFIX" \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_EXE_LINKER_FLAGS="-L/opt/db4/lib/" \
    -DCMAKE_CXX_FLAGS="-I/opt/db4/include/" \
    -DBUILD_CLI=ON \
    -DBUILD_UTIL=ON \
    -DBUILD_TX=ON \
    -DBUILD_SHARED_LIBS=OFF \
    -DENABLE_WALLET=ON \
    -DREDUCE_EXPORTS=ON \
    -DBUILD_TESTS=OFF \
    -DBUILD_WALLET_TOOL=ON \
    -DBUILD_BENCH=OFF \
    -DBUILD_GUI=OFF \
    -DBUILD_GUI_TESTS=OFF \
    -DWITH_SQLITE=ON \
    -DWITH_ZMQ=ON

RUN cmake --build build -- -j$(( $(nproc) + 1 ))
RUN cmake --install build

# List installed binaries pre-strip & strip them
RUN ls -lh "$BITCOIN_PREFIX/bin/"
RUN strip -v "$BITCOIN_PREFIX/bin/bitcoin"*

# List installed binaries post-strip & print their checksums
RUN ls -lh "$BITCOIN_PREFIX/bin/"
RUN sha256sum "$BITCOIN_PREFIX/bin/bitcoin"*


#
# package final release image
#
FROM alpine:${VER_ALPINE}@${ALPINE_DIGEST} AS final

ARG VERSION
ARG USER
ARG DIR

LABEL maintainer="kohanucha"

RUN apk add --no-cache \
    libevent=2.1.13-r0 \
    libsodium=1.0.22-r0 \
    libstdc++=15.2.0-r5 \
    libzmq=4.3.5-r2 \
    sqlite-libs=3.53.2-r0

COPY  --from=builder /opt/bitcoin-$VERSION/bin/bitcoind      /usr/local/bin/
COPY  --from=builder /opt/bitcoin-$VERSION/bin/bitcoin-cli    /usr/local/bin/
COPY  --from=builder /opt/bitcoin-$VERSION/bin/bitcoin-tx     /usr/local/bin/
COPY  --from=builder /opt/bitcoin-$VERSION/bin/bitcoin-util   /usr/local/bin/
COPY  --from=builder /opt/bitcoin-$VERSION/bin/bitcoin-wallet /usr/local/bin/

# NOTE: Default GID == UID == 1000
RUN adduser --disabled-password \
    --home "$DIR/" \
    --gecos "" \
    "$USER"

USER $USER

# Prevents `VOLUME $DIR/.bitcoind/` being created as owned by `root`
RUN mkdir -p "$DIR/.bitcoin/"

# Expose volume containing all `bitcoind` data
VOLUME $DIR/.bitcoin/

# REST interface
EXPOSE 8080

# P2P network (mainnet, testnet & regnet, signet respectively)
EXPOSE 8333 18333 18444 38333

# RPC interface (mainnet, testnet & regnet, signet respectively)
EXPOSE 8332 18332 18443 38332

# ZMQ ports (for transactions & blocks respectively)
EXPOSE 28332 28333

ENTRYPOINT ["bitcoind"]

CMD ["-zmqpubrawblock=tcp://0.0.0.0:28332", "-zmqpubrawtx=tcp://0.0.0.0:28333"]

HEALTHCHECK --interval=30s --timeout=5s --start-period=120s --retries=3 \
    CMD bitcoin-cli getblockchaininfo >/dev/null 2>&1 || exit 1
