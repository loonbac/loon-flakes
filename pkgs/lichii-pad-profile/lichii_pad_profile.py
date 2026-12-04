#!/usr/bin/env python3
"""Keep the Lichii/Eden controller profile in `qt-config.ini`.

Lichii (Eden) regenerates `player_0_*` bindings from the SDL mapping table
embedded in its binary every time it closes the configuration, so bindings
written by hand are lost and freshly saved ones only persist because the
emulator itself wrote them with `pad:N`. This script re-applies the profile the
user verified in game, touching only those keys.

Design constraints:

* Only the profile keys are touched; every other line is preserved byte for
  byte and profile lines keep their position.
* A no-op run writes nothing: a systemd path unit watches the file, so
  rewriting it on every trigger would loop.
* Nothing is written while Lichii or Eden is running: the emulator would
  overwrite the file from its own in-memory state when it exits.
* The previous content is copied to `qt-config.ini.last-good` before the first
  change of a run, and the file is replaced atomically with its mode intact.

Exit codes: 0 on success (including the running-emulator no-op), 1 when the
file is missing, cannot be written, or `--check` finds a mismatch.
"""

import argparse
import os
import shutil
import stat
import subprocess
import sys
import tempfile
from pathlib import Path

DEFAULT_FILE = Path.home() / ".config" / "lichii" / "qt-config.ini"

# Section of the Qt INI that holds the controller bindings.
CONTROLS_SECTION = "Controls"

BACKUP_SUFFIX = ".last-good"

# Process names that must never be touched while running: Lichii ships the
# Eden CLI, and both appear in the emulator's command line.
EMULATOR_PATTERNS = ("lichii", "eden")

# Fragments that identify this tool in a command line. `pgrep -f lichii`
# matches the wrapper and the script themselves, so their own process chain is
# skipped instead of reported as a running emulator.
OWN_PROCESS_MARKERS = ("lichii-pad-profile", "lichii_pad_profile")

# The mapping the user set from the Lichii UI and verified in game: `+`/`-` on
# indices 11/15, `Home` on 12, stick clicks on 13/14, shoulders on 6/7, ZL/ZR as
# axes 4/5, and the right stick on axes 2/3. Verbatim, one line per key.
PROFILE_LINES = (
    "player_0_button_a=engine:sdl,guid:050000005e040000fd02000003090000,port:0,pad:0,button:0",
    "player_0_button_b=engine:sdl,guid:050000005e040000fd02000003090000,port:0,pad:0,button:1",
    "player_0_button_x=engine:sdl,guid:050000005e040000fd02000003090000,port:0,pad:0,button:3",
    "player_0_button_y=engine:sdl,guid:050000005e040000fd02000003090000,port:0,pad:0,button:4",
    "player_0_button_l=engine:sdl,guid:050000005e040000fd02000003090000,port:0,pad:0,button:6",
    "player_0_button_r=engine:sdl,guid:050000005e040000fd02000003090000,port:0,pad:0,button:7",
    "player_0_button_zl=engine:sdl,guid:050000005e040000fd02000003090000,threshold:0.500000,port:0,pad:0,axis:4",
    "player_0_button_zr=engine:sdl,guid:050000005e040000fd02000003090000,threshold:0.500000,port:0,pad:0,axis:5",
    "player_0_button_plus=engine:sdl,guid:050000005e040000fd02000003090000,port:0,button:11",
    "player_0_button_minus=engine:sdl,guid:050000005e040000fd02000003090000,port:0,button:15",
    "player_0_button_home=engine:sdl,guid:050000005e040000fd02000003090000,port:0,button:12",
    "player_0_button_lstick=engine:sdl,guid:050000005e040000fd02000003090000,port:0,button:13",
    "player_0_button_rstick=engine:sdl,guid:050000005e040000fd02000003090000,port:0,button:14",
    "player_0_lstick=engine:sdl,guid:050000005e040000fd02000003090000,axis_x:0,offset_x:-0.099796,invert_y:+,port:0,axis_y:1,offset_y:0.084292,invert_x:+",
    "player_0_rstick=engine:sdl,guid:050000005e040000fd02000003090000,axis_x:2,offset_x:-0.052339,invert_y:+,port:0,axis_y:3,offset_y:0.072420,invert_x:+",
)

PROFILE = tuple(line.split("=", 1) for line in PROFILE_LINES)


def log(message):
    print(f"lichii-pad-profile: {message}", file=sys.stderr)


# --------------------------------------------------------------------------
# Running-emulator guard
# --------------------------------------------------------------------------


def matching_pids(pattern):
    """PIDs whose full command line matches `pattern`, via `pgrep -f`."""
    result = subprocess.run(
        ["pgrep", "-f", pattern],
        stdout=subprocess.PIPE,
        stderr=subprocess.DEVNULL,
        text=True,
        check=False,
    )
    if result.returncode != 0:
        return []
    return [int(line) for line in result.stdout.split() if line.isdigit()]


def is_own_process(pid):
    """True when `pid` belongs to this tool rather than to the emulator."""
    if pid == os.getpid():
        return True
    try:
        with open(f"/proc/{pid}/cmdline", "rb") as handle:
            command = handle.read().replace(b"\x00", b" ").decode("utf-8", "replace")
    except OSError:
        return False
    return any(marker in command for marker in OWN_PROCESS_MARKERS)


def emulator_running(patterns=EMULATOR_PATTERNS, pids=matching_pids):
    """Name of the first running emulator process, or None."""
    for pattern in patterns:
        for pid in pids(pattern):
            if is_own_process(pid):
                continue
            return pattern
    return None


# --------------------------------------------------------------------------
# Rewriting
# --------------------------------------------------------------------------


def _section_of(line):
    stripped = line.strip()
    if stripped.startswith("[") and stripped.endswith("]"):
        return stripped[1:-1]
    return None


def _controls_insert_index(lines):
    """Index where missing keys go: end of the [Controls] section content."""
    header = None
    for index, line in enumerate(lines):
        if _section_of(line) == CONTROLS_SECTION:
            header = index
            break
    if header is None:
        return None
    end = len(lines)
    for index in range(header + 1, len(lines)):
        if _section_of(lines[index]) is not None:
            end = index
            break
    while end > header + 1 and not lines[end - 1].strip():
        end -= 1
    return end


def rewrite(text, profile=PROFILE):
    """Return `text` with `profile` applied, or None when it already matches."""
    targets = dict(profile)
    lines = text.splitlines(keepends=True)
    output = []
    found = set()
    section = None

    for line in lines:
        section = _section_of(line) or section
        body = line.rstrip("\r\n")
        key = body.partition("=")[0]
        if section == CONTROLS_SECTION and "=" in body and key in targets:
            output.append(f'{key}="{targets[key]}"{line[len(body):]}')
            found.add(key)
            continue
        output.append(line)

    missing = [key for key, _ in profile if key not in found]
    if missing:
        added = [f'{key}="{targets[key]}"\n' for key in missing]
        index = _controls_insert_index(output)
        if index is None:
            if output and not output[-1].endswith("\n"):
                output[-1] += "\n"
            output.append(f"[{CONTROLS_SECTION}]\n")
            output.extend(added)
        else:
            if index > 0 and not output[index - 1].endswith("\n"):
                output[index - 1] += "\n"
            output[index:index] = added

    updated = "".join(output)
    return None if updated == text else updated


# --------------------------------------------------------------------------
# File operations
# --------------------------------------------------------------------------


def backup_path(path):
    return path.with_name(path.name + BACKUP_SUFFIX)


def _write_atomic(path, text):
    mode = stat.S_IMODE(path.stat().st_mode)
    handle, temporary = tempfile.mkstemp(
        dir=str(path.parent), prefix=f".{path.name}.", suffix=".tmp"
    )
    try:
        with os.fdopen(handle, "wb") as stream:
            stream.write(text.encode("utf-8", "surrogateescape"))
            stream.flush()
            os.fsync(stream.fileno())
        os.chmod(temporary, mode)
        os.replace(temporary, path)
    except BaseException:
        try:
            os.unlink(temporary)
        except OSError:
            pass
        raise


def apply(path, profile=PROFILE):
    """Apply the profile in place. Returns True when the file was written."""
    path = Path(path)
    original = path.read_bytes().decode("utf-8", "surrogateescape")
    updated = rewrite(original, profile)
    if updated is None:
        return False
    # Last known-good copy before the first change of this run: if the new
    # content ever turns out wrong, the recovery is a plain `cp` back.
    shutil.copy2(path, backup_path(path))
    _write_atomic(path, updated)
    return True


# --------------------------------------------------------------------------
# Command line
# --------------------------------------------------------------------------


def parse_args(argv=None):
    parser = argparse.ArgumentParser(
        prog="lichii-pad-profile",
        description="Re-apply the verified Lichii/Eden controller profile.",
    )
    parser.add_argument(
        "--file",
        type=Path,
        default=DEFAULT_FILE,
        help=f"config to patch (default: {DEFAULT_FILE})",
    )
    parser.add_argument(
        "--check",
        action="store_true",
        help="only report whether the profile matches; exit 1 when it does not",
    )
    return parser.parse_args(argv)


def main(argv=None, running=emulator_running):
    args = parse_args(argv)
    path = Path(args.file)

    if not path.is_file():
        log(f"no such file: {path}")
        return 1

    text = path.read_bytes().decode("utf-8", "surrogateescape")
    if rewrite(text) is None:
        if args.check:
            print(f"lichii-pad-profile: profile matches {path}")
        else:
            log(f"profile already applied to {path}")
        return 0

    if args.check:
        print(f"lichii-pad-profile: profile does not match {path}")
        return 1

    running_pattern = running()
    if running_pattern:
        log(
            f"{running_pattern} is running; leaving {path} untouched "
            "so the emulator's own save wins"
        )
        return 0

    apply(path)
    log(f"profile applied to {path} (previous content in {backup_path(path)})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
