module pid_init_safety_red;

import pid.cli;
import pid.common.state;
import pid.init;
import std.algorithm : canFind, equal, sort, startsWith;
import std.file :
    SpanMode,
    dirEntries,
    exists,
    mkdirRecurse,
    read,
    remove,
    rmdirRecurse,
    symlink,
    tempDir,
    write;
import std.path : buildPath;
import std.uuid : randomUUID;

private struct Fixture
{
    string root;
    string devRoot;
    string settingsFile;
    string[] links;

    static Fixture create()
    {
        const root = buildPath(tempDir(), "pid-init-safe-red-" ~ randomUUID().toString());
        mkdirRecurse(buildPath(root, "app"));
        mkdirRecurse(buildPath(root, "chapter"));
        write(buildPath(root, "app", "pubspec.yaml"), "name: pid\n");
        return Fixture(
            root,
            buildPath(root, "dev"),
            buildPath(root, "config", "PiD", "settings.json"),
            []
        );
    }

    PidCliContext context() const
    {
        return PidCliContext(root, devRoot, settingsFile);
    }

    PidInitCommand command(PidCliContext resolved)
    {
        return PidInitCommand(
            PidPaths(
                resolved.installationRoot,
                resolved.devRoot,
                resolved.settingsFile
            ),
            null
        );
    }

    void addLink(string target, string path)
    {
        symlink(target, path);
        links ~= path;
    }

    void dispose()
    {
        foreach (link; links)
        {
            try
            {
                remove(link);
            }
            catch (Exception)
            {
            }
        }
        if (exists(root))
        {
            rmdirRecurse(root);
        }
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
            else
            {
                result ~= "L " ~ entry.name;
            }
        }
        sort(result);
        return result;
    }
}

private PidCliOutput preview(Fixture fixture)
{
    auto cli = PidInitCli(fixture.context(), null);
    return cli.run(
        ["--preview"],
        () => fixture.context(),
        (PidCliContext resolved) => fixture.command(resolved)
    );
}

private void assertBlockedUnchanged(
    Fixture fixture,
    PidCliOutput output,
    const string[] before,
    string id
)
{
    assert(output.exitCode == 1, id);
    assert(output.stderrText.canFind("BLOCKED"), id);
    assert(!output.stdoutText.canFind("ADD"), id);
    assert(equal(fixture.snapshot(), before), id);
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    int commandCalls;
    const before = fixture.snapshot();
    auto cli = PidInitCli(fixture.context(), null);

    auto output = cli.run(
        ["--preview"],
        () => resolvePidContext(
            PidPlatform.linux,
            "relative-home",
            buildPath(fixture.root, "config")
        ),
        (PidCliContext resolved) {
            commandCalls++;
            return fixture.command(resolved);
        }
    );

    assert(output.exitCode == 1, "SAFE-01");
    assert(commandCalls == 0, "SAFE-01");
    assert(equal(fixture.snapshot(), before), "SAFE-01");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    int commandCalls;
    const before = fixture.snapshot();
    auto cli = PidInitCli(fixture.context(), null);

    auto output = cli.run(
        ["--preview"],
        () => resolvePidContext(
            PidPlatform.linux,
            "",
            buildPath(fixture.root, "config")
        ),
        (PidCliContext resolved) {
            commandCalls++;
            return fixture.command(resolved);
        }
    );

    assert(output.exitCode == 1, "SAFE-02");
    assert(commandCalls == 0, "SAFE-02");
    assert(equal(fixture.snapshot(), before), "SAFE-02");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    int commandCalls;
    const before = fixture.snapshot();
    auto cli = PidInitCli(fixture.context(), null);

    auto output = cli.run(
        ["--preview"],
        () => resolvePidContext(
            PidPlatform.windows,
            "relative-userprofile",
            buildPath(fixture.root, "config")
        ),
        (PidCliContext resolved) {
            commandCalls++;
            return fixture.command(resolved);
        }
    );

    assert(output.exitCode == 1, "SAFE-03");
    assert(commandCalls == 0, "SAFE-03");
    assert(equal(fixture.snapshot(), before), "SAFE-03");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    int commandCalls;
    const before = fixture.snapshot();
    auto cli = PidInitCli(fixture.context(), null);

    auto output = cli.run(
        ["--preview"],
        () => resolvePidContext(
            PidPlatform.windows,
            "",
            buildPath(fixture.root, "config")
        ),
        (PidCliContext resolved) {
            commandCalls++;
            return fixture.command(resolved);
        }
    );

    assert(output.exitCode == 1, "SAFE-04");
    assert(commandCalls == 0, "SAFE-04");
    assert(equal(fixture.snapshot(), before), "SAFE-04");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    write(buildPath(fixture.root, "config"), "not a directory\n");
    const before = fixture.snapshot();

    auto output = preview(fixture);

    assertBlockedUnchanged(fixture, output, before, "SAFE-05");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    fixture.devRoot = buildPath(fixture.root, "blocked", "dev");
    fixture.settingsFile = buildPath(
        fixture.root,
        "settings",
        "PiD",
        "settings.json"
    );
    write(buildPath(fixture.root, "blocked"), "not a directory\n");
    const before = fixture.snapshot();

    auto output = preview(fixture);

    assertBlockedUnchanged(fixture, output, before, "SAFE-06");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const before = fixture.snapshot();

    auto output = preview(fixture);

    assert(output.exitCode == 0, "SAFE-07");
    assert(output.stdoutText.canFind("ADD\n"), "SAFE-07");
    assert(equal(fixture.snapshot(), before), "SAFE-07");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    mkdirRecurse(fixture.settingsFile);
    const before = fixture.snapshot();

    auto output = preview(fixture);

    assertBlockedUnchanged(fixture, output, before, "SAFE-08");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    mkdirRecurse(buildPath(fixture.root, "config", "PiD"));
    fixture.addLink(
        buildPath(fixture.root, "missing-settings-target"),
        fixture.settingsFile
    );
    const before = fixture.snapshot();

    auto output = preview(fixture);

    assertBlockedUnchanged(fixture, output, before, "SAFE-09");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    mkdirRecurse(buildPath(fixture.root, "config"));
    fixture.addLink(
        buildPath(fixture.root, "missing-config-target"),
        buildPath(fixture.root, "config", "PiD")
    );
    const before = fixture.snapshot();

    auto output = preview(fixture);

    assertBlockedUnchanged(fixture, output, before, "SAFE-10");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    fixture.addLink(
        buildPath(fixture.root, "missing-dev-target"),
        fixture.devRoot
    );
    const before = fixture.snapshot();

    auto output = preview(fixture);

    assertBlockedUnchanged(fixture, output, before, "SAFE-11");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    mkdirRecurse(fixture.devRoot);
    mkdirRecurse(buildPath(fixture.root, "config", "PiD"));
    write(fixture.settingsFile, "valid existing settings\n");
    const before = fixture.snapshot();

    auto output = preview(fixture);

    assert(output.exitCode == 0, "SAFE-12");
    assert(output.stdoutText.startsWith("DELETE\nEDIT\nADD\n"), "SAFE-12");
    assert(equal(fixture.snapshot(), before), "SAFE-12");
}
