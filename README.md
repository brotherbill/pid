# PiD

PiD is a Windows desktop application for Programming in D. It discovers the
authoritative lesson tree, creates one persistent working copy for a lesson,
and opens the selected copy in VS Code with D compiler and debug configuration.
On Linux, this version also discovers the required tools, persists user
settings, and performs conservative process activity checks. Linux task and
debugger configuration is not generated.

## Repository layout

- `flutter/` - reserved for Flutter-specific repository assets.
- `app/` - the single Flutter/Dart Windows application.
- `chapter/` - authoritative PiD lessons. PiD never writes learner changes here.
- `chapter/cNN/` - a chapter container such as `chapter/c01/` or
  `chapter/c02/`.
- `chapter/c01/c01_p001_a_hello_world/` - the canonical Hello World lesson.
- `dev/` - definitive learner sandboxes and named variants. Its learner
  contents are ignored by Git.
- `README.md` - build, run, debugging, and troubleshooting instructions.

A chapter container is named `cCC`, where `CC` is the two-digit chapter number.
Its exercise directories use `cCC_pPPP_L_title`, where `PPP` is the page
number and `L` is the project letter. PiD discovers exercises within the
selected `chapter/cCC/` directory; there is no lesson catalog to maintain.
Chapter-level `doc/` and `misc/` directories are optional, are not exercises,
and are currently ignored during exercise discovery. Missing `doc/` or
`misc/` is normal; PiD does not currently display chapter documentation.
Each exercise contains `src/app.d` with `main()`. Exercises retain the Start/End
sentinels supplied by their authoritative source when present.

## Windows prerequisites

Install these on Windows:

1. Flutter 3.50.3 stable and its bundled Dart 3.14.3 SDK.
2. Visual Studio 2026 (or supported Visual Studio Build Tools) with
   **Desktop development with C++** and a Windows 10/11 SDK. Flutter uses this
   toolchain to produce the Windows application.
3. DMD 2 for Windows. `dmd` must be available on `PATH`.
4. VS Code, with the `code` command available on `PATH`.
5. The VS Code extensions:
   - `ms-vscode.cpptools` for the Windows native debugger (`cppvsdbg`).
   - `webfreak.code-d` for D language support.

The version combinations tested for this implementation were Flutter 3.50.3,
Dart 3.14.3, DMD 2, VS Code 1.150, `ms-vscode.cpptools` 1.34.4, and
`webfreak.code-d` 0.23.2.

## Linux prerequisite discovery

PiD discovers the exact `code`, `dmd`, and `gdb` commands from `PATH` on Linux.
Each command must be a regular executable file (an executable symlink is also
accepted), and `PATH` directories are searched in their existing order. VS Code
must have the same `ms-vscode.cpptools` and `webfreak.code-d` extensions used on
Windows. GDB is a Linux prerequisite but is not required on Windows.

Linux settings use `$XDG_CONFIG_HOME/PiD/settings.json` when
`XDG_CONFIG_HOME` is an absolute path. If it is unset, empty, or relative, PiD
uses `$HOME/.config/PiD/settings.json`. Missing or unusable home configuration
paths are reported rather than silently redirected to temporary storage.
Windows continues to use `%LOCALAPPDATA%\PiD\settings.json`.

Linux `.vscode/tasks.json` and `.vscode/launch.json` are not generated.

### Install the tested Flutter SDK

In PowerShell:

```powershell
$FlutterZip = "$env:TEMP\flutter_windows_3.50.3-stable.zip"
Invoke-WebRequest `
  -Uri "https://storage.googleapis.com/flutter_infra_release/releases/stable/windows/flutter_windows_3.50.3-stable.zip" `
  -OutFile $FlutterZip
Expand-Archive -Path $FlutterZip -DestinationPath "C:\src"
$env:Path = "C:\src\flutter\bin;$env:Path"
flutter --version
flutter doctor -v
```

Add `C:\src\flutter\bin` to the persistent user `PATH` if desired. Install the
desktop C++ toolchain reported by `flutter doctor -v` before building.

Install the official DMD 2 Windows distribution from
<https://dlang.org/download.html>, then add its `windows\bin64` directory to
`PATH`. Install the required VS Code extensions and verify every tool:

```powershell
code --install-extension ms-vscode.cpptools
code --install-extension webfreak.code-d
dmd
code --version
code --list-extensions
flutter doctor -v
```

## Obtain dependencies

From PowerShell:

```powershell
Set-Location C:\dev\repos\pid\app
flutter pub get
```

## Build the Windows application

```powershell
Set-Location C:\dev\repos\pid\app
flutter pub get
Set-Location ..
dart app/tool/build.dart windows release
```

The build wrapper allocates from the tracked `.pid-build-number` counter at
the repository root. Its initial value is `0`. Run these commands from the
repository root:

```text
dart app/tool/build.dart windows development
dart app/tool/build.dart windows release
dart app/tool/build.dart linux development
dart app/tool/build.dart linux release
```

Each wrapper invocation persists the next build number before running
`flutter build`, captures one local timestamp, and embeds both values into the
Flutter application. Failed and interrupted builds consume their allocations.
Development builds permit dirty worktrees. The wrapper never stages, commits,
pushes, resets, cleans, or tags repository content. Direct `flutter build`
commands bypass authoritative numbering.

Linux provisioning happens before allocation in a dedicated system-temporary
workspace. The wrapper generates standard Flutter Linux scaffolding, overlays
the current working `app/` source, preserves that workspace, and prints the
allocated identity, workspace, and executable path. No generated Linux
scaffolding or Linux build output is written into this repository.

## Launch the application

Launch the release build:

```powershell
Set-Location C:\dev\repos\pid\app
& .\build\windows\x64\runner\Release\pid.exe
```

For iterative development, run:

```powershell
Set-Location C:\dev\repos\pid\app
flutter run -d windows
```

By default, PiD uses the current user's `~/dev/repos/pid` repository on
Linux, or `%USERPROFILE%\dev\repos\pid` on Windows. The current directory and
executable location do not change this selection.

The Linux system-package launcher sets `PID_WORKSPACE_MODE=installed`. This
selects the current user's `~/dev/pid`
checkout instead. An unset `PID_WORKSPACE_MODE`, or the explicit value
`development`, selects the existing development location. Any other value is
an error. The signal takes precedence over build configuration and executable
location; neither mode falls back to the other.

Installed mode requires an absolute, existing `HOME` and a checkout containing
`.git`, `app/pubspec.yaml`, `chapter/`, and `dev/`. It rejects symbolic links
at those workspace locations. Validation checks structure, not Git history or
remote identity. PiD neither clones nor repairs a checkout. If `~/dev/pid`
does not exist, create it yourself:

```sh
mkdir -p "$HOME/dev" &&
git clone https://github.com/brotherbill/pid.git "$HOME/dev/pid"
```

If that path already exists but is incomplete, preserve it and resolve the
problem manually rather than cloning over it.

### Build a Debian package

On an amd64 Ubuntu build host with the Flutter Linux toolchain, Python 3,
`dpkg-deb`, and `dpkg-shlibdeps` installed, build the release from the
repository root:

```sh
CMAKE_BUILD_PARALLEL_LEVEL=2 dart app/tool/build.dart linux release
BUNDLE='/absolute/path/to/printed-build-workspace/build/linux/x64/release/bundle'
OUTPUT='/absolute/path/to/existing-output-directory'
python3 scripts/package-linux-deb.py \
  --bundle "$BUNDLE" --output-dir "$OUTPUT"
```

Replace the placeholders with the paths printed by the build and your chosen
output directory. The first command allocates a build number; packaging an
existing bundle does not. The package version comes from the bundle's Flutter
version and build number. Packaging refuses to overwrite an existing archive.
The package installs application files under `/opt/pid` and does not create,
modify, or remove user repositories, projects, or settings. The user must
provide the checkout described above. Package dependencies are derived from
the build host, so build on a compatible target distribution.

## Select and open a lesson

1. Enter a chapter number from `00` through `90`, then move focus away
   from the chapter field. The selected chapter loads and is stored in
   `%LOCALAPPDATA%\PiD\settings.json`. Click **Refresh Chapter** to explicitly
   reload the chapter currently entered in the field.
2. Choose a lesson. Lessons are ordered by numeric page and then by project
   letter, beginning with `a`.
3. Optionally filter lessons. Spaces and underscores are equivalent word
   boundaries, so `hello_world` and `hello world` both find Hello World.
4. Choose the Original variant or one of the lesson's named variants.
5. Click **Open in VS Code**. PiD regenerates the project's `.vscode` files,
   opens a new VS Code window, opens the folder, and navigates to `src\app.d`.

An absent or empty chapter is valid. PiD displays a selectable message such as
`No lessons in Chapter 90.` instead of crashing. The list is filesystem-backed
and supports more than 60 lessons without a catalog.

## Original projects and named variants

Selecting a lesson for the first time copies all authoritative lesson files
to `dev\<lesson-directory-name>`. This is that lesson's protected Original
variant. Later selections reopen the existing directory and never silently
reset it, so learner edits survive. Files in `chapter/` remain read-only from
PiD's perspective.

**New Variant** copies the currently selected variant and keeps the copy under
the same logical lesson. Developers enter a descriptive name; PiD assigns an
Excel-style prefix (`A` through `Z`, then `AA` through `ZZ`) independently for
each lesson. The generated full name is limited to 40 characters, and each
lesson supports up to 702 user-defined variants. Repeated descriptive names
are allowed because their generated full names differ. Deleted prefixes are
not reused, and an occupied full name blocks creation rather than being
silently skipped. Descriptions use ASCII letters, digits, and underscores;
they begin with a letter, end with a letter or digit, and cannot be
`Original` (case-insensitively). Original cannot be renamed or deleted, while
named variants can be renamed or deleted without affecting siblings.

All variants appear in the lesson's right pane and can be opened independently.

## Open Original

Close VS Code and any running program or debugger for the project before
opening Original. With Original selected, click **Open in VS Code**. PiD
silently refreshes the sandbox from the current local `chapter/` contents
before launch; there is no restoration confirmation.

PiD checks activity before staging and immediately before publication. Active
or Unknown activity rejects the refresh without publishing changes. On Linux,
the activity check uses `/proc` evidence; unrelated workspace matches or
missing process evidence do not prove inactivity.

PiD copies and validates the authoritative lesson in a staging directory,
preserves the Original identity metadata, and generates VS Code configuration
before publication. It then renames the existing sandbox to a recovery
directory and publishes the staged replacement. A staging or publication
failure preserves the previous sandbox, and PiD does not launch VS Code. If
rollback itself cannot be proven, PiD reports the recovery location and does
not claim the sandbox is unchanged.

A successful refresh replaces stale lesson content, leaves named variants
and My Lessons untouched, and opens the refreshed Original in a new VS Code
window. No VS Code or debugger process is terminated.

## Preserved and regenerated files

When copying a named variant, PiD preserves files that cannot be
reconstructed reliably:

- D source files.
- Learner-authored documentation.
- Learner-created resources.
- `.pid-project.json` project identity, origin, kind, and creation timestamp.

The saved-project copy step omits disposable/generated files:

- Executables (`.exe`).
- D objects (`.obj` and `.o`).
- Debug databases (`.pdb` and incremental `.ilk` state).
- VS Code `.vscode/` configuration.
- `build/` output.

For each launch, PiD regenerates `.vscode\tasks.json` and
`.vscode\launch.json` using that project's actual directory name and the
detected DMD path. The build task compiles:

```text
dmd -g -debug -of=${workspaceFolder}\<project-name>.exe ${workspaceFolder}\src\app.d
```

On Windows, DMD `-g` emits an executable and a PDB. The launch configuration
uses the VS Code C/C++ extension's native Windows `cppvsdbg` adapter, with
the generated task as `preLaunchTask`. The executable, object, PDB, and
incremental linker state are local disposable outputs and are ignored rather
than committed.

## F5, F10, and breakpoints

In the new VS Code window:

1. Wait for the D and C/C++ extensions to activate.
2. Open `src\app.d` (PiD requests this automatically).
3. Click in the editor gutter to set a red breakpoint on the
   `writeln("Hello, World!");` line or another executable D statement.
4. Press **F5**. The generated pre-launch task runs DMD with debug symbols.
5. Press **F10** to step over a statement when the program is paused.
6. Use **F5** again to continue and let the program finish.

The automated suite verifies the generated task and `cppvsdbg` launch JSON. It
does not automate keystrokes inside a VS Code debugger. Because VS Code
debugger behavior also depends on the local extension and Windows debugger
installation, perform the human end-to-end check below before reporting
breakpoint or F10 support as verified.

### Required human end-to-end debugger check

1. Build and launch PiD with the commands above.
2. Open Chapter `01`, then the Hello World lesson.
3. Click **Open in VS Code**.
4. Set a breakpoint on the `writeln` source line in `src\app.d`.
5. Press **F5** and confirm execution stops at that D source line.
6. Press **F10** and confirm the active source line advances.
7. Press **F5** and confirm `Hello, World!` appears, followed by normal exit.
8. Close that window, edit `src\app.d`, reopen the project from PiD, and confirm
   the edit remains.

## Tests and analysis

```powershell
Set-Location C:\dev\repos\pid\app
flutter test --reporter expanded
flutter analyze
```

The focused tests cover chapter discovery/persistence, absent and empty
chapters, 70-lesson discovery, filtering and ordering, first sandbox creation,
preservation of an existing sandbox, named variant cloning/rename/delete,
duplicate rejection, variant discovery, generated configuration, filesystem/process failure
handling, and atomic original restoration with activity-state protection.

## Troubleshooting

- **`flutter` is not recognized:** install Flutter and add its `bin` directory
  to `PATH`, then open a new terminal and run `flutter doctor -v`.
- **Windows build toolchain is missing:** run `flutter doctor -v` and install
  the Visual Studio Desktop development with C++ workload plus a Windows SDK.
- **`dmd` is missing:** install DMD 2 and add `windows\bin64` to `PATH`. PiD
  disables **Open in VS Code** until DMD is detectable.
- **`code` is missing:** from VS Code's Command Palette, install the
  Shell Command, or add the VS Code `bin` directory to `PATH`.
- **Debugger or D extension is missing:** run the two
  `code --install-extension` commands above, then click PiD's refresh button.
- **F5 cannot find the program:** check the task output for the DMD command.
  Generated configuration is project-specific and is rewritten on each PiD
  launch.
- **A breakpoint is unbound or F10 does not work:** ensure the PDB and EXE were
  built together by the generated pre-launch task, then run the human E2E
  procedure. Do not rely on JSON generation alone.
- **A project cannot be opened:** all PiD errors are selectable. Select and
  copy the message, verify the reported path/tool, and resolve the underlying
  filesystem or process error.
- **Repository root is not found:** keep the compiled app under
  `C:\dev\repos\pid` and preserve the sibling `app/`, `chapter/`, and `dev/`
  directories.

