# Dotfiles

Richtet eine CachyOS-Maschine mit GNOME so ein wie die anderen: Pakete, Config-Dateien, Dienste, GNOME-Einstellungen.

## Neue Maschine

```bash
git clone https://github.com/NOTOXio/dotfiles ~/dotfiles
~/dotfiles/.dotfiles/installer -p desktop     # oder: -p laptop
```

Danach von Hand, weil es eine Anmeldung braucht:

1. `gh auth login` (SSH wählen, legt den Schlüssel an und trägt ihn bei GitHub ein), dann `installer misc` für die privaten Repos
2. Nextcloud anmelden, Ordner `~/Nextcloud`; darüber kommt das Wiki
3. `claude` starten und anmelden, Browser-Sync, Bitwarden

Soll die Maschine vom Laptop aus per SSH erreichbar sein: `installer remote-access`. Das schaltet sshd ein (nur Schlüssel, nur über Tailscale), trägt die Schlüssel aus `installer.d/authorized_keys` ein und meldet Tailscale an.

## Alltag

| Befehl | Wirkung |
|---|---|
| `installer` | alles angleichen; ändert nur, was fehlt |
| `installer check` | nichts ändern, nur Abweichungen zeigen |
| `installer untracked` | von Hand installierte Pakete, die noch in keiner Liste stehen |
| `installer pkgs` / `stow` / `services` / `desktop` / `misc` | einzelner Schritt |

Das Profil merkt sich der Installer nach dem ersten Lauf in `~/.config/dotfiles/profile`.

## Aufbau

```
installer                 Einstieg
installer.d/
  lib.bash                die Schritte
  profiles/               common.conf gilt überall, laptop.conf und desktop.conf ergänzen
  pkgs/<gruppe>.list      pacman-Pakete, dazu .aur (AUR) und .flatpak (Flathub)
  pkgs/unmanaged.txt      Pakete, die bewusst nicht verwaltet werden (Grundsystem)
  gnome.dconf             GNOME-Einstellungen und Tastenkürzel
  gnome-desktop.dconf     dasselbe, nur für den PC (Tiling-Shell-Layouts)
  authorized_keys         Schlüssel für remote-access
configs/<paket>/          Config-Dateien, per stow nach ~ verlinkt
```

## Etwas ändern

- **Neues Programm:** Namen in die passende `pkgs/*.list` schreiben. `installer untracked` zeigt, was fehlt.
- **Neue Config-Datei:** nach `configs/<paket>/` legen, mit dem Pfad relativ zu `~`, und das Paket in `STOW_PKGS` eines Profils aufnehmen. Liegt an der Stelle schon eine Datei, sichert der Installer sie nach `~/.local/state/dotfiles/backup/`.
- **GNOME-Einstellung:** in den Einstellungen umstellen, mit `dconf dump /org/gnome/` den Schlüssel suchen und in `gnome.dconf` eintragen.
- **Nur eine Maschine betroffen:** in `profiles/laptop.conf` oder `desktop.conf` statt in `common.conf`.
