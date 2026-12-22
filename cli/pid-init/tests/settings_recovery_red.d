module settings_recovery_red;

import pid.init :
    PreparedSettingsCandidate,
    SettingsCandidateIo,
    SettingsPublicationIo,
    SettingsRecoveryIo,
    SettingsRecoveryOutcome,
    SettingsRecoveryReport,
    prepareSettingsCandidate,
    publishSettingsCandidate,
    recoverSettingsDirectory;
import std.algorithm : canFind, equal, sort;
import std.file :
    SpanMode,
    dirEntries,
    exists,
    mkdirRecurse,
    read,
    rmdirRecurse,
    tempDir,
    timeLastModified,
    write;
import std.path : buildPath, relativePath;
import std.uuid : randomUUID;

private struct Fixture
{
    string root;
    string settingsDirectory;
    string settingsFile;

    static Fixture create()
    {
        const root = buildPath(
            tempDir(),
            "pid-settings-recovery-red-" ~ randomUUID().toString()
        );
        const settingsDirectory = buildPath(root, "settings");
        mkdirRecurse(settingsDirectory);
        return Fixture(
            root,
            settingsDirectory,
            buildPath(settingsDirectory, "settings.json")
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

    PreparedSettingsCandidate prepare(string identity)
    {
        return prepareSettingsCandidate(
            settingsDirectory,
            identity,
            candidateIo()
        );
    }

    SettingsRecoveryReport recover()
    {
        return recoverSettingsDirectory(
            settingsDirectory,
            "",
            SettingsRecoveryIo.init
        );
    }

    string[] snapshot()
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
}

private ubyte[] readBytes(string path)
{
    return cast(ubyte[]) read(path);
}

private void assertNotPublished(Fixture fixture, string id)
{
    assert(!exists(fixture.settingsFile), id);
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    string candidatePath;
    auto io = fixture.candidateIo();
    io.candidatePath = (string directory, string identity) {
        candidatePath = buildPath(directory, identity ~ ".candidate");
        return candidatePath;
    };
    io.write = (string path, const(ubyte)[] content) {
        throw new Exception("injected Settings candidate write failure");
    };
    bool failed;

    try
    {
        prepareSettingsCandidate(fixture.settingsDirectory, "rec-01", io);
    }
    catch (Exception)
    {
        failed = true;
    }

    assert(failed, "REC-01");
    assertNotPublished(fixture, "REC-01");
    const report = fixture.recover();
    assert(report.outcome == SettingsRecoveryOutcome.NOT_PUBLISHED, "REC-01");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    string candidatePath;
    auto candidateIo = fixture.candidateIo();
    candidateIo.candidatePath = (string directory, string identity) {
        candidatePath = buildPath(directory, identity ~ ".candidate");
        return candidatePath;
    };
    candidateIo.flush = (string path) {
        throw new Exception("injected Settings candidate flush failure");
    };
    bool failed;

    try
    {
        prepareSettingsCandidate(
            fixture.settingsDirectory,
            "rec-02",
            candidateIo
        );
    }
    catch (Exception)
    {
        failed = true;
    }

    assert(failed, "REC-02");
    assert(exists(candidatePath), "REC-02");
    assertNotPublished(fixture, "REC-02");
    const report = fixture.recover();
    assert(report.ownedArtifacts.canFind(candidatePath), "REC-02");
    assert(report.outcome == SettingsRecoveryOutcome.NOT_PUBLISHED, "REC-02");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const candidate = fixture.prepare("rec-03");
    write(candidate.path, "{}\n");
    bool failed;

    try
    {
        publishSettingsCandidate(
            candidate,
            fixture.settingsDirectory,
            SettingsPublicationIo.init
        );
    }
    catch (Exception)
    {
        failed = true;
    }

    assert(failed, "REC-03");
    assertNotPublished(fixture, "REC-03");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const candidate = fixture.prepare("rec-04");
    auto publicationIo = SettingsPublicationIo.init;
    publicationIo.beforePublish = (string destination) {
        throw new Exception("injected pre-publication failure");
    };
    string primaryError;

    try
    {
        publishSettingsCandidate(
            candidate,
            fixture.settingsDirectory,
            publicationIo
        );
    }
    catch (Exception error)
    {
        primaryError = error.msg;
    }

    assert(primaryError.length != 0, "REC-04");
    assertNotPublished(fixture, "REC-04");
    const report = recoverSettingsDirectory(
        fixture.settingsDirectory,
        primaryError,
        SettingsRecoveryIo.init
    );
    assert(report.outcome == SettingsRecoveryOutcome.NOT_PUBLISHED, "REC-04");
    assertNotPublished(fixture, "REC-04");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const candidate = fixture.prepare("rec-05");
    const competingSettings = "competing Settings must be preserved\n";
    auto publicationIo = SettingsPublicationIo.init;
    publicationIo.beforePublish = (string destination) {
        write(destination, competingSettings);
    };
    bool failed;

    try
    {
        publishSettingsCandidate(
            candidate,
            fixture.settingsDirectory,
            publicationIo
        );
    }
    catch (Exception)
    {
        failed = true;
    }

    assert(failed, "REC-05");
    assert(
        cast(string) read(fixture.settingsFile) == competingSettings,
        "REC-05"
    );
    const report = fixture.recover();
    assert(report.outcome == SettingsRecoveryOutcome.NOT_PUBLISHED, "REC-05");
    assert(
        cast(string) read(fixture.settingsFile) == competingSettings,
        "REC-05"
    );
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const candidate = fixture.prepare("rec-06");
    const expected = readBytes(candidate.path);
    auto publicationIo = SettingsPublicationIo.init;
    publicationIo.synchronize = () {
        throw new Exception("injected post-publication sync failure");
    };
    string primaryError;

    try
    {
        publishSettingsCandidate(
            candidate,
            fixture.settingsDirectory,
            publicationIo
        );
    }
    catch (Exception error)
    {
        primaryError = error.msg;
    }

    assert(primaryError.length != 0, "REC-06");
    assert(exists(fixture.settingsFile), "REC-06");
    assert(equal(readBytes(fixture.settingsFile), expected), "REC-06");
    const report = recoverSettingsDirectory(
        fixture.settingsDirectory,
        primaryError,
        SettingsRecoveryIo.init
    );
    assert(
        report.outcome ==
            SettingsRecoveryOutcome.INDETERMINATE_DURABILITY,
        "REC-06"
    );
    assert(exists(fixture.settingsFile), "REC-06");
    assert(equal(readBytes(fixture.settingsFile), expected), "REC-06");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    string candidatePath;
    {
        const candidate = fixture.prepare("rec-07");
        candidatePath = candidate.path;
    }

    const freshRecovery = SettingsRecoveryIo.init;
    const report = recoverSettingsDirectory(
        fixture.settingsDirectory,
        "",
        freshRecovery
    );

    assert(report.ownedArtifacts.canFind(candidatePath), "REC-07");
    assert(report.outcome == SettingsRecoveryOutcome.NOT_PUBLISHED, "REC-07");
    assertNotPublished(fixture, "REC-07");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    fixture.prepare("rec-08");
    const unrelatedPath = buildPath(fixture.settingsDirectory, "unrelated.txt");
    const unrelatedContents = "not transaction-owned\n";
    write(unrelatedPath, unrelatedContents);

    fixture.recover();

    assert(exists(unrelatedPath), "REC-08");
    assert(
        cast(string) read(unrelatedPath) == unrelatedContents,
        "REC-08"
    );
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    string candidatePath;
    auto candidateIo = fixture.candidateIo();
    candidateIo.candidatePath = (string directory, string identity) {
        candidatePath = buildPath(directory, identity ~ ".candidate");
        return candidatePath;
    };
    candidateIo.flush = (string path) {
        throw new Exception("primary flush failure");
    };
    string primaryError;

    try
    {
        prepareSettingsCandidate(
            fixture.settingsDirectory,
            "rec-09",
            candidateIo
        );
    }
    catch (Exception error)
    {
        primaryError = error.msg;
    }
    assert(primaryError.canFind("primary flush failure"), "REC-09");

    auto recoveryIo = SettingsRecoveryIo.init;
    recoveryIo.cleanup = (string artifact) {
        throw new Exception("secondary cleanup failure");
    };
    const report = recoverSettingsDirectory(
        fixture.settingsDirectory,
        primaryError,
        recoveryIo
    );

    assert(report.primaryError.canFind("primary flush failure"), "REC-09");
    assert(report.cleanupError.canFind("secondary cleanup failure"), "REC-09");
    assert(exists(candidatePath), "REC-09");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const candidate = fixture.prepare("rec-10");
    publishSettingsCandidate(
        candidate,
        fixture.settingsDirectory,
        SettingsPublicationIo.init
    );

    const first = fixture.recover();
    const afterFirst = fixture.snapshot();
    const second = fixture.recover();

    assert(first.outcome == SettingsRecoveryOutcome.PUBLISHED, "REC-10");
    assert(second.outcome == first.outcome, "REC-10");
    assert(equal(fixture.snapshot(), afterFirst), "REC-10");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const original = "authoritative Settings must be preserved\n";
    write(fixture.settingsFile, original);
    const originalTimestamp = timeLastModified(fixture.settingsFile);

    fixture.recover();

    assert(cast(string) read(fixture.settingsFile) == original, "REC-11");
    assert(
        timeLastModified(fixture.settingsFile) == originalTimestamp,
        "REC-11"
    );
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const candidate = fixture.prepare("rec-12");
    const suspiciousContents = "{malformed and preserve this evidence\n";
    write(candidate.path, suspiciousContents);
    const unknownPath = buildPath(
        fixture.settingsDirectory,
        "unverifiable.candidate"
    );
    const unknownContents = "candidate-shaped name is not ownership evidence\n";
    write(unknownPath, unknownContents);

    const report = fixture.recover();

    assert(report.preservedArtifacts.canFind(candidate.path), "REC-12");
    assert(report.preservedArtifacts.canFind(unknownPath), "REC-12");
    assert(cast(string) read(candidate.path) == suspiciousContents, "REC-12");
    assert(cast(string) read(unknownPath) == unknownContents, "REC-12");
    assertNotPublished(fixture, "REC-12");
}
