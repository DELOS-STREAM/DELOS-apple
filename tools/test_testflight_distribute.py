"""Tests of the TestFlight public signal: python3 tools/test_testflight_distribute.py. No network, no background process."""
import contextlib
import importlib.util
import io
import subprocess
import sys
import unittest
from pathlib import Path
from unittest import mock

sys.dont_write_bytecode = True
_spec = importlib.util.spec_from_file_location("distribute", Path(__file__).with_name("testflight-distribute.py"))
distribute = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(distribute)

WANTED = {"IOS", "TV_OS"}
GROUP = "DELOS testers"


class AppStoreConnect:
    """Answers like the two endpoints for one build: {platform: (version, external state, external groups, expired)}."""

    def __init__(self, **platforms):
        self.platforms = platforms

    def call(self, method, path):
        if path.startswith("/v1/betaGroups?filter[builds]="):
            _, _, groups, _ = self.platforms[path.rpartition("=")[2]]
            return {"data": [{"attributes": {"name": "DELOS team", "isInternalGroup": True}}]
                    + [{"attributes": {"name": name, "isInternalGroup": False}} for name in groups]}
        data, included = [], []
        for platform, (version, state, _, expired) in self.platforms.items():
            data.append({"id": platform, "attributes": {"expired": expired}, "relationships": {
                "preReleaseVersion": {"data": {"id": platform}}, "buildBetaDetail": {"data": {"id": platform}}}})
            included.append({"type": "preReleaseVersions", "id": platform, "attributes": {"version": version, "platform": platform}})
            included.append({"type": "buildBetaDetails", "id": platform, "attributes": {"externalBuildState": state}})
        return {"data": data, "included": included}


def build(state="IN_BETA_TESTING", version="1.7.4", groups=(GROUP,), expired=False):
    return version, state, groups, expired


class PublicVersionTest(unittest.TestCase):
    def look(self, **platforms):
        return distribute.public_version(AppStoreConnect(**platforms), "10704", WANTED, GROUP)

    def test_public_only_when_every_platform_is_open_to_the_external_group(self):
        self.assertEqual(("1.7.4", "IOS IN_BETA_TESTING, TV_OS IN_BETA_TESTING"), self.look(IOS=build(), TV_OS=build()))
        for other in ("WAITING_FOR_BETA_REVIEW", "IN_BETA_REVIEW", "BETA_APPROVED", "READY_FOR_BETA_SUBMISSION", "BETA_REJECTED"):
            version, text = self.look(IOS=build(), TV_OS=build(other))
            self.assertIsNone(version)
            self.assertIn(f"TV_OS {other}", text)

    def test_a_missing_platform_an_internal_build_and_mixed_versions_are_not_public(self):
        self.assertEqual((None, "IOS IN_BETA_TESTING, TV_OS NOT_UPLOADED"), self.look(IOS=build()))
        self.assertIsNone(self.look(IOS=build(), TV_OS=build(groups=()))[0])
        self.assertIsNone(self.look(IOS=build(), TV_OS=build(version="1.7.3"))[0])
        self.assertIsNone(self.look(IOS=build(), TV_OS=build(expired=True))[0])


class WaitPublicTest(unittest.TestCase):
    def wait(self, answers, told=(0,)):
        """[answers]: what public_version gives or raises at each question. Returns the exit code, the commands, the waits."""
        runs = [subprocess.CompletedProcess([], code, "", "") if isinstance(code, int) else code for code in told]
        with mock.patch.object(distribute, "public_version", side_effect=answers), \
                mock.patch.object(distribute.subprocess, "run", side_effect=runs) as run, \
                mock.patch.object(distribute.time, "sleep") as sleep, contextlib.redirect_stdout(io.StringIO()):
            code = distribute.wait_public(None, "10704", WANTED, GROUP, "ssh host 'bot release'")
        return code, [call.args[0] for call in run.call_args_list], sleep.call_count

    def test_tells_the_bot_once_with_version_and_build(self):
        waiting = (None, "IOS IN_BETA_TESTING, TV_OS IN_BETA_REVIEW")
        self.assertEqual((0, [["ssh", "host", "bot release", "1.7.4", "--testflight", "10704"]], 2),
                         self.wait([waiting, waiting, ("1.7.4", "public")]))

    def test_goes_on_after_a_failed_question(self):
        failures = [distribute.ApiError(500, "down"), distribute.urllib.error.URLError("offline"), TimeoutError()]
        code, commands, waits = self.wait([*failures, ("1.7.4", "public")])
        self.assertEqual((0, 1, 3), (code, len(commands), waits))

    def test_tells_again_until_the_bot_has_stored_it(self):
        code, commands, _ = self.wait([("1.7.4", "public")] * 3, told=(255, subprocess.TimeoutExpired("ssh", 180), 0))
        self.assertEqual((0, 3), (code, len(commands)))

    def test_an_expired_build_ends_the_wait_untold(self):
        self.assertEqual((1, [], 0), self.wait([(None, "IOS EXPIRED, TV_OS EXPIRED")]))


class EarlierWatchTest(unittest.TestCase):
    def ended(self, pid_file, command):
        """The processes stopped when the pid file holds [pid_file] and that process runs [command]."""
        path = mock.Mock(read_text=mock.Mock(side_effect=FileNotFoundError if pid_file is None else [pid_file]))
        with mock.patch.object(distribute, "PID_FILE", path), mock.patch.object(distribute.os, "kill") as kill, \
                mock.patch.object(distribute.subprocess, "run", return_value=subprocess.CompletedProcess([], 0, command, "")):
            distribute.end_earlier_watch()
        return [call.args[0] for call in kill.call_args_list]

    def test_stops_only_a_watch_and_never_a_process_that_got_its_number(self):
        self.assertEqual([42], self.ended("42\n", "python3 /x/tools/testflight-distribute.py 10704 --wait-public --platforms IOS"))
        self.assertEqual([], self.ended("42\n", "/usr/bin/some-other-program"))
        self.assertEqual([], self.ended("42\n", ""))
        self.assertEqual([], self.ended(None, ""))


if __name__ == "__main__":
    unittest.main()
