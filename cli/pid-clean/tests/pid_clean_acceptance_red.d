module pid_clean_acceptance_red;

import pid.clean :
    PidCleanActivity,
    PidCleanCommand,
    PidCleanPaths,
    PidCleanRequest,
    PidCleanScope,
    PidCleanStatus;
import std.algorithm : canFind, equal, sort;
import std.conv : to;
import std.digest : LetterCase, toHexString;
import std.digest.sha : SHA256, digest;
import std.file :
    SpanMode,
    dirEntries,
    exists,
    getSize,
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
import std.path : buildPath, relativePath;
import std.uuid : randomUUID;

private enum string lessonOne = "c01_p001_a_first_lesson";
private enum string lessonTwo = "c02_p002_b_second_lesson";
private enum string customLesson = "my-learning-lesson";

private struct ProjectFixture
{
    string path;
    string id;
    string name;
    string executable;
    string objectFile;
    string source;
    string manifest;
    string tasks;
    string launch;
}

private struct Fixture
{
    string root;
    string repositoryRoot;
    string developerRoot;
    string settingsPath;
    ProjectFixture firstOriginal;
    ProjectFixture secondOriginal;
    ProjectFixture firstSavedVariant;
    ProjectFixture secondSavedVariant;
    ProjectFixture customOriginal;
    ProjectFixture customVariant;

    static Fixture create()
    {
        const root = buildPath(
            tempDir(),
            "pid-clean-red-" ~ randomUUID().toString()
        );
        const repositoryRoot = buildPath(root, "repository");
        const developerRoot = buildPath(repositoryRoot, "dev");
        const settingsPath = buildPath(root, "config", "PiD", "settings.json");
        mkdirRecurse(buildPath(repositoryRoot, "app"));
        mkdirRecurse(buildPath(repositoryRoot, "chapter", "c01", lessonOne));
        mkdirRecurse(buildPath(repositoryRoot, "chapter", "c02", lessonTwo));
        mkdirRecurse(buildPath(developerRoot, ".pid-variants", lessonOne));
        mkdirRecurse(buildPath(developerRoot, ".pid-variants", lessonTwo));
        mkdirRecurse(buildPath(developerRoot, "custom", customLesson));
        mkdirRecurse(buildPath(root, "config", "PiD"));
        write(
            buildPath(repositoryRoot, "app", "pubspec.yaml"),
            "name: pid\n"
        );
        write(
            buildPath(repositoryRoot, "chapter", "c01", lessonOne, "src.d"),
            "canonical chapter one\n"
        );
        write(
            buildPath(repositoryRoot, "chapter", "c02", lessonTwo, "src.d"),
            "canonical chapter two\n"
        );
        write(settingsPath, "unchanged Settings bytes\n");

        const firstOriginal = addProject(
            buildPath(developerRoot, lessonOne),
            "original-one",
            lessonOne,
            "definitive",
            true,
            "12345678"
        );
        const secondOriginal = addProject(
            buildPath(developerRoot, lessonTwo),
            "original-two",
            lessonTwo,
            "definitive",
            true,
            "1234567"
        );
        const firstSavedVariant = addProject(
            buildPath(
                developerRoot,
                ".pid-variants",
                lessonOne,
                "saved-one"
            ),
            "saved-one",
            lessonOne,
            "saved",
            false,
            "123456"
        );
        const secondSavedVariant = addProject(
            buildPath(
                developerRoot,
                ".pid-variants",
                lessonTwo,
                "saved-two"
            ),
            "saved-two",
            lessonTwo,
            "saved",
            false,
            "12345678"
        );
        const customOriginal = addProject(
            buildPath(developerRoot, "custom", customLesson, "custom-one"),
            "custom-one",
            customLesson,
            "custom",
            true,
            "12345"
        );
        const customVariant = addProject(
            buildPath(developerRoot, "custom", customLesson, "custom-two"),
            "custom-two",
            customLesson,
            "custom",
            false,
            "1234"
        );
        write(
            buildPath(
                developerRoot,
                "custom",
                customLesson,
                ".pid-custom-lesson.json"
            ),
            "{\"schemaVersion\":1,\"id\":\"" ~ customLesson ~
            "\",\"name\":\"My Learning\"," ~
            "\"createdAt\":\"2026-01-01T00:00:00Z\"," ~
            "\"lastOpenedAt\":null,\"originalProjectId\":\"custom-one\"}\n"
        );
        return Fixture(
            root,
            repositoryRoot,
            developerRoot,
            settingsPath,
            firstOriginal,
            secondOriginal,
            firstSavedVariant,
            secondSavedVariant,
            customOriginal,
            customVariant
        );
    }

    void dispose()
    {
        if (exists(root))
        {
            rmdirRecurse(root);
        }
    }

    PidCleanCommand command()
    {
        auto command = PidCleanCommand(
            PidCleanPaths(repositoryRoot, developerRoot, settingsPath)
        );
        command.inspectActivity =
            (string) => PidCleanActivity.inactive;
        return command;
    }
}

private ProjectFixture addProject(
    string path,
    string id,
    string originLessonId,
    string kind,
    bool isOriginal,
    string executableBytes
)
{
    mkdirRecurse(buildPath(path, "src"));
    mkdirRecurse(buildPath(path, ".vscode"));
    const name = id;
    const executable = buildPath(path, name);
    const objectFile = buildPath(path, name ~ ".o");
    const source = buildPath(path, "src", "app.d");
    const manifest = buildPath(path, ".pid-project.json");
    const tasks = buildPath(path, ".vscode", "tasks.json");
    const launch = buildPath(path, ".vscode", "launch.json");
    write(source, "void main() {}\n");
    write(
        manifest,
        "{\"schemaVersion\":1,\"id\":\"" ~ id ~
        "\",\"name\":\"" ~ name ~
        "\",\"originLessonId\":\"" ~ originLessonId ~
        "\",\"createdAt\":\"2026-01-01T00:00:00Z\",\"kind\":\"" ~ kind ~
        "\",\"isOriginal\":" ~ (isOriginal ? "true" : "false") ~ "}\n"
    );
    write(
        tasks,
        "{\"version\":\"2.0.0\",\"tasks\":[{\"label\":\"Build " ~ name ~
        "\",\"command\":\"/usr/bin/dmd\",\"args\":[\"-g\",\"-debug\"," ~
        "\"-of=${workspaceFolder}/" ~ name ~
        "\",\"${workspaceFolder}/src/app.d\"]}]}\n"
    );
    write(
        launch,
        "{\"version\":\"0.2.0\",\"configurations\":[{\"name\":\"Debug " ~
        name ~ "\",\"program\":\"${workspaceFolder}/" ~ name ~
        "\",\"preLaunchTask\":\"Build " ~ name ~ "\"}]}\n"
    );
    write(executable, executableBytes);
    write(objectFile, "object:" ~ id);
    return ProjectFixture(
        path,
        id,
        name,
        executable,
        objectFile,
        source,
        manifest,
        tasks,
        launch
    );
}

private string[] snapshot(string root)
{
    string[] result;
    foreach (entry; dirEntries(root, SpanMode.depth, false))
    {
        const relative = relativePath(entry.name, root);
        if (isSymlink(entry.name))
        {
            result ~= "L " ~ relative;
        }
        else if (entry.isDir)
        {
            result ~= "D " ~ relative;
        }
        else if (entry.isFile)
        {
            const bytes = cast(const(ubyte)[]) read(entry.name);
            result ~= "F " ~ relative ~ " " ~
                digest!SHA256(bytes).toHexString!(LetterCase.lower).idup;
        }
        else
        {
            result ~= "O " ~ relative;
        }
    }
    sort(result);
    return result;
}

private ulong outputBytes(ProjectFixture project)
{
    return getSize(project.executable) + getSize(project.objectFile);
}

private void assertOutputsExist(ProjectFixture project)
{
    assert(exists(project.executable), project.id ~ " executable");
    assert(exists(project.objectFile), project.id ~ " object");
}

private void assertOutputsRemoved(ProjectFixture project)
{
    assert(!exists(project.executable), project.id ~ " executable");
    assert(!exists(project.objectFile), project.id ~ " object");
}

private void removeOutputs(ProjectFixture project)
{
    if (exists(project.executable))
    {
        remove(project.executable);
    }
    if (exists(project.objectFile))
    {
        remove(project.objectFile);
    }
}

private void retainOnlyOutputs(
    Fixture fixture,
    ProjectFixture retained
)
{
    foreach (project; [
        fixture.firstOriginal,
        fixture.secondOriginal,
        fixture.firstSavedVariant,
        fixture.secondSavedVariant,
        fixture.customOriginal,
        fixture.customVariant
    ])
    {
        if (project.path != retained.path)
        {
            removeOutputs(project);
        }
    }
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const expected =
        outputBytes(fixture.firstOriginal) +
        outputBytes(fixture.firstSavedVariant);
    const secondBefore = snapshot(fixture.secondOriginal.path);
    const secondVariantBefore = snapshot(fixture.secondSavedVariant.path);
    const customBefore = snapshot(buildPath(
        fixture.developerRoot,
        "custom",
        customLesson
    ));

    const report = fixture.command().run(PidCleanRequest(
        PidCleanScope.chapter,
        "01"
    ));

    assert(report.status == PidCleanStatus.cleaned, "CLEAN-01");
    assert(report.recoveredBytes == expected, "CLEAN-01 bytes");
    assertOutputsRemoved(fixture.firstOriginal);
    assertOutputsRemoved(fixture.firstSavedVariant);
    assertOutputsExist(fixture.secondSavedVariant);
    assert(
        equal(snapshot(fixture.secondOriginal.path), secondBefore),
        "CLEAN-01 Chapter 02 Original"
    );
    assert(
        equal(snapshot(fixture.secondSavedVariant.path), secondVariantBefore),
        "CLEAN-01 Chapter 02 variant"
    );
    assert(
        equal(
            snapshot(buildPath(
                fixture.developerRoot,
                "custom",
                customLesson
            )),
            customBefore
        ),
        "CLEAN-01 My Learning"
    );
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const expected =
        outputBytes(fixture.firstOriginal) +
        outputBytes(fixture.secondOriginal) +
        outputBytes(fixture.firstSavedVariant) +
        outputBytes(fixture.secondSavedVariant);
    const customBefore = snapshot(buildPath(
        fixture.developerRoot,
        "custom",
        customLesson
    ));
    const report = fixture.command().run(PidCleanRequest(
        PidCleanScope.allChapters,
        ""
    ));

    assert(report.status == PidCleanStatus.cleaned, "CLEAN-02");
    assert(report.recoveredBytes == expected, "CLEAN-02 bytes");
    assertOutputsRemoved(fixture.firstOriginal);
    assertOutputsRemoved(fixture.secondOriginal);
    assertOutputsRemoved(fixture.firstSavedVariant);
    assertOutputsRemoved(fixture.secondSavedVariant);
    assert(
        equal(
            snapshot(buildPath(
                fixture.developerRoot,
                "custom",
                customLesson
            )),
            customBefore
        ),
        "CLEAN-02 My Learning"
    );
}

unittest
{
    foreach (request; [
        PidCleanRequest(PidCleanScope.chapter, "01"),
        PidCleanRequest(PidCleanScope.allChapters, "")
    ])
    {
        auto fixture = Fixture.create();
        scope (exit) fixture.dispose();
        const customRoot = buildPath(
            fixture.developerRoot,
            "custom",
            customLesson
        );
        const customBefore = snapshot(customRoot);
        const expected =
            outputBytes(fixture.firstOriginal) +
            outputBytes(fixture.firstSavedVariant) +
            (request.selectionScope == PidCleanScope.allChapters
                ? outputBytes(fixture.secondOriginal) +
                    outputBytes(fixture.secondSavedVariant)
                : 0);
        const report = fixture.command().run(request);

        assert(
            report.status == PidCleanStatus.cleaned,
            "CLEAN-03 " ~ request.selectionScope.to!string
        );
        assert(
            report.recoveredBytes == expected,
            "CLEAN-03 bytes"
        );
        assertOutputsExist(fixture.customOriginal);
        assertOutputsExist(fixture.customVariant);
        assert(equal(snapshot(customRoot), customBefore), "CLEAN-03 My Learning");
    }
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const expected =
        outputBytes(fixture.firstOriginal) +
        outputBytes(fixture.firstSavedVariant);
    const outsideBefore = snapshot(fixture.secondSavedVariant.path);
    const report = fixture.command().run(PidCleanRequest(
        PidCleanScope.chapter,
        "01"
    ));

    assert(report.status == PidCleanStatus.cleaned, "CLEAN-04");
    assert(report.recoveredBytes == expected, "CLEAN-04 bytes");
    assertOutputsRemoved(fixture.firstSavedVariant);
    assertOutputsExist(fixture.secondSavedVariant);
    assert(
        equal(snapshot(fixture.secondSavedVariant.path), outsideBefore),
        "CLEAN-04 outside variant"
    );
    assert(exists(fixture.firstSavedVariant.source), "CLEAN-04 source");
    assert(exists(fixture.firstSavedVariant.manifest), "CLEAN-04 manifest");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    retainOnlyOutputs(fixture, fixture.firstOriginal);
    const expected = outputBytes(fixture.firstOriginal);
    const report = fixture.command().run(PidCleanRequest(
        PidCleanScope.chapter,
        "01"
    ));

    assert(
        report.status == PidCleanStatus.cleaned,
        "CLEAN-05 " ~ report.diagnostic
    );
    assert(report.recoveredBytes == expected, "CLEAN-05");
    assert(!exists(fixture.firstOriginal.executable), "CLEAN-05 exe");
    assert(!exists(fixture.firstOriginal.objectFile), "CLEAN-05 object");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const authoredExecutable = buildPath(
        fixture.firstOriginal.path,
        "developer-authored.exe"
    );
    const authoredObject = buildPath(
        fixture.firstOriginal.path,
        "developer-authored.o"
    );
    write(authoredExecutable, "authored executable bytes\n");
    write(authoredObject, "authored object bytes\n");
    const report = fixture.command().run(PidCleanRequest(
        PidCleanScope.chapter,
        "01"
    ));

    assert(report.status == PidCleanStatus.cleaned, "CLEAN-06");
    assert(
        cast(string) read(authoredExecutable) ==
            "authored executable bytes\n",
        "CLEAN-06 executable"
    );
    assert(
        cast(string) read(authoredObject) == "authored object bytes\n",
        "CLEAN-06 object"
    );
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const recovery = buildPath(
        fixture.developerRoot,
        ".pid-factory-fresh-reset.json"
    );
    const settingsBackup = fixture.settingsPath ~ ".pid-reset-backup-test";
    const staged = buildPath(
        fixture.developerRoot,
        ".pid-tmp-restore-first"
    );
    write(recovery, "{\"phase\":\"prepared\"}\n");
    write(settingsBackup, "Settings recovery\n");
    mkdirRecurse(staged);
    write(buildPath(staged, "evidence.d"), "preserve recovery\n");
    const protectedPaths = [
        fixture.firstOriginal.source,
        fixture.firstOriginal.manifest,
        fixture.firstOriginal.tasks,
        fixture.firstOriginal.launch,
        fixture.settingsPath,
        recovery,
        settingsBackup,
        buildPath(staged, "evidence.d")
    ];
    string[] before;
    foreach (path; protectedPaths)
    {
        before ~= cast(string) read(path);
    }

    const report = fixture.command().run(PidCleanRequest(
        PidCleanScope.allChapters,
        ""
    ));

    assert(report.status == PidCleanStatus.cleaned, "CLEAN-07");
    foreach (index, path; protectedPaths)
    {
        assert(exists(path), "CLEAN-07 exists " ~ path);
        assert(cast(string) read(path) == before[index], "CLEAN-07 bytes");
    }

    {
        auto invalidGitFixture = Fixture.create();
        scope (exit) invalidGitFixture.dispose();
        mkdirRecurse(buildPath(invalidGitFixture.repositoryRoot, ".git"));
        const invalidGitBefore = snapshot(invalidGitFixture.root);

        const invalidGitReport =
            invalidGitFixture.command().run(PidCleanRequest(
                PidCleanScope.chapter,
                "01"
            ));

        assert(
            invalidGitReport.status == PidCleanStatus.refused,
            "CLEAN-07 Git failure"
        );
        assert(
            invalidGitReport.diagnostic.canFind("Git"),
            "CLEAN-07 Git diagnostic"
        );
        assert(
            equal(snapshot(invalidGitFixture.root), invalidGitBefore),
            "CLEAN-07 Git failure preservation"
        );
    }
}

version (linux)
unittest
{
    {
        auto fixture = Fixture.create();
        scope (exit) fixture.dispose();
        const before = snapshot(fixture.root);
        uint[string] activityPhases;
        auto command = fixture.command();
        command.inspectActivity = (string path) {
            const occurrence = ++activityPhases[path];
            if (
                occurrence > 1 &&
                path == fixture.firstSavedVariant.path
            )
            {
                return PidCleanActivity.active;
            }
            return PidCleanActivity.inactive;
        };

        const report = command.run(PidCleanRequest(
            PidCleanScope.chapter,
            "01"
        ));

        assert(
            report.status == PidCleanStatus.refused,
            "CLEAN-09 final active"
        );
        assert(report.recoveredBytes == 0, "CLEAN-09 final bytes");
        assert(activityPhases.length == 2, "CLEAN-09 projects");
        assert(
            activityPhases[fixture.firstOriginal.path] == 2,
            "CLEAN-09 Original final"
        );
        assert(
            activityPhases[fixture.firstSavedVariant.path] == 2,
            "CLEAN-09 variant final"
        );
        assert(equal(snapshot(fixture.root), before), "CLEAN-09 final");
    }

    {
        auto fixture = Fixture.create();
        scope (exit) fixture.dispose();
        const escapedTarget = buildPath(
            fixture.developerRoot,
            "escaped-output"
        );
        write(
            fixture.firstOriginal.tasks,
            "{\"version\":\"2.0.0\",\"tasks\":[{\"command\":\"/usr/bin/dmd\"," ~
            "\"args\":[\"-g\",\"-of=${workspaceFolder}/../escaped-output\"," ~
            "\"${workspaceFolder}/src/app.d\"]}]}\n"
        );
        const before = snapshot(fixture.root);

        const report = fixture.command().run(PidCleanRequest(
            PidCleanScope.chapter,
            "01"
        ));

        assert(report.status == PidCleanStatus.refused, "CLEAN-08 escape");
        assert(!exists(escapedTarget), "CLEAN-08 escaped target");
        assert(equal(snapshot(fixture.root), before), "CLEAN-08 escape state");
    }

    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const outside = buildPath(fixture.root, "outside-target");
    mkdirRecurse(outside);
    const outsideFile = buildPath(outside, "must-remain.bin");
    write(outsideFile, "outside evidence\n");
    const moved = buildPath(fixture.root, "moved-project");
    string[] movedBefore;
    auto command = fixture.command();
    command.beforeArtifactInspection = () {
        rename(fixture.firstOriginal.path, moved);
        movedBefore = snapshot(moved);
        symlink(outside, fixture.firstOriginal.path);
    };

    const report = command.run(PidCleanRequest(
        PidCleanScope.chapter,
        "01"
    ));

    assert(report.status == PidCleanStatus.refused, "CLEAN-08 symlink");
    assert(isSymlink(fixture.firstOriginal.path), "CLEAN-08 symlink kept");
    assert(equal(snapshot(moved), movedBefore), "CLEAN-08 original");
    assert(
        cast(string) read(outsideFile) == "outside evidence\n",
        "CLEAN-08 target"
    );
}

unittest
{
    {
        auto fixture = Fixture.create();
        scope (exit) fixture.dispose();
        retainOnlyOutputs(fixture, fixture.firstOriginal);
        const before = snapshot(fixture.root);

        auto command = fixture.command();
        command.inspectActivity = null;
        const report = command.run(PidCleanRequest(
            PidCleanScope.chapter,
            "01"
        ));

        assert(
            report.status == PidCleanStatus.refused,
            "CLEAN-09 missing monitor"
        );
        assert(
            report.diagnostic.canFind("monitor is missing"),
            "CLEAN-09 diagnostic"
        );
        assert(equal(snapshot(fixture.root), before), "CLEAN-09 missing");
    }

    foreach (activity; [PidCleanActivity.active, PidCleanActivity.unknown])
    {
        auto fixture = Fixture.create();
        scope (exit) fixture.dispose();
        retainOnlyOutputs(fixture, fixture.firstOriginal);
        auto command = fixture.command();
        command.inspectActivity =
            (string) => activity;
        const before = snapshot(fixture.root);

        const report = command.run(PidCleanRequest(
            PidCleanScope.chapter,
            "01"
        ));

        assert(report.status == PidCleanStatus.refused, "CLEAN-09");
        assert(equal(snapshot(fixture.root), before), "CLEAN-09");
    }
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const request = PidCleanRequest(PidCleanScope.chapter, "01");

    const first = fixture.command().run(request);
    const after = snapshot(fixture.root);
    const second = fixture.command().run(request);

    assert(first.status == PidCleanStatus.cleaned, "CLEAN-10 first");
    assert(
        second.status == PidCleanStatus.nothingToClean,
        "CLEAN-10 second"
    );
    assert(second.recoveredBytes == 0, "CLEAN-10 bytes");
    assert(equal(snapshot(fixture.root), after), "CLEAN-10 harmless");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    retainOnlyOutputs(fixture, fixture.firstOriginal);
    auto command = fixture.command();
    command.failDeletion =
        (string path) => path == fixture.firstOriginal.objectFile;
    const successfulBytes = getSize(fixture.firstOriginal.executable);

    const report = command.run(PidCleanRequest(
        PidCleanScope.chapter,
        "01"
    ));

    assert(report.status == PidCleanStatus.failed, "CLEAN-11");
    assert(report.recoveredBytes == successfulBytes, "CLEAN-11 bytes");
    assert(!exists(fixture.firstOriginal.executable), "CLEAN-11 success");
    assert(exists(fixture.firstOriginal.objectFile), "CLEAN-11 failure");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const request = PidCleanRequest(PidCleanScope.chapter, "01");
    const first = fixture.command().run(request);
    assert(first.status == PidCleanStatus.cleaned, "CLEAN-12 setup");
    const before = snapshot(fixture.root);

    const report = fixture.command().run(request);

    assert(report.status == PidCleanStatus.nothingToClean, "CLEAN-12");
    assert(report.recoveredBytes == 0, "CLEAN-12 bytes");
    assert(equal(snapshot(fixture.root), before), "CLEAN-12 preservation");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    retainOnlyOutputs(fixture, fixture.firstOriginal);
    const skipped = buildPath(
        fixture.firstOriginal.path,
        "developer-copy.exe"
    );
    write(skipped, "skipped authored output\n");
    auto command = fixture.command();
    command.failDeletion =
        (string path) => path == fixture.firstOriginal.objectFile;
    const expectedRecovered = getSize(fixture.firstOriginal.executable);

    const report = command.run(PidCleanRequest(
        PidCleanScope.chapter,
        "01"
    ));

    assert(report.status == PidCleanStatus.failed, "CLEAN-13");
    assert(report.recoveredBytes == expectedRecovered, "CLEAN-13 bytes");
    assert(exists(fixture.firstOriginal.objectFile), "CLEAN-13 failed");
    assert(exists(skipped), "CLEAN-13 skipped");
    assert(
        report.recoveredBytes !=
            expectedRecovered +
                getSize(fixture.firstOriginal.objectFile) +
                getSize(skipped),
        "CLEAN-13"
    );
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const repositorySentinel = buildPath(
        fixture.repositoryRoot,
        "production-fallback-sentinel"
    );
    write(repositorySentinel, "injected repository only\n");
    const expected =
        outputBytes(fixture.firstOriginal) +
        outputBytes(fixture.secondOriginal) +
        outputBytes(fixture.firstSavedVariant) +
        outputBytes(fixture.secondSavedVariant);
    const customRoot = buildPath(
        fixture.developerRoot,
        "custom",
        customLesson
    );
    const customBefore = snapshot(customRoot);
    auto command = fixture.command();
    const before = snapshot(fixture.root);

    const report = command.run(PidCleanRequest(
        PidCleanScope.allChapters,
        ""
    ));

    assert(report.status == PidCleanStatus.cleaned, "CLEAN-14 status");
    assert(report.recoveredBytes == expected, "CLEAN-14 bytes");
    assertOutputsRemoved(fixture.firstOriginal);
    assertOutputsRemoved(fixture.secondOriginal);
    assertOutputsRemoved(fixture.firstSavedVariant);
    assertOutputsRemoved(fixture.secondSavedVariant);
    assertOutputsExist(fixture.customOriginal);
    assertOutputsExist(fixture.customVariant);
    assert(equal(snapshot(customRoot), customBefore), "CLEAN-14 My Learning");
    assert(
        exists(repositorySentinel),
        "CLEAN-14 injected-root preservation"
    );
    assert(snapshot(fixture.root) != before, "CLEAN-14 injected roots used");
}

void main()
{
}
