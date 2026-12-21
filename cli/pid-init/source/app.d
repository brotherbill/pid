module app;

import pid.cli;
import pid.common.state;
import pid.init;
import std.path : buildPath;
import std.process : environment;
import std.stdio : stderr, stdout;

int main(string[] args)
{
    const PidCliOutput output = runPidInitEntry(
        args[1 .. $],
        () => resolveContext(),
        (PidCliContext context) => PidInitCommand(
            PidPaths(
                context.installationRoot,
                context.devRoot,
                context.settingsFile
            ),
            null
        )
    );
    if (output.stdoutText.length != 0)
    {
        stdout.write(output.stdoutText);
    }
    if (output.stderrText.length != 0)
    {
        stderr.write(output.stderrText);
    }
    return output.exitCode;
}

private PidCliContext resolveContext()
{
    version (Windows)
    {
        const string home = environment.get("USERPROFILE", "");
        const string settingsRoot = environment.get("LOCALAPPDATA", "");
        return resolveContextFrom(PidPlatform.windows, home, settingsRoot);
    }
    else
    {
        const string home = environment.get("HOME", "");
        const string settingsRoot = environment.get(
            "XDG_CONFIG_HOME",
            home.length == 0 ? "" : buildPath(home, ".config")
        );
        return resolveContextFrom(PidPlatform.linux, home, settingsRoot);
    }
}

private PidCliContext resolveContextFrom(
    PidPlatform platform,
    string home,
    string settingsRoot
)
{
    return resolvePidContext(platform, home, settingsRoot);
}
