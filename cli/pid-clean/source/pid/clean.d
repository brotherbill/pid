module pid.clean;

import std.algorithm : canFind, sort;
import std.conv : to;
import std.file :
    SpanMode,
    dirEntries,
    exists,
    getSize,
    isDir,
    isFile,
    isSymlink,
    read;
import std.json :
    JSONType,
    JSONValue,
    parseJSON;
import std.path :
    absolutePath,
    baseName,
    buildNormalizedPath,
    buildPath,
    dirName,
    dirSeparator,
    isAbsolute,
    relativePath;
import std.process : execute;
import std.regex : matchFirst, regex;
import std.string : startsWith, toStringz;

version (linux)
{
    import core.stdc.errno : ENOENT, errno;
    import core.sys.posix.fcntl :
        O_CLOEXEC,
        O_DIRECTORY,
        O_NOFOLLOW,
        O_RDONLY,
        open;
    import core.sys.posix.sys.stat : fstat, lstat, stat_t;
    import core.sys.posix.unistd : close;

    extern (C) int openat(int directoryFd, const(char)* path, int flags, ...);
    extern (C) int unlinkat(int directoryFd, const(char)* path, int flags);
}

enum PidCleanScope
{
    chapter,
    allChapters
}

enum PidCleanActivity
{
    inactive,
    active,
    unknown
}

enum PidCleanStatus
{
    cleaned,
    nothingToClean,
    refused,
    failed
}

struct PidCleanPaths
{
    string repositoryRoot;
    string developerRoot;
    string settingsPath;
}

struct PidCleanRequest
{
    PidCleanScope selectionScope;
    string chapter;
}

struct PidCleanReport
{
    PidCleanStatus status;
    ulong recoveredBytes;
    string[] removedPaths;
    string diagnostic;
}

private struct ValidatedArtifact
{
    string path;
    string projectPath;
    string fileName;
    int projectFd;
    stat_t identity;
    ulong bytes;
}

private struct ValidatedProject
{
    string path;
    int descriptor = -1;
    stat_t identity;
    ValidatedArtifact[] artifacts;
}

struct PidCleanCommand
{
    PidCleanPaths paths;
    PidCleanActivity delegate(string projectPath) inspectActivity;
    void delegate() beforeArtifactInspection;
    bool delegate(string candidatePath) failDeletion;

    PidCleanReport run(PidCleanRequest request)
    {
        version (linux)
        {
            return runLinux(request);
        }
        else
        {
            return PidCleanReport(
                PidCleanStatus.refused,
                0,
                [],
                "pid-clean is not supported on this platform.\n"
            );
        }
    }

    version (linux)
    private PidCleanReport runLinux(PidCleanRequest request)
    {
        ValidatedRoot roots;
        ValidatedProject[] projects;
        try
        {
            roots = validateRoots(paths);
            projects = discoverProjects(roots, request);
            if (beforeArtifactInspection !is null)
            {
                beforeArtifactInspection();
            }
            verifyProjects(projects, roots);
        }
        catch (Exception error)
        {
            closeProjects(projects);
            close(rootDescriptor(roots));
            return PidCleanReport(
                PidCleanStatus.refused,
                0,
                [],
                "pid-clean refused: " ~ error.msg ~ "\n"
            );
        }
        scope (exit)
        {
            closeProjects(projects);
            close(rootDescriptor(roots));
        }

        auto initialActivity = inspectAllProjects(
            projects,
            "initial"
        );
        if (initialActivity.status == PidCleanStatus.refused)
        {
            return initialActivity;
        }

        string[] removed;
        ulong recovered;
        foreach (project; projects)
        {
            sort!((left, right) => left.path < right.path)(project.artifacts);
            foreach (artifact; project.artifacts)
            {
                try
                {
                    verifyArtifact(artifact);
                    if (isTracked(roots.repository, artifact.path))
                    {
                        return PidCleanReport(
                            PidCleanStatus.refused,
                            0,
                            [],
                            "pid-clean refused tracked file: " ~
                                artifact.path ~ "\n"
                        );
                    }
                }
                catch (Exception error)
                {
                    return PidCleanReport(
                        PidCleanStatus.refused,
                        0,
                        [],
                        "pid-clean refused artifact " ~ artifact.path ~
                            ": " ~ error.msg ~ "\n"
                    );
                }
            }
        }
        auto finalActivity = inspectAllProjects(projects, "final");
        if (finalActivity.status == PidCleanStatus.refused)
        {
            return finalActivity;
        }
        foreach (project; projects)
        {
            foreach (artifact; project.artifacts)
            {
                if (failDeletion !is null && failDeletion(artifact.path))
                {
                    return PidCleanReport(
                        PidCleanStatus.failed,
                        recovered,
                        removed,
                        "pid-clean failed to delete: " ~ artifact.path ~
                            " (injected failure)\n"
                    );
                }
                try
                {
                    verifyArtifact(artifact);
                    if (isTracked(roots.repository, artifact.path))
                    {
                        return PidCleanReport(
                            PidCleanStatus.refused,
                            recovered,
                            removed,
                            "pid-clean refused tracked file: " ~
                                artifact.path ~ "\n"
                        );
                    }
                    if (unlinkat(
                            project.descriptor,
                            artifact.fileName.toStringz,
                            0
                        ) != 0)
                    {
                        return PidCleanReport(
                            PidCleanStatus.failed,
                            recovered,
                            removed,
                            "pid-clean failed to delete: " ~
                                artifact.path ~ "\n"
                        );
                    }
                    recovered += artifact.bytes;
                    removed ~= artifact.path;
                }
                catch (Exception error)
                {
                    return PidCleanReport(
                        PidCleanStatus.failed,
                        recovered,
                        removed,
                        "pid-clean failed to delete " ~ artifact.path ~
                            ": " ~ error.msg ~ "\n"
                    );
                }
            }
        }
        if (removed.length == 0)
        {
            return PidCleanReport(
                PidCleanStatus.nothingToClean,
                0,
                [],
                "pid-clean found no eligible execution artifacts.\n"
            );
        }
        return PidCleanReport(
            PidCleanStatus.cleaned,
            recovered,
            removed,
            "pid-clean removed " ~ removed.length.to!string ~
                " file(s).\n"
        );
    }

    version (linux)
    private PidCleanReport inspectAllProjects(
        ValidatedProject[] projects,
        string phase
    )
    {
        if (inspectActivity is null)
        {
            return PidCleanReport(
                PidCleanStatus.refused,
                0,
                [],
                "pid-clean refused " ~ phase ~
                    " activity check: authoritative activity monitor " ~
                    "is missing.\n"
            );
        }
        PidCleanReport refusal = PidCleanReport(
            PidCleanStatus.nothingToClean,
            0,
            [],
            ""
        );
        foreach (project; projects)
        {
            PidCleanActivity activity;
            try
            {
                activity = inspectActivity(project.path);
            }
            catch (Exception error)
            {
                if (refusal.status != PidCleanStatus.refused)
                {
                    refusal = PidCleanReport(
                        PidCleanStatus.refused,
                        0,
                        [],
                        "pid-clean refused " ~ phase ~
                            " activity inspection: " ~ project.path ~
                            ": " ~ error.msg ~ "\n"
                    );
                }
                continue;
            }
            if (activity != PidCleanActivity.inactive)
            {
                if (refusal.status != PidCleanStatus.refused)
                {
                    refusal = PidCleanReport(
                        PidCleanStatus.refused,
                        0,
                        [],
                        "pid-clean refused " ~ phase ~
                            " active or uncertain project: " ~
                            project.path ~ "\n"
                    );
                }
            }
        }
        return refusal;
    }
}

version (linux)
private struct ValidatedRoot
{
    string repository;
    string developer;
    string settings;
    string chapters;
    int developerFd = -1;
    stat_t developerIdentity;
}

version (linux)
private int rootDescriptor(ref ValidatedRoot root)
{
    return root.developerFd;
}

version (linux)
private ValidatedRoot validateRoots(PidCleanPaths paths)
{
    if (
        paths.repositoryRoot.length == 0 ||
        paths.developerRoot.length == 0 ||
        paths.settingsPath.length == 0
    )
    {
        throw new Exception("injected roots are incomplete.");
    }
    const repository = normalizeAbsolute(paths.repositoryRoot);
    const developer = normalizeAbsolute(paths.developerRoot);
    const settings = normalizeAbsolute(paths.settingsPath);
    if (developer != buildPath(repository, "dev"))
    {
        throw new Exception("Developer root is not repository/dev.");
    }
    if (
        settings == repository ||
        pathWithin(repository, settings)
    )
    {
        throw new Exception("Settings path must be outside the repository.");
    }
    rejectLinksInPath(repository);
    rejectLinksInPath(developer);
    rejectLinksInPath(dirName(settings));
    if (!isDir(repository) || !isDir(developer) || !isFile(settings))
    {
        throw new Exception("injected roots do not have valid types.");
    }
    if (isSymlink(settings))
    {
        throw new Exception("Settings path is a filesystem link.");
    }
    const chapters = buildPath(repository, "chapter");
    rejectLinksInPath(chapters);
    if (!isDir(chapters))
    {
        throw new Exception("authoritative chapter directory is missing.");
    }
    const descriptor = open(
        developer.toStringz,
        O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
    );
    if (descriptor < 0)
    {
        throw new Exception("Developer root could not be opened.");
    }
    stat_t identity;
    if (fstat(descriptor, &identity) != 0 || !isDirectoryMode(identity))
    {
        close(descriptor);
        throw new Exception("Developer root identity is invalid.");
    }
    return ValidatedRoot(
        repository,
        developer,
        settings,
        chapters,
        descriptor,
        identity
    );
}

version (linux)
private ValidatedProject[] discoverProjects(
    ValidatedRoot roots,
    PidCleanRequest request
)
{
    if (
        request.selectionScope == PidCleanScope.chapter &&
        (request.chapter.length != 2 ||
            request.chapter[0] < '0' ||
            request.chapter[0] > '9' ||
            request.chapter[1] < '0' ||
            request.chapter[1] > '9')
    )
    {
        throw new Exception("chapter must contain exactly two digits.");
    }
    string[string] lessons;
    foreach (chapterEntry; dirEntries(roots.chapters, SpanMode.shallow, false))
    {
        if (!isDir(chapterEntry.name) || isSymlink(chapterEntry.name))
        {
            continue;
        }
        const chapterName = baseName(chapterEntry.name);
        if (
            chapterName.length != 3 ||
            chapterName[0] != 'c' ||
            chapterName[1] < '0' ||
            chapterName[1] > '9' ||
            chapterName[2] < '0' ||
            chapterName[2] > '9'
        )
        {
            continue;
        }
        const chapter = chapterName[1 .. $];
        if (
            request.selectionScope == PidCleanScope.chapter &&
            chapter != request.chapter
        )
        {
            continue;
        }
        foreach (lessonEntry; dirEntries(
            chapterEntry.name,
            SpanMode.shallow,
            false
        ))
        {
            if (!isDir(lessonEntry.name) || isSymlink(lessonEntry.name))
            {
                continue;
            }
            const lessonId = baseName(lessonEntry.name);
            const pattern = regex(r"^c([0-9]{2})_p[0-9]+_[a-z]_.+$");
            const match = matchFirst(lessonId, pattern);
            if (match.empty || match[1] != chapter)
            {
                continue;
            }
            if (lessonId in lessons)
            {
                throw new Exception(
                    "authoritative lesson identity is duplicated: " ~ lessonId
                );
            }
            lessons[lessonId] = chapter;
        }
    }
    if (
        request.selectionScope == PidCleanScope.chapter &&
        !lessons.length
    )
    {
        throw new Exception(
            "requested chapter has no authoritative lessons: " ~
                request.chapter
        );
    }
    ValidatedProject[] projects;
    try
    {
        foreach (lessonId, chapter; lessons)
        {
            const originalPath = buildPath(roots.developer, lessonId);
            if (exists(originalPath))
            {
                projects ~= validateProject(
                    roots,
                    originalPath,
                    lessonId,
                    "definitive",
                    true
                );
            }
            const variantRoot = buildPath(
                roots.developer,
                ".pid-variants",
                lessonId
            );
            if (!exists(variantRoot))
            {
                continue;
            }
            rejectLinksInPath(variantRoot);
            foreach (variantEntry; dirEntries(
                variantRoot,
                SpanMode.shallow,
                false
            ))
            {
                if (isSymlink(variantEntry.name))
                {
                    throw new Exception(
                        "saved variant path is a filesystem link: " ~
                            variantEntry.name
                    );
                }
                if (!isDir(variantEntry.name))
                {
                    continue;
                }
                projects ~= validateProject(
                    roots,
                    variantEntry.name,
                    lessonId,
                    "saved",
                    false,
                    true
                );
            }
        }
        return projects;
    }
    catch (Exception error)
    {
        closeProjects(projects);
        throw error;
    }
}

version (linux)
private ValidatedProject validateProject(
    ValidatedRoot roots,
    string projectPath,
    string lessonId,
    string expectedKind,
    bool expectedOriginal,
    bool requireIdDirectory = false
)
{
    const normalized = normalizeAbsolute(projectPath);
    if (!pathWithin(roots.developer, normalized))
    {
        throw new Exception("project path escapes Developer root.");
    }
    rejectLinksInPath(normalized);
    if (!isDir(normalized))
    {
        throw new Exception("project path is not a directory: " ~ normalized);
    }
    const projectFd = open(
        normalized.toStringz,
        O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
    );
    if (projectFd < 0)
    {
        throw new Exception("project directory could not be opened: " ~ normalized);
    }
    ValidatedProject project;
    try
    {
        stat_t identity;
        if (fstat(projectFd, &identity) != 0 || !isDirectoryMode(identity))
        {
            throw new Exception("project directory identity is invalid.");
        }
        project.path = normalized;
        project.descriptor = projectFd;
        project.identity = identity;

        const manifest = parseObject(readDescriptorFile(
            projectFd,
            ".pid-project.json"
        ));
        requireObjectField(manifest, "schemaVersion", JSONType.integer);
        requireObjectField(manifest, "id", JSONType.string);
        requireObjectField(manifest, "name", JSONType.string);
        requireObjectField(manifest, "originLessonId", JSONType.string);
        requireObjectField(manifest, "kind", JSONType.string);
        requireObjectField(manifest, "isOriginal");
        if (
            manifest["schemaVersion"].integer != 1 ||
            manifest["originLessonId"].str != lessonId ||
            manifest["kind"].str != expectedKind ||
            manifest["isOriginal"].type !=
                (expectedOriginal ? JSONType.true_ : JSONType.false_) ||
            manifest["id"].str.length == 0
        )
        {
            throw new Exception("project manifest identity is invalid.");
        }
        if (
            requireIdDirectory &&
            manifest["id"].str != baseName(normalized)
        )
        {
            throw new Exception(
                "saved variant id does not match its directory."
            );
        }
        if (!fileExistsAt(projectFd, "src"))
        {
            throw new Exception("project source directory is missing.");
        }

        const vscodeFd = openat(
            projectFd,
            ".vscode".toStringz,
            O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        );
        if (vscodeFd < 0)
        {
            throw new Exception("generated VS Code directory is missing.");
        }
        scope (exit) close(vscodeFd);
        const tasks = parseObject(readDescriptorFile(vscodeFd, "tasks.json"));
        const launch = parseObject(readDescriptorFile(
            vscodeFd,
            "launch.json"
        ));
        const outputName = validateVsCodeOwnership(
            tasks,
            launch,
            manifest["name"].str
        );
        const executablePath = buildPath(normalized, outputName);
        validateCandidatePath(executablePath);
        if (isTracked(roots.repository, executablePath))
        {
            throw new Exception("generated output is tracked: " ~ executablePath);
        }
        if (regularFileExistsAt(projectFd, outputName))
        {
            project.artifacts ~= acquireArtifact(
                projectFd,
                normalized,
                outputName
            );
        }
        const objectName = outputName ~ ".o";
        const objectPath = buildPath(normalized, objectName);
        validateCandidatePath(objectPath);
        if (isTracked(roots.repository, objectPath))
        {
            throw new Exception("generated output is tracked: " ~ objectPath);
        }
        if (regularFileExistsAt(projectFd, objectName))
        {
            project.artifacts ~= acquireArtifact(
                projectFd,
                normalized,
                objectName
            );
        }
        return project;
    }
    catch (Exception error)
    {
        close(projectFd);
        throw error;
    }
}

version (linux)
private ValidatedArtifact acquireArtifact(
    int projectFd,
    string projectPath,
    string fileName
)
{
    const descriptor = openat(
        projectFd,
        fileName.toStringz,
        O_RDONLY | O_NOFOLLOW | O_CLOEXEC
    );
    if (descriptor < 0)
    {
        throw new Exception(
            "generated artifact is missing: " ~
                buildPath(projectPath, fileName)
        );
    }
    scope (exit) close(descriptor);
    stat_t identity;
    if (fstat(descriptor, &identity) != 0 || !isRegularMode(identity))
    {
        throw new Exception("generated output is not a regular file.");
    }
    const path = buildPath(projectPath, fileName);
    if (identity.st_size < 0)
    {
        throw new Exception("generated output has invalid size.");
    }
    return ValidatedArtifact(
        path,
        projectPath,
        fileName,
        projectFd,
        identity,
        cast(ulong) identity.st_size
    );
}

version (linux)
private string validateVsCodeOwnership(
    JSONValue tasks,
    JSONValue launch,
    string projectName
)
{
    if (
        projectName.length == 0 ||
        projectName == "." ||
        projectName == ".." ||
        projectName.canFind('/') ||
        projectName.canFind('\\')
    )
    {
        throw new Exception("project output name is unsafe.");
    }
    if (
        tasks["version"].type != JSONType.string ||
        tasks["version"].str != "2.0.0" ||
        tasks["tasks"].type != JSONType.array ||
        launch["version"].type != JSONType.string ||
        launch["version"].str != "0.2.0" ||
        launch["configurations"].type != JSONType.array
    )
    {
        throw new Exception("generated VS Code configuration is invalid.");
    }
    const label = "Build " ~ projectName;
    const outputToken = "${workspaceFolder}/" ~ projectName;
    bool taskFound;
    foreach (task; tasks["tasks"].array)
    {
        if (
            task.type != JSONType.object ||
            task["label"].type != JSONType.string ||
            task["label"].str != label
        )
        {
            continue;
        }
        if (
            task["command"].type != JSONType.string ||
            baseName(task["command"].str) != "dmd" ||
            task["args"].type != JSONType.array
        )
        {
            throw new Exception("generated DMD task is invalid.");
        }
        bool debugSymbols;
        bool debugMode;
        bool output;
        bool source;
        foreach (argument; task["args"].array)
        {
            if (argument.type != JSONType.string)
            {
                throw new Exception("DMD task arguments are invalid.");
            }
            const value = argument.str;
            debugSymbols = debugSymbols || value == "-g";
            debugMode = debugMode || value == "-debug";
            output = output || value == "-of=" ~ outputToken;
            source = source ||
                value == "${workspaceFolder}/src/app.d";
        }
        if (!debugSymbols || !debugMode || !output || !source)
        {
            throw new Exception("DMD output ownership is not proven.");
        }
        taskFound = true;
    }
    if (!taskFound)
    {
        throw new Exception("matching generated DMD task is missing.");
    }
    bool launchFound;
    foreach (configuration; launch["configurations"].array)
    {
        if (
            configuration.type == JSONType.object &&
            configuration["name"].type == JSONType.string &&
            configuration["name"].str == "Debug " ~ projectName &&
            configuration["program"].type == JSONType.string &&
            configuration["program"].str == outputToken &&
            configuration["preLaunchTask"].type == JSONType.string &&
            configuration["preLaunchTask"].str == label
        )
        {
            launchFound = true;
        }
    }
    if (!launchFound)
    {
        throw new Exception("generated launch ownership is not proven.");
    }
    return projectName;
}

version (linux)
private void verifyProjects(ValidatedProject[] projects, ValidatedRoot roots)
{
    stat_t retainedRoot;
    const currentRootFd = open(
        roots.developer.toStringz,
        O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
    );
    if (currentRootFd < 0)
    {
        throw new Exception("Developer root is no longer available.");
    }
    scope (exit) close(currentRootFd);
    stat_t currentRoot;
    if (
        fstat(rootDescriptor(roots), &retainedRoot) != 0 ||
        fstat(currentRootFd, &currentRoot) != 0 ||
        !sameIdentity(retainedRoot, roots.developerIdentity) ||
        !sameIdentity(currentRoot, roots.developerIdentity)
    )
    {
        throw new Exception("Developer root identity changed.");
    }
    foreach (project; projects)
    {
        stat_t retainedProject;
        stat_t currentProject;
        const pathFd = open(
            project.path.toStringz,
            O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        );
        if (pathFd < 0)
        {
            throw new Exception(
                "validated project path is no longer available."
            );
        }
        scope (exit) close(pathFd);
        if (
            fstat(project.descriptor, &retainedProject) != 0 ||
            fstat(pathFd, &currentProject) != 0 ||
            !sameIdentity(retainedProject, project.identity) ||
            !sameIdentity(currentProject, project.identity)
        )
        {
            throw new Exception("validated project identity changed.");
        }
    }
}

version (linux)
private void verifyArtifact(ValidatedArtifact artifact)
{
    const descriptor = openat(
        artifact.projectFd,
        artifact.fileName.toStringz,
        O_RDONLY | O_NOFOLLOW | O_CLOEXEC
    );
    if (descriptor < 0)
    {
        throw new Exception("generated artifact identity changed.");
    }
    scope (exit) close(descriptor);
    stat_t current;
    if (
        fstat(descriptor, &current) != 0 ||
        !sameIdentity(current, artifact.identity)
    )
    {
        throw new Exception("generated artifact identity changed.");
    }
}

version (linux)
private bool isTracked(string repository, string path)
{
    if (!exists(buildPath(repository, ".git")))
    {
        return false;
    }
    const relative = relativePath(path, repository);
    if (relative.startsWith(".." ~ dirSeparator))
    {
        return true;
    }
    const result = execute([
        "git",
        "-C",
        repository,
        "ls-files",
        "--error-unmatch",
        "--",
        relative
    ]);
    if (result.status == 0)
    {
        return true;
    }
    if (result.status == 1)
    {
        return false;
    }
    throw new Exception(
        "Git tracking inspection failed with status " ~
            result.status.to!string ~ ": " ~ relative
    );
}

version (linux)
private string readDescriptorFile(int directoryFd, string name)
{
    const descriptor = openat(
        directoryFd,
        name.toStringz,
        O_RDONLY | O_NOFOLLOW | O_CLOEXEC
    );
    if (descriptor < 0)
    {
        throw new Exception("required project file is missing: " ~ name);
    }
    scope (exit) close(descriptor);
    stat_t identity;
    if (fstat(descriptor, &identity) != 0 || !isRegularMode(identity))
    {
        throw new Exception("required project file is not regular: " ~ name);
    }
    return cast(string) read("/proc/self/fd/" ~ descriptor.to!string);
}

version (linux)
private bool fileExistsAt(int directoryFd, string name)
{
    const descriptor = openat(
        directoryFd,
        name.toStringz,
        O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
    );
    if (descriptor < 0)
    {
        return false;
    }
    close(descriptor);
    return true;
}

version (linux)
private bool regularFileExistsAt(int directoryFd, string name)
{
    const descriptor = openat(
        directoryFd,
        name.toStringz,
        O_RDONLY | O_NOFOLLOW | O_CLOEXEC
    );
    if (descriptor < 0)
    {
        return false;
    }
    scope (exit) close(descriptor);
    stat_t identity;
    return fstat(descriptor, &identity) == 0 && isRegularMode(identity);
}

version (linux)
private void validateCandidatePath(string path)
{
    stat_t identity;
    if (lstat(path.toStringz, &identity) != 0)
    {
        if (errno == ENOENT)
        {
            return;
        }
        throw new Exception("generated output could not be inspected: " ~ path);
    }
    if ((identity.st_mode & 0xF000) == 0xA000)
    {
        throw new Exception("generated output is a filesystem link: " ~ path);
    }
    if (!isRegularMode(identity))
    {
        throw new Exception(
            "generated output is not a regular file: " ~ path
        );
    }
}

private JSONValue parseObject(string contents)
{
    try
    {
        const parsed = parseJSON(contents);
        if (parsed.type != JSONType.object)
        {
            throw new Exception("JSON root is not an object.");
        }
        return parsed;
    }
    catch (Exception error)
    {
        throw new Exception("invalid JSON: " ~ error.msg);
    }
}

private void requireObjectField(
    JSONValue object,
    string field,
    JSONType expectedType = JSONType.null_
)
{
    if ((field in object.object) is null)
    {
        throw new Exception("required metadata field is missing: " ~ field);
    }
    if (expectedType != JSONType.null_ && object[field].type != expectedType)
    {
        throw new Exception("metadata field has invalid type: " ~ field);
    }
}

version (linux)
private void rejectLinksInPath(string path)
{
    const normalized = normalizeAbsolute(path);
    string current = dirSeparator;
    foreach (part; relativePath(normalized, dirSeparator).splitPathParts())
    {
        if (part.length == 0)
        {
            continue;
        }
        current = buildPath(current, part);
        if (isSymlink(current))
        {
            throw new Exception("filesystem link in path: " ~ current);
        }
    }
}

private string[] splitPathParts(string path)
{
    string[] result;
    string current;
    foreach (character; path)
    {
        if (character == '/' || character == '\\')
        {
            if (current.length != 0)
            {
                result ~= current;
                current = "";
            }
        }
        else
        {
            current ~= character;
        }
    }
    if (current.length != 0)
    {
        result ~= current;
    }
    return result;
}

private string normalizeAbsolute(string path)
{
    if (!isAbsolute(path))
    {
        throw new Exception("injected path is not absolute: " ~ path);
    }
    return buildNormalizedPath(absolutePath(path));
}

private bool pathWithin(string root, string candidate)
{
    const normalizedRoot = buildNormalizedPath(root);
    const normalizedCandidate = buildNormalizedPath(candidate);
    const relative = relativePath(normalizedCandidate, normalizedRoot);
    return relative.length != 0 &&
        relative != ".." &&
        !relative.startsWith(".." ~ dirSeparator);
}

version (linux)
private bool sameIdentity(stat_t left, stat_t right)
{
    return left.st_dev == right.st_dev &&
        left.st_ino == right.st_ino &&
        left.st_mode == right.st_mode;
}

version (linux)
private bool isRegularMode(stat_t status)
{
    return (status.st_mode & 0xF000) == 0x8000;
}

version (linux)
private bool isDirectoryMode(stat_t status)
{
    return (status.st_mode & 0xF000) == 0x4000;
}

version (linux)
private void closeProjects(ValidatedProject[] projects)
{
    foreach (project; projects)
    {
        if (project.descriptor >= 0)
        {
            close(project.descriptor);
        }
    }
}

