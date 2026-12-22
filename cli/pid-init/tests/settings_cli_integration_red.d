module settings_cli_integration_red;

import pid.cli :
    PidCliContext,
    PidCliOutput,
    runPidInitEntry;
import pid.common.state : PidPaths;
import pid.init :
    PidInitCommand,
    SettingsCandidateIo,
    SettingsPublicationIo,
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
import std.json : parseJSON;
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
            "pid-settings-integration-red-" ~ randomUUID().toString()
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

    PidCliContext context()
    {
        return PidCliContext(root, devRoot, settingsFile);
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
        SettingsPublicationIo publicationIo
    )
    {
        auto result = PidInitCommand(
            PidPaths(root, devRoot, settingsFile),
            null
        );
        result.settingsCandidateIo = candidateIo;
        result.settingsPublicationIo = publicationIo;
        return result;
    }

    PidCliOutput run(
        string[] arguments,
        SettingsCandidateIo candidateIo,
        SettingsPublicationIo publicationIo
    )
    {
        auto context = this.context();
        return runPidInitEntry(
            arguments,
            () => context,
            (PidCliContext resolved) => this.command(
                candidateIo,
                publicationIo
            )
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

private const(ubyte)[] factoryFreshBytes()
{
    const root = buildPath(
        tempDir(),
        "pid-settings-integration-reference-" ~ randomUUID().toString()
    );
    const settingsDirectory = buildPath(root, "settings");
    mkdirRecurse(settingsDirectory);
    scope (exit) rmdirRecurse(root);
    SettingsCandidateIo io;
    io.candidatePath = (
        string directory,
        string identity
    ) => buildPath(directory, identity ~ ".candidate");
    const candidate = prepareSettingsCandidate(
        settingsDirectory,
        "reference",
        io
    );
    return readBytes(candidate.path);
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    auto candidateIo = fixture.candidateIo();
    string[] order;
    candidateIo.write = (string path, const(ubyte)[] content) {
        order ~= "candidate-write";
        write(path, content);
    };
    candidateIo.flush = (string path) {
        order ~= "candidate-flush";
    };
    auto publicationIo = SettingsPublicationIo.init;
    publicationIo.beforePublish = (string destination) {
        order ~= "publication-boundary";
    };

    const output = fixture.run([], candidateIo, publicationIo);

    assert(output.exitCode == 0, "INT-01");
    assert(equal(
        order,
        ["candidate-write", "candidate-flush", "publication-boundary"]
    ), "INT-01");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const expected = factoryFreshBytes();

    const output = fixture.run(
        [],
        fixture.candidateIo(),
        SettingsPublicationIo.init
    );

    assert(output.exitCode == 0, "INT-02");
    assert(equal(readBytes(fixture.settingsFile), expected), "INT-02");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    mkdirRecurse(fixture.settingsDirectory);
    const existing = "existing Settings must not be normalized\n";
    write(fixture.settingsFile, existing);
    auto candidateIo = fixture.candidateIo();
    candidateIo.candidatePath = (string directory, string identity) {
        throw new Exception("preparation must not run for existing Settings");
    };

    const output = fixture.run(
        [],
        candidateIo,
        SettingsPublicationIo.init
    );

    assert(output.exitCode == 0, "INT-03");
    assert(
        cast(string) read(fixture.settingsFile) == existing,
        "INT-03"
    );
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    auto candidateIo = fixture.candidateIo();
    candidateIo.candidatePath = (string directory, string identity) {
        throw new Exception("preview must not prepare a candidate");
    };
    const before = snapshot(fixture.root);

    const output = fixture.run(
        ["--preview"],
        candidateIo,
        SettingsPublicationIo.init
    );

    assert(output.exitCode == 0, "INT-04");
    assert(equal(snapshot(fixture.root), before), "INT-04");
    assert(!exists(fixture.settingsFile), "INT-04");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    auto candidateIo = fixture.candidateIo();
    candidateIo.flush = (string path) {
        throw new Exception("injected preparation failure");
    };

    const output = fixture.run(
        [],
        candidateIo,
        SettingsPublicationIo.init
    );

    assert(output.exitCode != 0, "INT-05");
    assert(!exists(fixture.settingsFile), "INT-05");
    assert(output.stderrText.length != 0, "INT-05");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    auto publicationIo = SettingsPublicationIo.init;
    publicationIo.beforePublish = (string destination) {
        throw new Exception("injected pre-publication failure");
    };

    const output = fixture.run(
        [],
        fixture.candidateIo(),
        publicationIo
    );

    assert(output.exitCode != 0, "INT-06");
    assert(!exists(fixture.settingsFile), "INT-06");
    assert(output.stderrText.length != 0, "INT-06");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const competing = "competing Settings must win\n";
    auto publicationIo = SettingsPublicationIo.init;
    publicationIo.beforePublish = (string destination) {
        write(destination, competing);
    };

    const output = fixture.run(
        [],
        fixture.candidateIo(),
        publicationIo
    );

    assert(output.exitCode != 0, "INT-07");
    assert(
        cast(string) read(fixture.settingsFile) == competing,
        "INT-07"
    );
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    auto candidateIo = fixture.candidateIo();
    candidateIo.write = (string path, const(ubyte)[] content) {
        write(path, "{}\n");
    };

    const output = fixture.run(
        [],
        candidateIo,
        SettingsPublicationIo.init
    );

    assert(output.exitCode != 0, "INT-08");
    assert(!exists(fixture.settingsFile), "INT-08");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const candidateIo = fixture.candidateIo();
    const first = fixture.run(
        [],
        candidateIo,
        SettingsPublicationIo.init
    );
    assert(first.exitCode == 0, "INT-09");
    const before = readBytes(fixture.settingsFile);

    const second = fixture.run(
        [],
        candidateIo,
        SettingsPublicationIo.init
    );

    assert(second.exitCode == 0, "INT-09");
    assert(equal(readBytes(fixture.settingsFile), before), "INT-09");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();

    const output = fixture.run(
        [],
        fixture.candidateIo(),
        SettingsPublicationIo.init
    );

    assert(output.exitCode == 0, "INT-10");
    const settings = parseJSON(cast(string) read(fixture.settingsFile));
    assert(settings["pidTheme"].str == "sun", "INT-10");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    auto publicationIo = SettingsPublicationIo.init;
    publicationIo.synchronize = () {
        throw new Exception("injected publication synchronization failure");
    };

    const output = fixture.run(
        [],
        fixture.candidateIo(),
        publicationIo
    );

    assert(output.exitCode != 0, "INT-11");
    assert(output.stderrText.length != 0, "INT-11");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const unrelated = buildPath(
        fixture.devRoot,
        ".pid-variants",
        "lesson",
        "variant",
        "unrelated.txt"
    );
    mkdirRecurse(buildPath(
        fixture.devRoot,
        ".pid-variants",
        "lesson",
        "variant"
    ));
    write(unrelated, "Developer content must remain unchanged\n");
    const before = readBytes(unrelated);

    const output = fixture.run(
        [],
        fixture.candidateIo(),
        SettingsPublicationIo.init
    );

    assert(output.exitCode == 0, "INT-12");
    assert(equal(readBytes(unrelated), before), "INT-12");
}
