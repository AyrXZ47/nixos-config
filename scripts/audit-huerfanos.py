#!/usr/bin/env python3
# Auditoría de huérfanos para NixOS/Home Manager.
#
# Compara cada carpeta top-level de ~/.config, ~/.local/share, ~/.cache,
# ~/.local/state, ~/opt y los hidden de ~/ contra los binarios y .desktop que
# están realmente instalados. Solo reporta; NO borra nada.
#
# Los "????" son candidatos: pueden ser servicios del sistema (fontconfig,
# gtk-3.0, dbus-1, keyrings, etc.) o restos de apps que ya no están. Revisar
# antes de borrar. Un "OK" significa que hay un binario/.desktop con ese nombre.
#
# Uso: python3 scripts/audit-huerfanos.py
import glob
import os
import re
import subprocess

HOME = os.path.expanduser("~")
BIN_DIRS = [
    "/run/current-system/sw/bin",
    "/etc/profiles/per-user/yovick/bin",
    os.path.join(HOME, ".local/bin"),
    os.path.join(HOME, "bin"),
]
DESKTOP_DIRS = [
    "/run/current-system/sw/share/applications",
    "/etc/profiles/per-user/yovick/share/applications",
    os.path.join(HOME, ".local/share/applications"),
]


def norm(s):
    return re.sub(r"[^a-z0-9]", "", s.lower())


def installed_tokens():
    tokens = set()
    for d in BIN_DIRS:
        if os.path.isdir(d):
            tokens.update(f.lower() for f in os.listdir(d))
    for d in DESKTOP_DIRS:
        for p in glob.glob(os.path.join(d, "*.desktop")):
            tokens.add(os.path.basename(p).lower())
            try:
                for line in open(p, errors="ignore"):
                    if line.startswith(("Name=", "Exec=", "Categories=", "X-KDE-")):
                        tokens.add(line.strip().lower())
            except OSError:
                pass
    return {norm(t) for t in tokens if len(norm(t)) >= 3}


def du(path):
    try:
        return subprocess.check_output(["du", "-sh", path], text=True).split()[0]
    except subprocess.CalledProcessError:
        return "?"


def audit_dirs(tokens):
    for base in [".config", ".local/share", ".cache", ".local/state", "opt"]:
        root = os.path.join(HOME, base)
        if not os.path.isdir(root):
            continue
        print(f"\n## {base}")
        for entry in sorted(os.listdir(root)):
            full = os.path.join(root, entry)
            if not os.path.isdir(full):
                continue
            n = norm(entry)
            hit = any(n and (n in t or t in n) for t in tokens)
            print(f"{'OK  ' if hit else '????'} {du(full):>6} {full}")


def audit_backups():
    print("\n## .bak / .old / .orig / *~ (fuera de .git y .cache)")
    found = 0
    for root, dirs, files in os.walk(HOME):
        dirs[:] = [
            d for d in dirs
            if d not in (".git", ".cache", ".cargo", ".rustup", ".npm", "Steam", "opencode", "node_modules", "comfyui")
        ]
        for f in files:
            if f == "LOG.old":
                continue
            if f.endswith((".bak", ".old", ".orig", "~")):
                print(os.path.join(root, f))
                found += 1
    if not found:
        print("ninguno")


def audit_vendor():
    print("\n## restos por nombre de vendor")
    terms = (
        "vivado", "xilinx", "packettracer", "packet_tracer", "gnuradio",
        "ghdl", "gtkwave", "amdgpu_top", "cisco",
    )
    pat = re.compile(r"(?<![a-z0-9])(" + "|".join(terms) + r")(?![a-z0-9])", re.I)
    # Los proyectos y el vault son archivos personales: no son restos de apps.
    skip = {
        ".git", ".cache", ".cargo", ".rustup", ".npm", "Sync", "Steam",
        "opencode", "nvim", "node_modules", "Cyberdeck", "workspaces", "repos", "comfyui",
    }
    found = 0
    for root, dirs, files in os.walk(HOME):
        dirs[:] = [d for d in dirs if d not in skip]
        for name in dirs + files:
            if pat.search(name):
                print(os.path.join(root, name))
                found += 1
    if not found:
        print("ninguno")


def audit_desktop():
    print("\n## .desktop muertos en ~/.local/share/applications")
    found = 0
    for p in glob.glob(os.path.join(HOME, ".local/share/applications/*.desktop")):
        exec_line = ""
        try:
            for line in open(p, errors="ignore"):
                if line.startswith("Exec="):
                    exec_line = line.split("=", 1)[1].strip()
                    break
        except OSError:
            continue
        exe = re.sub(r" %[fFuUdDnNickvm]", "", exec_line).split()[0] if exec_line else ""
        if exe and not os.path.isabs(exe) and not shutil_which(exe):
            print(f"{p} -> {exe}")
            found += 1
        elif exe and os.path.isabs(exe) and not os.access(exe, os.X_OK):
            print(f"{p} -> {exe}")
            found += 1
    if not found:
        print("ninguno")


def shutil_which(cmd):
    import shutil
    return shutil.which(cmd)


def audit_mime():
    print("\n## IDs de MIME que apuntan a .desktop inexistentes")
    ids = set()
    for d in DESKTOP_DIRS:
        for p in glob.glob(os.path.join(d, "*.desktop")):
            ids.add(os.path.basename(p))
    path = os.path.join(HOME, ".config/mimeapps.list")
    found = 0
    if os.path.exists(path):
        for line in open(path, errors="ignore"):
            line = line.strip()
            if "=" not in line or line.startswith("#"):
                continue
            for value in line.split("=", 1)[1].split(";"):
                if value and value not in ids:
                    print(value)
                    found += 1
    if not found:
        print("ninguno")


def main():
    tokens = installed_tokens()
    audit_dirs(tokens)
    audit_backups()
    audit_vendor()
    audit_desktop()
    audit_mime()


if __name__ == "__main__":
    main()
