import os
import shutil
import subprocess
from pathlib import Path


def test_build_resolves_app_profile_at_signing_time(tmp_path):
    root = Path(__file__).resolve().parents[1]
    shutil.copy(root / "project.yml", tmp_path)
    for path in ("nudge/nudge", "nudge/nudgeUITests"):
        (tmp_path / path).mkdir(parents=True)
    subprocess.run(
        [os.path.realpath(shutil.which("xcodegen")), "generate"],
        cwd=tmp_path,
        env={**os.environ, "IOS_PROFILE": "unexpected-wildcard"},
        check=True,
    )
    project = (tmp_path / "Circle.xcodeproj/project.pbxproj").read_text()
    assert "unexpected-wildcard" not in project
    assert 'PROVISIONING_PROFILE_SPECIFIER = "$(IOS_PROFILE)"' in project
