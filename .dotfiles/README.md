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
| `installer pkgs` / `stow` / `services` / `tools` / `desktop` / `misc` | einzelner Schritt |
| `installer boot` | nur PC: Bootmenü mit Windows als Vorauswahl, siehe unten |
| `installer login-screen` | nur PC: Anmeldeschirm auf den Hauptmonitor |

Das Profil merkt sich der Installer nach dem ersten Lauf in `~/.config/dotfiles/profile`.

## Dual-Boot am PC

Der PC startet über Limine. Das Menü steht 10 Sekunden, Windows ist vorausgewählt (`BOOT_DEFAULT_WINDOWS` und `BOOT_MENU_TIMEOUT` in `profiles/desktop.conf`). `installer boot` trägt das in `/boot/limine.conf` ein und legt vorher eine Sicherung `/boot/limine.conf.dotfiles-backup` an.

Wer `/boot/limine.conf` von Hand ändert, muss danach `sudo limine-enroll-config` ausführen. Limine prüft die Datei gegen eine Prüfsumme und startet sonst nicht mehr.

Vom Laptop aus steuert `wake-pc` den PC über Tailscale:

| Befehl | Wirkung |
|---|---|
| `wake-pc linux` / `wake-pc windows` | PC wecken oder neu starten, bis das gewünschte System läuft |
| `wake-pc off` | herunterfahren |
| `wake-pc status` | zeigt, was gerade läuft |

Am PC selbst gibt es den Starter „Neustart nach Windows" (`reboot-windows`), der das Bootmenü einmalig überspringt.

Läuft der PC schon im anderen System, fragt `wake-pc` vor dem Neustart nach; `-f` überspringt die Frage. Aus dem ausgeschalteten Zustand weckt es per Wake-on-LAN, das geht nur im Heimnetz. Für Linux setzt es eine einmalige Vorgabe, die Limine beim nächsten Start liest; danach gilt wieder Windows.

Voraussetzungen: Wake-on-LAN im BIOS an, `installer remote-access` und `installer boot` am PC gelaufen, SSH-Server unter Windows. Schnellstart und Ruhezustand unter Windows bleiben aus, sonst wacht der PC nicht zuverlässig auf und Linux kann die Windows-Partition nicht sauber einhängen.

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
- **GNOME-Erweiterung:** Kennung von extensions.gnome.org in `GNOME_EXTENSIONS` eines Profils aufnehmen. Sie lädt erst nach dem nächsten Anmelden.
- **Nur eine Maschine betroffen:** in `profiles/laptop.conf` oder `desktop.conf` statt in `common.conf`.
