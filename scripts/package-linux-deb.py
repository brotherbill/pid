#!/usr/bin/env python3
import argparse
import json
import os
from pathlib import Path
import re
import shutil
import struct
import subprocess
import sys
import tempfile


ROOT = Path(__file__).resolve().parents[1]
ICON = ROOT / "app" / "windows" / "runner" / "resources" / "app_icon.ico"
REQUIRED = (
    "pid",
    "lib/libapp.so",
    "lib/libflutter_linux_gtk.so",
    "data/icudtl.dat",
    "data/flutter_assets/FontManifest.json",
    "data/flutter_assets/version.json",
)
FORBIDDEN_NAMES = {
    ".git",
    ".ssh",
    ".aws",
    ".config",
    ".env",
    ".netrc",
    ".pid-project.json",
    ".pid-custom-lesson.json",
    "credentials",
    "credentials.json",
    "id_rsa",
    "id_ed25519",
    "settings.json",
    "chapter",
    "dev",
}


class PackageError(Exception):
    pass


def command(*args, cwd=None):
    result = subprocess.run(args, cwd=cwd, text=True, capture_output=True)
    if result.returncode:
        raise PackageError(
            f"{args[0]} failed (exit {result.returncode}):\n{result.stderr}"
        )
    if result.stderr:
        print(result.stderr, file=sys.stderr, end="")
    return result.stdout.strip()


def validate_bundle(bundle):
    if not bundle.is_dir():
        raise PackageError(f"Bundle directory is missing: {bundle}")
    unexpected = [
        path.name
        for path in bundle.iterdir()
        if path.name not in {"pid", "lib", "data"}
    ]
    if unexpected:
        raise PackageError(f"Unexpected bundle entry: {', '.join(sorted(unexpected))}")
    for relative in REQUIRED:
        if not (bundle / relative).is_file():
            raise PackageError(f"Required bundle file is missing: {relative}")
    if not os.access(bundle / "pid", os.X_OK):
        raise PackageError("The bundled PiD executable is not executable.")

    forbidden_paths = [
        os.fsencode(str(Path.home())),
        os.fsencode(str(Path(tempfile.gettempdir()) / "pid-linux-build-")),
    ]
    for path in bundle.rglob("*"):
        if (
            path.is_symlink()
            or path.name in FORBIDDEN_NAMES
            or path.suffix.lower() in {".pem", ".key", ".p12", ".pfx", ".kdbx"}
        ):
            raise PackageError(f"Unsafe bundle entry: {path.relative_to(bundle)}")
        if not path.is_file() and not path.is_dir():
            raise PackageError(f"Unsupported bundle entry: {path.relative_to(bundle)}")
        if path.is_file():
            content = path.read_bytes()
            if any(
                value not in (b"", b"/") and value in content
                for value in forbidden_paths
            ):
                raise PackageError(
                    f"Bundle contains a builder-specific path: {path.relative_to(bundle)}"
                )

    version_file = bundle / "data/flutter_assets/version.json"
    try:
        identity = json.loads(version_file.read_text(encoding="utf-8"))
        version = identity["version"]
        build = identity["build_number"]
    except (OSError, ValueError, KeyError, TypeError) as error:
        raise PackageError(f"Invalid Flutter version metadata: {error}") from error
    if (
        identity.get("app_name") != "pid"
        or identity.get("package_name") != "pid"
        or not isinstance(version, str)
        or not re.fullmatch(r"[0-9]+(?:\.[0-9]+){2}", version)
        or not isinstance(build, str)
        or not re.fullmatch(r"[1-9][0-9]*", build)
    ):
        raise PackageError("Invalid PiD version or build number in bundle.")
    return f"{version}+{build}"


def extract_icon():
    data = ICON.read_bytes()
    if len(data) < 6 or struct.unpack_from("<HH", data) != (0, 1):
        raise PackageError("The existing PiD application icon is invalid.")
    count = struct.unpack_from("<H", data, 4)[0]
    for index in range(count):
        start = 6 + index * 16
        if start + 16 > len(data):
            raise PackageError("The existing PiD application icon is truncated.")
        width, height = data[start] or 256, data[start + 1] or 256
        size, offset = struct.unpack_from("<II", data, start + 8)
        image = data[offset : offset + size]
        if width == height == 256 and len(image) == size and image.startswith(
            b"\x89PNG\r\n\x1a\n"
        ):
            return image
    raise PackageError("The PiD icon does not contain a 256x256 PNG.")


def dependencies(workspace, stage):
    bundle = stage / "opt/pid"
    elf_files = []
    for path in sorted(bundle.rglob("*")):
        if path.is_file():
            with path.open("rb") as source:
                if source.read(4) == b"\x7fELF":
                    elf_files.append(path)
    if not elf_files:
        raise PackageError("The bundle contains no ELF executables or libraries.")

    output = command(
        "dpkg-shlibdeps",
        "-O",
        f"-S{stage}",
        f"-l{bundle / 'lib'}",
        *(f"-e{path}" for path in elf_files),
        cwd=workspace,
    )
    prefix = "shlibs:Depends="
    for line in output.splitlines():
        if line.startswith(prefix) and line[len(prefix) :].strip():
            return line[len(prefix) :].strip()
    raise PackageError("dpkg-shlibdeps did not produce runtime dependencies.")


def build(bundle, output):
    version = validate_bundle(bundle)
    architecture = command("dpkg", "--print-architecture")
    if architecture != "amd64":
        raise PackageError(f"Unsupported build architecture: {architecture}")
    for binary in (
        bundle / "pid",
        bundle / "lib/libflutter_linux_gtk.so",
        bundle / "lib/libapp.so",
    ):
        with binary.open("rb") as source:
            header = source.read(20)
        if (
            len(header) < 20
            or header[:6] != b"\x7fELF\x02\x01"
            or struct.unpack_from("<H", header, 18)[0] != 62
        ):
            raise PackageError(f"Expected an x86-64 ELF file: {binary}")
    if not output.is_dir():
        raise PackageError(f"Output directory does not exist: {output}")
    destination = output / f"pid_{version}_{architecture}.deb"
    if destination.exists() or destination.is_symlink():
        raise PackageError(f"Package already exists: {destination}")

    with tempfile.TemporaryDirectory(prefix="pid-deb-stage-") as directory:
        workspace = Path(directory)
        stage = workspace / "debian/pid"
        app = stage / "opt/pid"
        app.parent.mkdir(parents=True)
        shutil.copytree(bundle, app)
        for path in stage.rglob("*"):
            if path.is_dir():
                path.chmod(0o755)
            elif path.is_file():
                path.chmod(0o755 if path.stat().st_mode & 0o111 else 0o644)

        launcher = stage / "usr/bin/pid"
        launcher.parent.mkdir(parents=True)
        launcher.write_text(
            "#!/bin/sh\nset -eu\ncd /opt/pid\n"
            "export PID_WORKSPACE_MODE=installed\nexec /opt/pid/pid \"$@\"\n",
            encoding="utf-8",
        )
        launcher.chmod(0o755)
        desktop = stage / "usr/share/applications/pid.desktop"
        desktop.parent.mkdir(parents=True)
        desktop.write_text(
            "[Desktop Entry]\nType=Application\nName=PiD\n"
            "Comment=Programming in D\nExec=/usr/bin/pid\nPath=/opt/pid\n"
            "Icon=pid\nTerminal=false\nCategories=Development;Education;\n",
            encoding="utf-8",
        )
        icon = stage / "usr/share/icons/hicolor/256x256/apps/pid.png"
        icon.parent.mkdir(parents=True)
        icon.write_bytes(extract_icon())

        debian = workspace / "debian"
        (debian / "control").write_text(
            "Source: pid\nSection: devel\nPriority: optional\n"
            "Maintainer: PiD Project <noreply@github.com>\n\n"
            "Package: pid\nArchitecture: any\nDescription: Programming in D\n",
            encoding="utf-8",
        )
        depends = dependencies(workspace, stage)
        control = stage / "DEBIAN"
        control.mkdir()
        (control / "control").write_text(
            f"Package: pid\nVersion: {version}\nArchitecture: {architecture}\n"
            "Section: devel\nPriority: optional\n"
            "Maintainer: PiD Project <noreply@github.com>\n"
            f"Depends: {depends}\n"
            "Description: PiD Programming in D\n"
            " A desktop application for managing Programming in D lessons.\n",
            encoding="utf-8",
        )
        stage.chmod(0o755)
        for path in stage.rglob("*"):
            if path.is_dir():
                path.chmod(0o755)
            elif path.is_file():
                path.chmod(0o755 if path.stat().st_mode & 0o111 else 0o644)
        archive = workspace / "pid.deb"
        command(
            "dpkg-deb", "--build", "--root-owner-group", str(stage), str(archive)
        )
        created = False
        try:
            with archive.open("rb") as source:
                with destination.open("xb") as target:
                    created = True
                    shutil.copyfileobj(source, target)
            destination.chmod(0o644)
        except FileExistsError as error:
            raise PackageError(f"Package already exists: {destination}") from error
        except OSError:
            if created:
                destination.unlink()
            raise
    return destination


def main():
    parser = argparse.ArgumentParser(description="Package a PiD Linux release bundle.")
    parser.add_argument("--bundle", type=Path, required=True)
    parser.add_argument("--output-dir", type=Path, required=True)
    args = parser.parse_args()
    try:
        result = build(args.bundle.resolve(), args.output_dir.resolve())
    except (OSError, PackageError, subprocess.SubprocessError) as error:
        print(f"Packaging failed: {error}", file=sys.stderr)
        return 1
    print(f"Package: {result}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
