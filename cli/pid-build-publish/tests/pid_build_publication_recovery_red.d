module pid_build_publication_recovery_red;

import pid.build_publication_recovery :
    PidBuildPublicationPaths,
    PidBuildPublicationRecovery,
    PidBuildRecoveryReport,
    PidBuildRecoveryStatus,
    PidBuildRollbackBoundary;
import std.algorithm : canFind, equal, sort;
import std.conv : to;
import std.digest : LetterCase, toHexString;
import std.digest.sha : SHA256, digest;
import std.file :
    SpanMode,
    dirEntries,
    exists,
    getSize,
    isDir,
    isFile,
    isSymlink,
    mkdirRecurse,
    read,
    remove,
    rename,
    rmdirRecurse,
    symlink,
    tempDir,
    write;
import std.path : baseName, buildPath, dirName, relativePath;
import std.string : indexOf, replace, startsWith, toStringz;
import std.stdio : writeln;
import std.uuid : randomUUID;
import core.exception : AssertError;

version (linux)
{
    import core.sys.posix.fcntl :
        O_CLOEXEC,
        O_DIRECTORY,
        O_NOFOLLOW,
        O_RDONLY,
        O_RDWR,
        open;
    import core.sys.posix.sys.stat : fstat, stat_t;
    import core.sys.posix.unistd : close, link;
    import core.sys.linux.sys.file : LOCK_EX, LOCK_NB, flock;

    private enum string projectId = "publication-project";
    private enum string transactionId = "pid-build-test-01";
    private enum string journalName = ".pid-build-publication.json";
    private enum string registrationName =
        ".pid-generated-artifacts.json";
    private enum string transactionName =
        ".pid-build-publication-transaction-" ~ transactionId;

    private enum ArtifactState
    {
        old,
        absentOld,
        newAtDestination,
        absent
    }

    private struct FileIdentity
    {
        ulong device;
        ulong inode;
        ulong size;
        string digest;
    }

    private struct ArtifactFixture
    {
        string kind;
        string destination;
        string staged;
        string backup;
        string oldContents;
        string newContents;
    }

    private struct Fixture
    {
        string root;
        string projectRoot;
        string transactionRoot;
        string journal;
        ArtifactFixture executable;
        ArtifactFixture object;
        ArtifactFixture registration;

        static Fixture create(bool previousExisted = true)
        {
            const root = buildPath(
                tempDir(),
                "pid-build-publication-red-" ~ randomUUID().toString()
            );
            const projectRoot = buildPath(root, "project");
            const transactionRoot = buildPath(projectRoot, transactionName);
            mkdirRecurse(buildPath(projectRoot, "src"));
            mkdirRecurse(buildPath(projectRoot, ".vscode"));
            write(buildPath(projectRoot, ".pid-build.lock"), "");
            mkdirRecurse(buildPath(transactionRoot, "staging"));
            mkdirRecurse(buildPath(transactionRoot, "backup"));
            write(
                buildPath(projectRoot, ".pid-project.json"),
                "{\"schemaVersion\":1,\"id\":\"" ~ projectId ~
                "\",\"name\":\"publication-program\"," ~
                "\"originLessonId\":\"c01_p001_a_publication\"," ~
                "\"createdAt\":\"2026-01-01T00:00:00Z\"," ~
                "\"kind\":\"definitive\",\"isOriginal\":true}\n"
            );
            write(
                buildPath(projectRoot, "src", "app.d"),
                "void main() {}\n"
            );
            write(
                buildPath(projectRoot, ".vscode", "tasks.json"),
                "{\"version\":\"2.0.0\",\"tasks\":[]}\n"
            );
            const executable = ArtifactFixture(
                "executable",
                buildPath(projectRoot, "publication-program"),
                buildPath(transactionRoot, "staging", "executable"),
                buildPath(transactionRoot, "backup", "executable"),
                "old executable bytes\n",
                "new executable bytes\n"
            );
            const object = ArtifactFixture(
                "object",
                buildPath(projectRoot, "publication-program.o"),
                buildPath(transactionRoot, "staging", "object"),
                buildPath(transactionRoot, "backup", "object"),
                "old object bytes\n",
                "new object bytes\n"
            );
            const registration = ArtifactFixture(
                "registration",
                buildPath(projectRoot, registrationName),
                buildPath(transactionRoot, "staging", "registration.json"),
                buildPath(transactionRoot, "backup", "registration.json"),
                "old registration bytes\n",
                "new registration bytes\n"
            );
            if (previousExisted)
            {
                write(executable.destination, executable.oldContents);
                write(object.destination, object.oldContents);
                write(
                    registration.destination,
                    artifactRegistrationJson(
                        executable.destination,
                        object.destination,
                        identity(executable.destination),
                        identity(object.destination)
                    )
                );
            }
            return Fixture(
                root,
                projectRoot,
                transactionRoot,
                buildPath(projectRoot, journalName),
                executable,
                object,
                registration
            );
        }

        void dispose()
        {
            if (exists(root))
            {
                rmdirRecurse(root);
            }
        }

        PidBuildPublicationRecovery command()
        {
            return PidBuildPublicationRecovery(
                PidBuildPublicationPaths(projectRoot)
            );
        }
    }

    private FileIdentity identity(string path)
    {
        const descriptor = open(
            path.toStringz,
            O_RDONLY | O_NOFOLLOW | O_CLOEXEC
        );
        requireHarness(descriptor >= 0, "Could not open identity target");
        scope (exit) close(descriptor);
        stat_t status;
        requireHarness(
            fstat(descriptor, &status) == 0,
            "Could not fstat identity target"
        );
        const bytes = cast(const(ubyte)[]) read(
            "/proc/self/fd/" ~ descriptor.to!string
        );
        return FileIdentity(
            cast(ulong) status.st_dev,
            cast(ulong) status.st_ino,
            cast(ulong) status.st_size,
            digest!SHA256(bytes).toHexString!(LetterCase.lower).idup
        );
    }

    private FileIdentity directoryIdentity(string path)
    {
        const descriptor = open(
            path.toStringz,
            O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        );
        requireHarness(
            descriptor >= 0,
            "Could not open directory identity target"
        );
        scope (exit) close(descriptor);
        stat_t status;
        requireHarness(
            fstat(descriptor, &status) == 0,
            "Could not fstat directory identity target"
        );
        return FileIdentity(
            cast(ulong) status.st_dev,
            cast(ulong) status.st_ino,
            0,
            ""
        );
    }

    private string[] snapshot(string root)
    {
        string[] result;
        foreach (entry; dirEntries(root, SpanMode.depth, false))
        {
            const relative = relativePath(entry.name, root);
            if (isSymlink(entry.name))
            {
                result ~= "L " ~ relative;
            }
            else if (isDir(entry.name))
            {
                result ~= "D " ~ relative;
            }
            else if (isFile(entry.name))
            {
                const value = identity(entry.name);
                result ~= "F " ~ relative ~ " " ~
                    value.device.to!string ~ ":" ~
                    value.inode.to!string ~ ":" ~
                    value.size.to!string ~ ":" ~ value.digest;
            }
            else
            {
                result ~= "O " ~ relative;
            }
        }
        sort(result);
        return result;
    }

    private string identityJson(FileIdentity identity)
    {
        return "{\"device\":" ~ identity.device.to!string ~
            ",\"inode\":" ~ identity.inode.to!string ~
            ",\"sizeBytes\":" ~ identity.size.to!string ~
            ",\"sha256\":\"" ~ identity.digest ~ "\"}";
    }

    private string artifactPath(ArtifactFixture artifact, bool staged)
    {
        final switch (artifact.kind)
        {
            case "executable":
                return staged
                    ? "staging/executable"
                    : "backup/executable";
            case "object":
                return staged
                    ? "staging/object"
                    : "backup/object";
            case "registration":
                return staged
                    ? "staging/registration.json"
                    : "backup/registration.json";
        }
    }

    private string artifactRegistrationJson(
        string executablePath,
        string objectPath,
        FileIdentity executable,
        FileIdentity object
    )
    {
        return
            "{\"schemaVersion\":1,\"projectId\":\"" ~ projectId ~
            "\",\"artifacts\":[{\"path\":\"" ~ baseName(executablePath) ~
            "\",\"kind\":\"executable\",\"sizeBytes\":" ~
            executable.size.to!string ~ ",\"identity\":{\"device\":" ~
            executable.device.to!string ~ ",\"inode\":" ~
            executable.inode.to!string ~ "}}," ~
            "{\"path\":\"" ~ baseName(objectPath) ~
            "\",\"kind\":\"object\",\"sizeBytes\":" ~
            object.size.to!string ~ ",\"identity\":{\"device\":" ~
            object.device.to!string ~ ",\"inode\":" ~
            object.inode.to!string ~ "}}]}";
    }

    private string artifactJournal(
        ArtifactFixture artifact,
        bool previousExisted,
        FileIdentity previous,
        FileIdentity staged
    )
    {
        return
            "{\"kind\":\"" ~ artifact.kind ~
            "\",\"destination\":\"" ~ baseName(artifact.destination) ~
            "\",\"stagingPath\":\"" ~ artifactPath(artifact, true) ~
            "\",\"backupPath\":\"" ~ artifactPath(artifact, false) ~
            "\",\"previousExisted\":" ~
            (previousExisted ? "true" : "false") ~
            ",\"previousIdentity\":" ~
            (previousExisted ? identityJson(previous) : "null") ~
            ",\"stagedIdentity\":" ~ identityJson(staged) ~
            ",\"backupIdentity\":" ~
            (previousExisted ? identityJson(previous) : "null") ~ "}";
    }

    private FileIdentity[3] preparePublication(
        ref Fixture fixture,
        bool previousExisted = true
    )
    {
        FileIdentity[3] originals;
        if (previousExisted)
        {
            originals[0] = identity(fixture.executable.destination);
            originals[1] = identity(fixture.object.destination);
            originals[2] = identity(fixture.registration.destination);
        }

        write(fixture.executable.staged, fixture.executable.newContents);
        write(fixture.object.staged, fixture.object.newContents);
        const stagedExecutable = identity(fixture.executable.staged);
        const stagedObject = identity(fixture.object.staged);
        write(
            fixture.registration.staged,
            artifactRegistrationJson(
                fixture.executable.destination,
                fixture.object.destination,
                stagedExecutable,
                stagedObject
            )
        );
        const stagedRegistration = identity(fixture.registration.staged);

        const lockPath = buildPath(fixture.projectRoot, ".pid-build.lock");
        write(lockPath, "");
        const projectIdentity = directoryIdentity(
            fixture.projectRoot
        );
        const transactionIdentity = directoryIdentity(
            fixture.transactionRoot
        );
        write(
            fixture.journal,
            "{\"schemaVersion\":1,\"transactionId\":\"" ~ transactionId ~
            "\",\"projectId\":\"" ~ projectId ~
            "\",\"phase\":\"prepared\",\"lockIdentity\":{\"device\":" ~
            identity(lockPath).device.to!string ~ ",\"inode\":" ~
            identity(lockPath).inode.to!string ~
            "},\"projectDirectoryIdentity\":{\"device\":" ~
            projectIdentity.device.to!string ~ ",\"inode\":" ~
            projectIdentity.inode.to!string ~
            "},\"transactionDirectory\":\"" ~ transactionName ~
            "\",\"transactionDirectoryIdentity\":{\"device\":" ~
            transactionIdentity.device.to!string ~ ",\"inode\":" ~
            transactionIdentity.inode.to!string ~
            "},\"artifacts\":[" ~
            artifactJournal(
                fixture.executable,
                previousExisted,
                originals[0],
                stagedExecutable
            ) ~ "," ~
            artifactJournal(
                fixture.object,
                previousExisted,
                originals[1],
                stagedObject
            ) ~ "," ~
            artifactJournal(
                fixture.registration,
                previousExisted,
                originals[2],
                stagedRegistration
            ) ~ "]}"
        );
        return originals;
    }

    private enum SingleState
    {
        prepared,
        backedUp,
        published,
        rollbackClean
    }

    private void transition(
        ArtifactFixture artifact,
        bool previousExisted,
        SingleState state
    )
    {
        final switch (state)
        {
            case SingleState.prepared:
                return;
            case SingleState.backedUp:
                if (previousExisted)
                {
                    rename(artifact.destination, artifact.backup);
                }
                return;
            case SingleState.published:
                if (previousExisted)
                {
                    rename(artifact.destination, artifact.backup);
                }
                rename(artifact.staged, artifact.destination);
                return;
            case SingleState.rollbackClean:
                if (exists(artifact.staged))
                {
                    remove(artifact.staged);
                }
                return;
        }
    }

    private void assertOriginalGeneration(
        Fixture fixture,
        bool previousExisted,
        FileIdentity[3] originals
    )
    {
        const destinations = [
            fixture.executable.destination,
            fixture.object.destination,
            fixture.registration.destination
        ];
        foreach (index, destination; destinations)
        {
            if (previousExisted)
            {
                assert(exists(destination));
                assert(identity(destination) == originals[index]);
            }
            else
            {
                assert(!exists(destination));
            }
        }
        assert(!exists(fixture.journal));
        assert(!exists(fixture.journal ~ ".tmp"));
        assert(!exists(fixture.transactionRoot));
        assert(
            (cast(string) read(buildPath(
                fixture.projectRoot,
                ".pid-project.json"
            ))).startsWith("{\"schemaVersion\":1")
        );
        assert(
            cast(string) read(buildPath(
                fixture.projectRoot,
                "src",
                "app.d"
            )) == "void main() {}\n"
        );
        assert(
            cast(string) read(buildPath(
                fixture.projectRoot,
                ".vscode",
                "tasks.json"
            )) == "{\"version\":\"2.0.0\",\"tasks\":[]}\n"
        );
        assert(exists(buildPath(fixture.projectRoot, ".pid-build.lock")));
    }

    private void assertRollback(
        Fixture fixture,
        bool previousExisted,
        FileIdentity[3] originals,
        string description
    )
    {
        const lockIdentity = identity(
            buildPath(fixture.projectRoot, ".pid-build.lock")
        );
        const report = fixture.command().recover();
        assert(
            report.status == PidBuildRecoveryStatus.rolledBack,
            description ~ " " ~ report.diagnostic
        );
        assertOriginalGeneration(
            fixture,
            previousExisted,
            originals
        );
        assert(
            identity(buildPath(fixture.projectRoot, ".pid-build.lock")) ==
                lockIdentity,
            description ~ " lock"
        );
    }

    private void assertRefusal(Fixture fixture, string description)
    {
        const before = snapshot(fixture.root);
        const report = fixture.command().recover();
        assert(report.status == PidBuildRecoveryStatus.refused, description);
        assert(equal(snapshot(fixture.root), before), description);
    }

    private void assertInterruptedAndRecovered(
        Fixture fixture,
        PidBuildRollbackBoundary boundary,
        bool previousExisted,
        FileIdentity[3] originals,
        string description
    )
    {
        const before = snapshot(fixture.root);
        const transactionInitiallyAbsent = !exists(
            fixture.transactionRoot
        );
        auto command = fixture.command();
        command.checkBoundary = (PidBuildRollbackBoundary current) {
            if (current == boundary)
            {
                throw new Exception("injected rollback interruption");
            }
        };
        const interrupted = command.recover();
        assert(
            interrupted.status == PidBuildRecoveryStatus.interrupted,
            description ~ " interrupted got " ~
                interrupted.status.to!string ~ ": " ~ interrupted.diagnostic
        );
        const afterInterruption = snapshot(fixture.root);
        final switch (boundary)
        {
            case PidBuildRollbackBoundary.afterProjectOpen:
            case PidBuildRollbackBoundary.afterLockAcquire:
            case PidBuildRollbackBoundary.beforeReturnNewToStaging:
            case PidBuildRollbackBoundary.beforeRestoreOriginal:
            case PidBuildRollbackBoundary.beforeDeleteStaged:
                assert(
                    equal(afterInterruption, before),
                    description ~ " before boundary"
                );
                break;
            case PidBuildRollbackBoundary.beforeJournalRemoval:
                break;
            case PidBuildRollbackBoundary.afterReturnNewToStaging:
            case PidBuildRollbackBoundary.afterRestoreOriginal:
            case PidBuildRollbackBoundary.afterDeleteClaim:
            case PidBuildRollbackBoundary.afterDeleteStaged:
            case PidBuildRollbackBoundary.afterJournalRemoval:
                assert(
                    !equal(afterInterruption, before),
                    description ~ " after boundary"
                );
                break;
            case PidBuildRollbackBoundary.afterTransactionCleanup:
                if (!transactionInitiallyAbsent)
                {
                    assert(
                        !equal(afterInterruption, before),
                        description ~ " after boundary"
                    );
                }
                break;
            case PidBuildRollbackBoundary.duringTransactionCleanup:
                break;
        }
        const recovered = fixture.command().recover();
        assert(
            recovered.status == PidBuildRecoveryStatus.rolledBack,
            description ~ " recovered got " ~
                recovered.status.to!string ~ ": " ~ recovered.diagnostic
        );
        assertOriginalGeneration(
            fixture,
            previousExisted,
            originals
        );
        assert(afterInterruption.length != 0);
    }

    private struct ConfiguredFixture
    {
        Fixture fixture;
        bool previousExisted;
        FileIdentity[3] originals;
    }

    private ConfiguredFixture configuredSingle(
        bool previousExisted,
        SingleState state
    )
    {
        auto fixture = Fixture.create(previousExisted);
        const originals = preparePublication(fixture, previousExisted);
        transition(
            fixture.executable,
            previousExisted,
            state
        );
        return ConfiguredFixture(fixture, previousExisted, originals);
    }

    private ConfiguredFixture configuredClean()
    {
        auto fixture = Fixture.create(true);
        const originals = preparePublication(fixture, true);
        transition(fixture.executable, true, SingleState.rollbackClean);
        transition(fixture.object, true, SingleState.rollbackClean);
        transition(fixture.registration, true, SingleState.rollbackClean);
        return ConfiguredFixture(fixture, true, originals);
    }

    private ConfiguredFixture configuredInvalidRegistration(
        string invalidRegistration
    )
    {
        auto fixture = Fixture.create(true);
        write(
            fixture.registration.destination,
            invalidRegistration
        );
        const originals = preparePublication(fixture, true);
        transition(
            fixture.executable,
            true,
            SingleState.rollbackClean
        );
        transition(
            fixture.object,
            true,
            SingleState.rollbackClean
        );
        transition(
            fixture.registration,
            true,
            SingleState.rollbackClean
        );
        return ConfiguredFixture(fixture, true, originals);
    }

    private class HarnessError : Error
    {
        this(string message)
        {
            super(message);
        }
    }

    private void requireHarness(bool condition, string message)
    {
        if (!condition)
        {
            throw new HarnessError(message);
        }
    }

    private int lockProject(Fixture fixture)
    {
        const path = buildPath(fixture.projectRoot, ".pid-build.lock");
        const descriptor = open(
            path.toStringz,
            O_RDWR | O_CLOEXEC
        );
        requireHarness(descriptor >= 0, "Could not open project lock");
        requireHarness(
            flock(descriptor, LOCK_EX | LOCK_NB) == 0,
            "Could not lock project"
        );
        return descriptor;
    }

    private string sameLength(string value, char fill)
    {
        string result;
        while (result.length < value.length)
        {
            result ~= fill;
        }
        return result;
    }

    private void replaceWithDifferentFile(
        string path,
        string contents
    )
    {
        if (exists(path))
        {
            remove(path);
        }
        write(path, contents);
    }

    private void assertSubstitutionRefusal(
        Fixture fixture,
        PidBuildRollbackBoundary boundary,
        void delegate() substitute,
        string description
    )
    {
        bool injected;
        string[] afterSubstitution;
        auto command = fixture.command();
        command.checkBoundary = (PidBuildRollbackBoundary current) {
            if (!injected && current == boundary)
            {
                injected = true;
                try
                {
                    substitute();
                }
                catch (Throwable error)
                {
                    throw new HarnessError(
                        "Could not inject " ~ description ~ ": " ~ error.msg
                    );
                }
                afterSubstitution = snapshot(fixture.root);
            }
        };
        const report = command.recover();
        requireHarness(injected, description ~ " boundary was not reached");
        assert(
            equal(snapshot(fixture.root), afterSubstitution),
            description ~ " mutated after substitution"
        );
        assert(report.status == PidBuildRecoveryStatus.refused, description);
    }

    private void rb01()

    { auto c = configuredSingle(true, SingleState.prepared);
        scope(exit) c.fixture.dispose(); assertRollback(c.fixture, true, c.originals, "RB-01"); }
    private void rb02()
    { auto c = configuredSingle(true, SingleState.backedUp);
        scope(exit) c.fixture.dispose(); assertRollback(c.fixture, true, c.originals, "RB-02"); }
    private void rb03()
    { auto c = configuredSingle(true, SingleState.published);
        scope(exit) c.fixture.dispose(); assertRollback(c.fixture, true, c.originals, "RB-03"); }
    private void rb04()
    { auto c = configuredSingle(true, SingleState.backedUp);
        scope(exit) c.fixture.dispose(); assertRollback(c.fixture, true, c.originals, "RB-04"); }
    private void rb05()
    { auto c = configuredSingle(true, SingleState.prepared);
        scope(exit) c.fixture.dispose(); assertRollback(c.fixture, true, c.originals, "RB-05"); }
    private void rb06()
    { auto c = configuredSingle(true, SingleState.rollbackClean);
        scope(exit) c.fixture.dispose(); assertRollback(c.fixture, true, c.originals, "RB-06"); }
    private void rb07()
    { auto c = configuredSingle(false, SingleState.prepared);
        scope(exit) c.fixture.dispose(); assertRollback(c.fixture, false, c.originals, "RB-07"); }
    private void rb08()
    { auto c = configuredSingle(false, SingleState.published);
        scope(exit) c.fixture.dispose(); assertRollback(c.fixture, false, c.originals, "RB-08"); }
    private void rb09()
    { auto c = configuredSingle(false, SingleState.prepared);
        scope(exit) c.fixture.dispose(); assertRollback(c.fixture, false, c.originals, "RB-09"); }
    private void rb10()
    { auto c = configuredSingle(false, SingleState.rollbackClean);
        scope(exit) c.fixture.dispose(); assertRollback(c.fixture, false, c.originals, "RB-10"); }

    private void rb11()

    {
        auto c = configuredSingle(true, SingleState.published);
        scope (exit) c.fixture.dispose();
        assertInterruptedAndRecovered(
            c.fixture,
            PidBuildRollbackBoundary.beforeReturnNewToStaging,
            true,
            c.originals,
            "RB-11"
        );
    }

    private void rb12()

    {
        auto c = configuredSingle(true, SingleState.published);
        scope (exit) c.fixture.dispose();
        assertInterruptedAndRecovered(
            c.fixture,
            PidBuildRollbackBoundary.afterReturnNewToStaging,
            true,
            c.originals,
            "RB-12"
        );
    }

    private void rb13()

    {
        auto c = configuredSingle(true, SingleState.backedUp);
        scope (exit) c.fixture.dispose();
        assertInterruptedAndRecovered(
            c.fixture,
            PidBuildRollbackBoundary.beforeRestoreOriginal,
            true,
            c.originals,
            "RB-13"
        );
    }

    private void rb14()

    {
        auto c = configuredSingle(true, SingleState.backedUp);
        scope (exit) c.fixture.dispose();
        assertInterruptedAndRecovered(
            c.fixture,
            PidBuildRollbackBoundary.afterRestoreOriginal,
            true,
            c.originals,
            "RB-14"
        );
    }

    private void rb15()

    {
        auto c = configuredSingle(true, SingleState.prepared);
        scope (exit) c.fixture.dispose();
        assertInterruptedAndRecovered(
            c.fixture,
            PidBuildRollbackBoundary.beforeDeleteStaged,
            true,
            c.originals,
            "RB-15"
        );
    }

    private void rb16()

    {
        auto c = configuredSingle(true, SingleState.prepared);
        scope (exit) c.fixture.dispose();
        assertInterruptedAndRecovered(
            c.fixture,
            PidBuildRollbackBoundary.afterDeleteStaged,
            true,
            c.originals,
            "RB-16"
        );
    }

    private void rb17()

    {
        auto c = configuredClean();
        scope (exit) c.fixture.dispose();
        assertInterruptedAndRecovered(
            c.fixture,
            PidBuildRollbackBoundary.duringTransactionCleanup,
            true,
            c.originals,
            "RB-17"
        );
    }

    private void rb18()

    {
        auto c = configuredClean();
        scope (exit) c.fixture.dispose();
        rmdirRecurse(c.fixture.transactionRoot);
        assertInterruptedAndRecovered(
            c.fixture,
            PidBuildRollbackBoundary.afterTransactionCleanup,
            true,
            c.originals,
            "RB-18"
        );
    }

    private void rb19()

    {
        auto c = configuredClean();
        scope (exit) c.fixture.dispose();
        assertInterruptedAndRecovered(
            c.fixture,
            PidBuildRollbackBoundary.beforeJournalRemoval,
            true,
            c.originals,
            "RB-19"
        );
    }

    private void rb20()

    {
        auto c = configuredClean();
        scope (exit) c.fixture.dispose();
        rmdirRecurse(c.fixture.transactionRoot);
        remove(c.fixture.journal);
        const before = snapshot(c.fixture.root);
        const report = c.fixture.command().recover();
        assert(
            report.status == PidBuildRecoveryStatus.nothingToRecover,
            "RB-20"
        );
        assert(equal(snapshot(c.fixture.root), before), "RB-20 preservation");
    }

    private void rb21()

    {
        auto f = Fixture.create();
        scope (exit) f.dispose();
        const originals = preparePublication(f, true);
        transition(f.executable, true, SingleState.prepared);
        transition(f.object, true, SingleState.published);
        transition(f.registration, true, SingleState.backedUp);
        assertRollback(f, true, originals, "RB-21");
    }

    private void rb22()

    {
        auto f = Fixture.create();
        scope (exit) f.dispose();
        const originals = preparePublication(f, true);
        transition(f.executable, true, SingleState.prepared);
        transition(f.object, true, SingleState.prepared);
        transition(f.registration, true, SingleState.published);
        assertRollback(f, true, originals, "RB-22");
    }

    private void rb23()

    {
        auto f = Fixture.create();
        scope (exit) f.dispose();
        const originals = preparePublication(f, true);
        transition(f.executable, true, SingleState.prepared);
        transition(f.object, true, SingleState.prepared);
        transition(f.registration, true, SingleState.prepared);
        assertRollback(f, true, originals, "RB-23");
    }

    private void rb24()

    {
        auto f = Fixture.create();
        scope (exit) f.dispose();
        const originals = preparePublication(f, true);
        transition(f.executable, true, SingleState.rollbackClean);
        transition(f.object, true, SingleState.rollbackClean);
        transition(f.registration, true, SingleState.rollbackClean);
        rmdirRecurse(f.transactionRoot);
        assertRollback(f, true, originals, "RB-24");
    }

    private void rb25()

    {
        auto f = Fixture.create();
        scope (exit) f.dispose();
        const originals = preparePublication(f, true);
        transition(f.executable, true, SingleState.published);
        transition(f.object, true, SingleState.backedUp);
        assertRollback(f, true, originals, "RB-25");
    }

    private void rb26()

    {
        auto f = Fixture.create();
        scope (exit) f.dispose();
        preparePublication(f, true);
        transition(f.executable, true, SingleState.published);
        transition(f.object, true, SingleState.backedUp);
        write(f.registration.destination, "unknown registration\n");
        assertRefusal(f, "RB-26");
    }

    private void rb27()

    {
        auto f = Fixture.create();
        scope (exit) f.dispose();
        preparePublication(f, true);
        write(f.executable.destination, "developer-authored\n");
        assertRefusal(f, "RB-27");
    }

    private void rb28()

    {
        auto f = Fixture.create();
        scope (exit) f.dispose();
        preparePublication(f, true);
        transition(f.executable, true, SingleState.backedUp);
        write(f.executable.backup, "substituted backup\n");
        assertRefusal(f, "RB-28");
    }

    private void rb29()

    {
        auto f = Fixture.create();
        scope (exit) f.dispose();
        preparePublication(f, true);
        transition(f.executable, true, SingleState.published);
        write(f.executable.staged, "substituted staging\n");
        assertRefusal(f, "RB-29");
    }

    private void rb30()

    {
        auto f = Fixture.create();
        scope (exit) f.dispose();
        preparePublication(f, true);
        remove(f.executable.destination);
        assertRefusal(f, "RB-30");
    }

    private void rb31()

    {
        auto f = Fixture.create();
        scope (exit) f.dispose();
        preparePublication(f, true);
        remove(f.executable.destination);
        symlink(f.executable.staged, f.executable.destination);
        assertRefusal(f, "RB-31");
    }

    private void rb32()

    {
        auto f = Fixture.create();
        scope (exit) f.dispose();
        preparePublication(f, true);
        transition(f.executable, true, SingleState.published);
        write(f.executable.staged, f.executable.newContents);
        assertRefusal(f, "RB-32");
    }

    private void rb33()

    {
        foreach (contents; ["{bad", "{\"schemaVersion\":99}", "{\"phase\":\"other\"}"])
        {
            auto f = Fixture.create();
            scope (exit) f.dispose();
            write(f.journal, contents);
            assertRefusal(f, "RB-33");
        }
    }

    unittest
    {
        auto f = Fixture.create();
        scope (exit) f.dispose();
        write(f.journal ~ ".tmp", "{}");
        assertRefusal(f, "RB-34");
    }

    unittest
    {
        auto f = Fixture.create();
        scope (exit) f.dispose();
        assertRefusal(f, "RB-35");
    }

    unittest
    {
        auto c = configuredClean();
        scope (exit) c.fixture.dispose();
        const first = c.fixture.command().recover();
        const afterFirst = snapshot(c.fixture.root);
        const second = c.fixture.command().recover();
        assert(first.status == PidBuildRecoveryStatus.rolledBack, "RB-36 first");
        assert(second.status == PidBuildRecoveryStatus.nothingToRecover, "RB-36 second");
        assert(equal(snapshot(c.fixture.root), afterFirst), "RB-36");
    }

    unittest
    {
        auto c = configuredSingle(true, SingleState.published);
        scope (exit) c.fixture.dispose();
        foreach (boundary; [
            PidBuildRollbackBoundary.beforeReturnNewToStaging,
            PidBuildRollbackBoundary.afterReturnNewToStaging,
            PidBuildRollbackBoundary.beforeRestoreOriginal
        ])
        {
            auto command = c.fixture.command();
            command.checkBoundary = (PidBuildRollbackBoundary current) {
                if (current == boundary)
                {
                    throw new Exception("repeated interruption");
                }
            };
            assert(
                command.recover().status ==
                    PidBuildRecoveryStatus.interrupted,
                "RB-37 interrupt"
            );
        }
        assert(
            c.fixture.command().recover().status ==
                PidBuildRecoveryStatus.rolledBack,
            "RB-37 complete"
        );
        assertOriginalGeneration(c.fixture, true, c.originals);
    }

    unittest
    {
        auto c = configuredSingle(true, SingleState.published);
        scope (exit) c.fixture.dispose();
        const originalIdentity = c.originals[0];
        assertRollback(c.fixture, true, c.originals, "RB-38");
        assert(identity(c.fixture.executable.destination) == originalIdentity);
    }

    unittest
    {
        auto c = configuredSingle(true, SingleState.rollbackClean);
        auto other = Fixture.create();
        scope (exit) c.fixture.dispose();
        scope (exit) other.dispose();
        const otherBefore = snapshot(other.root);
        assertRollback(c.fixture, true, c.originals, "RB-39");
        assert(equal(snapshot(other.root), otherBefore), "RB-39 other");
    }

    unittest
    {
        auto f = Fixture.create();
        scope (exit) f.dispose();
        write(f.journal, "{\"schemaVersion\":99}");
        const before = snapshot(f.root);
        const report = f.command().recover();
        assert(report.status == PidBuildRecoveryStatus.refused, "RB-40");
        assert(equal(snapshot(f.root), before), "RB-40 preservation");
    }

    private void rb34()

    {
        auto f = Fixture.create();
        scope (exit) f.dispose();
        write(f.journal ~ ".tmp", "{}");
        assertRefusal(f, "RB-34");
    }

    private void rb35()

    {
        auto f = Fixture.create();
        scope (exit) f.dispose();
        assertRefusal(f, "RB-35");
    }

    private void rb36()

    {
        auto c = configuredClean();
        scope (exit) c.fixture.dispose();
        const first = c.fixture.command().recover();
        const afterFirst = snapshot(c.fixture.root);
        const second = c.fixture.command().recover();
        assert(first.status == PidBuildRecoveryStatus.rolledBack, "RB-36 first");
        assert(second.status == PidBuildRecoveryStatus.nothingToRecover, "RB-36 second");
        assert(equal(snapshot(c.fixture.root), afterFirst), "RB-36");
    }

    private void rb37()

    {
        auto c = configuredSingle(true, SingleState.published);
        scope (exit) c.fixture.dispose();
        foreach (boundary; [
            PidBuildRollbackBoundary.beforeReturnNewToStaging,
            PidBuildRollbackBoundary.afterReturnNewToStaging,
            PidBuildRollbackBoundary.beforeRestoreOriginal
        ])
        {
            auto command = c.fixture.command();
            command.checkBoundary = (PidBuildRollbackBoundary current) {
                if (current == boundary)
                {
                    throw new Exception("repeated interruption");
                }
            };
            assert(
                command.recover().status ==
                    PidBuildRecoveryStatus.interrupted,
                "RB-37 interrupt"
            );
        }
        assert(
            c.fixture.command().recover().status ==
                PidBuildRecoveryStatus.rolledBack,
            "RB-37 complete"
        );
        assertOriginalGeneration(c.fixture, true, c.originals);
    }

    private void rb38()

    {
        auto c = configuredSingle(true, SingleState.published);
        scope (exit) c.fixture.dispose();
        const originalIdentity = c.originals[0];
        assertRollback(c.fixture, true, c.originals, "RB-38");
        assert(identity(c.fixture.executable.destination) == originalIdentity);
    }

    private void rb39()

    {
        auto c = configuredSingle(true, SingleState.rollbackClean);
        auto other = Fixture.create();
        scope (exit) c.fixture.dispose();
        scope (exit) other.dispose();
        const otherBefore = snapshot(other.root);
        assertRollback(c.fixture, true, c.originals, "RB-39");
        assert(equal(snapshot(other.root), otherBefore), "RB-39 other");
    }

    private void rb40()

    {
        auto f = Fixture.create();
        scope (exit) f.dispose();
        write(f.journal, "{\"schemaVersion\":99}");
        const before = snapshot(f.root);
        const report = f.command().recover();
        assert(report.status == PidBuildRecoveryStatus.refused, "RB-40");
        assert(equal(snapshot(f.root), before), "RB-40 preservation");
    }

    private void toctou01()
    {
        auto c = configuredSingle(true, SingleState.backedUp);
        scope (exit) c.fixture.dispose();
        const preserved = buildPath(
            c.fixture.root,
            "preserved-original"
        );
        assertSubstitutionRefusal(
            c.fixture,
            PidBuildRollbackBoundary.beforeRestoreOriginal,
            () {
                rename(c.fixture.executable.backup, preserved);
                write(
                    c.fixture.executable.backup,
                    "substituted-backup\n"
                );
            },
            "TOCTOU-01"
        );
        assert(identity(preserved) == c.originals[0]);
    }

    private void toctou02()
    {
        auto c = configuredSingle(true, SingleState.backedUp);
        scope (exit) c.fixture.dispose();
        const developerIdentity = "developer destination\n";
        assertSubstitutionRefusal(
            c.fixture,
            PidBuildRollbackBoundary.beforeRestoreOriginal,
            () {
                write(c.fixture.executable.destination, developerIdentity);
            },
            "TOCTOU-02"
        );
        assert(
            cast(string) read(c.fixture.executable.destination) ==
                developerIdentity
        );
    }

    private void toctou03()
    {
        auto c = configuredSingle(true, SingleState.published);
        scope (exit) c.fixture.dispose();
        const developerContents = "developer replaced destination\n";
        assertSubstitutionRefusal(
            c.fixture,
            PidBuildRollbackBoundary.beforeReturnNewToStaging,
            () {
                replaceWithDifferentFile(
                    c.fixture.executable.destination,
                    developerContents
                );
            },
            "TOCTOU-03"
        );
        assert(
            cast(string) read(c.fixture.executable.destination) ==
                developerContents
        );
    }

    private void toctou04()
    {
        auto c = configuredSingle(true, SingleState.published);
        scope (exit) c.fixture.dispose();
        const developerContents = "developer staging occupant\n";
        assertSubstitutionRefusal(
            c.fixture,
            PidBuildRollbackBoundary.beforeReturnNewToStaging,
            () {
                write(c.fixture.executable.staged, developerContents);
            },
            "TOCTOU-04"
        );
        assert(
            cast(string) read(c.fixture.executable.staged) ==
                developerContents
        );
    }

    private void toctou05()
    {
        auto c = configuredSingle(true, SingleState.prepared);
        scope (exit) c.fixture.dispose();
        const developerContents = "developer staged replacement\n";
        assertSubstitutionRefusal(
            c.fixture,
            PidBuildRollbackBoundary.beforeDeleteStaged,
            () {
                replaceWithDifferentFile(
                    c.fixture.executable.staged,
                    developerContents
                );
            },
            "TOCTOU-05"
        );
        assert(
            cast(string) read(c.fixture.executable.staged) ==
                developerContents
        );
    }

    private void toctou06()
    {
        auto c = configuredSingle(true, SingleState.backedUp);
        scope (exit) c.fixture.dispose();
        const external = buildPath(c.fixture.root, "external-target");
        const preserved = buildPath(c.fixture.root, "preserved-original");
        write(external, "external target bytes\n");
        const externalBefore = identity(external);
        assertSubstitutionRefusal(
            c.fixture,
            PidBuildRollbackBoundary.beforeRestoreOriginal,
            () {
                rename(c.fixture.executable.backup, preserved);
                symlink(external, c.fixture.executable.backup);
            },
            "TOCTOU-06"
        );
        assert(identity(preserved) == c.originals[0]);
        assert(identity(external) == externalBefore);
        assert(isSymlink(c.fixture.executable.backup));
    }

    private void toctou07()
    {
        auto c = configuredSingle(true, SingleState.backedUp);
        scope (exit) c.fixture.dispose();
        const external = buildPath(c.fixture.root, "external-target");
        write(external, "external destination target\n");
        const externalBefore = identity(external);
        assertSubstitutionRefusal(
            c.fixture,
            PidBuildRollbackBoundary.beforeRestoreOriginal,
            () {
                symlink(external, c.fixture.executable.destination);
            },
            "TOCTOU-07"
        );
        assert(identity(external) == externalBefore);
        assert(isSymlink(c.fixture.executable.destination));
    }

    private void toctou08()
    {
        auto c = configuredSingle(true, SingleState.published);
        scope (exit) c.fixture.dispose();
        const external = buildPath(c.fixture.root, "external-target");
        write(external, "external staging target\n");
        const externalBefore = identity(external);
        assertSubstitutionRefusal(
            c.fixture,
            PidBuildRollbackBoundary.beforeReturnNewToStaging,
            () {
                symlink(external, c.fixture.executable.staged);
            },
            "TOCTOU-08"
        );
        assert(identity(external) == externalBefore);
        assert(isSymlink(c.fixture.executable.staged));
    }

    private void toctou09()
    {
        auto c = configuredSingle(true, SingleState.backedUp);
        scope (exit) c.fixture.dispose();
        const preserved = buildPath(
            c.fixture.root,
            "preserved-original"
        );
        const replacement = sameLength(
            c.fixture.executable.oldContents,
            'X'
        );
        requireHarness(
            replacement.length ==
                c.fixture.executable.oldContents.length,
            "same-size replacement setup failed"
        );
        assertSubstitutionRefusal(
            c.fixture,
            PidBuildRollbackBoundary.beforeRestoreOriginal,
            () {
                rename(c.fixture.executable.backup, preserved);
                write(c.fixture.executable.backup, replacement);
            },
            "TOCTOU-09"
        );
        assert(identity(preserved) == c.originals[0]);
        assert(
            cast(string) read(c.fixture.executable.backup) == replacement
        );
    }

    private void toctou10()
    {
        auto c = configuredSingle(true, SingleState.backedUp);
        scope (exit) c.fixture.dispose();
        const developer = buildPath(c.fixture.root, "developer-content.txt");
        const preserved = buildPath(c.fixture.root, "preserved-original");
        write(developer, "Developer hard-link content\n");
        const developerBefore = identity(developer);
        assertSubstitutionRefusal(
            c.fixture,
            PidBuildRollbackBoundary.beforeRestoreOriginal,
            () {
                rename(c.fixture.executable.backup, preserved);
                if (
                    link(
                        developer.toStringz,
                        c.fixture.executable.backup.toStringz
                    ) != 0
                )
                {
                    throw new HarnessError("hard-link creation failed");
                }
            },
            "TOCTOU-10"
        );
        assert(identity(preserved) == c.originals[0]);
        assert(identity(developer) == developerBefore);
        assert(
            identity(c.fixture.executable.backup) == developerBefore
        );
    }

    private void toctou11()
    {
        auto fixture = Fixture.create();
        scope (exit) fixture.dispose();
        const originals = preparePublication(fixture, true);
        transition(
            fixture.executable,
            true,
            SingleState.backedUp
        );
        const preserved = buildPath(fixture.root, "preserved-original");
        assertSubstitutionRefusal(
            fixture,
            PidBuildRollbackBoundary.beforeRestoreOriginal,
            () {
                rename(fixture.executable.backup, preserved);
                write(
                    fixture.executable.backup,
                    "multi-artifact substitution\n"
                );
            },
            "TOCTOU-11"
        );
        assert(identity(preserved) == originals[0]);
        assert(exists(fixture.object.destination));
        assert(exists(fixture.registration.destination));
    }

    private void toctou12()
    {
        auto c = configuredSingle(true, SingleState.backedUp);
        scope (exit) c.fixture.dispose();
        const preserved = buildPath(
            c.fixture.root,
            "preserved-original"
        );
        bool injected;
        string[] afterSubstitution;
        auto command = c.fixture.command();
        command.checkBoundary = (PidBuildRollbackBoundary current) {
            if (
                !injected &&
                current == PidBuildRollbackBoundary.beforeRestoreOriginal
            )
            {
                injected = true;
                try
                {
                    rename(c.fixture.executable.backup, preserved);
                    write(
                        c.fixture.executable.backup,
                        "repeat substitution\n"
                    );
                }
                catch (Throwable error)
                {
                    throw new HarnessError(
                        "TOCTOU-12 injection failed: " ~ error.msg
                    );
                }
                afterSubstitution = snapshot(c.fixture.root);
            }
        };
        const first = command.recover();
        requireHarness(injected, "TOCTOU-12 boundary was not reached");
        const firstState = snapshot(c.fixture.root);
        const second = c.fixture.command().recover();
        const secondState = snapshot(c.fixture.root);
        assert(
            equal(firstState, afterSubstitution),
            "TOCTOU-12 first mutation"
        );
        assert(
            equal(secondState, firstState),
            "TOCTOU-12 repeat mutation"
        );
        assert(first.status == PidBuildRecoveryStatus.refused, "TOCTOU-12 first");
        assert(second.status == PidBuildRecoveryStatus.refused, "TOCTOU-12 second");
        assert(identity(preserved) == c.originals[0]);
    }

    private void assertRegistrationRefusal(
        string invalid,
        string description
    )
    {
        auto c = configuredInvalidRegistration(invalid);
        scope (exit) c.fixture.dispose();
        const before = snapshot(c.fixture.root);
        const report = c.fixture.command().recover();
        assert(
            report.status == PidBuildRecoveryStatus.refused,
            description ~ " " ~ report.diagnostic
        );
        assert(equal(snapshot(c.fixture.root), before), description);
    }

    private string validRegistrationAt(Fixture fixture)
    {
        return artifactRegistrationJson(
            fixture.executable.destination,
            fixture.object.destination,
            identity(fixture.executable.destination),
            identity(fixture.object.destination)
        );
    }

    private string registrationWithTopField()
    {
        auto fixture = Fixture.create();
        scope (exit) fixture.dispose();
        const valid = validRegistrationAt(fixture);
        return valid[0 .. $ - 1] ~ ",\"unknown\":true}";
    }

    private string registrationWithDuplicateKey()
    {
        auto fixture = Fixture.create();
        scope (exit) fixture.dispose();
        return "{\"schemaVersion\":1,\"schemaVersion\":1," ~
            "\"projectId\":\"" ~ projectId ~
            "\",\"artifacts\":" ~
            validRegistrationAt(fixture)[
                ("{\"schemaVersion\":1,\"projectId\":\"" ~
                    projectId ~ "\",\"artifacts\":").length .. $ - 1
            ] ~ "]";
    }

    private string registrationWithMutation(
        string needle,
        string replacement
    )
    {
        auto fixture = Fixture.create();
        scope (exit) fixture.dispose();
        const valid = validRegistrationAt(fixture);
        const index = valid.indexOf(needle);
        requireHarness(index >= 0, "registration mutation needle missing");
        return valid[0 .. index] ~ replacement ~
            valid[index + needle.length .. $];
    }

    private void regrec01()
    {
        assertRegistrationRefusal(registrationWithTopField(), "REGREC-01");
    }

    private void regrec02()
    {
        assertRegistrationRefusal(
            registrationWithDuplicateKey(),
            "REGREC-02"
        );
    }

    private void regrec03()
    {
        assertRegistrationRefusal(
            registrationWithMutation(
                "\"kind\":\"executable\"",
                "\"kind\":\"executable\",\"unexpected\":true"
            ),
            "REGREC-03"
        );
    }

    private void regrec04()
    {
        auto fixture = Fixture.create();
        scope (exit) fixture.dispose();
        const valid = validRegistrationAt(fixture);
        const first = valid.indexOf("{\"path\":");
        requireHarness(first >= 0, "artifact entry missing");
        const end = valid.indexOf("},{\"path\":", first);
        requireHarness(end >= 0, "second artifact entry missing");
        const entry = valid[first .. end + 1];
        assertRegistrationRefusal(
            valid[0 .. end + 2] ~ entry ~
                valid[end + 2 .. $],
            "REGREC-04"
        );
    }

    private void regrec05()
    {
        assertRegistrationRefusal(
            registrationWithMutation(
                "\"kind\":\"executable\"",
                "\"kind\":\"library\""
            ),
            "REGREC-05"
        );
    }

    private void regrec06()
    {
        assertRegistrationRefusal(
            registrationWithMutation(
                "\"path\":\"publication-program\"," ~
                    "\"kind\":\"executable\"",
                "\"path\":\"publication-program\"," ~
                    "\"kind\":\"object\""
            ),
            "REGREC-06"
        );
    }

    private void regrec07()
    {
        foreach (path; [
            "/tmp/program",
            "../program",
            "nested/program",
            ".pid-project.json"
        ])
        {
            assertRegistrationRefusal(
                registrationWithMutation(
                    "\"path\":\"publication-program\"",
                    "\"path\":\"" ~ path ~ "\""
                ),
                "REGREC-07"
            );
        }
    }

    private void regrec08()
    {
        assertRegistrationRefusal(
            registrationWithMutation(
                "\"projectId\":\"" ~ projectId ~ "\"",
                "\"projectId\":\"other-project\""
            ),
            "REGREC-08"
        );
    }

    private void regrec09()
    {
        auto fixture = Fixture.create();
        scope (exit) fixture.dispose();
        const valid = validRegistrationAt(fixture);
        const size = identity(fixture.executable.destination).size;
        const changed = valid.replace(
            "\"sizeBytes\":" ~ size.to!string,
            "\"sizeBytes\":999999"
        );
        assertRegistrationRefusal(changed, "REGREC-09");
    }

    private void regrec10()
    {
        auto c = configuredInvalidRegistration(
            {
                auto fixture = Fixture.create();
                scope (exit) fixture.dispose();
                return validRegistrationAt(fixture);
            }()
        );
        scope (exit) c.fixture.dispose();
        const report = c.fixture.command().recover();
        assert(
            report.status == PidBuildRecoveryStatus.rolledBack,
            "REGREC-10 " ~ report.diagnostic
        );
    }

    private void regrecPartial01()
    {
        auto fixture = Fixture.create();
        scope (exit) fixture.dispose();
        write(
            fixture.registration.destination,
            "{\"schemaVersion\":1,\"schemaVersion\":1," ~
                "\"projectId\":\"" ~ projectId ~
                "\",\"artifacts\":[]}"
        );
        const originals = preparePublication(fixture, true);
        transition(fixture.executable, true, SingleState.prepared);
        transition(
            fixture.object,
            true,
            SingleState.backedUp
        );
        transition(
            fixture.registration,
            true,
            SingleState.backedUp
        );
        const before = snapshot(fixture.root);

        const report = fixture.command().recover();
        assert(
            equal(snapshot(fixture.root), before),
            "REGREC-PARTIAL-01 mutation before refusal"
        );

        assert(
            report.status == PidBuildRecoveryStatus.refused,
            "REGREC-PARTIAL-01 refusal: " ~ report.diagnostic
        );
        assert(
            identity(fixture.executable.destination) == originals[0],
            "REGREC-PARTIAL-01 executable identity"
        );
    }

    private ConfiguredFixture configuredQuarantine(string kind)
    {
        auto fixture = Fixture.create(true);
        const originals = preparePublication(fixture, true);
        const artifacts = [
            fixture.executable,
            fixture.object,
            fixture.registration
        ];
        foreach (artifact; artifacts)
        {
            if (artifact.kind == kind)
            {
                rename(
                    artifact.staged,
                    buildPath(
                        fixture.transactionRoot,
                        "quarantine-" ~ artifact.kind
                    )
                );
            }
            else
            {
                remove(artifact.staged);
            }
        }
        return ConfiguredFixture(fixture, true, originals);
    }

    private string quarantinePath(Fixture fixture, string kind)
    {
        return buildPath(
            fixture.transactionRoot,
            "quarantine-" ~ kind
        );
    }

    private void assertJournalSubstitutionRefusal(
        void delegate(Fixture, string) substitute,
        string description
    )
    {
        auto c = configuredClean();
        scope (exit) c.fixture.dispose();
        bool injected;
        string[] afterSubstitution;
        auto command = c.fixture.command();
        command.checkBoundary = (PidBuildRollbackBoundary current) {
            if (
                !injected &&
                current == PidBuildRollbackBoundary.beforeJournalRemoval
            )
            {
                injected = true;
                substitute(c.fixture, c.fixture.journal);
                afterSubstitution = snapshot(c.fixture.root);
            }
        };
        const report = command.recover();
        requireHarness(injected, description ~ " boundary was not reached");
        assert(
            report.status == PidBuildRecoveryStatus.refused,
            description ~ " refusal: " ~ report.diagnostic
        );
        assert(
            equal(snapshot(c.fixture.root), afterSubstitution),
            description ~ " mutation after substitution"
        );
    }

    private void delete01()
    {
        assertJournalSubstitutionRefusal(
            (Fixture fixture, string journal) {
                rename(journal, journal ~ ".verified");
                write(journal, "unrelated replacement journal\n");
            },
            "DELETE-01"
        );
    }

    private void delete02()
    {
        assertJournalSubstitutionRefusal(
            (Fixture fixture, string journal) {
                const external = buildPath(
                    fixture.root,
                    "external-journal-target"
                );
                write(external, "external target bytes\n");
                rename(journal, journal ~ ".verified");
                symlink(external, journal);
            },
            "DELETE-02"
        );
    }

    private void assertQuarantineSubstitutionRefusal(
        string kind,
        void delegate(Fixture, string) substitute,
        string description,
        bool afterClaim = false
    )
    {
        auto c = configuredQuarantine(kind);
        scope (exit) c.fixture.dispose();
        const target = afterClaim
            ? buildPath(
                c.fixture.transactionRoot,
                "quarantine-delete-" ~ kind
            )
            : quarantinePath(c.fixture, kind);
        bool injected;
        string[] afterSubstitution;
        auto command = c.fixture.command();
        command.checkBoundary = (PidBuildRollbackBoundary current) {
            if (
                !injected &&
                current == (
                    afterClaim
                    ? PidBuildRollbackBoundary.afterDeleteClaim
                    : PidBuildRollbackBoundary.beforeDeleteStaged
                )
            )
            {
                injected = true;
                substitute(c.fixture, target);
                afterSubstitution = snapshot(c.fixture.root);
            }
        };
        const report = command.recover();
        requireHarness(injected, description ~ " boundary was not reached");
        assert(
            report.status == PidBuildRecoveryStatus.refused,
            description ~ " refusal: " ~ report.diagnostic
        );
        assert(
            equal(snapshot(c.fixture.root), afterSubstitution),
            description ~ " substituted quarantine changed"
        );
    }

    private void delete03()
    {
        assertQuarantineSubstitutionRefusal(
            "executable",
            (Fixture fixture, string quarantine) {
                replaceWithDifferentFile(
                    quarantine,
                    "replacement executable quarantine\n"
                );
            },
            "DELETE-03"
        );
    }

    private void delete04()
    {
        assertQuarantineSubstitutionRefusal(
            "object",
            (Fixture fixture, string quarantine) {
                replaceWithDifferentFile(
                    quarantine,
                    "replacement object quarantine\n"
                );
            },
            "DELETE-04"
        );
    }

    private void delete05()
    {
        assertQuarantineSubstitutionRefusal(
            "registration",
            (Fixture fixture, string quarantine) {
                replaceWithDifferentFile(
                    quarantine,
                    "replacement registration quarantine\n"
                );
            },
            "DELETE-05"
        );
    }

    private void delete06()
    {
        auto c = configuredQuarantine("executable");
        scope (exit) c.fixture.dispose();
        const verified = identity(
            quarantinePath(c.fixture, "executable")
        );
        const target = buildPath(
            c.fixture.transactionRoot,
            "quarantine-delete-executable"
        );
        const replacement = sameLength(
            c.fixture.executable.newContents,
            'X'
        );
        bool injected;
        string[] afterSubstitution;
        auto command = c.fixture.command();
        command.checkBoundary = (PidBuildRollbackBoundary current) {
            if (
                !injected &&
                current == PidBuildRollbackBoundary.afterDeleteClaim
            )
            {
                injected = true;
                const replacementPath = target ~ ".replacement";
                write(replacementPath, replacement);
                requireHarness(
                    identity(replacementPath).inode != verified.inode,
                    "DELETE-06 replacement inode reused"
                );
                remove(target);
                rename(replacementPath, target);
                afterSubstitution = snapshot(c.fixture.root);
            }
        };
        const report = command.recover();
        requireHarness(injected, "DELETE-06 boundary was not reached");
        assert(
            report.status == PidBuildRecoveryStatus.refused,
            "DELETE-06 refusal"
        );
        assert(equal(snapshot(c.fixture.root), afterSubstitution),
            "DELETE-06 replacement deleted");
        assert(
            cast(string) read(target) == replacement,
            "DELETE-06 contents"
        );
        assert(
            identity(target).size == verified.size &&
                identity(target).inode != verified.inode,
            "DELETE-06 identity substitution"
        );
    }

    private void delete07()
    {
        assertQuarantineSubstitutionRefusal(
            "executable",
            (Fixture fixture, string quarantine) {
                const developer = buildPath(
                    fixture.root,
                    "developer-content.txt"
                );
                write(developer, "Developer content remains owned.\n");
                replaceWithDifferentFile(quarantine, "");
                remove(quarantine);
                if (link(developer.toStringz, quarantine.toStringz) != 0)
                {
                    throw new HarnessError("DELETE-07 hard link failed");
                }
            },
            "DELETE-07",
            true
        );
    }

    private void delete08()
    {
        auto fixture = Fixture.create(true);
        scope (exit) fixture.dispose();
        const originals = preparePublication(fixture, true);
        remove(fixture.object.staged);
        remove(fixture.registration.staged);
        auto command = fixture.command();
        bool injected;
        command.checkBoundary = (PidBuildRollbackBoundary current) {
            if (
                !injected &&
                current == PidBuildRollbackBoundary.afterDeleteClaim
            )
            {
                injected = true;
                throw new Exception("interrupt after deletion claim");
            }
        };
        const interrupted = command.recover();
        requireHarness(injected, "DELETE-08 claim was not reached");
        assert(
            interrupted.status == PidBuildRecoveryStatus.interrupted,
            "DELETE-08 interruption"
        );
        assert(
            exists(buildPath(
                fixture.transactionRoot,
                "quarantine-delete-executable"
            )),
            "DELETE-08 claim preserved"
        );
        assert(
            identity(fixture.executable.destination) == originals[0],
            "DELETE-08 original lost"
        );
        const recovered = fixture.command().recover();
        assert(
            recovered.status == PidBuildRecoveryStatus.rolledBack,
            "DELETE-08 restart: " ~ recovered.diagnostic
        );
        assertOriginalGeneration(fixture, true, originals);

        auto journalFixture = configuredClean();
        scope (exit) journalFixture.fixture.dispose();
        auto journalCommand = journalFixture.fixture.command();
        bool journalClaimed;
        journalCommand.checkBoundary = (
            PidBuildRollbackBoundary current
        ) {
            if (
                !journalClaimed &&
                current == PidBuildRollbackBoundary.afterDeleteClaim
            )
            {
                journalClaimed = true;
                throw new Exception("interrupt journal deletion claim");
            }
        };
        const journalInterrupted = journalCommand.recover();
        requireHarness(
            journalClaimed,
            "DELETE-08 journal claim was not reached"
        );
        assert(
            journalInterrupted.status ==
                PidBuildRecoveryStatus.interrupted,
            "DELETE-08 journal interruption"
        );
        assert(
            !exists(journalFixture.fixture.journal),
            "DELETE-08 journal original pathname remained"
        );
        assert(
            exists(journalFixture.fixture.journal ~ ".delete-claim"),
            "DELETE-08 journal claim preserved"
        );
        assert(
            identity(
                journalFixture.fixture.executable.destination
            ) == journalFixture.originals[0],
            "DELETE-08 journal restart original lost"
        );
        const journalRecovered = journalFixture.fixture.command().recover();
        assert(
            journalRecovered.status == PidBuildRecoveryStatus.rolledBack,
            "DELETE-08 journal restart: " ~ journalRecovered.diagnostic
        );
        assertOriginalGeneration(
            journalFixture.fixture,
            true,
            journalFixture.originals
        );
    }

    private void delete09()
    {
        auto c = configuredQuarantine("object");
        scope (exit) c.fixture.dispose();
        const target = quarantinePath(c.fixture, "object");
        auto command = c.fixture.command();
        bool injected;
        string[] afterSubstitution;
        command.checkBoundary = (PidBuildRollbackBoundary current) {
            if (
                !injected &&
                current == PidBuildRollbackBoundary.beforeDeleteStaged
            )
            {
                injected = true;
                replaceWithDifferentFile(
                    target,
                    "repeated refusal replacement\n"
                );
                afterSubstitution = snapshot(c.fixture.root);
            }
        };
        const first = command.recover();
        requireHarness(injected, "DELETE-09 boundary was not reached");
        assert(
            first.status == PidBuildRecoveryStatus.refused,
            "DELETE-09 first refusal"
        );
        assert(
            equal(snapshot(c.fixture.root), afterSubstitution),
            "DELETE-09 first mutation"
        );
        const second = c.fixture.command().recover();
        assert(
            second.status == PidBuildRecoveryStatus.refused,
            "DELETE-09 second refusal"
        );
        assert(
            equal(snapshot(c.fixture.root), afterSubstitution),
            "DELETE-09 repeated mutation"
        );
    }

    private enum CaseFailureClass
    {
        red,
        harness
    }

    private CaseFailureClass classifyCaseFailure(Throwable failure)
    {
        return cast(HarnessError) failure !is null
            ? CaseFailureClass.harness
            : CaseFailureClass.red;
    }

    private void harness01()
    {
        const classification = classifyCaseFailure(
            new HarnessError("fixture setup failed")
        );
        assert(
            classification == CaseFailureClass.harness,
            "HARNESS-01"
        );
    }

    private void harness02()
    {
        try
        {
            assert(false, "production rejection");
        }
        catch (AssertError error)
        {
            assert(
                classifyCaseFailure(error) == CaseFailureClass.red,
                "HARNESS-02"
            );
        }
    }

    private void harness03()
    {
        Throwable[] failures = [
            new HarnessError("first setup failed"),
            new AssertError("later production assertion")
        ];
        const first = classifyCaseFailure(failures[0]);
        const second = classifyCaseFailure(failures[1]);
        assert(first == CaseFailureClass.harness, "HARNESS-03 first");
        assert(second == CaseFailureClass.red, "HARNESS-03 second");
    }

    private void assertDurabilityFailure(
        string operation,
        string description,
        bool expectJournal
    )
    {
        auto c = configuredSingle(true, SingleState.published);
        scope (exit) c.fixture.dispose();
        auto command = c.fixture.command();
        bool injected;
        command.checkSynchronization = (string current) {
            if (!injected && current == operation)
            {
                injected = true;
                throw new Exception("injected fsync failure");
            }
        };
        const report = command.recover();
        requireHarness(injected, description ~ " synchronization not reached");
        assert(report.status == PidBuildRecoveryStatus.failed, description);
        assert(exists(c.fixture.journal) == expectJournal, description);
    }

    private void dur01()
    {
        assertDurabilityFailure(
            "staging-after-destination-move",
            "DUR-01",
            true
        );
    }

    private void dur02()
    {
        auto c = configuredClean();
        scope (exit) c.fixture.dispose();
        auto command = c.fixture.command();
        command.checkSynchronization = (string operation) {
            if (operation == "project-after-transaction-cleanup")
            {
                throw new Exception("cleanup fsync failed");
            }
        };
        const report = command.recover();
        assert(report.status == PidBuildRecoveryStatus.failed, "DUR-02");
        assert(exists(c.fixture.journal), "DUR-02 journal");
    }

    private void dur03()
    {
        auto c = configuredClean();
        scope (exit) c.fixture.dispose();
        auto command = c.fixture.command();
        command.checkSynchronization = (string operation) {
            if (operation == "project-after-journal-removal")
            {
                throw new Exception("journal fsync failed");
            }
        };
        const report = command.recover();
        assert(report.status == PidBuildRecoveryStatus.failed, "DUR-03");
        assert(!exists(c.fixture.journal), "DUR-03 unlinked");
    }

    private void dur04()
    {
        auto c = configuredClean();
        scope (exit) c.fixture.dispose();
        bool injected;
        auto command = c.fixture.command();
        command.checkSynchronization = (string operation) {
            if (
                !injected &&
                operation == "project-after-transaction-cleanup"
            )
            {
                injected = true;
                throw new Exception("partial cleanup fsync failed");
            }
        };
        const first = command.recover();
        requireHarness(injected, "DUR-04 injection");
        assert(first.status == PidBuildRecoveryStatus.failed, "DUR-04 first");
        assert(exists(c.fixture.journal), "DUR-04 journal");
        const second = c.fixture.command().recover();
        assert(
            second.status == PidBuildRecoveryStatus.rolledBack,
            "DUR-04 second"
        );
    }

    private void lock01()
    {
        auto fixture = Fixture.create();
        scope (exit) fixture.dispose();
        const lockPath = buildPath(fixture.projectRoot, ".pid-build.lock");
        write(lockPath, "");
        const descriptor = lockProject(fixture);
        scope (exit) close(descriptor);
        const report = fixture.command().recover();
        assert(
            report.status == PidBuildRecoveryStatus.refused,
            "LOCK-01"
        );
    }

    private void lock02()
    {
        auto fixture = Fixture.create();
        scope (exit) fixture.dispose();
        if (exists(fixture.journal))
        {
            remove(fixture.journal);
        }
        const lockPath = buildPath(fixture.projectRoot, ".pid-build.lock");
        const descriptor = lockProject(fixture);
        scope (exit) close(descriptor);
        const report = fixture.command().recover();
        assert(report.status == PidBuildRecoveryStatus.refused, "LOCK-02");
        assert(
            report.diagnostic.canFind("lock"),
            "LOCK-02 diagnostic"
        );
    }

    private void lock03()
    {
        auto fixture = Fixture.create();
        scope (exit) fixture.dispose();
        const before = snapshot(fixture.root);
        auto command = fixture.command();
        command.checkBoundary = (PidBuildRollbackBoundary current) {
            if (current == PidBuildRollbackBoundary.afterProjectOpen)
            {
                write(
                    fixture.journal ~ ".surprise",
                    "unexpected transaction\n"
                );
            }
        };
        const report = command.recover();
        assert(report.status == PidBuildRecoveryStatus.refused ||
            report.status == PidBuildRecoveryStatus.failed, "LOCK-03");
        assert(snapshot(fixture.root) != before, "LOCK-03 injection");
    }

    private void lock04()
    {
        auto c = configuredClean();
        scope (exit) c.fixture.dispose();
        const before = snapshot(c.fixture.root);
        auto command = c.fixture.command();
        command.checkBoundary = (PidBuildRollbackBoundary current) {
            if (current == PidBuildRollbackBoundary.afterLockAcquire)
            {
                const lockPath = buildPath(
                    c.fixture.projectRoot,
                    ".pid-build.lock"
                );
                rename(lockPath, lockPath ~ ".old");
                write(lockPath, "replacement lock\n");
            }
        };
        const report = command.recover();
        assert(report.status == PidBuildRecoveryStatus.refused, "LOCK-04");
        assert(snapshot(c.fixture.root) != before, "LOCK-04 injection");
    }

    private void lock05()
    {
        auto fixture = Fixture.create();
        scope (exit) fixture.dispose();
        const lockPath = buildPath(fixture.projectRoot, ".pid-build.lock");
        write(lockPath, "");
        auto command = fixture.command();
        command.checkBoundary = (PidBuildRollbackBoundary current) {
            if (current == PidBuildRollbackBoundary.afterProjectOpen)
            {
                remove(lockPath);
                symlink(buildPath(fixture.root, "outside"), lockPath);
            }
        };
        const report = command.recover();
        assert(report.status == PidBuildRecoveryStatus.refused, "LOCK-05");
    }

    private void lock06()
    {
        auto c = configuredClean();
        scope (exit) c.fixture.dispose();
        const lockPath = buildPath(c.fixture.projectRoot, ".pid-build.lock");
        const original = identity(lockPath);
        auto command = c.fixture.command();
        command.checkBoundary = (PidBuildRollbackBoundary current) {
            if (current == PidBuildRollbackBoundary.afterLockAcquire)
            {
                rename(lockPath, lockPath ~ ".old");
                write(lockPath, "replacement lock\n");
            }
        };
        const report = command.recover();
        assert(report.status == PidBuildRecoveryStatus.refused, "LOCK-06");
        assert(identity(lockPath ~ ".old") == original, "LOCK-06 old");
    }

    private void lock07()
    {
        auto c = configuredSingle(true, SingleState.published);
        scope (exit) c.fixture.dispose();
        const movedRoot = c.fixture.projectRoot ~ ".moved";
        const originalJournal = buildPath(
            movedRoot,
            journalName
        );
        auto command = c.fixture.command();
        command.checkBoundary = (PidBuildRollbackBoundary current) {
            if (current == PidBuildRollbackBoundary.afterProjectOpen)
            {
                rename(c.fixture.projectRoot, movedRoot);
                mkdirRecurse(c.fixture.projectRoot);
                write(
                    buildPath(
                        c.fixture.projectRoot,
                        ".pid-build-publication-transaction-unexpected"
                    ),
                    "unexpected path evidence\n"
                );
            }
        };
        const report = command.recover();
        assert(report.status == PidBuildRecoveryStatus.rolledBack, "LOCK-07");
        assert(!exists(originalJournal), "LOCK-07 retained root");
        assert(
            cast(string) read(buildPath(
                c.fixture.projectRoot,
                ".pid-build-publication-transaction-unexpected"
            )) == "unexpected path evidence\n",
            "LOCK-07 replacement"
        );
    }

    private void lock08()
    {
        auto fixture = Fixture.create();
        scope (exit) fixture.dispose();
        auto command = fixture.command();
        command.checkBoundary = (PidBuildRollbackBoundary current) {
            if (current == PidBuildRollbackBoundary.afterProjectOpen)
            {
                const unexpected = buildPath(
                    fixture.projectRoot,
                    ".pid-build-publication-transaction-unexpected"
                );
                mkdirRecurse(unexpected);
                write(
                    buildPath(unexpected, "evidence"),
                    "replacement-path evidence\n"
                );
            }
        };
        const report = command.recover();
        assert(report.status == PidBuildRecoveryStatus.refused, "LOCK-08");
    }

    private void assertCleanupSubstitution(
        string description,
        string delegate(Fixture) selectPath
    )
    {
        auto c = configuredClean();
        scope (exit) c.fixture.dispose();
        const selected = selectPath(c.fixture);
        const moved = selected ~ ".moved";
        FileIdentity movedIdentity;
        auto command = c.fixture.command();
        command.checkBoundary = (PidBuildRollbackBoundary current) {
            if (current == PidBuildRollbackBoundary.duringTransactionCleanup)
            {
                rename(selected, moved);
                movedIdentity = directoryIdentity(moved);
                mkdirRecurse(selected);
            }
        };
        const report = command.recover();
        requireHarness(movedIdentity.inode != 0, description ~ " injection");
        assert(report.status == PidBuildRecoveryStatus.refused, description);
        assert(exists(selected), description ~ " replacement");
        assert(
            directoryIdentity(moved) == movedIdentity,
            description ~ " moved"
        );
    }

    private void lock09()
    {
        assertCleanupSubstitution(
            "LOCK-09",
            (Fixture fixture) => fixture.transactionRoot
        );
    }

    private void lock10()
    {
        assertCleanupSubstitution(
            "LOCK-10",
            (Fixture fixture) => buildPath(
                fixture.transactionRoot,
                "staging"
            )
        );
    }

    private void lock11()
    {
        assertCleanupSubstitution(
            "LOCK-11",
            (Fixture fixture) => buildPath(
                fixture.transactionRoot,
                "backup"
            )
        );
    }

    private void lock12()
    {
        lock09();
    }

    private void lock13()
    {
        auto first = configuredClean();
        auto second = configuredClean();
        scope (exit) first.fixture.dispose();
        scope (exit) second.fixture.dispose();
        const secondBefore = snapshot(second.fixture.root);
        auto command = first.fixture.command();
        const report = command.recover();
        assert(report.status == PidBuildRecoveryStatus.rolledBack, "LOCK-13");
        assert(
            equal(snapshot(second.fixture.root), secondBefore),
            "LOCK-13 independent"
        );
    }

    private void lock14()
    {
        auto success = configuredClean();
        scope (exit) success.fixture.dispose();
        assert(
            success.fixture.command().recover().status ==
                PidBuildRecoveryStatus.rolledBack,
            "LOCK-14 success"
        );
        const successLock = lockProject(success.fixture);
        close(successLock);

        auto refused = Fixture.create();
        scope (exit) refused.dispose();
        write(refused.journal, "{bad");
        assert(
            refused.command().recover().status ==
                PidBuildRecoveryStatus.refused,
            "LOCK-14 refusal"
        );
        const refusedLock = lockProject(refused);
        close(refusedLock);
    }

    private void lock15()
    {
        auto fixture = Fixture.create();
        scope (exit) fixture.dispose();
        const lockPath = buildPath(fixture.projectRoot, ".pid-build.lock");
        remove(lockPath);
        if (exists(fixture.journal))
        {
            remove(fixture.journal);
        }
        if (exists(fixture.transactionRoot))
        {
            rmdirRecurse(fixture.transactionRoot);
        }
        const report = fixture.command().recover();
        assert(
            report.status == PidBuildRecoveryStatus.nothingToRecover,
            "LOCK-15"
        );
        assert(exists(lockPath), "LOCK-15 created");
    }

    private void lock16()
    {
        auto fixture = Fixture.create();
        scope (exit) fixture.dispose();
        const lockPath = buildPath(fixture.projectRoot, ".pid-build.lock");
        const original = identity(lockPath);
        if (exists(fixture.journal))
        {
            remove(fixture.journal);
        }
        if (exists(fixture.transactionRoot))
        {
            rmdirRecurse(fixture.transactionRoot);
        }
        const report = fixture.command().recover();
        assert(
            report.status == PidBuildRecoveryStatus.nothingToRecover,
            "LOCK-16"
        );
        assert(identity(lockPath) == original, "LOCK-16 identity");
    }

    alias RbCase = void function();

    int runIndependentRollbackCases()
    {
        static immutable(string[]) ids = [
            "RB-01",
            "RB-02",
            "RB-03",
            "RB-04",
            "RB-05",
            "RB-06",
            "RB-07",
            "RB-08",
            "RB-09",
            "RB-10",
            "RB-11",
            "RB-12",
            "RB-13",
            "RB-14",
            "RB-15",
            "RB-16",
            "RB-17",
            "RB-18",
            "RB-19",
            "RB-20",
            "RB-21",
            "RB-22",
            "RB-23",
            "RB-24",
            "RB-25",
            "RB-26",
            "RB-27",
            "RB-28",
            "RB-29",
            "RB-30",
            "RB-31",
            "RB-32",
            "RB-33",
            "RB-34",
            "RB-35",
            "RB-36",
            "RB-37",
            "RB-38",
            "RB-39",
            "RB-40",
        ];
        static const RbCase[] cases = [
            &rb01,
            &rb02,
            &rb03,
            &rb04,
            &rb05,
            &rb06,
            &rb07,
            &rb08,
            &rb09,
            &rb10,
            &rb11,
            &rb12,
            &rb13,
            &rb14,
            &rb15,
            &rb16,
            &rb17,
            &rb18,
            &rb19,
            &rb20,
            &rb21,
            &rb22,
            &rb23,
            &rb24,
            &rb25,
            &rb26,
            &rb27,
            &rb28,
            &rb29,
            &rb30,
            &rb31,
            &rb32,
            &rb33,
            &rb34,
            &rb35,
            &rb36,
            &rb37,
            &rb38,
            &rb39,
            &rb40,
        ];
        size_t passed;
        size_t red;
        size_t errors;
        foreach (index, runCase; cases)
        {
            try
            {
                runCase();
                writeln(ids[index], " PASS");
                passed++;
            }
            catch (AssertError failure)
            {
                writeln(ids[index], " RED - ", failure.msg);
                red++;
            }
            catch (Throwable failure)
            {
                writeln(ids[index], " HARNESS ERROR - ", failure.msg);
                errors++;
            }
        }
        writeln("TOTAL=", cases.length, " PASS=", passed,
            " RED=", red, " HARNESS_ERROR=", errors);
        return passed == cases.length ? 0 : 1;
    }

    int runIndependentToctouCases()
    {
        static immutable(string[]) ids = [
            "TOCTOU-01",
            "TOCTOU-02",
            "TOCTOU-03",
            "TOCTOU-04",
            "TOCTOU-05",
            "TOCTOU-06",
            "TOCTOU-07",
            "TOCTOU-08",
            "TOCTOU-09",
            "TOCTOU-10",
            "TOCTOU-11",
            "TOCTOU-12",
        ];
        static const RbCase[] cases = [
            &toctou01,
            &toctou02,
            &toctou03,
            &toctou04,
            &toctou05,
            &toctou06,
            &toctou07,
            &toctou08,
            &toctou09,
            &toctou10,
            &toctou11,
            &toctou12,
        ];
        size_t passed;
        size_t red;
        size_t errors;
        foreach (index, runCase; cases)
        {
            try
            {
                runCase();
                writeln(ids[index], " PASS");
                passed++;
            }
            catch (HarnessError error)
            {
                writeln(ids[index], " HARNESS ERROR - ", error.msg);
                errors++;
            }
            catch (AssertError failure)
            {
                writeln(ids[index], " RED - ", failure.msg);
                red++;
            }
            catch (Throwable failure)
            {
                writeln(ids[index], " HARNESS ERROR - ", failure.msg);
                errors++;
            }
        }
        writeln("TOCTOU_TOTAL=", cases.length, " PASS=", passed,
            " RED=", red, " HARNESS_ERROR=", errors);
        return passed == cases.length ? 0 : 1;
    }

    int runIndependentLockCases()
    {
        static immutable(string[]) ids = [
            "LOCK-01", "LOCK-02", "LOCK-03", "LOCK-04",
            "LOCK-05", "LOCK-06", "LOCK-07", "LOCK-08",
            "LOCK-09", "LOCK-10", "LOCK-11", "LOCK-12",
            "LOCK-13", "LOCK-14", "LOCK-15", "LOCK-16",
        ];
        static const RbCase[] cases = [
            &lock01, &lock02, &lock03, &lock04,
            &lock05, &lock06, &lock07, &lock08,
            &lock09, &lock10, &lock11, &lock12,
            &lock13, &lock14, &lock15, &lock16,
        ];
        size_t passed;
        size_t red;
        size_t errors;
        foreach (index, runCase; cases)
        {
            try
            {
                runCase();
                writeln(ids[index], " PASS");
                passed++;
            }
            catch (HarnessError error)
            {
                writeln(ids[index], " HARNESS ERROR - ", error.msg);
                errors++;
            }
            catch (AssertError failure)
            {
                writeln(ids[index], " RED - ", failure.msg);
                red++;
            }
            catch (Throwable failure)
            {
                writeln(ids[index], " HARNESS ERROR - ", failure.msg);
                errors++;
            }
        }
        writeln("LOCK_TOTAL=", cases.length, " PASS=", passed,
            " RED=", red, " HARNESS_ERROR=", errors);
        return passed == cases.length ? 0 : 1;
    }

    int runUow3Cases()
    {
        static immutable(string[]) ids = [
            "REGREC-01", "REGREC-02", "REGREC-03", "REGREC-04",
            "REGREC-05", "REGREC-06", "REGREC-07", "REGREC-08",
            "REGREC-09", "REGREC-10", "HARNESS-01", "HARNESS-02",
            "HARNESS-03", "DUR-01", "DUR-02", "DUR-03", "DUR-04",
            "REGREC-PARTIAL-01",
        ];
        static const RbCase[] cases = [
            &regrec01, &regrec02, &regrec03, &regrec04,
            &regrec05, &regrec06, &regrec07, &regrec08,
            &regrec09, &regrec10, &harness01, &harness02,
            &harness03, &dur01, &dur02, &dur03, &dur04,
            &regrecPartial01,
        ];
        size_t passed;
        size_t red;
        size_t errors;
        foreach (index, runCase; cases)
        {
            try
            {
                runCase();
                writeln(ids[index], " PASS");
                passed++;
            }
            catch (HarnessError error)
            {
                writeln(ids[index], " HARNESS ERROR - ", error.msg);
                errors++;
            }
            catch (AssertError failure)
            {
                writeln(ids[index], " RED - ", failure.msg);
                red++;
            }
            catch (Throwable failure)
            {
                writeln(ids[index], " HARNESS ERROR - ", failure.msg);
                errors++;
            }
        }
        writeln("UOW3_TOTAL=", cases.length, " PASS=", passed,
            " RED=", red, " HARNESS_ERROR=", errors);
        return passed == cases.length ? 0 : 1;
    }

    int runDeleteCases()
    {
        static immutable(string[]) ids = [
            "DELETE-01", "DELETE-02", "DELETE-03",
            "DELETE-04", "DELETE-05", "DELETE-06",
            "DELETE-07", "DELETE-08", "DELETE-09",
        ];
        static const RbCase[] cases = [
            &delete01, &delete02, &delete03,
            &delete04, &delete05, &delete06,
            &delete07, &delete08, &delete09,
        ];
        size_t passed;
        size_t red;
        size_t errors;
        foreach (index, runCase; cases)
        {
            try
            {
                runCase();
                writeln(ids[index], " PASS");
                passed++;
            }
            catch (HarnessError error)
            {
                writeln(ids[index], " HARNESS ERROR - ", error.msg);
                errors++;
            }
            catch (AssertError failure)
            {
                writeln(ids[index], " RED - ", failure.msg);
                red++;
            }
            catch (Throwable failure)
            {
                writeln(ids[index], " HARNESS ERROR - ", failure.msg);
                errors++;
            }
        }
        writeln("DELETE_TOTAL=", cases.length, " PASS=", passed,
            " RED=", red, " HARNESS_ERROR=", errors);
        return passed == cases.length ? 0 : 1;
    }

    int main()
    {
        const rollbackExit = runIndependentRollbackCases();
        const toctouExit = runIndependentToctouCases();
        const lockExit = runIndependentLockCases();
        const uow3Exit = runUow3Cases();
        const deleteExit = runDeleteCases();
        return rollbackExit != 0 || toctouExit != 0 ||
                lockExit != 0 || uow3Exit != 0 || deleteExit != 0
            ? 1
            : 0;
    }
}
