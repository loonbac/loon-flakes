#!/usr/bin/env python3
"""Unit tests for the Lichii/Eden controller profile keeper."""

import io
import os
import shutil
import stat
import tempfile
import unittest
import unittest.mock
from contextlib import redirect_stderr, redirect_stdout
from pathlib import Path

import lichii_pad_profile as keeper


# The profile the user set from the Lichii UI and verified in game, copied
# verbatim. Kept literal on purpose: a typo in the package would be caught here.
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
VALUES = dict(PROFILE)


def quoted(key):
    return f'{key}="{VALUES[key]}"'


# A slice of a real qt-config.ini: a stale profile, an unrelated key inside the
# section, a key that only exists in another section, and the `\default` line
# Lichii writes next to every value.
FIXTURE = (
    "[Renderer]\n"
    "backend=vulkan\n"
    'player_0_button_x="fuera de Controls, no se toca"\n'
    "\n"
    "[Controls]\n"
    'player_0_button_a="engine:sdl,guid:050000005e040000fd02000003090000,port:0,pad:0,button:9"\n'
    "player_0_button_b\\default=false\n"
    'player_0_button_b="stale-b"\n'
    'player_0_button_l="stale-l"\n'
    "player_0_deadzone=0.250000\n"
    "\n"
    "[Miscellaneous]\n"
    'player_0_button_a="otra seccion, no se toca"\n'
)

# Lines missing from the fixture, appended in profile order at the end of the
# [Controls] section, before the next section header.
APPENDED = "\n".join(
    quoted(key)
    for key in VALUES
    if key not in {"player_0_button_a", "player_0_button_b", "player_0_button_l"}
) + "\n"

EXPECTED = (
    "[Renderer]\n"
    "backend=vulkan\n"
    'player_0_button_x="fuera de Controls, no se toca"\n'
    "\n"
    "[Controls]\n"
    f'{quoted("player_0_button_a")}\n'
    "player_0_button_b\\default=false\n"
    f'{quoted("player_0_button_b")}\n'
    f'{quoted("player_0_button_l")}\n'
    "player_0_deadzone=0.250000\n"
    f"{APPENDED}"
    "\n"
    "[Miscellaneous]\n"
    'player_0_button_a="otra seccion, no se toca"\n'
)


def no_emulator():
    """Injected process check: nothing is running."""
    return None


class KeeperTestCase(unittest.TestCase):
    def setUp(self):
        self.directory = Path(tempfile.mkdtemp(prefix="lichii-pad-profile-"))
        self.addCleanup(shutil.rmtree, self.directory, True)
        self.path = self.directory / "qt-config.ini"
        self.path.write_text(FIXTURE, encoding="utf-8")
        self.backup = self.directory / "qt-config.ini.last-good"

    def run_main(self, argv, running=no_emulator):
        out, err = io.StringIO(), io.StringIO()
        with redirect_stdout(out), redirect_stderr(err):
            code = keeper.main(argv, running=running)
        return code, out.getvalue(), err.getvalue()


class ProfileTest(KeeperTestCase):
    def test_profile_is_the_fifteen_verified_bindings(self):
        self.assertEqual(keeper.PROFILE_LINES, PROFILE_LINES)
        self.assertEqual(len(keeper.PROFILE_LINES), 15)

    def test_apply_rewrites_the_profile_in_place_and_keeps_every_other_line(self):
        self.assertFalse(self.backup.exists())

        self.assertTrue(keeper.apply(self.path))

        self.assertEqual(self.path.read_text(encoding="utf-8"), EXPECTED)
        self.assertEqual(self.backup.read_text(encoding="utf-8"), FIXTURE)

    def test_second_apply_does_not_touch_the_file(self):
        self.assertTrue(keeper.apply(self.path))
        before = os.stat(self.path)

        self.assertFalse(keeper.apply(self.path))

        after = os.stat(self.path)
        self.assertEqual(after.st_mtime_ns, before.st_mtime_ns)
        self.assertEqual(after.st_ino, before.st_ino)

    def test_rewrite_is_idempotent_on_its_own_output(self):
        self.assertIsNone(keeper.rewrite(EXPECTED))
        self.assertIsNotNone(keeper.rewrite(FIXTURE))

    def test_write_is_atomic_and_keeps_the_file_mode(self):
        os.chmod(self.path, 0o600)
        temporary = []

        original_replace = os.replace

        def recording_replace(source, target):
            temporary.append(Path(source))
            self.assertEqual(Path(source).parent, self.path.parent)
            return original_replace(source, target)

        with unittest.mock.patch.object(keeper.os, "replace", recording_replace):
            self.assertTrue(keeper.apply(self.path))

        self.assertEqual(len(temporary), 1)
        self.assertFalse(temporary[0].exists())
        self.assertEqual(stat.S_IMODE(os.stat(self.path).st_mode), 0o600)

    def test_missing_keys_are_appended_to_the_controls_section(self):
        self.path.write_text("[Controls]\nplayer_0_deadzone=0.1\n[Miscellaneous]\nkeep=1\n", encoding="utf-8")

        self.assertTrue(keeper.apply(self.path))

        lines = self.path.read_text(encoding="utf-8").splitlines()
        self.assertEqual(lines[0], "[Controls]")
        self.assertEqual(lines[1], "player_0_deadzone=0.1")
        self.assertEqual(lines[2 : 2 + 15], [quoted(key) for key, _ in PROFILE])
        self.assertEqual(lines[2 + 15 :], ["[Miscellaneous]", "keep=1"])


class CommandLineTest(KeeperTestCase):
    def test_default_action_applies_the_profile(self):
        code, out, err = self.run_main(["--file", str(self.path)])

        self.assertEqual(code, 0)
        self.assertEqual(self.path.read_text(encoding="utf-8"), EXPECTED)
        self.assertIn("applied", err)

    def test_no_op_run_does_not_rewrite_and_does_not_back_up(self):
        self.assertTrue(keeper.apply(self.path))
        before = os.stat(self.path)

        code, out, err = self.run_main(["--file", str(self.path)])

        self.assertEqual(code, 0)
        self.assertEqual(os.stat(self.path).st_ino, before.st_ino)
        self.assertIn("already applied", err)

    def test_check_exits_zero_when_the_profile_matches(self):
        self.assertTrue(keeper.apply(self.path))

        code, out, err = self.run_main(["--check", "--file", str(self.path)])

        self.assertEqual(code, 0)
        self.assertIn("matches", out)

    def test_check_exits_one_when_the_profile_does_not_match(self):
        code, out, err = self.run_main(["--check", "--file", str(self.path)])

        self.assertEqual(code, 1)
        self.assertIn("does not match", out)
        self.assertEqual(self.path.read_text(encoding="utf-8"), FIXTURE)

    def test_check_does_not_back_up_or_write(self):
        before = os.stat(self.path)

        self.run_main(["--check", "--file", str(self.path)])

        self.assertEqual(self.path.read_text(encoding="utf-8"), FIXTURE)
        self.assertEqual(os.stat(self.path).st_ino, before.st_ino)
        self.assertFalse(self.backup.exists())

    def test_running_emulator_leaves_the_file_untouched(self):
        before = os.stat(self.path)

        code, out, err = self.run_main(
            ["--file", str(self.path)], running=lambda: "lichii"
        )

        self.assertEqual(code, 0)
        self.assertIn("lichii", err)
        self.assertEqual(self.path.read_text(encoding="utf-8"), FIXTURE)
        self.assertEqual(os.stat(self.path).st_ino, before.st_ino)
        self.assertFalse(self.backup.exists())

    def test_missing_file_is_reported_without_creating_anything(self):
        missing = self.directory / "absent.ini"

        code, out, err = self.run_main(["--file", str(missing)])

        self.assertEqual(code, 1)
        self.assertIn("no such file", err)
        self.assertFalse(missing.exists())
        self.assertFalse((self.directory / "absent.ini.last-good").exists())


class ProcessCheckTest(unittest.TestCase):
    def test_own_process_is_ignored(self):
        # The wrapper and the script carry "lichii" in their command line, so
        # pgrep -f matches them; the guard must not trip on itself.
        self.assertTrue(keeper.is_own_process(os.getpid()))

    def test_first_matching_pattern_is_reported(self):
        seen = []

        def fake_pids(pattern):
            seen.append(pattern)
            return [4242] if pattern == "eden" else []

        with unittest.mock.patch.object(keeper, "is_own_process", lambda pid: False):
            self.assertEqual(keeper.emulator_running(pids=fake_pids), "eden")
        self.assertEqual(seen, ["lichii", "eden"])

    def test_foreign_processes_do_not_match(self):
        self.assertIsNone(keeper.emulator_running(pids=lambda pattern: []))


if __name__ == "__main__":
    unittest.main()
