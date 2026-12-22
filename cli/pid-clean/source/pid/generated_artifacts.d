module pid.generated_artifacts;

import std.conv : to;
import std.algorithm : canFind;
import std.file : read;
import std.json : JSONOptions, JSONType, JSONValue, parseJSON;
import std.path : buildPath, isAbsolute;
import std.string : endsWith, startsWith, toStringz;

version (linux)
{
    import core.stdc.errno : ENOENT, ELOOP, errno;
    import core.sys.posix.fcntl :
        O_CLOEXEC,
        O_DIRECTORY,
        O_NOFOLLOW,
        O_RDONLY,
        open;
    import core.sys.posix.sys.stat : fstat, stat_t;
    import core.sys.posix.unistd : close;

    extern (C) int openat(int directoryFd, const(char)* path, int flags, ...);
}

enum PidGeneratedArtifactValidationStatus
{
    accepted,
    rejected
}

enum PidGeneratedArtifactRejection
{
    none,
    notImplemented,
    schemaVersionMissing,
    schemaVersionType,
    schemaVersionUnsupported,
    projectIdMissing,
    projectIdMismatch,
    artifactsMissing,
    artifactsMalformed,
    unsafePath,
    nestedPath,
    duplicatePath,
    unsupportedKind,
    invalidSize,
    invalidIdentity,
    protectedPath,
    filesystemMismatch,
    missingArtifact,
    identityMismatch,
    malformedJson,
    duplicateJsonKey,
    unknownField
}

struct PidGeneratedArtifactValidation
{
    PidGeneratedArtifactValidationStatus status;
    PidGeneratedArtifactRejection rejection;
    string diagnostic;
}

struct PidLogicalArtifactDescriptor
{
    string path;
    string kind;
    ulong sizeBytes;
    ulong device;
    ulong inode;
}

private struct ParsedGeneratedArtifact
{
    string path;
    string kind;
    ulong sizeBytes;
    ulong device;
    ulong inode;
}

struct PidGeneratedArtifactsValidator
{
    PidGeneratedArtifactValidation validateLogical(
        string registrationContents,
        string authoritativeProjectId,
        const PidLogicalArtifactDescriptor[] descriptors
    )
    {
        ParsedGeneratedArtifact[] registrationArtifacts;
        const schema = parseRegistration(
            registrationContents,
            authoritativeProjectId,
            registrationArtifacts
        );
        if (schema.status == PidGeneratedArtifactValidationStatus.rejected)
        {
            return schema;
        }
        bool[string] descriptorsSeen;
        foreach (descriptor; descriptors)
        {
            if (descriptor.path in descriptorsSeen)
            {
                return reject(
                    PidGeneratedArtifactRejection.duplicatePath,
                    "Logical descriptor path is duplicated: " ~
                        descriptor.path
                );
            }
            descriptorsSeen[descriptor.path] = true;
            if (descriptor.kind != "executable" &&
                descriptor.kind != "object")
            {
                return reject(
                    PidGeneratedArtifactRejection.unsupportedKind,
                    "Logical descriptor kind is unsupported: " ~
                        descriptor.path
                );
            }
        }
        if (descriptors.length != registrationArtifacts.length)
        {
            return reject(
                PidGeneratedArtifactRejection.missingArtifact,
                "Logical descriptor count does not match registration."
            );
        }
        foreach (artifact; registrationArtifacts)
        {
            size_t descriptorIndex = descriptors.length;
            foreach (index, candidate; descriptors)
            {
                if (candidate.path == artifact.path)
                {
                    descriptorIndex = index;
                    break;
                }
            }
            if (descriptorIndex == descriptors.length)
            {
                return reject(
                    PidGeneratedArtifactRejection.missingArtifact,
                    "Logical descriptor is missing: " ~ artifact.path
                );
            }
            const descriptor = descriptors[descriptorIndex];
            if (descriptor.kind != artifact.kind)
            {
                return reject(
                    PidGeneratedArtifactRejection.unsupportedKind,
                    "Logical descriptor kind does not match registration: " ~
                        artifact.path
                );
            }
            if (
                descriptor.sizeBytes != artifact.sizeBytes ||
                descriptor.device != artifact.device ||
                descriptor.inode != artifact.inode
            )
            {
                return reject(
                    PidGeneratedArtifactRejection.identityMismatch,
                    "Logical descriptor identity does not match " ~
                        "registration: " ~ artifact.path
                );
            }
        }
        return PidGeneratedArtifactValidation(
            PidGeneratedArtifactValidationStatus.accepted,
            PidGeneratedArtifactRejection.none,
            "Logical generated artifact registration is valid.\n"
        );
    }

    PidGeneratedArtifactValidation validate(string projectRoot)
    {
        version (linux)
        {
            return validateLinux(projectRoot);
        }
        else
        {
            return reject(
                PidGeneratedArtifactRejection.filesystemMismatch,
                "Linux generated-artifact identity is unsupported on " ~
                    "this platform."
            );
        }
    }
}

version (linux)
private PidGeneratedArtifactValidation validateLinux(string projectRoot)
{
    if (isAbsolute(projectRoot) == false)
    {
        return reject(
            PidGeneratedArtifactRejection.filesystemMismatch,
            "Project root must be absolute."
        );
    }
    const projectFd = open(
        projectRoot.toStringz,
        O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
    );
    if (projectFd < 0)
    {
        return reject(
            PidGeneratedArtifactRejection.filesystemMismatch,
            "Project root is unavailable or unsafe."
        );
    }
    scope (exit) close(projectFd);

    const manifestTextResult = readRegularFileAt(
        projectFd,
        ".pid-project.json"
    );
    if (manifestTextResult.error.length != 0)
    {
        return reject(
            PidGeneratedArtifactRejection.projectIdMismatch,
            manifestTextResult.error
        );
    }
    JSONValue manifest;
    try
    {
        rejectDuplicateJsonKeys(manifestTextResult.contents);
        manifest = parseJSON(
            manifestTextResult.contents,
            JSONOptions.strictParsing
        );
    }
    catch (Exception)
    {
        return reject(
            PidGeneratedArtifactRejection.projectIdMismatch,
            "Authoritative project manifest is invalid."
        );
    }
    if (
        manifest.type != JSONType.object ||
        ("id" in manifest.object) is null ||
        manifest["id"].type != JSONType.string
    )
    {
        return reject(
            PidGeneratedArtifactRejection.projectIdMismatch,
            "Authoritative project identity is unavailable."
        );
    }
    const authoritativeProjectId = manifest["id"].str;

    const registrationResult = readRegularFileAt(
        projectFd,
        ".pid-generated-artifacts.json"
    );
    if (registrationResult.error.length != 0)
    {
        return reject(
            registrationResult.missing
                ? PidGeneratedArtifactRejection.missingArtifact
                : PidGeneratedArtifactRejection.filesystemMismatch,
            registrationResult.error
        );
    }

    ParsedGeneratedArtifact[] parsed;
    const schema = parseRegistration(
        registrationResult.contents,
        authoritativeProjectId,
        parsed
    );
    if (schema.status == PidGeneratedArtifactValidationStatus.rejected)
    {
        return schema;
    }
    foreach (artifact; parsed)
    {
        const artifactResult = inspectArtifactAt(projectFd, artifact.path);
        if (artifactResult.error.length != 0)
        {
            return reject(
                artifactResult.missing
                    ? PidGeneratedArtifactRejection.missingArtifact
                    : PidGeneratedArtifactRejection.filesystemMismatch,
                artifactResult.error
            );
        }
        if (cast(ulong) artifactResult.status.st_size != artifact.sizeBytes)
        {
            return reject(
                PidGeneratedArtifactRejection.filesystemMismatch,
                "Artifact size does not match registration: " ~ artifact.path
            );
        }
        if (
            cast(ulong) artifactResult.status.st_dev != artifact.device ||
            cast(ulong) artifactResult.status.st_ino != artifact.inode
        )
        {
            return reject(
                PidGeneratedArtifactRejection.identityMismatch,
                "Artifact filesystem identity does not match registration: " ~
                    artifact.path
            );
        }
    }
    return PidGeneratedArtifactValidation(
        PidGeneratedArtifactValidationStatus.accepted,
        PidGeneratedArtifactRejection.none,
        "Generated artifact registration is valid.\n"
    );
}

private PidGeneratedArtifactValidation reject(
    PidGeneratedArtifactRejection rejection,
    string diagnostic
)
{
    return PidGeneratedArtifactValidation(
        PidGeneratedArtifactValidationStatus.rejected,
        rejection,
        diagnostic
    );
}

private PidGeneratedArtifactValidation parseRegistration(
    string contents,
    string authoritativeProjectId,
    ref ParsedGeneratedArtifact[] parsed
)
{
    JSONValue registration;
    try
    {
        rejectDuplicateJsonKeys(contents);
        registration = parseJSON(contents, JSONOptions.strictParsing);
    }
    catch (DuplicateJsonKeyException)
    {
        return reject(
            PidGeneratedArtifactRejection.duplicateJsonKey,
            "Registration contains a duplicate JSON key."
        );
    }
    catch (Exception)
    {
        return reject(
            PidGeneratedArtifactRejection.malformedJson,
            "Registration is malformed JSON."
        );
    }
    if (registration.type != JSONType.object)
    {
        return reject(
            PidGeneratedArtifactRejection.artifactsMalformed,
            "Registration root must be an object."
        );
    }
    const unknownTop = hasUnknownFields(
        registration,
        ["schemaVersion", "projectId", "artifacts"]
    );
    if (unknownTop.length != 0)
    {
        return reject(
            PidGeneratedArtifactRejection.unknownField,
            "Unknown top-level field: " ~ unknownTop
        );
    }
    if (("schemaVersion" in registration.object) is null)
    {
        return reject(
            PidGeneratedArtifactRejection.schemaVersionMissing,
            "schemaVersion is required."
        );
    }
    if (
        registration["schemaVersion"].type != JSONType.integer &&
        registration["schemaVersion"].type != JSONType.uinteger
    )
    {
        return reject(
            PidGeneratedArtifactRejection.schemaVersionType,
            "schemaVersion must be an integer."
        );
    }
    if (
        registration["schemaVersion"].type != JSONType.integer ||
        registration["schemaVersion"].integer != 1
    )
    {
        return reject(
            PidGeneratedArtifactRejection.schemaVersionUnsupported,
            "schemaVersion must be exactly 1."
        );
    }
    if (("projectId" in registration.object) is null)
    {
        return reject(
            PidGeneratedArtifactRejection.projectIdMissing,
            "projectId is required."
        );
    }
    if (
        registration["projectId"].type != JSONType.string ||
        registration["projectId"].str != authoritativeProjectId
    )
    {
        return reject(
            PidGeneratedArtifactRejection.projectIdMismatch,
            "projectId does not match the authoritative project identity."
        );
    }
    if (("artifacts" in registration.object) is null)
    {
        return reject(
            PidGeneratedArtifactRejection.artifactsMissing,
            "artifacts is required."
        );
    }
    if (registration["artifacts"].type != JSONType.array)
    {
        return reject(
            PidGeneratedArtifactRejection.artifactsMalformed,
            "artifacts must be an array."
        );
    }

    bool[string] paths;
    foreach (artifact; registration["artifacts"].array)
    {
        if (artifact.type != JSONType.object)
        {
            return reject(
                PidGeneratedArtifactRejection.artifactsMalformed,
                "Every artifact must be an object."
            );
        }
        const unknownArtifact = hasUnknownFields(
            artifact,
            ["path", "kind", "sizeBytes", "identity"]
        );
        if (unknownArtifact.length != 0)
        {
            return reject(
                PidGeneratedArtifactRejection.unknownField,
                "Unknown artifact field: " ~ unknownArtifact
            );
        }
        if (
            ("path" in artifact.object) is null ||
            artifact["path"].type != JSONType.string
        )
        {
            return reject(
                PidGeneratedArtifactRejection.artifactsMalformed,
                "Artifact path must be a string."
            );
        }
        const path = artifact["path"].str;
        const pathRejection = validateArtifactPath(path);
        if (pathRejection != PidGeneratedArtifactRejection.none)
        {
            return reject(pathRejection, "Artifact path is unsafe: " ~ path);
        }
        if (path in paths)
        {
            return reject(
                PidGeneratedArtifactRejection.duplicatePath,
                "Artifact path is duplicated: " ~ path
            );
        }
        paths[path] = true;
        if (
            ("kind" in artifact.object) is null ||
            artifact["kind"].type != JSONType.string ||
            (artifact["kind"].str != "executable" &&
                artifact["kind"].str != "object")
        )
        {
            return reject(
                PidGeneratedArtifactRejection.unsupportedKind,
                "Artifact kind is unsupported: " ~ path
            );
        }
        ulong size;
        if (
            ("sizeBytes" in artifact.object) is null ||
            !unsignedInteger(artifact["sizeBytes"], size)
        )
        {
            return reject(
                PidGeneratedArtifactRejection.invalidSize,
                "Artifact sizeBytes must be a nonnegative integer."
            );
        }
        if (
            ("identity" in artifact.object) is null ||
            artifact["identity"].type != JSONType.object
        )
        {
            return reject(
                PidGeneratedArtifactRejection.invalidIdentity,
                "Artifact identity must be an object."
            );
        }
        const identity = artifact["identity"];
        const unknownIdentity = hasUnknownFields(identity, ["device", "inode"]);
        if (unknownIdentity.length != 0)
        {
            return reject(
                PidGeneratedArtifactRejection.unknownField,
                "Unknown identity field: " ~ unknownIdentity
            );
        }
        ulong device;
        ulong inode;
        if (
            ("device" in identity.object) is null ||
            ("inode" in identity.object) is null ||
            !unsignedInteger(identity["device"], device) ||
            !unsignedInteger(identity["inode"], inode)
        )
        {
            return reject(
                PidGeneratedArtifactRejection.invalidIdentity,
                "Artifact device and inode must be nonnegative integers."
            );
        }
        parsed ~= ParsedGeneratedArtifact(
            path,
            artifact["kind"].str,
            size,
            device,
            inode
        );
    }
    return PidGeneratedArtifactValidation(
        PidGeneratedArtifactValidationStatus.accepted,
        PidGeneratedArtifactRejection.none,
        "Generated artifact registration is valid.\n"
    );
}

version (linux)
private struct ReadResult
{
    string contents;
    string error;
    bool missing;
}

version (linux)
private ReadResult readRegularFileAt(int directoryFd, string name)
{
    const descriptor = openat(
        directoryFd,
        name.toStringz,
        O_RDONLY | O_NOFOLLOW | O_CLOEXEC
    );
    if (descriptor < 0)
    {
        return ReadResult(
            "",
            "Required file is missing or unsafe: " ~ name,
            errno == ENOENT
        );
    }
    scope (exit) close(descriptor);
    stat_t status;
    if (fstat(descriptor, &status) != 0 || !isRegular(status))
    {
        return ReadResult(
            "",
            "Required file is not regular: " ~ name,
            false
        );
    }
    try
    {
        return ReadResult(
            cast(string) read("/proc/self/fd/" ~ descriptor.to!string),
            "",
            false
        );
    }
    catch (Exception)
    {
        return ReadResult("", "Required file could not be read: " ~ name, false);
    }
}

version (linux)
private struct ArtifactResult
{
    stat_t status;
    string error;
    bool missing;
}

version (linux)
private ArtifactResult inspectArtifactAt(int projectFd, string path)
{
    const descriptor = openat(
        projectFd,
        path.toStringz,
        O_RDONLY | O_NOFOLLOW | O_CLOEXEC
    );
    if (descriptor < 0)
    {
        const int observedError = errno;
        return ArtifactResult(
            stat_t.init,
            "Artifact is missing or unsafe: " ~ path,
            observedError == ENOENT
        );
    }
    scope (exit) close(descriptor);
    stat_t status;
    if (fstat(descriptor, &status) != 0 || !isRegular(status))
    {
        return ArtifactResult(
            stat_t.init,
            "Artifact is not a regular file: " ~ path,
            false
        );
    }
    return ArtifactResult(status, "", false);
}

version (linux)
private bool isRegular(stat_t status)
{
    return (status.st_mode & 0xF000) == 0x8000;
}

private bool unsignedInteger(JSONValue value, ref ulong result)
{
    if (value.type == JSONType.uinteger)
    {
        result = value.uinteger;
        return true;
    }
    if (value.type == JSONType.integer && value.integer >= 0)
    {
        result = cast(ulong) value.integer;
        return true;
    }
    return false;
}

private PidGeneratedArtifactRejection validateArtifactPath(string path)
{
    if (
        path.length == 0 ||
        path == "." ||
        path == ".." ||
        path.startsWith("/") ||
        path.startsWith("../") ||
        path == "..." ||
        path.canFind('\\')
    )
    {
        return PidGeneratedArtifactRejection.unsafePath;
    }
    if (path.canFind('/'))
    {
        if (path.startsWith("nested/"))
        {
            return PidGeneratedArtifactRejection.nestedPath;
        }
        return PidGeneratedArtifactRejection.nestedPath;
    }
    if (isProtectedArtifactPath(path))
    {
        return PidGeneratedArtifactRejection.protectedPath;
    }
    return PidGeneratedArtifactRejection.none;
}

private bool isProtectedArtifactPath(string path)
{
    return
        path.endsWith(".d") ||
        path == ".pid-project.json" ||
        path == ".pid-generated-artifacts.json" ||
        path == ".vscode" ||
        path.startsWith(".pid-");
}

private string hasUnknownFields(JSONValue object, string[] allowed)
{
    foreach (key; object.object.byKey())
    {
        bool found;
        foreach (candidate; allowed)
        {
            if (key == candidate)
            {
                found = true;
                break;
            }
        }
        if (!found)
        {
            return key;
        }
    }
    return "";
}

private class DuplicateJsonKeyException : Exception
{
    this()
    {
        super("Duplicate JSON key.");
    }
}

private struct JsonDuplicateScanner
{
    string input;
    size_t position;

    void scan()
    {
        scanValue();
        skipWhitespace();
        if (position != input.length)
        {
            throw new Exception("Trailing JSON content.");
        }
    }

    void scanValue()
    {
        skipWhitespace();
        if (position >= input.length)
        {
            throw new Exception("Missing JSON value.");
        }
        switch (input[position])
        {
            case '{':
                scanObject();
                return;
            case '[':
                scanArray();
                return;
            case '"':
                scanString();
                return;
            default:
                scanPrimitive();
                return;
        }
    }

    void scanObject()
    {
        position++;
        bool[string] keys;
        skipWhitespace();
        if (consume('}'))
        {
            return;
        }
        while (true)
        {
            skipWhitespace();
            if (position >= input.length || input[position] != '"')
            {
                throw new Exception("Object key is not a string.");
            }
            const key = scanString();
            if (key in keys)
            {
                throw new DuplicateJsonKeyException();
            }
            keys[key] = true;
            skipWhitespace();
            expect(':');
            scanValue();
            skipWhitespace();
            if (consume('}'))
            {
                return;
            }
            expect(',');
        }
    }

    void scanArray()
    {
        position++;
        skipWhitespace();
        if (consume(']'))
        {
            return;
        }
        while (true)
        {
            scanValue();
            skipWhitespace();
            if (consume(']'))
            {
                return;
            }
            expect(',');
        }
    }

    string scanString()
    {
        const start = position;
        expect('"');
        while (position < input.length)
        {
            const character = input[position++];
            if (character == '"')
            {
                return parseJSON(input[start .. position]).str;
            }
            if (character == '\\')
            {
                if (position >= input.length)
                {
                    throw new Exception("Incomplete JSON escape.");
                }
                position++;
            }
        }
        throw new Exception("Unterminated JSON string.");
    }

    void scanPrimitive()
    {
        const start = position;
        while (
            position < input.length &&
            input[position] != ',' &&
            input[position] != ']' &&
            input[position] != '}' &&
            !isWhitespace(input[position])
        )
        {
            position++;
        }
        if (position == start)
        {
            throw new Exception("Missing JSON primitive.");
        }
        parseJSON(input[start .. position], JSONOptions.strictParsing);
    }

    void expect(char expected)
    {
        skipWhitespace();
        if (position >= input.length || input[position] != expected)
        {
            throw new Exception("Unexpected JSON token.");
        }
        position++;
    }

    bool consume(char expected)
    {
        skipWhitespace();
        if (position < input.length && input[position] == expected)
        {
            position++;
            return true;
        }
        return false;
    }

    void skipWhitespace()
    {
        while (position < input.length && isWhitespace(input[position]))
        {
            position++;
        }
    }
}

private bool isWhitespace(char value)
{
    return value == ' ' || value == '\t' || value == '\r' || value == '\n';
}

private void rejectDuplicateJsonKeys(string contents)
{
    auto scanner = JsonDuplicateScanner(contents);
    scanner.scan();
}
