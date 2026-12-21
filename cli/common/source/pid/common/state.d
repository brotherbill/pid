module pid.common.state;

enum PidOperationKind
{
    delete,
    edit,
    add
}

struct PidOperation
{
    PidOperationKind kind;
    string path;
    string reason;
}

struct PidInitReport
{
    PidOperation[] operations;
    bool destructiveConfirmationRequired;
    bool resetInvoked;

    string renderPreview() const
    {
        import std.array : appender;
        import std.conv : to;

        auto output = appender!string();
        output.put(kindHeading(PidOperationKind.delete));
        output.put(pathsFor(PidOperationKind.delete));
        output.put(kindHeading(PidOperationKind.edit));
        output.put(pathsFor(PidOperationKind.edit));
        output.put(kindHeading(PidOperationKind.add));
        output.put(pathsFor(PidOperationKind.add));
        return output.data;
    }

    private string kindHeading(PidOperationKind kind) const
    {
        final switch (kind)
        {
            case PidOperationKind.delete:
                return "DELETE\n";
            case PidOperationKind.edit:
                return "EDIT\n";
            case PidOperationKind.add:
                return "ADD\n";
        }
    }

    private string pathsFor(PidOperationKind kind) const
    {
        import std.array : appender;

        auto output = appender!string();
        foreach (operation; operations)
        {
            if (operation.kind == kind)
            {
                output.put(operation.path);
                output.put("\n");
            }
        }
        return output.data;
    }
}

struct PidPaths
{
    string installationRoot;
    string devRoot;
    string settingsFile;
}

enum FactoryFreshDefault
{
    selectedChapter = "01",
    theme = "Sun",
    customLessonSort = "name",
    customProjectSort = "name"
}

enum bool originalEditingWarning = true;
