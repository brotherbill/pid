module settings_candidate_preparation_red;

import pid.init :
    PreparedSettingsCandidate,
    SettingsCandidateIo,
    prepareSettingsCandidate;
import std.algorithm : equal, sort;
import std.file :
    SpanMode,
    dirEntries,
    exists,
    mkdirRecurse,
    read,
    rmdirRecurse,
    tempDir,
    write;
import std.json : JSONType, JSONValue, parseJSON;
import std.path : buildPath, dirName;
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
            "pid-settings-candidate-red-" ~ randomUUID().toString()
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

    SettingsCandidateIo io()
    {
        SettingsCandidateIo result;
        result.candidatePath = (
            string directory,
            string identity
        ) => buildPath(directory, identity ~ ".candidate");
        return result;
    }

    string[] snapshot()
    {
        string[] result;
        foreach (entry; dirEntries(root, SpanMode.depth, false))
        {
            if (entry.isDir)
            {
                result ~= "D " ~ entry.name;
            }
            else if (entry.isFile)
            {
                result ~= "F " ~ entry.name ~ " " ~
                    cast(string) read(entry.name);
            }
        }
        sort(result);
        return result;
    }
}

private JSONValue readCandidate(PreparedSettingsCandidate candidate)
{
    return parseJSON(cast(string) read(candidate.path));
}

private void assertFactoryFreshDefaults(JSONValue settings, string id)
{
    assert(settings.type == JSONType.object, id);
    assert(settings.object.length == 5, id);
    assert(settings["selectedChapter"].str == "01", id);
    assert(settings["customLessonSort"].str == "name", id);
    assert(settings["customProjectSort"].str == "name", id);
    assert(settings["showOriginalEditingReminder"].type == JSONType.true_, id);
    assert(settings["pidTheme"].str == "sun", id);
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();

    const candidate = prepareSettingsCandidate(
        fixture.settingsDirectory,
        "prep-01",
        fixture.io()
    );

    assert(dirName(candidate.path) == fixture.settingsDirectory, "PREP-01");
    assert(exists(candidate.path), "PREP-01");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();

    const candidate = prepareSettingsCandidate(
        fixture.settingsDirectory,
        "prep-02",
        fixture.io()
    );

    assertFactoryFreshDefaults(readCandidate(candidate), "PREP-02");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();

    const candidate = prepareSettingsCandidate(
        fixture.settingsDirectory,
        "prep-03",
        fixture.io()
    );

    assert(exists(candidate.path), "PREP-03");
    assertFactoryFreshDefaults(readCandidate(candidate), "PREP-03");
    assert(candidate.validated, "PREP-03");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const original = "existing settings must remain unchanged\n";
    write(fixture.settingsFile, original);
    auto io = fixture.io();
    io.write = (string path, const(ubyte)[] content) {
        throw new Exception("injected candidate write failure");
    };

    bool failed;
    try
    {
        prepareSettingsCandidate(fixture.settingsDirectory, "prep-04", io);
    }
    catch (Exception)
    {
        failed = true;
    }

    assert(failed, "PREP-04");
    assert(cast(string) read(fixture.settingsFile) == original, "PREP-04");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const original = "existing settings must remain unchanged\n";
    write(fixture.settingsFile, original);
    auto io = fixture.io();
    io.flush = (string path) {
        throw new Exception("injected candidate flush failure");
    };
    bool failed;
    bool returnedPublishable;

    try
    {
        returnedPublishable = prepareSettingsCandidate(
            fixture.settingsDirectory,
            "prep-05",
            io
        ).publishable;
    }
    catch (Exception)
    {
        failed = true;
    }

    assert(failed, "PREP-05");
    assert(!returnedPublishable, "PREP-05");
    assert(cast(string) read(fixture.settingsFile) == original, "PREP-05");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const original = "existing settings must remain byte-for-byte unchanged\n";
    write(fixture.settingsFile, original);

    prepareSettingsCandidate(
        fixture.settingsDirectory,
        "prep-06",
        fixture.io()
    );

    assert(cast(string) read(fixture.settingsFile) == original, "PREP-06");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const occupied = buildPath(fixture.settingsDirectory, "occupied.candidate");
    const original = "preserve collision target bytes\n";
    write(occupied, original);
    auto io = fixture.io();
    io.candidatePath = (string directory, string identity) => occupied;
    bool failed;

    try
    {
        prepareSettingsCandidate(
            fixture.settingsDirectory,
            "prep-07-distinct-identity",
            io
        );
    }
    catch (Exception)
    {
        failed = true;
    }

    assert(failed, "PREP-07");
    assert(cast(string) read(occupied) == original, "PREP-07");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const before = fixture.snapshot();

    const candidate = prepareSettingsCandidate(
        fixture.settingsDirectory,
        "prep-08",
        fixture.io(),
        true
    );

    assert(equal(fixture.snapshot(), before), "PREP-08");
    assert(!candidate.publishable, "PREP-08");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const original = "authoritative Settings remain separate\n";
    write(fixture.settingsFile, original);

    const candidate = prepareSettingsCandidate(
        fixture.settingsDirectory,
        "prep-09",
        fixture.io()
    );

    assert(candidate.path != fixture.settingsFile, "PREP-09");
    assert(exists(candidate.path), "PREP-09");
    assert(candidate.publishable, "PREP-09");
    assert(cast(string) read(fixture.settingsFile) == original, "PREP-09");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    auto io = fixture.io();
    const first = prepareSettingsCandidate(
        fixture.settingsDirectory,
        "prep-10-stable-identity",
        io
    );
    const firstContent = cast(string) read(first.path);

    const repeated = prepareSettingsCandidate(
        fixture.settingsDirectory,
        "prep-10-stable-identity",
        io
    );

    assert(first.transactionIdentity == repeated.transactionIdentity, "PREP-10");
    assert(
        repeated.transactionIdentity == "prep-10-stable-identity",
        "PREP-10"
    );
    assert(first.path == repeated.path, "PREP-10");
    assert(cast(string) read(repeated.path) == firstContent, "PREP-10");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    auto io = fixture.io();
    io.write = (string path, const(ubyte)[] content) {
        write(path, "not valid Settings JSON\n");
    };
    bool failed;
    bool returnedPublishable;

    try
    {
        returnedPublishable = prepareSettingsCandidate(
            fixture.settingsDirectory,
            "prep-invalid-content",
            io
        ).publishable;
    }
    catch (Exception)
    {
        failed = true;
    }

    assert(failed, "PREP-invalid-content");
    assert(!returnedPublishable, "PREP-invalid-content");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    auto io = fixture.io();
    const outsidePath = buildPath(fixture.root, "outside.candidate");
    io.candidatePath = (string directory, string identity) => outsidePath;
    bool failed;

    try
    {
        prepareSettingsCandidate(
            fixture.settingsDirectory,
            "prep-outside-directory",
            io
        );
    }
    catch (Exception)
    {
        failed = true;
    }

    assert(failed, "PREP-outside-directory");
    assert(!exists(outsidePath), "PREP-outside-directory");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const original = "authoritative Settings stay unchanged\n";
    write(fixture.settingsFile, original);
    auto io = fixture.io();
    io.candidatePath = (string directory, string identity) =>
        fixture.settingsFile;
    bool failed;

    try
    {
        prepareSettingsCandidate(
            fixture.settingsDirectory,
            "prep-authoritative-target",
            io
        );
    }
    catch (Exception)
    {
        failed = true;
    }

    assert(failed, "PREP-authoritative-target");
    assert(
        cast(string) read(fixture.settingsFile) == original,
        "PREP-authoritative-target"
    );
}
