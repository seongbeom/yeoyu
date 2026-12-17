"""Release authorization is tied to the exact push and successful macOS job."""
from pathlib import Path
import sys
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from Packaging import release

head = "a" * 40
run = dict(head_sha=head, head_branch="verify/" + head[:12], id=1, conclusion="success")
job = dict(name="check", head_sha=head, conclusion="success")


def accepts(runs, jobs):
    with patch.object(release, "api", side_effect=[{"workflow_runs": runs}, {"jobs": jobs}]):
        try:
            release.require_quality(head)
        except SystemExit:
            return False
    return True


assert accepts([run], [job])
assert accepts([dict(run, head_branch="main")], [job])
assert not accepts([], [job])
assert not accepts([run], [])
for status in [None, "cancelled", "skipped", "failure"]:
    assert not accepts([dict(run, conclusion=status)], [job])
    assert not accepts([run], [dict(job, conclusion=status)])
assert not accepts([dict(run, head_sha="different")], [job])
assert not accepts([dict(run, head_branch="feature")], [job])
assert not accepts([run], [dict(job, name="published")])
assert not accepts([run], [dict(job, head_sha="different")])
print("Release gate verified successful, pending, skipped, failed and mismatched builds")
