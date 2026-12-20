"""Independent local writer. Only touches a freshly created synthetic workspace."""
import datetime
import hashlib
import json
from pathlib import Path
import subprocess
import tempfile
import time
import uuid


def size(root):
    return sum(p.stat().st_size for p in root.rglob('*') if p.is_file())


def sample(pid):
    return subprocess.check_output(['ps', '-p', str(pid), '-o', 'rss=,time=']).decode().strip()


def submit(root):
    version = root / 'data/current_version.json'
    first = version.read_bytes()
    base = json.loads(first)
    raw = (root / 'data/study_records.json').read_bytes()
    snapshot = json.loads(raw)
    assert first == version.read_bytes()
    assert hashlib.sha256(raw).hexdigest() == base['base_hash']
    assert base['record_count'] == len(snapshot['records']) == 0
    identifier = str(uuid.uuid4())
    row = dict(id=str(uuid.uuid4()), date='2026-01-15', subject='行测', category='资料分析',
               duration_minutes=37, content='模拟专项练习', notes='')
    snapshot['records'].append(row)
    proposal = dict(proposal_schema_version=2, proposal_id=identifier,
                    created_at=datetime.datetime.utcnow().strftime('%Y-%m-%dT%H:%M:%SZ'),
                    base_version=base['data_version'], base_hash=base['base_hash'],
                    change_scope=dict(added_ids=[row['id']], modified_ids=[], deleted_ids=[]),
                    operation_description='合成测试', data=snapshot)
    tmp = root / 'inbox/proposals' / (identifier + '.tmp')
    tmp.write_text(json.dumps(proposal))
    tmp.rename(tmp.with_suffix('.json'))
    return identifier


with tempfile.TemporaryDirectory(dir='/private/tmp', prefix='StudyFlow-Doubao.') as folder:
    root = Path(folder)
    with subprocess.Popen(['.build/ExternalCheck', folder], stdout=subprocess.PIPE, text=True) as proc:
        try:
            assert proc.stdout.readline().startswith('READY ')
            time.sleep(1)
            print('idle start', sample(proc.pid), size(root), flush=True)
            time.sleep(60)
            print('idle end', sample(proc.pid), size(root), flush=True)
            pid = submit(root)
            output, _ = proc.communicate(timeout=30)
            assert proc.returncode == 0 and 'PASS ' + pid in output
            receipt = json.loads((root / 'feedback/results' / (pid + '.result.json')).read_bytes())
            assert receipt['proposal_id'] == pid and receipt['status'] == 'ACCEPTED'
            print('PASS local writer', pid)
        finally:
            if proc.poll() is None:
                proc.terminate()
