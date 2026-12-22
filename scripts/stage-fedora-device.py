#!/usr/bin/env python3
"""Stage the device overlay exactly once as RPM-owned files."""
import pathlib, shutil, sys
src, dst, manifest = map(pathlib.Path, sys.argv[1:])
for path in sorted(src.rglob("*")):
    if not path.is_file() or path.is_symlink():
        continue
    rel = path.relative_to(src).as_posix()
    if rel.startswith("usr/share/alsa/") or rel.endswith("service.d/10-caihong-stop-timeout.conf"):
        continue
    if rel in {"etc/bluetooth/main.conf", "etc/xdg/kwinrc", "etc/xdg/bluedevilglobalrc", "etc/xdg/xdg-desktop-portal/kde-portals.conf"}:
        rel = "usr/share/caihong/defaults/" + rel
    for old, new in (
        ("etc/systemd/system/", "usr/lib/systemd/system/"),
        ("etc/systemd/user/", "usr/lib/systemd/user/"),
        ("etc/dbus-1/system.d/", "usr/share/dbus-1/system.d/"),
        ("etc/udev/", "usr/lib/udev/"),
        ("etc/modules-load.d/", "usr/lib/modules-load.d/"),
        ("etc/NetworkManager/conf.d/", "usr/lib/NetworkManager/conf.d/"),
    ):
        if rel.startswith(old):
            rel = new + rel[len(old):]
            break
    target = dst / rel
    if target.exists():
        raise SystemExit(f"duplicate destination: {rel}")
    target.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(path, target)
    if rel == "etc/caihong-pen.json":
        target.chmod(0o600)
# Include only actual files, with administrator-managed etc configuration.
manifest.write_text("".join(
    ("%config(noreplace) " if str(p.relative_to(dst)).startswith("etc/") else "")
    + "/" + p.relative_to(dst).as_posix() + "\n"
    for p in sorted(dst.rglob("*")) if p.is_file() or p.is_symlink()
))
