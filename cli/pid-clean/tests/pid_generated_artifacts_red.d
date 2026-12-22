module pid_generated_artifacts_red;

import pid.generated_artifacts :
    PidGeneratedArtifactRejection,
    PidGeneratedArtifactValidationStatus,
    PidGeneratedArtifactsValidator,
    PidLogicalArtifactDescriptor;
import std.algorithm : equal, sort;
import std.array : replace;
import std.conv : to;
import std.digest : LetterCase, toHexString;
import std.digest.sha : SHA256, digest;
import std.file :
    SpanMode,
    dirEntries,
    isDir,
    isFile,
    isSymlink,
    mkdirRecurse,
    read,
    rename,
    rmdirRecurse,
    symlink,
    tempDir,
    write;
import std.path : buildPath, relativePath;
import std.string : toStringz;
import std.uuid : randomUUID;

version (linux)
{
    import core.sys.posix.fcntl :
        O_CLOEXEC,
        O_NOFOLLOW,
        O_RDONLY,
        open;
    import core.sys.posix.sys.stat : fstat, stat_t;
    import core.sys.posix.unistd : close;

    private enum string registrationName =
        ".pid-generated-artifacts.json";
    private enum string projectId = "registration-project";

    private struct FileIdentity
    {
        ulong device;
        ulong inode;
        ulong size;
    }

    private struct Fixture
    {
        string root;
        string projectRoot;
        string executable;
        string objectFile;
        string registration;

        static Fixture create()
        {
            const root = buildPath(
                tempDir(),
                "pid-generated-artifacts-red-" ~ randomUUID().toString()
            );
            const projectRoot = buildPath(root, "project");
            const executable = buildPath(projectRoot, "lesson-program");
            const objectFile = buildPath(projectRoot, "lesson-program.o");
            const registration = buildPath(projectRoot, registrationName);
            mkdirRecurse(buildPath(projectRoot, "src"));
            mkdirRecurse(buildPath(projectRoot, ".vscode"));
            write(
                buildPath(projectRoot, ".pid-project.json"),
                "{\"schemaVersion\":1,\"id\":\"" ~ projectId ~
                "\",\"name\":\"lesson-program\"," ~
                "\"originLessonId\":\"c01_p001_a_registration\"," ~
                "\"createdAt\":\"2026-01-01T00:00:00Z\"," ~
                "\"kind\":\"definitive\",\"isOriginal\":true}\n"
            );
            write(buildPath(projectRoot, "src", "app.d"), "void main() {}\n");
            write(
                buildPath(projectRoot, ".vscode", "tasks.json"),
                "{\"version\":\"2.0.0\",\"tasks\":[]}\n"
            );
            write(executable, "generated-executable\n");
            write(objectFile, "generated-object\n");
            return Fixture(
                root,
                projectRoot,
                executable,
                objectFile,
                registration
            );
        }

        void dispose()
        {
            rmdirRecurse(root);
        }
    }

    private FileIdentity identity(string path)
    {
        const descriptor = open(
            path.toStringz,
            O_RDONLY | O_NOFOLLOW | O_CLOEXEC
        );
        assert(descriptor >= 0);
        scope (exit) close(descriptor);
        stat_t status;
        assert(fstat(descriptor, &status) == 0);
        return FileIdentity(
            cast(ulong) status.st_dev,
            cast(ulong) status.st_ino,
            cast(ulong) status.st_size
        );
    }

    private string artifactJson(
        string path,
        string kind,
        FileIdentity identity
    )
    {
        return
            "{\"path\":\"" ~ path ~
            "\",\"kind\":\"" ~ kind ~
            "\",\"sizeBytes\":" ~ identity.size.to!string ~
            ",\"identity\":{\"device\":" ~ identity.device.to!string ~
            ",\"inode\":" ~ identity.inode.to!string ~ "}}";
    }

    private string validRegistration(
        Fixture fixture,
        string additionalArtifact = ""
    )
    {
        auto artifacts = artifactJson(
            "lesson-program",
            "executable",
            identity(fixture.executable)
        );
        if (additionalArtifact.length != 0)
        {
            artifacts ~= "," ~ additionalArtifact;
        }
        return
            "{\"schemaVersion\":1,\"projectId\":\"" ~ projectId ~
            "\",\"artifacts\":[" ~ artifacts ~ "]}";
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
            else if (isDir(entry.name))
            {
                result ~= "D " ~ relative;
            }
            else if (isFile(entry.name))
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

    private void assertAccepted(Fixture fixture, string contents)
    {
        write(fixture.registration, contents);
        const before = snapshot(fixture.root);
        const report = PidGeneratedArtifactsValidator().validate(
            fixture.projectRoot
        );
        assert(
            report.status == PidGeneratedArtifactValidationStatus.accepted,
            report.diagnostic
        );
        assert(equal(snapshot(fixture.root), before));
    }

    private void assertRejected(
        Fixture fixture,
        string contents,
        PidGeneratedArtifactRejection expected
    )
    {
        write(fixture.registration, contents);
        const before = snapshot(fixture.root);
        const report = PidGeneratedArtifactsValidator().validate(
            fixture.projectRoot
        );
        assert(
            report.status == PidGeneratedArtifactValidationStatus.rejected,
            report.diagnostic
        );
        assert(report.diagnostic.length != 0);
        assert(report.rejection == expected);
        assert(equal(snapshot(fixture.root), before));
    }

    private PidLogicalArtifactDescriptor[] logicalDescriptors(
        Fixture fixture
    )
    {
        const executable = identity(fixture.executable);
        return [
            PidLogicalArtifactDescriptor(
                "lesson-program",
                "executable",
                executable.size,
                executable.device,
                executable.inode
            )
        ];
    }

    private string logicalRegistration(
        Fixture fixture
    )
    {
        return validRegistration(fixture);
    }

    private void assertLogicalAccepted(
        Fixture fixture,
        string registration,
        PidLogicalArtifactDescriptor[] descriptors
    )
    {
        const descriptorsBefore = descriptors.dup;
        const registrationBefore = registration;
        const report = PidGeneratedArtifactsValidator().validateLogical(
            registration,
            projectId,
            descriptors
        );
        assert(
            report.status == PidGeneratedArtifactValidationStatus.accepted,
            report.diagnostic
        );
        assert(registration == registrationBefore);
        assert(descriptors == descriptorsBefore);
    }

    private void assertLogicalRejected(
        Fixture fixture,
        string registration,
        PidLogicalArtifactDescriptor[] descriptors,
        PidGeneratedArtifactRejection expected
    )
    {
        const descriptorsBefore = descriptors.dup;
        const registrationBefore = registration;
        const report = PidGeneratedArtifactsValidator().validateLogical(
            registration,
            projectId,
            descriptors
        );
        assert(
            report.status == PidGeneratedArtifactValidationStatus.rejected,
            report.diagnostic
        );
        assert(report.rejection == expected, report.diagnostic);
        assert(registration == registrationBefore);
        assert(descriptors == descriptorsBefore);
    }

    unittest
    {
        auto fixture = Fixture.create();
        scope (exit) fixture.dispose();
        assertAccepted(fixture, validRegistration(fixture));
    }

    unittest
    {
        auto fixture = Fixture.create();
        scope (exit) fixture.dispose();
        assertAccepted(
            fixture,
            validRegistration(
                fixture,
                artifactJson(
                    "lesson-program.o",
                    "object",
                    identity(fixture.objectFile)
                )
            )
        );
    }
    }

    unittest
    {
        auto fixture = Fixture.create();
        scope (exit) fixture.dispose();
        assertRejected(
            fixture,
            "{\"projectId\":\"" ~ projectId ~ "\",\"artifacts\":[]}",
            PidGeneratedArtifactRejection.schemaVersionMissing
        );
        assertRejected(
            fixture,
            "{\"schemaVersion\":\"1\",\"projectId\":\"" ~ projectId ~
                "\",\"artifacts\":[]}",
            PidGeneratedArtifactRejection.schemaVersionType
        );
        assertRejected(
            fixture,
            "{\"schemaVersion\":2,\"projectId\":\"" ~ projectId ~
                "\",\"artifacts\":[]}",
            PidGeneratedArtifactRejection.schemaVersionUnsupported
        );
    }

    unittest
    {
        auto fixture = Fixture.create();
        scope (exit) fixture.dispose();
        assertRejected(
            fixture,
            "{\"schemaVersion\":1,\"artifacts\":[]}",
            PidGeneratedArtifactRejection.projectIdMissing
        );
        assertRejected(
            fixture,
            "{\"schemaVersion\":1,\"projectId\":\"other\",\"artifacts\":[]}",
            PidGeneratedArtifactRejection.projectIdMismatch
        );
    }

    unittest
    {
        auto fixture = Fixture.create();
        scope (exit) fixture.dispose();
        assertRejected(
            fixture,
            "{\"schemaVersion\":1,\"projectId\":\"" ~ projectId ~ "\"}",
            PidGeneratedArtifactRejection.artifactsMissing
        );
        assertRejected(
            fixture,
            "{\"schemaVersion\":1,\"projectId\":\"" ~ projectId ~
                "\",\"artifacts\":{}}",
            PidGeneratedArtifactRejection.artifactsMalformed
        );
        assertRejected(
            fixture,
            "{\"schemaVersion\":1,\"projectId\":\"" ~ projectId ~
                "\",\"artifacts\":[null]}",
            PidGeneratedArtifactRejection.artifactsMalformed
        );
    }

    unittest
    {
        foreach (path; ["/tmp/lesson-program", "../lesson-program"])
        {
            auto fixture = Fixture.create();
            scope (exit) fixture.dispose();
            const file = artifactJson(
                path,
                "executable",
                identity(fixture.executable)
            );
            assertRejected(
                fixture,
                "{\"schemaVersion\":1,\"projectId\":\"" ~ projectId ~
                    "\",\"artifacts\":[" ~ file ~ "]}",
                PidGeneratedArtifactRejection.unsafePath
            );
        }
    }

    unittest
    {
            auto fixture = Fixture.create();
            scope (exit) fixture.dispose();
            assertLogicalAccepted(
                fixture,
                logicalRegistration(fixture),
                logicalDescriptors(fixture)
            );
        }

        unittest
        {
            auto fixture = Fixture.create();
            scope (exit) fixture.dispose();
            assertLogicalRejected(
                fixture,
                logicalRegistration(fixture).replace(
                    "\"projectId\":\"" ~ projectId ~ "\"",
                    "\"projectId\":\"other\""
                ),
                logicalDescriptors(fixture),
                PidGeneratedArtifactRejection.projectIdMismatch
            );
        }

        unittest
        {
            auto fixture = Fixture.create();
            scope (exit) fixture.dispose();
            assertLogicalRejected(
                fixture,
                "{bad-json",
                logicalDescriptors(fixture),
                PidGeneratedArtifactRejection.malformedJson
            );
        }

        unittest
        {
            auto fixture = Fixture.create();
            scope (exit) fixture.dispose();
            assertLogicalRejected(
                fixture,
                "{\"schemaVersion\":1,\"schemaVersion\":1," ~
                    "\"projectId\":\"" ~ projectId ~
                    "\",\"artifacts\":[]}",
                logicalDescriptors(fixture),
                PidGeneratedArtifactRejection.duplicateJsonKey
            );
        }

        unittest
        {
            auto fixture = Fixture.create();
            scope (exit) fixture.dispose();
            assertLogicalRejected(
                fixture,
                logicalRegistration(fixture)[0 .. $ - 1] ~
                    ",\"unexpected\":true}",
                logicalDescriptors(fixture),
                PidGeneratedArtifactRejection.unknownField
            );
            assertLogicalRejected(
                fixture,
                logicalRegistration(fixture).replace(
                    "\"kind\":\"executable\"",
                    "\"kind\":\"executable\",\"unexpected\":true"
                ),
                logicalDescriptors(fixture),
                PidGeneratedArtifactRejection.unknownField
            );
        }

        unittest
        {
            auto fixture = Fixture.create();
            scope (exit) fixture.dispose();
            assertLogicalRejected(
                fixture,
                logicalRegistration(fixture).replace(
                    "\"kind\":\"executable\"",
                    "\"kind\":\"library\""
                ),
                logicalDescriptors(fixture),
                PidGeneratedArtifactRejection.unsupportedKind
            );
        }

        unittest
        {
            auto fixture = Fixture.create();
            scope (exit) fixture.dispose();
            const valid = logicalRegistration(fixture);
            const entry = artifactJson(
                "lesson-program",
                "executable",
                identity(fixture.executable)
            );
            assertLogicalRejected(
                fixture,
                valid.replace("]}", "," ~ entry ~ "]}"),
                logicalDescriptors(fixture),
                PidGeneratedArtifactRejection.duplicatePath
            );
        }

        unittest
        {
            auto fixture = Fixture.create();
            scope (exit) fixture.dispose();
            foreach (path; [
                "/tmp/lesson-program",
                "../lesson-program",
                "nested/lesson-program",
                ".pid-project.json"
            ])
            {
                assertLogicalRejected(
                    fixture,
                    logicalRegistration(fixture).replace(
                        "\"path\":\"lesson-program\"",
                        "\"path\":\"" ~ path ~ "\""
                    ),
                    logicalDescriptors(fixture),
                    path == "../lesson-program" ||
                            path == "/tmp/lesson-program"
                        ? PidGeneratedArtifactRejection.unsafePath
                        : path == "nested/lesson-program"
                            ? PidGeneratedArtifactRejection.nestedPath
                            : PidGeneratedArtifactRejection.protectedPath
                );
            }
        }

        unittest
        {
            auto fixture = Fixture.create();
            scope (exit) fixture.dispose();
            auto descriptors = logicalDescriptors(fixture);
            descriptors[0].sizeBytes++;
            assertLogicalRejected(
                fixture,
                logicalRegistration(fixture),
                descriptors,
                PidGeneratedArtifactRejection.identityMismatch
            );
        }

        unittest
        {
            auto fixture = Fixture.create();
            scope (exit) fixture.dispose();
            auto descriptors = logicalDescriptors(fixture);
            descriptors[0].device++;
            assertLogicalRejected(
                fixture,
                logicalRegistration(fixture),
                descriptors,
                PidGeneratedArtifactRejection.identityMismatch
            );
        }

        unittest
        {
            auto fixture = Fixture.create();
            scope (exit) fixture.dispose();
            auto descriptors = logicalDescriptors(fixture);
            descriptors[0].inode++;
            assertLogicalRejected(
                fixture,
                logicalRegistration(fixture),
                descriptors,
                PidGeneratedArtifactRejection.identityMismatch
            );
        }

        unittest
        {
            auto fixture = Fixture.create();
            scope (exit) fixture.dispose();
            assertLogicalRejected(
                fixture,
                logicalRegistration(fixture),
                [],
                PidGeneratedArtifactRejection.missingArtifact
            );
        }

        unittest
        {
            auto fixture = Fixture.create();
            scope (exit) fixture.dispose();
            auto descriptors = logicalDescriptors(fixture);
            const extra = identity(fixture.objectFile);
            descriptors ~= PidLogicalArtifactDescriptor(
                "lesson-program.o",
                "object",
                extra.size,
                extra.device,
                extra.inode
            );
            assertLogicalRejected(
                fixture,
                logicalRegistration(fixture),
                descriptors,
                PidGeneratedArtifactRejection.missingArtifact
            );
        }

        unittest
        {
            auto fixture = Fixture.create();
            scope (exit) fixture.dispose();
            auto descriptors = logicalDescriptors(fixture);
            descriptors ~= descriptors[0];
            assertLogicalRejected(
                fixture,
                logicalRegistration(fixture),
                descriptors,
                PidGeneratedArtifactRejection.duplicatePath
            );
        }

        unittest
        {
            auto fixture = Fixture.create();
            scope (exit) fixture.dispose();
            auto descriptors = logicalDescriptors(fixture);
            descriptors[0].kind = "object";
            assertLogicalRejected(
                fixture,
                logicalRegistration(fixture),
                descriptors,
                PidGeneratedArtifactRejection.unsupportedKind
            );
        }

        unittest
        {
            auto fixture = Fixture.create();
            scope (exit) fixture.dispose();
            assertLogicalAccepted(fixture, logicalRegistration(fixture),
                logicalDescriptors(fixture));
            assertLogicalAccepted(
                fixture,
                "{\"schemaVersion\":1,\"projectId\":\"" ~ projectId ~
                    "\",\"artifacts\":[]}",
                []
            );
        }

        unittest
        {
            auto fixture = Fixture.create();
            scope (exit) fixture.dispose();
            const before = snapshot(fixture.root);
            auto descriptors = logicalDescriptors(fixture);
            const registration = logicalRegistration(fixture);
            PidGeneratedArtifactsValidator().validateLogical(
                registration,
                projectId,
                descriptors
            );
            assert(equal(snapshot(fixture.root), before));
            assert(registration == logicalRegistration(fixture));
            assert(descriptors == logicalDescriptors(fixture));
        }

        unittest
        {
            auto fixture = Fixture.create();
            scope (exit) fixture.dispose();
            const before = snapshot(fixture.root);
            auto descriptors = logicalDescriptors(fixture);
            descriptors[0].inode++;
            const registration = logicalRegistration(fixture);
            PidGeneratedArtifactsValidator().validateLogical(
                registration,
                projectId,
                descriptors
            );
            assert(equal(snapshot(fixture.root), before));
            assert(registration == logicalRegistration(fixture));
            assert(descriptors[0].inode !=
                logicalDescriptors(fixture)[0].inode);
        }

    unittest
    {
        auto fixture = Fixture.create();
        scope (exit) fixture.dispose();
        const nested = artifactJson(
            "nested/program",
            "executable",
            identity(fixture.executable)
        );
        assertRejected(
            fixture,
            "{\"schemaVersion\":1,\"projectId\":\"" ~ projectId ~
                "\",\"artifacts\":[" ~ nested ~ "]}",
            PidGeneratedArtifactRejection.nestedPath
        );
    }

    unittest
    {
        auto fixture = Fixture.create();
        scope (exit) fixture.dispose();
        const duplicate = artifactJson(
            "lesson-program",
            "executable",
            identity(fixture.executable)
        );
        assertRejected(
            fixture,
            "{\"schemaVersion\":1,\"projectId\":\"" ~ projectId ~
                "\",\"artifacts\":[" ~ duplicate ~ "," ~ duplicate ~ "]}",
            PidGeneratedArtifactRejection.duplicatePath
        );
    }

    unittest
    {
        foreach (kind; ["library", "source", "unknown"])
        {
            auto fixture = Fixture.create();
            scope (exit) fixture.dispose();
            const entry = artifactJson(
                "lesson-program",
                kind,
                identity(fixture.executable)
            );
            assertRejected(
                fixture,
                "{\"schemaVersion\":1,\"projectId\":\"" ~ projectId ~
                    "\",\"artifacts\":[" ~ entry ~ "]}",
                PidGeneratedArtifactRejection.unsupportedKind
            );
        }
    }

    unittest
    {
        const invalidSizes = ["-1", "1.5", "\"1\"", "null"];
        foreach (size; invalidSizes)
        {
            auto fixture = Fixture.create();
            scope (exit) fixture.dispose();
            const file = identity(fixture.executable);
            const entry =
                "{\"path\":\"lesson-program\",\"kind\":\"executable\"," ~
                "\"sizeBytes\":" ~ size ~
                ",\"identity\":{\"device\":" ~ file.device.to!string ~
                ",\"inode\":" ~ file.inode.to!string ~ "}}";
            assertRejected(
                fixture,
                "{\"schemaVersion\":1,\"projectId\":\"" ~ projectId ~
                    "\",\"artifacts\":[" ~ entry ~ "]}",
                PidGeneratedArtifactRejection.invalidSize
            );
        }
        auto fixture = Fixture.create();
        scope (exit) fixture.dispose();
        const file = identity(fixture.executable);
        assertRejected(
            fixture,
            "{\"schemaVersion\":1,\"projectId\":\"" ~ projectId ~
                "\",\"artifacts\":[{\"path\":\"lesson-program\"," ~
                "\"kind\":\"executable\",\"identity\":{\"device\":" ~
                file.device.to!string ~ ",\"inode\":" ~
                file.inode.to!string ~ "}}]}",
            PidGeneratedArtifactRejection.invalidSize
        );
    }

    unittest
    {
        const invalidIdentities = [
            "{}",
            "{\"device\":0}",
            "{\"device\":0,\"inode\":-1}",
            "{\"device\":1.5,\"inode\":1}",
            "{\"device\":\"1\",\"inode\":1}",
            "{\"device\":1,\"inode\":null}",
            "null"
        ];
        foreach (identityJson; invalidIdentities)
        {
            auto fixture = Fixture.create();
            scope (exit) fixture.dispose();
            assertRejected(
                fixture,
                "{\"schemaVersion\":1,\"projectId\":\"" ~ projectId ~
                    "\",\"artifacts\":[{\"path\":\"lesson-program\"," ~
                    "\"kind\":\"executable\",\"sizeBytes\":21," ~
                    "\"identity\":" ~ identityJson ~ "}]}",
                PidGeneratedArtifactRejection.invalidIdentity
            );
        }
    }

    unittest
    {
        foreach (path; [
            "app.d",
            ".pid-project.json",
            registrationName,
            ".vscode",
            ".pid-factory-fresh-reset.json",
            ".pid-factory-fresh-reset-transaction-test",
            ".pid-tmp-sequence.json"
        ])
        {
            auto fixture = Fixture.create();
            scope (exit) fixture.dispose();
            const file = artifactJson(
                path,
                "executable",
                identity(fixture.executable)
            );
            assertRejected(
                fixture,
                "{\"schemaVersion\":1,\"projectId\":\"" ~ projectId ~
                    "\",\"artifacts\":[" ~ file ~ "]}",
                PidGeneratedArtifactRejection.protectedPath
            );
        }
    }

    unittest
    {
        auto fixture = Fixture.create();
        scope (exit) fixture.dispose();
        mkdirRecurse(buildPath(fixture.projectRoot, "directory-output"));
        const file = artifactJson(
            "directory-output",
            "executable",
            identity(fixture.executable)
        );
        assertRejected(
            fixture,
            "{\"schemaVersion\":1,\"projectId\":\"" ~ projectId ~
                "\",\"artifacts\":[" ~ file ~ "]}",
            PidGeneratedArtifactRejection.filesystemMismatch
        );

        const executableIdentity = identity(fixture.executable);
        assertRejected(
            fixture,
            "{\"schemaVersion\":1,\"projectId\":\"" ~ projectId ~
                "\",\"artifacts\":[{\"path\":\"lesson-program\"," ~
                "\"kind\":\"executable\",\"sizeBytes\":999999," ~
                "\"identity\":{\"device\":" ~
                executableIdentity.device.to!string ~
                ",\"inode\":" ~ executableIdentity.inode.to!string ~ "}}]}",
            PidGeneratedArtifactRejection.filesystemMismatch
        );
    }

    unittest
    {
        auto fixture = Fixture.create();
        scope (exit) fixture.dispose();
        const missing = artifactJson(
            "missing-program",
            "executable",
            identity(fixture.executable)
        );
        assertRejected(
            fixture,
            "{\"schemaVersion\":1,\"projectId\":\"" ~ projectId ~
                "\",\"artifacts\":[" ~ missing ~ "]}",
            PidGeneratedArtifactRejection.missingArtifact
        );
    }

    unittest
    {
        auto fixture = Fixture.create();
        scope (exit) fixture.dispose();
        const registered = validRegistration(fixture);
        const replacement = fixture.executable ~ ".replacement";
        rename(fixture.executable, replacement);
        write(fixture.executable, "generated-replaced!!\n");
        assertRejected(
            fixture,
            registered,
            PidGeneratedArtifactRejection.identityMismatch
        );
    }

    unittest
    {
        auto fixture = Fixture.create();
        scope (exit) fixture.dispose();
        assertRejected(
            fixture,
            "{not-json",
            PidGeneratedArtifactRejection.malformedJson
        );
        assertRejected(
            fixture,
            "{\"schemaVersion\":1,\"schemaVersion\":1," ~
                "\"projectId\":\"" ~ projectId ~
                "\",\"artifacts\":[]}",
            PidGeneratedArtifactRejection.duplicateJsonKey
        );
    }

    unittest
    {
        auto fixture = Fixture.create();
        scope (exit) fixture.dispose();
        const before = snapshot(fixture.root);
        const report = PidGeneratedArtifactsValidator().validate(
            fixture.projectRoot
        );
        assert(
            report.status == PidGeneratedArtifactValidationStatus.rejected,
            report.diagnostic
        );
        assert(equal(snapshot(fixture.root), before));
    }

    unittest
    {
        auto fixture = Fixture.create();
        scope (exit) fixture.dispose();
        const entry = artifactJson(
            "lesson-program",
            "executable",
            identity(fixture.executable)
        );
        assertRejected(
            fixture,
            "{\"schemaVersion\":1,\"projectId\":\"" ~ projectId ~
                "\",\"artifacts\":[" ~ entry ~
                "],\"trusted\":true}",
            PidGeneratedArtifactRejection.unknownField
        );
        assertRejected(
            fixture,
            "{\"schemaVersion\":1,\"projectId\":\"" ~ projectId ~
                "\",\"artifacts\":[{" ~
                "\"path\":\"lesson-program\",\"kind\":\"executable\"," ~
                "\"sizeBytes\":" ~
                identity(fixture.executable).size.to!string ~
                ",\"identity\":{\"device\":" ~
                identity(fixture.executable).device.to!string ~
                ",\"inode\":" ~
                identity(fixture.executable).inode.to!string ~
                "},\"delete\":true}]}",
            PidGeneratedArtifactRejection.unknownField
        );
    }

void main()
{
}
