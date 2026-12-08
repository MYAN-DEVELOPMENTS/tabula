#!/usr/bin/env python3
"""Exercise the same Pleb process protocol as the macOS host."""
from pathlib import Path
import subprocess
import sys


class Core:
    def __init__(self, executable):
        self.process = subprocess.Popen(
            [executable], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True
        )

    def request(self, *fields):
        return self.exchange("\t".join(fields))

    def exchange(self, text):
        self.process.stdin.write(text + "\n")
        self.process.stdin.flush()
        rows = []
        while line := self.process.stdout.readline():
            if line == "ready\n":
                return rows
            rows.append(tuple(line.rstrip("\n").split("\t")))
        raise AssertionError(f"Pleb exited before the ready marker: {rows}")

    def snapshot(self):
        rows = self.request("snapshot")
        return (
            next(row[1:] for row in rows if row[0] == "active"),
            {row[1]: row[2] for row in rows if row[0] == "screen"},
            {row[1]: row[2:] for row in rows if row[0] == "frame"},
        )

    def command(self, *command, focus="", hover="", output=""):
        return self.request("command", focus, hover, output, *command)

    def __enter__(self):
        return self

    def __exit__(self, *_):
        self.process.stdin.write("quit\n")
        self.process.stdin.flush()
        self.process.stdin.close()
        self.process.stdout.close()
        self.process.wait(timeout=5)
        assert self.process.returncode == 0


def workspace_flow(executable):
    with Core(executable) as core:
        rows = core.exchange(
            'set $mod Mod1\nset $web "2: Web"\n'
            'bindsym $mod+2 workspace $web\n'
            'bindsym $mod+Shift+2 move container to \\\n    workspace number 2\n'
            'assign [class="^Safari$" title="\\d+"] → $web\n'
            'workspace $web output "Studio Display" primary\n'
            'bar {\n  bindsym $mod+2 workspace 404\n}\nend-config\t'
        )
        assert ("bind", "Mod1+2", "workspace", "2: Web") in rows, rows
        assert ("bind", "Mod1+Shift+2", "move", "container", "to", "workspace", "number", "2") in rows, rows
        assert ("assign", "2: Web", "class", "^Safari$", "title", "\\d+") in rows, rows
        assert ("pin", "2: Web", "Studio Display", "primary") in rows, rows
        assert not any("404" in row for row in rows), rows

        core.request("declare", "2: Web")
        core.request("pin", "2: Web", "studio")
        core.request("displays", "built-in", "studio")
        assert core.snapshot()[:2] == (("built-in", "1"), {"built-in": "1", "studio": "2: Web"})

        # Two visible workspaces and an assigned window on a hidden workspace.
        core.request("open", "win:left", "", "built-in")
        core.request("open", "win:right", "", "built-in")
        core.request("open", "win:assigned", "3", "built-in")
        core.command("split", "v", focus="win:right")
        core.request("open", "win:bottom", "", "built-in")
        active, screens, frames = core.snapshot()
        assert frames == {
            "win:left": ("built-in", "0", "0", "50000", "100000"),
            "win:right": ("built-in", "50000", "0", "50000", "50000"),
            "win:bottom": ("built-in", "50000", "50000", "50000", "50000"),
        }, frames
        assert core.command("focus", "up", focus="win:bottom") == [("raise", "win:right")]
        assert core.command("move", "up", focus="win:bottom") == [("raise", "win:bottom")]
        assert core.snapshot()[2]["win:bottom"][1:] == ("50000", "0", "50000", "50000")

        # The pointer wins over keyboard focus when sending a container.
        assert not core.command("move", "container", "to", "workspace", "number", "2",
                                focus="win:right", hover="win:left")
        assert core.snapshot()[2]["win:left"][0] == "studio"
        assert core.command("workspace", "number", "2") == [("raise", "win:left")]
        assert core.snapshot()[0] == ("studio", "2: Web")

        # Moving the workspace keeps all of its windows and fills the old output.
        core.request("open", "win:studio", "", "studio")
        core.command("move", "workspace", "to", "output", "left", output="built-in")
        active, screens, frames = core.snapshot()
        assert active == ("built-in", "2: Web")
        assert screens["studio"] != "2: Web"
        assert frames["win:left"][0] == frames["win:studio"][0] == "built-in"
        assert "win:right" not in frames

        core.command("workspace", "3")
        assert "win:assigned" in core.snapshot()[2]
        core.command("workspace", "back_and_forth")
        assert core.snapshot()[0] == ("built-in", "2: Web")
        core.command("move", "workspace", "to", "output", "right", output="studio")
        core.request("displays", "built-in")
        core.command("workspace", "number", "2")
        assert core.snapshot()[2]["win:left"][0] == "built-in"


def collapse_flow(executable):
    with Core(executable) as core:
        core.exchange("end-config\t")
        core.request("displays", "single")
        for window in ("a", "b", "c"):
            core.request("open", f"win:{window}", "", "single")
        core.command("split", "v", focus="win:b")
        core.request("focus", "win:b")
        core.request("open", "win:d", "", "single")
        core.request("close", "win:b")
        assert core.snapshot()[2]["win:d"][1:] == ("33333", "0", "33333", "100000")
        core.request("close", "win:c")
        assert core.snapshot()[2]["win:d"][1:] == ("50000", "0", "50000", "100000")
        core.request("close", "win:d")
        core.request("close", "win:a")
        assert not core.snapshot()[2]


def load_bundled_config(core):
    config = Path(__file__).resolve().parents[1] / "config" / "i3.config"
    rows = core.exchange(config.read_text() + "\nend-config\t")
    bindings = {row[1]: row[2:] for row in rows if row[0] == "bind"}
    pins = {row[1]: row[2:] for row in rows if row[0] == "pin"}
    assert ("option", "tabula_animations", "no") in rows
    assert bindings["Mod1+1"] == ("workspace", "1: I")
    assert bindings["Mod1+2"] == ("workspace", "2: II")
    for command in bindings.values():
        if command[0] == "workspace" and ":" in command[1]:
            core.request("declare", command[1])
    return bindings, pins


def configure_displays(core, pins, primary, secondary=""):
    aliases = {"primary": primary, "secondary": secondary}
    core.request("clear-pins")
    for workspace, outputs in pins.items():
        for output in outputs:
            if aliases[output]:
                core.request("pin", workspace, aliases[output])
                break
    core.request("displays", primary, *([secondary] if secondary else []))


def single_display_switch(executable):
    with Core(executable) as core:
        bindings, pins = load_bundled_config(core)
        configure_displays(core, pins, "monitor")
        core.request("open", "win:one", "", "monitor")
        core.request("open", "win:two", "", "monitor")
        original = core.snapshot()
        assert original[0] == ("monitor", "1: I")
        assert set(original[2]) == {"win:one", "win:two"}

        assert core.command(*bindings["Mod1+2"]) == []
        assert core.snapshot() == (("monitor", "2: II"), {"monitor": "2: II"}, {})
        assert core.command(*bindings["Mod1+1"]) == [("raise", "win:two")]
        assert core.snapshot() == original

        core.command(*bindings["Mod1+Shift+2"], hover="win:one")
        assert set(core.snapshot()[2]) == {"win:two"}
        assert core.command(*bindings["Mod1+2"]) == [("raise", "win:one")]
        assert set(core.snapshot()[2]) == {"win:one"}
        core.command(*bindings["Mod1+1"])
        assert set(core.snapshot()[2]) == {"win:two"}


def default_display_split(executable):
    with Core(executable) as core:
        bindings, pins = load_bundled_config(core)
        assert len(pins) == 10
        configure_displays(core, pins, "main", "external")
        assert core.snapshot()[:2] == (
            ("main", "1: I"), {"main": "1: I", "external": "6: VI"}
        )
        for key in "1234567890":
            command = bindings[f"Mod1+{key}"]
            core.command(*command)
            expected = "main" if key in "12345" else "external"
            assert core.snapshot()[0] == (expected, command[1])

        # Sending a window to a hidden pinned workspace leaves the source active.
        core.command(*bindings["Mod1+1"])
        core.request("open", "win:work", "", "main")
        core.command(*bindings["Mod1+Shift+6"], hover="win:work")
        assert core.snapshot()[0] == ("main", "1: I")
        core.command(*bindings["Mod1+6"])
        assert core.snapshot()[2]["win:work"][0] == "external"

        # The active workspace stays accessible when its monitor is unplugged.
        configure_displays(core, pins, "main")
        assert core.snapshot()[0] == ("main", "6: VI")
        assert core.snapshot()[2]["win:work"][0] == "main"
        configure_displays(core, pins, "main", "external")
        assert core.snapshot()[0] == ("external", "6: VI")
        assert core.snapshot()[2]["win:work"][0] == "external"

        # An explicit move overrides the default even after refreshing displays.
        core.command("move", "workspace", "to", "output", "primary", output="main")
        configure_displays(core, pins, "main", "external")
        assert core.snapshot()[0] == ("main", "6: VI")
        assert core.snapshot()[2]["win:work"][0] == "main"


def primary_returns_after_wake(executable):
    for pinned in (False, True):
        with Core(executable) as core:
            if pinned:
                bindings, pins = load_bundled_config(core)
                primary_workspace = bindings["Mod1+3"]
                secondary_workspace = bindings["Mod1+8"]
            else:
                core.exchange("end-config\t")
                pins = {}
                primary_workspace = ("workspace", "3")
                secondary_workspace = ("workspace", "8")

            configure_displays(core, pins, "desk", "built-in")
            core.command(*primary_workspace)
            core.request("open", "win:browser", "", "desk")
            core.request("open", "win:editor", "", "desk")
            core.command("split", "v", focus="win:editor")
            core.request("open", "win:mail", "", "desk")
            core.request("activate", "built-in")
            core.command(*secondary_workspace)
            core.request("open", "win:chat", "", "built-in")
            core.command(*primary_workspace)
            before = core.snapshot()
            assert before[0][0] == "desk"
            assert before[2]["win:chat"][0] == "built-in"
            assert before[2]["win:browser"][0] == "desk"
            assert before[2]["win:editor"][-1] == "50000"

            # The surviving screen can temporarily display the active workspace,
            # even if the primary stays absent past the wake grace period.
            configure_displays(core, pins, "built-in")
            assert core.snapshot()[2]["win:browser"][0] == "built-in"
            configure_displays(core, pins, "built-in")
            configure_displays(core, pins, "desk", "built-in")
            assert core.snapshot() == before


def focus_does_not_retile(executable):
    with Core(executable) as core:
        core.exchange("end-config\t")
        core.request("displays", "main", "external")
        core.request("open", "win:slack", "", "main")
        core.request("open", "win:other", "", "main")
        core.request("open", "win:remote", "", "external")
        _, screens, frames = core.snapshot()

        # Hover focus records the window and its output but leaves all tiles intact.
        core.request("focus", "win:remote")
        assert core.snapshot() == (("external", "2"), screens, frames)
        core.request("focus", "win:slack")
        assert core.snapshot() == (("main", "1"), screens, frames)
        assert core.command("focus", "right", focus="win:slack") == [("raise", "win:other")]
        assert core.snapshot() == (("main", "1"), screens, frames)


def suspended_windows_keep_their_tiles(executable):
    with Core(executable) as core:
        core.exchange("end-config\t")
        core.request("displays", "monitor")
        core.request("open", "win:zen", "", "monitor")
        core.request("open", "win:orbstack", "", "monitor")
        core.command("split", "v", focus="win:orbstack")
        core.request("open", "win:subtile", "", "monitor")
        full = core.snapshot()
        assert full[2]["win:zen"][1:] == ("0", "0", "50000", "100000")

        core.request("suspend", "win:orbstack")
        assert core.snapshot()[2]["win:subtile"][1:] == ("50000", "0", "50000", "100000")
        core.request("suspend", "win:subtile")
        assert core.snapshot()[2] == {"win:zen": ("monitor", "0", "0", "100000", "100000")}
        assert not core.command("focus", "right", focus="win:zen")
        core.command("workspace", "2")
        assert core.command("workspace", "1") == [("raise", "win:zen")]

        core.request("resume", "win:orbstack")
        core.request("resume", "win:subtile")
        assert core.snapshot() == full


if __name__ == "__main__":
    executable = str(Path(sys.argv[1]).resolve())
    workspace_flow(executable)
    collapse_flow(executable)
    single_display_switch(executable)
    default_display_split(executable)
    primary_returns_after_wake(executable)
    focus_does_not_retile(executable)
    suspended_windows_keep_their_tiles(executable)
    print("Pleb core integration passed")
