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

# Reuse the standalone host identity and T3 Connect enrollment.
export T3CODE_HOME="${T3CODE_HOME:-$HOME/.t3}"
mkdir -p -m 700 "$T3CODE_HOME"
# Only launchers that take this lock coordinate with each other.
exec 9>"$T3CODE_HOME/lsst-server.lock"
flock -n 9 || { echo "Cannot lock T3 home. Check for another LSST server." >&2; exit 1; }
prefix=${SKAHA_SESSION_URL_PATH:-}
if [[ -z $prefix && -n ${skaha_sessionid:-} ]]; then
    prefix="/session/contrib/$skaha_sessionid"
fi
prefix=${prefix%/}
[[ $prefix =~ ^(/[a-zA-Z0-9_-]+)*$ ]] || { echo "Invalid session path" >&2; exit 1; }

run=$(mktemp -d /tmp/t3-nginx.XXXXXXXX)
t3=/usr/local/bin/t3
"$t3" serve --host 127.0.0.1 --port 3773 --no-browser 9>&- >"$run/server.log" 2>&1 &
server=$!
cleanup() {
    kill ${watcher:-} "$server" ${proxy:-} 2>/dev/null || true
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
# The shared copy is inert until an explicit reload. Never source it as shell.
dev="$T3CODE_HOME/nginx-dev/${prefix##*/}"
if [[ -z $prefix ]]; then dev="$T3CODE_HOME/nginx-dev/local"; fi
mkdir -p -m 700 "$T3CODE_HOME/nginx-dev" "$dev"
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
    # Rewritten responses can change on reload without a new asset hash.
    map \$upstream_http_content_type \$t3_cache_control {
        ~*^(text/(html|css|javascript)|application/javascript) no-store;
        default \$upstream_http_cache_control;
    }
    server {
        listen 5000;
        include $run/proxy.conf;
    }
}
EOF
cat >"$run/proxy.conf" <<EOF
        location / {
            $strip_prefix
            proxy_pass http://127.0.0.1:3773;
            proxy_http_version 1.1;
            proxy_set_header Host \$http_host;
            proxy_set_header X-Forwarded-Proto https;
            proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
            proxy_set_header Upgrade \$http_upgrade;
            proxy_set_header Connection \$connection_upgrade;
            proxy_read_timeout 3600s;
            proxy_set_header Accept-Encoding "";
            proxy_hide_header Cache-Control;
            add_header Cache-Control \$t3_cache_control always;
EOF
if [[ -n $prefix ]]; then
    # T3 0.1.18 emits root-relative URLs in the bundled client. Recheck
    # these matches on upgrades, especially the minified identifiers.
    cat >>"$run/proxy.conf" <<EOF
            sub_filter_types application/javascript text/javascript text/css;
            sub_filter_once off;
            proxy_cookie_path / ${prefix}/;
            # Keep same-origin signed image URLs under the session path.
            sub_filter 'function hL(e,t){try{return new URL(t,e).toString()}catch{return null}}' 'function hL(e,t){try{let u=new URL(t,e);if(u.origin===location.origin&&u.pathname.startsWith("/api/assets/"))u.pathname="${prefix}"+u.pathname;return u.toString()}catch{return null}}';
            sub_filter "\`/assets/" "\`${prefix}/assets/";
            sub_filter "n.history.replace(\`/\`),n.history.flush(),window.location.reload()" "n.history.replace(\`${prefix}/\`),n.history.flush(),window.location.reload()";
            sub_filter "hi(\`/api/observability/" "hi(\`${prefix}/api/observability/";
            sub_filter 'tA=e=>{let t=new URL(e);return t.pathname=\`/\`' 'tA=e=>{let t=new URL(e);return t.pathname=t.origin===location.origin?\`${prefix}/\`:\`/\`';
            sub_filter '&&(t.pathname=\`/ws\`)' '&&(t.pathname=t.host===location.host?\`${prefix}/ws\`:\`/ws\`)';
            sub_filter 'routeTree:vSe,history:' 'routeTree:vSe,basepath:"${prefix}",history:';
            sub_filter 'url(/assets/' 'url(${prefix}/assets/';
            sub_filter 'm=function(e){return\`/\`+e}' 'm=function(e){return\`${prefix}/\`+e}';
            sub_filter 'href="/' 'href="${prefix}/';
            sub_filter 'src="/' 'src="${prefix}/';
            sub_filter '"/assets/' '"${prefix}/assets/';
EOF
fi
cat >>"$run/proxy.conf" <<EOF
        }
EOF
install -m 600 "$run/proxy.conf" "$dev/proxy.conf"
rm -f "$dev/reload"
echo "Ready. Edit proxy.conf and touch reload." >"$dev/status"
nginx=(/usr/sbin/nginx -p "$run/" -c "$run/nginx.conf")
watch_proxy() {
    while sleep 5; do
        [[ -f $dev/reload ]] || continue
        rm "$dev/reload" || continue
        # Snapshot the candidate locally so edits during validation cannot race HUP.
        if ! cp "$dev/proxy.conf" "$run/candidate"; then
            echo "Cannot read proxy.conf" >"$dev/status"
            continue
        fi
        cp "$run/proxy.conf" "$run/previous"
        mv "$run/candidate" "$run/proxy.conf"
        if "${nginx[@]}" -t >"$run/check" 2>&1; then
            kill -HUP "$proxy"
            date -u "+%FT%TZ validated and requested reload" >"$dev/status"
        else
            mv "$run/previous" "$run/proxy.conf"
            cp "$run/check" "$dev/status"
        fi
    done
}
"${nginx[@]}" -g 'daemon off;' 9>&- &
proxy=$!
watch_proxy 9>&- &
watcher=$!
echo "nginx development files in $dev"

# Never log the pairing secret or reuse a file with permissive permissions.
token=$("$t3" pair --ttl 24h --label "CANFAR ${skaha_sessionid:-session}" | sed -n 's/^Token: //p')
[[ -n $token ]] || { echo "T3 returned no pairing token" >&2; exit 1; }
origin=${CANFAR_WORKLOAD_URL:-https://workloads.canfar.net}
pair=$(mktemp "$T3CODE_HOME/.pair.XXXXXXXX")
printf '%s%s/#token=%s\n' "${origin%/}" "$prefix" "$token" >"$pair"
mv -f "$pair" "$T3CODE_HOME/t3-pair-url.txt"
echo "T3 pairing URL saved in $T3CODE_HOME/t3-pair-url.txt"
wait -n "$server" "$proxy"
