#!/usr/bin/env python3
"""Set the title and JPEG background of a Docker-based FineOPS login page."""
import argparse
import fcntl
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

MOUNT = "/usr/local/nginx/conf"
NGINX = "/usr/local/nginx/sbin/nginx"
VENDOR = "/com/fr/web/resources/dist/login.min.css"
TEMPLATE = """if ($request_uri ~ "^/ops/decision/file[?]path=/com/fr/web/resources/dist/login[.]min[.]css(&|$)") {
    rewrite ^ /__fineops_login_theme.css last;
}

location = /__fineops_login_theme.css {
    internal;
    default_type text/css;
    charset utf-8;
    expires -1;
    return 200 '@import url("/ops/decision/file?type=plain&parser=dynamic&path=/com/fr/web/resources/dist/login.min.css");
.dec-login-left-color .dec-font-weight-bold, .dec-login-left-color .dec-font-weight-bold * { font-size: 0 !important; }
.dec-login-left-color .dec-font-weight-bold::after { content: "Your site name"; color: white; font: 700 20px/1.25 Arial, sans-serif; }
.dec-login-img-background { background: linear-gradient(rgba(0,0,0,.22),rgba(0,0,0,.22)), url("/ops/branding/login-bg.jpg") center / cover no-repeat !important; }
.dec-login-img-background .dec-login-left-color { background: transparent !important; }
';
}

location = /ops/branding/login-bg.jpg {
    alias /usr/local/nginx/conf/branding/login-bg.jpg;
    default_type image/jpeg;
    expires -1;
}
"""
TITLE = re.compile(r'(\.dec-login-left-color\s+\.dec-font-weight-bold::after\s*\{\s*content:\s*)"[^"\n]*"')
PICTURE = re.compile(
    r'location\s+=\s+/ops/branding/([\w.-]+\.jpg)\s*\{\s*'
    r'alias\s+/usr/local/nginx/conf/branding/\1\s*;'
)


def branding_files(conf, title):
    server = conf / "server"
    matches = []
    for path in server.glob("*.conf"):
        text = path.read_text(encoding="utf-8")
        if VENDOR in text or "/ops/branding/" in text:
            matches.append((path, text))
    if len(matches) > 1:
        raise ValueError("Multiple branding rules found. Check " + ", ".join(str(p) for p, _ in matches))
    if matches:
        rule, config = matches[0]
    else:
        rule, config = server / "fineops_login_branding.conf", TEMPLATE
        if rule.exists():
            raise ValueError("Unrelated configuration already exists at " + str(rule))

    images = PICTURE.findall(config)
    if (len(images) != 1 or VENDOR not in config or len(TITLE.findall(config)) != 1
            or 'url("/ops/branding/' + images[0] + '")' not in config):
        raise ValueError(f"Cannot identify one title and one JPEG route in {rule}. See the manual setup in README.md.")

    # Hex escapes keep punctuation literal through both the Nginx and CSS parsers.
    escaped = "".join(c if c.isalnum() or c in " -_" else "\\\\" + format(ord(c), "x") + " " for c in title)
    config = TITLE.sub(lambda m: m[1] + '"' + escaped + '"', config)
    return rule, config.encode("utf-8"), conf / "branding" / images[0]


def atomic_copy(source, destination, restore=False, keep_permissions=False):
    fd, name = tempfile.mkstemp(prefix=".login-", dir=destination.parent)
    os.close(fd)
    try:
        if restore:
            subprocess.run(["cp", "-a", "--", str(source), name], check=True)
        else:
            if keep_permissions and destination.exists():
                subprocess.run(["cp", "-a", "--", str(destination), name], check=True)
                shutil.copyfile(source, name)
            else:
                shutil.copyfile(source, name)
                os.chmod(name, 0o644)
        os.replace(name, destination)
    finally:
        if os.path.exists(name):
            os.unlink(name)


def apply(args, conf, nginx):
    active = subprocess.check_output(nginx + ["-T"], encoding="utf-8")
    if not re.search(r"^\s*include\s+/usr/local/nginx/conf/server/\*\.conf\s*;", active, re.M):
        raise ValueError("The active Nginx configuration does not include server/*.conf at the expected path.")
    rule, content, image = branding_files(conf, args.text)
    if any(p.is_symlink() for p in (rule.parent, rule, image.parent, image)):
        raise ValueError("The branding destination contains a symbolic link. Inspect the paths before editing.")
    if not rule.parent.is_dir():
        raise ValueError("Missing server/ directory in the configuration mount.")
    if not image.parent.exists():
        image.parent.mkdir()
        image.parent.chmod(0o755)
    backup = Path(tempfile.mkdtemp(prefix=".login-branding-backup.", dir=conf))
    print(f"Rule: {rule}\nImage: {image}\nBackup: {backup}", flush=True)
    for path, saved in ((rule, "rule.conf"), (image, "login-bg.jpg")):
        if path.exists():
            subprocess.run(["cp", "-a", "--", str(path), str(backup / saved)], check=True)
    new_rule = backup / "new-rule.tmp"
    new_rule.write_bytes(content)
    changed = []
    try:
        if args.image.resolve() != image.resolve():
            atomic_copy(args.image, image)
            changed.append((image, "login-bg.jpg"))
        elif image.stat().st_mode & 0o444 != 0o444:
            os.chmod(image, image.stat().st_mode | 0o444)
            changed.append((image, "login-bg.jpg"))
        atomic_copy(new_rule, rule, keep_permissions=True)
        changed.append((rule, "rule.conf"))
        subprocess.run(nginx + ["-t"], check=True)
        subprocess.run(nginx + ["-s", "reload"], check=True)
    except (OSError, subprocess.CalledProcessError, KeyboardInterrupt):
        for path, saved in reversed(changed):
            if (backup / saved).exists():
                atomic_copy(backup / saved, path, restore=True)
            else:
                path.unlink()
        raise
    finally:
        new_rule.unlink()
    print("Reload requested. Open the sign-in page with the browser cache disabled.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--container", required=True, help="running FineOPS Nginx container name or ID")
    parser.add_argument("--text", required=True, help="visible login title")
    parser.add_argument("--image", required=True, type=Path, help="path to a JPEG on this Docker host")
    args = parser.parse_args()
    if not args.text.strip() or any(not c.isprintable() for c in args.text):
        parser.error("--text must be a non-empty, single-line printable title")
    if not args.image.is_file():
        parser.error("--image must name a regular JPEG file")
    with args.image.open("rb") as src:
        if src.read(3) != b"\xff\xd8\xff":
            parser.error("--image must contain JPEG data")
    docker = ["docker", "--host", "unix:///var/run/docker.sock"]
    info, = json.loads(subprocess.check_output(docker + ["inspect", "--type", "container", "--", args.container]))
    mounts = [m for m in info["Mounts"] if m["Destination"] == MOUNT and m["Type"] == "bind"]
    if not info["State"]["Running"] or len(mounts) != 1:
        parser.error(f"select a running Nginx container with a directory bind-mounted at {MOUNT}")
    conf = Path(mounts[0]["Source"])
    nginx = docker + ["exec", info["Id"], NGINX]
    fd = os.open(conf, os.O_RDONLY | os.O_DIRECTORY)
    try:
        fcntl.flock(fd, fcntl.LOCK_EX)
        apply(args, conf, nginx)
    finally:
        os.close(fd)


if __name__ == "__main__":
    try:
        main()
    except (ValueError, OSError, subprocess.CalledProcessError) as error:
        sys.exit(f"Branding failed: {error}")
