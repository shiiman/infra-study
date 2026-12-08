#!/usr/bin/env bash
set -euo pipefail

version=1.17.1
expected_sha256=1eaecd79a92a0114d70017b5d5e274c12e5b4561d971ff0b5e24073cddd287dc
install_dir="$HOME/bin"
destination="$install_dir/terraform"

if [[ "$(uname -s)" != Linux || "$(uname -m)" != x86_64 ]]; then
  printf '%s\n' 'この手順は Cloud Shell（Linux x86_64）で実行してください。' >&2
  exit 1
fi

matches_checksum() {
  printf '%s  %s\n' "$expected_sha256" "$1" | sha256sum --check --status
}

if [[ -x "$destination" ]] && matches_checksum "$destination"; then
  printf 'Terraform %s は照合済みです（%s）。\n' "$version" "$destination"
  exit 0
fi

mkdir -p "$install_dir"
staging_dir=$(mktemp -d "$install_dir/.terraform-setup.XXXXXX")
trap 'rm -rf -- "$staging_dir"' EXIT

release_url="https://releases.hashicorp.com/terraform/$version/terraform_${version}_linux_amd64.zip"
curl --fail --silent --show-error --location --proto '=https' --proto-redir '=https' \
  --connect-timeout 15 --retry 2 --output "$staging_dir/terraform.zip" "$release_url"
unzip -p "$staging_dir/terraform.zip" terraform > "$staging_dir/terraform"

if ! matches_checksum "$staging_dir/terraform"; then
  printf '%s\n' 'Terraform の SHA-256 が講師環境の値と一致しません。講師に連絡してください。' >&2
  exit 1
fi

chmod 0755 "$staging_dir/terraform"
mv -T -- "$staging_dir/terraform" "$destination"
printf 'Terraform %s を照合し、%s にインストールしました。\n' "$version" "$destination"
