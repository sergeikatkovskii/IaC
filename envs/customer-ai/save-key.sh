#!/usr/bin/env bash
# tcm KAT-667 T-005: takes the stand-in's key out of Azure into a file of yours, for the
# live check's --real-key-file. It prints only where the key went and its last four
# characters, never the key. Type its path to run it, after `terraform apply`:
#
#   envs/customer-ai/save-key.sh                 # to ~/.config/katachi-kat667/azure-ai.key
#   envs/customer-ai/save-key.sh <another file>
#
# Delete the file after the live check, and destroy the stand-in (README.md).
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
dest="${1:-$HOME/.config/katachi-kat667/azure-ai.key}"

umask 077
mkdir -p "$(dirname "$dest")"

subscription="$(terraform -chdir="$here" output -raw subscription_name)"
group="$(terraform -chdir="$here" output -raw resource_group_name)"
account="$(terraform -chdir="$here" output -raw account_name)"

partial="$dest.partial"
trap 'rm -f "$partial"' EXIT

# The subscription and the group are named, so az's own defaults never choose them.
az cognitiveservices account keys list \
  --subscription "$subscription" \
  --resource-group "$group" \
  --name "$account" \
  --query key1 \
  --output tsv >"$partial"

if [ ! -s "$partial" ]; then
  echo "Azure gave no key for $account. Nothing was saved." >&2
  exit 1
fi

mv "$partial" "$dest"
chmod 600 "$dest"
last4="$(tr -d '\n' <"$dest" | tail -c 4)"
echo "Saved the key of $account to $dest (ends ...$last4). Delete it after the live check."
