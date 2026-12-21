module pid_init_pre_e2e_red;

import core.stdc.errno : EACCES, ENOTDIR;
import pid.cli;
import pid.common.state;
import pid.init;
import std.algorithm : canFind, equal, sort;
import std.file :
    FileException,
    SpanMode,
    dirEntries,
    exists,
    isDir,
    isSymlink,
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
    string devRoot;
    string settingsFile;

    static Fixture create()
    {
        const root = buildPath(tempDir(), "pid-init-pre-e2e-red-" ~ randomUUID().toString());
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

    PidInitCommand command()
    {
        return PidInitCommand(
            PidPaths(root, devRoot, settingsFile),
            null
        );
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
        sort(result);
        return result;
    }

    void dispose()
    {
        if (exists(root))
        {
            rmdirRecurse(root);
        }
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
    int resolverCalls;
    int commandCalls;
    const before = fixture.snapshot();

    auto output = runPidInitEntry(
        ["--help"],
        delegate PidCliContext() {
            resolverCalls++;
            throw new Exception("environment resolution must not run");
        },
        (PidCliContext context) {
            commandCalls++;
            return fixture.command();
        }
    );

    assert(output.exitCode == 0, "RED-01");
    assert(output.stdoutText.canFind("pid-init [--preview|--help]"), "RED-01");
    assert(resolverCalls == 0, "RED-01");
    assert(commandCalls == 0, "RED-01");
    assert(equal(fixture.snapshot(), before), "RED-01");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const home = fixture.root;
    const settingsRoot = buildPath(fixture.root, "xdg");
    const before = fixture.snapshot();

    const context = resolvePidContext(
        PidPlatform.linux,
        home,
        settingsRoot
    );

    assert(context.installationRoot ==
        buildPath(home, "dev", "repos", "pid"), "RED-02");
    assert(context.devRoot ==
        buildPath(home, "dev", "repos", "pid", "dev"), "RED-02");
    assert(context.settingsFile ==
        buildPath(settingsRoot, "PiD", "settings.json"), "RED-02");
    assert(equal(fixture.snapshot(), before), "RED-02");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const home = fixture.root;
    const settingsRoot = buildPath(home, ".config");
    const before = fixture.snapshot();

    const context = resolvePidContext(
        PidPlatform.linux,
        home,
        settingsRoot
    );

    assert(context.settingsFile ==
        buildPath(home, ".config", "PiD", "settings.json"), "RED-03");
    assert(equal(fixture.snapshot(), before), "RED-03");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const before = fixture.snapshot();
    const userProfile = r"C:\Users\Bill";
    const localAppData = r"C:\Users\Bill\AppData\Local";

    const context = resolvePidContext(
        PidPlatform.windows,
        userProfile,
        localAppData
    );

    assert(context.installationRoot ==
        r"C:\Users\Bill\dev\repos\pid", "RED-04");
    assert(context.devRoot ==
        r"C:\Users\Bill\dev\repos\pid\dev", "RED-04");
    assert(context.settingsFile ==
        r"C:\Users\Bill\AppData\Local\PiD\settings.json", "RED-04");
    assert(equal(fixture.snapshot(), before), "RED-04");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    mkdirRecurse(fixture.devRoot);
    auto command = fixture.command();
    command.symlinkProbe = (string path) {
        if (path == fixture.root)
        {
            throw new FileException(path, EACCES);
        }
        return isSymlink(path);
    };
    const before = fixture.snapshot();
    auto cli = PidInitCli(
        fixture.context(),
        () => command
    );

    auto output = cli.run(["--preview"]);

    assert(output.exitCode == 1, "RED-05");
    assert(output.stderrText.canFind("BLOCKED"), "RED-05");
    assert(!output.stdoutText.canFind("ADD"), "RED-05");
    assert(equal(fixture.snapshot(), before), "RED-05");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    mkdirRecurse(fixture.devRoot);
    auto command = fixture.command();
    command.symlinkProbe = (string path) {
        if (path == fixture.settingsFile)
        {
            throw new FileException(path, ENOTDIR);
        }
        return isSymlink(path);
    };
    const before = fixture.snapshot();
    auto cli = PidInitCli(
        fixture.context(),
        () => command
    );

    auto output = cli.run(["--preview"]);

    assert(output.exitCode == 1, "RED-06");
    assert(output.stderrText.canFind("BLOCKED"), "RED-06");
    assert(!output.stdoutText.canFind("ADD"), "RED-06");
    assert(equal(fixture.snapshot(), before), "RED-06");
}
