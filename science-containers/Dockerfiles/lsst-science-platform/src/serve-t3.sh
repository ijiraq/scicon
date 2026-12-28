#!/bin/bash
# Called by startup.sh after loading the Rubin stack.
unset RUNNING_INSIDE_JUPYTERLAB
export SHELL=/bin/bash
if [[ -z ${SETUP_LSST_DISTRIB:-} ]]; then
    setup lsst_distrib || exit 1
fi
set -euo pipefail
cd "$HOME"
export PATH="$PATH:$HOME/.local/bin"
python -c 'import sys, lsst.daf.butler; print("LSST Python", sys.executable)'
command -v pipetask >/dev/null
command -v codex >/dev/null || echo "Warning: Codex is missing from PATH" >&2

# Keep the standalone T3 server's database and pairing URL separate.
export T3CODE_HOME="${T3CODE_HOME:-$HOME/.t3-lsst}"
mkdir -p -m 700 "$T3CODE_HOME"
prefix=${SKAHA_SESSION_URL_PATH:-}
if [[ -z $prefix && -n ${skaha_sessionid:-} ]]; then
    prefix="/session/contrib/$skaha_sessionid"
fi
prefix=${prefix%/}
[[ $prefix =~ ^(/[a-zA-Z0-9_-]+)*$ ]] || { echo "Invalid session path" >&2; exit 1; }

run=$(mktemp -d /tmp/t3-nginx.XXXXXXXX)
t3=/usr/local/bin/t3
"$t3" serve --host 127.0.0.1 --port 3773 --no-browser >"$run/server.log" 2>&1 &
server=$!
cleanup() {
    kill "$server" ${proxy:-} 2>/dev/null || true
    wait || true
    rm -rf "$run"
}
trap cleanup EXIT
trap 'exit 143' TERM INT

ready() {
    curl -q -fsS --max-time 2 http://127.0.0.1:3773/.well-known/t3/environment >/dev/null 2>&1
}
for ((i=0; i<120; i++)); do
    kill -0 "$server" 2>/dev/null || break
    ready && break
    sleep 0.5
done
if ! kill -0 "$server" 2>/dev/null || ! ready; then
    echo "T3 failed to start" >&2
    exit 1
fi

# Adapted from ijiraq/t3code startup.sh. CANFAR sends paths relative
# to the session root. Also accept direct requests with the public prefix.
strip_prefix=
if [[ -n $prefix ]]; then
    strip_prefix="rewrite ^$prefix/(.*)$ /\$1 break;"
fi
cat >"$run/nginx.conf" <<EOF
worker_processes 1;
pid $run/nginx.pid;
error_log stderr warn;
events { worker_connections 1024; }
http {
    access_log off;
    client_body_temp_path $run/client_body;
    proxy_temp_path $run/proxy;
    fastcgi_temp_path $run/fastcgi;
    uwsgi_temp_path $run/uwsgi;
    scgi_temp_path $run/scgi;
    map \$http_upgrade \$connection_upgrade {
        default upgrade;
        '' close;
    }
    server {
        listen 5000;
        location / {
            $strip_prefix
            proxy_pass http://127.0.0.1:3773;
            proxy_http_version 1.1;
            proxy_set_header Host \$host;
            proxy_set_header X-Forwarded-Proto https;
            proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
            proxy_set_header Upgrade \$http_upgrade;
            proxy_set_header Connection \$connection_upgrade;
            proxy_read_timeout 3600s;
            proxy_set_header Accept-Encoding "";
            sub_filter_types application/javascript text/javascript text/css;
            sub_filter_once off;
            # T3 0.1.18 builds preload URLs from a slash and a relative asset name.
            # Recheck this minified helper when updating the pinned release.
            sub_filter 'm=function(e){return\`/\`+e}' 'm=function(e){return\`${prefix}/\`+e}';
            sub_filter 'href="/' 'href="${prefix}/';
            sub_filter 'src="/' 'src="${prefix}/';
            sub_filter '"/assets/' '"${prefix}/assets/';
        }
    }
}
EOF
/usr/sbin/nginx -p "$run/" -c "$run/nginx.conf" -g 'daemon off;' &
proxy=$!

# Never log the pairing secret or reuse a file with permissive permissions.
token=$("$t3" pair --ttl 24h --label "CANFAR ${skaha_sessionid:-session}" | sed -n 's/^Token: //p')
[[ -n $token ]] || { echo "T3 returned no pairing token" >&2; exit 1; }
origin=${CANFAR_WORKLOAD_URL:-https://workloads.canfar.net}
pair=$(mktemp "$T3CODE_HOME/.pair.XXXXXXXX")
printf '%s%s/#token=%s\n' "${origin%/}" "$prefix" "$token" >"$pair"
mv -f "$pair" "$T3CODE_HOME/t3-pair-url.txt"
echo "T3 pairing URL saved in $T3CODE_HOME/t3-pair-url.txt"
wait -n "$server" "$proxy"
