#!/usr/bin/env bash
# Instala e executa o turbo-mint:
#   wget -qO- https://raw.githubusercontent.com/gabriel-pelinsari/turbo-mint/main/install.sh | bash
set -euo pipefail

REPO="${TURBO_REPO:-gabriel-pelinsari/turbo-mint}"
BASE="${TURBO_BASE:-https://raw.githubusercontent.com/$REPO/main}"

main() {
  if [ "$(id -u)" -eq 0 ]; then
    echo "Rode sem sudo. A senha é pedida quando precisar."; exit 1
  fi
  local tmp
  tmp="$(mktemp)"
  echo "Baixando o turbo-mint..."
  wget -qO "$tmp" "$BASE/turbo.sh" || { echo "Não consegui baixar. Confira a internet e o repositório."; exit 1; }
  bash -n "$tmp"
  sudo install -m 755 "$tmp" /usr/local/bin/turbo
  echo "BASE=$BASE" | sudo tee /etc/turbo-mint.conf >/dev/null
  /usr/local/bin/turbo tudo
}

main "$@"; exit
