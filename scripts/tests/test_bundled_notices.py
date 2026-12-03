import importlib.util
from pathlib import Path
import tempfile
import unittest

SCRIPTS = Path(__file__).resolve().parents[1]
SPEC = importlib.util.spec_from_file_location("bundled_notices", SCRIPTS / "verify-bundled-notices.py")
NOTICES = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(NOTICES)


class BundledNoticeTests(unittest.TestCase):
    def test_current_notices_and_nested_runtime_notice_pass(self):
        with tempfile.TemporaryDirectory() as directory:
            bundle = Path(directory)
            self.install(bundle)
            nested = bundle / "DSHRuntime"
            nested.mkdir()
            (nested / "THIRD-PARTY-NOTICES.txt").write_text("Runtime notice")
            NOTICES.verify(bundle)

    def test_missing_extra_and_incorrect_notices_fail(self):
        with tempfile.TemporaryDirectory() as directory:
            bundle = Path(directory)
            with self.assertRaisesRegex(ValueError, "missing"):
                NOTICES.verify(bundle)
            self.install(bundle)
            extra = bundle / "Unused-NOTICE.txt"
            extra.write_text("Unused resource")
            with self.assertRaisesRegex(ValueError, "extra=.+Unused"):
                NOTICES.verify(bundle)
            extra.unlink()
            (bundle / "SwiftTerm-LICENSE.txt").write_text("Damaged notice")
            with self.assertRaisesRegex(ValueError, "differs"):
                NOTICES.verify(bundle)

    @staticmethod
    def install(bundle):
        for source in NOTICES.NATIVE_NOTICES:
            relative = Path(source)
            (bundle / relative.name).write_bytes((NOTICES.ROOT / relative).read_bytes())
