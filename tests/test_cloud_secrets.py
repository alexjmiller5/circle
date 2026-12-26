import json
import os
import subprocess
from pathlib import Path


def test_cloud_deploy_pipes_all_secrets_without_arguments(tmp_path):
    root = Path(__file__).resolve().parents[1]
    (tmp_path / "cloud").mkdir()
    (tmp_path / "cloud/wrangler.jsonc").write_text(
        (root / "cloud/wrangler.jsonc").read_text()
    )
    fake = tmp_path / "bunx"
    fake.write_text(
        '#!/bin/sh\necho "$@" >> arguments\nif [ "$2" = secret ]; then cat > payload; fi\n'
    )
    fake.chmod(0o700)
    secrets = {
        "APNS": "sample-apple",
        "CIRCLE_READER": "sample-reader",
        "CIRCLE_CONFIG": "sample-config",
    }
    subprocess.run(
        ["bun", root / "cloud/deploy.js"],
        cwd=tmp_path,
        env={
            **os.environ,
            **secrets,
            "CIRCLE_D1_ID": "test",
            "RUNNER_TEMP": str(tmp_path),
            "PATH": f"{tmp_path}:" + os.environ["PATH"],
        },
        check=True,
    )
    assert json.loads((tmp_path / "payload").read_text()) == secrets
    assert "sample-" not in (tmp_path / "arguments").read_text()
