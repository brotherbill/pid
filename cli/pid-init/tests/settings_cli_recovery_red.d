module settings_cli_recovery_red;

import pid.cli :
    PidCliContext,
    PidCliOutput,
    runPidInitEntry;
import pid.common.state : PidPaths;
import pid.init :
    PidInitCommand,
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
import std.path : buildPath, relativePath;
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
            "pid-settings-cli-recovery-red-" ~ randomUUID().toString()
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

    PidInitCommand command(
        SettingsCandidateIo candidateIo,
        SettingsPublicationIo publicationIo,
        SettingsRecoveryIo recoveryIo
    )
    {
        auto result = PidInitCommand(
            PidPaths(root, devRoot, settingsFile),
            null
        );
        result.settingsCandidateIo = candidateIo;
        result.settingsPublicationIo = publicationIo;
        result.settingsRecoveryIo = recoveryIo;
        return result;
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
                auto result = this.command(
                    candidateIo,
                    publicationIo,
                    recoveryIo
                );
                result.settingsRecoveryObserver = recoveryObserver;
                return result;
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
            result ~= "F " ~ relative ~ " " ~ cast(string) read(entry.name);
        }
        else
        {
            result ~= "O " ~ relative;
        }
    }
    sort(result);
    return result;
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    auto candidateIo = fixture.candidateIo();
    candidateIo.flush = (string path) {
        throw new Exception("preparation primary failure");
    };
    SettingsRecoveryReport[] reports;

    const output = fixture.run(
        [],
        candidateIo,
        SettingsPublicationIo.init,
        SettingsRecoveryIo.init,
        (SettingsRecoveryReport report) {
            reports ~= report;
        }
    );

    assert(output.exitCode != 0, "RCI-01");
    assert(reports.length == 2, "RCI-01");
    assert(
        reports[0].outcome == SettingsRecoveryOutcome.NOT_PUBLISHED,
        "RCI-01"
    );
    assert(reports[0].primaryError.length == 0, "RCI-01");
    assert(
        reports[1].outcome == SettingsRecoveryOutcome.NOT_PUBLISHED,
        "RCI-01"
    );
    assert(
        reports[1].primaryError.canFind("preparation primary failure"),
        "RCI-01"
    );
    assert(
        output.stderrText.canFind("preparation primary failure"),
        "RCI-01"
    );
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    auto publicationIo = SettingsPublicationIo.init;
    publicationIo.beforePublish = (string destination) {
        throw new Exception("publication primary failure");
    };
    SettingsRecoveryReport[] reports;

    const output = fixture.run(
        [],
        fixture.candidateIo(),
        publicationIo,
        SettingsRecoveryIo.init,
        (SettingsRecoveryReport report) {
            reports ~= report;
        }
    );

    assert(output.exitCode != 0, "RCI-02");
    assert(reports.length == 2, "RCI-02");
    assert(
        reports[0].outcome == SettingsRecoveryOutcome.NOT_PUBLISHED,
        "RCI-02"
    );
    assert(reports[0].primaryError.length == 0, "RCI-02");
    assert(
        reports[1].outcome == SettingsRecoveryOutcome.NOT_PUBLISHED,
        "RCI-02"
    );
    assert(
        reports[1].primaryError.canFind("publication primary failure"),
        "RCI-02"
    );
    assert(
        output.stderrText.canFind("publication primary failure"),
        "RCI-02"
    );
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    auto candidateIo = fixture.candidateIo();
    candidateIo.write = (string path, const(ubyte)[] content) {
        throw new Exception("not published");
    };
    SettingsRecoveryReport observed;

    const output = fixture.run(
        [],
        candidateIo,
        SettingsPublicationIo.init,
        SettingsRecoveryIo.init,
        (SettingsRecoveryReport report) {
            observed = report;
        }
    );

    assert(output.exitCode != 0, "RCI-03");
    assert(
        observed.outcome == SettingsRecoveryOutcome.NOT_PUBLISHED,
        "RCI-03"
    );
    assert(!exists(fixture.settingsFile), "RCI-03");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const first = fixture.run(
        [],
        fixture.candidateIo(),
        SettingsPublicationIo.init,
        SettingsRecoveryIo.init
    );
    assert(first.exitCode == 0, "RCI-04");
    const published = readBytes(fixture.settingsFile);
    auto candidateIo = fixture.candidateIo();
    candidateIo.candidatePath = (string directory, string identity) {
        throw new Exception("must not prepare over existing Settings");
    };

    const second = fixture.run(
        [],
        candidateIo,
        SettingsPublicationIo.init,
        SettingsRecoveryIo.init
    );

    assert(second.exitCode == 0, "RCI-04");
    assert(equal(readBytes(fixture.settingsFile), published), "RCI-04");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    auto publicationIo = SettingsPublicationIo.init;
    publicationIo.synchronize = () {
        throw new Exception("post-publication synchronization failure");
    };
    SettingsRecoveryReport observed;

    const output = fixture.run(
        [],
        fixture.candidateIo(),
        publicationIo,
        SettingsRecoveryIo.init,
        (SettingsRecoveryReport report) {
            observed = report;
        }
    );

    assert(output.exitCode != 0, "RCI-05");
    assert(exists(fixture.settingsFile), "RCI-05");
    assert(
        observed.outcome ==
            SettingsRecoveryOutcome.INDETERMINATE_DURABILITY,
        "RCI-05"
    );
    assert(
        output.stderrText.canFind("INDETERMINATE_DURABILITY"),
        "RCI-05"
    );
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    mkdirRecurse(fixture.settingsDirectory);
    const existing = "authoritative bytes remain unchanged\n";
    write(fixture.settingsFile, existing);
    auto candidateIo = fixture.candidateIo();
    candidateIo.candidatePath = (string directory, string identity) {
        throw new Exception("existing Settings must bypass preparation");
    };

    const output = fixture.run(
        [],
        candidateIo,
        SettingsPublicationIo.init,
        SettingsRecoveryIo.init
    );

    assert(output.exitCode == 0, "RCI-06");
    assert(
        cast(string) read(fixture.settingsFile) == existing,
        "RCI-06"
    );
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    mkdirRecurse(fixture.settingsDirectory);
    const abandoned = prepareSettingsCandidate(
        fixture.settingsDirectory,
        "rci-07-abandoned",
        fixture.candidateIo()
    );
    auto candidateIo = fixture.candidateIo();
    candidateIo.flush = (string path) {
        throw new Exception("trigger live recovery");
    };
    SettingsRecoveryReport[] reports;

    const output = fixture.run(
        [],
        candidateIo,
        SettingsPublicationIo.init,
        SettingsRecoveryIo.init,
        (SettingsRecoveryReport report) {
            reports ~= report;
        }
    );

    assert(output.exitCode != 0, "RCI-07");
    assert(reports.length == 2, "RCI-07");
    assert(
        reports[0].outcome == SettingsRecoveryOutcome.NOT_PUBLISHED,
        "RCI-07"
    );
    assert(reports[0].primaryError.length == 0, "RCI-07");
    assert(reports[0].ownedArtifacts.canFind(abandoned.path), "RCI-07");
    assert(!exists(abandoned.path), "RCI-07");
    assert(
        reports[1].outcome == SettingsRecoveryOutcome.NOT_PUBLISHED,
        "RCI-07"
    );
    assert(
        reports[1].primaryError.canFind("trigger live recovery"),
        "RCI-07"
    );
    assert(
        output.stderrText.canFind("trigger live recovery"),
        "RCI-07"
    );
    assert(!exists(fixture.settingsFile), "RCI-07");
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
    const suspicious = buildPath(
        fixture.settingsDirectory,
        "suspicious.ownership.json"
    );
    write(unknown, "unknown evidence\n");
    write(suspicious, "{malformed ownership evidence\n");
    SettingsRecoveryReport observed;
    auto candidateIo = fixture.candidateIo();
    candidateIo.flush = (string path) {
        throw new Exception("trigger recovery");
    };

    const output = fixture.run(
        [],
        candidateIo,
        SettingsPublicationIo.init,
        SettingsRecoveryIo.init,
        (SettingsRecoveryReport report) {
            observed = report;
        }
    );

    assert(output.exitCode != 0, "RCI-08");
    assert(observed.preservedArtifacts.canFind(unknown), "RCI-08");
    assert(observed.preservedArtifacts.canFind(suspicious), "RCI-08");
    assert(exists(unknown), "RCI-08");
    assert(exists(suspicious), "RCI-08");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    auto candidateIo = fixture.candidateIo();
    candidateIo.flush = (string path) {
        throw new Exception("primary preparation failure");
    };
    auto recoveryIo = SettingsRecoveryIo.init;
    recoveryIo.cleanup = (string artifact) {
        throw new Exception("cleanup secondary failure");
    };
    SettingsRecoveryReport observed;

    const output = fixture.run(
        [],
        candidateIo,
        SettingsPublicationIo.init,
        recoveryIo,
        (SettingsRecoveryReport report) {
            observed = report;
        }
    );

    assert(output.exitCode != 0, "RCI-09");
    assert(observed.primaryError.canFind("primary preparation failure"),
        "RCI-09");
    assert(observed.cleanupError.canFind("cleanup secondary failure"),
        "RCI-09");
    assert(output.stderrText.canFind("primary preparation failure"),
        "RCI-09");
    assert(output.stderrText.canFind("cleanup secondary failure"),
        "RCI-09");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    mkdirRecurse(fixture.settingsDirectory);
    const abandoned = prepareSettingsCandidate(
        fixture.settingsDirectory,
        "rci-10-abandoned",
        fixture.candidateIo()
    );
    auto candidateIo = fixture.candidateIo();
    candidateIo.flush = (string path) {
        throw new Exception("repeatable primary failure");
    };
    SettingsRecoveryReport[] reports;

    foreach (_; 0 .. 2)
    {
        fixture.run(
            [],
            candidateIo,
            SettingsPublicationIo.init,
            SettingsRecoveryIo.init,
            (SettingsRecoveryReport report) {
                reports ~= report;
            }
        );
    }
    const afterFirst = snapshot(fixture.settingsDirectory);
    fixture.run(
        [],
        candidateIo,
        SettingsPublicationIo.init,
        SettingsRecoveryIo.init,
        (SettingsRecoveryReport report) {}
    );

    assert(reports.length == 4, "RCI-10");
    assert(
        reports[0].outcome == SettingsRecoveryOutcome.NOT_PUBLISHED,
        "RCI-10"
    );
    assert(reports[0].primaryError.length == 0, "RCI-10");
    assert(reports[0].ownedArtifacts.canFind(abandoned.path), "RCI-10");
    assert(!exists(abandoned.path), "RCI-10");
    assert(
        reports[1].outcome == SettingsRecoveryOutcome.NOT_PUBLISHED,
        "RCI-10"
    );
    assert(
        reports[1].primaryError.canFind("repeatable primary failure"),
        "RCI-10"
    );
    assert(
        reports[2].outcome == SettingsRecoveryOutcome.NOT_PUBLISHED,
        "RCI-10"
    );
    assert(reports[2].primaryError.length == 0, "RCI-10");
    assert(
        reports[3].outcome == SettingsRecoveryOutcome.NOT_PUBLISHED,
        "RCI-10"
    );
    assert(
        reports[3].primaryError.canFind("repeatable primary failure"),
        "RCI-10"
    );
    assert(reports[0].outcome == reports[2].outcome, "RCI-10");
    assert(reports[1].outcome == reports[3].outcome, "RCI-10");
    assert(equal(snapshot(fixture.settingsDirectory), afterFirst), "RCI-10");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    auto publicationIo = SettingsPublicationIo.init;
    publicationIo.beforePublish = (string destination) {
        throw new Exception("publication failed");
    };

    const output = fixture.run(
        [],
        fixture.candidateIo(),
        publicationIo,
        SettingsRecoveryIo.init
    );

    assert(output.exitCode != 0, "RCI-11");
    assert(output.stderrText.length != 0, "RCI-11");
    assert(!exists(fixture.settingsFile), "RCI-11");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    auto candidateIo = fixture.candidateIo();
    candidateIo.candidatePath = (string directory, string identity) {
        throw new Exception("preview must not recover or prepare");
    };
    auto recoveryIo = SettingsRecoveryIo.init;
    int cleanupCalls;
    recoveryIo.cleanup = (string artifact) {
        cleanupCalls++;
    };
    int recoveryCalls;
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

    assert(output.exitCode == 0, "RCI-12");
    assert(recoveryCalls == 0, "RCI-12");
    assert(cleanupCalls == 0, "RCI-12");
    assert(equal(snapshot(fixture.root), before), "RCI-12");
}
