module settings_cli_compatibility_test;

import pid.cli :
    PidCliContext,
    PidCliOutput,
    runPidInitEntry;
import pid.common.state : PidPaths;
import pid.init :
    PidInitCommand,
    SettingsCandidateIo,
    SettingsPublicationIo,
    SettingsRecoveryIo,
    SettingsRecoveryOutcome,
    SettingsRecoveryReport;
import std.algorithm : any, canFind, endsWith, equal, sort, startsWith;
import std.conv : to;
import std.file :
    SpanMode,
    dirEntries,
    exists,
    mkdirRecurse,
    read,
    remove,
    rename,
    rmdirRecurse,
    symlink,
    tempDir,
    timeLastModified,
    write;
import std.json : JSONType, JSONValue, parseJSON;
import std.path : buildPath, relativePath;
import std.regex : matchFirst, regex;
import std.string : indexOf, replace;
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
            "pid-settings-compatibility-" ~ randomUUID().toString()
        );
        return Fixture.createAt(root);
    }

    static Fixture createAt(string root)
    {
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
        SettingsPublicationIo publicationIo,
        SettingsRecoveryIo recoveryIo,
        void delegate(SettingsRecoveryReport) recoveryObserver = null
    )
    {
        auto result = PidInitCommand(
            PidPaths(root, devRoot, settingsFile),
            null
        );
        result.settingsCandidateIo = candidateIo;
        result.settingsPublicationIo = publicationIo;
        result.settingsRecoveryIo = recoveryIo;
        result.settingsRecoveryObserver = recoveryObserver;
        return result;
    }

    PidCliOutput run(
        string[] arguments = [],
        SettingsCandidateIo candidateIo = SettingsCandidateIo.init,
        SettingsPublicationIo publicationIo = SettingsPublicationIo.init,
        SettingsRecoveryIo recoveryIo = SettingsRecoveryIo.init,
        void delegate(SettingsRecoveryReport) recoveryObserver = null
    )
    {
        auto context = PidCliContext(root, devRoot, settingsFile);
        auto selectedCandidateIo = candidateIo;
        if (selectedCandidateIo.candidatePath is null)
        {
            selectedCandidateIo = this.candidateIo();
        }
        return runPidInitEntry(
            arguments,
            () => context,
            (PidCliContext resolved) => this.command(
                selectedCandidateIo,
                publicationIo,
                recoveryIo,
                recoveryObserver
            )
        );
    }
}

private const(ubyte)[] readBytes(string path)
{
    return cast(const(ubyte)[]) read(path);
}

private string[] filesystemSnapshot(string root)
{
    string[] result;
    foreach (entry; dirEntries(root, SpanMode.depth, false))
    {
        const relative = relativePath(entry.name, root);
        const stamp = to!string(timeLastModified(entry.name));
        if (entry.isDir)
        {
            result ~= "D " ~ relative ~ " " ~ stamp;
        }
        else if (entry.isFile)
        {
            result ~= "F " ~ relative ~ " " ~ stamp ~ " " ~
                cast(string) read(entry.name);
        }
        else
        {
            result ~= "O " ~ relative ~ " " ~ stamp;
        }
    }
    sort(result);
    return result;
}

private string[] transactionArtifacts(string settingsDirectory)
{
    string[] result;
    if (!exists(settingsDirectory))
    {
        return result;
    }
    foreach (entry; dirEntries(
        settingsDirectory,
        SpanMode.shallow,
        false
    ))
    {
        if (entry.name.endsWith(".candidate") ||
            entry.name.endsWith(".ownership.json"))
        {
            result ~= entry.name;
        }
    }
    sort(result);
    return result;
}

private string[] recoveryStateSnapshot(string root)
{
    string[] result;
    foreach (entry; dirEntries(root, SpanMode.depth, false))
    {
        auto relative = relativePath(entry.name, root);
        auto content = "";
        if (entry.isFile)
        {
            content = cast(string) read(entry.name);
        }
        string normalizedRelative;
        string normalizedContent;
        const bool normalized = normalizeRecoveryTransactionArtifact(
            root,
            relative,
            content,
            normalizedRelative,
            normalizedContent
        );
        if (normalized)
        {
            relative = normalizedRelative;
            content = normalizedContent;
        }
        if (entry.isDir)
        {
            result ~= "D " ~ relative;
        }
        else if (entry.isFile)
        {
            result ~= "F " ~ relative ~ " " ~ content;
        }
        else
        {
            result ~= "O " ~ relative;
        }
    }
    sort(result);
    return result;
}

private bool normalizeRecoveryTransactionArtifact(
    string root,
    string relative,
    string content,
    out string normalizedRelative,
    out string normalizedContent
)
{
    normalizedRelative = relative;
    normalizedContent = content;
    const transactionArtifact = regex(
        "^config/PiD/pid-init-" ~
        "([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-" ~
        "[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-" ~
        "[0-9a-fA-F]{12})" ~
        "\\.candidate(\\.ownership\\.json)?$"
    );
    const matched = matchFirst(relative, transactionArtifact);
    if (matched.empty)
    {
        return false;
    }

    const string transactionUuid = matched[1];
    const bool isOwnershipSidecar = matched[2].length != 0;
    const string transactionIdentity = "pid-init-" ~ transactionUuid;
    const string candidateRelative = buildPath(
        "config",
        "PiD",
        transactionIdentity ~ ".candidate"
    );
    const string ownershipPath = buildPath(
        root,
        candidateRelative ~ ".ownership.json"
    );
    string ownershipContent;
    if (isOwnershipSidecar)
    {
        ownershipContent = content;
    }
    else
    {
        if (!exists(ownershipPath))
        {
            return false;
        }
        ownershipContent = cast(string) read(ownershipPath);
    }

    string normalizedOwnership;
    if (!normalizeOwnershipMetadata(
            root,
            transactionIdentity,
            ownershipContent,
            normalizedOwnership))
    {
        return false;
    }
    normalizedRelative = isOwnershipSidecar
        ? buildPath(
            "config",
            "PiD",
            "pid-init-<transaction-uuid>.candidate.ownership.json"
        )
        : buildPath(
            "config",
            "PiD",
            "pid-init-<transaction-uuid>.candidate"
        );
    normalizedContent = isOwnershipSidecar ? normalizedOwnership : content;
    return true;
}

private bool normalizeOwnershipMetadata(
    string root,
    string transactionIdentity,
    string content,
    out string normalized
)
{
    normalized = content;
    try
    {
        auto parsed = parseJSON(content);
        if (!hasUniqueTopLevelJsonKeys(content))
        {
            return false;
        }
        if (parsed.type != JSONType.object ||
            parsed.object.length != 8 ||
            !("version" in parsed.object) ||
            !("candidatePath" in parsed.object) ||
            !("settingsDirectory" in parsed.object) ||
            !("transactionIdentity" in parsed.object) ||
            !("expectedContents" in parsed.object) ||
            !("state" in parsed.object) ||
            !("candidateDevice" in parsed.object) ||
            !("candidateInode" in parsed.object) ||
            parsed.object["version"].type != JSONType.integer ||
            parsed.object["version"].integer != 1)
        {
            return false;
        }
        const string settingsDirectory = buildPath(root, "config", "PiD");
        const string candidatePath = buildPath(
            settingsDirectory,
            transactionIdentity ~ ".candidate"
        );
        const string expectedContents =
            parsed.object["expectedContents"].str;
        const string state = parsed.object["state"].str;
        const string candidateDevice =
            parsed.object["candidateDevice"].str;
        const string candidateInode =
            parsed.object["candidateInode"].str;
        if (parsed.object["candidatePath"].str != candidatePath ||
            parsed.object["settingsDirectory"].str != settingsDirectory ||
            parsed.object["transactionIdentity"].str != transactionIdentity ||
            parseJSON(expectedContents).type != JSONType.object ||
            (state != "preparing" &&
                state != "writing" &&
                state != "prepared" &&
                state != "durable") ||
            ((candidateDevice.length == 0) !=
                (candidateInode.length == 0)) ||
            (state != "preparing" && candidateDevice.length == 0))
        {
            return false;
        }
        size_t transactionStart;
        size_t transactionEnd;
        size_t candidateStart;
        size_t candidateEnd;
        if (!findJsonStringValueSpan(
                content,
                "transactionIdentity",
                transactionIdentity,
                transactionStart,
                transactionEnd) ||
            !findJsonStringValueSpan(
                content,
                "candidatePath",
                candidatePath,
                candidateStart,
                candidateEnd))
        {
            return false;
        }
        const string transactionUuid =
            transactionIdentity["pid-init-".length .. $];
        const string transactionRaw =
            content[transactionStart .. transactionEnd];
        const string candidateRaw =
            content[candidateStart .. candidateEnd];
        const ptrdiff_t transactionUuidOffset =
            transactionRaw.indexOf(transactionUuid);
        const ptrdiff_t candidateUuidOffset =
            candidateRaw.indexOf(transactionUuid);
        if (transactionUuidOffset < 0 ||
            candidateUuidOffset < 0 ||
            transactionRaw.indexOf(
                transactionUuid,
                transactionUuidOffset + 1
            ) >= 0 ||
            candidateRaw.indexOf(
                transactionUuid,
                candidateUuidOffset + 1
            ) >= 0)
        {
            return false;
        }
        const size_t transactionUuidStart =
            transactionStart + cast(size_t) transactionUuidOffset;
        const size_t candidateUuidStart =
            candidateStart + cast(size_t) candidateUuidOffset;
        const Replacement[] replacements = [
            Replacement(
                transactionUuidStart,
                transactionUuidStart + transactionUuid.length,
                "<transaction-uuid>"
            ),
            Replacement(
                candidateUuidStart,
                candidateUuidStart + transactionUuid.length,
                "<transaction-uuid>"
            )
        ];
        normalized = replaceByteSpans(content, replacements);
        return normalized.length != content.length ||
            normalized != content;
    }
    catch (Exception)
    {
        return false;
    }
}

private struct Replacement
{
    size_t start;
    size_t end;
    string value;
}

private bool hasUniqueTopLevelJsonKeys(string content)
{
    string[] seen;
    size_t index;
    int depth;
    while (index < content.length)
    {
        if (content[index] == '{' ||
            content[index] == '[')
        {
            depth++;
            index++;
            continue;
        }
        if (content[index] == '}' ||
            content[index] == ']')
        {
            depth--;
            if (depth < 0)
            {
                return false;
            }
            index++;
            continue;
        }
        if (content[index] != '"')
        {
            index++;
            continue;
        }

        const size_t tokenStart = index;
        size_t tokenEnd;
        if (!scanJsonString(content, tokenStart, tokenEnd))
        {
            return false;
        }
        if (depth == 1)
        {
            size_t separator = tokenEnd;
            while (separator < content.length &&
                isJsonWhitespace(content[separator]))
            {
                separator++;
            }
            if (separator < content.length &&
                content[separator] == ':')
            {
                const JSONValue decoded = parseJSON(
                    content[tokenStart .. tokenEnd]
                );
                if (decoded.type != JSONType.string ||
                    seen.canFind(decoded.str))
                {
                    return false;
                }
                seen ~= decoded.str;
            }
        }
        index = tokenEnd;
    }
    return depth == 0;
}

private bool findJsonStringValueSpan(
    string content,
    string expectedKey,
    string expectedValue,
    out size_t start,
    out size_t end
)
{
    size_t index;
    int depth;
    bool found;
    while (index < content.length)
    {
        if (content[index] == '{' ||
            content[index] == '[')
        {
            depth++;
            index++;
            continue;
        }
        if (content[index] == '}' ||
            content[index] == ']')
        {
            depth--;
            index++;
            continue;
        }
        if (content[index] != '"')
        {
            index++;
            continue;
        }

        const size_t tokenStart = index;
        size_t tokenEnd;
        if (!scanJsonString(content, tokenStart, tokenEnd))
        {
            return false;
        }
        if (depth == 1)
        {
            size_t separator = tokenEnd;
            while (separator < content.length &&
                isJsonWhitespace(content[separator]))
            {
                separator++;
            }
            if (separator < content.length &&
                content[separator] == ':')
            {
                const JSONValue key = parseJSON(
                    content[tokenStart .. tokenEnd]
                );
                if (key.type == JSONType.string &&
                    key.str == expectedKey)
                {
                    size_t valueStart = separator + 1;
                    while (valueStart < content.length &&
                        isJsonWhitespace(content[valueStart]))
                    {
                        valueStart++;
                    }
                    if (valueStart >= content.length ||
                        content[valueStart] != '"' ||
                        !scanJsonString(content, valueStart, tokenEnd))
                    {
                        return false;
                    }
                    const JSONValue value = parseJSON(
                        content[valueStart .. tokenEnd]
                    );
                    if (found ||
                        value.type != JSONType.string ||
                        value.str != expectedValue)
                    {
                        return false;
                    }
                    start = valueStart + 1;
                    end = tokenEnd - 1;
                    found = true;
                }
            }
        }
        index = tokenEnd;
    }
    return found;
}

private bool scanJsonString(
    string content,
    size_t start,
    out size_t end
)
{
    if (start >= content.length || content[start] != '"')
    {
        return false;
    }
    bool escaped;
    for (size_t index = start + 1; index < content.length; index++)
    {
        const char current = content[index];
        if (escaped)
        {
            escaped = false;
        }
        else if (current == '\\')
        {
            escaped = true;
        }
        else if (current == '"')
        {
            end = index + 1;
            return true;
        }
        else if (current < 0x20)
        {
            return false;
        }
    }
    return false;
}

private bool isJsonWhitespace(char value)
{
    return value == ' ' ||
        value == '\t' ||
        value == '\r' ||
        value == '\n';
}

private string replaceByteSpans(
    string content,
    const Replacement[] replacements
)
{
    auto ordered = replacements.dup;
    sort!((left, right) => left.start < right.start)(ordered);
    string result;
    size_t copied;
    foreach (replacement; ordered)
    {
        if (replacement.start < copied ||
            replacement.start > replacement.end ||
            replacement.end > content.length)
        {
            return content;
        }
        result ~= content[copied .. replacement.start];
        result ~= replacement.value;
        copied = replacement.end;
    }
    result ~= content[copied .. $];
    return result;
}

private string compatibilityOwnershipJson(
    string root,
    string transactionIdentity,
    bool reversedKeys = false,
    bool spaced = false,
    bool escapedExpectedContents = false
)
{
    const settingsDirectory = buildPath(root, "config", "PiD");
    const expectedContents =
        "{\"selectedChapter\":\"01\",\"pidTheme\":\"sun\"," ~
        "\"showOriginalEditingReminder\":true," ~
        "\"customLessonSort\":\"name\",\"customProjectSort\":\"name\"}\n";
    auto encodedExpectedContents =
        JSONValue(expectedContents).toString();
    if (escapedExpectedContents)
    {
        encodedExpectedContents = encodedExpectedContents.replace(
            "selectedChapter",
            `\u0073electedChapter`
        );
    }
    const fields = [
        JSONField(
            "version",
            "1"
        ),
        JSONField(
            "candidatePath",
            JSONValue(
                buildPath(
                    settingsDirectory,
                    transactionIdentity ~ ".candidate"
                )
            ).toString()
        ),
        JSONField(
            "settingsDirectory",
            JSONValue(settingsDirectory).toString()
        ),
        JSONField(
            "transactionIdentity",
            JSONValue(transactionIdentity).toString()
        ),
        JSONField(
            "expectedContents",
            encodedExpectedContents
        ),
        JSONField(
            "state",
            JSONValue("durable").toString()
        ),
        JSONField(
            "candidateDevice",
            JSONValue("123").toString()
        ),
        JSONField(
            "candidateInode",
            JSONValue("456").toString()
        )
    ];
    const separator = spaced ? " : " : ":";
    const comma = spaced ? ",\n  " : ",";
    string content = spaced ? "{\n  " : "{";
    if (reversedKeys)
    {
        foreach (index; 0 .. fields.length)
        {
            const field = fields[$ - 1 - index];
            if (index != 0)
            {
                content ~= comma;
            }
            content ~= JSONValue(field.name).toString() ~
                separator ~ field.value;
        }
    }
    else
    {
        foreach (index, field; fields)
        {
            if (index != 0)
            {
                content ~= comma;
            }
            content ~= JSONValue(field.name).toString() ~
                separator ~ field.value;
        }
    }
    content ~= spaced ? "\n}\n" : "}\n";
    return content;
}

private struct JSONField
{
    string name;
    string value;
}

private string duplicateTopLevelField(
    string content,
    string key,
    string value
)
{
    return duplicateRawTopLevelField(
        content,
        JSONValue(key).toString(),
        value
    );
}

private string duplicateRawTopLevelField(
    string content,
    string encodedKey,
    string value
)
{
    const string suffix = "}\n";
    assert(content.endsWith(suffix), "DUP fixture");
    return content[0 .. $ - suffix.length] ~
        "," ~ encodedKey ~ ":" ~ value ~ suffix;
}

private void assertFactoryFresh(string settingsFile, string id)
{
    const settings = parseJSON(cast(string) read(settingsFile));
    assert(settings.type == JSONType.object, id);
    assert(settings.object.length == 5, id);
    assert(settings["selectedChapter"].str == "01", id);
    assert(settings["pidTheme"].str == "sun", id);
    assert(
        settings["showOriginalEditingReminder"].type == JSONType.true_,
        id
    );
    assert(settings["customLessonSort"].str == "name", id);
    assert(settings["customProjectSort"].str == "name", id);
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const before = filesystemSnapshot(fixture.root);

    const output = fixture.run(["--help"]);

    assert(output.exitCode == 0, "COMP-01");
    assert(output.stdoutText.canFind(
        "Usage: pid-init [--preview|--help]"
    ), "COMP-01");
    assert(equal(filesystemSnapshot(fixture.root), before), "COMP-01");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();

    const output = fixture.run();

    assert(output.exitCode == 0, "COMP-02");
    assert(exists(fixture.devRoot), "COMP-02");
    assert(exists(fixture.settingsDirectory), "COMP-02");
    assert(exists(fixture.settingsFile), "COMP-02");
    assertFactoryFresh(fixture.settingsFile, "COMP-02");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const developerFile = buildPath(
        fixture.devRoot,
        ".pid-variants",
        "lesson",
        "stable",
        "data.bin"
    );
    mkdirRecurse(buildPath(
        fixture.devRoot,
        ".pid-variants",
        "lesson",
        "stable"
    ));
    write(developerFile, cast(const(ubyte)[]) [0, 1, 2, 254, 255]);

    const first = fixture.run();
    assert(first.exitCode == 0, "COMP-03");
    const settingsBytes = readBytes(fixture.settingsFile);
    const settingsStamp = timeLastModified(fixture.settingsFile);
    const developerBytes = readBytes(developerFile);
    const artifacts = transactionArtifacts(fixture.settingsDirectory);

    const second = fixture.run();

    assert(second.exitCode == 0, "COMP-03");
    assert(equal(readBytes(fixture.settingsFile), settingsBytes), "COMP-03");
    assert(
        timeLastModified(fixture.settingsFile) == settingsStamp,
        "COMP-03"
    );
    assert(equal(readBytes(developerFile), developerBytes), "COMP-03");
    assert(
        equal(
            transactionArtifacts(fixture.settingsDirectory),
            artifacts
        ),
        "COMP-03"
    );
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    mkdirRecurse(fixture.devRoot);
    mkdirRecurse(fixture.settingsDirectory);
    const customized =
        "{\"selectedChapter\":\"19\",\"pidTheme\":\"Moon\"," ~
        "\"showOriginalEditingReminder\":false," ~
        "\"customLessonSort\":\"mostRecent\"," ~
        "\"customProjectSort\":\"oldestFirst\"}\n";
    write(fixture.settingsFile, customized);
    const originalStamp = timeLastModified(fixture.settingsFile);

    const output = fixture.run();

    assert(output.exitCode == 0, "COMP-04");
    assert(
        cast(string) read(fixture.settingsFile) == customized,
        "COMP-04"
    );
    assert(
        timeLastModified(fixture.settingsFile) == originalStamp,
        "COMP-04"
    );
    const preferences = parseJSON(cast(string) read(fixture.settingsFile));
    assert(preferences["pidTheme"].str == "Moon", "COMP-04");
    assert(preferences["customLessonSort"].str == "mostRecent", "COMP-04");
    assert(preferences["customProjectSort"].str == "oldestFirst", "COMP-04");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    auto candidateIo = fixture.candidateIo();
    candidateIo.candidatePath = (string directory, string identity) {
        throw new Exception("preview prepared a candidate");
    };
    auto publicationIo = SettingsPublicationIo.init;
    publicationIo.beforePublish = (string destination) {
        throw new Exception("preview published Settings");
    };
    auto recoveryIo = SettingsRecoveryIo.init;
    recoveryIo.cleanup = (string artifact) {
        throw new Exception("preview ran recovery");
    };
    int recoveryCalls;
    const before = filesystemSnapshot(fixture.root);

    const output = fixture.run(
        ["--preview"],
        candidateIo,
        publicationIo,
        recoveryIo,
        (SettingsRecoveryReport report) {
            recoveryCalls++;
        }
    );

    assert(output.exitCode == 0, "COMP-05");
    assert(recoveryCalls == 0, "COMP-05");
    assert(equal(filesystemSnapshot(fixture.root), before), "COMP-05");
    assert(transactionArtifacts(fixture.settingsDirectory).length == 0,
        "COMP-05");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    auto invalidArguments = [
        ["--unknown"],
        ["--help", "--unknown"],
        ["--preview", "--preview"],
        ["--Preview"]
    ];

    foreach (arguments; invalidArguments)
    {
        const before = filesystemSnapshot(fixture.root);
        const output = fixture.run(arguments);
        assert(output.exitCode == 2, "COMP-06");
        assert(output.stderrText.canFind("Usage error"), "COMP-06");
        assert(equal(filesystemSnapshot(fixture.root), before), "COMP-06");
    }
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    mkdirRecurse(buildPath(fixture.root, "config"));
    const external = buildPath(fixture.root, "external-settings");
    mkdirRecurse(external);
    const externalEvidence = buildPath(external, "evidence.txt");
    write(externalEvidence, "external target must be preserved\n");
    symlink(external, fixture.settingsDirectory);
    const externalBefore = filesystemSnapshot(external);

    const output = fixture.run();

    assert(output.exitCode == 1, "COMP-07");
    assert(output.stderrText.canFind("BLOCKED"), "COMP-07");
    assert(equal(filesystemSnapshot(external), externalBefore), "COMP-07");
    assert(
        exists(buildPath(external, "settings.json")) == false,
        "COMP-07"
    );
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    const developerFiles = [
        buildPath(
            fixture.devRoot,
            ".pid-variants",
            "lesson",
            "stable",
            ".pid-project.json"
        ),
        buildPath(
            fixture.devRoot,
            ".pid-variants",
            "lesson",
            "stable",
            "src",
            "app.d"
        )
    ];
    mkdirRecurse(buildPath(
        fixture.devRoot,
        ".pid-variants",
        "lesson",
        "stable",
        "src"
    ));
    const firstBytes = "{\"id\":\"stable\",\"kind\":\"saved\"}\n";
    const secondBytes = cast(const(ubyte)[]) [0, 1, 2, 253, 254, 255];
    write(developerFiles[0], firstBytes);
    write(developerFiles[1], secondBytes);

    const output = fixture.run();

    assert(output.exitCode == 0, "COMP-08");
    assert(cast(string) read(developerFiles[0]) == firstBytes, "COMP-08");
    assert(equal(readBytes(developerFiles[1]), secondBytes), "COMP-08");
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();

    const first = fixture.run();
    assert(first.exitCode == 0, "COMP-09");
    assert(exists(fixture.settingsFile), "COMP-09");
    const firstArtifacts = transactionArtifacts(fixture.settingsDirectory);
    size_t authoritativeCount;
    foreach (entry; dirEntries(
        fixture.root,
        SpanMode.depth,
        false
    ))
    {
        if (entry.isFile &&
            entry.name.endsWith("settings.json"))
        {
            authoritativeCount++;
        }
    }

    const second = fixture.run();

    assert(second.exitCode == 0, "COMP-09");
    size_t repeatedAuthoritativeCount;
    foreach (entry; dirEntries(
        fixture.root,
        SpanMode.depth,
        false
    ))
    {
        if (entry.isFile &&
            entry.name.endsWith("settings.json"))
        {
            repeatedAuthoritativeCount++;
        }
    }
    assert(authoritativeCount == 1, "COMP-09");
    assert(repeatedAuthoritativeCount == 1, "COMP-09");
    assert(exists(fixture.settingsFile), "COMP-09");
    assert(
        equal(
            transactionArtifacts(fixture.settingsDirectory),
            firstArtifacts
        ),
        "COMP-09"
    );
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();

    const fresh = fixture.run();
    const repeated = fixture.run();

    assert(fresh.exitCode == 0, "COMP-10");
    assert(
        fresh.stdoutText.canFind("Initialization complete"),
        "COMP-10"
    );
    assert(repeated.exitCode == 0, "COMP-10");
    assert(
        repeated.stdoutText ==
            "Initialization complete. No changes needed.\n",
        "COMP-10"
    );
}

unittest
{
    auto fixture = Fixture.create();
    scope (exit) fixture.dispose();
    auto preparationIo = fixture.candidateIo();
    preparationIo.flush = (string path) {
        throw new Exception("primary preparation failure");
    };
    auto recoveryIo = SettingsRecoveryIo.init;
    recoveryIo.cleanup = (string artifact) {
        throw new Exception("separate cleanup failure");
    };
    SettingsRecoveryReport preparationReport;

    const preparationOutput = fixture.run(
        [],
        preparationIo,
        SettingsPublicationIo.init,
        recoveryIo,
        (SettingsRecoveryReport report) {
            preparationReport = report;
        }
    );

    assert(preparationOutput.exitCode != 0, "COMP-11");
    assert(
        preparationOutput.stderrText.canFind(
            "primary preparation failure"
        ),
        "COMP-11"
    );
    assert(
        preparationOutput.stderrText.canFind(
            "separate cleanup failure"
        ),
        "COMP-11"
    );
    assert(
        preparationReport.outcome ==
            SettingsRecoveryOutcome.NOT_PUBLISHED,
        "COMP-11"
    );
    assert(preparationReport.cleanupError.length != 0, "COMP-11");
    assert(!exists(fixture.settingsFile), "COMP-11");

    auto other = Fixture.create();
    scope (exit) other.dispose();
    auto publicationIo = SettingsPublicationIo.init;
    publicationIo.beforePublish = (string destination) {
        throw new Exception("primary publication failure");
    };
    SettingsRecoveryReport publicationReport;
    const publicationOutput = other.run(
        [],
        other.candidateIo(),
        publicationIo,
        SettingsRecoveryIo.init,
        (SettingsRecoveryReport report) {
            publicationReport = report;
        }
    );

    assert(publicationOutput.exitCode != 0, "COMP-11");
    assert(
        publicationOutput.stderrText.canFind(
            "primary publication failure"
        ),
        "COMP-11"
    );
    assert(
        publicationReport.outcome ==
            SettingsRecoveryOutcome.NOT_PUBLISHED,
        "COMP-11"
    );
    assert(!exists(other.settingsFile), "COMP-11");
}

unittest
{
    const sharedRoot = buildPath(
        tempDir(),
        "pid-settings-compatibility-recovery-" ~ randomUUID().toString()
    );
    auto firstFixture = Fixture.createAt(sharedRoot);

    string[] runRecoveryOnce(Fixture fixture)
    {
        const unrelated = buildPath(fixture.root, "config", "unrelated.txt");
        const abandoned = buildPath(
            fixture.settingsDirectory,
            "abandoned.candidate"
        );
        mkdirRecurse(buildPath(fixture.root, "config"));
        write(unrelated, "unrelated recovery evidence\n");
        mkdirRecurse(fixture.settingsDirectory);
        write(abandoned, "not owned and must never be published\n");
        auto publicationIo = SettingsPublicationIo.init;
        publicationIo.synchronize = () {
            throw new Exception(
                "equivalent post-publication recovery failure"
            );
        };
        SettingsRecoveryReport observed;
        const output = fixture.run(
            [],
            fixture.candidateIo(),
            publicationIo,
            SettingsRecoveryIo.init,
            (SettingsRecoveryReport report) {
                observed = report;
            }
        );
        assert(output.exitCode != 0, "COMP-12");
        assert(exists(fixture.settingsFile), "COMP-12");
        assert(
            observed.outcome ==
                SettingsRecoveryOutcome.INDETERMINATE_DURABILITY,
            "COMP-12"
        );
        assert(
            cast(string) read(unrelated) ==
                "unrelated recovery evidence\n",
            "COMP-12"
        );
        assert(
            cast(string) read(abandoned) ==
                "not owned and must never be published\n",
            "COMP-12"
        );
        return recoveryStateSnapshot(fixture.root);
    }

    const first = runRecoveryOnce(firstFixture);
    const firstSettings = readBytes(firstFixture.settingsFile);
    const firstArtifactCount =
        transactionArtifacts(firstFixture.settingsDirectory).length;
    firstFixture.dispose();

    auto secondFixture = Fixture.createAt(sharedRoot);
    scope (exit) secondFixture.dispose();
    const second = runRecoveryOnce(secondFixture);

    assert(equal(first, second), "COMP-12");
    assert(
        first.any!(entry =>
            entry.startsWith("F config/PiD/settings.json ")),
        "COMP-12"
    );
    assert(
        second.any!(entry =>
            entry.startsWith("F config/PiD/settings.json ")),
        "COMP-12"
    );
    assert(
        firstArtifactCount ==
            transactionArtifacts(secondFixture.settingsDirectory).length,
        "COMP-12"
    );
    assert(
        equal(
            firstSettings,
            readBytes(secondFixture.settingsFile)
        ),
        "COMP-12"
    );

    auto probe = Fixture.create();
    scope (exit) probe.dispose();
    const unrelatedUuidA =
        "11111111-1111-1111-1111-111111111111";
    const unrelatedUuidB =
        "22222222-2222-2222-2222-222222222222";
    const unrelatedPathA = buildPath(
        probe.root,
        "unrelated-" ~ unrelatedUuidA ~ ".txt"
    );
    const unrelatedPathB = buildPath(
        probe.root,
        "unrelated-" ~ unrelatedUuidB ~ ".txt"
    );
    write(unrelatedPathA, "same bytes\n");
    const unrelatedNameA = recoveryStateSnapshot(probe.root);
    rename(unrelatedPathA, unrelatedPathB);
    const unrelatedNameB = recoveryStateSnapshot(probe.root);
    assert(!equal(unrelatedNameA, unrelatedNameB), "COMP-12");

    write(unrelatedPathB, "content " ~ unrelatedUuidA ~ "\n");
    const unrelatedContentA = recoveryStateSnapshot(probe.root);
    write(unrelatedPathB, "content " ~ unrelatedUuidB ~ "\n");
    const unrelatedContentB = recoveryStateSnapshot(probe.root);
    assert(!equal(unrelatedContentA, unrelatedContentB), "COMP-12");

    const extraPath = buildPath(probe.root, "added.txt");
    const beforeAddition = recoveryStateSnapshot(probe.root);
    write(extraPath, "added\n");
    const afterAddition = recoveryStateSnapshot(probe.root);
    assert(!equal(beforeAddition, afterAddition), "COMP-12");
    remove(extraPath);
    assert(equal(
        recoveryStateSnapshot(probe.root),
        beforeAddition
    ), "COMP-12");

    const removedSnapshot = recoveryStateSnapshot(probe.root);
    remove(unrelatedPathB);
    assert(!equal(
        recoveryStateSnapshot(probe.root),
        removedSnapshot
    ), "COMP-12");
    write(unrelatedPathB, "replacement bytes\n");
    const replacedSnapshot = recoveryStateSnapshot(probe.root);
    write(unrelatedPathB, "different replacement bytes\n");
    assert(!equal(
        recoveryStateSnapshot(probe.root),
        replacedSnapshot
    ), "COMP-12");

    mkdirRecurse(probe.settingsDirectory);
    const unknownCandidateA = buildPath(
        probe.settingsDirectory,
        "pid-init-" ~ unrelatedUuidA ~ ".candidate"
    );
    const unknownCandidateB = buildPath(
        probe.settingsDirectory,
        "pid-init-" ~ unrelatedUuidB ~ ".candidate"
    );
    write(unknownCandidateA, "unknown candidate evidence\n");
    const unknownCandidateSnapshotA =
        recoveryStateSnapshot(probe.root);
    rename(unknownCandidateA, unknownCandidateB);
    const unknownCandidateSnapshotB =
        recoveryStateSnapshot(probe.root);
    assert(
        !equal(unknownCandidateSnapshotA, unknownCandidateSnapshotB),
        "COMP-12"
    );

    const malformedA = buildPath(
        probe.settingsDirectory,
        "pid-init-" ~ unrelatedUuidA ~
        ".candidate.ownership.json"
    );
    const malformedB = buildPath(
        probe.settingsDirectory,
        "pid-init-" ~ unrelatedUuidB ~
        ".candidate.ownership.json"
    );
    write(
        malformedA,
        "{\"transactionIdentity\":\"pid-init-" ~
        unrelatedUuidA ~
        "\",\"candidatePath\":\"broken\""
    );
    const malformedSnapshotA = recoveryStateSnapshot(probe.root);
    rename(malformedA, malformedB);
    write(
        malformedB,
        "{\"transactionIdentity\":\"pid-init-" ~
        unrelatedUuidB ~
        "\",\"candidatePath\":\"broken\""
    );
    const malformedSnapshotB = recoveryStateSnapshot(probe.root);
    assert(!equal(malformedSnapshotA, malformedSnapshotB), "COMP-12");

    const transactionA = "pid-init-" ~ unrelatedUuidA;
    const transactionB = "pid-init-" ~ unrelatedUuidB;
    const compactA = compatibilityOwnershipJson(probe.root, transactionA);
    const compactB = compatibilityOwnershipJson(probe.root, transactionB);
    string normalizedA;
    string normalizedB;
    assert(normalizeOwnershipMetadata(
        probe.root,
        transactionA,
        compactA,
        normalizedA
    ), "COMP-12");
    assert(normalizeOwnershipMetadata(
        probe.root,
        transactionB,
        compactB,
        normalizedB
    ), "COMP-12");
    assert(normalizedA == normalizedB, "COMP-12");

    const spacedA = compatibilityOwnershipJson(
        probe.root,
        transactionA,
        false,
        true,
        false
    );
    string normalizedSpaced;
    assert(normalizeOwnershipMetadata(
        probe.root,
        transactionA,
        spacedA,
        normalizedSpaced
    ), "COMP-12");
    assert(normalizedSpaced != normalizedA, "COMP-12");

    const reorderedA = compatibilityOwnershipJson(
        probe.root,
        transactionA,
        true,
        false,
        false
    );
    string normalizedReordered;
    assert(normalizeOwnershipMetadata(
        probe.root,
        transactionA,
        reorderedA,
        normalizedReordered
    ), "COMP-12");
    assert(normalizedReordered != normalizedA, "COMP-12");

    const escapedA = compatibilityOwnershipJson(
        probe.root,
        transactionA,
        false,
        false,
        true
    );
    string normalizedEscaped;
    assert(normalizeOwnershipMetadata(
        probe.root,
        transactionA,
        escapedA,
        normalizedEscaped
    ), "COMP-12");
    assert(normalizedEscaped != normalizedA, "COMP-12");

    const settingsDirectory = buildPath(probe.root, "config", "PiD");
    const duplicateVersion = duplicateTopLevelField(
        compactA,
        "version",
        "1"
    );
    string normalizedDuplicateVersion;
    assert(!normalizeOwnershipMetadata(
        probe.root,
        transactionA,
        duplicateVersion,
        normalizedDuplicateVersion
    ), "DUP-01");
    assert(normalizedDuplicateVersion == duplicateVersion, "DUP-01");

    const duplicateState = duplicateTopLevelField(
        compactA,
        "state",
        JSONValue("durable").toString()
    );
    string normalizedDuplicateState;
    assert(!normalizeOwnershipMetadata(
        probe.root,
        transactionA,
        duplicateState,
        normalizedDuplicateState
    ), "DUP-02");
    assert(normalizedDuplicateState == duplicateState, "DUP-02");

    const duplicateCandidateDevice = duplicateTopLevelField(
        compactA,
        "candidateDevice",
        JSONValue("123").toString()
    );
    string normalizedDuplicateCandidateDevice;
    assert(!normalizeOwnershipMetadata(
        probe.root,
        transactionA,
        duplicateCandidateDevice,
        normalizedDuplicateCandidateDevice
    ), "DUP-03");
    assert(
        normalizedDuplicateCandidateDevice == duplicateCandidateDevice,
        "DUP-03"
    );

    const duplicateTransactionIdentity = duplicateTopLevelField(
        compactA,
        "transactionIdentity",
        JSONValue(transactionA).toString()
    );
    string normalizedDuplicateTransactionIdentity;
    assert(!normalizeOwnershipMetadata(
        probe.root,
        transactionA,
        duplicateTransactionIdentity,
        normalizedDuplicateTransactionIdentity
    ), "DUP-04");
    assert(
        normalizedDuplicateTransactionIdentity ==
            duplicateTransactionIdentity,
        "DUP-04"
    );

    const duplicateCandidatePath = duplicateTopLevelField(
        compactA,
        "candidatePath",
        JSONValue(
            buildPath(
                settingsDirectory,
                transactionA ~ ".candidate"
            )
        ).toString()
    );
    string normalizedDuplicateCandidatePath;
    assert(!normalizeOwnershipMetadata(
        probe.root,
        transactionA,
        duplicateCandidatePath,
        normalizedDuplicateCandidatePath
    ), "DUP-05");
    assert(
        normalizedDuplicateCandidatePath == duplicateCandidatePath,
        "DUP-05"
    );

    const duplicateSettingsDirectory = duplicateRawTopLevelField(
        compactA,
        "\"settings\\u0044irectory\"",
        JSONValue(settingsDirectory).toString()
    );
    string normalizedDuplicateSettingsDirectory;
    assert(!normalizeOwnershipMetadata(
        probe.root,
        transactionA,
        duplicateSettingsDirectory,
        normalizedDuplicateSettingsDirectory
    ), "DUP-06");
    assert(
        normalizedDuplicateSettingsDirectory ==
            duplicateSettingsDirectory,
        "DUP-06"
    );
}
