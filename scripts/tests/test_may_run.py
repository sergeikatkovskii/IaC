"""Which of GitHub's jobs the small machine takes (modules/way-in/files/may-run.sh, tcm KAT-688 FR14).

GitHub's runner asks the script before a job's first step. A no that only fails isn't enough: the
runner then still runs every step that says `if: always()`. So the script ends the runner's worker,
and these tests stand in for that worker: they start the script as it does, and look whether the
worker lives to run the next step. scripts/try_the_runner.py asks GitHub's own runner the same.
"""

import concurrent.futures
import os
import pathlib
import signal
import subprocess
import sys
import tempfile
import threading
import time
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "modules/way-in/files/may-run.sh"

OURS = "sergeikatkovskii/tcm"
STAGING = [f"{OURS}/.github/workflows/{name}@refs/heads/*" for name in ("deploy.yml", "first-boot.yml")]
PRODUCTION = [f"{OURS}/.github/workflows/{name}@refs/heads/main" for name in ("release-production.yml", "first-boot-production.yml")]

# GitHub's worker, as far as the script can tell: it starts the script by bash, and reads what it
# prints. A script that fails is one failed step, and a step that asks for it runs all the same.
WORKER = """
import subprocess, sys
done = subprocess.run(["bash", "-e", *sys.argv[1:]], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
print(done.stdout, end="", flush=True)
print("a step that runs whatever happened", flush=True)
sys.exit(done.returncode)
"""


class Asked:
    def __init__(self, code, said, noted):
        self.code, self.said, self.noted = code, said, noted
        self.ended = code == -signal.SIGKILL
        self.went_on = "a step that runs whatever happened" in said


def ask(may_run, ref, event="workflow_dispatch", repository=OURS, update=None, had_a_job=False, left_out=(), sends=(), listed=True, logger_fails=False):
    """One job. `update`: None before the first one since the machine's start, or whether one is
    `done` or `runs`. `sends`: signals that a job somebody cancels gets while it is asked."""
    with tempfile.TemporaryDirectory() as folder:
        place = pathlib.Path(folder)
        for name in ("run", "bin"):
            (place / name).mkdir()
        if had_a_job:
            (place / "run" / "had-a-job").mkdir()
        says = "# A remark.\n\n" + "".join(f"{one}\n" for one in may_run)
        if sends:
            os.mkfifo(place / "list")
        elif listed:
            (place / "list").write_text(says)
        if update:
            (place / "lock").touch()

        def stand_in(name, body):
            (place / "bin" / name).write_text(f"#!/bin/bash\n{body}\n")
            (place / "bin" / name).chmod(0o755)

        stand_in("logger", f"echo \"$*\" >> '{place}/noted'; exit {int(logger_fails)}")
        # A Mac has no flock. In this one an update ends as soon as somebody waits for it. As the real
        # one, it can't make the lock itself where only root may write.
        stand_in("flock", (
            f"echo \"$*\" >> '{place}/asked'\n"
            f"[ -e '{place}/lock' ] || exit 66\n"
            f"case \"$*\" in\n"
            f"  '--shared --nonblock {place}/lock true') exit {int(update == 'runs')} ;;\n"
            f"  '--shared {place}/lock true') echo 'the update has ended' ;;\n"
            f"  *) exit 64 ;;\n"
            f"esac"))
        env = {
            "PATH": f"{place / 'bin'}{os.pathsep}/usr/bin{os.pathsep}/bin", "RUNTIME_DIRECTORY": str(place / "run"),
            "GITHUB_REPOSITORY": repository, "GITHUB_EVENT_NAME": event, "GITHUB_WORKFLOW_REF": ref}
        worker = subprocess.Popen(
            [sys.executable, "-c", WORKER, str(SCRIPT), str(place / "list"), str(place / "lock")], stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT, text=True, env={k: v for k, v in env.items() if k not in left_out}, start_new_session=True)

        def cancel():
            # A pipe's two ends wait for each other: whoever gets it open knows that the script reads its list.
            with open(place / "list", "w") as there:
                for one in sends:
                    subprocess.run(["pkill", f"-{one}", "-P", str(worker.pid)], check=False)
                time.sleep(0.3)
                (place / "again").write_text(says)
                os.replace(place / "again", place / "list")  # a refusal reads it a second time
                there.write(says)

        if sends:
            threading.Thread(target=cancel, daemon=True).start()
        try:
            said = worker.communicate(timeout=15)[0]
        except subprocess.TimeoutExpired:
            os.killpg(worker.pid, signal.SIGKILL)
            raise
        noted = (place / "noted").read_text() if (place / "noted").exists() else ""
        asked = Asked(worker.returncode, said, noted)
        asked.update = (place / "asked").read_text().splitlines() if (place / "asked").exists() else []
        asked.marked = (place / "run" / "had-a-job").is_dir()
        return asked


def of(name, ref="refs/heads/main", repository=OURS):
    return f"{repository}/.github/workflows/{name}@{ref}"


class WhoMayRun(unittest.TestCase):
    def all_of(self, asks, check):
        """Side by side: each is a few programs that wait for one another."""
        with concurrent.futures.ThreadPoolExecutor(8) as pool:
            waits = [(words, given, pool.submit(ask, *words, **given)) for words, given in asks]
        for words, given, wait in waits:
            with self.subTest(ref=words[1], **given):
                check(wait.result())

    def goes_on(self, asked):
        self.assertEqual(asked.code, 0, asked.said)
        self.assertTrue(asked.went_on, asked.said)
        self.assertNotIn("::error::", asked.said)

    def is_refused(self, asked):
        self.assertTrue(asked.ended, f"the worker lives: {asked.code} {asked.said}")
        self.assertFalse(asked.went_on, asked.said)
        self.assertEqual(len(asked.noted.splitlines()), 1, asked.noted)

    def test_each_line_of_the_table_passes(self):
        self.all_of([
            ((STAGING, of("deploy.yml")), {}),
            ((STAGING, of("deploy.yml", "refs/heads/mvp_1")), {}),
            ((STAGING, of("first-boot.yml", "refs/heads/a/branch-with.all@of_it")), {}),
            ((PRODUCTION, of("release-production.yml")), {}),
            ((PRODUCTION, of("first-boot-production.yml")), {}),
        ], self.goes_on)

    def test_every_other_workflow_is_refused(self):
        self.all_of([
            ((STAGING, of("test.yml")), {}),
            ((STAGING, of("onto-staging.yml")), {}),
            ((STAGING, of("release-production.yml")), {}),
            ((PRODUCTION, of("deploy.yml")), {}),
            ((PRODUCTION, of("onto-production.yml")), {}),
        ], self.is_refused)

    def test_productions_from_another_branch_is_refused(self):
        self.all_of([((PRODUCTION, of("release-production.yml", ref)), {}) for ref in (
            "refs/heads/mvp_1", "refs/heads/main2", "refs/heads/main/x", "refs/tags/main", "refs/pull/7/merge", "refs/heads/", "refs/heads/*", "")],
            self.is_refused)

    def test_what_nobody_pressed_is_refused(self):
        self.all_of([((STAGING, of("deploy.yml")), {"event": event}) for event in (
            "push", "schedule", "pull_request", "pull_request_target", "workflow_run", "repository_dispatch", "workflow_dispatch ", "")], self.is_refused)

    def test_another_repository_is_refused(self):
        """A copy of ours has the same files under another name."""
        self.all_of([
            ((STAGING, of("deploy.yml", repository="somebody/tcm")), {"repository": "somebody/tcm"}),
            ((STAGING, of("deploy.yml", repository="somebody/tcm")), {}),
            ((STAGING, of("deploy.yml")), {"repository": "somebody/tcm"}),
            ((STAGING, of("deploy.yml", repository="sergeikatkovskii/tcm2")), {"repository": "sergeikatkovskii/tcm2"}),
        ], self.is_refused)

    def test_a_name_that_only_begins_like_ours_is_refused(self):
        self.all_of([
            ((STAGING, of("deploy.yml.yml")), {}),
            ((STAGING, of("deploy.yaml")), {}),
            ((STAGING, of("deploy-all.yml")), {}),
            ((STAGING, of("x/deploy.yml")), {}),
            ((STAGING, "x" + of("deploy.yml")), {}),
            ((STAGING, of("deploy?yml")), {}),
            ((STAGING, of("deploy.yml", "refs/tags/v1")), {}),
            ((STAGING, of("deploy.yml", "refs/pull/7/merge")), {}),
            ((STAGING, of("deploy.yml", "refs/heads/")), {}),
            ((STAGING, of("deploy.yml") + "\n" + of("test.yml")), {}),
        ], self.is_refused)

    def test_what_nobody_can_say_is_refused(self):
        self.all_of([
            ((STAGING, ""), {}),
            ((STAGING, of("deploy.yml")), {"left_out": ("GITHUB_WORKFLOW_REF",)}),
            ((STAGING, of("deploy.yml")), {"left_out": ("GITHUB_EVENT_NAME",)}),
            ((STAGING, of("deploy.yml")), {"left_out": ("GITHUB_REPOSITORY",)}),
            ((STAGING, of("deploy.yml")), {"listed": False}),
            (([], of("deploy.yml")), {}),
            ((["#" + STAGING[0]], of("deploy.yml")), {}),
        ], self.is_refused)

    def test_a_refusal_says_what_was_refused_and_what_runs_here(self):
        """In the machine's journal. What GitHub's page shows of it is up to GitHub's own runner."""
        noted = ask(STAGING, of("test.yml", "refs/heads/x"), event="push").noted
        for words in ("push", of("test.yml", "refs/heads/x"), "deploy.yml", "first-boot.yml", "Nothing of it was run"):
            self.assertIn(words, noted)

    @unittest.skipUnless(pathlib.Path("/proc/self/fd").exists(), "only Linux lets a program write into another's output")
    def test_and_the_person_who_waits_reads_the_same(self):
        """GitHub's runner makes the job's error of what its worker had printed, and the worker is gone."""
        said = ask(STAGING, of("test.yml")).said
        self.assertIn(f"This machine takes no such job (workflow_dispatch, {of('test.yml')}). Nothing of it was run.", said)

    def test_a_no_ends_the_job_even_if_the_journal_takes_no_word(self):
        """The runner starts the script by `bash -e`, under which one line that fails ends it."""
        self.is_refused(ask(STAGING, of("test.yml"), logger_fails=True))

    def test_words_of_a_job_make_no_command(self):
        """What it repeats is a name that somebody else chose. GitHub reads each line of a log."""
        noted = ask(STAGING, "x\n::warning::a line of its own\r\n$(touch /tmp/no)").noted
        self.assertEqual(len(noted.splitlines()), 1, noted)
        self.assertNotIn("\r", noted)

    def test_a_job_that_is_cancelled_is_refused_all_the_same(self):
        """Cancelling sends the script SIGINT and then SIGTERM. One that died of it would be a step
        that failed, and the next would run."""
        self.all_of([((STAGING, of("test.yml")), {"sends": sent}) for sent in (("INT",), ("TERM",), ("INT", "TERM", "HUP"))], self.is_refused)

    def test_and_from_its_first_line_on(self):
        """Whoever cancels at the right moment would get past it before that line."""
        lines = [line for line in SCRIPT.read_text().splitlines() if line and not line.startswith("#")]
        self.assertEqual(lines[0], "trap '' INT TERM HUP")


class ItsUpdate(unittest.TestCase):
    """way-in-update.service holds a lock for as long as it runs. A job waits for that."""

    def test_a_job_waits_for_the_machines_own_update(self):
        asked = ask(STAGING, of("deploy.yml"), update="runs")
        self.assertEqual(asked.code, 0, asked.said)
        self.assertEqual(asked.said.splitlines(), [
            "The machine takes its updates. The job starts after them.", "the update has ended", "a step that runs whatever happened"])

    def test_and_is_told_nothing_when_none_runs(self):
        for update in ("done", None):
            with self.subTest(update=update):
                asked = ask(STAGING, of("deploy.yml"), update=update)
                self.assertEqual((asked.code, asked.said), (0, "a step that runs whatever happened\n"))

    def test_one_that_is_refused_waits_for_nothing(self):
        asked = ask(STAGING, of("test.yml"), update="runs")
        self.assertEqual(asked.update, [])
        self.assertTrue(asked.ended)


class OneJobForEachStart(unittest.TestCase):
    """GitHub's runner is told to take one job and end, and systemd starts it anew. If a later
    version of it no longer listens to that, somebody should read it on the run's page."""

    def test_the_first_one_leaves_a_mark(self):
        asked = ask(STAGING, of("deploy.yml"))
        self.assertTrue(asked.marked)
        self.assertNotIn("::warning::", asked.said)

    def test_the_next_one_is_told_and_goes_on(self):
        asked = ask(STAGING, of("deploy.yml"), had_a_job=True)
        self.assertEqual(asked.code, 0, asked.said)
        self.assertEqual(asked.said.count("::warning::"), 1, asked.said)

    def test_a_refused_one_leaves_none(self):
        self.assertFalse(ask(STAGING, of("test.yml")).marked)


if __name__ == "__main__":
    unittest.main()
