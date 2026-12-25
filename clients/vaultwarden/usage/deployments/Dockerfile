# bw-env: prints a project's .env stored in Vaultwarden, then exits.
#
# Nothing is installed on the host: the Bitwarden CLI (a Node program) and the
# Node runtime it needs only exist inside this image. npm is only used in the
# build stage and is not part of the final image.
#
# Build (from this folder):   docker build -t bw-env .
# Update the CLI:             docker build --build-arg BW_VERSION=x.y.z -t bw-env .
ARG NODE_VERSION=22

FROM node:${NODE_VERSION}-alpine AS build
ARG BW_VERSION=2026.11.2
RUN npm install --global "@bitwarden/cli@${BW_VERSION}"

FROM alpine:3
RUN apk add --no-cache libstdc++ \
    && adduser -D -u 1000 bw
COPY --from=build /usr/local/bin/node /usr/local/bin/node
COPY --from=build /usr/local/lib/node_modules/@bitwarden/cli /opt/bw
RUN ln -s /opt/bw/build/bw.js /usr/local/bin/bw && bw --version
COPY --chmod=755 get-env.sh /usr/local/bin/get-env

# bw keeps its state (login, encrypted vault copy) here. Run the container with
# --tmpfs /tmp so it lives in memory and disappears with the container.
ENV BITWARDENCLI_APPDATA_DIR=/tmp/bw \
    BW_SERVER=https://vw.boniato.ln \
    NODE_EXTRA_CA_CERTS=/ca.crt

USER bw
ENTRYPOINT ["get-env"]
