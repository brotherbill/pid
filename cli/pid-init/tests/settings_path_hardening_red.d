module settings_path_hardening_red;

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
    isSymlink,
    mkdirRecurse,
    read,
    remove,
    rename,
    rmdirRecurse,
    symlink,
    tempDir,
    write;
import std.json : parseJSON;
import std.path : baseName, buildPath, dirName, relativePath;
import std.uuid : randomUUID;

private struct Fixture
{
    string root;
    string parentDirectory;
    string settingsDirectory;
    string settingsFile;
    string externalDirectory;

    static Fixture create()
    {
        const root = buildPath(
            tempDir(),
            "pid-settings-path-red-" ~ randomUUID().toString()
        );
        const parentDirectory = buildPath(root, "config");
        const settingsDirectory = buildPath(parentDirectory, "PiD");
        const externalDirectory = buildPath(root, "external");
        mkdirRecurse(settingsDirectory);
        mkdirRecurse(externalDirectory);
        return Fixture(
            root,
            parentDirectory,
            settingsDirectory,
            buildPath(settingsDirectory, "settings.json"),
            externalDirectory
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
}

private const(ubyte)[] readBytes(string path)
{
    return cast(const(ubyte)[]) read(path);
}

private string findOwnershipSidecar(PreparedSettingsCandidate candidate)
{
    string result;
    const directory = dirName(candidate.path);
    foreach (entry; dirEntries(directory, SpanMode.shallow, false))
    {
        if (entry.name != candidate.path &&
            baseName(entry.name) != "settings.json")
        {
            assert(result.length == 0, "unique ownership sidecar");
            result = entry.name;
        }
    }
    assert(result.length != 0, "ownership sidecar must exist");
    return result;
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

private SettingsRecoveryReport recoverOrFail(
    Fixture fixture,
    SettingsRecoveryIo io,
    out bool failed
)
{
    try
    {
        return recoverSettingsDirectory(
            fixture.settingsDirectory,
            "",
            io
        );
    }
    catch (Exception)
    {
        failed = true;
        return SettingsRecoveryReport.init;
    }
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const movedDirectory = buildPath(fixture.root, "trusted-settings");
    auto io = fixture.candidateIo();
    io.candidatePath = (string directory, string identity) {
        rename(fixture.settingsDirectory, movedDirectory);
        symlink(fixture.externalDirectory, fixture.settingsDirectory);
        return buildPath(directory, identity ~ ".candidate");
    };
    bool failed;

    try
    {
        prepareSettingsCandidate(
            fixture.settingsDirectory,
            "path-01",
            io
        );
    }
    catch (Exception)
    {
        failed = true;
    }

    assert(failed, "PATH-01");
    assert(!exists(
        buildPath(fixture.externalDirectory, "path-01.candidate")
    ), "PATH-01");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const movedDirectory = buildPath(fixture.root, "trusted-settings");
    auto io = fixture.candidateIo();
    io.candidatePath = (string directory, string identity) {
        rename(fixture.settingsDirectory, movedDirectory);
        write(fixture.settingsDirectory, "simulated regular-file parent\n");
        return buildPath(directory, identity ~ ".candidate");
    };
    bool failed;

    try
    {
        prepareSettingsCandidate(
            fixture.settingsDirectory,
            "path-02",
            io
        );
    }
    catch (Exception)
    {
        failed = true;
    }

    assert(failed, "PATH-02");
    assert(
        cast(string) read(fixture.settingsDirectory) ==
            "simulated regular-file parent\n",
        "PATH-02"
    );
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const candidate = fixture.prepare("path-03");
    const sidecar = findOwnershipSidecar(candidate);
    const movedParent = buildPath(fixture.root, "moved-config");
    auto io = SettingsPublicationIo.init;
    io.beforePublish = (string destination) {
        rename(fixture.parentDirectory, movedParent);
        symlink(movedParent, fixture.parentDirectory);
    };
    bool failed;

    try
    {
        publishSettingsCandidate(
            candidate,
            fixture.settingsDirectory,
            io
        );
    }
    catch (Exception)
    {
        failed = true;
    }

    const movedSettings = buildPath(movedParent, "PiD", "settings.json");
    const movedCandidate = buildPath(
        movedParent,
        "PiD",
        baseName(candidate.path)
    );
    const movedSidecar = buildPath(
        movedParent,
        "PiD",
        baseName(sidecar)
    );
    assert(failed, "PATH-03");
    assert(!exists(movedSettings), "PATH-03");
    assert(exists(movedCandidate), "PATH-03");
    assert(exists(movedSidecar), "PATH-03");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const candidate = fixture.prepare("path-04");
    const expected = readBytes(candidate.path);
    const substitutedTarget = buildPath(
        fixture.externalDirectory,
        "external-candidate"
    );
    write(substitutedTarget, expected);
    auto io = SettingsPublicationIo.init;
    io.beforePublish = (string destination) {
        remove(candidate.path);
        symlink(substitutedTarget, candidate.path);
    };
    bool failed;

    try
    {
        publishSettingsCandidate(
            candidate,
            fixture.settingsDirectory,
            io
        );
    }
    catch (Exception)
    {
        failed = true;
    }

    assert(failed, "PATH-04");
    assert(!exists(fixture.settingsFile), "PATH-04");
    assert(isSymlink(candidate.path), "PATH-04");
    assert(equal(readBytes(substitutedTarget), expected), "PATH-04");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const candidate = fixture.prepare("path-05");
    const competing = "competing authoritative Settings\n";
    auto io = SettingsPublicationIo.init;
    io.beforePublish = (string destination) {
        write(destination, competing);
    };
    bool failed;

    try
    {
        publishSettingsCandidate(
            candidate,
            fixture.settingsDirectory,
            io
        );
    }
    catch (Exception)
    {
        failed = true;
    }

    assert(failed, "PATH-05");
    assert(
        cast(string) read(fixture.settingsFile) == competing,
        "PATH-05"
    );
    assert(exists(candidate.path), "PATH-05");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const candidate = fixture.prepare("path-06");
    const expected = readBytes(candidate.path);
    auto io = SettingsPublicationIo.init;
    io.beforePublish = (string destination) {
        remove(candidate.path);
        write(candidate.path, expected);
    };
    bool failed;

    try
    {
        publishSettingsCandidate(
            candidate,
            fixture.settingsDirectory,
            io
        );
    }
    catch (Exception)
    {
        failed = true;
    }

    assert(failed, "PATH-06");
    assert(!exists(fixture.settingsFile), "PATH-06");
    assert(exists(candidate.path), "PATH-06");
    assert(equal(readBytes(candidate.path), expected), "PATH-06");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const candidate = fixture.prepare("path-07");
    const sidecar = findOwnershipSidecar(candidate);
    const externalCandidate = buildPath(
        fixture.externalDirectory,
        "symlinked-candidate"
    );
    const expected = readBytes(candidate.path);
    write(externalCandidate, expected);
    remove(candidate.path);
    symlink(externalCandidate, candidate.path);

    const report = recoverSettingsDirectory(
        fixture.settingsDirectory,
        "",
        SettingsRecoveryIo.init
    );

    assert(report.outcome == SettingsRecoveryOutcome.NOT_PUBLISHED, "PATH-07");
    assert(report.preservedArtifacts.canFind(candidate.path), "PATH-07");
    assert(report.preservedArtifacts.canFind(sidecar), "PATH-07");
    assert(isSymlink(candidate.path), "PATH-07");
    assert(equal(readBytes(externalCandidate), expected), "PATH-07");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const candidate = fixture.prepare("path-08");
    const sidecar = findOwnershipSidecar(candidate);
    const externalSidecar = buildPath(
        fixture.externalDirectory,
        "symlinked-sidecar"
    );
    const expected = readBytes(sidecar);
    write(externalSidecar, expected);
    remove(sidecar);
    symlink(externalSidecar, sidecar);

    const report = recoverSettingsDirectory(
        fixture.settingsDirectory,
        "",
        SettingsRecoveryIo.init
    );

    assert(report.outcome == SettingsRecoveryOutcome.NOT_PUBLISHED, "PATH-08");
    assert(report.preservedArtifacts.canFind(sidecar), "PATH-08");
    assert(report.preservedArtifacts.canFind(candidate.path), "PATH-08");
    assert(isSymlink(sidecar), "PATH-08");
    assert(exists(candidate.path), "PATH-08");
    assert(equal(readBytes(externalSidecar), expected), "PATH-08");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const candidate = fixture.prepare("path-09-candidate");
    const sidecar = findOwnershipSidecar(candidate);
    const expected = readBytes(candidate.path);
    auto io = SettingsRecoveryIo.init;
    bool substituted;
    io.beforeCleanup = (string artifact) {
        if (artifact == candidate.path && !substituted)
        {
            remove(candidate.path);
            write(candidate.path, expected);
            substituted = true;
        }
    };

    bool failed;
    const report = recoverOrFail(fixture, io, failed);

    assert(substituted, "PATH-09");
    assert(failed || report.outcome ==
        SettingsRecoveryOutcome.NOT_PUBLISHED, "PATH-09");
    assert(exists(candidate.path), "PATH-09");
    assert(exists(sidecar), "PATH-09");
    assert(equal(readBytes(candidate.path), expected), "PATH-09");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const candidate = fixture.prepare("path-09-sidecar");
    const sidecar = findOwnershipSidecar(candidate);
    const expected = readBytes(sidecar);
    auto io = SettingsRecoveryIo.init;
    bool substituted;
    io.beforeCleanup = (string artifact) {
        if (artifact == sidecar && !substituted)
        {
            remove(sidecar);
            write(sidecar, expected);
            substituted = true;
        }
    };

    bool failed;
    const report = recoverOrFail(fixture, io, failed);

    assert(substituted, "PATH-09");
    assert(failed || report.preservedArtifacts.canFind(sidecar), "PATH-09");
    assert(exists(sidecar), "PATH-09");
    assert(equal(readBytes(sidecar), expected), "PATH-09");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const candidate = fixture.prepare("path-10");
    const sidecar = findOwnershipSidecar(candidate);
    const movedParent = buildPath(fixture.root, "replaced-config");
    auto io = SettingsRecoveryIo.init;
    bool substituted;
    io.beforeCleanup = (string artifact) {
        if (!substituted)
        {
            rename(fixture.parentDirectory, movedParent);
            symlink(movedParent, fixture.parentDirectory);
            substituted = true;
        }
    };

    bool failed;
    const report = recoverOrFail(fixture, io, failed);
    const movedCandidate = buildPath(
        movedParent,
        "PiD",
        baseName(candidate.path)
    );
    const movedSidecar = buildPath(
        movedParent,
        "PiD",
        baseName(sidecar)
    );

    assert(substituted, "PATH-10");
    assert(failed || report.outcome ==
        SettingsRecoveryOutcome.NOT_PUBLISHED, "PATH-10");
    assert(exists(movedCandidate), "PATH-10");
    assert(exists(movedSidecar), "PATH-10");
    assert(!exists(buildPath(movedParent, "PiD", "settings.json")), "PATH-10");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const movedDirectory = buildPath(fixture.root, "trusted-settings");
    const marker = buildPath(fixture.externalDirectory, "marker.txt");
    write(marker, "external evidence\n");
    const externalBefore = snapshot(fixture.externalDirectory);
    rename(fixture.settingsDirectory, movedDirectory);
    symlink(fixture.externalDirectory, fixture.settingsDirectory);
    const trustedBefore = snapshot(movedDirectory);
    auto io = fixture.candidateIo();
    bool failed;

    try
    {
        prepareSettingsCandidate(
            fixture.settingsDirectory,
            "path-11",
            io,
            true
        );
    }
    catch (Exception)
    {
        failed = true;
    }

    assert(failed, "PATH-11");
    assert(equal(snapshot(fixture.externalDirectory), externalBefore), "PATH-11");
    assert(equal(snapshot(movedDirectory), trustedBefore), "PATH-11");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const candidate = fixture.prepare("path-12");
    const expected = readBytes(candidate.path);
    const sidecar = findOwnershipSidecar(candidate);

    publishSettingsCandidate(
        candidate,
        fixture.settingsDirectory,
        SettingsPublicationIo.init
    );
    const report = recoverSettingsDirectory(
        fixture.settingsDirectory,
        "",
        SettingsRecoveryIo.init
    );
    const settings = parseJSON(cast(string) read(fixture.settingsFile));

    assert(report.outcome == SettingsRecoveryOutcome.PUBLISHED, "PATH-12");
    assert(equal(readBytes(fixture.settingsFile), expected), "PATH-12");
    assert(settings["pidTheme"].str == "sun", "PATH-12");
    assert(!exists(candidate.path), "PATH-12");
    assert(!exists(sidecar), "PATH-12");
}
