# The AWS deploy's one image (infra/aws/lambda.tf): the gateway and the provided data server in one
# container, run by AWS Lambda through the Lambda Web Adapter. Lambda runs one image per function
# and has no sidecars, so lambda/start.sh starts the data server, waits for its three ports, then
# runs the gateway. Cloud Run (infra/) runs the same two programs from api-gateway/Dockerfile and
# api-gateway/data-server.Dockerfile instead.
#
# Build from the repository root, for linux/amd64 (the data server's MongoDB has no Debian arm64
# build):
#   docker build --platform linux/amd64 -f api-gateway/lambda.Dockerfile -t api-lambda .
#
# Run it as Lambda would, with a read-only root and only /tmp writable:
#   docker run --rm -p 8080:8080 --read-only --tmpfs /tmp -e PUBLIC_BASE_URL=http://localhost:8080 api-lambda
#
# Everything runs on Debian bookworm: the mongod binary mongodb-memory-server picks at build time
# is the Debian 12 one, and the Python virtualenv must link against the same glibc.

ARG NODE_VERSION=26.13.1
ARG PYTHON_VERSION=3.14
ARG UV_VERSION=0.12.21
ARG LAMBDA_ADAPTER_VERSION=1.1.0

FROM ghcr.io/astral-sh/uv:${UV_VERSION} AS uv
FROM public.ecr.aws/awsguru/aws-lambda-adapter:${LAMBDA_ADAPTER_VERSION} AS lambda-adapter

# The data server, with its mongod binary downloaded now so a cold start never downloads it (as in
# api-gateway/data-server.Dockerfile).
FROM node:${NODE_VERSION}-bookworm-slim AS data-server
WORKDIR /repo
ENV MONGOMS_DOWNLOAD_DIR=/opt/mongodb-binaries
COPY package.json pnpm-lock.yaml pnpm-workspace.yaml ./
RUN npm install --global --no-fund --no-audit "$(node -p 'require("./package.json").packageManager')"
COPY api-gateway/package.json api-gateway/
COPY web/package.json web/
COPY e2e/package.json e2e/
RUN pnpm --filter api-gateway deploy --prod /app \
    && test -n "$(find /opt/mongodb-binaries -name 'mongod*' -type f)"

# The gateway's virtualenv (as in api-gateway/Dockerfile).
FROM python:${PYTHON_VERSION}-slim-bookworm AS gateway
COPY --from=uv /uv /usr/local/bin/uv
WORKDIR /repo
ENV UV_COMPILE_BYTECODE=1 \
    UV_LINK_MODE=copy \
    UV_PYTHON_DOWNLOADS=never \
    UV_PYTHON=/usr/local/bin/python3
COPY pyproject.toml uv.lock .python-version ./
COPY api-gateway/pyproject.toml api-gateway/README.md api-gateway/
RUN uv sync --frozen --no-dev --package api-gateway --no-install-workspace
COPY api-gateway/app api-gateway/app
RUN uv sync --frozen --no-dev --package api-gateway --no-editable

FROM python:${PYTHON_VERSION}-slim-bookworm
# mongod links against libcurl and OpenSSL 3; node against libatomic.
RUN apt-get update \
    && apt-get install -y --no-install-recommends libcurl4 libatomic1 ca-certificates \
    && rm -rf /var/lib/apt/lists/*
# Node is one binary (plus libatomic, above); the data server needs nothing else from its image.
COPY --from=data-server /usr/local/bin/node /usr/local/bin/node
COPY --from=data-server /opt/mongodb-binaries /opt/mongodb-binaries
COPY --from=data-server /app /app
COPY --from=gateway /repo/.venv /repo/.venv
# Lambda starts the adapter as an extension; it forwards each invocation to the gateway on $PORT.
COPY --from=lambda-adapter /lambda-adapter /opt/extensions/lambda-adapter
COPY --chmod=0755 api-gateway/lambda/start.sh /usr/local/bin/start
ENV PATH=/repo/.venv/bin:$PATH \
    PYTHONUNBUFFERED=1 \
    PYTHONDONTWRITEBYTECODE=1 \
    NODE_ENV=production \
    MONGOMS_DOWNLOAD_DIR=/opt/mongodb-binaries \
    MONGOMS_DISABLE_POSTINSTALL=1 \
    # Lambda's only writable path; mongod's data files and anything that wants a home go there.
    HOME=/tmp \
    TMPDIR=/tmp \
    PORT=8080 \
    AWS_LWA_PORT=8080 \
    AWS_LWA_READINESS_CHECK_PATH=/health \
    # A cold start (mongod boots and seeds) can pass Lambda's 10 s init limit; the adapter then
    # finishes it in the first invocation instead of Lambda restarting the init.
    AWS_LWA_ASYNC_INIT=true
# Lambda runs the image as its own non-root user; locally this matches that.
USER nobody
EXPOSE 8080
ENTRYPOINT ["/usr/local/bin/start"]
