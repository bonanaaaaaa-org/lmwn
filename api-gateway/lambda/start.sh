#!/usr/bin/env bash
# The AWS Lambda image's entrypoint (api-gateway/lambda.Dockerfile): the provided data server and
# the gateway in one container, since a Lambda function runs one image.
#
# 1. Starts the data server in the background. It boots its in-memory MongoDB (data files under
#    /tmp, the only writable path on Lambda), seeds it, then listens on :8888, :9999 and :7777.
# 2. Waits until all three ports accept connections, as Cloud Run's sidecar startup probe does.
# 3. Runs the gateway on $PORT in the foreground. The Lambda Web Adapter extension forwards each
#    invocation to it once GET /health answers (AWS_LWA_READINESS_CHECK_PATH).
#
# If the data server exits, this script exits too, so Lambda replaces the execution environment
# instead of serving 502s from a gateway with no upstream.
set -euo pipefail

node /app/node_modules/lmwn-assignment-2025-server/main.js &
data_server=$!

port_open() {
  python3 -c 'import socket, sys; socket.create_connection(("127.0.0.1", int(sys.argv[1])), 0.5).close()' "$1" 2>/dev/null
}

# Up to 60 s: well past a cold seed (a few seconds), short of a stuck one hanging forever.
for _ in $(seq 1 300); do
  if ! kill -0 "$data_server" 2>/dev/null; then
    echo "start: the data server exited before it listened" >&2
    exit 1
  fi
  if port_open 8888 && port_open 9999 && port_open 7777; then
    break
  fi
  sleep 0.2
done
if ! { port_open 8888 && port_open 9999 && port_open 7777; }; then
  echo "start: the data server is not listening on :8888, :9999 and :7777 after 60 s" >&2
  exit 1
fi

uvicorn app.main:app --host 0.0.0.0 --port "${PORT:-8080}" --no-server-header &
gateway=$!

# Whichever exits first ends the container.
status=0
wait -n "$data_server" "$gateway" || status=$?
kill "$data_server" "$gateway" 2>/dev/null || true
exit "$status"
