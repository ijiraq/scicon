# LSST Science Platform on CANFAR

## Choose a session

In CANFAR, select **Contributed**, choose WebTerm or T3 Code, and leave the command
and arguments empty. Both services listen on port 5000. No environment
variable is needed to select the service.

| Session kind | Image under `images.canfar.net/lsst` | What starts |
| --- | --- | --- |
| Contributed | `webterm:latest_daily` | WebTerm with ttyd and tmux |
| Contributed | `t3code:latest_daily` | T3 Code behind nginx |
| Notebook | `notebook:latest_daily` | Skaha starts JupyterLab through the image's Jupyter wrapper |
| Headless | `notebook:latest_daily` | Your explicit command, such as `bash` for the CANFAR pool |

For headless jobs, Skaha replaces the entrypoint with your command. For an
initialized LSST environment, use `/skaha/startup.sh` as the command and
pass the following three arguments, keeping the last one together.

```text
bash
-c
setup lsst_distrib && python -c "import lsst.daf.butler" && command -v pipetask
```

Skaha's headless template starts in the user's home. Its contributed
template keeps the image working directory, `/`. Before loading the system
profile, startup rejects either service as root or outside `/` so an empty
headless job cannot start a server. Recheck this distinction if Skaha changes
either [launch template](https://github.com/opencadc/science-platform/tree/dae2117df4ea5f9410b991aa53e6483a0899ff83/helm/skaha-config).

## Build and release

Run `make build` here to load both amd64 images into Docker. Use
`VERSION=latest_release` for the release stack. The T3 Code target extends
the WebTerm image and replaces its default command.

WebTerm and Notebook share one build and digest. Separate repositories let
Harbor assign different session labels to each copy. For BPS and other
headless jobs use `images.canfar.net/lsst/notebook:latest_daily`.

The [GitHub workflow](../../../.github/workflows/lsst-sciplat-deploy.yml)
runs `make deploy` on pushes to main. Each repository gets the floating
`latest_daily` tag or, for a release build, `latest_release`. We omit dated
aliases because the [Skaha image cache](https://github.com/opencadc/science-platform/blob/dae2117df4ea5f9410b991aa53e6483a0899ff83/helm/image-cache/cache-images.sh#L44)
selects the first tag per artifact. Existing `lsst/sciplat-lab` tags are
no longer updated.

The workflow attests and signs each repository by digest, then uses the
publisher robot to apply and verify global [session labels](https://www.opencadc.org/canfar/edge/platform/containers/registry/).
If verification fails, check the workflow summary and apply missing labels
in Harbor. WebTerm and T3 Code each need `contributed`. Notebook needs
`notebook` and `headless`.

Before enabling contributed access, verify that the deployment restricts
the HTTP and WebSocket routes to the session owner. WebTerm is a writable
shell. The ttyd origin check alone does not authenticate users.

## Connect T3 Code

Choose the `lsst/t3code` repository. The launcher loads
the same stack as the notebook, runs `setup lsst_distrib` if needed, and
checks Python can import Butler and find `pipetask`. It adds `$HOME/.local/bin`
to PATH for a user-installed Codex CLI. Keep Codex and its credentials in
your persistent home. The notebook-specific discovery and token setup still
runs only for Jupyter.

The default `T3CODE_HOME` is `~/.t3`. This reuses the standalone T3 Connect
host identity, sessions and database. Stop the standalone server first.
Only the new LSST launcher takes the advisory lock. Never run two servers
against the same home. Existing `~/.t3-lsst` data stays separate.

Use the T3 app or app.t3.codes through T3 Connect. For direct access, open
the contributed session URL and pair the browser. The private pairing
link in `$T3CODE_HOME/t3-pair-url.txt` expires after 24 hours.

CANFAR strips the public `/session/contrib/<id>/` prefix before forwarding
requests to nginx on port 5000. nginx accepts both these session-relative
paths and direct requests with the prefix. It proxies HTTP and WebSocket
traffic to T3 on loopback port 3773 and includes the public prefix in
asset links and the pairing URL. Override the prefix with `SKAHA_SESSION_URL_PATH` and the public
origin with `CANFAR_WORKLOAD_URL` (default `https://workloads.canfar.net`).

The proxy scopes the T3 cookie to this session and rewrites browser routes,
API requests, WebSockets, pairing redirects and terminal assets. It sends
`Cache-Control: no-store` for HTML, JavaScript and CSS so a reload picks up
proxy edits. Other resources keep their upstream cache policy. When upgrading
T3, check the version-specific JavaScript matches in `src/serve-t3.sh`.
Test manual pairing, a page reload, a chat turn and opening a terminal.

Codex stores conversation history in `~/.codex/sessions` by default. Keep
that directory on persistent ARC storage. A symlink to session-local scratch
can prevent Codex from resuming previous threads.

### Test nginx changes from another session

Use your shared ARC home. Replace SESSION_ID with the contributed session ID.
The launcher writes a fresh server-level snippet on startup. Keep private
copies of changes you want to reuse and update any embedded session paths.

```bash
cd ~/.t3/nginx-dev/SESSION_ID
cp proxy.conf original.conf
# Edit proxy.conf, then request a reload.
touch reload
sleep 6
cat status
```

The watcher checks every five seconds. It tests a local snapshot with
`nginx -t` before asking nginx to reload. A failed test keeps the previous
configuration. Verify successful reloads with a browser request. To revert,
copy original.conf over proxy.conf and touch reload again. Only use trusted
configuration. The nginx process runs as your account.

## Smoke tests

Run as a non-root user, binding only to loopback. Use a temporary home
so the test does not touch your existing T3 database.

```bash
image=images.canfar.net/lsst/t3code:latest_daily
test_home=$(mktemp -d)
docker run --rm --user "$(id -u):$(id -g)" -e HOME=/tmp/home -e USER="$(id -un)" \
  -v "$test_home:/tmp/home" -e skaha_sessionid=test \
  -e CANFAR_WORKLOAD_URL=http://127.0.0.1:5000 \
  -p 127.0.0.1:5000:5000 "$image"
```

From another terminal, test the paths CANFAR sends and the direct URL.
The page should reference the public session path, and both environment
requests should return JSON.

```bash
base=http://127.0.0.1:5000
curl -fsS "$base/" | grep -F 'src="/session/contrib/test/assets/'
curl -fsS "$base/.well-known/t3/environment"
curl -fsS "$base/session/contrib/test/.well-known/t3/environment"
```

Check that `.t3/t3-pair-url.txt` in the temporary home has mode 600.
Stop the container before testing WebTerm with
`image=images.canfar.net/lsst/webterm:latest_daily`. A run with `-w /tmp` and no command
should exit with the headless diagnostic. An explicit command such as
`docker run --rm "$image" python --version` should run normally.

On CANFAR, pair the laptop, then run these commands through the agent to
check the environment inherited by its shell.

```bash
python -c 'import sys, lsst.daf.butler; print(sys.executable)'
command -v pipetask butler codex
echo "$SETUP_LSST_DISTRIB"
```

Also verify notebook discovery, a headless command, and a WebTerm reconnect.
