# Desktop environments

Desktop providers are independent modules under `modules/desktops/`. The
registry in `lib/desktops.sh` discovers them, validates their interface, and
the rest of the application only calls that interface.

## Commands

```bash
cloudshell-desktop desktop list
cloudshell-desktop desktop install xfce
cloudshell-desktop desktop install openbox
cloudshell-desktop desktop install xfce,openbox
cloudshell-desktop desktop select xfce
cloudshell-desktop install --desktop xfce,openbox --remote selkies
```

`desktop select` sets the default session used by the remote backend. Multiple
environments can be installed; selecting one chooses which starts.

## XFCE (`modules/desktops/xfce.sh`)

- Full `xfce4` plus `xfce4-goodies`, `xfce4-terminal`, `thunar`, `mousepad`,
  `ristretto`, `file-roller`.
- X11 basics: `xvfb`, `xauth`, `dbus`, `dbus-x11`, `x11-xserver-utils`.
- Fonts, graphics libraries, `pulseaudio`, `curl`, `python3`, `xdg-utils`.
- Greybird dark theme and elementary icons, applied through GTK2/GTK3 files
  and xfconf XML.
- Session binary exposed to backends: `xfce4-session`.

Installed package list can be extended with `EXTRA_PACKAGES` in the config.

## Openbox (`modules/desktops/openbox.sh`)

- `openbox`, `obconf`, `xterm`, plus X11/dbus/font bases.
- Additional applications come from `OPENBOX_EXTRA_PACKAGES`
  (default `tint2,pcmanfm`).
- `desktop install openbox` renders
  `~/.config/openbox/autostart` from
  `templates/desktop/openbox-autostart.in`. With `OPENBOX_PANEL=true` and tint2
  installed, the panel is started; otherwise a comment is written so the file
  stays small and predictable.
- The default Openbox menu is copied from `/etc/xdg/openbox/menu.xml` when the
  user has none, so it can be customised freely.
- Session binary: `openbox-session`.

Openbox intentionally avoids heavyweight panels and applet sets: in a
two-vCPU container, each background process competes with the encoder.

## Provider interface

A provider file must define:

| Function | Responsibility |
|---|---|
| `desktop_ID_description` | one-line description |
| `desktop_ID_packages OUT_ARRAY` | fill a nameref array with APT packages |
| `desktop_ID_session` | print the session binary name |
| `desktop_ID_configure` | apply user-space configuration |
| `desktop_ID_check` (optional) | exit 0 if installed |

Use `local -n out="$1"` in `_packages`. Do not install packages inside a
provider — the registry orchestrates that through `lib/packages.sh`.

## Adding another desktop

1. Create `modules/desktops/lxqt.sh` with the five functions above.
2. Add `desktop:lxqt:...` to `config/components.conf`.
3. If new config keys are needed, add them to `config/defaults.conf` and
   `lib/validation.sh`.
4. Document it here and add a non-destructive test.
