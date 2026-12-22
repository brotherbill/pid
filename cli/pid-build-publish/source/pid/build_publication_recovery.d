module pid.build_publication_recovery;

import pid.generated_artifacts :
    PidGeneratedArtifactValidationStatus,
    PidGeneratedArtifactsValidator,
    PidLogicalArtifactDescriptor;
import std.algorithm : canFind, sort;
import std.conv : to;
import std.digest : LetterCase, toHexString;
import std.digest.sha : SHA256, digest;
import std.file :
    SpanMode,
    dirEntries,
    exists,
    isDir,
    isFile,
    isSymlink,
    read;
import std.json : JSONOptions, JSONType, JSONValue, parseJSON;
import std.path : baseName, buildPath, isAbsolute, relativePath;
import std.string : startsWith, toStringz;

version (linux)
{
    import core.stdc.errno : ENOENT, ELOOP, errno;
    import core.sys.linux.sys.file : LOCK_EX, LOCK_NB, flock;
    import core.sys.linux.fs : RENAME_NOREPLACE;
    import core.sys.posix.fcntl :
        O_CLOEXEC,
        O_CREAT,
        O_DIRECTORY,
        O_EXCL,
        O_NOFOLLOW,
        O_RDONLY,
        O_RDWR,
        open,
        openat;
    import core.sys.posix.stdio : renameat;
    import core.sys.posix.sys.stat : fstat, stat_t;
    import core.sys.posix.unistd : close, fsync, unlinkat;

    private enum int AT_REMOVEDIR = 0x200;

    extern (C) int renameat2(
        int oldDirectory,
        const(char)* oldPath,
        int newDirectory,
        const(char)* newPath,
        uint flags
    );
}

enum PidBuildRollbackBoundary
{
    afterProjectOpen,
    afterLockAcquire,
    beforeReturnNewToStaging,
    afterReturnNewToStaging,
    beforeRestoreOriginal,
    afterRestoreOriginal,
    beforeDeleteStaged,
    afterDeleteClaim,
    afterDeleteStaged,
    duringTransactionCleanup,
    afterTransactionCleanup,
    beforeJournalRemoval,
    afterJournalRemoval
}

enum PidBuildRecoveryStatus
{
    rolledBack,
    refused,
    interrupted,
    failed,
    nothingToRecover
}

struct PidBuildPublicationPaths
{
    string projectRoot;
}

struct PidBuildRecoveryReport
{
    PidBuildRecoveryStatus status;
    string diagnostic;
}

struct PidBuildPublicationRecovery
{
    PidBuildPublicationPaths paths;
    void delegate(PidBuildRollbackBoundary) checkBoundary;
    void delegate(string operation) checkSynchronization;

    PidBuildRecoveryReport recover()
    {
        version (linux)
        {
            return recoverLinux();
        }
        else
        {
            return report(
                PidBuildRecoveryStatus.refused,
                "Linux build-publication recovery is unsupported."
            );
        }
    }

    version (linux)
    private PidBuildRecoveryReport recoverLinux()
    {
        try
        {
            if (!isAbsolute(paths.projectRoot))
            {
                return report(
                    PidBuildRecoveryStatus.refused,
                    "Project root must be absolute."
                );
            }
            const projectFd = open(
                paths.projectRoot.toStringz,
                O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
            );
            if (projectFd < 0)
            {
                return report(
                    PidBuildRecoveryStatus.refused,
                    "Project root is unavailable or unsafe."
                );
            }
            scope (exit) close(projectFd);

            stat_t projectStatus;
            if (fstat(projectFd, &projectStatus) != 0 ||
                !isDirectory(projectStatus))
            {
                return report(
                    PidBuildRecoveryStatus.refused,
                    "Project root identity is invalid."
                );
            }

            boundary(PidBuildRollbackBoundary.afterProjectOpen);
            int lockFd = openat(
                projectFd,
                ".pid-build.lock".toStringz,
                O_RDWR | O_NOFOLLOW | O_CLOEXEC
            );
            if (lockFd < 0)
            {
                lockFd = openat(
                    projectFd,
                    ".pid-build.lock".toStringz,
                    O_RDWR | O_NOFOLLOW | O_CLOEXEC | O_CREAT | O_EXCL,
                    384
                );
                if (lockFd < 0)
                {
                    return report(
                        PidBuildRecoveryStatus.refused,
                        "Persistent project build lock is missing or unsafe."
                    );
                }
            }
            scope (exit) close(lockFd);
            if (flock(lockFd, LOCK_EX | LOCK_NB) != 0)
            {
                return report(
                    PidBuildRecoveryStatus.refused,
                    "Another project build or recovery owns the lock."
                );
            }
            stat_t lockStatus;
            if (fstat(lockFd, &lockStatus) != 0 || !isRegular(lockStatus))
            {
                return report(
                    PidBuildRecoveryStatus.refused,
                    "Persistent project build lock identity is invalid."
                );
            }
            boundary(PidBuildRollbackBoundary.afterLockAcquire);
            if (!samePathIdentity(
                    projectFd,
                    ".pid-build.lock",
                    lockStatus
                ))
            {
                return report(
                    PidBuildRecoveryStatus.refused,
                    "Persistent project build lock pathname changed."
                );
            }

            const journalExists = pathStateAt(
                projectFd,
                ".pid-build-publication.json"
            );
            const journalDeletionClaimExists = pathStateAt(
                projectFd,
                ".pid-build-publication.json.delete-claim"
            );
            const temporaryJournalExists = pathStateAt(
                projectFd,
                ".pid-build-publication.json.tmp"
            );
            const transactionNames = transactionEntriesAt(projectFd);
            if (
                journalExists.kind == PathKind.absent &&
                journalDeletionClaimExists.kind == PathKind.absent &&
                temporaryJournalExists.kind == PathKind.absent &&
                transactionNames.length == 0
            )
            {
                return report(
                    PidBuildRecoveryStatus.nothingToRecover,
                    "No build-publication recovery evidence exists."
                );
            }
            if (
                !(
                    journalExists.kind == PathKind.regular &&
                    journalDeletionClaimExists.kind == PathKind.absent
                    ||
                    journalExists.kind == PathKind.absent &&
                    journalDeletionClaimExists.kind == PathKind.regular
                ) ||
                temporaryJournalExists.kind != PathKind.absent
            )
            {
                return report(
                    PidBuildRecoveryStatus.refused,
                    "Build-publication journal evidence is unsafe or ambiguous."
                );
            }

            const journalPath =
                journalExists.kind == PathKind.regular
                ? ".pid-build-publication.json"
                : ".pid-build-publication.json.delete-claim";
            const journalState =
                journalExists.kind == PathKind.regular
                ? journalExists
                : journalDeletionClaimExists;
            const journalText = readRegularAt(
                projectFd,
                journalPath
            );
            JSONValue json;
            try
            {
                rejectDuplicateJsonKeys(journalText);
                json = parseJSON(journalText, JSONOptions.strictParsing);
            }
            catch (DuplicateJsonKeyException)
            {
                return report(
                    PidBuildRecoveryStatus.refused,
                    "Build-publication journal contains duplicate keys."
                );
            }
            catch (Exception error)
            {
                return report(
                    PidBuildRecoveryStatus.refused,
                    "Build-publication journal is malformed: " ~ error.msg
                );
            }

            Journal journal;
            try
            {
                journal = parseJournal(json);
            }
            catch (Exception error)
            {
                return report(
                    PidBuildRecoveryStatus.refused,
                    "Build-publication journal is unsupported: " ~ error.msg
                );
            }
            if (journal.phase != "prepared")
            {
                return report(
                    PidBuildRecoveryStatus.refused,
                    "Only prepared build-publication transactions can roll back."
                );
            }
            if (journal.lock.device != cast(ulong) lockStatus.st_dev ||
                journal.lock.inode != cast(ulong) lockStatus.st_ino)
            {
                return report(
                    PidBuildRecoveryStatus.refused,
                    "Persistent build lock identity changed."
                );
            }

            JSONValue manifest;
            try
            {
                rejectDuplicateJsonKeys(readRegularAt(
                    projectFd,
                    ".pid-project.json"
                ));
                manifest = parseJSON(
                    readRegularAt(projectFd, ".pid-project.json"),
                    JSONOptions.strictParsing
                );
            }
            catch (Exception)
            {
                return report(
                    PidBuildRecoveryStatus.refused,
                    "Authoritative project manifest is invalid."
                );
            }
            if (
                manifest.type != JSONType.object ||
                ("id" in manifest.object) is null ||
                manifest["id"].type != JSONType.string ||
                manifest["id"].str != journal.projectId
            )
            {
                return report(
                    PidBuildRecoveryStatus.refused,
                    "Journal project identity does not match the project manifest."
                );
            }
            if (
                journal.projectDirectory.device !=
                    cast(ulong) projectStatus.st_dev ||
                journal.projectDirectory.inode !=
                    cast(ulong) projectStatus.st_ino
            )
            {
                return report(
                    PidBuildRecoveryStatus.refused,
                    "Project directory identity changed."
                );
            }

            if (transactionNames.length != 0)
            {
                if (
                    transactionNames.length != 1 ||
                    transactionNames[0] != journal.transactionDirectory
                )
                {
                    return report(
                        PidBuildRecoveryStatus.refused,
                        "Unexpected transaction directory evidence exists."
                    );
                }
            }
            const expectedExecutable = manifest["name"].type ==
                    JSONType.string
                ? manifest["name"].str
                : "";
            if (expectedExecutable.length == 0)
            {
                return report(
                    PidBuildRecoveryStatus.refused,
                    "Authoritative project output name is unavailable."
                );
            }

            int transactionFd = -1;
            int stagingFd = -1;
            int backupFd = -1;
            const transactionState = pathStateAt(
                projectFd,
                journal.transactionDirectory
            );
            if (transactionState.kind != PathKind.absent)
            {
                if (transactionState.kind != PathKind.directory)
                {
                    return report(
                        PidBuildRecoveryStatus.refused,
                        "Transaction directory is not a safe directory."
                    );
                }
                transactionFd = openat(
                    projectFd,
                    journal.transactionDirectory.toStringz,
                    O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
                );
                if (transactionFd < 0)
                {
                    return report(
                        PidBuildRecoveryStatus.refused,
                        "Transaction directory could not be opened safely."
                    );
                }
                stat_t transactionStatus;
                if (
                    fstat(transactionFd, &transactionStatus) != 0 ||
                    !isDirectory(transactionStatus) ||
                    journal.transactionIdentity.device !=
                        cast(ulong) transactionStatus.st_dev ||
                    journal.transactionIdentity.inode !=
                        cast(ulong) transactionStatus.st_ino
                )
                {
                    close(transactionFd);
                    return report(
                        PidBuildRecoveryStatus.refused,
                        "Transaction directory identity changed."
                    );
                }
                stagingFd = openat(
                    transactionFd,
                    "staging".toStringz,
                    O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
                );
                backupFd = openat(
                    transactionFd,
                    "backup".toStringz,
                    O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
                );
                if (
                    (stagingFd < 0 &&
                        pathStateAt(transactionFd, "staging").kind !=
                            PathKind.absent) ||
                    (backupFd < 0 &&
                        pathStateAt(transactionFd, "backup").kind !=
                            PathKind.absent)
                )
                {
                    closeOptional(stagingFd);
                    closeOptional(backupFd);
                    close(transactionFd);
                    return report(
                        PidBuildRecoveryStatus.refused,
                        "Transaction staging or backup directory is unsafe."
                    );
                }
                if (
                    !transactionContentsOwned(
                        transactionFd,
                        journal
                    )
                )
                {
                    closeOptional(stagingFd);
                    closeOptional(backupFd);
                    close(transactionFd);
                    return report(
                        PidBuildRecoveryStatus.refused,
                        "Transaction contains unexpected evidence."
                    );
                }
            }
            scope (exit)
            {
                closeOptional(stagingFd);
                closeOptional(backupFd);
                closeOptional(transactionFd);
            }

            ArtifactState[] states;
            foreach (artifact; journal.artifacts)
            {
                if (!journalDestinationOwned(
                        artifact,
                        expectedExecutable
                    ))
                {
                    return report(
                        PidBuildRecoveryStatus.refused,
                        "Journal destination ownership is invalid for " ~
                            artifact.kind ~ "."
                    );
                }
                const state = inspectArtifact(
                    projectFd,
                    transactionFd,
                    stagingFd,
                    backupFd,
                    artifact
                );
                if (state.transition == RollbackTransition.unknown)
                {
                    return report(
                        PidBuildRecoveryStatus.refused,
                        "Artifact " ~ artifact.kind ~
                            " has unknown recovery evidence: " ~
                            state.diagnostic
                    );
                }
                states ~= state;
            }
            foreach (index, artifact; journal.artifacts)
            {
                if (
                    artifact.kind == "registration" &&
                    artifact.previousExisted &&
                    !validatePreviousRegistration(
                        projectFd,
                        transactionFd,
                        backupFd,
                        journal,
                        artifact,
                        journal.projectId
                    )
                )
                {
                    return report(
                        PidBuildRecoveryStatus.refused,
                        "Previous generated-artifact registration is invalid."
                    );
                }
            }

            string mutationFailure;
            foreach (index, state; states)
            {
                auto result = rollbackArtifact(
                    projectFd,
                    transactionFd,
                    stagingFd,
                    backupFd,
                    journal.artifacts[index],
                    state
                );
                if (result.status == PidBuildRecoveryStatus.interrupted)
                {
                    return result;
                }
                if (result.status != PidBuildRecoveryStatus.rolledBack)
                {
                    return result;
                }
            }

            foreach (artifact; journal.artifacts)
            {
                if (!destinationHasPrevious(
                        projectFd,
                        artifact,
                        journal.projectId
                    ))
                {
                    return report(
                        PidBuildRecoveryStatus.failed,
                        "Rollback verification failed for " ~ artifact.kind ~ "."
                    );
                }
            }

            if (transactionFd >= 0)
            {
                boundary(PidBuildRollbackBoundary.duringTransactionCleanup);
                stat_t retainedTransaction;
                stat_t retainedStaging;
                stat_t retainedBackup;
                if (
                    fstat(transactionFd, &retainedTransaction) != 0 ||
                    !samePathIdentity(
                        projectFd,
                        journal.transactionDirectory,
                        retainedTransaction
                    )
                )
                {
                    return report(
                        PidBuildRecoveryStatus.refused,
                        "Transaction directory pathname changed before cleanup."
                    );
                }
                if (
                    stagingFd >= 0 &&
                    (fstat(stagingFd, &retainedStaging) != 0 ||
                        !samePathIdentity(
                            transactionFd,
                            "staging",
                            retainedStaging
                        ))
                )
                {
                    return report(
                        PidBuildRecoveryStatus.refused,
                        "Staging directory pathname changed before cleanup."
                    );
                }
                if (
                    backupFd >= 0 &&
                    (fstat(backupFd, &retainedBackup) != 0 ||
                        !samePathIdentity(
                            transactionFd,
                            "backup",
                            retainedBackup
                        ))
                )
                {
                    return report(
                        PidBuildRecoveryStatus.refused,
                        "Backup directory pathname changed before cleanup."
                    );
                }
                if (!removeEmptyTransaction(
                        projectFd,
                        transactionFd,
                        stagingFd,
                        backupFd,
                        journal.transactionDirectory
                    ))
                {
                    return report(
                        PidBuildRecoveryStatus.refused,
                        "Transaction cleanup evidence is not fully owned."
                    );
                }
                closeOptional(stagingFd);
                closeOptional(backupFd);
                closeOptional(transactionFd);
                stagingFd = -1;
                backupFd = -1;
                transactionFd = -1;
                synchronizeDirectory(projectFd, "project-after-transaction-cleanup");
                boundary(
                    PidBuildRollbackBoundary.afterTransactionCleanup
                );
            }
            else
            {
                boundary(
                    PidBuildRollbackBoundary.afterTransactionCleanup
                );
            }

            boundary(PidBuildRollbackBoundary.beforeJournalRemoval);
            const journalDeletion = deleteVerifiedFile(
                projectFd,
                journalPath,
                projectFd,
                ".pid-build-publication.json.delete-claim",
                Identity(
                    cast(ulong) journalState.identity.st_dev,
                    cast(ulong) journalState.identity.st_ino,
                    cast(ulong) journalState.identity.st_size,
                    journalState.digest
                ),
                "",
                "project-after-journal-removal",
                checkBoundary,
                checkSynchronization
            );
            if (journalDeletion.length != 0)
            {
                return report(
                    PidBuildRecoveryStatus.refused,
                    journalDeletion
                );
            }
            boundary(PidBuildRollbackBoundary.afterJournalRemoval);
            return report(
                PidBuildRecoveryStatus.rolledBack,
                "Prepared build publication was rolled back."
            );
        }
        catch (RecoveryInterruptedException error)
        {
            return report(
                PidBuildRecoveryStatus.interrupted,
                error.msg
            );
        }
        catch (Exception error)
        {
            return report(
                PidBuildRecoveryStatus.failed,
                "Build-publication recovery failed: " ~ error.msg
            );
        }
    }

    version (linux)
    private void boundary(PidBuildRollbackBoundary value)
    {
        if (checkBoundary is null)
        {
            return;
        }

        try
        {
            checkBoundary(value);
        }
        catch (Exception error)
        {
            throw new RecoveryInterruptedException(
                "Recovery interrupted at " ~ value.to!string ~
                    ": " ~ error.msg
            );
        }
    }

    version (linux)
    private void synchronizeDirectory(int descriptor, string operation)
    {
        if (checkSynchronization !is null)
        {
            checkSynchronization(operation);
        }
        syncDirectory(descriptor);
    }

    version (linux)
    private PidBuildRecoveryReport rollbackArtifact(
        int projectFd,
        int transactionFd,
        int stagingFd,
        int backupFd,
        JournalArtifact artifact,
        ArtifactState state
    )
    {
        const destination = artifact.destination;
        const stagedName = stagedFileName(artifact.kind);
        const backupName = backupFileName(artifact.kind);
        final switch (state.transition)
        {
            case RollbackTransition.terminalPrevious:
                if (state.quarantinePresent)
                {
                    boundary(PidBuildRollbackBoundary.beforeDeleteStaged);
                    const verifiedDelete = deleteQuarantinedNew(
                        transactionFd,
                        artifact,
                        "transaction-after-quarantine-delete",
                        checkBoundary,
                        checkSynchronization
                    );
                    if (verifiedDelete.length != 0)
                    {
                        return report(
                            PidBuildRecoveryStatus.refused,
                            verifiedDelete
                        );
                    }
                    boundary(PidBuildRollbackBoundary.afterDeleteStaged);
                }
                if (state.stagingPresent)
                {
                    boundary(PidBuildRollbackBoundary.beforeDeleteStaged);
                    const verifiedDelete = deleteVerifiedFile(
                        stagingFd,
                        stagedName,
                        transactionFd,
                        deletionQuarantineName(artifact.kind),
                        artifact.staged,
                        "staging-after-delete",
                        "transaction-after-delete",
                        checkBoundary,
                        checkSynchronization
                    );
                    if (verifiedDelete.length != 0)
                    {
                        return report(
                            PidBuildRecoveryStatus.refused,
                            verifiedDelete
                        );
                    }
                    boundary(PidBuildRollbackBoundary.afterDeleteStaged);
                }
                return report(PidBuildRecoveryStatus.rolledBack, "");
            case RollbackTransition.terminalAbsent:
                if (state.quarantinePresent)
                {
                    boundary(PidBuildRollbackBoundary.beforeDeleteStaged);
                    const verifiedDelete = deleteQuarantinedNew(
                        transactionFd,
                        artifact,
                        "transaction-after-quarantine-delete",
                        checkBoundary,
                        checkSynchronization
                    );
                    if (verifiedDelete.length != 0)
                    {
                        return report(
                            PidBuildRecoveryStatus.refused,
                            verifiedDelete
                        );
                    }
                    boundary(PidBuildRollbackBoundary.afterDeleteStaged);
                }
                if (state.stagingPresent)
                {
                    boundary(PidBuildRollbackBoundary.beforeDeleteStaged);
                    const verifiedDelete = deleteVerifiedFile(
                        stagingFd,
                        stagedName,
                        transactionFd,
                        deletionQuarantineName(artifact.kind),
                        artifact.staged,
                        "staging-after-delete",
                        "transaction-after-delete",
                        checkBoundary,
                        checkSynchronization
                    );
                    if (verifiedDelete.length != 0)
                    {
                        return report(
                            PidBuildRecoveryStatus.refused,
                            verifiedDelete
                        );
                    }
                    boundary(PidBuildRollbackBoundary.afterDeleteStaged);
                }
                return report(PidBuildRecoveryStatus.rolledBack, "");
            case RollbackTransition.destinationNew:
                boundary(
                    PidBuildRollbackBoundary.beforeReturnNewToStaging
                );
                const destinationQuarantine = quarantineName(
                    artifact.kind
                );
                const destinationClaim = quarantineAndVerify(
                    projectFd,
                    destination,
                    transactionFd,
                    destinationQuarantine,
                    artifact.staged
                );
                if (destinationClaim.length != 0)
                {
                    return report(
                        PidBuildRecoveryStatus.refused,
                        destinationClaim
                    );
                }
                if (
                    renameat2(
                        transactionFd,
                        destinationQuarantine.toStringz,
                        stagingFd,
                        stagedName.toStringz,
                        RENAME_NOREPLACE
                    ) != 0
                )
                {
                    restoreQuarantinedSource(
                        transactionFd,
                        destinationQuarantine,
                        projectFd,
                        destination
                    );
                    return report(
                        PidBuildRecoveryStatus.refused,
                        "Could not retain verified new " ~ artifact.kind ~
                            " without overwriting staging."
                    );
                }
                synchronizeDirectory(projectFd, "project-after-destination-move");
                synchronizeDirectory(stagingFd, "staging-after-destination-move");
                boundary(PidBuildRollbackBoundary.afterReturnNewToStaging);
                if (artifact.previousExisted)
                {
                    boundary(PidBuildRollbackBoundary.beforeRestoreOriginal);
                    const backupQuarantine = backupQuarantineName(
                        artifact.kind
                    );
                    const backupClaim = quarantineAndVerify(
                        backupFd,
                        backupName,
                        transactionFd,
                        backupQuarantine,
                        artifact.previous
                    );
                    if (backupClaim.length != 0)
                    {
                        return report(
                            PidBuildRecoveryStatus.refused,
                            backupClaim
                        );
                    }
                    if (
                        renameat2(
                            transactionFd,
                            backupQuarantine.toStringz,
                            projectFd,
                            destination.toStringz,
                            RENAME_NOREPLACE
                        ) != 0
                    )
                    {
                        restoreQuarantinedSource(
                            transactionFd,
                            backupQuarantine,
                            backupFd,
                            backupName
                        );
                        return report(
                            PidBuildRecoveryStatus.refused,
                            "Could not restore previous " ~
                                artifact.kind ~ " without overwriting."
                        );
                    }
                    synchronizeDirectory(backupFd, "backup-after-restore");
                    synchronizeDirectory(projectFd, "project-after-restore");
                    boundary(PidBuildRollbackBoundary.afterRestoreOriginal);
                }
                boundary(PidBuildRollbackBoundary.beforeDeleteStaged);
                const verifiedDelete = deleteVerifiedFile(
                    stagingFd,
                    stagedName,
                    transactionFd,
                    deletionQuarantineName(artifact.kind),
                    artifact.staged,
                    "staging-after-delete",
                    "transaction-after-delete",
                    checkBoundary,
                    checkSynchronization
                );
                if (verifiedDelete.length != 0)
                {
                    return report(
                        PidBuildRecoveryStatus.refused,
                        verifiedDelete
                    );
                }
                boundary(PidBuildRollbackBoundary.afterDeleteStaged);
                return report(PidBuildRecoveryStatus.rolledBack, "");
            case RollbackTransition.backupPending:
                boundary(PidBuildRollbackBoundary.beforeRestoreOriginal);
                if (!state.backupQuarantinePresent)
                {
                    const backupQuarantine = backupQuarantineName(
                        artifact.kind
                    );
                    const backupClaim = quarantineAndVerify(
                        backupFd,
                        backupName,
                        transactionFd,
                        backupQuarantine,
                        artifact.previous
                    );
                    if (backupClaim.length != 0)
                    {
                        return report(
                            PidBuildRecoveryStatus.refused,
                            backupClaim
                        );
                    }
                }
                const backupQuarantine = backupQuarantineName(
                    artifact.kind
                );
                if (
                    renameat2(
                        transactionFd,
                        backupQuarantine.toStringz,
                        projectFd,
                        destination.toStringz,
                        RENAME_NOREPLACE
                    ) != 0
                )
                {
                    restoreQuarantinedSource(
                        transactionFd,
                        backupQuarantine,
                        backupFd,
                        backupName
                    );
                    return report(
                        PidBuildRecoveryStatus.refused,
                        "Could not restore previous " ~ artifact.kind ~ "."
                    );
                }
                synchronizeDirectory(backupFd, "backup-after-restore");
                synchronizeDirectory(projectFd, "project-after-restore");
                boundary(PidBuildRollbackBoundary.afterRestoreOriginal);
                if (state.stagingPresent)
                {
                    boundary(PidBuildRollbackBoundary.beforeDeleteStaged);
                    const verifiedDelete = deleteVerifiedFile(
                        stagingFd,
                        stagedName,
                        transactionFd,
                        deletionQuarantineName(artifact.kind),
                        artifact.staged,
                        "staging-after-delete",
                        "transaction-after-delete",
                        checkBoundary,
                        checkSynchronization
                    );
                    if (verifiedDelete.length != 0)
                    {
                        return report(
                            PidBuildRecoveryStatus.refused,
                            verifiedDelete
                        );
                    }
                    boundary(PidBuildRollbackBoundary.afterDeleteStaged);
                }
                if (state.quarantinePresent)
                {
                    boundary(PidBuildRollbackBoundary.beforeDeleteStaged);
                    const verifiedDelete = deleteQuarantinedNew(
                        transactionFd,
                        artifact,
                        "transaction-after-quarantine-delete",
                        checkBoundary,
                        checkSynchronization
                    );
                    if (verifiedDelete.length != 0)
                    {
                        return report(
                            PidBuildRecoveryStatus.refused,
                            verifiedDelete
                        );
                    }
                    boundary(PidBuildRollbackBoundary.afterDeleteStaged);
                }
                return report(PidBuildRecoveryStatus.rolledBack, "");
            case RollbackTransition.unknown:
                return report(
                    PidBuildRecoveryStatus.refused,
                    "Artifact rollback state is unknown."
                );
        }
    }
}

version (linux)
private enum PathKind
{
    absent,
    regular,
    directory,
    symlink,
    other,
    error
}

version (linux)
private struct PathState
{
    PathKind kind;
    stat_t identity;
    string digest;
}

version (linux)
private struct Identity
{
    ulong device;
    ulong inode;
    ulong size;
    string digest;
}

version (linux)
private struct JournalArtifact
{
    string kind;
    string destination;
    string stagingPath;
    string backupPath;
    bool previousExisted;
    Identity previous;
    Identity staged;
    Identity backup;
}

version (linux)
private struct Journal
{
    string transactionId;
    string projectId;
    string phase;
    Identity lock;
    Identity projectDirectory;
    string transactionDirectory;
    Identity transactionIdentity;
    JournalArtifact[] artifacts;
}

version (linux)
private enum RollbackTransition
{
    terminalPrevious,
    terminalAbsent,
    destinationNew,
    backupPending,
    unknown
}

version (linux)
private struct ArtifactState
{
    RollbackTransition transition = RollbackTransition.unknown;
    bool stagingPresent;
    bool quarantinePresent;
    bool backupQuarantinePresent;
    string diagnostic;
}

version (linux)
private class RecoveryInterruptedException : Exception
{
    this(string message)
    {
        super(message);
    }
}

version (linux)
private class DuplicateJsonKeyException : Exception
{
    this()
    {
        super("Duplicate JSON key.");
    }
}

version (linux)
private ArtifactState inspectArtifact(
    int projectFd,
    int transactionFd,
    int stagingFd,
    int backupFd,
    JournalArtifact artifact
)
{
    const destination = pathStateAt(projectFd, artifact.destination);
    const staged = stagingFd >= 0
        ? pathStateAt(stagingFd, stagedFileName(artifact.kind))
        : PathState(PathKind.absent);
    const backup = backupFd >= 0
        ? pathStateAt(backupFd, backupFileName(artifact.kind))
        : PathState(PathKind.absent);
    const quarantined = transactionFd >= 0
        ? pathStateAt(
            transactionFd,
            quarantineName(artifact.kind)
        )
        : PathState(PathKind.absent);
    const deletionQuarantined = transactionFd >= 0
        ? pathStateAt(
            transactionFd,
            deletionQuarantineName(artifact.kind)
        )
        : PathState(PathKind.absent);
    const backupQuarantined = transactionFd >= 0
        ? pathStateAt(
            transactionFd,
            backupQuarantineName(artifact.kind)
        )
        : PathState(PathKind.absent);
    if (
        destination.kind == PathKind.symlink ||
        destination.kind == PathKind.directory ||
        destination.kind == PathKind.other ||
        destination.kind == PathKind.error ||
        staged.kind == PathKind.symlink ||
        staged.kind == PathKind.directory ||
        staged.kind == PathKind.other ||
        staged.kind == PathKind.error ||
        backup.kind == PathKind.symlink ||
        backup.kind == PathKind.directory ||
        backup.kind == PathKind.other ||
        backup.kind == PathKind.error
        ||
        quarantined.kind == PathKind.symlink ||
        quarantined.kind == PathKind.directory ||
        quarantined.kind == PathKind.other ||
        quarantined.kind == PathKind.error ||
        deletionQuarantined.kind == PathKind.symlink ||
        deletionQuarantined.kind == PathKind.directory ||
        deletionQuarantined.kind == PathKind.other ||
        deletionQuarantined.kind == PathKind.error ||
        backupQuarantined.kind == PathKind.symlink ||
        backupQuarantined.kind == PathKind.directory ||
        backupQuarantined.kind == PathKind.other ||
        backupQuarantined.kind == PathKind.error
    )
    {
        return ArtifactState(
            RollbackTransition.unknown,
            false,
            false,
            false,
            "Unsafe filesystem object."
        );
    }
    const destinationPrevious = matches(destination, artifact.previous);
    const destinationNew = matches(destination, artifact.staged);
    const stagedNew = matches(staged, artifact.staged);
    const backupPrevious =
        artifact.previousExisted && matches(backup, artifact.previous);
    const quarantineNew = matches(quarantined, artifact.staged);
    const deletionQuarantineNew =
        matches(deletionQuarantined, artifact.staged);
    const newQuarantinePresent =
        quarantineNew || deletionQuarantineNew;
    const newQuarantinesValid =
        (quarantined.kind == PathKind.absent || quarantineNew) &&
        (deletionQuarantined.kind == PathKind.absent ||
            deletionQuarantineNew) &&
        !(quarantineNew && deletionQuarantineNew);
    const backupQuarantinePrevious =
        artifact.previousExisted &&
        matches(backupQuarantined, artifact.previous);
    if (artifact.previousExisted)
    {
        if (
            destinationPrevious &&
            backup.kind == PathKind.absent &&
            backupQuarantined.kind == PathKind.absent &&
            (staged.kind == PathKind.absent || stagedNew) &&
            newQuarantinesValid &&
            !(stagedNew && newQuarantinePresent)
        )
        {
            return ArtifactState(
                RollbackTransition.terminalPrevious,
                stagedNew,
                newQuarantinePresent
            );
        }
        if (
            destinationNew &&
            backupPrevious &&
            staged.kind == PathKind.absent &&
            backupQuarantined.kind == PathKind.absent &&
            quarantined.kind == PathKind.absent &&
            deletionQuarantined.kind == PathKind.absent
        )
        {
            return ArtifactState(
                RollbackTransition.destinationNew,
                false
            );
        }
        if (
            destination.kind == PathKind.absent &&
            (backupPrevious || backupQuarantinePrevious) &&
            (staged.kind == PathKind.absent ||
                stagedNew ||
                newQuarantinePresent) &&
            newQuarantinesValid &&
            !(stagedNew && newQuarantinePresent)
        )
        {
            return ArtifactState(
                RollbackTransition.backupPending,
                stagedNew,
                newQuarantinePresent,
                backupQuarantinePrevious
            );
        }
    }
    else
    {
        if (
            destination.kind == PathKind.absent &&
            backup.kind == PathKind.absent &&
            backupQuarantined.kind == PathKind.absent &&
            (staged.kind == PathKind.absent ||
                stagedNew ||
                newQuarantinePresent) &&
            newQuarantinesValid &&
            !(stagedNew && newQuarantinePresent)
        )
        {
            return ArtifactState(
                RollbackTransition.terminalAbsent,
                stagedNew,
                newQuarantinePresent
            );
        }
        if (
            destinationNew &&
            backup.kind == PathKind.absent &&
            staged.kind == PathKind.absent &&
            quarantined.kind == PathKind.absent &&
            deletionQuarantined.kind == PathKind.absent
        )
        {
            return ArtifactState(
                RollbackTransition.destinationNew,
                false
            );
        }
    }
    return ArtifactState(
        RollbackTransition.unknown,
        false,
        false,
        false,
        "D/B/S state does not match the prepared transaction."
    );
}

version (linux)
private bool destinationHasPrevious(
    int projectFd,
    JournalArtifact artifact,
    string projectId
)
{
    const destination = pathStateAt(projectFd, artifact.destination);
    if (!artifact.previousExisted)
    {
        return destination.kind == PathKind.absent;
    }
    if (!matches(destination, artifact.previous))
    {
        return false;
    }
    if (artifact.kind == "registration")
    {
        return true;
    }
    return true;
}

version (linux)
private string quarantineName(string kind)
{
    return "quarantine-" ~ kind;
}

version (linux)
private string deletionQuarantineName(string kind)
{
    return "quarantine-delete-" ~ kind;
}

version (linux)
private string backupQuarantineName(string kind)
{
    return "quarantine-backup-" ~ kind;
}

version (linux)
private string quarantineAndVerify(
    int sourceDirectoryFd,
    string sourceName,
    int transactionFd,
    string quarantine,
    Identity expected
)
{
    if (
        renameat2(
            sourceDirectoryFd,
            sourceName.toStringz,
            transactionFd,
            quarantine.toStringz,
            RENAME_NOREPLACE
        ) != 0
    )
    {
        return "Could not exclusively claim mutation source " ~ sourceName ~ ".";
    }
    syncDirectory(sourceDirectoryFd);
    syncDirectory(transactionFd);
    const claimed = pathStateAt(transactionFd, quarantine);
    if (!matches(claimed, expected))
    {
        if (
            renameat2(
                transactionFd,
                quarantine.toStringz,
                sourceDirectoryFd,
                sourceName.toStringz,
                RENAME_NOREPLACE
            ) == 0
        )
        {
            syncDirectory(transactionFd);
            syncDirectory(sourceDirectoryFd);
        }
        return "Claimed mutation source changed identity: " ~ quarantine ~ ".";
    }
    return "";
}

version (linux)
private string deleteQuarantinedNew(
    int transactionFd,
    JournalArtifact artifact,
    string synchronizationOperation,
    void delegate(PidBuildRollbackBoundary) checkBoundary,
    void delegate(string operation) checkSynchronization
)
{
    const sourceName = quarantineName(artifact.kind);
    const claimName = deletionQuarantineName(artifact.kind);
    const source = pathStateAt(transactionFd, sourceName);
    const claim = pathStateAt(transactionFd, claimName);
    if (
        claim.kind == PathKind.absent &&
        source.kind != PathKind.absent &&
        matches(source, artifact.staged)
    )
    {
        return deleteVerifiedFile(
            transactionFd,
            sourceName,
            transactionFd,
            claimName,
            artifact.staged,
            "",
            synchronizationOperation,
            checkBoundary,
            checkSynchronization
        );
    }
    if (
        source.kind == PathKind.absent &&
        claim.kind != PathKind.absent &&
        matches(claim, artifact.staged)
    )
    {
        return deleteVerifiedFile(
            transactionFd,
            claimName,
            transactionFd,
            claimName,
            artifact.staged,
            "",
            synchronizationOperation,
            checkBoundary,
            checkSynchronization
        );
    }
    return "Deletion quarantine evidence changed identity: " ~ artifact.kind ~
        ".";
}

version (linux)
private string deleteVerifiedFile(
    int sourceDirectoryFd,
    string sourceName,
    int claimDirectoryFd,
    string claimName,
    Identity expected,
    string sourceSynchronizationOperation,
    string claimSynchronizationOperation,
    void delegate(PidBuildRollbackBoundary) checkBoundary,
    void delegate(string operation) checkSynchronization
)
{
    const alreadyClaimed =
        sourceDirectoryFd == claimDirectoryFd &&
        sourceName == claimName;
    if (!alreadyClaimed)
    {
        const claimConflict = pathStateAt(claimDirectoryFd, claimName);
        if (claimConflict.kind != PathKind.absent)
        {
            return "Deletion claim path is already occupied: " ~ claimName ~
                ".";
        }
        const claimResult = quarantineAndVerify(
            sourceDirectoryFd,
            sourceName,
            claimDirectoryFd,
            claimName,
            expected
        );
        if (claimResult.length != 0)
        {
            return claimResult;
        }
    }
    else if (!matches(pathStateAt(claimDirectoryFd, claimName), expected))
    {
        return "Deletion claim changed identity: " ~ claimName ~ ".";
    }

    if (checkBoundary !is null)
    {
        try
        {
            checkBoundary(PidBuildRollbackBoundary.afterDeleteClaim);
        }
        catch (Exception error)
        {
            throw new RecoveryInterruptedException(
                "Recovery interrupted at afterDeleteClaim: " ~ error.msg
            );
        }
    }
    if (!matches(pathStateAt(claimDirectoryFd, claimName), expected))
    {
        return "Deletion claim changed identity before unlink: " ~
            claimName ~ ".";
    }
    if (unlinkat(claimDirectoryFd, claimName.toStringz, 0) != 0)
    {
        return "Could not delete verified claim: " ~ claimName ~ ".";
    }
    if (
        sourceSynchronizationOperation.length != 0 &&
        sourceDirectoryFd != claimDirectoryFd
    )
    {
        if (checkSynchronization !is null)
        {
            checkSynchronization(sourceSynchronizationOperation);
        }
        syncDirectory(sourceDirectoryFd);
    }
    if (claimSynchronizationOperation.length != 0)
    {
        if (checkSynchronization !is null)
        {
            checkSynchronization(claimSynchronizationOperation);
        }
        syncDirectory(claimDirectoryFd);
    }
    return "";
}

version (linux)
private bool restoreQuarantinedSource(
    int transactionFd,
    string quarantine,
    int sourceDirectoryFd,
    string sourceName
)
{
    const restored = renameat2(
        transactionFd,
        quarantine.toStringz,
        sourceDirectoryFd,
        sourceName.toStringz,
        RENAME_NOREPLACE
    );
    if (restored == 0)
    {
        syncDirectory(transactionFd);
        syncDirectory(sourceDirectoryFd);
    }
    return restored == 0;
}

version (linux)
private bool validatePreviousRegistration(
    int projectFd,
    int transactionFd,
    int backupFd,
    Journal journal,
    JournalArtifact registrationArtifact,
    string projectId
)
{
    string registrationContents;
    bool found;
    const destination = pathStateAt(
        projectFd,
        registrationArtifact.destination
    );
    if (matches(destination, registrationArtifact.previous))
    {
        registrationContents = readRegularAt(
            projectFd,
            registrationArtifact.destination
        );
        found = true;
    }
    if (!found && backupFd >= 0)
    {
        const backup = pathStateAt(
            backupFd,
            backupFileName(registrationArtifact.kind)
        );
        if (matches(backup, registrationArtifact.previous))
        {
            registrationContents = readRegularAt(
                backupFd,
                backupFileName(registrationArtifact.kind)
            );
            found = true;
        }
    }
    if (!found && transactionFd >= 0)
    {
        const quarantine = backupQuarantineName(
            registrationArtifact.kind
        );
        const quarantined = pathStateAt(transactionFd, quarantine);
        if (matches(quarantined, registrationArtifact.previous))
        {
            registrationContents = readRegularAt(
                transactionFd,
                quarantine
            );
            found = true;
        }
    }
    if (!found)
    {
        return false;
    }

    PidLogicalArtifactDescriptor[] descriptors;
    foreach (artifact; journal.artifacts)
    {
        if (!artifact.previousExisted || artifact.kind == "registration")
        {
            continue;
        }
        descriptors ~= PidLogicalArtifactDescriptor(
            artifact.destination,
            artifact.kind,
            artifact.previous.size,
            artifact.previous.device,
            artifact.previous.inode
        );
    }
    const validation = PidGeneratedArtifactsValidator().validateLogical(
        registrationContents,
        projectId,
        descriptors
    );
    if (
        validation.status !=
            PidGeneratedArtifactValidationStatus.accepted
    )
    {
        return false;
    }
    return true;
}

version (linux)
private Journal parseJournal(JSONValue json)
{
    requireExactObjectFields(json, [
        "schemaVersion",
        "transactionId",
        "projectId",
        "phase",
        "lockIdentity",
        "projectDirectoryIdentity",
        "transactionDirectory",
        "transactionDirectoryIdentity",
        "artifacts"
    ]);
    if (
        json["schemaVersion"].type != JSONType.integer ||
        json["schemaVersion"].integer != 1 ||
        json["transactionId"].type != JSONType.string ||
        json["projectId"].type != JSONType.string ||
        json["phase"].type != JSONType.string ||
        json["transactionDirectory"].type != JSONType.string ||
        json["artifacts"].type != JSONType.array ||
        json["artifacts"].array.length != 3
    )
    {
        throw new Exception("Journal fields are invalid.");
    }
    const transactionId = json["transactionId"].str;
    if (
        transactionId.length == 0 ||
        transactionId.length > 128 ||
        transactionId.canFind('/')
    )
    {
        throw new Exception("Transaction identity is invalid.");
    }
    const transactionDirectory = json["transactionDirectory"].str;
    if (
        transactionDirectory !=
            ".pid-build-publication-transaction-" ~ transactionId
    )
    {
        throw new Exception("Transaction directory is invalid.");
    }
    Journal result;
    result.transactionId = transactionId;
    result.projectId = json["projectId"].str;
    result.phase = json["phase"].str;
    result.lock = parseIdentityObject(json["lockIdentity"], false, false);
    result.projectDirectory = parseIdentityObject(
        json["projectDirectoryIdentity"],
        false,
        false
    );
    result.transactionDirectory = transactionDirectory;
    result.transactionIdentity = parseIdentityObject(
        json["transactionDirectoryIdentity"],
        false,
        false
    );
    bool[string] kinds;
    bool[string] destinations;
    foreach (value; json["artifacts"].array)
    {
        const artifact = parseArtifact(value);
        if (artifact.kind in kinds || artifact.destination in destinations)
        {
            throw new Exception("Duplicate journal artifact.");
        }
        kinds[artifact.kind] = true;
        destinations[artifact.destination] = true;
        result.artifacts ~= artifact;
    }
    if (
        !("executable" in kinds) ||
        !("object" in kinds) ||
        !("registration" in kinds)
    )
    {
        throw new Exception("Journal artifact kinds are incomplete.");
    }
    sort!((left, right) => artifactOrder(left.kind) < artifactOrder(right.kind))(
        result.artifacts
    );
    return result;
}

version (linux)
private JournalArtifact parseArtifact(JSONValue value)
{
    requireExactObjectFields(value, [
        "kind",
        "destination",
        "stagingPath",
        "backupPath",
        "previousExisted",
        "previousIdentity",
        "stagedIdentity",
        "backupIdentity"
    ]);
    JournalArtifact artifact;
    if (
        value["kind"].type != JSONType.string ||
        value["destination"].type != JSONType.string ||
        value["stagingPath"].type != JSONType.string ||
        value["backupPath"].type != JSONType.string ||
        value["previousExisted"].type != JSONType.true_ &&
            value["previousExisted"].type != JSONType.false_
    )
    {
        throw new Exception("Journal artifact fields are invalid.");
    }
    artifact.kind = value["kind"].str;
    artifact.destination = value["destination"].str;
    artifact.stagingPath = value["stagingPath"].str;
    artifact.backupPath = value["backupPath"].str;
    artifact.previousExisted = value["previousExisted"].type == JSONType.true_;
    if (
        artifact.destination.length == 0 ||
        artifact.destination.canFind('/') ||
        artifact.destination.canFind('\\')
    )
    {
        throw new Exception("Artifact destination is not a root filename.");
    }
    if (
        artifact.stagingPath != expectedStagingPath(artifact.kind) ||
        artifact.backupPath != expectedBackupPath(artifact.kind)
    )
    {
        throw new Exception("Artifact transaction path is invalid.");
    }
    artifact.staged = parseIdentityObject(
        value["stagedIdentity"],
        true,
        true
    );
    if (artifact.previousExisted)
    {
        artifact.previous = parseIdentityObject(
            value["previousIdentity"],
            true,
            true
        );
        artifact.backup = parseIdentityObject(
            value["backupIdentity"],
            true,
            true
        );
        if (!sameIdentity(artifact.previous, artifact.backup))
        {
            throw new Exception("Previous and backup identities differ.");
        }
    }
    else if (
        value["previousIdentity"].type != JSONType.null_ ||
        value["backupIdentity"].type != JSONType.null_
    )
    {
        throw new Exception("Absent previous artifacts cannot have identity.");
    }
    return artifact;
}

version (linux)
private Identity parseIdentityObject(
    JSONValue value,
    bool requireSize,
    bool requireDigest
)
{
    string[] fields = ["device", "inode"];
    if (requireSize)
    {
        fields ~= "sizeBytes";
    }
    if (requireDigest)
    {
        fields ~= "sha256";
    }
    requireExactObjectFields(value, fields);
    Identity result;
    if (
        !unsignedInteger(value["device"], result.device) ||
        !unsignedInteger(value["inode"], result.inode)
    )
    {
        throw new Exception("Identity integers are invalid.");
    }
    if (requireSize &&
        !unsignedInteger(value["sizeBytes"], result.size))
    {
        throw new Exception("Identity size is invalid.");
    }
    if (requireDigest)
    {
        if (
            value["sha256"].type != JSONType.string ||
            value["sha256"].str.length != 64
        )
        {
            throw new Exception("Identity digest is invalid.");
        }
        foreach (character; value["sha256"].str)
        {
            if (
                !(character >= '0' && character <= '9') &&
                !(character >= 'a' && character <= 'f')
            )
            {
                throw new Exception("Identity digest is invalid.");
            }
        }
        result.digest = value["sha256"].str;
    }
    return result;
}

version (linux)
private void requireExactObjectFields(JSONValue value, string[] fields)
{
    if (value.type != JSONType.object || value.object.length != fields.length)
    {
        throw new Exception("Object fields are incomplete or unexpected.");
    }
    foreach (field; fields)
    {
        if ((field in value.object) is null)
        {
            throw new Exception("Required object field is missing: " ~ field);
        }
    }
}

version (linux)
private PathState pathStateAt(int directoryFd, string name)
{
    const descriptor = openat(
        directoryFd,
        name.toStringz,
        O_RDONLY | O_NOFOLLOW | O_CLOEXEC
    );
    if (descriptor < 0)
    {
        if (errno == ENOENT)
        {
            return PathState(PathKind.absent);
        }
        if (errno == ELOOP)
        {
            return PathState(PathKind.symlink);
        }
        return PathState(PathKind.error);
    }
    scope (exit) close(descriptor);
    stat_t status;
    if (fstat(descriptor, &status) != 0)
    {
        return PathState(PathKind.error);
    }
    if (isDirectory(status))
    {
        return PathState(PathKind.directory, status);
    }
    if (!isRegular(status))
    {
        return PathState(PathKind.other, status);
    }
    const bytes = cast(const(ubyte)[]) read(
        "/proc/self/fd/" ~ descriptor.to!string
    );
    return PathState(
        PathKind.regular,
        status,
        digest!SHA256(bytes).toHexString!(LetterCase.lower).idup
    );
}

version (linux)
private bool matches(PathState state, Identity expected)
{
    return state.kind == PathKind.regular &&
        cast(ulong) state.identity.st_dev == expected.device &&
        cast(ulong) state.identity.st_ino == expected.inode &&
        cast(ulong) state.identity.st_size == expected.size &&
        state.digest == expected.digest;
}

version (linux)
private bool sameIdentity(Identity left, Identity right)
{
    return left.device == right.device &&
        left.inode == right.inode &&
        left.size == right.size &&
        left.digest == right.digest;
}

version (linux)
private bool unsignedInteger(JSONValue value, ref ulong result)
{
    if (value.type == JSONType.uinteger)
    {
        result = value.uinteger;
        return true;
    }
    if (value.type == JSONType.integer && value.integer >= 0)
    {
        result = cast(ulong) value.integer;
        return true;
    }
    return false;
}

version (linux)
private bool isRegular(stat_t status)
{
    return (status.st_mode & 0xF000) == 0x8000;
}

version (linux)
private bool isDirectory(stat_t status)
{
    return (status.st_mode & 0xF000) == 0x4000;
}

version (linux)
private PidBuildRecoveryReport report(
    PidBuildRecoveryStatus status,
    string diagnostic
)
{
    return PidBuildRecoveryReport(status, diagnostic);
}

version (linux)
private void closeOptional(ref int descriptor)
{
    if (descriptor >= 0)
    {
        close(descriptor);
        descriptor = -1;
    }
}

version (linux)
private string readRegularAt(int directoryFd, string name)
{
    const descriptor = openat(
        directoryFd,
        name.toStringz,
        O_RDONLY | O_NOFOLLOW | O_CLOEXEC
    );
    if (descriptor < 0)
    {
        throw new Exception("Required file is missing or unsafe: " ~ name);
    }
    scope (exit) close(descriptor);
    stat_t status;
    if (fstat(descriptor, &status) != 0 || !isRegular(status))
    {
        throw new Exception("Required file is not regular: " ~ name);
    }
    return cast(string) read("/proc/self/fd/" ~ descriptor.to!string);
}

version (linux)
private string[] transactionEntriesAt(int projectFd)
{
    string[] result;
    const projectPath = "/proc/self/fd/" ~ projectFd.to!string;
    foreach (entry; dirEntries(projectPath, SpanMode.shallow, false))
    {
        const name = baseName(entry.name);
        if (name.startsWith(".pid-build-publication-transaction-"))
        {
            result ~= name;
        }
    }
    result.sort;
    return result;
}

version (linux)
private bool samePathIdentity(
    int directoryFd,
    string name,
    stat_t expected
)
{
    const state = pathStateAt(directoryFd, name);
    return (state.kind == PathKind.regular ||
            state.kind == PathKind.directory) &&
        state.identity.st_dev == expected.st_dev &&
        state.identity.st_ino == expected.st_ino;
}

version (linux)
private bool transactionContentsOwned(int transactionFd, Journal journal)
{
    const transactionPath =
        "/proc/self/fd/" ~ transactionFd.to!string;
    bool[string] allowed;
    allowed["staging"] = true;
    allowed["backup"] = true;
    foreach (artifact; journal.artifacts)
    {
        allowed[artifact.stagingPath] = true;
        allowed[artifact.backupPath] = true;
        allowed[quarantineName(artifact.kind)] = true;
        allowed[deletionQuarantineName(artifact.kind)] = true;
        allowed[backupQuarantineName(artifact.kind)] = true;
    }
    foreach (entry; dirEntries(transactionPath, SpanMode.depth, false))
    {
        const relative = relativePath(entry.name, transactionPath);
        if (!(relative in allowed) || isSymlink(entry.name))
        {
            return false;
        }
        if (
            (relative == "staging" || relative == "backup") &&
            !entry.isDir
        )
        {
            return false;
        }
        if (
            relative != "staging" &&
            relative != "backup" &&
            !entry.isFile
        )
        {
            return false;
        }
    }
    return true;
}

private bool journalDestinationOwned(
    JournalArtifact artifact,
    string executableName
)
{
    final switch (artifact.kind)
    {
        case "executable":
            return artifact.destination == executableName;
        case "object":
            return artifact.destination == executableName ~ ".o";
        case "registration":
            return artifact.destination ==
                ".pid-generated-artifacts.json";
    }
}

version (linux)
private int artifactOrder(string kind)
{
    switch (kind)
    {
        case "executable":
            return 0;
        case "object":
            return 1;
        case "registration":
            return 2;
        default:
            return 3;
    }
}

version (linux)
private string expectedStagingPath(string kind)
{
    final switch (kind)
    {
        case "executable":
            return "staging/executable";
        case "object":
            return "staging/object";
        case "registration":
            return "staging/registration.json";
    }
}

version (linux)
private string expectedBackupPath(string kind)
{
    final switch (kind)
    {
        case "executable":
            return "backup/executable";
        case "object":
            return "backup/object";
        case "registration":
            return "backup/registration.json";
    }
}

version (linux)
private string stagedFileName(string kind)
{
    final switch (kind)
    {
        case "executable":
            return "executable";
        case "object":
            return "object";
        case "registration":
            return "registration.json";
    }
}

version (linux)
private string backupFileName(string kind)
{
    return stagedFileName(kind);
}

version (linux)
private bool removeEmptyTransaction(
    int projectFd,
    int transactionFd,
    int stagingFd,
    int backupFd,
    string transactionName
)
{
    if (stagingFd >= 0)
    {
        if (unlinkat(
                transactionFd,
                "staging".toStringz,
                AT_REMOVEDIR
            ) != 0)
        {
            return false;
        }
    }
    if (backupFd >= 0)
    {
        if (unlinkat(
                transactionFd,
                "backup".toStringz,
                AT_REMOVEDIR
            ) != 0)
        {
            return false;
        }
    }
    if (
        unlinkat(
            projectFd,
            transactionName.toStringz,
            AT_REMOVEDIR
        ) != 0
    )
    {
        return false;
    }
    return true;
}

version (linux)
private void syncDirectory(int descriptor)
{
    if (fsync(descriptor) != 0)
    {
        throw new Exception("Could not synchronize recovery directory.");
    }
}

private struct JsonDuplicateScanner
{
    string input;
    size_t position;

    void scan()
    {
        scanValue();
        skipWhitespace();
        if (position != input.length)
        {
            throw new Exception("Trailing JSON content.");
        }
    }

    void scanValue()
    {
        skipWhitespace();
        if (position >= input.length)
        {
            throw new Exception("Missing JSON value.");
        }
        switch (input[position])
        {
            case '{':
                scanObject();
                return;
            case '[':
                scanArray();
                return;
            case '"':
                scanString();
                return;
            default:
                scanPrimitive();
                return;
        }
    }

    void scanObject()
    {
        position++;
        bool[string] keys;
        skipWhitespace();
        if (consume('}'))
        {
            return;
        }
        while (true)
        {
            skipWhitespace();
            const key = scanString();
            if (key in keys)
            {
                throw new DuplicateJsonKeyException();
            }
            keys[key] = true;
            skipWhitespace();
            expect(':');
            scanValue();
            skipWhitespace();
            if (consume('}'))
            {
                return;
            }
            expect(',');
        }
    }

    void scanArray()
    {
        position++;
        skipWhitespace();
        if (consume(']'))
        {
            return;
        }
        while (true)
        {
            scanValue();
            skipWhitespace();
            if (consume(']'))
            {
                return;
            }
            expect(',');
        }
    }

    string scanString()
    {
        const start = position;
        expect('"');
        while (position < input.length)
        {
            const character = input[position++];
            if (character == '"')
            {
                return parseJSON(input[start .. position]).str;
            }
            if (character == '\\')
            {
                if (position >= input.length)
                {
                    throw new Exception("Missing JSON escape.");
                }
                position++;
            }
        }
        throw new Exception("Unterminated JSON string.");
    }

    void scanPrimitive()
    {
        const start = position;
        while (
            position < input.length &&
            input[position] != ',' &&
            input[position] != ']' &&
            input[position] != '}' &&
            !whitespace(input[position])
        )
        {
            position++;
        }
        parseJSON(input[start .. position], JSONOptions.strictParsing);
    }

    void expect(char expected)
    {
        skipWhitespace();
        if (position >= input.length || input[position] != expected)
        {
            throw new Exception("Unexpected JSON token.");
        }
        position++;
    }

    bool consume(char expected)
    {
        skipWhitespace();
        if (position < input.length && input[position] == expected)
        {
            position++;
            return true;
        }
        return false;
    }

    void skipWhitespace()
    {
        while (position < input.length && whitespace(input[position]))
        {
            position++;
        }
    }
}

private bool whitespace(char value)
{
    return value == ' ' || value == '\t' || value == '\r' || value == '\n';
}

private void rejectDuplicateJsonKeys(string contents)
{
    auto scanner = JsonDuplicateScanner(contents);
    scanner.scan();
}
