# LSST Science Platform on CANFAR

One production target, `deploy`, builds `images.canfar.net/lsst/sciplat-lab`.
Use the same digest for all three session kinds.

| Session | What starts |
| --- | --- |
| Notebook | Skaha starts JupyterLab. The image's `/usr/bin/jupyter` wrapper invokes `/skaha/startup.sh jupyter …` for stack setup and discovery. |
| Headless | An explicit command replaces the entrypoint. The CANFAR pool uses `bash`. To request image initialization explicitly, supply `/skaha/startup.sh` as the command with the program and arguments. |
| Contributed | Skaha uses the image defaults. `/skaha/startup.sh /skaha/webterm.sh` starts ttyd on port 5000 and attaches Bash to tmux. |

Skaha's headless template starts in the user's home. Its contributed
template keeps the image working directory, `/`. The startup script checks
this before loading the system profile to reject an empty headless launch.
WebTerm also refuses root. Recheck this distinction if Skaha changes either
[launch template](https://github.com/opencadc/science-platform/tree/dae2117df4ea5f9410b991aa53e6483a0899ff83/helm/skaha-config).

## Build and release

Run `make build` here to load the amd64 image into Docker. The default is
`latest_daily`. Use `VERSION=latest_release` for the release stack.
The [GitHub workflow](../../../.github/workflows/lsst-sciplat-deploy.yml)
runs `make deploy` on pushes to main, publishing dated and floating tags
for the same image. Check the new artifact in Harbor and apply all three
[session labels](https://www.opencadc.org/canfar/edge/platform/containers/registry/)
(`notebook`, `headless`, `contributed`). The workflow does not set them.

Before enabling contributed access, verify that the deployment restricts
the HTTP and WebSocket routes to the session owner. WebTerm is a writable
shell. The ttyd origin check alone does not authenticate users.

## Smoke tests

For a local test use a non-root account and bind only to loopback.

```bash
image=images.canfar.net/lsst/sciplat-lab:latest_daily
docker run --rm --user "$(id -u):$(id -g)" -e HOME=/tmp -e USER="$(id -un)" \
  -p 127.0.0.1:5000:5000 "$image"
```

Open http://127.0.0.1:5000 and run `echo $$` and
`python -c 'import lsst.daf.butler'`. Reopen the tab and compare the PID.
Then stop the test container. A run with `-w /tmp` and no command should
exit with the headless diagnostic. An explicit command such as
`docker run --rm "$image" python --version` should run normally.

On CANFAR, check notebook discovery and terminal startup, run a headless
command, and reconnect to WebTerm through the contributed session URL.

## Development in WebTerm

Start the contributed session without a command override. Ctrl-b c creates
a tmux window and Ctrl-b n switches windows. Tabs reattach to the same
`lsst` session on the `lsst-webterm` socket. Closing a browser tab preserves
the shell until the container stops. Session expiry ends its processes.

Keep T3 Code and Codex in the persistent user environment. In the project
directory check `t3 --version` and `codex --version`. To start the T3 server
in a separate tmux window without opening an in-container browser, run

```bash
t3 --no-browser --host 127.0.0.1 --port 3773
```

Port 5000 serves WebTerm. The contributed URL does not forward the T3 port.
Use a separately authorized [T3 client connection](https://github.com/pingdotgg/t3code/blob/main/docs/user/README.md)
for browser access. The image starts no T3 service and contains no personal
agent credentials.
