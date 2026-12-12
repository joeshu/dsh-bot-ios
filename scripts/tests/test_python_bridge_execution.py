"""Exercise the exact runner embedded in the native Python bridge."""
import ast
import os
from pathlib import Path
import re
import sys
import tempfile
import unittest


class RunnerTests(unittest.TestCase):
    def setUp(self):
        path = Path(__file__).resolve().parents[2] / "ios/Sources/Runtime/EmbeddedPythonBridge.c"
        source = path.read_text().split("static const char *SANDBOX_RUNNER_PY =", 1)[1]
        source = source.split(";\n\nstatic int ensure_python", 1)[0]
        namespace = {}
        exec("".join(ast.literal_eval(s) for s in re.findall(r'^    (".*")', source, re.M)), namespace)
        self.execute = namespace["__dsbot_run"]

    def test_workspace_restored_on_exception_and_repl_kept(self):
        cwd, paths = os.getcwd(), sys.path[:]
        previous = [os.getenv(k) for k in ("WORKSPACE", "DSH_WORKSPACE")]
        with tempfile.TemporaryDirectory() as root:
            args = dict(workspace_dir=root, session_id="a", stateful=True)
            out, err = self.execute("import os\nx = 3\nos.chdir('..')\nraise ValueError('broken')", **args)
            self.assertIn("ValueError: broken", err)
            self.assertEqual(os.getcwd(), cwd)
            self.assertEqual(sys.path, paths)
            self.assertEqual([os.getenv(k) for k in ("WORKSPACE", "DSH_WORKSPACE")], previous)
            self.assertEqual(self.execute("x + 1", **args), ("4\n", ""))
            self.assertIn("NameError", self.execute("x", reset_state=True, **args)[1])

    def test_stdout_and_exit(self):
        out, err = self.execute("import sys\nprint(sys.stdout.encoding, sys.stdout.writable())\nsys.exit(0)")
        self.assertEqual((out, err), ("utf-8 True\n", ""))
        self.assertIn("SystemExit: 1", self.execute("raise SystemExit(1)")[1])

    def test_utf8_and_c_string_boundary(self):
        out, err = self.execute(r"print('首\x00尾\ud800😀')")
        self.assertEqual(out.encode().decode(), "首\\x00尾\\ud800😀\n")
        self.assertEqual(err, "")
        out, err = self.execute("print('😀' * 40000)\nraise ValueError('end')")
        self.assertLessEqual(len(out), 32000)
        self.assertIn("截断", out)
        self.assertIn("ValueError: end", err)
        out, err = self.execute(r"print('\x00' * 30000 + 'tail')")
        self.assertEqual(len(out), 32000)
        self.assertTrue(out.endswith("tail\n"))
        self.assertNotIn("\x00", out)
