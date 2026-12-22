module pid_init_acceptance;

import pid.common.state;
import pid.init;
import std.algorithm : all, canFind, equal, sort, startsWith;
import std.conv : to;
import std.digest : LetterCase, toHexString;
import std.digest.sha : SHA256, digest;
import std.file :
    SpanMode,
    dirEntries,
    exists,
    isDir,
    isFile,
    mkdir,
    mkdirRecurse,
    read,
    rmdirRecurse,
    tempDir,
    write;
import std.json : JSONType, JSONValue, parseJSON;
import std.path : buildPath, dirName, relativePath;
import std.range : empty;
import std.stdio : writeln;
import std.uuid : randomUUID;

private struct Fixture
{
    string root;
    string devRoot;
    string settingsFile;

    static Fixture create()
    {
        const root = buildPath(tempDir(), "pid-init-red-" ~ randomUUID().toString());
        mkdirRecurse(buildPath(root, "app"));
        mkdirRecurse(buildPath(root, "chapter"));
        write(buildPath(root, "app", "pubspec.yaml"), "name: pid\n");
        return Fixture(
            root,
            buildPath(root, "dev"),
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

    PidInitCommand command(void delegate() resetInvoker = null)
    {
        return PidInitCommand(
            PidPaths(root, devRoot, settingsFile),
            resetInvoker
        );
    }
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
            const data = cast(const(ubyte)[]) read(entry.name);
            result ~= "F " ~ relative ~ " " ~
                digest!SHA256(data).toHexString!(LetterCase.lower).idup;
        }
        else
        {
            result ~= "O " ~ relative;
        }
    }
    sort(result);
    return result;
}

private JSONValue readSettings(string path)
{
    return parseJSON(cast(string) read(path));
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();

    auto report = fixture.command().run();

    assert(exists(fixture.devRoot), "INIT-01");
    assert(exists(fixture.settingsFile), "INIT-01");
    const expected = [
        PidOperation(PidOperationKind.add, fixture.devRoot, ""),
        PidOperation(
            PidOperationKind.add,
            buildPath(fixture.root, "config"),
            ""
        ),
        PidOperation(
            PidOperationKind.add,
            buildPath(fixture.root, "config", "PiD"),
            ""
        ),
        PidOperation(
            PidOperationKind.add,
            fixture.settingsFile,
            ""
        )
    ];
    assert(report.operations.length == expected.length, "INIT-01");
    foreach (expectedOperation; expected)
    {
        assert(
            report.operations.canFind!(operation =>
                operation.kind == expectedOperation.kind &&
                operation.path == expectedOperation.path),
            "INIT-01"
        );
    }
    assert(report.operations.canFind!(operation =>
        operation.kind == PidOperationKind.delete) == false, "INIT-01");
    assert(report.operations.canFind!(operation =>
        operation.kind == PidOperationKind.edit) == false, "INIT-01");
    assert(
        dirEntries(fixture.devRoot, SpanMode.shallow, false).empty,
        "INIT-01"
    );
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();

    fixture.command().run();
    const settings = readSettings(fixture.settingsFile);
    assert(settings["selectedChapter"].str == "01", "INIT-02");
    assert(settings["pidTheme"].str == "sun", "INIT-02");
    assert(
        settings["showOriginalEditingReminder"].type == JSONType.true_,
        "INIT-02"
    );
    assert(settings["customLessonSort"].str == "name", "INIT-02");
    assert(settings["customProjectSort"].str == "name", "INIT-02");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();

    fixture.command();
    mkdirRecurse(buildPath(
        fixture.devRoot,
        ".pid-variants",
        "lesson-one",
        "stable-id"
    ));
    const manifest = buildPath(
        fixture.devRoot,
        ".pid-variants",
        "lesson-one",
        "stable-id",
        ".pid-project.json"
    );
    write(manifest, "stable project identity\n");

    fixture.command().run();
    const initialized = snapshot(fixture.root);
    auto report = fixture.command().run();
    assert(report.operations.empty, "INIT-04");
    assert(equal(snapshot(fixture.root), initialized), "INIT-04");
    assert(
        (cast(string) read(manifest)) == "stable project identity\n",
        "INIT-04"
    );
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();

    const variant = buildPath(
        fixture.devRoot,
        ".pid-variants",
        "lesson-one",
        "stable-id"
    );
    mkdirRecurse(buildPath(variant, "src"));
    immutable manifest = buildPath(variant, ".pid-project.json");
    immutable source = buildPath(variant, "src", "app.d");
    write(manifest, "{\"id\":\"stable-id\",\"kind\":\"saved\"}\n");
    write(source, cast(const(ubyte)[]) [0, 1, 2, 3, 254, 255]);

    fixture.command().run();
    assert(
        (cast(string) read(manifest)) ==
        "{\"id\":\"stable-id\",\"kind\":\"saved\"}\n",
        "INIT-07"
    );
    assert(
        cast(const(ubyte)[]) read(source) ==
        cast(const(ubyte)[]) [0, 1, 2, 3, 254, 255],
        "INIT-07"
    );
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();

    mkdirRecurse(fixture.devRoot);
    mkdirRecurse(dirName(fixture.settingsFile));
    const existing =
        "{\"selectedChapter\":\"19\",\"pidTheme\":\"Moon\"," ~
        "\"showOriginalEditingReminder\":false," ~
        "\"customLessonSort\":\"mostRecent\"," ~
        "\"customProjectSort\":\"mostRecent\"}\n";
    write(fixture.settingsFile, existing);

    auto report = fixture.command().run();
    assert(report.operations.empty, "INIT-09");
    assert((cast(string) read(fixture.settingsFile)) == existing, "INIT-09");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();

    const before = snapshot(fixture.root);
    auto report = fixture.command().run(true);
    assert(!report.operations.empty, "INIT-11");
    assert(equal(snapshot(fixture.root), before), "INIT-11");
    assert(!exists(fixture.devRoot), "INIT-11");
    assert(!exists(fixture.settingsFile), "INIT-11");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();

    auto report = fixture.command().run(true);
    const preview = report.renderPreview();
    assert(report.operations.all!(operation =>
        operation.kind == PidOperationKind.add), "INIT-12");
    assert(preview.startsWith("DELETE\nEDIT\nADD\n"), "INIT-12");
    assert(preview.canFind(fixture.devRoot), "INIT-12");
    assert(preview.canFind(fixture.settingsFile), "INIT-12");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();

    int resetCalls;
    auto report = fixture.command(() { resetCalls++; }).run();
    assert(!report.destructiveConfirmationRequired, "INIT-20");
    assert(!report.resetInvoked, "INIT-20");
    assert(resetCalls == 0, "INIT-20");
}

void main()
{
    writeln("pid-init RED acceptance tests");
}
