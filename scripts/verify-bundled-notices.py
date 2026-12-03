#!/usr/bin/env python3
"""Check the app-root notices for currently embedded native dependencies."""
import argparse
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
NATIVE_NOTICES = (
    "ios/Resources/QuickJS-LICENSE.txt",
    "ios/Sources/Resources/NodeMobile-LICENSE.txt",
    "ios/Sources/Resources/SwiftTerm-LICENSE.txt",
)


def verify(bundle: Path, source_root: Path = ROOT) -> None:
    if not bundle.is_dir():
        raise ValueError("App bundle not found")
    wanted = {Path(source).name for source in NATIVE_NOTICES}
    actual = {
        entry.name for entry in bundle.iterdir()
        if entry.name.endswith(("-LICENSE.txt", "-NOTICE.txt"))
    }
    if wanted != actual:
        raise ValueError(f"App-root notice mismatch: missing={sorted(wanted - actual)}, extra={sorted(actual - wanted)}")
    for source in NATIVE_NOTICES:
        relative = Path(source)
        expected = (source_root / relative).read_bytes()
        candidate = bundle / relative.name
        if not expected.strip() or not candidate.is_file() or candidate.read_bytes() != expected:
            raise ValueError(f"App-root notice differs from packaged source: {relative.name}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("app_bundle", type=Path)
    args = parser.parse_args()
    try:
        verify(args.app_bundle)
    except (OSError, ValueError) as error:
        parser.exit(1, f"{error}\n")
    print("Verified app-root native dependency notices")
