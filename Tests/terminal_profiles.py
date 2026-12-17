"""Load the actual vendor Zsh integrations in a disposable profile. No GUI automation."""
from pathlib import Path

PROFILES = ("terminal", "iterm", "idea", "studio")


def via(profile, argv, env):
    """Prepare a child invocation without inheriting the login shell or user rc files."""
    if profile is None:
        return argv
    assert profile in PROFILES
    assert Path(env["HOME"]).resolve() != Path.home().resolve()
    env.update(SHELL="/bin/zsh", TERM="xterm-256color", HISTFILE="/dev/null")
    if profile == "terminal":
        env["TERM_PROGRAM"] = "Apple_Terminal"
        probe = "(( $+functions[update_terminal_cwd] ))"
    elif profile == "iterm":
        env["TERM_PROGRAM"] = "iTerm.app"
        integration = Path("/Applications/iTerm.app/Contents/Resources/iterm2_shell_integration.zsh")
        if not integration.is_file():
            raise FileNotFoundError(integration)
        probe = f'source "{integration}" && [[ "$ITERM_SHELL_INTEGRATION_INSTALLED" == Yes ]]'
    else:
        application = "IntelliJ IDEA" if profile == "idea" else "Android Studio"
        folder = Path("/Applications") / (application + ".app") / "Contents/plugins/terminal/shell-integrations/zsh"
        if not (folder / "zdotdir/.zshrc").is_file():
            raise FileNotFoundError(folder)
        env.update(ZDOTDIR=str(folder / "zdotdir"), JETBRAINS_INTELLIJ_ZSH_DIR=str(folder))
        probe = ("(( $+functions[__jetbrains_intellij_configure_session_precmd_hook] )) && "
                 "__jetbrains_intellij_configure_session_precmd_hook")
    # Run startup code, then replace Zsh with the original CLI and unmodified arguments.
    return ["/bin/zsh", "-ic", probe + ' || exit 93; exec "$@"', "fixture", *argv]
