module settings_startup_reconciliation_red;

import pid.cli :
    PidCliContext,
    PidCliOutput,
    runPidInitEntry;
import pid.common.state : PidPaths;
import pid.init :
    PidInitCommand,
    PreparedSettingsCandidate,
    SettingsCandidateIo,
    SettingsPublicationIo,
    SettingsRecoveryIo,
    SettingsRecoveryOutcome,
    SettingsRecoveryReport,
    prepareSettingsCandidate;
import std.algorithm : canFind, equal, sort;
import std.file :
    SpanMode,
    dirEntries,
    exists,
    mkdirRecurse,
    read,
    rmdirRecurse,
    tempDir,
    write;
import std.json : JSONValue, parseJSON;
import std.path : buildPath, relativePath;
import std.string : replace;
import std.uuid : randomUUID;

private struct Fixture
{
    string root;
    string devRoot;
    string settingsDirectory;
    string settingsFile;

    static Fixture create()
    {
        const root = buildPath(
            tempDir(),
            "pid-settings-startup-red-" ~ randomUUID().toString()
        );
        mkdirRecurse(buildPath(root, "app"));
        mkdirRecurse(buildPath(root, "chapter"));
        write(buildPath(root, "app", "pubspec.yaml"), "name: pid\n");
        return Fixture(
            root,
            buildPath(root, "dev"),
            buildPath(root, "config", "PiD"),
            buildPath(root, "config", "PiD", "settings.json")
        );
    }

    void dispose()
    {
        if (exists(root))
        {
            rmdirRecurse(root);
        }
    }

    SettingsCandidateIo candidateIo()
    {
        SettingsCandidateIo result;
        result.candidatePath = (
            string directory,
            string identity
        ) => buildPath(directory, identity ~ ".candidate");
        return result;
    }

    PreparedSettingsCandidate abandon(string identity)
    {
        mkdirRecurse(settingsDirectory);
        return prepareSettingsCandidate(
            settingsDirectory,
            identity,
            candidateIo()
        );
    }

    PidCliOutput run(
        string[] arguments,
        SettingsCandidateIo candidateIo,
        SettingsPublicationIo publicationIo,
        SettingsRecoveryIo recoveryIo,
        void delegate(SettingsRecoveryReport) recoveryObserver = null
    )
    {
        auto context = PidCliContext(root, devRoot, settingsFile);
        return runPidInitEntry(
            arguments,
            () => context,
            (PidCliContext resolved) {
                auto command = PidInitCommand(
                    PidPaths(root, devRoot, settingsFile),
                    null
                );
                command.settingsCandidateIo = candidateIo;
                command.settingsPublicationIo = publicationIo;
                command.settingsRecoveryIo = recoveryIo;
                command.settingsRecoveryObserver = recoveryObserver;
                return command;
            }
        );
    }
}

private const(ubyte)[] readBytes(string path)
{
    return cast(const(ubyte)[]) read(path);
}

private string[] snapshot(string root)
{
    string[] result;
    foreach (entry; dirEntries(root, SpanMode.depth, false))
    {
        const relative = relativePath(entry.name, root);
        if (entry.isDir)
        {
            result ~= "D " ~ relative;
        }
        else if (entry.isFile)
        {
            result ~= "F " ~ relative ~ " " ~
                cast(string) read(entry.name);
        }
        else
        {
            result ~= "O " ~ relative;
        }
    }
    sort(result);
    return result;
}

private string ownershipPath(PreparedSettingsCandidate candidate)
{
    return candidate.path ~ ".ownership.json";
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const abandoned = fixture.abandon("start-01-abandoned");
    string[] order;
    auto recoveryIo = SettingsRecoveryIo.init;
    recoveryIo.beforeCleanup = (string artifact) {
        if (order.length == 0)
        {
            order ~= "recovery";
        }
    };
    auto candidateIo = fixture.candidateIo();
    candidateIo.candidatePath = (string directory, string identity) {
        order ~= "preparation";
        return buildPath(directory, identity ~ ".candidate");
    };

    const output = fixture.run(
        [],
        candidateIo,
        SettingsPublicationIo.init,
        recoveryIo,
        (SettingsRecoveryReport report) {
            assert(
                report.outcome == SettingsRecoveryOutcome.NOT_PUBLISHED,
                "START-01"
            );
        }
    );

    assert(output.exitCode == 0, "START-01");
    assert(order.length >= 2, "START-01");
    assert(equal(order[0 .. 2], ["recovery", "preparation"]), "START-01");
    assert(!exists(abandoned.path), "START-01");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const abandoned = fixture.abandon("start-02-abandoned");
    string preparedPath;
    auto candidateIo = fixture.candidateIo();
    candidateIo.candidatePath = (string directory, string identity) {
        preparedPath = buildPath(directory, identity ~ ".candidate");
        return preparedPath;
    };

    const output = fixture.run(
        [],
        candidateIo,
        SettingsPublicationIo.init,
        SettingsRecoveryIo.init
    );

    assert(output.exitCode == 0, "START-02");
    assert(preparedPath.length != 0, "START-02");
    assert(preparedPath != abandoned.path, "START-02");
    assert(exists(fixture.settingsFile), "START-02");
    assert(!exists(abandoned.path), "START-02");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const abandoned = fixture.abandon("start-03-abandoned");
    const sidecar = ownershipPath(abandoned);
    SettingsRecoveryReport observed;

    const output = fixture.run(
        [],
        fixture.candidateIo(),
        SettingsPublicationIo.init,
        SettingsRecoveryIo.init,
        (SettingsRecoveryReport report) {
            observed = report;
        }
    );

    assert(output.exitCode == 0, "START-03");
    assert(observed.ownedArtifacts.canFind(abandoned.path), "START-03");
    assert(observed.ownedArtifacts.canFind(sidecar), "START-03");
    assert(!exists(abandoned.path), "START-03");
    assert(!exists(sidecar), "START-03");
    assert(
        observed.outcome == SettingsRecoveryOutcome.NOT_PUBLISHED,
        "START-03"
    );
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    mkdirRecurse(fixture.settingsDirectory);
    const unknown = buildPath(
        fixture.settingsDirectory,
        "unknown.candidate"
    );
    const contents = "unknown candidate-shaped evidence\n";
    write(unknown, contents);

    const output = fixture.run(
        [],
        fixture.candidateIo(),
        SettingsPublicationIo.init,
        SettingsRecoveryIo.init
    );

    assert(output.exitCode == 0, "START-04");
    assert(exists(unknown), "START-04");
    assert(cast(string) read(unknown) == contents, "START-04");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    mkdirRecurse(fixture.settingsDirectory);
    const malformed = buildPath(
        fixture.settingsDirectory,
        "malformed.candidate.ownership.json"
    );
    const contents = "{malformed ownership metadata\n";
    write(malformed, contents);

    const output = fixture.run(
        [],
        fixture.candidateIo(),
        SettingsPublicationIo.init,
        SettingsRecoveryIo.init
    );

    assert(output.exitCode == 0, "START-05");
    assert(exists(malformed), "START-05");
    assert(cast(string) read(malformed) == contents, "START-05");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const abandoned = fixture.abandon("start-06-unverifiable");
    const sidecar = ownershipPath(abandoned);
    auto metadata = parseJSON(cast(string) read(sidecar));
    const recordedInode = metadata["candidateInode"].str;
    metadata["candidateInode"] = JSONValue("invalid-" ~ recordedInode);
    write(sidecar, metadata.toPrettyString() ~ "\n");
    const sidecarBytes = readBytes(sidecar);
    SettingsRecoveryReport observed;

    const output = fixture.run(
        [],
        fixture.candidateIo(),
        SettingsPublicationIo.init,
        SettingsRecoveryIo.init,
        (SettingsRecoveryReport report) {
            observed = report;
        }
    );

    assert(output.exitCode == 1, "START-06");
    assert(output.stderrText.canFind("BLOCKED"), "START-06");
    assert(
        observed.outcome == SettingsRecoveryOutcome.NOT_PUBLISHED,
        "START-06"
    );
    assert(observed.preservedArtifacts.canFind(abandoned.path), "START-06");
    assert(observed.preservedArtifacts.canFind(sidecar), "START-06");
    assert(exists(abandoned.path), "START-06");
    assert(exists(sidecar), "START-06");
    assert(equal(readBytes(sidecar), sidecarBytes), "START-06");
    assert(!exists(fixture.settingsFile), "START-06");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const abandoned = fixture.abandon("start-07-existing-settings");
    const existing = "existing Settings bytes must remain authoritative\n";
    write(fixture.settingsFile, existing);
    auto recoveryIo = SettingsRecoveryIo.init;
    int cleanupCalls;
    recoveryIo.beforeCleanup = (string artifact) {
        cleanupCalls++;
    };
    int recoveryCalls;

    const output = fixture.run(
        [],
        fixture.candidateIo(),
        SettingsPublicationIo.init,
        recoveryIo,
        (SettingsRecoveryReport report) {
            recoveryCalls++;
        }
    );

    assert(output.exitCode == 0, "START-07");
    assert(recoveryCalls == 0, "START-07");
    assert(cleanupCalls == 0, "START-07");
    assert(cast(string) read(fixture.settingsFile) == existing, "START-07");
    assert(exists(abandoned.path), "START-07");
    assert(exists(ownershipPath(abandoned)), "START-07");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    fixture.abandon("start-08-abandoned");
    int recoveryCalls;
    int preparationCalls;
    int cleanupCalls;
    auto candidateIo = fixture.candidateIo();
    candidateIo.candidatePath = (string directory, string identity) {
        preparationCalls++;
        return buildPath(directory, identity ~ ".candidate");
    };
    auto recoveryIo = SettingsRecoveryIo.init;
    recoveryIo.beforeCleanup = (string artifact) {
        cleanupCalls++;
    };
    const before = snapshot(fixture.root);

    const output = fixture.run(
        ["--preview"],
        candidateIo,
        SettingsPublicationIo.init,
        recoveryIo,
        (SettingsRecoveryReport report) {
            recoveryCalls++;
        }
    );

    assert(output.exitCode == 0, "START-08");
    assert(recoveryCalls == 0, "START-08");
    assert(preparationCalls == 0, "START-08");
    assert(cleanupCalls == 0, "START-08");
    assert(equal(snapshot(fixture.root), before), "START-08");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const abandoned = fixture.abandon("start-09-abandoned");
    const unrelated = buildPath(
        fixture.settingsDirectory,
        "unrelated.txt"
    );
    write(unrelated, "preserve unrelated state\n");

    const first = fixture.run(
        [],
        fixture.candidateIo(),
        SettingsPublicationIo.init,
        SettingsRecoveryIo.init
    );
    assert(first.exitCode == 0, "START-09");
    const afterFirst = snapshot(fixture.root);

    const second = fixture.run(
        [],
        fixture.candidateIo(),
        SettingsPublicationIo.init,
        SettingsRecoveryIo.init
    );

    assert(second.exitCode == 0, "START-09");
    assert(!exists(abandoned.path), "START-09");
    assert(equal(snapshot(fixture.root), afterFirst), "START-09");
    assert(
        cast(string) read(unrelated) == "preserve unrelated state\n",
        "START-09"
    );
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const abandoned = fixture.abandon("start-10-cleanup-failure");
    auto recoveryIo = SettingsRecoveryIo.init;
    recoveryIo.cleanup = (string artifact) {
        throw new Exception("startup cleanup primary failure");
    };
    SettingsRecoveryReport observed;

    const output = fixture.run(
        [],
        fixture.candidateIo(),
        SettingsPublicationIo.init,
        recoveryIo,
        (SettingsRecoveryReport report) {
            observed = report;
        }
    );

    assert(output.exitCode != 0, "START-10");
    assert(observed.primaryError.length != 0, "START-10");
    assert(output.stderrText.canFind(observed.primaryError), "START-10");
    assert(observed.cleanupError.canFind(
        "startup cleanup primary failure"
    ), "START-10");
    assert(output.stderrText.canFind(
        "startup cleanup primary failure"
    ), "START-10");
    assert(exists(abandoned.path), "START-10");
    assert(!exists(fixture.settingsFile), "START-10");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    fixture.abandon("start-11-failed-reconciliation");
    auto recoveryIo = SettingsRecoveryIo.init;
    recoveryIo.cleanup = (string artifact) {
        throw new Exception("reconciliation cannot complete");
    };

    const output = fixture.run(
        [],
        fixture.candidateIo(),
        SettingsPublicationIo.init,
        recoveryIo
    );

    assert(output.exitCode != 0, "START-11");
    assert(output.stdoutText.length == 0, "START-11");
    assert(output.stderrText.canFind("BLOCKED"), "START-11");
    assert(!exists(fixture.settingsFile), "START-11");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const abandoned = fixture.abandon("start-12-abandoned");
    string[] order;
    auto recoveryIo = SettingsRecoveryIo.init;
    recoveryIo.beforeCleanup = (string artifact) {
        if (order.length == 0)
        {
            order ~= "reconciliation";
        }
    };
    auto candidateIo = fixture.candidateIo();
    candidateIo.candidatePath = (string directory, string identity) {
        order ~= "fresh-preparation";
        return buildPath(directory, identity ~ ".candidate");
    };
    auto publicationIo = SettingsPublicationIo.init;
    publicationIo.beforePublish = (string destination) {
        order ~= "publication";
    };

    const output = fixture.run(
        [],
        candidateIo,
        publicationIo,
        recoveryIo
    );

    assert(output.exitCode == 0, "START-12");
    assert(equal(
        order,
        ["reconciliation", "fresh-preparation", "publication"]
    ), "START-12");
    assert(!exists(abandoned.path), "START-12");
    assert(exists(fixture.settingsFile), "START-12");
}
