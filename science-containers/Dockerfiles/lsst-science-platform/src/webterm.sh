#!/bin/bash
# startup.sh activates Conda and EUPS. A new home may have no LSST shell setup.
unset RUNNING_INSIDE_JUPYTERLAB
export SHELL=/bin/bash
if [[ -z ${SETUP_LSST_DISTRIB:-} ]]; then
    setup lsst_distrib || exit 1
fi
set -eu
session_name="${skaha_sessionname:-$(hostname)}"

# Only serve behind the CANFAR session proxy. Origin checking is not authentication.
exec ttyd --writable --check-origin --port 5000 -w "$HOME" \
    -t "titleFixed=$session_name - LSST WebTerm" \
    -- tmux -L lsst-webterm new-session -A -s lsst /bin/bash -i
