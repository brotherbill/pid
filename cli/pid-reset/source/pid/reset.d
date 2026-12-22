module pid.reset;

import std.conv : to;
import std.file :
    SpanMode,
    dirEntries,
    exists,
    isDir,
    isFile,
    isSymlink;
import std.path :
    absolutePath,
    baseName,
    buildNormalizedPath,
    buildPath,
    dirName,
    dirSeparator,
    relativePath;
import std.string : startsWith, toStringz;

version (linux)
{
    import core.sys.posix.fcntl :
        O_CLOEXEC,
        O_DIRECTORY,
        O_NOFOLLOW,
        O_RDONLY,
        open;
    import core.sys.posix.sys.stat : fstat, lstat, stat_t;
    import core.sys.posix.unistd : close;
}

enum PidResetExitCode
{
    success = 0,
    cancelled = 1,
    refused = 2,
    failed = 3
}

struct PidResetPaths
{
    string repositoryRoot;
    string developerRoot;
    string settingsPath;
}

struct PidResetOutput
{
    PidResetExitCode exitCode;
    string stdoutText;
    string stderrText;
}

struct PidResetCommand
{
    PidResetPaths paths;
    void delegate() beforeArtifactInspection;

    PidResetOutput run(string confirmation)
    {
        if (confirmation != "Factory Fresh Reset")
        {
            return PidResetOutput(
                PidResetExitCode.cancelled,
                "",
                "Factory Fresh Reset was not confirmed.\n"
            );
        }
        ValidatedResetPaths validated;
        try
        {
            validated = validatePaths(paths);
        }
        catch (Exception error)
        {
            return PidResetOutput(
                PidResetExitCode.refused,
                "",
                error.msg ~ "\n"
            );
        }
        scope (exit) closeValidatedPaths(validated);
        if (beforeArtifactInspection !is null)
        {
            beforeArtifactInspection();
        }
        try
        {
            verifyValidatedPaths(validated);
        }
        catch (Exception error)
        {
            return PidResetOutput(
                PidResetExitCode.refused,
                "",
                error.msg ~ "\n"
            );
        }
        if (hasFlutterResetArtifact(validated))
        {
            return PidResetOutput(
                PidResetExitCode.refused,
                "",
                "Flutter Factory Fresh Reset recovery artifacts exist.\n"
            );
        }
        return PidResetOutput(
            PidResetExitCode.failed,
            "",
            "pid-reset behavior is not implemented.\n"
        );
    }
}

PidResetOutput runPidResetEntry(
    string[] arguments,
    PidResetCommand command,
    string confirmation
)
{
    if (confirmation != "Factory Fresh Reset")
    {
        return PidResetOutput(
            PidResetExitCode.cancelled,
            "",
            "Factory Fresh Reset was not confirmed.\n"
        );
    }
    foreach (argument; arguments)
    {
        if (argument == "--yes" ||
            argument == "--force" ||
            argument == "-y")
        {
            return PidResetOutput(
                PidResetExitCode.refused,
                "",
                "Automatic confirmation is not supported.\n"
            );
        }
    }
    return command.run(confirmation);
}

private struct PathIdentity
{
    ulong device;
    ulong inode;
    ulong mode;
}

private struct ValidatedResetPaths
{
    string developerPath;
    string settingsPath;
    string settingsParentPath;
    PathIdentity developerIdentity;
    PathIdentity settingsIdentity;
    PathIdentity settingsParentIdentity;
    int developerDescriptor = -1;
    int settingsDescriptor = -1;
    int settingsParentDescriptor = -1;
}

private ValidatedResetPaths validatePaths(PidResetPaths paths)
{
    if (paths.repositoryRoot.length == 0 ||
        paths.developerRoot.length == 0 ||
        paths.settingsPath.length == 0)
    {
        throw new Exception("pid-reset requires explicit paths.");
    }
    const string repositoryRoot = normalizedAbsolute(paths.repositoryRoot);
    const string developerRoot = normalizedAbsolute(paths.developerRoot);
    const string settingsPath = normalizedAbsolute(paths.settingsPath);
    if (!exists(repositoryRoot) ||
        isSymlink(repositoryRoot) ||
        !isDir(repositoryRoot))
    {
        throw new Exception("The repository root is not a safe directory.");
    }
    validateNoSymlinkAncestors(repositoryRoot);
    if (developerRoot != buildPath(repositoryRoot, "dev") ||
        !exists(developerRoot) ||
        isSymlink(developerRoot) ||
        !isDir(developerRoot))
    {
        throw new Exception("The Developer root is not the safe repository dev path.");
    }
    validateNoSymlinkAncestors(developerRoot);

    const string relativeSettings = relativePath(
        settingsPath,
        repositoryRoot
    );
    if (relativeSettings != ".." &&
        !relativeSettings.startsWith(".." ~ dirSeparator))
    {
        throw new Exception("The Settings path must remain outside the repository.");
    }
    if (!exists(settingsPath) ||
        isSymlink(settingsPath) ||
        !isFile(settingsPath) ||
        baseName(settingsPath) != "settings.json" ||
        baseName(dirName(settingsPath)) != "PiD")
    {
        throw new Exception("The Settings path is not a safe regular file.");
    }
    validateNoSymlinkAncestors(settingsPath);
    ValidatedResetPaths validated = ValidatedResetPaths(
        developerRoot,
        settingsPath,
        dirName(settingsPath),
        capturePathIdentity(developerRoot),
        capturePathIdentity(settingsPath),
        capturePathIdentity(dirName(settingsPath))
    );
    version (linux)
    {
        validated.developerDescriptor = openValidatedPath(
            validated.developerPath,
            validated.developerIdentity,
            O_DIRECTORY
        );
        scope (failure) close(validated.developerDescriptor);
        validated.settingsDescriptor = openValidatedPath(
            validated.settingsPath,
            validated.settingsIdentity,
            0
        );
        scope (failure) close(validated.settingsDescriptor);
        validated.settingsParentDescriptor = openValidatedPath(
            validated.settingsParentPath,
            validated.settingsParentIdentity,
            O_DIRECTORY
        );
    }
    else
    {
        throw new Exception(
            "Identity-safe pid-reset preflight is unsupported on this platform."
        );
    }
    return validated;
}

private string normalizedAbsolute(string path)
{
    return buildNormalizedPath(absolutePath(path));
}

private void validateNoSymlinkAncestors(string path)
{
    string current = dirName(path);
    while (true)
    {
        if (exists(current) && isSymlink(current))
        {
            throw new Exception("The injected reset path contains a symlink.");
        }
        const string parent = dirName(current);
        if (parent == current)
        {
            return;
        }
        current = parent;
    }
}

version (linux)
private int openValidatedPath(
    string path,
    PathIdentity expected,
    int extraFlags
)
{
    const int descriptor = open(
        toStringz(path),
        O_RDONLY | O_NOFOLLOW | O_CLOEXEC | extraFlags
    );
    if (descriptor < 0 ||
        !descriptorHasIdentity(descriptor, expected))
    {
        if (descriptor >= 0)
        {
            close(descriptor);
        }
        throw new Exception(
            "A validated pid-reset path changed before it was retained."
        );
    }
    return descriptor;
}

version (linux)
private bool descriptorHasIdentity(int descriptor, PathIdentity expected)
{
    stat_t status;
    return fstat(descriptor, &status) == 0 &&
        PathIdentity(
            cast(ulong) status.st_dev,
            cast(ulong) status.st_ino,
            cast(ulong) status.st_mode
        ) == expected;
}

private PathIdentity capturePathIdentity(string path)
{
    version (linux)
    {
        stat_t status;
        if (lstat(toStringz(path), &status) != 0)
        {
            throw new Exception(
                "Could not establish a pid-reset path identity."
            );
        }
        return PathIdentity(
            cast(ulong) status.st_dev,
            cast(ulong) status.st_ino,
            cast(ulong) status.st_mode
        );
    }
    else
    {
        throw new Exception(
            "Identity-safe pid-reset preflight is unsupported on this platform."
        );
    }
}

private void verifyValidatedPaths(ValidatedResetPaths validated)
{
    version (linux)
    {
        verifyBoundPath(
            validated.developerPath,
            validated.developerDescriptor,
            validated.developerIdentity
        );
        verifyBoundPath(
            validated.settingsPath,
            validated.settingsDescriptor,
            validated.settingsIdentity
        );
        verifyBoundPath(
            validated.settingsParentPath,
            validated.settingsParentDescriptor,
            validated.settingsParentIdentity
        );
    }
    else
    {
        throw new Exception(
            "Identity-safe pid-reset preflight is unsupported on this platform."
        );
    }
}

version (linux)
private void verifyBoundPath(
    string path,
    int descriptor,
    PathIdentity expected
)
{
    if (capturePathIdentity(path) != expected ||
        !descriptorHasIdentity(descriptor, expected))
    {
        throw new Exception(
            "A validated pid-reset path changed before use."
        );
    }
}

private void closeValidatedPaths(ValidatedResetPaths validated)
{
    version (linux)
    {
        closeIfOpen(validated.developerDescriptor);
        closeIfOpen(validated.settingsDescriptor);
        closeIfOpen(validated.settingsParentDescriptor);
    }
}

version (linux)
private void closeIfOpen(int descriptor)
{
    if (descriptor >= 0)
    {
        close(descriptor);
    }
}

private bool hasFlutterResetArtifact(ValidatedResetPaths paths)
{
    version (linux)
    {
        const string developerRoot =
            "/proc/self/fd/" ~ to!string(paths.developerDescriptor);
        const string settingsParent =
            "/proc/self/fd/" ~ to!string(paths.settingsParentDescriptor);
        const string settingsName = baseName(paths.settingsPath);
        return inspectFlutterResetArtifacts(
            developerRoot,
            settingsParent,
            settingsName
        );
    }
    else
    {
        return true;
    }
}

private bool inspectFlutterResetArtifacts(
    string developerRoot,
    string settingsParent,
    string settingsName
)
{
    if (exists(buildPath(
            developerRoot,
            ".pid-factory-fresh-reset.json"
        )) ||
        exists(buildPath(
            developerRoot,
            ".pid-factory-fresh-reset.committed.json"
        )) ||
        exists(
            buildPath(
                developerRoot,
                ".pid-factory-fresh-reset.json.tmp"
            )
        ) ||
        exists(
            buildPath(
                developerRoot,
                ".pid-factory-fresh-reset.committed.json.tmp"
            )
        ))
    {
        return true;
    }

    foreach (entry; dirEntries(developerRoot, SpanMode.shallow, false))
    {
        if (baseName(entry.name).startsWith(
                ".pid-factory-fresh-reset-transaction-"
            ))
        {
            return true;
        }
    }
    foreach (entry; dirEntries(settingsParent, SpanMode.shallow, false))
    {
        const string name = baseName(entry.name);
        if (name.startsWith(settingsName ~ ".pid-reset-backup-") ||
            name.startsWith(settingsName ~ ".pid-reset-marker-"))
        {
            return true;
        }
    }
    return false;
}
