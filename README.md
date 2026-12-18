# PiD

PiD is a Windows desktop application for Programming in D. It discovers the
authoritative lesson tree, creates one persistent working copy for a lesson,
and opens the selected copy in VS Code with D compiler and debug configuration.

## Repository layout

- `flutter/` - reserved for Flutter-specific repository assets.
- `app/` - the single Flutter/Dart Windows application.
- `chapter/` - authoritative PiD lessons. PiD never writes learner changes here.
- `chapter/cNN/` - a chapter container such as `chapter/c01/` or
  `chapter/c02/`.
- `chapter/c01/c01_p001_a_hello_world/` - the canonical Hello World lesson.
- `dev/` - definitive learner sandboxes and independently saved sibling
  projects. Its learner contents are ignored by Git.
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
flutter build windows --release
```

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

The repository locator walks upward from both the current directory and the
running executable, and requires `app/`, `chapter/`, and `dev/` under one
repository root.

## Select and open a lesson

1. Enter a chapter number from `00` through `90`, then move focus away
   from the chapter field. The selected chapter loads and is stored in
   `%LOCALAPPDATA%\PiD\settings.json`. Click **Refresh Chapter** to explicitly
   reload the chapter currently entered in the field.
2. Choose a lesson. Lessons are ordered by numeric page and then by project
   letter, beginning with `a`.
3. Optionally filter lessons. Spaces and underscores are equivalent word
   boundaries, so `hello_world` and `hello world` both find Hello World.
4. Choose the definitive sandbox or a previously saved sibling.
5. Click **Open in VS Code**. PiD regenerates the project's `.vscode` files,
   opens a new VS Code window, opens the folder, and navigates to `src\app.d`.

An absent or empty chapter is valid. PiD displays a selectable message such as
`No lessons in Chapter 90.` instead of crashing. The list is filesystem-backed
and supports more than 60 lessons without a catalog.

## Sandboxes and saved siblings

Selecting a lesson for the first time copies all authoritative lesson files
to `dev\<lesson-directory-name>`. This is that lesson's single definitive
sandbox. Later selections reopen the existing directory and never silently
reset it, so learner edits survive. Files in `chapter/` remain read-only from
PiD's perspective.

**Save Project As...** copies the currently selected project to a separate
top-level directory under `dev/`. For example, `hello_world_2` is an
independent sibling associated with the same originating lesson. PiD creates
the new identity and UTC creation timestamp in `.pid-project.json`, preserves
the copied D source/documentation/resources, and leaves the definitive
sandbox unchanged. Existing names are compared case-insensitively and are
never overwritten. Publication is a same-volume directory rename only after
copying succeeds, and temporary directories are removed after failure.

Saved siblings appear in the project list for their originating lesson and
can be opened independently.

## Restore Original and open

Close VS Code and any running program or debugger for the project before
restoring it. With the definitive sandbox selected, click **Restore Original
& Open in VS Code**. PiD checks live Windows process activity; an Active or
Unknown state keeps the action disabled or rejects the operation.

The confirmation reads:

```text
Restore Original Lesson?

Changes to original lesson files will be permanently lost.
Unrelated learner-created files will be preserved.
Saved projects will not be affected.
```

Cancel is the default keyboard focus. Confirm with **Restore & Open** only
when the learner changes in the definitive sandbox are no longer needed.

PiD copies and validates the complete authoritative lesson into a staging
directory, preserves the original identity metadata, and generates VS Code
configuration before publication. It then renames the existing sandbox to a
recovery directory and publishes the staged replacement. A publication
failure rolls the previous sandbox back before PiD reports failure. If
rollback itself cannot be proven, PiD reports the recovery location and does
not claim the sandbox is unchanged.

Successful restoration replaces authoritative lesson paths in the definitive
sandbox, preserves unrelated learner-created files, leaves saved siblings
untouched, and opens the restored definitive project in a new VS Code window.
Cancel performs no filesystem changes, and no VS Code or debugger process is
terminated.

## Preserved and regenerated files

PiD preserves files that cannot be reconstructed reliably:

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
preservation of an existing sandbox, Save Project As, duplicate rejection,
sibling discovery, generated configuration, filesystem/process failure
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

