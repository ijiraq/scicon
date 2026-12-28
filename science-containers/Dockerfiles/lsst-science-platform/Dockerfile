# This Dockerfile is used to build the LSST Science Platform container
# This is currently an ALMA LINUX distro
# BASE_IMAGE should be a digest-pinned ref (lsstsqre/sciplat-lab@sha256:...) so
# the EUPS pins probed by Make match the image Buildx actually builds FROM.
ARG BASE_IMAGE=lsstsqre/sciplat-lab:latest_daily
FROM ${BASE_IMAGE} AS deploy

# The RSP removes the passwd and group files 
# but that makes adding software fail. Add back
# a default set of system users so we can augment the container
USER 0:0
# BuildKit does not always set HOME for RUN; EUPS/loadLSST need a writable HOME.
ENV HOME=/root \
    SHELL=/bin/bash
COPY src/passwd /etc/passwd
COPY src/group /etc/group
RUN cat /var/lib/dpkg/statoverride
RUN rm /var/lib/dpkg/statoverride
RUN rm /var/lib/dpkg/lock
RUN dpkg --configure -a
RUN apt-get update
RUN apt-get -f install
RUN sed -i -e 's/http:\/\//https:\/\//g' /etc/apt/sources.list.d/debian.sources
# Add xterm so this can be run on Desktop App 
RUN apt-get install -y libx11-dev
RUN apt-get install -y xterm
RUN apt-get install -y git-lfs
RUN apt install -y graphviz
RUN apt-get clean

# install ds9, no packages and not on lsst platform by default
# RUN curl https://ds9.si.edu/download/centos7/ds9.centos7.8.5.tar.gz | tar -zx -f - -C /usr/bin/
# RUN curl https://ds9.si.edu/download/centos9x86/ds9.centos9x86.8.7b1.tar.gz | tar -zx -f - -C /usr/bin/
RUN curl https://ds9.si.edu/download/centos-stream-9_x86_64/ds9.centos-stream-9_x86_64.8.8.tar.gz | tar -zx -f - -C /usr/bin
RUN curl https://ds9.si.edu/download/centos-stream-9_x86_64/xpa.centos-stream-9_x86_64.2.2.1.tar.gz | tar -zx -f - -C /usr/bin


# Add our own MOTD and the JupyterLab welcome page under /rubin (symlink to
# /arc/projects/LSST) so LabApp.default_url=/lab/tree/rubin/Welcome.md works
# when the notebook root is /. Production ARC mounts may overlay /arc; keep a
# baked fallback and sync the same file via Argo (arc-projects-LSST/Welcome.md).
COPY src/rsp_notice /usr/local/share/jupyterlab/etc/rsp_notice
COPY src/Welcome.md /usr/local/share/jupyterlab/etc/Welcome.md
RUN mkdir -p /arc/projects/LSST \
 && ln -sfn /arc/projects/LSST /rubin \
 && cp /usr/local/share/jupyterlab/etc/Welcome.md /rubin/Welcome.md

# The skaha platform expects to find 'jupyter' in the path
# but we need to activate the correct conda first.
# add a startup script that initializes the environment correctly
RUN mkdir /skaha
COPY src/startup.sh /skaha/startup.sh
RUN chmod +x /skaha/startup.sh
COPY src/launch_firefly_on_canfar.py /skaha/launch_firefly_on_canfar.py
COPY src/populate_discovery.py /skaha/populate_discovery.py
RUN chmod +x /skaha/populate_discovery.py
COPY src/jupyter /usr/bin/jupyter
# cadc_dataset_map.yaml / cadc_repositories.yaml are NOT the only ARC files;
# Welcome.md is baked above as a bootstrap copy. Dataset map + Butler index
# remain Argo-deployed (see arc-projects-LSST/README.md).

# Writable Nublado discovery/token paths used by lsst.rsp.RSPDiscovery.
# Skaha sessions run as arbitrary UIDs, so these dirs must be world-writable
# and must not contain root-owned files left from the image build (sticky 1777
# prevents other UIDs from deleting/overwriting root's files).
RUN mkdir -p /etc/nublado/discovery /etc/nublado/secrets \
 && chmod 1777 /etc/nublado /etc/nublado/discovery /etc/nublado/secrets

# CANFAR Lab UI defaults (override at deploy without rebuilding the extension).
# Tutorials are cloned on first menu use; Firefly is started from the launcher.
# Tutorials list: Rubin's repo at the top of the menu, plus the sciplat-lab/
# folder of the CANFAR tutorials repo as a "CANFAR" submenu.
ENV CANFAR_TUTORIALS_REPO="https://github.com/lsst/tutorial-notebooks@main CANFAR=https://github.com/ijiraq/canfar-tutorials@main#sciplat-lab" \
    CANFAR_TUTORIALS_DEST=notebooks/tutorials \
    CANFAR_FIREFLY_IMAGE=images.canfar.net/skaha/firefly:2025.2 \
    CANFAR_FIREFLY_NAME=firefly

# Some items to make this a better experience on CANFAR. Everything Jupyter
# runs from the lsst-scipipe conda env (startup.sh resolves that `jupyter`),
# so all Lab/server extensions must be installed there, not in the
# /usr/local/share/jupyterlab/venv the upstream RSP uses.
#
# canfar_lab_extensions (Firefly launcher + Tutorials menu) is a prebuilt
# labextension wheel published by https://github.com/ijiraq/canfar_lab_extensions;
# no node/jlpm runs here.
ARG CANFAR_LAB_EXT_VERSION=0.1.4
# canfar comes from PyPI as a dependency of canfar_lab_extensions (Firefly /
# Skaha client). Discovery no longer needs canfar.storage; the dataset map is
# fetched over HTTPS.
RUN /skaha/startup.sh pip install --no-cache-dir cadctap cadcdata vos \
    safir lsdb \
    "https://github.com/ijiraq/canfar_lab_extensions/releases/download/v${CANFAR_LAB_EXT_VERSION}/canfar_lab_extensions-${CANFAR_LAB_EXT_VERSION}-py3-none-any.whl"

# Limit the Terminado 0.18.1 disconnect workaround to terminal stdout.
RUN /skaha/startup.sh python - <<'PY'
from importlib.metadata import version
from pathlib import Path
from terminado import websocket

path = Path(websocket.__file__)
source = path.read_text()
old = '        self.send_json_message(["stdout", text])'
new = '''        try:
            self.send_json_message(["stdout", text])
        except tornado.websocket.WebSocketClosedError:
            # A terminal can produce output between WebSocket close and on_close.
            # Leave client removal to on_close and continue serving other clients.
            return'''
if version("terminado") == "0.18.1" and source.count(old) == 1:
    updated = source.replace(old, new)
    compile(updated, str(path), "exec")
    path.write_text(updated)
else:
    print("WARNING: Review terminal close handling for this Terminado build. No patch applied.")
PY

# Verify the extension is visible to the jupyter that startup.sh will exec.
RUN /skaha/startup.sh jupyter server extension list 2>&1 | grep -q "canfar_lab_extensions.*enabled" \
 && /skaha/startup.sh jupyter labextension list 2>&1 | grep -q "canfar_lab_extensions.*enabled.*OK"

# Firefly's URL only exists after the Lab launcher starts it, so kernels
# (including restarted ones) cannot get it from their launch environment.
# Load the kernel-side sync so lsst.display.firefly sees FIREFLY_URL.
RUN /skaha/startup.sh bash -lc '\
  D=$(python -c "import sys; print(sys.prefix)")/etc/ipython \
  && mkdir -p "$D" \
  && printf "%s\n" "c.InteractiveShellApp.extensions.append(\"canfar_lab_extensions.kernel\")" >> "$D/ipython_kernel_config.py" \
  && python -c "import canfar_lab_extensions.kernel"'

# Brand LabApp.app_name (not a CLI trait in JL 4.x). A .pth auto-imports the
# module into the lsst-scipipe env so the browser title becomes
# "Rubin Science Notebook" without --LabApp.app_name=... (which TraitErrors).
COPY src/canfar_jupyterlab_branding.py /tmp/canfar_jupyterlab_branding.py
RUN /skaha/startup.sh bash -lc '\
  SP=$(python -c "import sysconfig; print(sysconfig.get_paths()[\"purelib\"])") \
  && cp /tmp/canfar_jupyterlab_branding.py "$SP/canfar_jupyterlab_branding.py" \
  && printf "%s\n" "import canfar_jupyterlab_branding" > "$SP/canfar_jupyterlab_branding.pth" \
  && python -c "import jupyterlab.labapp as m; assert m.LabApp.app_name == \"Rubin Science Notebook\", m.LabApp.app_name" \
  && rm -f /tmp/canfar_jupyterlab_branding.py'

# Rubin token helper: login_rubin() / rubin_token() in notebooks, rubin-login
# in terminals. Same lsst-scipipe site-packages as the branding module.
COPY src/canfar_tokens.py /tmp/canfar_tokens.py
COPY src/rubin-login /usr/local/bin/rubin-login
RUN chmod 755 /usr/local/bin/rubin-login \
 && /skaha/startup.sh bash -lc '\
  SP=$(python -c "import sysconfig; print(sysconfig.get_paths()[\"purelib\"])") \
  && cp /tmp/canfar_tokens.py "$SP/canfar_tokens.py" \
  && python -c "from canfar_tokens import login_rubin, rubin_token" \
  && rm -f /tmp/canfar_tokens.py'

# Drop any discovery/token files that earlier `/skaha/startup.sh …` steps may
# have written as root (before session-only gating). Session UIDs need empty,
# sticky-writable dirs so they can create v1.json / token themselves.
RUN rm -f /etc/nublado/discovery/* /etc/nublado/secrets/* \
 && chmod 1777 /etc/nublado /etc/nublado/discovery /etc/nublado/secrets
WORKDIR /tmp
COPY src/install_cadc_lsst_package.sh /tmp/install_cadc_lsst_package.sh
RUN chmod +x /tmp/install_cadc_lsst_package.sh

# CADC-patched LSST packages from ijiraq forks (default ijiraq/lsst_<package>).
# Each package: feature branch rebased onto that package's EUPS pin from
# lsst_distrib.table (or the setup version for packages under lsst_obs).
# *_VER build-args are cache keys only (from Make probe); the install script
# always reads the pin from this image.
# Install in dependency order (resources before daf_butler).
ARG FEATURE_BRANCH=cadc_datastore

ARG RESOURCES_VER
RUN echo "resources cache key=${RESOURCES_VER}" && \
    FEATURE_BRANCH="$FEATURE_BRANCH" \
    /tmp/install_cadc_lsst_package.sh resources Required

ARG DAF_BUTLER_VER
RUN echo "daf_butler cache key=${DAF_BUTLER_VER}" && \
    FEATURE_BRANCH="$FEATURE_BRANCH" \
    /tmp/install_cadc_lsst_package.sh daf_butler Optional

# New Horizons EB-GRI filter support: ijiraq/obs_subaru@tickets/eb-gri-nh
# declared current so setup lsst_distrib picks it up without setup -r.
ARG OBS_SUBARU_VER
ARG OBS_SUBARU_BRANCH=tickets/eb-gri-nh
RUN echo "obs_subaru cache key=${OBS_SUBARU_VER}" && \
    FEATURE_BRANCH="$OBS_SUBARU_BRANCH" \
    FORK_REPO=obs_subaru \
    /tmp/install_cadc_lsst_package.sh obs_subaru Required

# The same image serves notebooks, headless commands and contributed sessions.
# The Makefile targets linux/amd64. Verify the same ttyd release used by WebTerm.
RUN apt-get update \
 && apt-get install -y --no-install-recommends tmux \
 && rm -rf /var/lib/apt/lists/* \
 && curl -fsSL --retry 3 https://github.com/tsl0922/ttyd/releases/download/1.7.7/ttyd.x86_64 -o /usr/local/bin/ttyd \
 && echo "8a217c968aba172e0dbf3f34447218dc015bc4d5e59bf51db2f2cd12b7be4f55  /usr/local/bin/ttyd" | sha256sum -c - \
 && chmod 755 /usr/local/bin/ttyd \
 && ttyd --version && tmux -V
COPY --chmod=755 src/webterm.sh /skaha/webterm.sh

RUN bash -n /skaha/webterm.sh && bash -n /skaha/startup.sh && test -x /usr/bin/jupyter
# Exercise a headless command from outside the contributed working directory.
RUN cd /tmp && /skaha/startup.sh bash -c 'setup lsst_distrib && command -v pipetask && python -c "import lsst.daf.butler"'
# Skaha overrides the entrypoint for notebooks and explicit headless commands.
# Contributed sessions use both defaults. The headless template sets cwd to HOME.
WORKDIR /
EXPOSE 5000
ENTRYPOINT ["/skaha/startup.sh"]
CMD ["/skaha/webterm.sh"]

FROM deploy AS t3code
RUN apt-get update \
 && apt-get install -y --no-install-recommends nginx nodejs util-linux \
 && rm -rf /var/lib/apt/lists/*
# Match ijiraq/t3code's self-contained runtime, available to arbitrary UIDs.
RUN mkdir -p /opt/t3 \
 && curl -fsSL --retry 3 https://github.com/pingdotgg/t3code/releases/download/v0.1.18/t3-0.1.18-linux-x64.tar.gz -o /tmp/t3.tar.gz \
 && echo "f0e117ca1fd9319a6161db432f99db7f51ef26d59e1efdb5dd3001eab97f75b2  /tmp/t3.tar.gz" | sha256sum -c - \
 && tar -xzf /tmp/t3.tar.gz -C /opt/t3 --strip-components=1 \
 && rm /tmp/t3.tar.gz \
 && chmod -R a+rX /opt/t3 \
 && printf '#!/bin/sh\nexec /opt/t3/t3 "$@"\n' > /usr/local/bin/t3 \
 && chmod 755 /usr/local/bin/t3 \
 && /usr/local/bin/t3 --version && node --version && /usr/sbin/nginx -v
COPY --chmod=755 src/serve-t3.sh /skaha/serve-t3.sh
RUN bash -n /skaha/serve-t3.sh
CMD ["/skaha/serve-t3.sh"]

FROM deploy AS dev
RUN echo "Adding a user to run local developement"
RUN mkdir -p /arc/home
RUN groupadd -g 1001 testuser
RUN useradd -u 1001 -g 1001 -s /bin/bash -d /arc/home/testuser -m testuser
WORKDIR /arc/home/testuser
USER testuser
CMD ["/bin/bash"]
# Add test stuff here if needed.
