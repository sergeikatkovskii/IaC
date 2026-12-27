#!/bin/bash
# GitHub's runner, which takes a release's part in the cluster, and the programs a release needs
# (tcm KAT-688 FR13, FR14). set-up.sh runs this once the updates have fetched the package lists.
# A second run leaves the runner as it finds it: signed up, and perhaps of a later version.
set -euo pipefail

folder=${1:-/opt/releases}
cache=${2:-/var/cache/way-in}
there=${3:-/opt/way-in/runner-is-there}

# The newest that was two weeks old on 2026-12-26. From then on it brings itself up to date:
# GitHub turns away one that is a month behind.
version=2.339.0
case $(dpkg --print-architecture) in
  amd64) kind=x64 sum=f0838d46be1acab720e7d01fdb60ff7b3b5b6c763c3de9d045aadfcbbb4a1599 ;;
  # Not Azure's machine, but a practice run on a Mac (scripts/practice_machine.py).
  arm64) kind=arm64 sum=e129f0ffb318df105d5bfe077981e1e064fda500be5e9f115574f490d0e21429 ;;
esac
file=$cache/actions-runner-linux-$kind-$version.tar.gz

is_right() { echo "$sum  $file" | sha256sum --check --status; }

export DEBIAN_FRONTEND=noninteractive
export GNUTLS_SYSTEM_PRIORITY_FILE=/opt/way-in/gnutls.conf
apt-get -qq -o DPkg::Lock::Timeout=600 -o Acquire::Retries=3 install --no-install-recommends azure-cli git unzip libicu74

id releases > /dev/null 2>&1 ||
  useradd --system --user-group --no-create-home --home-dir /run/way-in-runner --shell /usr/sbin/nologin releases

# Its user may write here, so that it can bring itself up to date, and may neither change nor
# remove what is root's: .env, which says that may-run.sh is asked about each job, and .path.
install -d -m 1770 -o root -g releases "$folder"

if [ ! -e "$there" ]; then
  mkdir -p "$cache"
  if ! { [ -e "$file" ] && is_right; }; then
    curl --proto =https --tlsv1.3 -fsSL --retry 3 -o "$file" "https://github.com/actions/runner/releases/download/v$version/${file##*/}"
  fi
  if ! is_right; then
    echo "What came as GitHub's runner $version isn't the one this setup names: its SHA-256 is another. Nothing of it was unpacked." >&2
    exit 1
  fi
  # The archive's first entry is the folder itself, which stays as it was made above.
  runuser -u releases -- tar -xzf "$file" --no-overwrite-dir -C "$folder"
  touch "$there"
fi

systemctl enable way-in-runner.service
