module pid_reset_acceptance_red;

import pid.reset :
    PidResetCommand,
    PidResetExitCode,
    PidResetOutput,
    PidResetPaths,
    runPidResetEntry;
import std.algorithm : canFind, equal, sort;
import std.file :
    SpanMode,
    dirEntries,
    exists,
    isDir,
    isFile,
    isSymlink,
    mkdirRecurse,
    read,
    remove,
    rename,
    rmdirRecurse,
    symlink,
    tempDir,
    write;
import std.path : buildPath, dirName;
import std.uuid : randomUUID;

private enum string confirmation = "Factory Fresh Reset";

private struct Fixture
{
    string root;
    string repositoryRoot;
    string developerRoot;
    string settingsPath;

    static Fixture create()
    {
        const root = buildPath(
            tempDir(),
            "pid-reset-red-" ~ randomUUID().toString()
        );
        const repositoryRoot = buildPath(root, "repository");
        const developerRoot = buildPath(repositoryRoot, "dev");
        const settingsPath = buildPath(root, "config", "PiD", "settings.json");
        mkdirRecurse(repositoryRoot);
        mkdirRecurse(developerRoot);
        mkdirRecurse(buildPath(root, "config", "PiD"));
        write(settingsPath, "unchanged Settings bytes\n");
        write(
            buildPath(repositoryRoot, "protected.txt"),
            "repository evidence\n"
        );
        mkdirRecurse(
            buildPath(
                developerRoot,
                ".pid-variants",
                "lesson",
                "saved"
            )
        );
        write(
            buildPath(
                developerRoot,
                ".pid-variants",
                "lesson",
                "saved",
                "work.d"
            ),
            "Developer sentinel\n"
        );
        return Fixture(
            root,
            repositoryRoot,
            developerRoot,
            settingsPath
        );
    }

    void dispose()
    {
        if (exists(root))
        {
            rmdirRecurse(root);
        }
    }

    PidResetCommand command()
    {
        return PidResetCommand(PidResetPaths(
            repositoryRoot,
            developerRoot,
            settingsPath
        ));
    }

    PidResetOutput run(string response, string[] arguments = [])
    {
        return runPidResetEntry(arguments, command(), response);
    }
}

private string[] snapshot(string root)
{
    string[] result;
    foreach (entry; dirEntries(root, SpanMode.depth, false))
    {
        if (isSymlink(entry.name))
        {
            result ~= "L " ~ entry.name;
        }
        else if (isDir(entry.name))
        {
            result ~= "D " ~ entry.name;
        }
        else if (isFile(entry.name))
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

version (linux)
private size_t openDescriptorCount()
{
    size_t result;
    foreach (_; dirEntries("/proc/self/fd", SpanMode.shallow, false))
    {
        result++;
    }
    return result;
}

private size_t flutterArtifactCount(ref Fixture fixture)
{
    const mainJournal = buildPath(
        fixture.developerRoot,
        ".pid-factory-fresh-reset.json"
    );
    const committedJournal = buildPath(
        fixture.developerRoot,
        ".pid-factory-fresh-reset.committed.json"
    );
    const mainTemporary = mainJournal ~ ".tmp";
    const committedTemporary = committedJournal ~ ".tmp";
    const transactionPrefix = buildPath(
        fixture.developerRoot,
        ".pid-factory-fresh-reset-transaction-"
    );
    const settingsBackupPrefix =
        fixture.settingsPath ~ ".pid-reset-backup-";
    const settingsMarkerPrefix =
        fixture.settingsPath ~ ".pid-reset-marker-";
    size_t result;

    foreach (entry; dirEntries(
        fixture.developerRoot,
        SpanMode.shallow,
        false
    ))
    {
        if (
            entry.name == mainJournal ||
            entry.name == committedJournal ||
            entry.name == mainTemporary ||
            entry.name == committedTemporary ||
            hasPrefix(entry.name, transactionPrefix)
        )
        {
            result++;
        }
    }
    foreach (entry; dirEntries(
        dirName(fixture.settingsPath),
        SpanMode.shallow,
        false
    ))
    {
        if (
            hasPrefix(entry.name, settingsBackupPrefix) ||
            hasPrefix(entry.name, settingsMarkerPrefix)
        )
        {
            result++;
        }
    }
    return result;
}

private bool hasPrefix(string value, string prefix)
{
    return value.length >= prefix.length &&
        value[0 .. prefix.length] == prefix;
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();

    foreach (response; [
        "",
        "factory Fresh Reset",
        " Factory Fresh Reset",
        "Factory Fresh Reset ",
        "Factory Fresh"
    ])
    {
        const before = snapshot(fixture.root);
        const output = fixture.command().run(response);
        assert(
            output.exitCode == PidResetExitCode.cancelled,
            "RESET-01 direct command: rejected confirmation"
        );
        assert(
            equal(snapshot(fixture.root), before),
            "RESET-01 direct command: fixture preserved"
        );
    }
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();

    foreach (response; [
        "",
        "factory Fresh Reset",
        " Factory Fresh Reset",
        "Factory Fresh Reset ",
        "Factory Fresh"
    ])
    {
        const before = snapshot(fixture.root);
        const result = fixture.run(response);
        assert(
            result.exitCode == PidResetExitCode.cancelled,
            "RESET-01 / PIDRESET_AUTO_001: rejected input"
        );
        assert(
            equal(snapshot(fixture.root), before),
            "RESET-01 / PIDRESET_AUTO_001: rejected input is read-only"
        );
        assert(result.stdoutText.length == 0, "RESET-01");
    }
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const before = snapshot(fixture.root);

    foreach (response; ["", "no", "Factory Fresh"])
    {
        const output = fixture.run(response);
        assert(
            output.exitCode == PidResetExitCode.cancelled,
            "RESET-02 / PIDRESET_AUTO_002: cancellation"
        );
        assert(
            equal(snapshot(fixture.root), before),
            "RESET-02 / PIDRESET_AUTO_002: complete fixture unchanged"
        );
        assert(output.stdoutText.length == 0, "RESET-02");
    }
}

unittest
{
    assert(
        cast(int) PidResetExitCode.success == 0,
        "RESET-03 / PIDRESET_AUTO_003: success exit code"
    );
    assert(
        cast(int) PidResetExitCode.cancelled == 1,
        "RESET-03 / PIDRESET_AUTO_003: cancelled exit code"
    );
    assert(
        cast(int) PidResetExitCode.refused == 2,
        "RESET-03 / PIDRESET_AUTO_003: refused exit code"
    );
    assert(
        cast(int) PidResetExitCode.failed == 3,
        "RESET-03 / PIDRESET_AUTO_003: failed exit code"
    );
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();

    foreach (argument; ["--yes", "--force", "-y"])
    {
        const output = fixture.run(confirmation, [argument]);
        assert(
            output.exitCode == PidResetExitCode.refused,
            "RESET-04 / PIDRESET_AUTO_004: no automatic confirmation"
        );
    }
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const outside = buildPath(fixture.root, "outside");
    mkdirRecurse(outside);
    write(
        buildPath(outside, "must-remain.txt"),
        "outside evidence\n"
    );
    const before = snapshot(fixture.root);

    PidResetCommand escaping = PidResetCommand(PidResetPaths(
        fixture.repositoryRoot,
        outside,
        fixture.settingsPath
    ));
    const escapingResult = runPidResetEntry(
        [],
        escaping,
        confirmation
    );
    assert(
        escapingResult.exitCode == PidResetExitCode.refused,
        "RESET-16 / PIDRESET_AUTO_016: escaping root"
    );
    assert(escapingResult.stdoutText.length == 0, "RESET-16");
    assert(equal(snapshot(fixture.root), before), "RESET-16");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const movedDeveloper = buildPath(fixture.root, "moved-developer");
    const replacement = buildPath(
        fixture.developerRoot,
        "replacement.txt"
    );
    auto command = fixture.command();
    command.beforeArtifactInspection = () {
        rename(fixture.developerRoot, movedDeveloper);
        mkdirRecurse(fixture.developerRoot);
        write(replacement, "substituted replacement\n");
    };

    const output = command.run(confirmation);

    assert(
        output.exitCode == PidResetExitCode.refused,
        "RESET-16 / PIDRESET_AUTO_016: validated Developer replaced"
    );
    assert(
        exists(buildPath(movedDeveloper, ".pid-variants", "lesson",
            "saved", "work.d")),
        "RESET-16 / PIDRESET_AUTO_016: original Developer preserved"
    );
    assert(
        cast(string) read(replacement) == "substituted replacement\n",
        "RESET-16 / PIDRESET_AUTO_016: replacement preserved"
    );
}

version (linux)
unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const before = snapshot(fixture.root);
    auto command = fixture.command();
    bool callbackInvoked;
    command.beforeArtifactInspection = () {
        callbackInvoked = true;
        throw new Exception("injected artifact inspection failure");
    };
    assert(exists("/proc/self/fd"), "callback cleanup: fd directory");
    const beforeDescriptors = openDescriptorCount();
    bool thrown;

    try
    {
        command.run(confirmation);
    }
    catch (Exception error)
    {
        thrown = true;
        assert(
            error.msg.canFind("injected artifact inspection failure"),
            "callback cleanup: exception preserved"
        );
    }

    const afterDescriptors = openDescriptorCount();
    assert(thrown, "callback cleanup: exception propagated");
    assert(callbackInvoked, "callback cleanup: callback invoked");
    assert(
        afterDescriptors <= beforeDescriptors,
        "callback cleanup: no descriptor leak"
    );
    assert(
        equal(snapshot(fixture.root), before),
        "callback cleanup: fixture preserved"
    );
}

version (linux)
unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    auto command = fixture.command();
    assert(exists("/proc/self/fd"), "repeated preflight: fd directory");
    const before = snapshot(fixture.root);
    const beforeDescriptors = openDescriptorCount();

    foreach (_; 0 .. 20)
    {
        const output = command.run(confirmation);
        assert(
            output.exitCode == PidResetExitCode.failed,
            "repeated preflight: valid call reaches not-implemented boundary"
        );
    }

    const journal = buildPath(
        fixture.developerRoot,
        ".pid-factory-fresh-reset.json"
    );
    const journalContents = "{\"phase\":\"prepared\"}\n";
    write(journal, journalContents);
    foreach (_; 0 .. 20)
    {
        const output = command.run(confirmation);
        assert(
            output.exitCode == PidResetExitCode.refused,
            "repeated preflight: Flutter artifact refusal"
        );
    }
    remove(journal);

    const afterDescriptors = openDescriptorCount();
    assert(
        afterDescriptors <= beforeDescriptors,
        "repeated preflight: no descriptor leak"
    );
    assert(
        equal(snapshot(fixture.root), before),
        "repeated preflight: fixture preserved"
    );
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();

    const authorized = fixture.run(confirmation);
    assert(
        authorized.exitCode == PidResetExitCode.failed,
        "RESET-01 / PIDRESET_AUTO_001: confirmed preflight reaches " ~
        "not-implemented boundary"
    );
    assert(
        authorized.stderrText.canFind("not implemented"),
        "RESET-01 / PIDRESET_AUTO_001: boundary is explicit"
    );
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const before = snapshot(fixture.root);
    const overlapping = PidResetCommand(PidResetPaths(
        fixture.repositoryRoot,
        fixture.repositoryRoot,
        fixture.settingsPath
    )).run(confirmation);
    assert(
        overlapping.exitCode == PidResetExitCode.refused,
        "RESET-16 / PIDRESET_AUTO_016: overlapping roots"
    );
    assert(equal(snapshot(fixture.root), before), "RESET-16");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const substitute = buildPath(fixture.root, "developer-substitute");
    symlink(fixture.developerRoot, substitute);
    const before = snapshot(fixture.root);
    const substituted = PidResetCommand(PidResetPaths(
        fixture.repositoryRoot,
        substitute,
        fixture.settingsPath
    )).run(confirmation);
    assert(
        substituted.exitCode == PidResetExitCode.refused,
        "RESET-16 / PIDRESET_AUTO_016: substituted Developer root"
    );
    assert(equal(snapshot(fixture.root), before), "RESET-16");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const repositoryLink = buildPath(fixture.root, "repository-link");
    symlink(fixture.repositoryRoot, repositoryLink);
    const before = snapshot(fixture.root);

    const output = PidResetCommand(PidResetPaths(
        repositoryLink,
        fixture.developerRoot,
        fixture.settingsPath
    )).run(confirmation);

    assert(
        output.exitCode == PidResetExitCode.refused,
        "RESET-16 / PIDRESET_AUTO_016: substituted repository root"
    );
    assert(equal(snapshot(fixture.root), before), "RESET-16");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const settingsLink = buildPath(fixture.root, "settings-link.json");
    symlink(fixture.settingsPath, settingsLink);
    const before = snapshot(fixture.root);

    const output = PidResetCommand(PidResetPaths(
        fixture.repositoryRoot,
        fixture.developerRoot,
        settingsLink
    )).run(confirmation);

    assert(
        output.exitCode == PidResetExitCode.refused,
        "RESET-16 / PIDRESET_AUTO_016: substituted Settings path"
    );
    assert(equal(snapshot(fixture.root), before), "RESET-16");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const missingDeveloper = buildPath(fixture.repositoryRoot, "missing-dev");
    const developerFile = buildPath(fixture.repositoryRoot, "dev-file");
    write(developerFile, "not a directory\n");
    const before = snapshot(fixture.root);

    const missing = PidResetCommand(PidResetPaths(
        fixture.repositoryRoot,
        missingDeveloper,
        fixture.settingsPath
    )).run(confirmation);
    const substitutedFile = PidResetCommand(PidResetPaths(
        fixture.repositoryRoot,
        developerFile,
        fixture.settingsPath
    )).run(confirmation);

    assert(
        missing.exitCode == PidResetExitCode.refused,
        "RESET-16 / PIDRESET_AUTO_016: missing Developer root"
    );
    assert(
        substitutedFile.exitCode == PidResetExitCode.refused,
        "RESET-16 / PIDRESET_AUTO_016: Developer root is a file"
    );
    assert(equal(snapshot(fixture.root), before), "RESET-16");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const outside = buildPath(fixture.root, "outside-settings.json");
    write(outside, "outside Settings\n");
    const before = snapshot(fixture.root);
    const output = PidResetCommand(PidResetPaths(
        fixture.repositoryRoot,
        fixture.developerRoot,
        outside
    )).run(confirmation);

    assert(
        output.exitCode == PidResetExitCode.refused,
        "RESET-16 / PIDRESET_AUTO_016: Settings path outside config"
    );
    assert(equal(snapshot(fixture.root), before), "RESET-16");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const before = snapshot(fixture.root);
    const safeControl = fixture.run(confirmation);

    assert(
        safeControl.exitCode != PidResetExitCode.refused,
        "RESET-16 / PIDRESET_AUTO_016: safe injected roots"
    );
    assert(equal(snapshot(fixture.root), before), "RESET-16");
}

unittest
{
    const string[] artifactKinds = [
        "main-journal",
        "committed-journal",
        "main-temporary",
        "committed-temporary",
        "transaction",
        "settings-backup",
        "settings-marker"
    ];
    foreach (artifactKind; artifactKinds)
    {
        auto fixture = Fixture.create();
        scope (exit) fixture.dispose();
        assert(
            flutterArtifactCount(fixture) == 0,
            "Flutter reset " ~ artifactKind ~ ": fixture starts clean"
        );
        string artifactPath;
        switch (artifactKind)
        {
            case "main-journal":
                artifactPath = buildPath(
                    fixture.developerRoot,
                    ".pid-factory-fresh-reset.json"
                );
                write(artifactPath, "{\"phase\":\"prepared\"}\n");
                break;
            case "committed-journal":
                artifactPath = buildPath(
                    fixture.developerRoot,
                    ".pid-factory-fresh-reset.committed.json"
                );
                write(artifactPath, "{\"phase\":\"committed\"}\n");
                break;
            case "main-temporary":
                artifactPath = buildPath(
                    fixture.developerRoot,
                    ".pid-factory-fresh-reset.json.tmp"
                );
                write(artifactPath, "{\"phase\":\"temporary\"}\n");
                break;
            case "committed-temporary":
                artifactPath = buildPath(
                    fixture.developerRoot,
                    ".pid-factory-fresh-reset.committed.json.tmp"
                );
                write(artifactPath, "{\"phase\":\"temporary\"}\n");
                break;
            case "transaction":
                artifactPath = buildPath(
                    fixture.developerRoot,
                    ".pid-factory-fresh-reset-transaction-flutter"
                );
                mkdirRecurse(artifactPath);
                write(
                    buildPath(artifactPath, "evidence"),
                    "transaction evidence\n"
                );
                break;
            case "settings-backup":
                artifactPath =
                    fixture.settingsPath ~ ".pid-reset-backup-flutter";
                write(artifactPath, "{\"settings\":\"backup\"}\n");
                break;
            case "settings-marker":
                artifactPath =
                    fixture.settingsPath ~ ".pid-reset-marker-flutter";
                write(artifactPath, "flutter-transaction\n");
                break;
            default:
                assert(false, "Unknown Flutter artifact test case");
        }
        assert(exists(artifactPath), artifactKind);
        assert(
            flutterArtifactCount(fixture) == 1,
            "Flutter reset " ~ artifactKind ~
            ": exactly one recovery artifact exists"
        );
        const before = snapshot(fixture.root);

        const output = fixture.run(confirmation);

        assert(
            output.exitCode == PidResetExitCode.refused,
            "Flutter reset " ~ artifactKind ~ " requires refusal"
        );
        assert(
            output.stdoutText.length == 0,
            "Flutter reset " ~ artifactKind ~ " has no success output"
        );
        assert(
            equal(snapshot(fixture.root), before),
            "Flutter reset " ~ artifactKind ~ " remains unchanged"
        );
    }
}

void main()
{
}
