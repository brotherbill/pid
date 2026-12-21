module pid.init;

import pid.common.state;
import std.exception : enforce;
import core.stdc.errno : ENOENT;
import std.file :
    FileException,
    exists,
    isDir,
    isFile,
    isSymlink,
    mkdir;
import std.json : JSONValue;
import std.path :
    absolutePath,
    buildNormalizedPath,
    dirName,
    dirSeparator,
    relativePath;
import std.stdio : File;
import std.string : startsWith;

class PidInitException : Exception
{
    this(string message)
    {
        super(message);
    }
}

struct PidInitCommand
{
    PidPaths paths;
    void delegate() resetInvoker;
    bool delegate(string) symlinkProbe = null;

    this(
        PidPaths paths,
        void delegate() resetInvoker,
        bool delegate(string) symlinkProbe = null
    )
    {
        this.paths = paths;
        this.resetInvoker = resetInvoker;
        this.symlinkProbe = symlinkProbe;
    }

    PidInitReport run(bool preview = false)
    {
        const PidPaths normalized = normalizePaths(paths);
        validateSafePaths(normalized, symlinkProbe);
        const PidOperation[] operations = plan(normalized, symlinkProbe);
        if (preview)
        {
            return PidInitReport(
                operations.dup,
                false,
                false
            );
        }
        execute(normalized, operations, symlinkProbe);
        return PidInitReport(
            operations.dup,
            false,
            false
        );
    }
}

private PidPaths normalizePaths(const PidPaths input)
{
    return PidPaths(
        buildNormalizedPath(absolutePath(input.installationRoot)),
        buildNormalizedPath(absolutePath(input.devRoot)),
        buildNormalizedPath(absolutePath(input.settingsFile))
    );
}

private void validateSafePaths(
    const PidPaths paths,
    bool delegate(string) symlinkProbe
)
{
    if (paths.installationRoot.length == 0 ||
        paths.devRoot.length == 0 ||
        paths.settingsFile.length == 0)
    {
        throw new PidInitException("pid-init requires explicit nonempty paths.");
    }
    if (!exists(paths.installationRoot) ||
        isSymlink(paths.installationRoot) ||
        !isDir(paths.installationRoot))
    {
        throw new PidInitException(
            "The injected PiD installation root must be an existing directory."
        );
    }
    const string relativeDev = relativePath(
        paths.devRoot,
        paths.installationRoot
    );
    if (relativeDev == ".." ||
        relativeDev.startsWith(".." ~ dirSeparator))
    {
        throw new PidInitException(
            "The injected Developer-content path must remain inside the " ~
            "installation root."
        );
    }
    validateDirectoryTargetAndAncestors(paths.devRoot, symlinkProbe);
    validateFileTargetAndAncestors(paths.settingsFile, symlinkProbe);
    if (entryExists(paths.devRoot, symlinkProbe) &&
        (isExistingSymlink(paths.devRoot, symlinkProbe) ||
            !isDir(paths.devRoot)))
    {
        throw new PidInitException(
            "The Developer-content target exists but is not a safe directory."
        );
    }
    if (entryExists(paths.settingsFile, symlinkProbe) &&
        (isExistingSymlink(paths.settingsFile, symlinkProbe) ||
            !isFile(paths.settingsFile)))
    {
        throw new PidInitException(
            "The Settings target exists but is not a safe regular file."
        );
    }
}

private PidOperation[] plan(
    const PidPaths paths,
    bool delegate(string) symlinkProbe
)
{
    PidOperation[] operations;
    addMissingDirectory(operations, paths.devRoot, symlinkProbe);
    addMissingDirectory(
        operations,
        dirName(dirName(paths.settingsFile)),
        symlinkProbe
    );
    addMissingDirectory(
        operations,
        dirName(paths.settingsFile),
        symlinkProbe
    );
    if (!entryExists(paths.settingsFile, symlinkProbe))
    {
        operations ~= PidOperation(
            PidOperationKind.add,
            paths.settingsFile,
            "Missing PiD Settings file."
        );
    }
    return operations;
}

private void addMissingDirectory(
    ref PidOperation[] operations,
    const string path,
    bool delegate(string) symlinkProbe
)
{
    if (entryExists(path, symlinkProbe))
    {
        if (isExistingSymlink(path, symlinkProbe) || !isDir(path))
        {
            throw new PidInitException(
                "Required directory path is occupied or unsafe: " ~ path
            );
        }
        return;
    }
    operations ~= PidOperation(
        PidOperationKind.add,
        path,
        "Missing required PiD directory."
    );
}

private void execute(
    const PidPaths paths,
    const PidOperation[] operations,
    bool delegate(string) symlinkProbe
)
{
    foreach (operation; operations)
    {
        if (operation.kind != PidOperationKind.add)
        {
            throw new PidInitException(
                "pid-init planned a non-additive operation unexpectedly."
            );
        }
        enforcePlannedTargetIsMissing(operation.path, symlinkProbe);
        if (operation.path == paths.settingsFile)
        {
            createSettingsFile(paths.settingsFile);
        }
        else
        {
            mkdir(operation.path);
        }
    }
}

private void enforcePlannedTargetIsMissing(
    const string path,
    bool delegate(string) symlinkProbe
)
{
    if (entryExists(path, symlinkProbe))
    {
        throw new PidInitException(
            "A planned target changed before initialization: " ~ path
        );
    }
    validateDirectoryTargetAndAncestors(path, symlinkProbe);
}

private void createSettingsFile(const string path)
{
    JSONValue[string] defaults;
    defaults["selectedChapter"] = JSONValue(
        cast(string) FactoryFreshDefault.selectedChapter
    );
    defaults["pidTheme"] = JSONValue(
        cast(string) FactoryFreshDefault.theme
    );
    defaults["showOriginalEditingReminder"] =
        JSONValue(originalEditingWarning);
    defaults["customLessonSort"] = JSONValue(
        cast(string) FactoryFreshDefault.customLessonSort
    );
    defaults["customProjectSort"] = JSONValue(
        cast(string) FactoryFreshDefault.customProjectSort
    );
    auto output = File(path, "wx");
    scope (exit) output.close();
    output.write(JSONValue(defaults).toPrettyString());
    output.write("\n");
    output.flush();
}

private void validateFileTargetAndAncestors(
    const string target,
    bool delegate(string) symlinkProbe
)
{
    validateAncestorDirectories(target, symlinkProbe);
    if (isExistingSymlink(target, symlinkProbe))
    {
        throw new PidInitException(
            "Filesystem links are not supported in pid-init targets: " ~
            target
        );
    }
}

private void validateDirectoryTargetAndAncestors(
    const string target,
    bool delegate(string) symlinkProbe
)
{
    validateAncestorDirectories(target, symlinkProbe);
    if (isExistingSymlink(target, symlinkProbe))
    {
        throw new PidInitException(
            "Filesystem links are not supported in pid-init targets: " ~
            target
        );
    }
}

private void validateAncestorDirectories(
    const string target,
    bool delegate(string) symlinkProbe
)
{
    string current = dirName(buildNormalizedPath(absolutePath(target)));
    while (true)
    {
        if (!entryExists(current, symlinkProbe))
        {
            const string parent = dirName(current);
            if (parent == current)
            {
                return;
            }
            current = parent;
            continue;
        }
        if (isExistingSymlink(current, symlinkProbe))
        {
            throw new PidInitException(
                "Filesystem links are not supported in pid-init targets: " ~
                current
            );
        }
        if (!isDir(current))
        {
            throw new PidInitException(
                "A required parent path is not a directory: " ~ current
            );
        }
        const string parent = dirName(current);
        if (parent == current)
        {
            return;
        }
        current = parent;
    }
}

private bool entryExists(
    const string path,
    bool delegate(string) symlinkProbe
)
{
    return exists(path) || isExistingSymlink(path, symlinkProbe);
}

private bool isExistingSymlink(
    const string path,
    bool delegate(string) symlinkProbe
)
{
    try
    {
        return symlinkProbe is null
            ? isSymlink(path)
            : symlinkProbe(path);
    }
    catch (FileException error)
    {
        if (error.errno == ENOENT)
        {
            return false;
        }
        throw error;
    }
}
