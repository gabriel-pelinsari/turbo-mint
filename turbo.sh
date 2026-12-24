#!/usr/bin/env bash
# turbo-mint: ajustes para Linux Mint em notebook antigo (i3, 4 GB, HD mecânico).
set -euo pipefail

ESTADO=/var/lib/turbo-mint
USUARIO_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/turbo-mint"
AUTOSTART_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/autostart"
LOG="$USUARIO_DIR/turbo.log"

ZSWAP_CFG=/etc/tmpfiles.d/turbo-zswap.conf
SYSCTL_CFG=/etc/sysctl.d/99-turbo.conf
UDEV_CFG=/etc/udev/rules.d/60-turbo-hd.rules
MOD_CFG=/etc/modules-load.d/turbo-bfq.conf
POLITICA=/etc/firefox/policies/policies.json
SWAP=/swapfile-turbo

AUTOSTART_DESLIGAR="mintwelcome.desktop mintreport.desktop warpinator-autostart.desktop sticky.desktop"
AJUSTES_CINNAMON="org.cinnamon:desktop-effects
org.cinnamon:desktop-effects-on-dialogs
org.cinnamon:desktop-effects-on-menus
org.cinnamon:startup-animation
org.cinnamon.desktop.interface:enable-animations"

diz()  { printf '\n==> %s\n' "$*"; }
erro() { printf '\nERRO: %s\n' "$*" >&2; exit 1; }

# Pergunta no terminal mesmo com "wget | bash". Sem terminal, usa o padrão.
pergunta() { # texto, padrão (s/n)
  local r=""
  if { : </dev/tty; } 2>/dev/null; then
    printf '%s ' "$1" >/dev/tty
    read -r r </dev/tty || true
  fi
  case "${r:-$2}" in [sSyY]*) return 0 ;; *) return 1 ;; esac
}

apt_get() {
  sudo env DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=900 \
    -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold "$@" </dev/null
}

checar() {
  [ "$(id -u)" -ne 0 ] || erro "Rode sem sudo."
  grep -qx 'ID=linuxmint' /etc/os-release || erro "Este script é só para Linux Mint."
}

checar_tomada_e_espaco() {
  local ac livre
  for ac in /sys/class/power_supply/*/online; do
    [ -e "$ac" ] || continue
    if [ "$(cat "$(dirname "$ac")/type")" = Mains ] && [ "$(cat "$ac")" = 0 ]; then
      erro "Ligue o notebook na tomada e rode de novo."
    fi
  done
  livre="$(df --output=avail -BG / | tail -1 | tr -dc 0-9)"
  [ "$livre" -ge 20 ] || erro "Só há ${livre} GB livres. Libere pelo menos 20 GB."
}

# Mantém a senha válida e impede a suspensão enquanto o script roda.
manter_acordado() {
  sudo -v
  local pai=$$
  ( while kill -0 "$pai" 2>/dev/null; do sudo -n -v 2>/dev/null || true; sleep 50; done ) >/dev/null 2>&1 &
  sudo systemd-inhibit --what=sleep:idle:handle-lid-switch --why="turbo-mint" \
    tail --pid="$pai" -f /dev/null >/dev/null 2>&1 &
}

ponto_de_restauracao() {
  [ ! -e "$ESTADO/snapshot-ok" ] || return 0
  diz "Criando ponto de restauração (é a parte mais demorada no HD)"
  # sem configuração prévia, o Timeshift pode não escolher o disco sozinho
  local opcoes=()
  if ! sudo grep -qsE '"backup_device_uuid" *: *"[^"]+"' /etc/timeshift/timeshift.json \
     && [ "$(findmnt -no FSTYPE /)" != btrfs ]; then
    opcoes=(--rsync --snapshot-device "$(findmnt -no SOURCE /)")
  fi
  if sudo timeshift --create --comments "antes do turbo-mint" --scripted "${opcoes[@]}" </dev/null; then
    sudo touch "$ESTADO/snapshot-ok"
  elif ! pergunta "O Timeshift falhou. Seguir sem ponto de restauração? [s/N]" n; then
    erro "Parei antes de mudar qualquer coisa. Abra o Timeshift, configure e rode: turbo tudo"
  fi
}

sistema() {
  diz "Atualizando o sistema"
  apt_get update
  apt_get upgrade -y --with-new-pkgs
}

pacotes() {
  diz "Instalando aceleração de vídeo e preload"
  apt_get install -y i965-va-driver vainfo preload
}

swap_se_faltar() {
  # o zswap só funciona se existir uma área de swap
  [ -z "$(swapon --show --noheadings)" ] || return 0
  if [ "$(findmnt -no FSTYPE /)" != ext4 ]; then
    echo "Aviso: não há swap, então o zswap não terá efeito."; return 0
  fi
  diz "Criando swap de 4 GB"
  sudo fallocate -l 4G "$SWAP"
  sudo chmod 600 "$SWAP"
  sudo mkswap "$SWAP" >/dev/null
  sudo swapon "$SWAP"
  grep -q "^$SWAP " /etc/fstab || echo "$SWAP none swap sw 0 0" | sudo tee -a /etc/fstab >/dev/null
}

memoria() {
  swap_se_faltar
  diz "Memória: zswap"
  # ajustado a cada boot pelo systemd, sem tocar no GRUB nem no initramfs
  sudo tee "$ZSWAP_CFG" >/dev/null <<'CFG'
w /sys/module/zswap/parameters/compressor - - - - lz4
w /sys/module/zswap/parameters/max_pool_percent - - - - 30
w /sys/module/zswap/parameters/enabled - - - - Y
CFG
  sudo systemd-tmpfiles --create "$ZSWAP_CFG"
  echo "vm.swappiness=45" | sudo tee "$SYSCTL_CFG" >/dev/null
  sudo sysctl -q -p "$SYSCTL_CFG"
}

disco() {
  diz "HD: agendador BFQ"
  echo bfq | sudo tee "$MOD_CFG" >/dev/null
  echo 'ACTION=="add|change", SUBSYSTEM=="block", KERNEL=="sd[a-z]", ATTR{queue/rotational}=="1", ATTR{queue/scheduler}="bfq"' \
    | sudo tee "$UDEV_CFG" >/dev/null
  sudo modprobe bfq || true
  sudo udevadm control --reload || true
  sudo udevadm trigger --subsystem-match=block || true
}

firefox_politicas() {
  diz "Firefox: uBlock Origin e vídeo em H.264"
  sudo mkdir -p "$(dirname "$POLITICA")"
  if [ ! -e "$ESTADO/politica-tratada" ]; then
    if [ -e "$POLITICA" ]; then sudo cp "$POLITICA" "$ESTADO/policies.original.json"; fi
    sudo touch "$ESTADO/politica-tratada"
  fi
  local base="$POLITICA" novo
  [ -e "$base" ] || base=/usr/lib/firefox/distribution/policies.json
  novo="$(mktemp)"
  python3 -I - "$base" >"$novo" <<'PY'
import json, os, sys
base = sys.argv[1]
d = json.load(open(base)) if os.path.exists(base) else {}
ext = d.setdefault("policies", {}).setdefault("ExtensionSettings", {})
url = "https://addons.mozilla.org/firefox/downloads/latest/{}/latest.xpi"
for guid, slug in (("uBlock0@raymondhill.net", "ublock-origin"),
                   ("{9a41dee2-b924-4161-a971-7fb35c053a4a}", "enhanced-h264ify")):
    ext[guid] = {"installation_mode": "normal_installed", "install_url": url.format(slug)}
print(json.dumps(d, indent=2))
PY
  sudo install -m 644 "$novo" "$POLITICA"
}

efeitos() {
  diz "Desligando animações"
  command -v gsettings >/dev/null || return 0
  local par esquema chave
  for par in $AJUSTES_CINNAMON; do
    esquema="${par%%:*}"; chave="${par##*:}"
    [ "$(gsettings writable "$esquema" "$chave" 2>/dev/null)" = true ] || continue
    grep -q "^$par=" "$USUARIO_DIR/gsettings.original" 2>/dev/null \
      || echo "$par=$(gsettings get "$esquema" "$chave")" >>"$USUARIO_DIR/gsettings.original"
    gsettings set "$esquema" "$chave" false
  done
}

inicializacao() {
  diz "Tirando programas da inicialização"
  mkdir -p "$AUTOSTART_DIR"
  local nome origem
  for nome in $AUTOSTART_DESLIGAR; do
    origem="/etc/xdg/autostart/$nome"
    if [ -e "$origem" ] && [ ! -e "$AUTOSTART_DIR/$nome" ]; then
      sed '/^\[Desktop Entry\]/a X-Turbo-Mint=true\nHidden=true' "$origem" >"$AUTOSTART_DIR/$nome"
      echo "  desligado: $nome"
    fi
  done
}

instalar_xfce() {
  diz "Instalando o Xfce (o Cinnamon continua instalado)"
  apt_get install -y mint-meta-xfce
  echo "Para usar: na tela de login, escolha 'Xfce' no ícone ao lado do seu nome."
}

tudo() {
  checar
  checar_tomada_e_espaco
  local com_xfce=0
  if [ ! -e /usr/share/xsessions/xfce.desktop ] \
     && pergunta "Instalar também o Xfce, um visual mais leve? O atual continua lá. [s/N]" n; then
    com_xfce=1
  fi
  echo "Agora é só deixar rodando. Pode levar mais de uma hora."
  manter_acordado
  sudo mkdir -p "$ESTADO"
  [ -e "$USUARIO_DIR/antes.txt" ] || { diz "Medindo a velocidade atual"; medir antes; }
  ponto_de_restauracao
  sistema
  pacotes
  memoria
  disco
  firefox_politicas
  efeitos
  inicializacao
  [ "$com_xfce" = 0 ] || instalar_xfce
  diz "Pronto! Depois de reiniciar, espere 2 minutos e rode: turbo resultado"
  if pergunta "Reiniciar agora? [s/N]" n; then sudo systemctl reboot; fi
}

atualizar() {
  checar
  local base tmp
  base="$(sed -n 's/^BASE=//p' /etc/turbo-mint.conf)"
  [ -n "$base" ] || erro "Não achei o endereço do repositório em /etc/turbo-mint.conf."
  tmp="$(mktemp)"
  wget -qO "$tmp" "$base/turbo.sh" || erro "Não consegui baixar a versão nova."
  bash -n "$tmp"
  sudo install -m 755 "$tmp" /usr/local/bin/turbo
  exec /usr/local/bin/turbo tudo
}

medir() { # antes|depois
  local perfil inicio fim seg boot
  perfil="$(mktemp -d)"
  boot="$(systemd-analyze time 2>/dev/null | sed -n '1s/.*= *//p' || true)"
  {
    echo "boot=${boot:-não medido}"
    echo "ram=$(free -m | awk 'NR==2{print $3}') MB"
  } >"$USUARIO_DIR/$1.txt"
  sync; echo 3 | sudo tee /proc/sys/vm/drop_caches >/dev/null || true
  inicio="$(date +%s%N)"
  if timeout 240 firefox --headless --no-remote --profile "$perfil" \
       --screenshot "$perfil/t.png" about:blank </dev/null >/dev/null 2>&1 && [ -s "$perfil/t.png" ]; then
    fim="$(date +%s%N)"
    seg="$(( (fim - inicio) / 100000000 ))"
    echo "firefox=$(( seg / 10 )),$(( seg % 10 )) s" >>"$USUARIO_DIR/$1.txt"
  else
    echo "firefox=não medido" >>"$USUARIO_DIR/$1.txt"
  fi
}

valor() { sed -n "s/^$2=//p" "$USUARIO_DIR/$1.txt" 2>/dev/null || true; }
item() { # descrição, comando...
  local texto="$1"; shift
  if "$@" >/dev/null 2>&1; then echo "  [ok]    $texto"; else echo "  [falta] $texto"; fi
}
hd_com_bfq() { grep -qs '\[bfq\]' /sys/block/sd*/queue/scheduler; }

resultado() {
  checar
  local k
  diz "Ajustes ativos"
  item "zswap ligado"            grep -qx Y /sys/module/zswap/parameters/enabled
  item "zswap usando lz4"        grep -qx lz4 /sys/module/zswap/parameters/compressor
  item "swap disponível"         grep -q '^/' /proc/swaps
  item "swappiness 45"           grep -qx 45 /proc/sys/vm/swappiness
  item "HD com BFQ"              hd_com_bfq
  item "preload rodando"         systemctl is-active preload
  item "extensões do Firefox"    grep -q enhanced-h264ify "$POLITICA"
  item "vídeo H.264 na placa"    sh -c 'vainfo 2>/dev/null | grep -q "H264.*VLD"'
  diz "Medindo"
  medir depois
  printf '\n%-18s %-20s %s\n' "" ANTES DEPOIS
  for k in boot ram firefox; do
    printf '%-18s %-20s %s\n' "$k" "$(valor antes $k)" "$(valor depois $k)"
  done
}

desfazer() {
  checar
  sudo -v
  diz "Desfazendo os ajustes"
  sudo rm -f "${ZSWAP_CFG:?}" "${SYSCTL_CFG:?}" "${UDEV_CFG:?}" "${MOD_CFG:?}"
  sudo sysctl -q -w vm.swappiness=60
  echo N | sudo tee /sys/module/zswap/parameters/enabled >/dev/null
  if grep -q "^$SWAP " /etc/fstab; then
    sudo swapoff "$SWAP" || true
    sudo sed -i "\#^$SWAP #d" /etc/fstab
    sudo rm -f "${SWAP:?}"
  fi
  local par valor_antigo nome
  if [ -e "$ESTADO/politica-tratada" ]; then
    if [ -e "$ESTADO/policies.original.json" ]; then
      sudo mv "$ESTADO/policies.original.json" "$POLITICA"
    else
      sudo rm -f "${POLITICA:?}"
    fi
    sudo rm -f "${ESTADO:?}/politica-tratada"
  fi
  if [ -e "$USUARIO_DIR/gsettings.original" ]; then
    while IFS='=' read -r par valor_antigo; do
      gsettings set "${par%%:*}" "${par##*:}" "$valor_antigo" || true
    done <"$USUARIO_DIR/gsettings.original"
    rm -f "${USUARIO_DIR:?}/gsettings.original"
  fi
  for nome in $AUTOSTART_DESLIGAR; do
    if grep -qx 'X-Turbo-Mint=true' "$AUTOSTART_DIR/$nome" 2>/dev/null; then
      rm -f "${AUTOSTART_DIR:?}/${nome:?}"
    fi
  done
  sudo systemctl disable --now preload 2>/dev/null || true
  sudo udevadm control --reload || true
  diz "Desfeito. Reinicie. Pacotes e atualizações continuam no sistema."
}

ajuda() {
  cat <<'TXT'
turbo tudo        aplica tudo (pode repetir sem problema)
turbo resultado   confere os ajustes e compara antes e depois
turbo atualizar   baixa a versão nova do repositório e reaplica
turbo xfce        instala o Xfce, um visual mais leve
turbo desfazer    remove os ajustes
TXT
}

registrar() {
  trap 'echo; echo "Parou antes do fim. Pode rodar o mesmo comando de novo. Registro: $LOG"' ERR
  set -E
  exec > >(tee -a "$LOG") 2>&1
}

main() {
  mkdir -p "$USUARIO_DIR"
  case "${1:-ajuda}" in
    tudo)      registrar; tudo ;;
    desfazer)  registrar; desfazer ;;
    resultado) resultado ;;
    atualizar) atualizar ;;
    xfce)      checar; sudo -v; apt_get update; instalar_xfce ;;
    *)         ajuda ;;
  esac
}

main "$@"; exit
