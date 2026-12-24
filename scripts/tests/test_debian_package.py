import io
import json
import os
from pathlib import Path
import shutil
import stat
import struct
import subprocess
import tarfile
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[2]
BUILDER = ROOT / "scripts" / "package-linux-deb.py"
ICON = ROOT / "app" / "windows" / "runner" / "resources" / "app_icon.ico"


def run(*args, **kwargs):
    return subprocess.run(args, text=True, capture_output=True, **kwargs)


class DebianPackageTest(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix="pid-deb-test-")
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        self.bundle = self.root / "bundle"
        self.output = self.root / "output"
        self.output.mkdir()
        (self.bundle / "lib").mkdir(parents=True)
        assets = self.bundle / "data" / "flutter_assets"
        assets.mkdir(parents=True)
        (self.bundle / "data" / "icudtl.dat").write_bytes(b"icu")
        (assets / "FontManifest.json").write_text("[]", encoding="utf-8")
        (assets / "asset.bin").write_bytes(b"complete bundle marker")
        (assets / "version.json").write_text(
            json.dumps(
                {
                    "app_name": "pid",
                    "package_name": "pid",
                    "version": "1.2.3",
                    "build_number": "17",
                }
            ),
            encoding="utf-8",
        )
        source = self.root / "fixture.c"
        source.write_text(
            "#include <gtk/gtk.h>\n"
            "int flutter_fixture(void) { return gtk_get_major_version(); }\n",
            encoding="utf-8",
        )
        flags = subprocess.check_output(
            ["pkg-config", "--cflags", "--libs", "gtk+-3.0"], text=True
        ).split()
        subprocess.run(
            [
                "cc",
                "-shared",
                "-fPIC",
                "-Wl,-soname,libflutter_linux_gtk.so",
                str(source),
                "-o",
                str(self.bundle / "lib" / "libflutter_linux_gtk.so"),
                *flags,
            ],
            check=True,
        )
        shutil.copyfile(
            self.bundle / "lib" / "libflutter_linux_gtk.so",
            self.bundle / "lib" / "libapp.so",
        )
        source.write_text(
            "extern int flutter_fixture(void);\n"
            "int main(void) { return flutter_fixture() == 0; }\n",
            encoding="utf-8",
        )
        subprocess.run(
            [
                "cc",
                str(source),
                "-L" + str(self.bundle / "lib"),
                "-lflutter_linux_gtk",
                "-Wl,-rpath,$ORIGIN/lib",
                "-o",
                str(self.bundle / "pid"),
            ],
            check=True,
        )

    def build(self):
        return run(
            "python3",
            str(BUILDER),
            "--bundle",
            str(self.bundle),
            "--output-dir",
            str(self.output),
        )

    def package(self):
        result = self.build()
        self.assertEqual(result.returncode, 0, result.stderr)
        packages = list(self.output.glob("*.deb"))
        self.assertEqual(len(packages), 1)
        return packages[0]

    def extract(self, package):
        payload = self.root / "payload"
        control = self.root / "control"
        subprocess.run(["dpkg-deb", "-x", str(package), str(payload)], check=True)
        subprocess.run(["dpkg-deb", "-e", str(package), str(control)], check=True)
        return payload, control

    def test_control_version_architecture_and_dependencies(self):
        package = self.package()
        fields = subprocess.check_output(
            [
                "dpkg-deb",
                "-f",
                str(package),
                "Package",
                "Version",
                "Architecture",
                "Depends",
            ],
            text=True,
        )
        architecture = subprocess.check_output(
            ["dpkg", "--print-architecture"], text=True
        ).strip()
        self.assertIn("Package: pid\n", fields)
        self.assertIn("Version: 1.2.3+17\n", fields)
        self.assertIn(f"Architecture: {architecture}\n", fields)
        self.assertIn("libc6", fields)
        self.assertIn("libgtk-3-0", fields)
        self.assertEqual(package.name, f"pid_1.2.3+17_{architecture}.deb")

    def test_complete_bundle_and_system_permissions(self):
        package = self.package()
        payload, control = self.extract(package)
        installed = payload / "opt" / "pid"
        for source in self.bundle.rglob("*"):
            if source.is_file():
                target = installed / source.relative_to(self.bundle)
                self.assertEqual(target.read_bytes(), source.read_bytes())
        self.assertEqual(stat.S_IMODE((installed / "pid").stat().st_mode), 0o755)
        self.assertEqual(
            stat.S_IMODE((payload / "usr" / "bin" / "pid").stat().st_mode),
            0o755,
        )
        listing = subprocess.check_output(["dpkg-deb", "-c", str(package)], text=True)
        self.assertTrue(all("root/root" in line for line in listing.splitlines()))
        self.assertNotIn("/home/bb", listing)
        self.assertNotIn("/.git/", listing)
        self.assertNotIn("/dev/", listing)
        self.assertNotIn("/.ssh/", listing)
        for script in ("preinst", "postinst", "prerm", "postrm"):
            self.assertFalse((control / script).exists())

    def test_launcher_desktop_and_icon(self):
        payload, _ = self.extract(self.package())
        launcher = payload / "usr" / "bin" / "pid"
        script = launcher.read_text(encoding="utf-8")
        self.assertIn("PID_WORKSPACE_MODE=installed", script)
        self.assertIn("/opt/pid", script)
        self.assertNotIn("/home/bb", script)
        self.assertNotIn("pid-linux-build-", script)
        subprocess.run(["sh", "-n", str(launcher)], check=True)
        desktop = payload / "usr" / "share" / "applications" / "pid.desktop"
        data = desktop.read_text(encoding="utf-8")
        for line in ("Name=PiD", "Exec=/usr/bin/pid", "Icon=pid", "Path=/opt/pid"):
            self.assertIn(line, data)
        subprocess.run(["desktop-file-validate", str(desktop)], check=True)

        icon = ICON.read_bytes()
        size, offset = struct.unpack_from("<II", icon, 14)
        self.assertEqual(
            (payload / "usr" / "share" / "icons" / "hicolor" / "256x256" /
             "apps" / "pid.png").read_bytes(),
            icon[offset : offset + size],
        )

        spy = payload / "opt" / "pid" / "pid"
        spy.write_text(
            "#!/bin/sh\nprintf '%s\\n%s\\n%s\\n' \"$PID_WORKSPACE_MODE\" "
            '"$PWD" "$*" > "$PID_TEST_RESULT"\n',
            encoding="utf-8",
        )
        spy.chmod(0o755)
        simulated = self.root / "launcher"
        simulated.write_text(
            script.replace("/opt/pid", str(payload / "opt" / "pid")),
            encoding="utf-8",
        )
        result_file = self.root / "result"
        result = run(
            "sh",
            str(simulated),
            "first arg",
            "second",
            cwd=self.root,
            env={**os.environ, "PID_WORKSPACE_MODE": "development",
                 "PID_TEST_RESULT": str(result_file)},
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(
            result_file.read_text().splitlines(),
            ["installed", str(payload / "opt" / "pid"), "first arg second"],
        )

    def test_existing_package_is_not_overwritten(self):
        package = self.package()
        before = package.read_bytes()
        again = self.build()
        self.assertNotEqual(again.returncode, 0)
        self.assertIn("exist", again.stderr.lower())
        self.assertEqual(package.read_bytes(), before)

    def test_rejects_user_data_and_missing_bundle_files(self):
        (self.bundle / ".git").mkdir()
        result = self.build()
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(list(self.output.glob("*.deb")), [])
        (self.bundle / ".git").rmdir()
        credential = self.bundle / "data" / "credentials.json"
        credential.write_text("private", encoding="utf-8")
        result = self.build()
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(list(self.output.glob("*.deb")), [])
        credential.unlink()
        (self.bundle / "lib" / "libapp.so").unlink()
        result = self.build()
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(list(self.output.glob("*.deb")), [])

    def test_rejects_builder_paths_and_symbolic_links(self):
        extra = self.bundle / "data" / "flutter_assets" / "extra"
        for value in (str(Path.home()), "/tmp/pid-linux-build-private"):
            extra.write_text(value, encoding="utf-8")
            result = self.build()
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("builder-specific path", result.stderr)
            self.assertEqual(list(self.output.glob("*.deb")), [])
        extra.unlink()
        extra.symlink_to(self.root)
        result = self.build()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Unsafe bundle entry", result.stderr)
        self.assertEqual(list(self.output.glob("*.deb")), [])

    def test_restrictive_umask_still_produces_readable_package(self):
        result = run(
            "python3",
            str(BUILDER),
            "--bundle",
            str(self.bundle),
            "--output-dir",
            str(self.output),
            preexec_fn=lambda: os.umask(0o077),
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        payload, control = self.extract(next(self.output.glob("*.deb")))
        for path in (payload / "opt", payload / "opt/pid",
                     payload / "usr", payload / "usr/share/applications"):
            self.assertEqual(stat.S_IMODE(path.stat().st_mode), 0o755)
        self.assertEqual(stat.S_IMODE((control / "control").stat().st_mode), 0o644)


@unittest.skipUnless(
    os.environ.get("PID_DEB_PACKAGE") and os.environ.get("PID_RELEASE_BUNDLE"),
    "Set PID_DEB_PACKAGE and PID_RELEASE_BUNDLE to inspect a release archive.",
)
class ReleaseArchiveTest(unittest.TestCase):
    def test_release_archive_matches_bundle_and_is_self_contained(self):
        package = Path(os.environ["PID_DEB_PACKAGE"])
        bundle = Path(os.environ["PID_RELEASE_BUNDLE"])
        contents = subprocess.check_output(
            ["dpkg-deb", "--fsys-tarfile", str(package)]
        )
        with tarfile.open(fileobj=io.BytesIO(contents)) as archive:
            members = archive.getmembers()
            files = {
                member.name: archive.extractfile(member).read()
                for member in members
                if member.isfile()
            }
        expected = {
            str(path.relative_to(bundle))
            for path in bundle.rglob("*")
            if path.is_file()
        }
        actual = {
            name.removeprefix("./opt/pid/")
            for name in files
            if name.startswith("./opt/pid/")
        }
        self.assertEqual(actual, expected)
        self.assertEqual(
            set(files) - {"./opt/pid/" + relative for relative in expected},
            {
                "./usr/bin/pid",
                "./usr/share/applications/pid.desktop",
                "./usr/share/icons/hicolor/256x256/apps/pid.png",
            },
        )
        for relative in expected:
            self.assertEqual(files["./opt/pid/" + relative], (bundle / relative).read_bytes())
        for member in members:
            self.assertEqual((member.uid, member.gid), (0, 0), member.name)
            mode = (
                0o755
                if member.isdir() or member.name in ("./opt/pid/pid", "./usr/bin/pid")
                else 0o644
            )
            self.assertEqual(member.mode, mode, member.name)
            self.assertFalse(member.issym() or member.islnk(), member.name)
            self.assertFalse(
                set(member.name.split("/")) & {".git", ".ssh", "chapter", "dev"}
            )
        for name, data in files.items():
            self.assertNotIn(os.fsencode(str(Path.home())), data, name)
            self.assertNotIn(b"/tmp/pid-linux-build-", data, name)
        control = subprocess.check_output(
            ["dpkg-deb", "--ctrl-tarfile", str(package)]
        )
        with tarfile.open(fileobj=io.BytesIO(control)) as archive:
            self.assertEqual(set(archive.getnames()), {".", "./control"})
        with tempfile.TemporaryDirectory(prefix="pid-deb-release-test-") as directory:
            subprocess.run(["dpkg-deb", "-x", str(package), directory], check=True)
            root = Path(directory)
            subprocess.run(
                ["desktop-file-validate", str(root / "usr/share/applications/pid.desktop")],
                check=True,
            )
            subprocess.run(["sh", "-n", str(root / "usr/bin/pid")], check=True)
            linked = subprocess.check_output(
                ["ldd", str(root / "opt/pid/pid")], text=True
            )
            self.assertNotIn("not found", linked)
            self.assertIn(str(root / "opt/pid/lib/libflutter_linux_gtk.so"), linked)


if __name__ == "__main__":
    unittest.main()
