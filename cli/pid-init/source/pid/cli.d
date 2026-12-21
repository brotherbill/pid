module pid.cli;

import pid.common.state;
import pid.init;
import std.path : buildNormalizedPath, buildPath, isAbsolute;

struct PidCliContext
{
    string installationRoot;
    string devRoot;
    string settingsFile;
}

struct PidCliOutput
{
    string stdoutText;
    string stderrText;
    int exitCode;
}

enum PidPlatform
{
    linux,
    windows
}

struct PidInitCli
{
    PidCliContext context;
    PidInitCommand delegate() commandFactory;

    PidCliOutput run(string[] arguments)
    {
        return run(arguments, () => context, (PidCliContext _) => commandFactory());
    }

    PidCliOutput run(
        string[] arguments,
        PidCliContext delegate() contextResolver,
        PidInitCommand delegate(PidCliContext) contextualCommandFactory
    )
    {
        const PidCliOutput argumentError = validateArguments(arguments);
        if (argumentError.exitCode != -1)
        {
            return argumentError;
        }
        if (arguments.length == 1 && arguments[0] == "--help")
        {
            return PidCliOutput(usageText(), "", 0);
        }
        const bool preview =
            arguments.length == 1 && arguments[0] == "--preview";
        try
        {
            const PidCliContext resolvedContext = contextResolver();
            auto command = contextualCommandFactory(resolvedContext);
            auto report = command.run(preview);
            auto output = report.renderPreview();
            if (!preview)
            {
                output = report.operations.length == 0
                    ? "Initialization complete. No changes needed.\n"
                    : output ~ "Initialization complete.\n";
            }
            else
            {
                output ~= "\nPreview only. No filesystem changes were made.\n";
            }
            return PidCliOutput(output, "", 0);
        }
        catch (Exception error)
        {
            return PidCliOutput(
                "",
                "BLOCKED\n" ~ error.msg ~ "\n",
                1
            );
        }
    }
}

PidCliOutput runPidInitEntry(
    string[] arguments,
    PidCliContext delegate() contextResolver,
    PidInitCommand delegate(PidCliContext) contextualCommandFactory
)
{
    const PidCliOutput argumentError = validateArguments(arguments);
    if (argumentError.exitCode != -1)
    {
        return argumentError;
    }
    if (arguments.length == 1 && arguments[0] == "--help")
    {
        return PidCliOutput(usageText(), "", 0);
    }
    try
    {
        const PidCliContext context = contextResolver();
        auto cli = PidInitCli(
            context,
            () => contextualCommandFactory(context)
        );
        return cli.run(arguments);
    }
    catch (Exception error)
    {
        return PidCliOutput(
            "",
            "BLOCKED\n" ~ error.msg ~ "\n",
            1
        );
    }
}

PidCliOutput validateArguments(string[] arguments)
{
    if (arguments.length > 1)
    {
        return usageError("pid-init accepts at most one argument.");
    }
    if (arguments.length == 1 &&
        arguments[0] != "--preview" &&
        arguments[0] != "--help")
    {
        return usageError(
            "Unsupported argument: " ~ arguments[0]
        );
    }
    return PidCliOutput("", "", -1);
}

private PidCliOutput usageError(string reason)
{
    return PidCliOutput(
        "",
        "Usage error: " ~ reason ~ "\n\n" ~ usageText(),
        2
    );
}

string usageText()
{
    return "Usage: pid-init [--preview|--help]\n";
}

PidCliContext resolvePidContext(
    PidPlatform platform,
    string home,
    string settingsRoot
)
{
    if (!isPlatformAbsolutePath(platform, home))
    {
        throw new Exception("The current user home directory is unavailable.");
    }
    if (!isPlatformAbsolutePath(platform, settingsRoot))
    {
        throw new Exception("The PiD configuration root is unavailable.");
    }
    const string installationRoot = platform == PidPlatform.windows
        ? joinWindowsPath(home, "dev", "repos", "pid")
        : buildNormalizedPath(buildPath(home, "dev", "repos", "pid"));
    const string devRoot = platform == PidPlatform.windows
        ? joinWindowsPath(installationRoot, "dev")
        : buildPath(installationRoot, "dev");
    const string settingsFile = platform == PidPlatform.windows
        ? joinWindowsPath(settingsRoot, "PiD", "settings.json")
        : buildPath(settingsRoot, "PiD", "settings.json");
    return PidCliContext(
        installationRoot,
        devRoot,
        settingsFile
    );
}

private string joinWindowsPath(string root, string[] parts...)
{
    string result = root.length != 0 && root[$ - 1] == '\\'
        ? root[0 .. $ - 1]
        : root;
    foreach (part; parts)
    {
        result ~= "\\" ~ part;
    }
    return result;
}

private bool isPlatformAbsolutePath(PidPlatform platform, string path)
{
    if (path.length == 0)
    {
        return false;
    }
    if (platform == PidPlatform.linux)
    {
        return isAbsolute(path);
    }
    if (path.length >= 3 &&
        ((path[0] >= 'A' && path[0] <= 'Z') ||
         (path[0] >= 'a' && path[0] <= 'z')) &&
        path[1] == ':' &&
        (path[2] == '\\' || path[2] == '/'))
    {
        return true;
    }
    return path.length >= 2 && path[0] == '\\' && path[1] == '\\';
}
