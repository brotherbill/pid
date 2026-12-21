module pid_init_cli_red;

import pid.cli;
import pid.common.state;
import pid.init;
import std.algorithm : canFind, equal, startsWith;
import std.file :
    SpanMode,
    dirEntries,
    exists,
    mkdirRecurse,
    read,
    rmdirRecurse,
    tempDir,
    write;
import std.path : buildPath;
import std.range : empty;
import std.uuid : randomUUID;

private struct Fixture
{
    string root;
    string devRoot;
    string settingsFile;

    static Fixture create()
    {
        const root = buildPath(tempDir(), "pid-init-cli-red-" ~ randomUUID().toString());
        mkdirRecurse(buildPath(root, "app"));
        mkdirRecurse(buildPath(root, "chapter"));
        write(buildPath(root, "app", "pubspec.yaml"), "name: pid\n");
        return Fixture(
            root,
            buildPath(root, "dev"),
            buildPath(root, "config", "PiD", "settings.json")
        );
    }

    PidCliContext context() const
    {
        return PidCliContext(root, devRoot, settingsFile);
    }

    PidInitCommand command() const
    {
        return PidInitCommand(
            PidPaths(root, devRoot, settingsFile),
            null
        );
    }

    void dispose()
    {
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
                result ~= "O " ~ entry.name;
            }
        }
        return result;
    }
}

private PidInitCli cli(Fixture fixture)
{
    return PidInitCli(fixture.context(), () => fixture.command());
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();

    auto output = cli(fixture).run([]);

    assert(output.exitCode == 0, "CLI-01");
    assert(exists(fixture.devRoot), "CLI-01");
    assert(exists(fixture.settingsFile), "CLI-01");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const before = fixture.snapshot();

    auto output = cli(fixture).run(["--preview"]);

    assert(output.exitCode == 0, "CLI-02");
    assert(equal(fixture.snapshot(), before), "CLI-02");
    assert(!output.stdoutText.empty, "CLI-02");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const before = fixture.snapshot();

    auto output = cli(fixture).run(["--help"]);

    assert(output.exitCode == 0, "CLI-03");
    assert(output.stdoutText.canFind("pid-init [--preview|--help]"), "CLI-03");
    assert(equal(fixture.snapshot(), before), "CLI-03");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const before = fixture.snapshot();

    auto output = cli(fixture).run(["--unknown"]);

    assert(output.exitCode == 2, "CLI-04");
    assert(!output.stderrText.empty, "CLI-04");
    assert(equal(fixture.snapshot(), before), "CLI-04");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const before = fixture.snapshot();

    auto output = cli(fixture).run(["--help", "--unknown"]);

    assert(output.exitCode == 2, "CLI-05");
    assert(equal(fixture.snapshot(), before), "CLI-05");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const before = fixture.snapshot();

    auto output = cli(fixture).run(["--preview", "--preview"]);

    assert(output.exitCode == 2, "CLI-06");
    assert(equal(fixture.snapshot(), before), "CLI-06");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const before = fixture.snapshot();

    auto output = cli(fixture).run(["--Preview"]);

    assert(output.exitCode == 2, "CLI-07");
    assert(equal(fixture.snapshot(), before), "CLI-07");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();

    auto output = cli(fixture).run([]);

    assert(output.exitCode == 0, "CLI-08");
    assert(exists(buildPath(fixture.root, "dev")), "CLI-08");
    assert(exists(buildPath(fixture.root, "config", "PiD", "settings.json")),
        "CLI-08");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    auto invalid = fixture.context();
    invalid.installationRoot = buildPath(
        fixture.root,
        "missing-installation"
    );
    invalid.devRoot = buildPath(
        fixture.root,
        "missing-installation",
        "dev"
    );
    invalid.settingsFile = buildPath(
        fixture.root,
        "missing-installation",
        "config",
        "PiD",
        "settings.json"
    );
    auto command = PidInitCli(
        invalid,
        () => PidInitCommand(
            PidPaths(
                invalid.installationRoot,
                invalid.devRoot,
                invalid.settingsFile
            ),
            null
        )
    );
    const before = fixture.snapshot();

    auto output = command.run([]);

    assert(output.exitCode == 1, "CLI-09");
    assert(output.stderrText.canFind("BLOCKED"), "CLI-09");
    assert(equal(fixture.snapshot(), before), "CLI-09");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();

    auto output = cli(fixture).run(["--preview"]);

    assert(output.exitCode == 0, "CLI-10");
    assert(output.stdoutText.startsWith("DELETE\nEDIT\nADD\n"), "CLI-10");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();

    auto output = cli(fixture).run([]);

    assert(output.exitCode == 0, "CLI-11");
    assert(output.stdoutText.canFind("Initialization complete"), "CLI-11");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    auto invalid = fixture.context();
    invalid.settingsFile = fixture.root;
    auto command = PidInitCli(
        invalid,
        () => PidInitCommand(
            PidPaths(
                invalid.installationRoot,
                invalid.devRoot,
                invalid.settingsFile
            ),
            null
        )
    );

    auto output = command.run([]);

    assert(output.exitCode == 1, "CLI-12");
    assert(output.stderrText.canFind("BLOCKED"), "CLI-12");
}
