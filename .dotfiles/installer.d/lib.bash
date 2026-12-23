# Hilfsfunktionen und Schritte für den Installer.
# Jeder Schritt ist wiederholbar: Er stellt erst fest, was fehlt, und ändert nur das.
# Mit CHECK=1 wird nur gemeldet, was fehlt.

CHECK=0
DRIFT=0

log_info() { echo -e "[\e[32mINFO\e[0m] $*"; }
log_warn() { echo -e "[\e[33mWARN\e[0m] $*"; }
log_error() { echo -e "[\e[31mERROR\e[0m] $*" >&2; }
log_step() { echo -e "\n\e[1m== $* ==\e[0m"; }

# Meldet eine Abweichung. Gibt 0 zurück, wenn sie behoben werden soll, sonst 1.
todo() {
  if ((CHECK)); then
    DRIFT=$((DRIFT + 1))
    echo -e "  [\e[33mFEHLT\e[0m] $*"
    return 1
  fi
  log_info "$*"
}

# Liest eine Listendatei: eine Angabe pro Zeile, Kommentare mit #
read_list() {
  [[ -f "$1" ]] || return 0
  sed -e 's/#.*//' -e 's/[[:space:]]//g' -e '/^$/d' "$1"
}

# Alle Einträge der gewählten Paketgruppen mit der Endung $1 (list, aur, flatpak)
group_entries() {
  local group
  for group in "${PKG_GROUPS[@]}"; do
    read_list "$RES/pkgs/$group.$1"
  done
}

# Gibt von den übergebenen Paketen die aus, die nicht installiert sind
missing_pkgs() {
  (($# == 0)) && return 0
  pacman -T "$@" || true
}

aur_helper() {
  command -v yay || command -v paru
}

# ---------------------------------------------------------------- Pakete

step_pkgs() {
  log_step "Pakete (${PKG_GROUPS[*]})"
  local -a want missing
  local app

  mapfile -t want < <(group_entries list)
  mapfile -t missing < <(missing_pkgs "${want[@]}")
  if ((${#missing[@]})) && todo "pacman: ${missing[*]}"; then
    # -Syu statt -S: auf einem veralteten Stand einzelne Pakete nachzuziehen bricht Abhängigkeiten
    sudo pacman -Syu --needed --noconfirm "${missing[@]}"
  fi

  mapfile -t want < <(group_entries aur)
  mapfile -t missing < <(missing_pkgs "${want[@]}")
  if ((${#missing[@]})) && todo "AUR: ${missing[*]}"; then
    "$(aur_helper)" -S --needed --noconfirm "${missing[@]}"
  fi

  mapfile -t want < <(group_entries flatpak)
  missing=()
  for app in "${want[@]}"; do
    flatpak info "$app" &>/dev/null || missing+=("$app")
  done
  if ((${#missing[@]})) && todo "Flatpak: ${missing[*]}"; then
    flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
    flatpak install -y --noninteractive flathub "${missing[@]}"
  fi
}

# Ausdrücklich installierte Pakete, die in keiner Liste stehen.
# So fällt auf, was von Hand installiert und noch nicht ins Repo übernommen wurde.
step_untracked() {
  log_step "Installiert, aber in keiner Liste"
  comm -23 <(pacman -Qqe | sort -u) \
    <(cat "$RES"/pkgs/*.list "$RES"/pkgs/*.aur | sed -e 's/#.*//' -e 's/[[:space:]]//g' -e '/^$/d' |
      cat - <(read_list "$RES/pkgs/unmanaged.txt") | sort -u)
  local known app
  known="$(cat "$RES"/pkgs/*.flatpak 2>/dev/null)"
  while read -r app; do
    grep -qxF "$app" <<<"$known" || echo "$app (Flatpak)"
  done < <(flatpak list --app --columns=application 2>/dev/null)
}

# ------------------------------------------------------------------ Stow

# Verschiebt echte Dateien, die einem Link im Weg stehen, in einen Sicherungsordner
backup_conflicts() {
  local pkg="$1" file target
  while IFS= read -r -d '' file; do
    target="$HOME/${file#"$pkg"/}"
    [[ -e "$target" || -L "$target" ]] || continue
    # Zeigt das Ziel (direkt oder über einen verlinkten Ordner) schon auf die Repo-Datei, ist nichts zu tun
    [[ "$(readlink -f "$target")" == "$(readlink -f "$file")" ]] && continue
    if todo "$target steht im Weg, wird gesichert nach $BACKUP_DIR"; then
      mkdir -p "$BACKUP_DIR/$(dirname "${file#"$pkg"/}")"
      mv "$target" "$BACKUP_DIR/${file#"$pkg"/}"
    fi
  done < <(find "$pkg" \( -type f -o -type l \) -print0)
}

step_stow() {
  log_step "Config-Links (${STOW_PKGS[*]})"
  local pkg plan
  # ~/.ssh braucht enge Rechte, sonst lehnt ssh die Config ab
  ((CHECK)) || { mkdir -p "$HOME/.ssh" && chmod 700 "$HOME/.ssh"; }

  cd "$ROOT/configs" || return 1
  for pkg in "${STOW_PKGS[@]}"; do
    backup_conflicts "$pkg"
    # Der Probelauf zeigt, ob stow etwas ändern würde; .stowrc setzt Ziel und --no-folding
    plan="$(stow -n -v "$pkg" 2>&1 | grep -E '^(LINK|UNLINK|MV|RMDIR)' || true)"
    [[ -z "$plan" ]] && continue
    if todo "stow $pkg ($(wc -l <<<"$plan") Änderungen)"; then
      stow -R "$pkg"
    fi
  done
  cd "$ROOT"
}

# --------------------------------------------------------------- Dienste

step_services() {
  log_step "Dienste"
  local svc
  for svc in "${SERVICES[@]}"; do
    systemctl is-enabled -q "$svc" 2>/dev/null && continue
    if todo "systemd: $svc einschalten"; then
      sudo systemctl enable --now "$svc"
    fi
  done

  for svc in "${USER_SERVICES[@]}"; do
    systemctl --user is-enabled -q "$svc" 2>/dev/null && continue
    if todo "systemd (Benutzer): $svc einschalten"; then
      systemctl --user daemon-reload
      systemctl --user enable --now "$svc"
    fi
  done

  # Docker ohne sudo
  if [[ " ${SERVICES[*]} " == *" docker.service "* ]] && ! id -nG "$USER" | grep -qw docker; then
    if todo "$USER in die Gruppe docker aufnehmen (gilt ab der nächsten Anmeldung)"; then
      sudo usermod -aG docker "$USER"
    fi
  fi
}

# ---------------------------------------------- Werkzeuge außerhalb pacman

step_tools() {
  log_step "Werkzeuge außerhalb von pacman"
  if ! command -v claude &>/dev/null && [[ ! -x "$HOME/.local/bin/claude" ]]; then
    if todo "Claude Code installieren"; then
      curl -fsSL https://claude.ai/install.sh | bash
    fi
  fi
}

# ----------------------------------------------------------------- GNOME

# Gibt die Zeilen "pfad wert" aus allen Dateien in DCONF_FILES aus
dconf_entries() {
  local line section=""
  cat "${DCONF_FILES[@]/#/$RES/}" | while IFS= read -r line; do
    case "$line" in
    '#'* | '') ;;
    '['*']') section="${line:1:-1}" ;;
    *=*) echo "/org/gnome/$section/${line%%=*} ${line#*=}" ;;
    esac
  done
}

step_desktop() {
  command -v gnome-shell &>/dev/null || return 0
  log_step "GNOME"
  # Über SSH fehlt die Adresse des Sitzungsbusses, ohne sie schreibt dconf ins Leere
  if [[ -z "${DBUS_SESSION_BUS_ADDRESS:-}" && -S "/run/user/$UID/bus" ]]; then
    export DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$UID/bus"
  fi

  local path want differ=0
  while read -r path want; do
    if [[ "$(dconf read "$path")" != "$want" ]]; then
      differ=$((differ + 1))
      ((CHECK)) && echo "  $path: $(dconf read "$path") statt $want"
    fi
  done < <(dconf_entries)

  if ((differ)) && todo "$differ GNOME-Einstellungen setzen"; then
    local file
    for file in "${DCONF_FILES[@]}"; do
      grep -v '^#' "$RES/$file" | dconf load /org/gnome/
    done
  fi

  # Erweiterungen: fehlende von extensions.gnome.org ins Benutzerverzeichnis holen und einschalten.
  # Eine neu installierte Erweiterung lädt GNOME erst nach dem nächsten Anmelden.
  local uuid enabled version
  version="$(gnome-shell --version | grep -oE '[0-9]+' | head -1)"
  for uuid in "${GNOME_EXTENSIONS[@]}"; do
    if [[ ! -d "/usr/share/gnome-shell/extensions/$uuid" && ! -d "$HOME/.local/share/gnome-shell/extensions/$uuid" ]]; then
      if todo "GNOME-Erweiterung $uuid installieren"; then
        curl -fsSL -o "/tmp/$uuid.zip" \
          "https://extensions.gnome.org/download-extension/$uuid.shell-extension.zip?shell_version=$version"
        gnome-extensions install --force "/tmp/$uuid.zip"
        rm -f "/tmp/$uuid.zip"
      fi
    fi
    enabled="$(dconf read /org/gnome/shell/enabled-extensions)"
    if [[ "$enabled" != *"'$uuid'"* ]] && todo "GNOME-Erweiterung $uuid einschalten"; then
      if [[ -z "$enabled" || "$enabled" == "@as []" ]]; then
        dconf write /org/gnome/shell/enabled-extensions "['$uuid']"
      else
        dconf write /org/gnome/shell/enabled-extensions "${enabled%]}, '$uuid']"
      fi
    fi
  done
}

# ------------------------------------------------------------- Sonstiges

step_misc() {
  log_step "Sonstiges"
  local repo dest settings

  # Wiki (Obsidian-Vault) liegt im Nextcloud-Ordner; der Link darf schon vor dem ersten Sync bestehen
  if [[ ! -e "$HOME/Wiki" && ! -L "$HOME/Wiki" ]] && todo "Link ~/Wiki anlegen"; then
    ln -s "$HOME/Nextcloud/notox/Wiki" "$HOME/Wiki"
  fi

  # Discord verweigert sonst den Start, solange das Arch-Paket hinter der neuesten Version liegt
  settings="$HOME/.config/discord/settings.json"
  if command -v discord &>/dev/null && [[ "$(jq -r '.SKIP_HOST_UPDATE' "$settings" 2>/dev/null)" != "true" ]]; then
    if todo "Discord: Update-Zwang abschalten"; then
      mkdir -p "$(dirname "$settings")"
      [[ -s "$settings" ]] || echo '{}' >"$settings"
      jq '.SKIP_HOST_UPDATE = true' "$settings" >"$settings.tmp" && mv "$settings.tmp" "$settings"
    fi
  fi

  # Discord schreibt seinen Autostart-Eintrag bei jedem Start neu, deshalb als Kopie statt als Link ins Repo
  if command -v discord &>/dev/null && [[ ! -e "$HOME/.config/autostart/discord.desktop" ]]; then
    if todo "Discord-Autostart anlegen"; then
      mkdir -p "$HOME/.config/autostart"
      cp "$RES/autostart/discord.desktop" "$HOME/.config/autostart/discord.desktop"
    fi
  fi

  # Wake-on-LAN: NetworkManager lässt die Einstellung sonst beim Treiber-Standard, und der ist oft "aus"
  if [[ "${WAKE_ON_LAN:-0}" == 1 ]] && command -v nmcli &>/dev/null; then
    local con
    while IFS=: read -r con _; do
      [[ "$(nmcli -g 802-3-ethernet.wake-on-lan con show "$con")" == magic ]] && continue
      if todo "Wake-on-LAN für '$con' einschalten"; then
        sudo nmcli con mod "$con" 802-3-ethernet.wake-on-lan magic
      fi
    done < <(nmcli -t -f NAME,TYPE con show | grep ':802-3-ethernet$')
  fi

  for repo in "${!GIT_REPOS[@]}"; do
    dest="${GIT_REPOS[$repo]}"
    [[ -e "$dest" ]] && continue
    if todo "git: $repo nach $dest klonen"; then
      git clone "git@github.com:$repo" "$dest" ||
        log_warn "$repo nicht geklont. Fehlt der SSH-Schlüssel bei GitHub? Erst 'gh auth login', dann 'installer misc'."
    fi
  done

  # Nach dem ersten Klon per HTTPS: Pushen soll über SSH laufen
  if [[ "$(git -C "$ROOT" remote get-url --push origin 2>/dev/null)" == https://github.com/* ]]; then
    if todo "Push-Adresse des Dotfiles-Repos auf SSH umstellen"; then
      git -C "$ROOT" remote set-url --push origin git@github.com:NOTOXio/dotfiles.git
    fi
  fi
}

# ------------------------------------------------------------- Dual-Boot

# Nur mit BOOT_DEFAULT_WINDOWS=1 im Profil. Beim Einschalten erscheint das Limine-Menü,
# vorausgewählt ist Windows, nach BOOT_MENU_TIMEOUT Sekunden startet es von selbst.
# wake-pc wechselt das System vom Laptop aus und braucht dafür ein paar sudo-Aufrufe ohne Passwort.
step_boot() {
  [[ "${BOOT_DEFAULT_WINDOWS:-0}" == 1 ]] || return 0
  log_step "Dual-Boot"
  local win order rest content name cur_default cur_timeout
  local conf="/boot/limine.conf" rules="/etc/sudoers.d/99-dotfiles-boot" timeout="${BOOT_MENU_TIMEOUT:-10}"

  if ! command -v efibootmgr &>/dev/null || [[ ! -d /sys/firmware/efi ]]; then
    log_warn "Kein UEFI-System oder efibootmgr fehlt, Dual-Boot wird übersprungen."
    return 0
  fi

  win="$(efibootmgr | sed -n 's/^Boot\([0-9A-F]\{4\}\)\* Windows Boot Manager.*/\1/p' | head -1)"
  if [[ -z "$win" ]]; then
    log_warn "Kein Windows-Eintrag in der UEFI-Bootliste gefunden."
    return 0
  fi

  # Die Regeln gelten nur für genau diese Aufrufe; ändert sich die Nummer des Windows-Eintrags, greift der Schritt erneut.
  # Geprüft wird die Liste der Regeln. "sudo -l <befehl>" taugt dafür nicht: Es meldet auch Befehle
  # als erlaubt, die nur mit Passwort gehen. -k lässt ein eben eingegebenes Passwort außer Acht.
  local listed
  listed="$(sudo -k -n -l 2>/dev/null || true)"
  if ! grep -qF "NOPASSWD: /usr/bin/efibootmgr --quiet --bootnext $win" <<<"$listed" ||
    ! grep -qF "NOPASSWD: /usr/bin/cat $conf" <<<"$listed"; then
    if todo "sudo-Regeln für wake-pc anlegen ($rules)"; then
      # Bei mehreren passenden Regeln gilt die letzte. Die Datei muss deshalb nach der
      # allgemeinen wheel-Regel der Installation (10-installer) einsortiert sein.
      sudo rm -f /etc/sudoers.d/10-dotfiles-boot
      sudo tee "$rules" >/dev/null <<RULES
# Angelegt vom Dotfiles-Installer (Schritt boot) für wake-pc.
$USER ALL=(root) NOPASSWD: /usr/bin/efibootmgr --quiet --bootnext $win
$USER ALL=(root) NOPASSWD: /usr/bin/systemctl reboot
$USER ALL=(root) NOPASSWD: /usr/bin/systemctl poweroff
$USER ALL=(root) NOPASSWD: /usr/bin/cat $conf
RULES
      sudo chmod 440 "$rules"
      sudo visudo -cf "$rules" >/dev/null || { sudo rm "$rules" && log_error "sudo-Regeln fehlerhaft, wieder entfernt."; }
    fi
  fi

  # Steht Windows in der UEFI-Reihenfolge vorn, überspringt die Firmware das Limine-Menü ganz
  order="$(efibootmgr | sed -n 's/^BootOrder: //p')"
  if [[ "$order" == "$win"* ]]; then
    rest="$(tr ',' '\n' <<<"$order" | grep -vx "$win" | paste -sd,)"
    if [[ -n "$rest" ]] && todo "Limine vor Windows in die UEFI-Bootreihenfolge setzen (bisher $order)"; then
      sudo efibootmgr --quiet --bootorder "$rest,$win"
    fi
  fi

  # Vorauswahl und Wartezeit im Limine-Menü
  if ! content="$(sudo -n /usr/bin/cat "$conf" 2>/dev/null)"; then
    if ((CHECK)); then
      log_warn "$conf ist ohne die sudo-Regeln nicht lesbar, Vorauswahl ungeprüft."
      return 0
    fi
    content="$(sudo cat "$conf")"
  fi
  # Einträge beginnen mit "/", Untereinträge mit "//" usw.; ein "+" davor heißt nur "aufgeklappt".
  # Gesucht ist der Pfad des ersten Eintrags mit "Windows" im Namen, z. B. "Other systems and bootloaders/Windows Boot Manager".
  name="$(awk '/^[[:space:]]*\/+/ {
      line = $0; sub(/^[[:space:]]*/, "", line)
      depth = match(line, /[^\/]/) - 1
      entry = substr(line, depth + 1); sub(/^\+/, "", entry)
      path[depth] = entry
      if (tolower(entry) ~ /windows/) {
        full = path[1]
        for (i = 2; i <= depth; i++) full = full "/" path[i]
        print full
        exit
      }
    }' <<<"$content")"
  if [[ -z "$name" ]]; then
    log_warn "Kein Windows-Eintrag in $conf gefunden, Vorauswahl bleibt unverändert. 'sudo limine-scan' nimmt ihn ins Menü auf."
    return 0
  fi
  cur_default="$(sed -n 's/^default_entry:[[:space:]]*//p' <<<"$content" | head -1)"
  cur_timeout="$(sed -n 's/^timeout:[[:space:]]*//p' <<<"$content" | head -1)"
  # remember_last_entry hätte Vorrang vor default_entry: dann startete das zuletzt gewählte System
  if [[ "$cur_default" != "$name" || "$cur_timeout" != "$timeout" ]] ||
    grep -q '^remember_last_entry:[[:space:]]*yes' <<<"$content"; then
    if todo "Limine: '$name' vorauswählen, $timeout s Wartezeit (bisher '${cur_default:-erster Eintrag}', ${cur_timeout:-ohne Angabe})"; then
      sudo cp "$conf" "$conf.dotfiles-backup"
      {
        printf 'timeout: %s\ndefault_entry: %s\nremember_last_entry: no\n' "$timeout" "$name"
        grep -v -e '^default_entry:' -e '^timeout:' -e '^remember_last_entry:' <<<"$content"
      } | sudo tee "$conf" >/dev/null
      # Ist die Prüfsumme der Config in Limine hinterlegt, muss sie erneuert werden, sonst startet Limine nicht
      if command -v limine-enroll-config &>/dev/null && ! sudo limine-enroll-config; then
        log_error "Prüfsumme nicht erneuert, stelle die alte Config wieder her."
        sudo cp "$conf.dotfiles-backup" "$conf"
        sudo limine-enroll-config || log_error "Auch das Wiederherstellen schlug fehl. Vor dem Neustart 'sudo limine-enroll-config' prüfen."
        return 0
      fi
    fi
  fi
}

# --------------------------------------------------------- Anmeldeschirm

# Nur mit GDM_MONITORS=1 im Profil: Der Anmeldeschirm übernimmt die Monitor-Anordnung des Benutzers.
# Sonst zeigt GDM die Anmeldung auf dem Monitor, der sich zuerst meldet.
step_login_screen() {
  [[ "${GDM_MONITORS:-0}" == 1 ]] || return 0
  log_step "Anmeldeschirm"
  local src="$HOME/.config/monitors.xml" dest="/etc/xdg/monitors.xml"
  if [[ ! -f "$src" ]]; then
    log_warn "$src fehlt. Erst in den GNOME-Einstellungen den Hauptbildschirm festlegen."
    return 0
  fi
  if ! cmp -s "$src" "$dest" && todo "Monitor-Anordnung für den Anmeldeschirm übernehmen ($dest)"; then
    sudo install -m 644 "$src" "$dest"
  fi
}

# ---------------------------------------------------------- Fernzugriff

# Nur auf ausdrücklichen Aufruf: macht die Maschine per SSH über Tailscale erreichbar.
step_remote_access() {
  log_step "Fernzugriff (SSH über Tailscale)"
  local key auth="$HOME/.ssh/authorized_keys" dropin="/etc/ssh/sshd_config.d/10-dotfiles.conf"

  mkdir -p "$HOME/.ssh" && chmod 700 "$HOME/.ssh"
  touch "$auth" && chmod 600 "$auth"
  while IFS= read -r key; do
    [[ "$key" == ssh-* ]] || continue
    grep -qxF "$key" "$auth" || { echo "$key" >>"$auth" && log_info "Schlüssel eingetragen: ${key##* }"; }
  done <"$RES/authorized_keys"

  # Anmeldung nur mit Schlüssel
  if [[ ! -f "$dropin" ]]; then
    printf 'PasswordAuthentication no\nKbdInteractiveAuthentication no\n' | sudo tee "$dropin" >/dev/null
  fi
  sudo systemctl enable --now sshd.service tailscaled.service
  sudo systemctl reload sshd.service

  # SSH nur aus dem Tailscale-Netz zulassen
  if command -v ufw &>/dev/null && sudo ufw status | grep -q '^Status: active'; then
    sudo ufw allow in on tailscale0 to any port 22 proto tcp
  fi

  # Direkt nach dem Start braucht tailscaled einen Moment, bis sein Socket da ist
  local tries=0
  until [[ -S /var/run/tailscale/tailscaled.sock ]] || ((++tries > 20)); do
    sleep 0.5
  done

  if ! tailscale status &>/dev/null; then
    log_info "Tailscale-Anmeldung: Link im Browser öffnen"
    sudo tailscale up --operator="$USER"
  fi
  log_info "Erreichbar als: ssh $USER@$(tailscale ip -4 2>/dev/null | head -1)"
}
