#!/usr/bin/env bash
# Builds ./.venv from the hashed lock, and ./collections (KAT-648 T-007). Run once
# per checkout, then use ./.venv/bin/ansible-playbook. Only a person runs these
# playbooks; no pipeline installs Ansible (KAT-648 §8 Q10).
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
python="${PYTHON:-python3.12}"
# LOCK=requirements-lint.lock adds ansible-lint, at the same Ansible (CI's lint job).
lock="${LOCK:-requirements.lock}"
case "$lock" in
  requirements.lock|requirements-lint.lock) ;;
  *) echo "LOCK must be requirements.lock or requirements-lint.lock" >&2; exit 2 ;;
esac

"$python" -m venv "$here/.venv"
"$here/.venv/bin/python" -m pip install --quiet --require-hashes --no-deps -r "$here/$lock"

# From GitHub, at the commit that requirements.yml names. Ansible Galaxy isn't asked.
"$here/.venv/bin/ansible-galaxy" collection install --no-deps --force \
  -r "$here/requirements.yml" -p "$here/collections" > /dev/null

echo "Ready: $here/.venv/bin/ansible-playbook"
