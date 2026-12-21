#!/usr/bin/env bash
# Copyright (c) 2026 Mohamed Abdifatah Jama (Mahdiware)
# SPDX-License-Identifier: MIT
#
# Greybird dark GTK2/GTK3 and Xfce configuration. Python 3 is used only for
# structured XML/INI edits, which are error-prone with sed.

# shellcheck shell=bash

theme_greybird_dark_description() {
    printf 'Greybird dark GTK theme with elementary icons\n'
}

theme_greybird_dark_apply() {
    local icon_theme="elementary-xfce-dark"
    local gtk_dir="$DESK_USER_HOME/.config/gtk-3.0"
    local xfconf_dir="$DESK_USER_HOME/.config/xfce4/xfconf/xfce-perchannel-xml"

    [[ -d /usr/share/icons/elementary-xfce-dark ]] || icon_theme="elementary-xfce"
    [[ -d "/usr/share/icons/$icon_theme" ]] || icon_theme="Adwaita"

    mkdir -p "$gtk_dir" "$xfconf_dir"

    cat >"$gtk_dir/settings.ini" <<EOF
[Settings]
gtk-theme-name=Greybird-dark
gtk-icon-theme-name=$icon_theme
gtk-application-prefer-dark-theme=1
gtk-font-name=DejaVu Sans 10
gtk-cursor-theme-name=Adwaita
EOF

    cat >"$DESK_USER_HOME/.gtkrc-2.0" <<EOF
include "/usr/share/themes/Greybird-dark/gtk-2.0/gtkrc"
gtk-theme-name="Greybird-dark"
gtk-icon-theme-name="$icon_theme"
gtk-font-name="DejaVu Sans 10"
EOF

    python3 - "$xfconf_dir" "$icon_theme" <<'PY'
import os
import sys
import xml.etree.ElementTree as ET

base, icon_theme = sys.argv[1:]

def load_channel(name):
    path = os.path.join(base, name + ".xml")
    if os.path.exists(path):
        try:
            tree = ET.parse(path)
            root = tree.getroot()
            if root.tag == "channel":
                return path, tree, root
        except ET.ParseError:
            pass
    root = ET.Element("channel", {"name": name, "version": "1.0"})
    return path, ET.ElementTree(root), root

def set_property(parent, name, value, typ="string"):
    node = parent.find("./property[@name='%s']" % name)
    if node is None:
        node = ET.SubElement(parent, "property", {"name": name})
    node.set("type", typ)
    node.set("value", value)
    for child in list(node):
        node.remove(child)
    return node

path, tree, root = load_channel("xsettings")
net = root.find("./property[@name='Net']")
if net is None:
    net = ET.SubElement(root, "property", {"name": "Net", "type": "empty"})
net.set("type", "empty")
set_property(net, "ThemeName", "Greybird-dark")
set_property(net, "IconThemeName", icon_theme)
set_property(net, "DoubleClickTime", "400", "int")

gtk = root.find("./property[@name='Gtk']")
if gtk is None:
    gtk = ET.SubElement(root, "property", {"name": "Gtk", "type": "empty"})
gtk.set("type", "empty")
set_property(gtk, "FontName", "DejaVu Sans 10")
set_property(gtk, "MonospaceFontName", "DejaVu Sans Mono 10")
tree.write(path, encoding="UTF-8", xml_declaration=True)

path, tree, root = load_channel("xfwm4")
general = root.find("./property[@name='general']")
if general is None:
    general = ET.SubElement(root, "property", {"name": "general", "type": "empty"})
general.set("type", "empty")
set_property(general, "theme", "Greybird-dark")
tree.write(path, encoding="UTF-8", xml_declaration=True)
PY

    log_info "applied Greybird-dark theme (icons: $icon_theme)"
}
