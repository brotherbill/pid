module settings_candidate_publication_red;

import pid.init :
    PreparedSettingsCandidate,
    SettingsCandidateIo,
    SettingsPublicationIo,
    prepareSettingsCandidate,
    publishSettingsCandidate;
import std.algorithm : all, canFind, equal;
import std.file :
    exists,
    mkdirRecurse,
    read,
    rmdirRecurse,
    tempDir,
    write;
import std.path : buildPath;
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
            "pid-settings-publication-red-" ~ randomUUID().toString()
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

    SettingsPublicationIo publicationIo()
    {
        return SettingsPublicationIo.init;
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

private bool isAbsentOrComplete(string path, const(ubyte)[] expected)
{
    return !exists(path) || equal(readBytes(path), expected);
}

private const(ubyte)[] readBytes(string path)
{
    return cast(const(ubyte)[]) read(path);
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const candidate = fixture.prepare("pub-01");
    const(ubyte)[] expected = readBytes(candidate.path);
    auto io = fixture.publicationIo();
    int synchronizeCalls;
    io.synchronize = () { synchronizeCalls++; };

    publishSettingsCandidate(candidate, fixture.settingsDirectory, io);

    assert(exists(fixture.settingsFile), "PUB-01");
    assert(equal(readBytes(fixture.settingsFile), expected), "PUB-01");
    assert(synchronizeCalls == 1, "PUB-01");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const candidate = fixture.prepare("pub-02");
    const existing = "pre-existing authoritative Settings\n";
    write(fixture.settingsFile, existing);
    bool failed;

    try
    {
        publishSettingsCandidate(
            candidate,
            fixture.settingsDirectory,
            fixture.publicationIo()
        );
    }
    catch (Exception)
    {
        failed = true;
    }

    assert(failed, "PUB-02");
    assert(cast(string) read(fixture.settingsFile) == existing, "PUB-02");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const candidate = fixture.prepare("pub-03");
    const competingSettings = "created immediately before publication\n";
    auto io = fixture.publicationIo();
    io.beforePublish = (string destination) {
        write(destination, competingSettings);
    };
    bool failed;

    try
    {
        publishSettingsCandidate(candidate, fixture.settingsDirectory, io);
    }
    catch (Exception)
    {
        failed = true;
    }

    assert(failed, "PUB-03");
    assert(
        cast(string) read(fixture.settingsFile) == competingSettings,
        "PUB-03"
    );
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();

    foreach (invalidContents; ["not JSON\n", "{}\n"])
    {
        const candidate = fixture.prepare(
            "pub-04-" ~ (invalidContents == "{}\n" ? "incomplete" : "invalid")
        );
        write(candidate.path, invalidContents);
        bool failed;

        try
        {
            publishSettingsCandidate(
                candidate,
                fixture.settingsDirectory,
                fixture.publicationIo()
            );
        }
        catch (Exception)
        {
            failed = true;
        }

        assert(failed, "PUB-04");
        assert(!exists(fixture.settingsFile), "PUB-04");
    }
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const identity = "pub-05-unflushed";
    string partialCandidatePath;
    auto candidateIo = fixture.candidateIo();
    candidateIo.candidatePath = (
        string directory,
        string transactionIdentity
    ) {
        partialCandidatePath = buildPath(
            directory,
            transactionIdentity ~ ".candidate"
        );
        return partialCandidatePath;
    };
    candidateIo.flush = (string path) {
        throw new Exception("injected candidate flush failure");
    };
    bool preparationFailed;

    try
    {
        prepareSettingsCandidate(
            fixture.settingsDirectory,
            identity,
            candidateIo
        );
    }
    catch (Exception)
    {
        preparationFailed = true;
    }
    assert(preparationFailed, "PUB-05");

    auto unflushed = PreparedSettingsCandidate(
        partialCandidatePath,
        identity,
        false,
        false
    );
    bool publicationFailed;
    try
    {
        publishSettingsCandidate(
            unflushed,
            fixture.settingsDirectory,
            fixture.publicationIo()
        );
    }
    catch (Exception)
    {
        publicationFailed = true;
    }

    assert(publicationFailed, "PUB-05");
    assert(!exists(fixture.settingsFile), "PUB-05");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const candidate = fixture.prepare("pub-06");
    auto io = fixture.publicationIo();
    io.beforePublish = (string destination) {
        throw new Exception("injected pre-publication failure");
    };
    bool failed;

    try
    {
        publishSettingsCandidate(candidate, fixture.settingsDirectory, io);
    }
    catch (Exception)
    {
        failed = true;
    }

    assert(failed, "PUB-06");
    assert(!exists(fixture.settingsFile), "PUB-06");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const candidate = fixture.prepare("pub-07");
    const(ubyte)[] expected = readBytes(candidate.path);
    auto io = fixture.publicationIo();
    string[] observedStates;
    io.observeDestination = (string destination) {
        if (!exists(destination))
        {
            observedStates ~= "absent";
        }
        else if (equal(readBytes(destination), expected))
        {
            observedStates ~= "complete";
        }
        else
        {
            observedStates ~= "partial";
        }
    };

    publishSettingsCandidate(candidate, fixture.settingsDirectory, io);

    assert(observedStates.canFind("absent"), "PUB-07");
    assert(observedStates.canFind("complete"), "PUB-07");
    assert(observedStates.all!(state =>
        state == "absent" || state == "complete"), "PUB-07");
    assert(isAbsentOrComplete(fixture.settingsFile, expected), "PUB-07");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const candidate = fixture.prepare("pub-08");
    auto io = fixture.publicationIo();
    publishSettingsCandidate(candidate, fixture.settingsDirectory, io);
    const changedByReader = "Settings changed after first publication\n";
    write(fixture.settingsFile, changedByReader);

    // Re-publication may reject or no-op; either way, preserve the destination.
    try
    {
        publishSettingsCandidate(candidate, fixture.settingsDirectory, io);
    }
    catch (Exception)
    {
    }

    assert(
        cast(string) read(fixture.settingsFile) == changedByReader,
        "PUB-08"
    );
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const candidate = fixture.prepare("pub-09-cross-filesystem");
    auto io = fixture.publicationIo();
    bool filesystemChecked;
    io.sameFilesystem = (
        string candidatePath,
        string destinationPath
    ) {
        filesystemChecked = true;
        return false;
    };
    bool failed;

    try
    {
        publishSettingsCandidate(candidate, fixture.settingsDirectory, io);
    }
    catch (Exception)
    {
        failed = true;
    }

    assert(filesystemChecked, "PUB-09");
    assert(failed, "PUB-09");
    assert(!exists(fixture.settingsFile), "PUB-09");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const candidate = fixture.prepare("pub-10-sync-failure");
    const(ubyte)[] expected = readBytes(candidate.path);
    auto io = fixture.publicationIo();
    int synchronizeCalls;
    io.synchronize = () {
        synchronizeCalls++;
        throw new Exception("injected publication synchronization failure");
    };
    bool failed;

    try
    {
        publishSettingsCandidate(candidate, fixture.settingsDirectory, io);
    }
    catch (Exception)
    {
        failed = true;
    }

    assert(failed, "PUB-10");
    assert(synchronizeCalls == 1, "PUB-10");
    assert(
        isAbsentOrComplete(fixture.settingsFile, expected),
        "PUB-10"
    );
}
