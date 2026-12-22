module pid.init;

import pid.common.state;
import std.algorithm : canFind;
import std.conv : to;
import std.exception : enforce;
import core.stdc.errno : ENOENT;
import std.file :
    FileException,
    SpanMode,
    dirEntries,
    exists,
    isDir,
    isFile,
    isSymlink,
    mkdir,
    read;
import std.json : JSONType, JSONValue, parseJSON;
import std.path :
    absolutePath,
    buildPath,
    buildNormalizedPath,
    dirName,
    dirSeparator,
    relativePath,
    baseName;
import std.stdio : File;
import std.string : endsWith, startsWith, toLower, toStringz;
import std.uuid : randomUUID;

version (linux)
{
    import core.sys.posix.fcntl :
        O_CLOEXEC,
        O_DIRECTORY,
        O_NOFOLLOW,
        O_RDONLY,
        O_RDWR,
        open;
    import core.sys.posix.sys.stat : fstat, lstat, stat_t;
    import core.sys.posix.unistd : close, fsync;

    extern (C) int renameat2(
        int oldDirectory,
        const(char)* oldPath,
        int newDirectory,
        const(char)* newPath,
        uint flags
    );
    extern (C) int unlinkat(
        int directory,
        const(char)* path,
        int flags
    );
}

version (Windows)
{
    import std.utf : toUTF16z;

    extern (Windows) int MoveFileExW(
        const(wchar)* existingPath,
        const(wchar)* newPath,
        uint flags
    );
    extern (Windows) void* CreateFileW(
        const(wchar)* fileName,
        uint desiredAccess,
        uint shareMode,
        void* securityAttributes,
        uint creationDisposition,
        uint flagsAndAttributes,
        void* templateFile
    );
    extern (Windows) int FlushFileBuffers(void* file);
    extern (Windows) int CloseHandle(void* handle);
}

class PidInitException : Exception
{
    this(string message)
    {
        super(message);
    }
}

struct PreparedSettingsCandidate
{
    string path;
    string transactionIdentity;
    bool validated;
    bool publishable;
}

struct SettingsCandidateIo
{
    string delegate(string, string) candidatePath;
    void delegate(string, const(ubyte)[]) write;
    void delegate(string) flush;
}

struct SettingsPublicationIo
{
    void delegate(string) beforePublish;
    bool delegate(string, string) sameFilesystem;
    void delegate() synchronize;
    void delegate(string) observeDestination;
}

enum SettingsRecoveryOutcome
{
    NOT_PUBLISHED,
    PUBLISHED,
    INDETERMINATE_DURABILITY
}

struct SettingsRecoveryReport
{
    SettingsRecoveryOutcome outcome;
    string[] ownedArtifacts;
    string[] preservedArtifacts;
    string primaryError;
    string cleanupError;
}

struct SettingsRecoveryIo
{
    void delegate(string) beforeCleanup;
    void delegate(string) cleanup;
}

struct PidInitCommand
{
    PidPaths paths;
    void delegate() resetInvoker;
    bool delegate(string) symlinkProbe = null;
    SettingsCandidateIo settingsCandidateIo;
    SettingsPublicationIo settingsPublicationIo;
    SettingsRecoveryIo settingsRecoveryIo;
    void delegate(SettingsRecoveryReport) settingsRecoveryObserver;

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
        execute(
            normalized,
            operations,
            symlinkProbe,
            settingsCandidateIo,
            settingsPublicationIo,
            settingsRecoveryIo,
            settingsRecoveryObserver
        );
        return PidInitReport(
            operations.dup,
            false,
            false
        );
    }
}

private string[string] preparedCandidateOwners;
private string[string] preparedCandidatePaths;
private PathIdentity[string] preparedCandidateIdentities;
private PathIdentity[string] preparedSidecarIdentities;
private PathIdentityChain[string] preparedDirectoryIdentities;
private PathIdentityChain[string] preparedCandidateDirectoryIdentities;
private enum string candidateOwnershipSuffix = ".ownership.json";

PreparedSettingsCandidate prepareSettingsCandidate(
    const string settingsDirectory,
    const string transactionIdentity,
    SettingsCandidateIo io,
    bool preview = false
)
{
    if (transactionIdentity.length == 0 || io.candidatePath is null)
    {
        throw new PidInitException(
            "Settings candidate preparation requires a transaction identity " ~
            "and candidate path resolver."
        );
    }

    const string normalizedDirectory = buildNormalizedPath(
        absolutePath(settingsDirectory)
    );
    validateDirectoryTargetAndAncestors(normalizedDirectory, null);
    if (!exists(normalizedDirectory) ||
        isSymlink(normalizedDirectory) ||
        !isDir(normalizedDirectory))
    {
        throw new PidInitException(
            "The Settings directory must be an existing safe directory."
        );
    }

    auto directoryIdentity =
        capturePathIdentityChain(normalizedDirectory);
    const string resolvedPath = io.candidatePath(
        normalizedDirectory,
        transactionIdentity
    );
    verifyPathIdentityChain(directoryIdentity);
    const string candidatePath = validateSettingsCandidatePath(
        normalizedDirectory,
        resolvedPath
    );
    auto candidateDirectoryIdentity =
        capturePathIdentityChain(dirName(candidatePath));

    if (preview)
    {
        return PreparedSettingsCandidate(
            candidatePath,
            transactionIdentity,
            false,
            false
        );
    }

    const string transactionKey =
        normalizedDirectory ~ "\0" ~ transactionIdentity;
    const string expectedContents = factoryFreshSettingsJson();
    if (transactionKey in preparedCandidatePaths)
    {
        if (preparedCandidatePaths[transactionKey] != candidatePath ||
            !entryExists(candidatePath, null) ||
            preparedCandidateOwners.get(candidatePath, "") != transactionKey ||
            !(candidatePath in preparedCandidateIdentities) ||
            !(candidatePath in preparedSidecarIdentities) ||
            !(transactionKey in preparedDirectoryIdentities) ||
            !(transactionKey in preparedCandidateDirectoryIdentities))
        {
            throw new PidInitException(
                "The previously prepared Settings candidate cannot be " ~
                "verified; refusing to reuse it."
            );
        }
        validateCandidateContents(candidatePath, expectedContents);
        verifyPathIdentityChain(
            preparedDirectoryIdentities[transactionKey]
        );
        verifyPathIdentityChain(
            preparedCandidateDirectoryIdentities[transactionKey]
        );
        verifyPathIdentity(
            candidatePath,
            preparedCandidateIdentities[candidatePath],
            "Settings candidate"
        );
        verifyPathIdentity(
            candidatePath ~ candidateOwnershipSuffix,
            preparedSidecarIdentities[candidatePath],
            "Settings candidate ownership sidecar"
        );
        const SettingsCandidateOwnership ownership = readCandidateOwnership(
            candidatePath ~ candidateOwnershipSuffix,
            normalizedDirectory
        );
        if (ownership.candidatePath != candidatePath ||
            ownership.transactionIdentity != transactionIdentity ||
            ownership.state != "prepared" ||
            ownership.candidateDevice !=
                identityDevice(preparedCandidateIdentities[candidatePath]) ||
            ownership.candidateInode !=
                identityInode(preparedCandidateIdentities[candidatePath]))
        {
            throw new PidInitException(
                "The repeated Settings candidate ownership evidence is " ~
                "inconsistent."
            );
        }
        return PreparedSettingsCandidate(
            candidatePath,
            transactionIdentity,
            true,
            true
        );
    }
    if (entryExists(candidatePath, null))
    {
        throw new PidInitException(
            "The Settings candidate path is already occupied."
        );
    }

    writeCandidateOwnership(
        normalizedDirectory,
        candidatePath,
        transactionIdentity,
        "preparing",
        true,
        PathIdentity.init,
        false
    );
    const PathIdentity preparingSidecarIdentity = capturePathIdentity(
        candidatePath ~ candidateOwnershipSuffix
    );
    verifyPathIdentityChain(directoryIdentity);
    verifyPathIdentityChain(candidateDirectoryIdentity);
    synchronizeSettingsDirectory(normalizedDirectory);

    auto output = File(candidatePath, "wx");
    const PathIdentity candidateIdentity =
        capturePathIdentity(candidatePath);
    verifyPathIdentity(
        candidatePath ~ candidateOwnershipSuffix,
        preparingSidecarIdentity,
        "Settings candidate ownership sidecar"
    );
    writeCandidateOwnership(
        normalizedDirectory,
        candidatePath,
        transactionIdentity,
        "writing",
        false,
        candidateIdentity,
        true
    );
    const PathIdentity writingSidecarIdentity = capturePathIdentity(
        candidatePath ~ candidateOwnershipSuffix
    );
    verifyPathIdentityChain(directoryIdentity);
    verifyPathIdentityChain(candidateDirectoryIdentity);
    verifyPathIdentity(
        candidatePath,
        candidateIdentity,
        "Settings candidate"
    );
    scope (exit) output.close();
    const auto bytes = cast(const(ubyte)[]) expectedContents;
    if (io.write is null)
    {
        output.write(expectedContents);
    }
    else
    {
        io.write(candidatePath, bytes);
    }
    if (io.flush is null)
    {
        output.flush();
    }
    else
    {
        io.flush(candidatePath);
    }

    verifyPathIdentityChain(directoryIdentity);
    verifyPathIdentityChain(candidateDirectoryIdentity);
    verifyPathIdentity(
        candidatePath,
        candidateIdentity,
        "Settings candidate"
    );
    validateCandidateContents(candidatePath, expectedContents);
    verifyPathIdentity(
        candidatePath ~ candidateOwnershipSuffix,
        writingSidecarIdentity,
        "Settings candidate ownership sidecar"
    );
    writeCandidateOwnership(
        normalizedDirectory,
        candidatePath,
        transactionIdentity,
        "prepared",
        false,
        candidateIdentity,
        true
    );
    verifyPathIdentityChain(directoryIdentity);
    verifyPathIdentityChain(candidateDirectoryIdentity);
    verifyPathIdentity(
        candidatePath,
        candidateIdentity,
        "Settings candidate"
    );
    preparedCandidateOwners[candidatePath] = transactionKey;
    preparedCandidatePaths[transactionKey] = candidatePath;
    preparedCandidateIdentities[candidatePath] = candidateIdentity;
    preparedSidecarIdentities[candidatePath] = capturePathIdentity(
        candidatePath ~ candidateOwnershipSuffix
    );
    preparedDirectoryIdentities[transactionKey] = directoryIdentity;
    preparedCandidateDirectoryIdentities[transactionKey] =
        candidateDirectoryIdentity;
    return PreparedSettingsCandidate(
        candidatePath,
        transactionIdentity,
        true,
        true
    );
}

void publishSettingsCandidate(
    const PreparedSettingsCandidate candidate,
    const string settingsDirectory,
    SettingsPublicationIo io
)
{
    if (!candidate.validated ||
        !candidate.publishable ||
        candidate.transactionIdentity.length == 0)
    {
        throw new PidInitException(
            "Only a validated, publishable Settings candidate can be published."
        );
    }

    const string normalizedDirectory = buildNormalizedPath(
        absolutePath(settingsDirectory)
    );
    validateDirectoryTargetAndAncestors(normalizedDirectory, null);
    if (!exists(normalizedDirectory) ||
        isSymlink(normalizedDirectory) ||
        !isDir(normalizedDirectory))
    {
        throw new PidInitException(
            "The Settings directory must be an existing safe directory."
        );
    }

    const string candidatePath = validateSettingsCandidatePath(
        normalizedDirectory,
        candidate.path
    );
    if (candidatePath != candidate.path)
    {
        throw new PidInitException(
            "The Settings candidate path is not in its prepared form."
        );
    }

    const string transactionKey =
        normalizedDirectory ~ "\0" ~ candidate.transactionIdentity;
    if (!(transactionKey in preparedCandidatePaths) ||
        preparedCandidatePaths[transactionKey] != candidatePath ||
        preparedCandidateOwners.get(candidatePath, "") != transactionKey ||
        !(candidatePath in preparedCandidateIdentities) ||
        !(candidatePath in preparedSidecarIdentities) ||
        !(transactionKey in preparedDirectoryIdentities) ||
        !(transactionKey in preparedCandidateDirectoryIdentities) ||
        !exists(candidatePath) ||
        !isFile(candidatePath))
    {
        throw new PidInitException(
            "The Settings candidate is not an owned, prepared candidate."
        );
    }
    const PathIdentityChain directoryIdentity =
        preparedDirectoryIdentities[transactionKey];
    const PathIdentity candidateIdentity =
        preparedCandidateIdentities[candidatePath];
    const PathIdentity sidecarIdentity =
        preparedSidecarIdentities[candidatePath];
    const PathIdentityChain candidateDirectoryIdentity =
        preparedCandidateDirectoryIdentities[transactionKey];
    verifyPathIdentityChain(directoryIdentity);
    verifyPathIdentityChain(candidateDirectoryIdentity);
    verifyPathIdentity(
        candidatePath,
        candidateIdentity,
        "Settings candidate"
    );
    verifyPathIdentity(
        candidatePath ~ candidateOwnershipSuffix,
        sidecarIdentity,
        "Settings candidate ownership sidecar"
    );
    validateCandidateContents(candidatePath, factoryFreshSettingsJson());
    const SettingsCandidateOwnership ownership = readCandidateOwnership(
        candidatePath ~ candidateOwnershipSuffix,
        normalizedDirectory
    );
    if (ownership.candidatePath != candidatePath ||
        ownership.transactionIdentity != candidate.transactionIdentity ||
        ownership.state != "prepared" ||
        ownership.candidateDevice != identityDevice(candidateIdentity) ||
        ownership.candidateInode != identityInode(candidateIdentity))
    {
        throw new PidInitException(
            "The Settings candidate ownership evidence is inconsistent."
        );
    }

    const string settingsFile = buildPath(
        normalizedDirectory,
        "settings.json"
    );
    requireMissingPublicationDestination(settingsFile);
    if (io.sameFilesystem !is null &&
        !io.sameFilesystem(candidatePath, settingsFile))
    {
        throw new PidInitException(
            "Settings publication across filesystems is not supported."
        );
    }

    int retainedCandidate = -1;
    version (linux)
    {
        retainedCandidate = openRetainedSettingsCandidate(
            candidatePath,
            candidateIdentity
        );
    }
    scope (exit) closeRetainedSettingsCandidate(retainedCandidate);
    synchronizeCandidateFile(candidatePath);
    if (io.beforePublish !is null)
    {
        io.beforePublish(settingsFile);
    }
    verifyPublicationIdentities(
        directoryIdentity,
        candidateDirectoryIdentity,
        candidatePath,
        candidateIdentity,
        candidatePath ~ candidateOwnershipSuffix,
        sidecarIdentity,
        settingsFile
    );
    version (linux)
    {
        verifyRetainedCandidatePath(
            retainedCandidate,
            candidatePath,
            candidateIdentity
        );
    }
    if (io.observeDestination !is null)
    {
        io.observeDestination(settingsFile);
    }
    verifyPublicationIdentities(
        directoryIdentity,
        candidateDirectoryIdentity,
        candidatePath,
        candidateIdentity,
        candidatePath ~ candidateOwnershipSuffix,
        sidecarIdentity,
        settingsFile
    );
    version (linux)
    {
        verifyRetainedCandidatePath(
            retainedCandidate,
            candidatePath,
            candidateIdentity
        );
    }

    version (linux)
    {
        publishWithoutReplacing(
            candidatePath,
            settingsFile,
            retainedCandidate,
            candidateIdentity,
            candidateDirectoryIdentity.identities[0],
            directoryIdentity.identities[0]
        );
    }
    else
    {
        publishWithoutReplacing(
            candidatePath,
            settingsFile,
            candidateDirectoryIdentity.identities[0],
            directoryIdentity.identities[0]
        );
    }
    verifyPathIdentityChain(directoryIdentity);
    verifyPathIdentity(
        settingsFile,
        candidateIdentity,
        "authoritative Settings destination"
    );
    if (io.observeDestination !is null)
    {
        io.observeDestination(settingsFile);
    }
    verifyPathIdentityChain(directoryIdentity);
    verifyPathIdentity(
        settingsFile,
        candidateIdentity,
        "authoritative Settings destination"
    );
    verifyPathIdentity(
        candidatePath ~ candidateOwnershipSuffix,
        sidecarIdentity,
        "Settings candidate ownership sidecar"
    );
    verifyPathIdentityChain(candidateDirectoryIdentity);
    if (io.synchronize !is null)
    {
        io.synchronize();
    }
    synchronizeSettingsDirectory(normalizedDirectory);
    markCandidatePublicationDurable(
        normalizedDirectory,
        candidatePath,
        candidate.transactionIdentity,
        candidateIdentity,
        sidecarIdentity,
        directoryIdentity
    );
    preparedSidecarIdentities[candidatePath] = capturePathIdentity(
        candidatePath ~ candidateOwnershipSuffix
    );
}

SettingsRecoveryReport recoverSettingsDirectory(
    const string settingsDirectory,
    const string primaryError,
    SettingsRecoveryIo io
)
{
    const string normalizedDirectory = buildNormalizedPath(
        absolutePath(settingsDirectory)
    );
    validateDirectoryTargetAndAncestors(normalizedDirectory, null);
    if (!exists(normalizedDirectory) ||
        isSymlink(normalizedDirectory) ||
        !isDir(normalizedDirectory))
    {
        throw new PidInitException(
            "The Settings recovery directory must be an existing safe directory."
        );
    }

    SettingsRecoveryReport report;
    report.primaryError = primaryError;
    const PathIdentityChain directoryIdentity =
        capturePathIdentityChain(normalizedDirectory);
    const string settingsFile = buildPath(
        normalizedDirectory,
        "settings.json"
    );
    const bool hasPublishedSettings = hasCompleteSettings(settingsFile);
    PathIdentity publishedSettingsIdentity;
    const bool publishedSettingsIdentityIsVerified =
        hasPublishedSettings &&
        tryCapturePathIdentity(
            settingsFile,
            publishedSettingsIdentity
        );
    bool indeterminateDurability =
        hasPublishedSettings && primaryError.length != 0;
    string[] classifiedArtifacts;

    string[] entries;
    foreach (entry; dirEntries(
        normalizedDirectory,
        SpanMode.depth,
        false
    ))
    {
        entries ~= entry.name;
    }

    foreach (artifactPath; entries)
    {
        if (!artifactPath.endsWith(candidateOwnershipSuffix))
        {
            continue;
        }

        addUnique(classifiedArtifacts, artifactPath);
        const PathIdentity sidecarIdentity =
            capturePathIdentity(artifactPath);
        const PathIdentityChain sidecarDirectoryIdentity =
            capturePathIdentityChain(dirName(artifactPath));
        SettingsCandidateOwnership ownership;
        if (!tryReadCandidateOwnership(
                artifactPath,
                normalizedDirectory,
                ownership) ||
            ownership.expectedContents != factoryFreshSettingsJson())
        {
            addUnique(report.preservedArtifacts, artifactPath);
            if (hasPublishedSettings)
            {
                indeterminateDurability = true;
            }
            continue;
        }

        addUnique(report.ownedArtifacts, artifactPath);
        addUnique(report.ownedArtifacts, ownership.candidatePath);
        const bool candidateExists =
            entryExists(ownership.candidatePath, null);
        PathIdentity candidateIdentity;
        const bool candidateIdentityIsVerified =
            candidateExists &&
            tryCapturePathIdentity(
                ownership.candidatePath,
                candidateIdentity
            ) &&
            isSafeRegularFile(ownership.candidatePath) &&
            identityDevice(candidateIdentity) ==
                ownership.candidateDevice &&
            identityInode(candidateIdentity) ==
                ownership.candidateInode;
        const bool candidateIsComplete =
            candidateIdentityIsVerified &&
            hasExactCandidateContents(
                ownership.candidatePath,
                ownership.expectedContents
            );

        if (candidateExists &&
            (!candidateIdentityIsVerified || !candidateIsComplete))
        {
            addUnique(report.preservedArtifacts, artifactPath);
            addUnique(
                report.preservedArtifacts,
                ownership.candidatePath
            );
            continue;
        }

        if (candidateExists)
        {
            addUnique(classifiedArtifacts, ownership.candidatePath);
            const string cleanupFailure = removeOwnedArtifact(
                ownership.candidatePath,
                candidateIdentity,
                capturePathIdentityChain(dirName(ownership.candidatePath)),
                directoryIdentity,
                io
            );
            if (cleanupFailure.length != 0)
            {
                appendCleanupError(report, cleanupFailure);
                addUnique(
                    report.preservedArtifacts,
                    ownership.candidatePath
                );
                addUnique(report.preservedArtifacts, artifactPath);
                continue;
            }
        }
        else if (ownership.state == "prepared" && hasPublishedSettings)
        {
            indeterminateDurability = true;
            addUnique(report.preservedArtifacts, artifactPath);
            continue;
        }
        else if (ownership.state == "prepared" &&
            !hasPublishedSettings)
        {
            // The marker identifies an abandoned preparation, but there is
            // no candidate to reconcile.
        }
        else if (ownership.state != "durable" || !hasPublishedSettings)
        {
            addUnique(report.preservedArtifacts, artifactPath);
            if (hasPublishedSettings)
            {
                indeterminateDurability = true;
            }
            continue;
        }
        else if (!publishedSettingsIdentityIsVerified ||
            identityDevice(publishedSettingsIdentity) !=
                ownership.candidateDevice ||
            identityInode(publishedSettingsIdentity) !=
                ownership.candidateInode)
        {
            indeterminateDurability = true;
            addUnique(report.preservedArtifacts, artifactPath);
            continue;
        }

        const string ownershipCleanupFailure = removeOwnedArtifact(
            artifactPath,
            sidecarIdentity,
            sidecarDirectoryIdentity,
            directoryIdentity,
            io
        );
        if (ownershipCleanupFailure.length != 0)
        {
            appendCleanupError(report, ownershipCleanupFailure);
            addUnique(report.preservedArtifacts, artifactPath);
        }
    }

    foreach (artifactPath; entries)
    {
        if (artifactPath == settingsFile ||
            classifiedArtifacts.canFind(artifactPath))
        {
            continue;
        }
        addUnique(report.preservedArtifacts, artifactPath);
    }

    if (!hasPublishedSettings)
    {
        report.outcome = SettingsRecoveryOutcome.NOT_PUBLISHED;
    }
    else if (indeterminateDurability || report.cleanupError.length != 0)
    {
        report.outcome =
            SettingsRecoveryOutcome.INDETERMINATE_DURABILITY;
    }
    else
    {
        report.outcome = SettingsRecoveryOutcome.PUBLISHED;
    }
    return report;
}

private struct SettingsCandidateOwnership
{
    string candidatePath;
    string settingsDirectory;
    string transactionIdentity;
    string expectedContents;
    string state;
    string candidateDevice;
    string candidateInode;
}

private void writeCandidateOwnership(
    const string settingsDirectory,
    const string candidatePath,
    const string transactionIdentity,
    const string state,
    bool createNew,
    PathIdentity candidateIdentity,
    bool candidateIdentityBound
)
{
    JSONValue[string] values;
    values["version"] = JSONValue(1);
    values["candidatePath"] = JSONValue(candidatePath);
    values["settingsDirectory"] = JSONValue(settingsDirectory);
    values["transactionIdentity"] = JSONValue(transactionIdentity);
    values["expectedContents"] = JSONValue(factoryFreshSettingsJson());
    values["state"] = JSONValue(state);
    values["candidateDevice"] = JSONValue(
        candidateIdentityBound ? identityDevice(candidateIdentity) : ""
    );
    values["candidateInode"] = JSONValue(
        candidateIdentityBound ? identityInode(candidateIdentity) : ""
    );
    const string ownershipContents = JSONValue(values).toPrettyString() ~ "\n";
    const string ownershipPath =
        candidatePath ~ candidateOwnershipSuffix;
    {
        auto output = File(ownershipPath, createNew ? "wx" : "w");
        scope (exit) output.close();
        output.write(ownershipContents);
        output.flush();
    }
    synchronizeCandidateFile(ownershipPath);
}

private void markCandidatePublicationDurable(
    const string settingsDirectory,
    const string candidatePath,
    const string transactionIdentity,
    PathIdentity candidateIdentity,
    PathIdentity sidecarIdentity,
    const PathIdentityChain directoryIdentity
)
{
    const string ownershipPath =
        candidatePath ~ candidateOwnershipSuffix;
    const SettingsCandidateOwnership ownership = readCandidateOwnership(
        ownershipPath,
        settingsDirectory
    );
    if (ownership.candidatePath != candidatePath ||
        ownership.transactionIdentity != transactionIdentity ||
        ownership.state != "prepared" ||
        ownership.candidateDevice != identityDevice(candidateIdentity) ||
        ownership.candidateInode != identityInode(candidateIdentity))
    {
        throw new PidInitException(
            "The published Settings candidate ownership evidence is " ~
            "inconsistent."
        );
    }
    verifyPathIdentityChain(directoryIdentity);
    verifyPathIdentity(
        ownershipPath,
        sidecarIdentity,
        "Settings candidate ownership sidecar"
    );
    writeCandidateOwnership(
        settingsDirectory,
        candidatePath,
        transactionIdentity,
        "durable",
        false,
        candidateIdentity,
        true
    );
    verifyPathIdentityChain(directoryIdentity);
    synchronizeSettingsDirectory(settingsDirectory);
}

private SettingsCandidateOwnership readCandidateOwnership(
    const string ownershipPath,
    const string settingsDirectory
)
{
    SettingsCandidateOwnership ownership;
    if (!tryReadCandidateOwnership(
            ownershipPath,
            settingsDirectory,
            ownership))
    {
        throw new PidInitException(
            "The Settings candidate ownership evidence cannot be verified."
        );
    }
    if (ownership.expectedContents != factoryFreshSettingsJson())
    {
        throw new PidInitException(
            "The Settings candidate ownership evidence has unexpected contents."
        );
    }
    return ownership;
}

private bool tryReadCandidateOwnership(
    const string ownershipPath,
    const string settingsDirectory,
    out SettingsCandidateOwnership ownership
)
{
    ownership = SettingsCandidateOwnership.init;
    if (!isSafeRegularFile(ownershipPath))
    {
        return false;
    }
    try
    {
        const JSONValue parsed = parseJSON(cast(string) read(ownershipPath));
        if (parsed.type != JSONType.object || parsed.object.length != 8)
        {
            return false;
        }
        auto values = parsed.object;
        if (!("version" in values) ||
            !("candidatePath" in values) ||
            !("settingsDirectory" in values) ||
            !("transactionIdentity" in values) ||
            !("expectedContents" in values) ||
            !("state" in values) ||
            !("candidateDevice" in values) ||
            !("candidateInode" in values) ||
            values["version"].type != JSONType.integer ||
            values["version"].integer != 1)
        {
            return false;
        }

        const string candidatePath = values["candidatePath"].str;
        const string recordedDirectory = values["settingsDirectory"].str;
        const string transactionIdentity =
            values["transactionIdentity"].str;
        const string expectedContents = values["expectedContents"].str;
        const string state = values["state"].str;
        const string candidateDevice = values["candidateDevice"].str;
        const string candidateInode = values["candidateInode"].str;
        if (transactionIdentity.length == 0 ||
            (state != "preparing" &&
                state != "writing" &&
                state != "prepared" &&
                state != "durable") ||
            ((candidateDevice.length == 0) !=
                (candidateInode.length == 0)) ||
            (state != "preparing" && candidateDevice.length == 0) ||
            recordedDirectory != settingsDirectory ||
            buildNormalizedPath(absolutePath(ownershipPath)) !=
                buildNormalizedPath(
                    absolutePath(candidatePath ~ candidateOwnershipSuffix)
                ) ||
            validateSettingsCandidatePath(
                settingsDirectory,
                candidatePath
            ) != candidatePath)
        {
            return false;
        }

        ownership = SettingsCandidateOwnership(
            candidatePath,
            recordedDirectory,
            transactionIdentity,
            expectedContents,
            state,
            candidateDevice,
            candidateInode
        );
        return true;
    }
    catch (Exception)
    {
        return false;
    }
}

private bool isSafeRegularFile(const string path)
{
    try
    {
        return exists(path) && !isSymlink(path) && isFile(path);
    }
    catch (FileException)
    {
        return false;
    }
}

private bool hasExactCandidateContents(
    const string candidatePath,
    const string expectedContents
)
{
    try
    {
        validateCandidateContents(candidatePath, expectedContents);
        return true;
    }
    catch (Exception)
    {
        return false;
    }
}

private bool hasCompleteSettings(const string settingsFile)
{
    if (!isSafeRegularFile(settingsFile))
    {
        return false;
    }
    try
    {
        const JSONValue settings = parseJSON(cast(string) read(settingsFile));
        if (settings.type != JSONType.object ||
            settings.object.length != 5 ||
            !("selectedChapter" in settings.object) ||
            !("pidTheme" in settings.object) ||
            !("showOriginalEditingReminder" in settings.object) ||
            !("customLessonSort" in settings.object) ||
            !("customProjectSort" in settings.object))
        {
            return false;
        }
        const bool reminderIsBoolean =
            settings.object["showOriginalEditingReminder"].type ==
                JSONType.true_ ||
            settings.object["showOriginalEditingReminder"].type ==
                JSONType.false_;
        return reminderIsBoolean &&
            settings.object["selectedChapter"].str.length != 0 &&
            settings.object["pidTheme"].str.length != 0 &&
            settings.object["customLessonSort"].str.length != 0 &&
            settings.object["customProjectSort"].str.length != 0;
    }
    catch (Exception)
    {
        return false;
    }
}

private struct PathIdentity
{
    ulong device;
    ulong inode;
    ulong mode;
}

private struct PathIdentityChain
{
    string[] paths;
    PathIdentity[] identities;
}

private PathIdentityChain capturePathIdentityChain(const string path)
{
    PathIdentityChain result;
    string current = buildNormalizedPath(absolutePath(path));
    while (true)
    {
        result.paths ~= current;
        result.identities ~= capturePathIdentity(current);
        const string parent = dirName(current);
        if (parent == current)
        {
            break;
        }
        current = parent;
    }
    return result;
}

private PathIdentity capturePathIdentity(const string path)
{
    PathIdentity identity;
    if (!tryCapturePathIdentity(path, identity))
    {
        throw new PidInitException(
            "A Settings path identity could not be established: " ~ path
        );
    }
    return identity;
}

private bool tryCapturePathIdentity(
    const string path,
    out PathIdentity identity
)
{
    identity = PathIdentity.init;
    version (linux)
    {
        stat_t status;
        if (lstat(toStringz(path), &status) != 0)
        {
            return false;
        }
        identity = PathIdentity(
            cast(ulong) status.st_dev,
            cast(ulong) status.st_ino,
            cast(ulong) status.st_mode
        );
        return true;
    }
    else
    {
        return false;
    }
}

private void verifyPathIdentityChain(const PathIdentityChain expected)
{
    foreach (index; 0 .. expected.paths.length)
    {
        verifyPathIdentity(
            expected.paths[index],
            expected.identities[index],
            "Settings path ancestor"
        );
    }
}

private void verifyPathIdentity(
    const string path,
    PathIdentity expected,
    const string description
)
{
    PathIdentity actual;
    if (!tryCapturePathIdentity(path, actual) ||
        !samePathIdentity(actual, expected))
    {
        throw new PidInitException(
            description ~ " changed after it was validated: " ~ path
        );
    }
}

private bool samePathIdentity(PathIdentity left, PathIdentity right)
{
    return left.device == right.device &&
        left.inode == right.inode &&
        left.mode == right.mode;
}

private string identityDevice(PathIdentity identity)
{
    return to!string(identity.device);
}

private string identityInode(PathIdentity identity)
{
    return to!string(identity.inode);
}

private void verifyPublicationIdentities(
    const PathIdentityChain directoryIdentity,
    const PathIdentityChain candidateDirectoryIdentity,
    const string candidatePath,
    PathIdentity candidateIdentity,
    const string ownershipPath,
    PathIdentity ownershipIdentity,
    const string settingsFile
)
{
    verifyPathIdentityChain(directoryIdentity);
    verifyPathIdentityChain(candidateDirectoryIdentity);
    verifyPathIdentity(
        candidatePath,
        candidateIdentity,
        "Settings candidate"
    );
    verifyPathIdentity(
        ownershipPath,
        ownershipIdentity,
        "Settings candidate ownership sidecar"
    );
    requireMissingPublicationDestination(settingsFile);
}

version (linux)
private int openRetainedSettingsCandidate(
    const string candidatePath,
    PathIdentity expected
)
{
    const int descriptor = open(
        toStringz(candidatePath),
        O_RDONLY | O_NOFOLLOW | O_CLOEXEC
    );
    if (descriptor < 0)
    {
        throw new PidInitException(
            "Could not retain the validated Settings candidate."
        );
    }
    if (!descriptorHasPathIdentity(descriptor, expected))
    {
        close(descriptor);
        throw new PidInitException(
            "The Settings candidate changed before it could be retained."
        );
    }
    return descriptor;
}

version (linux)
private void verifyRetainedCandidatePath(
    int descriptor,
    const string candidatePath,
    PathIdentity expected
)
{
    if (!descriptorHasPathIdentity(descriptor, expected))
    {
        throw new PidInitException(
            "The retained Settings candidate identity changed."
        );
    }
    verifyPathIdentity(
        candidatePath,
        expected,
        "Settings candidate"
    );
}

version (linux)
private bool descriptorHasPathIdentity(
    int descriptor,
    PathIdentity expected
)
{
    stat_t status;
    return fstat(descriptor, &status) == 0 &&
        samePathIdentity(
            PathIdentity(
                cast(ulong) status.st_dev,
                cast(ulong) status.st_ino,
                cast(ulong) status.st_mode
            ),
            expected
        );
}

private void closeRetainedSettingsCandidate(int descriptor)
{
    version (linux)
    {
        if (descriptor >= 0)
        {
            close(descriptor);
        }
    }
}

version (linux)
private int openRetainedRecoveryArtifact(
    const string artifactPath,
    PathIdentity expected
)
{
    const int descriptor = open(
        toStringz(artifactPath),
        O_RDONLY | O_NOFOLLOW | O_CLOEXEC
    );
    if (descriptor < 0)
    {
        throw new PidInitException(
            "Could not retain the verified Settings recovery artifact."
        );
    }
    if (!descriptorHasPathIdentity(descriptor, expected))
    {
        close(descriptor);
        throw new PidInitException(
            "The Settings recovery artifact changed before retention."
        );
    }
    return descriptor;
}

version (linux)
private void verifyRetainedRecoveryArtifactPath(
    int descriptor,
    const string artifactPath,
    PathIdentity expected
)
{
    if (!descriptorHasPathIdentity(descriptor, expected))
    {
        throw new PidInitException(
            "The retained Settings recovery artifact identity changed."
        );
    }
    verifyPathIdentity(
        artifactPath,
        expected,
        "Settings recovery artifact"
    );
}

private void closeRetainedRecoveryArtifact(int descriptor)
{
    version (linux)
    {
        if (descriptor >= 0)
        {
            close(descriptor);
        }
    }
}

private void requireMissingPublicationDestination(const string settingsFile)
{
    if (entryExists(settingsFile, null))
    {
        throw new PidInitException(
            "The authoritative Settings destination is already occupied."
        );
    }
}

private void unlinkRecoveryArtifact(
    const string artifactPath,
    const PathIdentityChain directoryIdentity,
    int retainedArtifact,
    PathIdentity artifactIdentity
)
{
    version (linux)
    {
        const int directory = open(
            toStringz(directoryIdentity.paths[0]),
            O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        );
        if (directory < 0)
        {
            throw new PidInitException(
                "Could not open the Settings cleanup directory safely."
            );
        }
        scope (exit) close(directory);
        stat_t status;
        if (fstat(directory, &status) != 0 ||
            !samePathIdentity(
                PathIdentity(
                    cast(ulong) status.st_dev,
                    cast(ulong) status.st_ino,
                    cast(ulong) status.st_mode
                ),
                directoryIdentity.identities[0]
            ))
        {
            throw new PidInitException(
                "The Settings cleanup directory identity changed."
            );
        }
        version (linux)
        {
            verifyRetainedRecoveryArtifactPath(
                retainedArtifact,
                artifactPath,
                artifactIdentity
            );
        }
        if (unlinkat(
                directory,
                toStringz(baseName(artifactPath)),
                0
            ) != 0)
        {
            throw new PidInitException(
                "Could not remove the verified Settings recovery artifact."
            );
        }
    }
    else
    {
        throw new PidInitException(
            "Identity-safe Settings cleanup is unsupported on this platform."
        );
    }
}

private string removeOwnedArtifact(
    const string artifactPath,
    PathIdentity artifactIdentity,
    const PathIdentityChain artifactDirectoryIdentity,
    const PathIdentityChain settingsDirectoryIdentity,
    SettingsRecoveryIo io
)
{
    try
    {
        int retainedArtifact = -1;
        version (linux)
        {
            retainedArtifact = openRetainedRecoveryArtifact(
                artifactPath,
                artifactIdentity
            );
        }
        scope (exit) closeRetainedRecoveryArtifact(retainedArtifact);
        if (io.beforeCleanup !is null)
        {
            io.beforeCleanup(artifactPath);
        }
        verifyPathIdentityChain(settingsDirectoryIdentity);
        verifyPathIdentityChain(artifactDirectoryIdentity);
        verifyPathIdentity(
            artifactPath,
            artifactIdentity,
            "Settings recovery artifact"
        );
        version (linux)
        {
            verifyRetainedRecoveryArtifactPath(
                retainedArtifact,
                artifactPath,
                artifactIdentity
            );
        }
        if (io.cleanup is null)
        {
            unlinkRecoveryArtifact(
                artifactPath,
                artifactDirectoryIdentity,
                retainedArtifact,
                artifactIdentity
            );
        }
        else
        {
            io.cleanup(artifactPath);
        }
        return "";
    }
    catch (Exception error)
    {
        return error.msg.length == 0
            ? "Settings recovery cleanup failed."
            : error.msg;
    }
}

private void appendCleanupError(
    ref SettingsRecoveryReport report,
    const string error
)
{
    if (report.cleanupError.length == 0)
    {
        report.cleanupError = error;
    }
    else
    {
        report.cleanupError ~= "\n" ~ error;
    }
}

private void addUnique(ref string[] values, const string value)
{
    if (!values.canFind(value))
    {
        values ~= value;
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
    bool delegate(string) symlinkProbe,
    SettingsCandidateIo settingsCandidateIo,
    SettingsPublicationIo settingsPublicationIo,
    SettingsRecoveryIo settingsRecoveryIo,
    void delegate(SettingsRecoveryReport) settingsRecoveryObserver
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
            reconcileSettingsAtStartup(
                paths.settingsFile,
                settingsRecoveryIo,
                settingsRecoveryObserver
            );
            try
            {
                initializeSettingsFile(
                    paths.settingsFile,
                    settingsCandidateIo,
                    settingsPublicationIo
                );
            }
            catch (Exception primaryError)
            {
                throw settingsRecoveryFailure(
                    paths.settingsFile,
                    primaryError.msg,
                    settingsRecoveryIo,
                    settingsRecoveryObserver
                );
            }
        }
        else
        {
            mkdir(operation.path);
        }
    }
}

private void reconcileSettingsAtStartup(
    const string settingsFile,
    SettingsRecoveryIo recoveryIo,
    void delegate(SettingsRecoveryReport) recoveryObserver
)
{
    auto report = recoverSettingsDirectory(
        dirName(settingsFile),
        "",
        recoveryIo
    );
    const bool unresolvedOwnedArtifacts =
        hasUnresolvedOwnedArtifacts(report);
    if (report.cleanupError.length != 0 ||
        unresolvedOwnedArtifacts)
    {
        report.primaryError =
            "Startup Settings reconciliation failed before preparation.";
        if (recoveryObserver !is null)
        {
            recoveryObserver(report);
        }
        throw new PidInitException(
            formatSettingsRecoveryFailure(report.primaryError, report)
        );
    }
    if (report.outcome != SettingsRecoveryOutcome.NOT_PUBLISHED)
    {
        throw new PidInitException(
            "Startup Settings reconciliation did not establish " ~
            "NOT_PUBLISHED state."
        );
    }
    if (recoveryObserver !is null)
    {
        recoveryObserver(report);
    }
}

private bool hasUnresolvedOwnedArtifacts(SettingsRecoveryReport report)
{
    foreach (artifact; report.ownedArtifacts)
    {
        if (report.preservedArtifacts.canFind(artifact))
        {
            return true;
        }
    }
    return false;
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

private void initializeSettingsFile(
    const string path,
    SettingsCandidateIo candidateIo,
    SettingsPublicationIo publicationIo
)
{
    if (candidateIo.candidatePath is null)
    {
        candidateIo.candidatePath = (
            string directory,
            string identity
        ) => buildPath(directory, identity ~ ".candidate");
    }
    const string settingsDirectory = dirName(path);
    const string transactionIdentity =
        "pid-init-" ~ randomUUID().toString();
    const PreparedSettingsCandidate candidate = prepareSettingsCandidate(
        settingsDirectory,
        transactionIdentity,
        candidateIo
    );
    if (!candidate.validated || !candidate.publishable)
    {
        throw new PidInitException(
            "The prepared Settings candidate is not publishable."
        );
    }
    publishSettingsCandidate(
        candidate,
        settingsDirectory,
        publicationIo
    );
}

private PidInitException settingsRecoveryFailure(
    const string settingsFile,
    const string primaryError,
    SettingsRecoveryIo recoveryIo,
    void delegate(SettingsRecoveryReport) recoveryObserver
)
{
    const string settingsDirectory = dirName(settingsFile);
    try
    {
        auto report = recoverSettingsDirectory(
            settingsDirectory,
            primaryError,
            recoveryIo
        );
        if (recoveryObserver !is null)
        {
            recoveryObserver(report);
        }
        return new PidInitException(
            formatSettingsRecoveryFailure(primaryError, report)
        );
    }
    catch (Exception recoveryError)
    {
        return new PidInitException(
            primaryError ~
            "\nSettings recovery failed: " ~ recoveryError.msg
        );
    }
}

private string formatSettingsRecoveryFailure(
    const string primaryError,
    SettingsRecoveryReport report
)
{
    string message = primaryError ~
        "\nSettings recovery outcome: " ~
        recoveryOutcomeText(report.outcome);
    if (report.cleanupError.length != 0)
    {
        message ~= "\nSettings cleanup error: " ~ report.cleanupError;
    }
    return message;
}

private string recoveryOutcomeText(SettingsRecoveryOutcome outcome)
{
    final switch (outcome)
    {
        case SettingsRecoveryOutcome.NOT_PUBLISHED:
            return "NOT_PUBLISHED";
        case SettingsRecoveryOutcome.PUBLISHED:
            return "PUBLISHED";
        case SettingsRecoveryOutcome.INDETERMINATE_DURABILITY:
            return "INDETERMINATE_DURABILITY";
    }
}

private string validateSettingsCandidatePath(
    const string normalizedDirectory,
    const string path
)
{
    if (path.length == 0)
    {
        throw new PidInitException(
            "The candidate path resolver returned an empty path."
        );
    }
    const string candidatePath = buildNormalizedPath(absolutePath(path));
    const string relativeCandidate = relativePath(
        candidatePath,
        normalizedDirectory
    );
    if (relativeCandidate == "." ||
        relativeCandidate == ".." ||
        relativeCandidate.startsWith(".." ~ dirSeparator) ||
        candidatePath == buildNormalizedPath(
            buildPath(normalizedDirectory, "settings.json")
        ))
    {
        throw new PidInitException(
            "The Settings candidate must be a separate file inside the " ~
            "Settings directory."
        );
    }
    validateFileTargetAndAncestors(candidatePath, null);
    return candidatePath;
}

private string factoryFreshSettingsJson()
{
    JSONValue[string] defaults;
    defaults["selectedChapter"] = JSONValue(
        cast(string) FactoryFreshDefault.selectedChapter
    );
    defaults["pidTheme"] = JSONValue(
        toLower(cast(string) FactoryFreshDefault.theme)
    );
    defaults["showOriginalEditingReminder"] =
        JSONValue(originalEditingWarning);
    defaults["customLessonSort"] = JSONValue(
        cast(string) FactoryFreshDefault.customLessonSort
    );
    defaults["customProjectSort"] = JSONValue(
        cast(string) FactoryFreshDefault.customProjectSort
    );
    return JSONValue(defaults).toPrettyString() ~ "\n";
}

private void synchronizeCandidateFile(const string path)
{
    version (linux)
    {
        synchronizePosixPath(path, O_RDWR);
    }
    else version (Windows)
    {
        auto fileName = toUTF16z(path);
        auto handle = CreateFileW(
            fileName,
            0x40000000,
            0x00000007,
            null,
            3,
            0x00000080,
            null
        );
        if (handle == cast(void*) -1)
        {
            throw new PidInitException(
                "Could not open the Settings candidate for synchronization."
            );
        }
        scope (exit) CloseHandle(handle);
        if (FlushFileBuffers(handle) == 0)
        {
            throw new PidInitException(
                "Could not synchronize the Settings candidate."
            );
        }
    }
    else
    {
        throw new PidInitException(
            "Durable Settings publication is unsupported on this platform."
        );
    }
}

version (linux)
{
    private void publishWithoutReplacing(
        const string candidatePath,
        const string settingsFile,
        int retainedCandidate,
        PathIdentity candidateIdentity,
        PathIdentity candidateDirectoryIdentity,
        PathIdentity settingsDirectoryIdentity
    )
    {
        enum uint noReplace = 1;
        const string candidateDirectory = dirName(candidatePath);
        const string settingsDirectory = dirName(settingsFile);
        const int sourceDirectory = open(
            toStringz(candidateDirectory),
            O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        );
        if (sourceDirectory < 0)
        {
            throw new PidInitException(
                "Could not open the Settings candidate directory safely."
            );
        }
        scope (exit) close(sourceDirectory);
        const int destinationDirectory = open(
            toStringz(settingsDirectory),
            O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        );
        if (destinationDirectory < 0)
        {
            throw new PidInitException(
                "Could not open the Settings publication directory safely."
            );
        }
        scope (exit) close(destinationDirectory);
        stat_t sourceStatus;
        stat_t destinationStatus;
        if (fstat(sourceDirectory, &sourceStatus) != 0 ||
            !samePathIdentity(
                PathIdentity(
                    cast(ulong) sourceStatus.st_dev,
                    cast(ulong) sourceStatus.st_ino,
                    cast(ulong) sourceStatus.st_mode
                ),
                candidateDirectoryIdentity
            ) ||
            fstat(destinationDirectory, &destinationStatus) != 0 ||
            !samePathIdentity(
                PathIdentity(
                    cast(ulong) destinationStatus.st_dev,
                    cast(ulong) destinationStatus.st_ino,
                    cast(ulong) destinationStatus.st_mode
                ),
                settingsDirectoryIdentity
            ))
        {
            throw new PidInitException(
                "The Settings publication directory identity changed."
            );
        }
        verifyRetainedCandidatePath(
            retainedCandidate,
            candidatePath,
            candidateIdentity
        );
        if (renameat2(
            sourceDirectory,
            toStringz(baseName(candidatePath)),
            destinationDirectory,
            toStringz(baseName(settingsFile)),
            noReplace
        ) != 0)
        {
            throw new PidInitException(
                "Atomic no-overwrite Settings publication failed."
            );
        }
    }
}
else
{
    private void publishWithoutReplacing(
        const string candidatePath,
        const string settingsFile,
        PathIdentity candidateDirectoryIdentity,
        PathIdentity settingsDirectoryIdentity
    )
    {
        version (Windows)
        {
            enum uint writeThrough = 0x00000008;
            auto existingPath = toUTF16z(candidatePath);
            auto newPath = toUTF16z(settingsFile);
            if (MoveFileExW(existingPath, newPath, writeThrough) == 0)
            {
                throw new PidInitException(
                    "Atomic no-overwrite Settings publication failed."
                );
            }
        }
        else
        {
            throw new PidInitException(
                "Atomic no-overwrite Settings publication is unsupported on " ~
                "this platform."
            );
        }
    }
}

private void synchronizeSettingsDirectory(const string path)
{
    version (linux)
    {
        synchronizePosixPath(path, O_RDONLY);
    }
    else version (Windows)
    {
        // MoveFileExW was requested to write through before returning.
    }
    else
    {
        throw new PidInitException(
            "Durable Settings publication is unsupported on this platform."
        );
    }
}

version (linux)
private void synchronizePosixPath(const string path, int flags)
{
    int file = open(
        toStringz(path),
        flags | O_NOFOLLOW | O_CLOEXEC
    );
    if (file < 0)
    {
        throw new PidInitException(
            "Could not open a Settings publication path for synchronization."
        );
    }
    scope (exit)
    {
        if (file >= 0)
        {
            close(file);
        }
    }
    if (fsync(file) != 0)
    {
        throw new PidInitException(
            "Could not synchronize a Settings publication path."
        );
    }
    if (close(file) != 0)
    {
        file = -1;
        throw new PidInitException(
            "Could not close a synchronized Settings publication path."
        );
    }
    file = -1;
}

private void validateCandidateContents(
    const string candidatePath,
    const string expectedContents
)
{
    const string contents = cast(string) read(candidatePath);
    const JSONValue parsed = parseJSON(contents);
    if (parsed.type != JSONType.object ||
        parsed.object.length != 5 ||
        contents != expectedContents)
    {
        throw new PidInitException(
            "The prepared Settings candidate is incomplete or invalid."
        );
    }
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
